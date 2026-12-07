<?php

namespace App\Services;

use App\Models\AuditLog;
use App\Models\Shop;
use App\Models\ShopSubscription;
use App\Models\SubscriptionPlan;
use Illuminate\Support\Facades\DB;

class SubscriptionLifecycleService
{
    public function activateOrRenew(
        Shop $shop,
        SubscriptionPlan $plan,
        string $billingCycle,
        string $currencyCode,
        float $amountPaid,
        string $paymentMethod,
        ?string $paymentReference = null,
        ?int $actorUserId = null
    ): ShopSubscription {
        return DB::transaction(function () use ($shop, $plan, $billingCycle, $currencyCode, $amountPaid, $paymentMethod, $paymentReference, $actorUserId): ShopSubscription {
            $current = ShopSubscription::withoutGlobalScopes()
                ->where('shop_id', $shop->id)
                ->latest('id')
                ->first();

            // Extend from current expiry if still active; otherwise start immediately from now()
            $startsAt = ($current && $current->expires_at->isFuture())
                ? $current->expires_at->copy()
                : now();

            $expiresAt = $billingCycle === 'annual'
                ? (clone $startsAt)->addYear()
                : (clone $startsAt)->addMonth();

            $graceDays = (int) config('subscriptions.grace_period_days', 7);
            $graceEndsAt = (clone $expiresAt)->addDays($graceDays);

            $subscription = ShopSubscription::withoutGlobalScopes()->create([
                'shop_id' => $shop->id,
                'plan_id' => $plan->id,
                'billing_cycle' => $billingCycle,
                'status' => ShopSubscription::STATUS_ACTIVE,
                'starts_at' => $startsAt,
                'expires_at' => $expiresAt,
                'grace_ends_at' => $graceEndsAt,
                'currency_code' => strtoupper($currencyCode),
                'amount_paid' => $amountPaid,
                'payment_method' => $paymentMethod,
                'payment_reference' => $paymentReference,
                'whatsapp_used' => 0,
                'sms_used' => 0,
                'activated_by_user_id' => $actorUserId,
                'notes' => "Activated {$plan->name} ({$billingCycle})",
            ]);

            if (! $shop->is_active) {
                $shop->update([
                    'is_active' => true,
                    'suspended_at' => null,
                    'suspension_reason' => null,
                ]);
            }

            AuditLog::record(
                $shop->id,
                $actorUserId,
                'subscription_engine',
                'subscription.renewed',
                'shop_subscription',
                (string) $subscription->id,
                [
                    'plan' => $plan->code,
                    'cycle' => $billingCycle,
                    'amount' => $amountPaid,
                    'currency' => $currencyCode,
                    'expires_at' => $expiresAt->toIso8601String(),
                ]
            );

            return $subscription;
        });
    }

    /**
     * Reconciles expired subscriptions across all tenants (invoked nightly by Laravel Scheduler).
     * Transitions expired subscriptions into 'grace_period' and then 'expired_readonly' (preserving read-only record access).
     */
    public function reconcileSubscriptionStatuses(): array
    {
        $transitionedToGrace = 0;
        $transitionedToReadOnly = 0;

        $subs = ShopSubscription::withoutGlobalScopes()
            ->whereIn('status', [
                ShopSubscription::STATUS_TRIALING,
                ShopSubscription::STATUS_ACTIVE,
                ShopSubscription::STATUS_GRACE_PERIOD,
            ])
            ->get();

        foreach ($subs as $sub) {
            $resolved = $sub->resolvedStatus();
            if ($resolved !== $sub->status) {
                $sub->update(['status' => $resolved]);
                if ($resolved === ShopSubscription::STATUS_GRACE_PERIOD) {
                    $transitionedToGrace++;
                } elseif ($resolved === ShopSubscription::STATUS_EXPIRED_READONLY) {
                    $transitionedToReadOnly++;
                }
            }
        }

        return [
            'grace_period' => $transitionedToGrace,
            'expired_readonly' => $transitionedToReadOnly,
        ];
    }
}
