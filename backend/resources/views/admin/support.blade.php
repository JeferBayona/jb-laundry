@extends('admin.layout')

@section('content')
<h1 class="text-2xl font-bold text-slate-900 mb-2">Support Requests, WhatsApp Integration & System Errors</h1>
<p class="text-sm text-slate-500 mb-6">
    Privacy Policy: Individual shop customer transactions are strictly isolated and hidden unless the shop owner explicitly grants time-limited support inspection on an active ticket.
</p>

@if (isset($inspectedTicket))
    <div class="mb-8 p-6 rounded-xl bg-amber-50 border border-amber-300">
        <div class="text-xs font-bold uppercase text-amber-700">Audited Support Inspection Session</div>
        <h2 class="text-lg font-bold text-slate-900 mt-1">Ticket #{{ $inspectedTicket->id }} — {{ $inspectedTicket->shop?->name }}</h2>
        <table class="w-full text-xs mt-4 bg-white rounded-lg overflow-hidden">
            <thead class="bg-slate-100 text-left">
                <tr>
                    <th class="p-2.5">Order No</th>
                    <th class="p-2.5">Invoice No</th>
                    <th class="p-2.5">Stage</th>
                    <th class="p-2.5">Payment Status</th>
                    <th class="p-2.5">Total</th>
                    <th class="p-2.5">Offline Sync</th>
                </tr>
            </thead>
            <tbody class="divide-y">
                @foreach ($inspectedOrders as $ord)
                    <tr>
                        <td class="p-2.5 font-semibold">{{ $ord->order_number }}</td>
                        <td class="p-2.5">{{ $ord->invoice_number }}</td>
                        <td class="p-2.5">{{ $ord->current_stage_code }}</td>
                        <td class="p-2.5">{{ $ord->payment_status }}</td>
                        <td class="p-2.5">{{ $ord->total_amount }}</td>
                        <td class="p-2.5">{{ $ord->created_offline ? 'Yes' : 'Online' }}</td>
                    </tr>
                @endforeach
            </tbody>
        </table>
    </div>
@endif

<div class="bg-white rounded-xl border border-slate-200 p-6 shadow-sm mb-8">
    <h2 class="text-base font-bold mb-4">Shop Support Requests</h2>
    <table class="w-full text-sm">
        <thead class="text-left text-slate-500 border-b">
            <tr>
                <th class="pb-2">Ticket</th>
                <th class="pb-2">Shop</th>
                <th class="pb-2">Category & Subject</th>
                <th class="pb-2">Status</th>
                <th class="pb-2 text-right">Authorized Troubleshooting</th>
            </tr>
        </thead>
        <tbody class="divide-y">
            @forelse ($tickets as $ticket)
                <tr>
                    <td class="py-3 font-semibold">#{{ $ticket->id }}</td>
                    <td class="py-3">{{ $ticket->shop?->name }}</td>
                    <td class="py-3">[{{ strtoupper($ticket->category) }}] {{ $ticket->subject }}</td>
                    <td class="py-3">{{ ucfirst($ticket->status) }}</td>
                    <td class="py-3 text-right">
                        @if ($ticket->allow_admin_transaction_inspection)
                            <a href="{{ route('admin.support.inspect', $ticket->id) }}" class="px-3 py-1.5 rounded bg-amber-100 text-amber-800 text-xs font-semibold">
                                Inspect (Consent Granted)
                            </a>
                        @else
                            <span class="text-xs text-slate-400">Locked (No Owner Consent)</span>
                        @endif
                    </td>
                </tr>
            @empty
                <tr><td colspan="5" class="py-4 text-slate-400">No support tickets submitted.</td></tr>
            @endforelse
        </tbody>
    </table>
</div>
@endsection
