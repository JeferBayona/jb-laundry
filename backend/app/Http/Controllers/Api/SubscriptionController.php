<?php

namespace App\Http\Controllers\Api;

use App\Models\ShopSubscription;
use App\Models\SubscriptionPlan;
use App\Services\SubscriptionLifecycleService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;

class SubscriptionController extends Controller
{
    public function plans(): JsonResponse
    {
        return response()->json([
            'ok' => true,
            'plans' => SubscriptionPlan::where('is_active', true)->orderBy('monthly_price_omr')->get(),
        ]);
    }

    public function current(Request $request): JsonResponse
    {
        $shopId = $request->user()->shop_id;
        $current = ShopSubscription::withoutGlobalScopes()
            ->with('plan')
            ->where('shop_id', $shopId)
            ->latest('id')
            ->first();

        $history = ShopSubscription::withoutGlobalScopes()
            ->with('plan')
            ->where('shop_id', $shopId)
            ->orderByDesc('id')
            ->limit(25)
            ->get();

        return response()->json([
            'ok' => true,
            'current' => $current,
            'resolved_status' => $current?->resolvedStatus(),
            'allows_writes' => $current?->allowsWrites() ?? false,
            'history' => $history,
        ]);
    }

    public function renew(Request $request, SubscriptionLifecycleService $lifecycle): JsonResponse
    {
        $actor = $request->user();
        $shop = $actor->shop;

        $validated = $request->validate([
            'plan_code' => ['required', 'string', 'exists:subscription_plans,code'],
            'billing_cycle' => ['required', 'string', 'in:monthly,annual'],
            'payment_method' => ['required', 'string', 'max:40'],
            'payment_reference' => ['required', 'string', 'max:120'],
        ]);

        $plan = SubscriptionPlan::where('code', $validated['plan_code'])->firstOrFail();
        $amount = $plan->priceForCurrency($shop->currency_code, $validated['billing_cycle']);

        $subscription = $lifecycle->activateOrRenew(
            shop: $shop,
            plan: $plan,
            billingCycle: $validated['billing_cycle'],
            currencyCode: $shop->currency_code,
            amountPaid: $amount,
            paymentMethod: $validated['payment_method'],
            paymentReference: $validated['payment_reference'],
            actorUserId: $actor->id
        );

        return response()->json([
            'ok' => true,
            'subscription' => $subscription->load('plan'),
        ]);
    }
}
