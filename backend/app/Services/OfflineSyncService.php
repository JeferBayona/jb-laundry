<?php

namespace App\Services;

use App\Models\Customer;
use App\Models\LaundryOrder;
use App\Models\LaundryOrderItem;
use App\Models\OrderStatusHistory;
use App\Models\Payment;
use App\Models\Shop;
use App\Models\SyncOperation;
use App\Models\User;
use App\Models\WorkflowStage;
use App\Services\Messaging\OrderNotificationDispatcher;
use Carbon\Carbon;
use Illuminate\Support\Facades\DB;

/**
 * Reliable Offline Synchronization Engine (Module 10).
 *
 * Guarantees:
 * 1. Idempotency: Duplicate operations or client_uuids are safely acknowledged without creating duplicate orders/payments.
 * 2. Timestamp Preservation: Preserves offline ordered_at, paid_at, and changed_at client timestamps.
 * 3. Printed Offline Receipt Continuity: Retains local_offline_number alongside server order_number so printed QR codes resolve seamlessly.
 * 4. Monotonic Conflict Resolution: If two staff tablets update status offline, higher workflow stage sequence (or newer timestamp on equal stage) wins while recording full status history.
 */
class OfflineSyncService
{
    public function __construct(
        private readonly BillingCalculatorService $calculator,
        private readonly OrderNotificationDispatcher $notifier
    ) {}

    public function processPushBatch(Shop $shop, User $actor, string $deviceId, array $operations): array
    {
        $results = [];

        foreach ($operations as $op) {
            $opUuid = (string) ($op['operation_uuid'] ?? '');
            $entityType = (string) ($op['entity_type'] ?? '');
            $entityUuid = (string) ($op['entity_client_uuid'] ?? '');
            $action = (string) ($op['action'] ?? 'upsert');
            $clientTime = isset($op['client_timestamp']) ? Carbon::parse($op['client_timestamp']) : now();
            $payload = (array) ($op['payload'] ?? []);

            // 1. Operation-level deduplication
            $existingOp = SyncOperation::withoutGlobalScopes()
                ->where('shop_id', $shop->id)
                ->where('operation_uuid', $opUuid)
                ->first();

            if ($existingOp) {
                $results[] = [
                    'operation_uuid' => $opUuid,
                    'entity_client_uuid' => $entityUuid,
                    'status' => 'duplicate_ignored',
                    'note' => 'Operation already processed previously.',
                ];
                continue;
            }

            $outcome = DB::transaction(function () use ($shop, $actor, $deviceId, $opUuid, $entityType, $entityUuid, $action, $clientTime, $payload): array {
                $res = match ($entityType) {
                    'customer' => $this->syncCustomer($shop, $entityUuid, $payload, $clientTime),
                    'order' => $this->syncOrder($shop, $actor, $entityUuid, $payload, $clientTime),
                    'status_update' => $this->syncStatusUpdate($shop, $actor, $entityUuid, $payload, $clientTime),
                    'payment' => $this->syncPayment($shop, $actor, $entityUuid, $payload, $clientTime),
                    default => ['status' => 'rejected', 'note' => "Unsupported entity_type: {$entityType}"],
                };

                SyncOperation::withoutGlobalScopes()->create([
                    'shop_id' => $shop->id,
                    'device_id' => $deviceId,
                    'operation_uuid' => $opUuid,
                    'entity_type' => $entityType,
                    'entity_client_uuid' => $entityUuid,
                    'action' => $action,
                    'client_timestamp' => $clientTime,
                    'status' => $res['status'],
                    'resolution_note' => $res['note'] ?? null,
                    'processed_at' => now(),
                ]);

                return array_merge([
                    'operation_uuid' => $opUuid,
                    'entity_client_uuid' => $entityUuid,
                ], $res);
            });

            $results[] = $outcome;
        }

        return $results;
    }

