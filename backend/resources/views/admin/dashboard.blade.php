@extends('admin.layout')

@section('content')
<div class="flex items-center justify-between mb-8">
    <div>
        <h1 class="text-2xl font-bold text-slate-900">Platform Overview & SaaS Metrics</h1>
        <p class="text-sm text-slate-500">Central subscription, usage, and system health console for LaundryExpress POS.</p>
    </div>
</div>

<div class="grid grid-cols-1 md:grid-cols-3 lg:grid-cols-6 gap-4 mb-8">
    <div class="bg-white p-5 rounded-xl border border-slate-200 shadow-sm">
        <div class="text-xs font-semibold uppercase text-slate-500">Registered Shops</div>
        <div class="text-2xl font-bold mt-2">{{ $totalShops }}</div>
    </div>
    <div class="bg-white p-5 rounded-xl border border-slate-200 shadow-sm">
        <div class="text-xs font-semibold uppercase text-emerald-600">Active Shops</div>
        <div class="text-2xl font-bold mt-2 text-emerald-700">{{ $activeShops }}</div>
    </div>
    <div class="bg-white p-5 rounded-xl border border-slate-200 shadow-sm">
        <div class="text-xs font-semibold uppercase text-rose-600">Suspended</div>
        <div class="text-2xl font-bold mt-2 text-rose-700">{{ $suspendedShops }}</div>
    </div>
    <div class="bg-white p-5 rounded-xl border border-slate-200 shadow-sm">
        <div class="text-xs font-semibold uppercase text-amber-600">Expiring (7d)</div>
        <div class="text-2xl font-bold mt-2 text-amber-700">{{ $expiringSoonCount }}</div>
    </div>
    <div class="bg-white p-5 rounded-xl border border-slate-200 shadow-sm">
        <div class="text-xs font-semibold uppercase text-sky-600">Orders (30d Agg)</div>
        <div class="text-2xl font-bold mt-2">{{ number_format($platformTotalOrders30d) }}</div>
    </div>
    <div class="bg-white p-5 rounded-xl border border-slate-200 shadow-sm">
        <div class="text-xs font-semibold uppercase text-indigo-600">WhatsApp Active</div>
        <div class="text-2xl font-bold mt-2">{{ $whatsAppConnectedCount }}</div>
    </div>
</div>

<div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
    <div class="bg-white rounded-xl border border-slate-200 p-6 shadow-sm">
        <h2 class="text-base font-bold text-slate-900 mb-4">Subscription Revenue by Currency</h2>
        <table class="w-full text-sm">
            <thead>
                <tr class="text-left text-slate-500 border-b">
                    <th class="pb-2">Currency</th>
                    <th class="pb-2">Payments Recorded</th>
                    <th class="pb-2 text-right">Total Subscription Revenue</th>
                </tr>
            </thead>
            <tbody class="divide-y">
                @forelse ($revenueByCurrency as $rev)
                    <tr>
                        <td class="py-3 font-semibold">{{ $rev->currency_code }}</td>
                        <td class="py-3">{{ $rev->payments_count }}</td>
                        <td class="py-3 text-right font-bold">{{ number_format($rev->total_revenue, $rev->currency_code === 'OMR' ? 3 : 2) }}</td>
                    </tr>
                @empty
                    <tr><td colspan="3" class="py-4 text-slate-400">No subscription payments recorded yet.</td></tr>
                @endforelse
            </tbody>
        </table>
    </div>

    <div class="bg-white rounded-xl border border-slate-200 p-6 shadow-sm">
        <h2 class="text-base font-bold text-slate-900 mb-4">Recent Messaging / System Errors</h2>
        <div class="space-y-3">
            @forelse ($recentSystemErrors as $err)
                <div class="p-3 rounded-lg bg-rose-50 border border-rose-100 text-xs">
                    <div class="font-semibold text-rose-800">
                        Shop #{{ $err->shop_id }} · {{ strtoupper($err->channel) }} ({{ $err->event_type }}) — {{ $err->provider_error_code }}
                    </div>
                    <div class="text-rose-700 mt-1">{{ $err->provider_error_message }}</div>
                </div>
            @empty
                <div class="text-sm text-slate-400">No recent WhatsApp or SMS API failures.</div>
            @endforelse
        </div>
    </div>
</div>
@endsection
