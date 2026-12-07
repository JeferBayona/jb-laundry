<?php

namespace App\Http\Controllers\Admin;

use App\Models\AuditLog;
use App\Models\LaundryOrder;
use App\Models\NotificationLog;
use App\Models\Shop;
use App\Models\ShopMessagingCredential;
use App\Models\ShopSubscription;
use App\Models\SubscriptionPlan;
use App\Models\SupportTicket;
use App\Services\ShopProvisioningService;
use App\Services\SubscriptionLifecycleService;
use Illuminate\Http\RedirectResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\View\View;

class PlatformAdminController extends Controller
{
    public function showLogin(): View
    {
        return view('admin.login');
    }

    public function login(Request $request): RedirectResponse
    {
        $credentials = $request->validate([
            'email' => ['required', 'email'],
            'password' => ['required', 'string'],
        ]);

        if (Auth::attempt(array_merge($credentials, ['is_platform_admin' => true, 'is_active' => true]))) {
            $request->session()->regenerate();
            AuditLog::record(null, Auth::id(), 'platform_admin', 'admin_portal.login');
            return redirect()->route('admin.dashboard');
        }

        return back()->withErrors(['email' => 'Invalid JB Technologies Administrator credentials.']);
    }

    public function logout(Request $request): RedirectResponse
    {
        Auth::logout();
        $request->session()->invalidate();
        $request->session()->regenerateToken();

        return redirect()->route('admin.login');
    }

    public function dashboard(): View
    {
        $totalShops = Shop::count();
        $activeShops = Shop::where('is_active', true)->count();
        $suspendedShops = Shop::where('is_active', false)->count();

        $expiringSoonCount = ShopSubscription::withoutGlobalScopes()
            ->whereIn('status', [ShopSubscription::STATUS_TRIALING, ShopSubscription::STATUS_ACTIVE])
            ->whereBetween('expires_at', [now(), now()->addDays(7)])
            ->count();

        // Aggregate usage metrics ONLY (no customer PII or individual shop transaction details exposed)
        $platformTotalOrders30d = LaundryOrder::withoutGlobalScopes()
            ->where('ordered_at', '>=', now()->subDays(30))
            ->count();

        $revenueByCurrency = ShopSubscription::withoutGlobalScopes()
            ->where('amount_paid', '>', 0)
            ->select('currency_code', DB::raw('SUM(amount_paid) as total_revenue'), DB::raw('COUNT(*) as payments_count'))
            ->groupBy('currency_code')
            ->get();

        $whatsAppConnectedCount = ShopMessagingCredential::withoutGlobalScopes()
            ->where('whatsapp_enabled', true)
            ->where('connection_status', 'connected')
            ->count();

        $recentSystemErrors = NotificationLog::withoutGlobalScopes()
            ->where('delivery_status', NotificationLog::STATUS_FAILED)
            ->orderByDesc('failed_at')
            ->limit(10)
            ->get(['id', 'shop_id', 'channel', 'event_type', 'provider_error_code', 'provider_error_message', 'failed_at']);

        $openSupportTickets = SupportTicket::withoutGlobalScopes()
            ->with('shop')
            ->where('status', '!=', 'resolved')
            ->orderByDesc('created_at')
            ->limit(10)
            ->get();

        return view('admin.dashboard', compact(
            'totalShops',
            'activeShops',
            'suspendedShops',
            'expiringSoonCount',
            'platformTotalOrders30d',
            'revenueByCurrency',
            'whatsAppConnectedCount',
            'recentSystemErrors',
            'openSupportTickets'
        ));
    }

