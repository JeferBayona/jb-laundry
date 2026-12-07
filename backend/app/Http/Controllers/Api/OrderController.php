<?php

namespace App\Http\Controllers\Api;

use App\Models\AuditLog;
use App\Models\Customer;
use App\Models\LaundryOrder;
use App\Models\LaundryOrderItem;
use App\Models\OrderStatusHistory;
use App\Models\Payment;
use App\Models\Shop;
use App\Models\WorkflowStage;
use App\Services\BillingCalculatorService;
use App\Services\Messaging\OrderNotificationDispatcher;
use Carbon\Carbon;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

class OrderController extends Controller
{
    public function index(Request $request): JsonResponse
    {
        $search = trim((string) $request->query('q', ''));
        $stage = $request->query('stage');
        $paymentStatus = $request->query('payment_status');

        $query = LaundryOrder::with(['customer', 'items']);

        if ($stage) {
            $query->where('current_stage_code', $stage);
        }

        if ($paymentStatus) {
            $query->where('payment_status', $paymentStatus);
        }

        if ($search !== '') {
            $query->where(function ($q) use ($search): void {
                $q->where('order_number', 'like', "%{$search}%")
                    ->orWhere('local_offline_number', 'like', "%{$search}%")
                    ->orWhere('invoice_number', 'like', "%{$search}%")
                    ->orWhere('qr_code_value', $search)
                    ->orWhere('walk_in_name', 'like', "%{$search}%")
                    ->orWhere('walk_in_mobile', 'like', "%{$search}%")
                    ->orWhereHas('customer', function ($cq) use ($search): void {
                        $cq->where('name', 'like', "%{$search}%")
                            ->orWhere('mobile', 'like', "%{$search}%");
                    });
            });
        }

        return response()->json([
            'ok' => true,
            'orders' => $query->orderByDesc('ordered_at')->limit(100)->get(),
        ]);
    }

