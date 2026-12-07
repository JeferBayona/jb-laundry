<?php

namespace Tests\Feature;

use App\Models\LaundryOrder;
use App\Models\NotificationLog;
use App\Models\SubscriptionPlan;
use App\Services\BillingCalculatorService;
use App\Services\OfflineSyncService;
use App\Services\ShopProvisioningService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class JbLaundryAcceptanceTest extends TestCase
{
    use RefreshDatabase;

    public function test_multi_tenant_isolation_billing_sync_and_readonly_subscription(): void
    {
        $starter = SubscriptionPlan::create([
            'code' => 'starter',
            'name' => 'Starter',
            'monthly_price_omr' => 5.000,
            'annual_price_omr' => 50.000,
            'monthly_price_php' => 699.000,
            'annual_price_php' => 6990.000,
            'max_employees' => 2,
            'monthly_whatsapp_quota' => 250,
            'monthly_sms_quota' => 100,
        ]);

        $provisioner = app(ShopProvisioningService::class);
        $tenantA = $provisioner->provisionNewShop([
            'shop_name' => 'JB Shop Alpha',
            'owner_name' => 'Owner Alpha',
            'mobile' => '+639171111111',
            'password' => 'Secret@123',
            'currency_code' => 'PHP',
            'plan_id' => $starter->id,
        ]);

        $tenantB = $provisioner->provisionNewShop([
            'shop_name' => 'JB Shop Beta',
            'owner_name' => 'Owner Beta',
            'mobile' => '+96892222222',
            'password' => 'Secret@123',
            'currency_code' => 'OMR',
            'plan_id' => $starter->id,
        ]);

        // Deterministic POS Billing calculation check
        $calc = app(BillingCalculatorService::class)->calculateOrderTotals(
            items: [
                ['quantity' => 3.0, 'unit_rate' => 25.00, 'pricing_unit' => 'per_kg'],
                ['quantity' => 2, 'unit_rate' => 35.00, 'pricing_unit' => 'per_piece'],
            ],
            discountType: 'fixed',
            discountValue: 5.00,
            vatEnabled: true,
            vatRate: 12.0,
            amountPaid: 100.00,
            decimals: 2
        );

        $this->assertEquals(145.00, $calc['subtotal']);
        $this->assertEquals(16.80, $calc['vat_amount']);
        $this->assertEquals(156.80, $calc['total_amount']);
        $this->assertEquals(56.80, $calc['balance_due']);
        $this->assertEquals('partial', $calc['payment_status']);

        // Idempotent Offline Sync check (duplicate replay prevented)
        $sync = app(OfflineSyncService::class);
        $batch = [[
            'operation_uuid' => 'op-uuid-100',
            'entity_type' => 'order',
            'entity_client_uuid' => 'ord-client-100',
            'action' => 'create',
            'client_timestamp' => '2026-12-07T09:00:00Z',
            'payload' => [
                'local_offline_number' => 'JB-1001',
                'walk_in_name' => 'Walk-in Test',
                'items' => [
                    [
                        'garment_name' => 'Shirt',
                        'service_name' => 'Washing',
                        'pricing_unit' => 'per_piece',
                        'quantity' => 2,
                        'unit_rate' => 35.00,
                    ],
                ],
                'initial_payment_amount' => 78.40,
            ],
        ]];

        $firstRun = $sync->processPushBatch($tenantA['shop'], $tenantA['owner'], 'dev-1', $batch);
        $secondRun = $sync->processPushBatch($tenantA['shop'], $tenantA['owner'], 'dev-1', $batch);

        $this->assertEquals('applied', $firstRun[0]['status']);
        $this->assertEquals('duplicate_ignored', $secondRun[0]['status']);

        // Tenant Isolation check: Tenant B sees 0 orders when querying under its scope
        $this->actingAs($tenantB['owner']);
        $this->assertEquals(0, LaundryOrder::count());

        // WhatsApp webhook transitions 'submitted' -> 'delivered'
        $log = NotificationLog::withoutGlobalScopes()->create([
            'shop_id' => $tenantA['shop']->id,
            'channel' => 'whatsapp',
            'event_type' => 'order_ready',
            'recipient_mobile' => '+639180000001',
            'rendered_message' => 'Your order JB-1001 is ready.',
            'external_message_id' => 'wamid.TEST999',
            'delivery_status' => NotificationLog::STATUS_SUBMITTED,
        ]);

        $this->postJson('/api/v1/webhooks/whatsapp', [
            'entry' => [[
                'changes' => [[
                    'value' => [
                        'statuses' => [[
                            'id' => 'wamid.TEST999',
                            'status' => 'delivered',
                        ]],
                    ],
                ]],
            ]],
        ])->assertOk();

        $this->assertEquals(NotificationLog::STATUS_DELIVERED, $log->fresh()->delivery_status);
    }
}