    public function shops(Request $request): View
    {
        $search = trim((string) $request->query('q', ''));
        $query = Shop::with(['currentSubscription.plan', 'messagingCredential']);

        if ($search !== '') {
            $query->where(function ($q) use ($search): void {
                $q->where('name', 'like', "%{$search}%")
                    ->orWhere('owner_name', 'like', "%{$search}%")
                    ->orWhere('phone', 'like', "%{$search}%");
            });
        }

        $shops = $query->orderByDesc('created_at')->paginate(25);
        $plans = SubscriptionPlan::orderBy('monthly_price_omr')->get();

        // Aggregate order counts per shop (privacy-preserving usage counter)
        $orderCounts = LaundryOrder::withoutGlobalScopes()
            ->select('shop_id', DB::raw('COUNT(*) as orders_count'))
            ->groupBy('shop_id')
            ->pluck('orders_count', 'shop_id');

        return view('admin.shops', compact('shops', 'plans', 'orderCounts', 'search'));
    }

    public function registerShop(Request $request, ShopProvisioningService $provisioner): RedirectResponse
    {
        $validated = $request->validate([
            'shop_name' => ['required', 'string', 'max:160'],
            'owner_name' => ['required', 'string', 'max:140'],
            'mobile' => ['required', 'string', 'max:30', 'unique:shops,phone'],
            'email' => ['nullable', 'email', 'max:160'],
            'password' => ['required', 'string', 'min:8'],
            'currency_code' => ['required', 'string', 'in:PHP,OMR,USD,AED,SAR'],
            'default_locale' => ['required', 'string', 'in:en,ar'],
            'plan_id' => ['required', 'integer', 'exists:subscription_plans,id'],
        ]);

        $provisioned = $provisioner->provisionNewShop($validated);
        AuditLog::record($provisioned['shop']->id, Auth::id(), 'platform_admin', 'admin.provisioned_shop');

        return redirect()->route('admin.shops')->with('status', "Laundry business '{$validated['shop_name']}' registered and trial activated.");
    }

    public function toggleSuspension(Request $request, int $shopId): RedirectResponse
    {
        $shop = Shop::findOrFail($shopId);
        $suspend = $request->boolean('suspend');

        $shop->update([
            'is_active' => ! $suspend,
            'suspended_at' => $suspend ? now() : null,
            'suspension_reason' => $suspend ? ($request->input('reason') ?: 'Suspended by JB Technologies Administrator.') : null,
        ]);

        AuditLog::record($shop->id, Auth::id(), 'platform_admin', $suspend ? 'admin.shop_suspended' : 'admin.shop_reactivated');

        return back()->with('status', $suspend ? "Shop '{$shop->name}' suspended." : "Shop '{$shop->name}' reactivated.");
    }

    public function subscriptions(): View
    {
        $plans = SubscriptionPlan::orderBy('id')->get();
        $subscriptions = ShopSubscription::withoutGlobalScopes()
            ->with(['shop', 'plan'])
            ->orderByDesc('created_at')
            ->paginate(30);

        $expiringWithin14Days = ShopSubscription::withoutGlobalScopes()
            ->with(['shop', 'plan'])
            ->whereBetween('expires_at', [now(), now()->addDays(14)])
            ->orderBy('expires_at')
            ->get();

        return view('admin.subscriptions', compact('plans', 'subscriptions', 'expiringWithin14Days'));
    }

    public function updatePlan(Request $request, int $planId): RedirectResponse
    {
        $plan = SubscriptionPlan::findOrFail($planId);
        $validated = $request->validate([
            'name' => ['required', 'string', 'max:100'],
            'monthly_price_omr' => ['required', 'numeric', 'min:0'],
            'annual_price_omr' => ['required', 'numeric', 'min:0'],
            'monthly_price_php' => ['required', 'numeric', 'min:0'],
            'annual_price_php' => ['required', 'numeric', 'min:0'],
            'max_employees' => ['required', 'integer', 'min:1'],
            'monthly_whatsapp_quota' => ['required', 'integer', 'min:0'],
            'monthly_sms_quota' => ['required', 'integer', 'min:0'],
            'has_advanced_reports' => ['nullable', 'boolean'],
            'has_priority_support' => ['nullable', 'boolean'],
        ]);

        $validated['has_advanced_reports'] = $request->boolean('has_advanced_reports');
        $validated['has_priority_support'] = $request->boolean('has_priority_support');

        $plan->update($validated);
        AuditLog::record(null, Auth::id(), 'platform_admin', 'admin.plan_updated', 'subscription_plan', (string) $plan->id);

        return back()->with('status', "Subscription package '{$plan->name}' updated.");
    }