    public function store(
        Request $request,
        BillingCalculatorService $calculator,
        OrderNotificationDispatcher $notifier
    ): JsonResponse {
        $actor = $request->user();
        $validated = $request->validate([
            'client_uuid' => ['nullable', 'string', 'max:36'],
            'customer_id' => ['nullable', 'integer'],
            'walk_in_name' => ['nullable', 'string', 'max:150'],
            'walk_in_mobile' => ['nullable', 'string', 'max:30'],
            'items' => ['required', 'array', 'min:1'],
            'items.*.garment_item_id' => ['nullable', 'integer'],
            'items.*.service_type_id' => ['nullable', 'integer'],
            'items.*.garment_name' => ['required', 'string', 'max:100'],
            'items.*.service_name' => ['required', 'string', 'max:100'],
            'items.*.pricing_unit' => ['required', 'string', 'in:per_piece,per_kg'],
            'items.*.quantity' => ['required', 'numeric', 'gt:0'],
            'items.*.unit_rate' => ['required', 'numeric', 'min:0'],
            'items.*.notes' => ['nullable', 'string', 'max:255'],
            'discount_type' => ['nullable', 'string', 'in:fixed,percentage'],
            'discount_value' => ['nullable', 'numeric', 'min:0'],
            'payment_mode' => ['required', 'string', 'in:full,partial,pay_later'],
            'amount_paid' => ['nullable', 'numeric', 'min:0'],
            'payment_method' => ['nullable', 'string', 'in:cash,card,bank_transfer,ewallet,other'],
            'expected_collection_at' => ['nullable', 'date'],
            'special_instructions' => ['nullable', 'string', 'max:1000'],
        ]);

        $clientUuid = $validated['client_uuid'] ?? (string) Str::uuid();

        // Idempotency check if mobile app retried a timed-out HTTP request
        $existing = LaundryOrder::where('client_uuid', $clientUuid)->first();
        if ($existing) {
            return response()->json([
                'ok' => true,
                'duplicate_prevented' => true,
                'order' => $existing->load(['customer', 'items', 'payments']),
            ]);
        }

        $customer = null;
        if (! empty($validated['customer_id'])) {
            $customer = Customer::findOrFail($validated['customer_id']);
        }

        $order = DB::transaction(function () use ($actor, $validated, $clientUuid, $customer, $calculator): LaundryOrder {
            $lockedShop = Shop::where('id', $actor->shop_id)->lockForUpdate()->firstOrFail();
            $seq = $lockedShop->next_order_sequence;
            $lockedShop->update(['next_order_sequence' => $seq + 1]);

            $orderNumber = "{$lockedShop->order_prefix}-{$seq}";
            $invoiceNumber = sprintf('INV-%s-%06d', now()->format('Y'), $seq);

            // First compute grand total to handle 'full' payment mode automatically
            $previewCalc = $calculator->calculateOrderTotals(
                items: $validated['items'],
                discountType: $validated['discount_type'] ?? 'fixed',
                discountValue: (float) ($validated['discount_value'] ?? 0),
                vatEnabled: $lockedShop->vat_enabled,
                vatRate: (float) $lockedShop->vat_rate,
                amountPaid: 0,
                decimals: $lockedShop->currency_decimals
            );

            $effectivePaid = match ($validated['payment_mode']) {
                'full' => $previewCalc['total_amount'],
                'partial' => (float) ($validated['amount_paid'] ?? 0),
                default => 0.0,
            };

            $calc = $calculator->calculateOrderTotals(
                items: $validated['items'],
                discountType: $validated['discount_type'] ?? 'fixed',
                discountValue: (float) ($validated['discount_value'] ?? 0),
                vatEnabled: $lockedShop->vat_enabled,
                vatRate: (float) $lockedShop->vat_rate,
                amountPaid: $effectivePaid,
                decimals: $lockedShop->currency_decimals
            );

            $order = LaundryOrder::create([
                'shop_id' => $lockedShop->id,
                'client_uuid' => $clientUuid,
                'order_number' => $orderNumber,
                'invoice_number' => $invoiceNumber,
                'qr_code_value' => $orderNumber,
                'customer_id' => $customer?->id,
                'walk_in_name' => $customer ? null : ($validated['walk_in_name'] ?? 'Walk-in Customer'),
                'walk_in_mobile' => $customer ? null : ($validated['walk_in_mobile'] ?? null),
                'total_garments' => $calc['total_garments'],
                'total_weight_kg' => $calc['total_weight_kg'],
                'subtotal' => $calc['subtotal'],
                'discount_type' => $calc['discount_type'],
                'discount_value' => $calc['discount_value'],
                'discount_amount' => $calc['discount_amount'],
                'vat_rate' => $calc['vat_rate'],
                'vat_amount' => $calc['vat_amount'],
                'total_amount' => $calc['total_amount'],
                'amount_paid' => $calc['amount_paid'],
                'balance_due' => $calc['balance_due'],
                'payment_status' => $calc['payment_status'],
                'current_stage_code' => 'received',
                'expected_collection_at' => ! empty($validated['expected_collection_at'])
                    ? Carbon::parse($validated['expected_collection_at'])
                    : now()->addDay(),
                'special_instructions' => $validated['special_instructions'] ?? null,
                'created_offline' => false,
                'ordered_at' => now(),
                'created_by_user_id' => $actor->id,
            ]);

            foreach ($calc['lines'] as $line) {
                LaundryOrderItem::create([
                    'shop_id' => $lockedShop->id,
                    'order_id' => $order->id,
                    'garment_item_id' => $line['garment_item_id'] ?? null,
                    'service_type_id' => $line['service_type_id'] ?? null,
                    'garment_name' => $line['garment_name'],
                    'service_name' => $line['service_name'],
                    'pricing_unit' => $line['pricing_unit'],
                    'quantity' => $line['quantity'],
                    'unit_rate' => $line['unit_rate'],
                    'line_total' => $line['line_total'],
                    'notes' => $line['notes'] ?? null,
                ]);
            }

            OrderStatusHistory::create([
                'shop_id' => $lockedShop->id,
                'order_id' => $order->id,
                'from_stage_code' => null,
                'to_stage_code' => 'received',
                'changed_by_user_id' => $actor->id,
                'changed_at' => now(),
                'notes' => 'Order created via POS.',
            ]);

            if ($calc['amount_paid'] > 0) {
                Payment::create([
                    'shop_id' => $lockedShop->id,
                    'order_id' => $order->id,
                    'customer_id' => $customer?->id,
                    'client_uuid' => (string) Str::uuid(),
                    'transaction_type' => 'payment',
                    'payment_method' => $validated['payment_method'] ?? 'cash',
                    'amount' => $calc['amount_paid'],
                    'paid_at' => now(),
                    'recorded_by_user_id' => $actor->id,
                ]);
            }

            AuditLog::record($lockedShop->id, $actor->id, $actor->role, 'order.created', 'laundry_order', (string) $order->id, [
                'order_number' => $orderNumber,
                'total_amount' => $calc['total_amount'],
            ]);

            return $order;
        });

        // Dispatch automatic WhatsApp / SMS "Order Received" notification
        $notifier->queueOrderNotification($order, 'order_received');

        return response()->json([
            'ok' => true,
            'order' => $order->load(['customer', 'items', 'payments']),
        ], 201);
    }

