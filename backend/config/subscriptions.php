<?php

return [
    'free_trial_days' => (int) env('SUBSCRIPTION_FREE_TRIAL_DAYS', 14),
    'grace_period_days' => (int) env('SUBSCRIPTION_GRACE_PERIOD_DAYS', 7),
    'reminder_days_before_expiry' => array_map(
        'intval',
        explode(',', env('SUBSCRIPTION_EXPIRY_REMINDER_DAYS', '7,3,1'))
    ),

    /*
     * Critical JB Technologies Business Rule:
     * Expired subscriptions transition to 'expired_readonly' after the grace period.
     * Shop owners retain read-only access to historical invoices, orders, customers,
     * and data export, while creating new orders or modifying records is blocked
     * until renewal payment is confirmed.
     */
    'allow_readonly_when_expired' => true,

    'currencies' => [
        'PHP' => ['symbol' => '₱', 'decimals' => 2, 'name' => 'Philippine Peso'],
        'OMR' => ['symbol' => 'OMR', 'decimals' => 3, 'name' => 'Omani Rial'],
        'USD' => ['symbol' => '$', 'decimals' => 2, 'name' => 'US Dollar'],
        'AED' => ['symbol' => 'AED', 'decimals' => 2, 'name' => 'UAE Dirham'],
        'SAR' => ['symbol' => 'SAR', 'decimals' => 2, 'name' => 'Saudi Riyal'],
    ],

    'plans' => [
        'starter' => [
            'code' => 'starter',
            'name' => 'Starter Plan',
            'pricing' => [
                'OMR' => ['monthly' => 5.000, 'annual' => 50.000],
                'PHP' => ['monthly' => 699.00, 'annual' => 6990.00],
                'USD' => ['monthly' => 13.00, 'annual' => 130.00],
            ],
            'max_employees' => 2,
            'monthly_whatsapp_quota' => 250,
            'monthly_sms_quota' => 100,
            'has_advanced_reports' => false,
            'has_priority_support' => false,
        ],
        'standard' => [
            'code' => 'standard',
            'name' => 'Standard Plan',
            'pricing' => [
                'OMR' => ['monthly' => 8.000, 'annual' => 80.000],
                'PHP' => ['monthly' => 1199.00, 'annual' => 11990.00],
                'USD' => ['monthly' => 21.00, 'annual' => 210.00],
            ],
            'max_employees' => 5,
            'monthly_whatsapp_quota' => 1000,
            'monthly_sms_quota' => 400,
            'has_advanced_reports' => true,
            'has_priority_support' => true,
        ],
    ],
];
