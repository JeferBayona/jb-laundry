<?php

namespace App\Services;

use App\Models\GarmentItem;
use App\Models\GarmentPrice;
use App\Models\MessageTemplate;
use App\Models\ServiceType;
use App\Models\Shop;
use App\Models\ShopMessagingCredential;
use App\Models\ShopSubscription;
use App\Models\SubscriptionPlan;
use App\Models\User;
use App\Models\WorkflowStage;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;

class ShopProvisioningService
{
    public function provisionNewShop(array $data): array
    {
        return DB::transaction(function () use ($data): array {
            $currencyCode = strtoupper($data['currency_code'] ?? 'PHP');
            $currencies = config('subscriptions.currencies', []);
            $decimals = $currencies[$currencyCode]['decimals'] ?? ($currencyCode === 'OMR' ? 3 : 2);

            $shop = Shop::create([
                'uuid' => (string) Str::uuid(),
                'name' => $data['shop_name'],
                'order_prefix' => strtoupper($data['order_prefix'] ?? 'JB'),
                'next_order_sequence' => 1001,
                'owner_name' => $data['owner_name'],
                'phone' => $data['mobile'],
                'email' => $data['email'] ?? null,
                'address' => $data['address'] ?? null,
                'currency_code' => $currencyCode,
                'currency_decimals' => $decimals,
                'vat_enabled' => (bool) ($data['vat_enabled'] ?? true),
                'vat_rate' => (float) ($data['vat_rate'] ?? ($currencyCode === 'OMR' ? 5.0 : 12.0)),
                'vat_registration_number' => $data['vat_registration_number'] ?? null,
                'default_locale' => $data['default_locale'] ?? 'en',
                'receipt_width_mm' => (int) ($data['receipt_width_mm'] ?? 58),
                'receipt_footer_note' => 'Simple Billing. Smart Tracking. Better Business. — Powered by LaundryExpress POS',
                'is_active' => true,
            ]);

            $owner = User::withoutGlobalScopes()->create([
                'shop_id' => $shop->id,
                'is_platform_admin' => false,
                'name' => $data['owner_name'],
                'mobile' => $data['mobile'],
                'email' => $data['email'] ?? null,
                'password' => Hash::make($data['password']),
                'role' => User::ROLE_OWNER,
                'locale' => $shop->default_locale,
                'is_active' => true,
            ]);

            $plan = isset($data['plan_id'])
                ? SubscriptionPlan::findOrFail($data['plan_id'])
                : SubscriptionPlan::where('code', 'starter')->firstOrFail();

            $trialDays = (int) config('subscriptions.free_trial_days', 14);
            $graceDays = (int) config('subscriptions.grace_period_days', 7);
            $startsAt = now();
            $expiresAt = (clone $startsAt)->addDays($trialDays);
            $graceEndsAt = (clone $expiresAt)->addDays($graceDays);

            $subscription = ShopSubscription::withoutGlobalScopes()->create([
                'shop_id' => $shop->id,
                'plan_id' => $plan->id,
                'billing_cycle' => 'trial',
                'status' => ShopSubscription::STATUS_TRIALING,
                'starts_at' => $startsAt,
                'expires_at' => $expiresAt,
                'grace_ends_at' => $graceEndsAt,
                'currency_code' => $currencyCode,
                'amount_paid' => 0,
                'activated_by_user_id' => $owner->id,
                'notes' => "{$trialDays}-day free trial activated on registration.",
            ]);

            $this->seedDefaultWorkflowStages($shop);
            $this->seedDefaultCatalog($shop, $currencyCode);
            $this->seedDefaultMessaging($shop);

            return [
                'shop' => $shop,
                'owner' => $owner,
                'subscription' => $subscription,
            ];
        });
    }

    private function seedDefaultWorkflowStages(Shop $shop): void
    {
        $stages = [
            ['code' => 'received',   'en' => 'Received',             'ar' => 'تم الاستلام',     'color' => '#2563EB', 'seq' => 1, 'notif' => 'order_received', 'term' => false],
            ['code' => 'processing', 'en' => 'Processing',           'ar' => 'قيد المعالجة',    'color' => '#7C3AED', 'seq' => 2, 'notif' => null,             'term' => false],
            ['code' => 'washing',    'en' => 'Washing',              'ar' => 'قيد الغسيل',      'color' => '#0891B2', 'seq' => 3, 'notif' => null,             'term' => false],
            ['code' => 'ironing',    'en' => 'Ironing',              'ar' => 'قيد الكي',        'color' => '#D97706', 'seq' => 4, 'notif' => null,             'term' => false],
            ['code' => 'ready',      'en' => 'Ready for Collection', 'ar' => 'جاهز للاستلام',   'color' => '#16A34A', 'seq' => 5, 'notif' => 'order_ready',    'term' => false],
            ['code' => 'delivered',  'en' => 'Delivered',            'ar' => 'تم التسليم',      'color' => '#475569', 'seq' => 6, 'notif' => null,             'term' => true],
        ];

        foreach ($stages as $s) {
            WorkflowStage::withoutGlobalScopes()->create([
                'shop_id' => $shop->id,
                'code' => $s['code'],
                'name_en' => $s['en'],
                'name_ar' => $s['ar'],
                'color_hex' => $s['color'],
                'sequence_order' => $s['seq'],
                'triggers_notification' => $s['notif'],
                'is_terminal' => $s['term'],
                'is_active' => true,
            ]);
        }
    }

