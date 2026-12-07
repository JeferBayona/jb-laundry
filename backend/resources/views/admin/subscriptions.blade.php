@extends('admin.layout')

@section('content')
<h1 class="text-2xl font-bold text-slate-900 mb-2">Subscription Packages & Payment Records</h1>
<p class="text-sm text-slate-500 mb-6">Configure Starter and Standard tiers across OMR and PHP, monitor expiring shops, and audit renewals.</p>

<div class="grid grid-cols-1 md:grid-cols-2 gap-6 mb-8">
    @foreach ($plans as $plan)
        <form method="POST" action="{{ route('admin.plans.update', $plan->id) }}" class="bg-white rounded-xl border border-slate-200 p-6 shadow-sm space-y-4">
            @csrf
            <div class="flex items-center justify-between">
                <span class="text-xs font-bold uppercase text-sky-600">{{ $plan->code }}</span>
                <span class="text-xs text-slate-400">Plan ID #{{ $plan->id }}</span>
            </div>
            <div>
                <label class="text-xs text-slate-500">Package Name</label>
                <input type="text" name="name" value="{{ $plan->name }}" class="w-full rounded-lg border px-3 py-2 text-sm font-semibold">
            </div>
            <div class="grid grid-cols-2 gap-3 text-sm">
                <div>
                    <label class="text-xs text-slate-500">Monthly (OMR)</label>
                    <input type="number" step="0.001" name="monthly_price_omr" value="{{ $plan->monthly_price_omr }}" class="w-full rounded-lg border px-3 py-2">
                </div>
                <div>
                    <label class="text-xs text-slate-500">Annual (OMR)</label>
                    <input type="number" step="0.001" name="annual_price_omr" value="{{ $plan->annual_price_omr }}" class="w-full rounded-lg border px-3 py-2">
                </div>
                <div>
                    <label class="text-xs text-slate-500">Monthly (PHP)</label>
                    <input type="number" step="0.01" name="monthly_price_php" value="{{ $plan->monthly_price_php }}" class="w-full rounded-lg border px-3 py-2">
                </div>
                <div>
                    <label class="text-xs text-slate-500">Annual (PHP)</label>
                    <input type="number" step="0.01" name="annual_price_php" value="{{ $plan->annual_price_php }}" class="w-full rounded-lg border px-3 py-2">
                </div>
                <div>
                    <label class="text-xs text-slate-500">Max Employees</label>
                    <input type="number" name="max_employees" value="{{ $plan->max_employees }}" class="w-full rounded-lg border px-3 py-2">
                </div>
                <div>
                    <label class="text-xs text-slate-500">Monthly WhatsApp Quota</label>
                    <input type="number" name="monthly_whatsapp_quota" value="{{ $plan->monthly_whatsapp_quota }}" class="w-full rounded-lg border px-3 py-2">
                </div>
                <div>
                    <label class="text-xs text-slate-500">Monthly SMS Quota</label>
                    <input type="number" name="monthly_sms_quota" value="{{ $plan->monthly_sms_quota }}" class="w-full rounded-lg border px-3 py-2">
                </div>
            </div>
            <div class="flex gap-4 text-xs">
                <label class="flex items-center gap-1.5">
                    <input type="checkbox" name="has_advanced_reports" value="1" {{ $plan->has_advanced_reports ? 'checked' : '' }}>
                    Advanced Reports
                </label>
                <label class="flex items-center gap-1.5">
                    <input type="checkbox" name="has_priority_support" value="1" {{ $plan->has_priority_support ? 'checked' : '' }}>
                    Priority Support
                </label>
            </div>
            <button type="submit" class="px-4 py-2 rounded-lg bg-slate-900 text-white text-xs font-semibold">Save Package Settings</button>
        </form>
    @endforeach
</div>

<div class="bg-white rounded-xl border border-slate-200 p-6 shadow-sm">
    <h2 class="text-base font-bold mb-4">Subscription & Payment History</h2>
    <table class="w-full text-sm">
        <thead class="text-left text-slate-500 border-b">
            <tr>
                <th class="pb-2">Shop</th>
                <th class="pb-2">Package & Cycle</th>
                <th class="pb-2">Status</th>
                <th class="pb-2">Amount Paid</th>
                <th class="pb-2">Expires / Grace Ends</th>
                <th class="pb-2">Reference</th>
            </tr>
        </thead>
        <tbody class="divide-y">
            @foreach ($subscriptions as $sub)
                <tr>
                    <td class="py-3 font-medium">{{ $sub->shop?->name }}</td>
                    <td class="py-3">{{ $sub->plan?->name }} · {{ ucfirst($sub->billing_cycle) }}</td>
                    <td class="py-3">{{ $sub->resolvedStatus() }}</td>
                    <td class="py-3 font-semibold">{{ $sub->currency_code }} {{ number_format($sub->amount_paid, $sub->currency_code === 'OMR' ? 3 : 2) }}</td>
                    <td class="py-3 text-xs">{{ $sub->expires_at->format('Y-m-d') }} (grace: {{ $sub->grace_ends_at->format('Y-m-d') }})</td>
                    <td class="py-3 text-xs text-slate-500">{{ $sub->payment_reference ?? '—' }}</td>
                </tr>
            @endforeach
        </tbody>
    </table>
</div>
@endsection
