<?php

namespace App\Http\Middleware;

use App\Models\ShopSubscription;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Enforces Section 5 Subscription Rule:
 * When a subscription expires past its grace period, the shop enters 'expired_readonly' mode.
 * The shop owner NEVER loses access to historical invoices, orders, reports, or CSV/JSON data export,
 * while creating new orders or mutating business data requires renewal.
 */
class CheckSubscriptionAccess
{
    public function handle(Request $request, Closure $next): Response
    {
        $user = $request->user();
        if (! $user || $user->is_platform_admin) {
            return $next($request);
        }

        $subscription = ShopSubscription::withoutGlobalScopes()
            ->with('plan')
            ->where('shop_id', $user->shop_id)
            ->latest('id')
            ->first();

        if (! $subscription) {
            return response()->json([
                'ok' => false,
                'code' => 'NO_SUBSCRIPTION',
                'message' => 'No subscription record found for this shop.',
            ], 402);
        }

        $resolvedStatus = $subscription->resolvedStatus();
        if ($resolvedStatus !== $subscription->status) {
            $subscription->update(['status' => $resolvedStatus]);
        }

        $request->attributes->set('current_subscription', $subscription);

        // Always allow GET/HEAD read-only access and data export, plus subscription renewal endpoints
        $isReadOnlyRequest = in_array($request->method(), ['GET', 'HEAD', 'OPTIONS'], true)
            || $request->is('api/v1/subscriptions*')
            || $request->is('api/v1/reports/export*')
            || $request->is('api/v1/auth/logout');

        if (! $subscription->allowsWrites() && ! $isReadOnlyRequest) {
            return response()->json([
                'ok' => false,
                'code' => 'SUBSCRIPTION_EXPIRED_READONLY',
                'subscription_status' => $resolvedStatus,
                'expires_at' => $subscription->expires_at->toIso8601String(),
                'grace_ends_at' => $subscription->grace_ends_at->toIso8601String(),
                'message' => 'Your LaundryExpress POS subscription has expired. Historical records and exports remain available in read-only mode. Please renew your subscription to create or update orders.',
            ], 402);
        }

        return $next($request);
    }
}