    private function seedDefaultCatalog(Shop $shop, string $currencyCode): void
    {
        $isOmr = $currencyCode === 'OMR';

        $washIron = ServiceType::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'name_en' => 'Washing and Ironing',
            'name_ar' => 'غسيل وكي',
            'pricing_unit' => 'per_piece',
            'sort_order' => 1,
        ]);

        $washOnly = ServiceType::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'name_en' => 'Washing',
            'name_ar' => 'غسيل فقط',
            'pricing_unit' => 'per_piece',
            'sort_order' => 2,
        ]);

        $washByKilo = ServiceType::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'name_en' => 'Wash, Dry & Fold (Per Kilo)',
            'name_ar' => 'غسيل وتجفيف وطي (بالكيلو)',
            'pricing_unit' => 'per_kg',
            'sort_order' => 3,
        ]);

        $dryClean = ServiceType::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'name_en' => 'Dry Cleaning',
            'name_ar' => 'تنظيف جاف',
            'pricing_unit' => 'per_piece',
            'sort_order' => 4,
        ]);

        $garments = [
            ['en' => 'Regular Load (Kg)', 'ar' => 'ملابس عادية (كجم)', 'icon' => 'scale',    'svc' => $washByKilo, 'unit' => 'per_kg',    'php' => 25.00,  'omr' => 0.500],
            ['en' => 'Shirt',             'ar' => 'قميص',              'icon' => 'shirt',    'svc' => $washIron,   'unit' => 'per_piece', 'php' => 35.00,  'omr' => 0.300],
            ['en' => 'Trousers',          'ar' => 'بنطلون',            'icon' => 'trousers', 'svc' => $washIron,   'unit' => 'per_piece', 'php' => 40.00,  'omr' => 0.300],
            ['en' => 'Abaya',             'ar' => 'عباية',             'icon' => 'abaya',    'svc' => $washOnly,   'unit' => 'per_piece', 'php' => 90.00,  'omr' => 0.800],
            ['en' => 'Kandura / Thobe',   'ar' => 'كندورة / ثوب',      'icon' => 'kandura',  'svc' => $washIron,   'unit' => 'per_piece', 'php' => 85.00,  'omr' => 0.500],
            ['en' => 'Blanket',           'ar' => 'بطانية',            'icon' => 'blanket',  'svc' => $washOnly,   'unit' => 'per_piece', 'php' => 180.00, 'omr' => 1.500],
            ['en' => 'Bedsheet',          'ar' => 'ملاءة سرير',        'icon' => 'bedsheet', 'svc' => $washOnly,   'unit' => 'per_piece', 'php' => 100.00, 'omr' => 0.700],
            ['en' => 'Suit (2-Piece)',    'ar' => 'بدلة رسمية',        'icon' => 'suit',     'svc' => $dryClean,   'unit' => 'per_piece', 'php' => 350.00, 'omr' => 2.500],
        ];

        foreach ($garments as $idx => $g) {
            $garment = GarmentItem::withoutGlobalScopes()->create([
                'shop_id' => $shop->id,
                'name_en' => $g['en'],
                'name_ar' => $g['ar'],
                'icon_key' => $g['icon'],
                'sort_order' => $idx + 1,
                'is_active' => true,
            ]);

            GarmentPrice::withoutGlobalScopes()->create([
                'shop_id' => $shop->id,
                'garment_item_id' => $garment->id,
                'service_type_id' => $g['svc']->id,
                'pricing_unit' => $g['unit'],
                'rate' => $isOmr ? $g['omr'] : $g['php'],
                'is_active' => true,
            ]);
        }
    }

    private function seedDefaultMessaging(Shop $shop): void
    {
        ShopMessagingCredential::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'whatsapp_enabled' => false,
            'sms_enabled' => false,
            'sms_fallback_on_whatsapp_fail' => true,
            'sms_driver' => 'semaphore',
            'auto_send_order_received' => true,
            'auto_send_order_ready' => true,
            'auto_send_payment_reminder' => false,
            'connection_status' => 'not_configured',
        ]);

        $defaults = config('messaging.default_templates', []);
        foreach ($defaults as $eventType => $cfg) {
            foreach (['en', 'ar'] as $locale) {
                foreach (['whatsapp', 'sms'] as $channel) {
                    MessageTemplate::withoutGlobalScopes()->create([
                        'shop_id' => $shop->id,
                        'event_type' => $eventType,
                        'locale' => $locale,
                        'channel' => $channel,
                        'meta_template_name' => $channel === 'whatsapp' ? ($cfg['meta_template_name'] ?? null) : null,
                        'meta_approval_status' => 'approved',
                        'body_text' => $cfg[$locale],
                        'is_active' => true,
                    ]);
                }
            }
        }
    }
}
