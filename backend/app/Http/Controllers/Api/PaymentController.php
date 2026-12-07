<?php

namespace App\Http\Controllers\Api;

use App\Models\AuditLog;
use App\Models\Customer;
use App\Models\LaundryOrder;
use App\Models\Payment;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

class PaymentController extends Controller
{
    public function recordPayment(Request $request, int $orderId): JsonResponse
    {
        $actor = $request->user();
        $shop = $actor->shop;
        $validated = $request->validate([
            'client_uuid' => ['nullable', 'string', 'max:36'],
            'transaction_type' => ['nullable', 'string', 'in:payment,refund,credit_applied'],
            'payment_method' => ['required', 'string', 'in:cash,card,bank_transfer,ewallet,other'],
            'amount' => ['required', 'numeric', 'gt:0'],
            'reference_number' => ['nullable', 'string', 'max:100'],
            'notes' => ['nullable', 'string', 'max:255'],
        ]);

        $clientUuid = $validated['client_uuid'] ?? (string) Str::uuid();
        $existing = Payment::where('client_uuid', $clientUuid)->first();
        if ($existing) {
            return response()->json([
                'ok' => true,
                'duplicate_prevented' => true,
                'payment' => $existing,
            ]);
        }

        $type = $validated['transaction_type'] ?? 'payment';

        $result = DB::transaction(function () use ($actor, $shop, $orderId, $validated, $clientUuid, $type): array {
            $order = LaundryOrder::where('id', $orderId)->lockForUpdate()->firstOrFail();
            $decimals = $shop->currency_decimals;
            $amount = round((float) $validated['amount'], $decimals);

            if ($type === 'refund' && $amount > $order->amount_paid) {
                abort(422, 'Refund amount cannot exceed total amount paid on this order.');
            }

            if ($type === 'credit_applied' && $order->customer_id) {
                $customer = Customer::where('id', $order->customer_id)->lockForUpdate()->firstOrFail();
                if ($customer->credit_balance < $amount) {
                    abort(422, 'Insufficient customer credit balance.');
                }
                $customer->update([
                    'credit_balance' => round($customer->credit_balance - $amount, $decimals),
                ]);
            }

            $payment = Payment::create([
                'shop_id' => $actor->shop_id,
                'order_id' => $order->id,
                'customer_id' => $order->customer_id,
                'client_uuid' => $clientUuid,
                'transaction_type' => $type,
                'payment_method' => $validated['payment_method'],
                'amount' => $amount,
                'reference_number' => $validated['reference_number'] ?? null,
                'notes' => $validated['notes'] ?? null,
                'paid_at' => now(),
                'recorded_by_user_id' => $actor->id,
            ]);

            $newPaid = $type === 'refund'
                ? max(0.0, round($order->amount_paid - $amount, $decimals))
                : round($order->amount_paid + $amount, $decimals);

            $balanceDue = max(0.0, round($order->total_amount - $newPaid, $decimals));
            $status = ($type === 'refund' && $newPaid <= 0)
                ? 'refunded'
                : ($balanceDue <= 0.0001 ? 'paid' : ($newPaid > 0 ? 'partial' : 'unpaid'));

            $order->update([
                'amount_paid' => $newPaid,
                'balance_due' => $balanceDue,
                'payment_status' => $status,
            ]);

            AuditLog::record($actor->shop_id, $actor->id, $actor->role, "payment.{$type}", 'payment', (string) $payment->id, [
                'order_number' => $order->order_number,
                'amount' => $amount,
                'method' => $validated['payment_method'],
            ]);

            return ['payment' => $payment, 'order' => $order->fresh()];
        });

        return response()->json([
            'ok' => true,
            'payment' => $result['payment'],
            'order' => $result['order'],
        ], 201);
    }

    public function addCustomerCredit(Request $request, int $customerId): JsonResponse
    {
        $actor = $request->user();
        $validated = $request->validate([
            'amount' => ['required', 'numeric', 'gt:0'],
        ]);

        $customer = Customer::findOrFail($customerId);
        $customer->update([
            'credit_balance' => round($customer->credit_balance + (float) $validated['amount'], $actor->shop->currency_decimals),
        ]);

        return response()->json([
            'ok' => true,
            'customer' => $customer,
        ]);
    }

    public function dailyCollectionSummary(Request $request): JsonResponse
    {
        $date = $request->query('date') ? now()->parse($request->query('date')) : now();
        $start = $date->copy()->startOfDay();
        $end = $date->copy()->endOfDay();

        $payments = Payment::whereBetween('paid_at', [$start, $end])->get();

        $grossByMethod = $payments->where('transaction_type', 'payment')
            ->groupBy('payment_method')
            ->map(fn ($group) => round((float) $group->sum('amount'), 3));

        $refundsTotal = round((float) $payments->where('transaction_type', 'refund')->sum('amount'), 3);
        $grossTotal = round((float) $payments->where('transaction_type', 'payment')->sum('amount'), 3);

        return response()->json([
            'ok' => true,
            'date' => $date->toDateString(),
            'gross_collections' => $grossTotal,
            'refunds_total' => $refundsTotal,
            'net_collections' => round($grossTotal - $refundsTotal, 3),
            'by_method' => [
                'cash' => $grossByMethod['cash'] ?? 0.0,
                'card' => $grossByMethod['card'] ?? 0.0,
                'bank_transfer' => $grossByMethod['bank_transfer'] ?? 0.0,
                'ewallet' => $grossByMethod['ewallet'] ?? 0.0,
                'other' => $grossByMethod['other'] ?? 0.0,
            ],
            'transactions' => $payments->values(),
        ]);
    }
}