    public function manualActivateSubscription(
        Request $request,
        int $shopId,
        SubscriptionLifecycleService $lifecycle
    ): RedirectResponse {
        $shop = Shop::findOrFail($shopId);
        $validated = $request->validate([
            'plan_id' => ['required', 'integer', 'exists:subscription_plans,id'],
            'billing_cycle' => ['required', 'string', 'in:monthly,annual'],
            'amount_paid' => ['required', 'numeric', 'min:0'],
            'currency_code' => ['required', 'string', 'in:PHP,OMR,USD,AED,SAR'],
            'payment_reference' => ['required', 'string', 'max:120'],
        ]);

        $plan = SubscriptionPlan::findOrFail($validated['plan_id']);
        $lifecycle->activateOrRenew(
            shop: $shop,
            plan: $plan,
            billingCycle: $validated['billing_cycle'],
            currencyCode: $validated['currency_code'],
            amountPaid: (float) $validated['amount_paid'],
            paymentMethod: 'admin_manual',
            paymentReference: $validated['payment_reference'],
            actorUserId: Auth::id()
        );

        return back()->with('status', "Subscription activated for '{$shop->name}'.");
    }

    public function supportAndSystemHealth(): View
    {
        $tickets = SupportTicket::withoutGlobalScopes()
            ->with('shop')
            ->orderByDesc('created_at')
            ->paginate(25);

        $messagingHealth = ShopMessagingCredential::withoutGlobalScopes()
            ->join('shops', 'shops.id', '=', 'shop_messaging_credentials.shop_id')
            ->select('shops.name as shop_name', 'shops.phone as shop_phone', 'shop_messaging_credentials.*')
            ->orderByDesc('shop_messaging_credentials.updated_at')
            ->limit(50)
            ->get();

        $failedNotifications = NotificationLog::withoutGlobalScopes()
            ->where('delivery_status', NotificationLog::STATUS_FAILED)
            ->orderByDesc('failed_at')
            ->limit(50)
            ->get();

        return view('admin.support', compact('tickets', 'messagingHealth', 'failedNotifications'));
    }

    /**
     * Section 6 Privacy Enforcement:
     * Platform Admins CANNOT inspect a shop's individual customer transactions unless an active,
     * unexpired SupportTicket with allow_admin_transaction_inspection = true exists.
     */
    public function inspectAuthorizedTicketTransactions(int $ticketId): View
    {
        $ticket = SupportTicket::withoutGlobalScopes()->with('shop')->findOrFail($ticketId);

        if (
            ! $ticket->allow_admin_transaction_inspection
            || ($ticket->inspection_expires_at && $ticket->inspection_expires_at->isPast())
        ) {
            AuditLog::record($ticket->shop_id, Auth::id(), 'platform_admin', 'admin.unauthorized_inspection_blocked', 'support_ticket', (string) $ticket->id);
            abort(403, 'Privacy Guard: Shop owner has not granted active transaction inspection consent for this support ticket.');
        }

        AuditLog::record($ticket->shop_id, Auth::id(), 'platform_admin', 'admin.authorized_support_inspection', 'support_ticket', (string) $ticket->id);

        $recentOrders = LaundryOrder::withoutGlobalScopes()
            ->where('shop_id', $ticket->shop_id)
            ->orderByDesc('ordered_at')
            ->limit(20)
            ->get(['id', 'order_number', 'invoice_number', 'total_amount', 'payment_status', 'current_stage_code', 'created_offline', 'ordered_at']);

        return view('admin.support', [
            'tickets' => SupportTicket::withoutGlobalScopes()->with('shop')->orderByDesc('created_at')->paginate(25),
            'messagingHealth' => collect(),
            'failedNotifications' => collect(),
            'inspectedTicket' => $ticket,
            'inspectedOrders' => $recentOrders,
        ]);
    }
}