    public function show(int $id): JsonResponse
    {
        $order = LaundryOrder::with(['shop', 'customer', 'items', 'statusHistory', 'payments', 'notifications'])
            ->findOrFail($id);

        return response()->json([
            'ok' => true,
            'order' => $order,
            'receipt' => $this->buildReceiptPayload($order),
        ]);
    }

    public function updateStatus(
        Request $request,
        int $id,
        OrderNotificationDispatcher $notifier
    ): JsonResponse {
        $actor = $request->user();
        $order = LaundryOrder::findOrFail($id);

        $validated = $request->validate([
            'to_stage_code' => ['required', 'string', 'max:40'],
            'notes' => ['nullable', 'string', 'max:255'],
        ]);

        $stage = WorkflowStage::where('code', $validated['to_stage_code'])->first();
        if (! $stage) {
            return response()->json([
                'ok' => false,
                'code' => 'INVALID_WORKFLOW_STAGE',
                'message' => 'Selected workflow stage is not configured for this shop.',
            ], 422);
        }

        $previousStage = $order->current_stage_code;
        $order->update([
            'current_stage_code' => $stage->code,
            'delivered_at' => $stage->code === 'delivered' ? now() : $order->delivered_at,
        ]);

        OrderStatusHistory::create([
            'shop_id' => $actor->shop_id,
            'order_id' => $order->id,
            'from_stage_code' => $previousStage,
            'to_stage_code' => $stage->code,
            'changed_by_user_id' => $actor->id,
            'changed_at' => now(),
            'notes' => $validated['notes'] ?? null,
        ]);

        AuditLog::record($actor->shop_id, $actor->id, $actor->role, 'order.status_updated', 'laundry_order', (string) $order->id, [
            'from' => $previousStage,
            'to' => $stage->code,
        ]);

        // Automatically dispatch WhatsApp / SMS notification if this stage triggers one (e.g., 'ready' -> 'order_ready')
        $notificationLog = null;
        if ($previousStage !== $stage->code && ! empty($stage->triggers_notification)) {
            $notificationLog = $notifier->queueOrderNotification($order, $stage->triggers_notification);
        }

        return response()->json([
            'ok' => true,
            'order' => $order->fresh(['customer', 'items', 'statusHistory']),
            'notification_queued' => $notificationLog !== null,
        ]);
    }

    private function buildReceiptPayload(LaundryOrder $order): array
    {
        $shop = $order->shop;

        return [
            'shop_name' => $shop->name,
            'shop_phone' => $shop->phone,
            'shop_address' => $shop->address,
            'vat_registration_number' => $shop->vat_registration_number,
            'currency_code' => $shop->currency_code,
            'currency_decimals' => $shop->currency_decimals,
            'paper_width_mm' => $shop->receipt_width_mm,
            'order_number' => $order->order_number,
            'invoice_number' => $order->invoice_number,
            'qr_code_value' => $order->qr_code_value,
            'customer_name' => $order->customerDisplayName(),
            'customer_mobile' => $order->recipientMobile(),
            'ordered_at' => $order->ordered_at?->toIso8601String(),
            'expected_collection_at' => $order->expected_collection_at?->toIso8601String(),
            'items' => $order->items->map(fn ($i) => [
                'garment_name' => $i->garment_name,
                'service_name' => $i->service_name,
                'pricing_unit' => $i->pricing_unit,
                'quantity' => $i->quantity,
                'unit_rate' => $i->unit_rate,
                'line_total' => $i->line_total,
            ]),
            'subtotal' => $order->subtotal,
            'discount_amount' => $order->discount_amount,
            'vat_rate' => $order->vat_rate,
            'vat_amount' => $order->vat_amount,
            'total_amount' => $order->total_amount,
            'amount_paid' => $order->amount_paid,
            'balance_due' => $order->balance_due,
            'payment_status' => $order->payment_status,
            'footer_note' => $shop->receipt_footer_note,
        ];
    }
}
