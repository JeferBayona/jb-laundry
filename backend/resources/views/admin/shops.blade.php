@extends('admin.layout')

@section('content')
<div class="flex flex-wrap items-center justify-between gap-4 mb-6">
    <div>
        <h1 class="text-2xl font-bold text-slate-900">Registered Laundry Businesses</h1>
        <p class="text-sm text-slate-500">Onboard shops, monitor aggregate usage, activate subscriptions, or suspend/reactivate tenants.</p>
    </div>
    <form method="GET" action="{{ route('admin.shops') }}" class="flex gap-2">
        <input type="text" name="q" value="{{ $search }}" placeholder="Search shop, owner, mobile..." class="rounded-lg border border-slate-300 px-3 py-2 text-sm">
        <button type="submit" class="px-4 py-2 rounded-lg bg-slate-800 text-white text-sm font-medium">Search</button>
    </form>
</div>

<div class="bg-white rounded-xl border border-slate-200 p-6 shadow-sm mb-8">
    <h2 class="text-base font-bold mb-4">Register & Activate New Laundry Business</h2>
    <form method="POST" action="{{ route('admin.shops.register') }}" class="grid grid-cols-1 md:grid-cols-4 gap-3 text-sm">
        @csrf
        <input type="text" name="shop_name" required placeholder="Shop Name (e.g. JB QuickWash)" class="rounded-lg border border-slate-300 px-3 py-2">
        <input type="text" name="owner_name" required placeholder="Owner Full Name" class="rounded-lg border border-slate-300 px-3 py-2">
        <input type="text" name="mobile" required placeholder="Owner Mobile (+63... / +968...)" class="rounded-lg border border-slate-300 px-3 py-2">
        <input type="password" name="password" required placeholder="Initial Password (min 8)" class="rounded-lg border border-slate-300 px-3 py-2">
        <select name="currency_code" class="rounded-lg border border-slate-300 px-3 py-2">
            <option value="PHP">PHP (₱)</option>
            <option value="OMR">OMR (3 decimals)</option>
            <option value="USD">USD ($)</option>
            <option value="AED">AED</option>
            <option value="SAR">SAR</option>
        </select>
        <select name="default_locale" class="rounded-lg border border-slate-300 px-3 py-2">
            <option value="en">English (LTR)</option>
            <option value="ar">Arabic (RTL)</option>
        </select>
        <select name="plan_id" class="rounded-lg border border-slate-300 px-3 py-2">
            @foreach ($plans as $plan)
                <option value="{{ $plan->id }}">{{ $plan->name }} (Trial)</option>
            @endforeach
        </select>
        <button type="submit" class="rounded-lg bg-sky-600 hover:bg-sky-700 text-white font-semibold px-4 py-2">
            Provision Tenant
        </button>
    </form>
</div>

<div class="bg-white rounded-xl border border-slate-200 shadow-sm overflow-x-auto">
    <table class="w-full text-sm">
        <thead class="bg-slate-50 text-slate-600 border-b">
            <tr class="text-left">
                <th class="p-4">Shop & Prefix</th>
                <th class="p-4">Owner & Mobile</th>
                <th class="p-4">Currency / Lang</th>
                <th class="p-4">Subscription</th>
                <th class="p-4">WhatsApp</th>
                <th class="p-4">Total Orders</th>
                <th class="p-4 text-right">Actions</th>
            </tr>
        </thead>
        <tbody class="divide-y">
            @foreach ($shops as $shop)
                <tr>
                    <td class="p-4">
                        <div class="font-bold text-slate-900">{{ $shop->name }}</div>
                        <div class="text-xs text-slate-500">Prefix: {{ $shop->order_prefix }}- · {{ $shop->is_active ? 'Active' : 'SUSPENDED' }}</div>
                    </td>
                    <td class="p-4">
                        <div>{{ $shop->owner_name }}</div>
                        <div class="text-xs text-slate-500">{{ $shop->phone }}</div>
                    </td>
                    <td class="p-4">{{ $shop->currency_code }} / {{ strtoupper($shop->default_locale) }}</td>
                    <td class="p-4">
                        @if ($shop->currentSubscription)
                            <span class="px-2 py-1 rounded text-xs font-semibold bg-sky-50 text-sky-700">
                                {{ $shop->currentSubscription->plan?->name }} ({{ $shop->currentSubscription->resolvedStatus() }})
                            </span>
                            <div class="text-xs text-slate-500 mt-1">Exp: {{ $shop->currentSubscription->expires_at->format('Y-m-d') }}</div>
                        @endif
                    </td>
                    <td class="p-4 text-xs">
                        {{ $shop->messagingCredential?->whatsapp_enabled ? 'Enabled' : 'Not Connected' }}
                    </td>
                    <td class="p-4 font-semibold">{{ number_format($orderCounts[$shop->id] ?? 0) }}</td>
                    <td class="p-4 text-right">
                        <form method="POST" action="{{ route('admin.shops.suspension', $shop->id) }}" class="inline">
                            @csrf
                            <input type="hidden" name="suspend" value="{{ $shop->is_active ? '1' : '0' }}">
                            <button type="submit" class="px-3 py-1.5 rounded text-xs font-semibold {{ $shop->is_active ? 'bg-rose-100 text-rose-700' : 'bg-emerald-100 text-emerald-700' }}">
                                {{ $shop->is_active ? 'Suspend' : 'Reactivate' }}
                            </button>
                        </form>
                    </td>
                </tr>
            @endforeach
        </tbody>
    </table>
</div>
@endsection