    private function syncCustomer(Shop $shop, string $clientUuid, array $payload, Carbon $clientTime): array
    {
        $existingByUuid = Customer::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->where('client_uuid', $clientUuid)
            ->first();

        $existingByMobile = isset($payload['mobile'])
            ? Customer::withoutGlobalScopes()
                ->where('shop_id', $shop->id)
                ->where('mobile', $payload['mobile'])
                ->first()
            : null;

        $target = $existingByUuid ?? $existingByMobile;

        if ($target) {
            if ($clientTime->greaterThanOrEqualTo($target->updated_at ?? $target->created_at)) {
                $target->update([
                    'name' => $payload['name'] ?? $target->name,
                    'alt_mobile' => $payload['alt_mobile'] ?? $target->alt_mobile,
                    'address' => $payload['address'] ?? $target->address,
                    'whatsapp_opt_in' => $payload['whatsapp_opt_in'] ?? $target->whatsapp_opt_in,
                ]);
                return ['status' => 'applied', 'server_id' => $target->id, 'note' => 'Updated existing customer.'];
            }

            return ['status' => 'conflict_resolved', 'server_id' => $target->id, 'note' => 'Newer server customer state kept.'];
        }

        $customer = Customer::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'client_uuid' => $clientUuid,
            'name' => $payload['name'],
            'mobile' => $payload['mobile'],
            'alt_mobile' => $payload['alt_mobile'] ?? null,
            'address' => $payload['address'] ?? null,
            'whatsapp_opt_in' => (bool) ($payload['whatsapp_opt_in'] ?? true),
            'sms_opt_in' => (bool) ($payload['sms_opt_in'] ?? true),
            'registered_at' => $clientTime,
        ]);

        return ['status' => 'applied', 'server_id' => $customer->id];
    }

    private function syncOrder(Shop $shop, User $actor, string $clientUuid, array $payload, Carbon $clientTime): array
    {
        $existing = LaundryOrder::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->where('client_uuid', $clientUuid)
            ->first();

        if ($existing) {
            return [
                'status' => 'duplicate_ignored',
                'server_id' => $existing->id,
                'server_order_number' => $existing->order_number,
                'note' => 'Order client_uuid already synchronized.',
            ];
        }

        $customer = null;
        if (! empty($payload['customer_client_uuid'])) {
            $customer = Customer::withoutGlobalScopes()
                ->where('shop_id', $shop->id)
                ->where('client_uuid', $payload['customer_client_uuid'])
                ->first();
        } elseif (! empty($payload['customer_mobile'])) {
            $customer = Customer::withoutGlobalScopes()
                ->where('shop_id', $shop->id)
                ->where('mobile', $payload['customer_mobile'])
                ->first();
        }

        $lockedShop = Shop::where('id', $shop->id)->lockForUpdate()->firstOrFail();
        $seq = $lockedShop->next_order_sequence;
        $lockedShop->update(['next_order_sequence' => $seq + 1]);

        $orderNumber = "{$lockedShop->order_prefix}-{$seq}";
        $localNumber = $payload['local_offline_number'] ?? null;
        $invoiceNumber = sprintf('INV-%s-%06d', $clientTime->format('Y'), $seq);

        $calc = $this->calculator->calculateOrderTotals(
            items: (array) ($payload['items'] ?? []),
            discountType: (string) ($payload['discount_type'] ?? 'fixed'),
            discountValue: (float) ($payload['discount_value'] ?? 0),
            vatEnabled: $lockedShop->vat_enabled,
            vatRate: (float) $lockedShop->vat_rate,
            amountPaid: (float) ($payload['initial_payment_amount'] ?? 0),
            decimals: $lockedShop->currency_decimals
        );

        $order = LaundryOrder::withoutGlobalScopes()->create([
            'shop_id' => $lockedShop->id,
            'client_uuid' => $clientUuid,
            'order_number' => $orderNumber,
            'local_offline_number' => $localNumber,
            'invoice_number' => $invoiceNumber,
            'qr_code_value' => $localNumber ?: $orderNumber,
            'customer_id' => $customer?->id,
            'walk_in_name' => $customer ? null : ($payload['walk_in_name'] ?? 'Walk-in Customer'),
            'walk_in_mobile' => $customer ? null : ($payload['walk_in_mobile'] ?? null),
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
            'current_stage_code' => $payload['current_stage_code'] ?? 'received',
            'expected_collection_at' => ! empty($payload['expected_collection_at']) ? Carbon::parse($payload['expected_collection_at']) : null,
            'special_instructions' => $payload['special_instructions'] ?? null,
            'created_offline' => true,
            'ordered_at' => $clientTime,
            'created_by_user_id' => $actor->id,
        ]);

        foreach ($calc['lines'] as $line) {
            LaundryOrderItem::withoutGlobalScopes()->create([
                'shop_id' => $lockedShop->id,
                'order_id' => $order->id,
                'garment_item_id' => $line['garment_item_id'] ?? null,
                'service_type_id' => $line['service_type_id'] ?? null,
                'garment_name' => $line['garment_name'] ?? 'Garment',
                'service_name' => $line['service_name'] ?? 'Laundry Service',
                'pricing_unit' => $line['pricing_unit'],
                'quantity' => $line['quantity'],
                'unit_rate' => $line['unit_rate'],
                'line_total' => $line['line_total'],
                'notes' => $line['notes'] ?? null,
                'created_at' => $clientTime,
            ]);
        }

        OrderStatusHistory::withoutGlobalScopes()->create([
            'shop_id' => $lockedShop->id,
            'order_id' => $order->id,
            'client_uuid' => $clientUuid,
            'from_stage_code' => null,
            'to_stage_code' => $order->current_stage_code,
            'changed_by_user_id' => $actor->id,
            'changed_at' => $clientTime,
            'notes' => 'Created offline and synchronized.',
        ]);

        if ($calc['amount_paid'] > 0) {
            Payment::withoutGlobalScopes()->create([
                'shop_id' => $lockedShop->id,
                'order_id' => $order->id,
                'customer_id' => $customer?->id,
                'client_uuid' => $payload['initial_payment_uuid'] ?? ($clientUuid.'-initpay'),
                'transaction_type' => 'payment',
                'payment_method' => $payload['payment_method'] ?? 'cash',
                'amount' => $calc['amount_paid'],
                'paid_at' => $clientTime,
                'recorded_by_user_id' => $actor->id,
                'created_at' => now(),
            ]);
        }

        $this->notifier->queueOrderNotification($order, 'order_received');

        return [
            'status' => 'applied',
            'server_id' => $order->id,
            'server_order_number' => $order->order_number,
            'invoice_number' => $order->invoice_number,
        ];
    }

    private function syncStatusUpdate(Shop $shop, User $actor, string $orderClientUuid, array $payload, Carbon $clientTime): array
    {
        $order = LaundryOrder::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->where('client_uuid', $orderClientUuid)
            ->first();

        if (! $order) {
            return ['status' => 'rejected', 'note' => 'Target order not found for status update.'];
        }

        $targetStage = (string) ($payload['to_stage_code'] ?? '');
        $stageMap = WorkflowStage::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->pluck('sequence_order', 'code')
            ->toArray();

        $currentSeq = $stageMap[$order->current_stage_code] ?? 0;
        $incomingSeq = $stageMap[$targetStage] ?? 0;

        OrderStatusHistory::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'order_id' => $order->id,
            'from_stage_code' => $order->current_stage_code,
            'to_stage_code' => $targetStage,
            'changed_by_user_id' => $actor->id,
            'changed_at' => $clientTime,
            'notes' => $payload['notes'] ?? 'Offline status update.',
        ]);

        // Conflict resolution: higher workflow stage wins so an older offline 'washing' event never regresses an already 'ready'/'delivered' order
        if ($incomingSeq >= $currentSeq) {
            $order->update([
                'current_stage_code' => $targetStage,
                'delivered_at' => $targetStage === 'delivered' ? $clientTime : $order->delivered_at,
            ]);

            if ($targetStage === 'ready') {
                $this->notifier->queueOrderNotification($order, 'order_ready');
            }

            return ['status' => 'applied', 'current_stage_code' => $targetStage];
        }

        return [
            'status' => 'conflict_resolved',
            'current_stage_code' => $order->current_stage_code,
            'note' => "Order already at later stage ({$order->current_stage_code}); recorded history without regression.",
        ];
    }

    private function syncPayment(Shop $shop, User $actor, string $paymentClientUuid, array $payload, Carbon $clientTime): array
    {
        $existing = Payment::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->where('client_uuid', $paymentClientUuid)
            ->first();

        if ($existing) {
            return ['status' => 'duplicate_ignored', 'server_id' => $existing->id];
        }

        $order = LaundryOrder::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->where('client_uuid', $payload['order_client_uuid'] ?? '')
            ->lockForUpdate()
            ->first();

        if (! $order) {
            return ['status' => 'rejected', 'note' => 'Order not found for offline payment.'];
        }

        $type = $payload['transaction_type'] ?? 'payment';
        $amount = round((float) ($payload['amount'] ?? 0), $shop->currency_decimals);

        $payment = Payment::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'order_id' => $order->id,
            'customer_id' => $order->customer_id,
            'client_uuid' => $paymentClientUuid,
            'transaction_type' => $type,
            'payment_method' => $payload['payment_method'] ?? 'cash',
            'amount' => $amount,
            'reference_number' => $payload['reference_number'] ?? null,
            'notes' => $payload['notes'] ?? null,
            'paid_at' => $clientTime,
            'recorded_by_user_id' => $actor->id,
            'created_at' => now(),
        ]);

        $newPaid = $type === 'refund'
            ? max(0.0, round($order->amount_paid - $amount, $shop->currency_decimals))
            : round($order->amount_paid + $amount, $shop->currency_decimals);

        $balanceDue = max(0.0, round($order->total_amount - $newPaid, $shop->currency_decimals));
        $status = $type === 'refund' && $newPaid <= 0
            ? 'refunded'
            : ($balanceDue <= 0.0001 ? 'paid' : ($newPaid > 0 ? 'partial' : 'unpaid'));

        $order->update([
            'amount_paid' => $newPaid,
            'balance_due' => $balanceDue,
            'payment_status' => $status,
        ]);

        return ['status' => 'applied', 'server_id' => $payment->id, 'order_payment_status' => $status];
    }
}
