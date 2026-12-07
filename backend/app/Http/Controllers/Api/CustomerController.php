<?php

namespace App\Http\Controllers\Api;

use App\Models\Customer;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Str;

class CustomerController extends Controller
{
    public function index(Request $request): JsonResponse
    {
        $search = trim((string) $request->query('q', ''));

        $query = Customer::query()->withCount('orders');

        if ($search !== '') {
            $query->where(function ($q) use ($search): void {
                $q->where('mobile', 'like', "%{$search}%")
                    ->orWhere('alt_mobile', 'like', "%{$search}%")
                    ->orWhere('name', 'like', "%{$search}%");
            });
        }

        $customers = $query->orderByDesc('updated_at')->limit(100)->get()->map(function (Customer $c): array {
            $pendingAmount = (float) $c->orders()->where('balance_due', '>', 0)->sum('balance_due');
            return array_merge($c->toArray(), [
                'pending_payments_total' => $pendingAmount,
            ]);
        });

        return response()->json([
            'ok' => true,
            'customers' => $customers,
        ]);
    }

    public function store(Request $request): JsonResponse
    {
        $shopId = $request->user()->shop_id;
        $validated = $request->validate([
            'client_uuid' => ['nullable', 'string', 'max:36'],
            'name' => ['required', 'string', 'max:150'],
            'mobile' => ['required', 'string', 'max:30'],
            'alt_mobile' => ['nullable', 'string', 'max:30'],
            'address' => ['nullable', 'string', 'max:500'],
            'whatsapp_opt_in' => ['nullable', 'boolean'],
            'sms_opt_in' => ['nullable', 'boolean'],
        ]);

        if (Customer::where('mobile', $validated['mobile'])->exists()) {
            return response()->json([
                'ok' => false,
                'code' => 'CUSTOMER_MOBILE_EXISTS',
                'message' => 'A customer with this mobile number is already registered.',
            ], 422);
        }

        $customer = Customer::create([
            'shop_id' => $shopId,
            'client_uuid' => $validated['client_uuid'] ?? (string) Str::uuid(),
            'name' => $validated['name'],
            'mobile' => $validated['mobile'],
            'alt_mobile' => $validated['alt_mobile'] ?? null,
            'address' => $validated['address'] ?? null,
            'whatsapp_opt_in' => (bool) ($validated['whatsapp_opt_in'] ?? true),
            'sms_opt_in' => (bool) ($validated['sms_opt_in'] ?? true),
            'registered_at' => now(),
        ]);

        return response()->json([
            'ok' => true,
            'customer' => $customer,
        ], 201);
    }

    public function show(int $id): JsonResponse
    {
        $customer = Customer::with([
            'orders' => fn ($q) => $q->with('items')->limit(50),
            'payments' => fn ($q) => $q->limit(50),
        ])->findOrFail($id);

        $pendingBalance = (float) $customer->orders->sum('balance_due');

        return response()->json([
            'ok' => true,
            'customer' => $customer,
            'pending_payments_total' => $pendingBalance,
            'previous_invoices' => $customer->orders->map(fn ($o) => [
                'order_id' => $o->id,
                'order_number' => $o->order_number,
                'invoice_number' => $o->invoice_number,
                'ordered_at' => $o->ordered_at?->toIso8601String(),
                'total_amount' => $o->total_amount,
                'amount_paid' => $o->amount_paid,
                'balance_due' => $o->balance_due,
                'payment_status' => $o->payment_status,
                'current_stage_code' => $o->current_stage_code,
            ]),
        ]);
    }

    public function update(Request $request, int $id): JsonResponse
    {
        $customer = Customer::findOrFail($id);
        $validated = $request->validate([
            'name' => ['sometimes', 'string', 'max:150'],
            'mobile' => ['sometimes', 'string', 'max:30'],
            'alt_mobile' => ['nullable', 'string', 'max:30'],
            'address' => ['nullable', 'string', 'max:500'],
            'whatsapp_opt_in' => ['sometimes', 'boolean'],
            'sms_opt_in' => ['sometimes', 'boolean'],
        ]);

        $customer->update($validated);

        return response()->json([
            'ok' => true,
            'customer' => $customer,
        ]);
    }
}
