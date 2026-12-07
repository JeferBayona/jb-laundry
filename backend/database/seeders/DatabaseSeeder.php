<?php

namespace Database\Seeders;

use App\Models\Shop;
use App\Models\SubscriptionPlan;
use App\Models\User;
use App\Services\ShopProvisioningService;
use Illuminate\Database\Seeder;
use Illuminate\Support\Facades\Hash;

class DatabaseSeeder extends Seeder
{
    public function run(): void
    {
        $starter = SubscriptionPlan::updateOrCreate(
            ['code' => 'starter'],
            [
                'name' => 'Starter',
                'description' => 'For single neighborhood laundry shops (1-2 employee accounts).',
                'monthly_price_omr' => 5.000,
                'annual_price_omr' => 50.000,
                'monthly_price_php' => 699.000,
                'annual_price_php' => 6990.000,
                'monthly_price_usd' => 13.000,
                'annual_price_usd' => 130.000,
                'max_employees' => 2,
                'monthly_whatsapp_quota' => 250,
                'monthly_sms_quota' => 100,
                'has_offline_mode' => true,
                'has_advanced_reports' => false,
                'has_priority_support' => false,
                'is_active' => true,
            ]
        );

        $standard = SubscriptionPlan::updateOrCreate(
            ['code' => 'standard'],
            [
                'name' => 'Standard',
                'description' => 'For growing laundry & dry-cleaning businesses (up to 5 employee accounts & advanced reports).',
                'monthly_price_omr' => 8.000,
                'annual_price_omr' => 80.000,
                'monthly_price_php' => 1199.000,
                'annual_price_php' => 11990.000,
                'monthly_price_usd' => 21.000,
                'annual_price_usd' => 210.000,
                'max_employees' => 5,
                'monthly_whatsapp_quota' => 1000,
                'monthly_sms_quota' => 400,
                'has_offline_mode' => true,
                'has_advanced_reports' => true,
                'has_priority_support' => true,
                'is_active' => true,
            ]
        );

        // JB Technologies Super Administrator
        User::withoutGlobalScopes()->updateOrCreate(
            ['mobile' => '+10000000001', 'shop_id' => null],
            [
                'name' => 'JB Technologies Platform Admin',
                'email' => 'admin@jbtechnologies.com',
                'password' => Hash::make('JBAdmin@2026!'),
                'role' => 'platform_admin',
                'is_platform_admin' => true,
                'is_active' => true,
            ]
        );

        // Demo Shop A (Philippines - PHP currency) & Demo Shop B (Oman - OMR currency & Arabic/English)
        $provisioner = app(ShopProvisioningService::class);

        if (! Shop::where('phone', '+639171234567')->exists()) {
            $provisioner->provisionNewShop([
                'shop_name' => 'JB FreshSpin Laundry Manila',
                'owner_name' => 'Juan Dela Cruz',
                'mobile' => '+639171234567',
                'email' => 'juan@freshspin.ph',
                'password' => 'Owner@12345',
                'address' => '142 Katipunan Ave, Quezon City, Metro Manila',
                'currency_code' => 'PHP',
                'vat_rate' => 12.0,
                'default_locale' => 'en',
                'plan_id' => $standard->id,
            ]);
        }

        if (! Shop::where('phone', '+96891234567')->exists()) {
            $provisioner->provisionNewShop([
                'shop_name' => 'JB Al-Noor Laundry Muscat',
                'owner_name' => 'Salim Al-Harthy',
                'mobile' => '+96891234567',
                'email' => 'salim@alnoorlaundry.om',
                'password' => 'Owner@12345',
                'address' => 'Al Khuwair St 33, Muscat, Oman',
                'currency_code' => 'OMR',
                'vat_rate' => 5.0,
                'default_locale' => 'ar',
                'plan_id' => $starter->id,
            ]);
        }
    }
}
