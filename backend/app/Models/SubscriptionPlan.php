<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class SubscriptionPlan extends Model
{
    protected $fillable = [
        'code',
        'name',
        'description',
        'monthly_price_omr',
        'annual_price_omr',
        'monthly_price_php',
        'annual_price_php',
        'monthly_price_usd',
        'annual_price_usd',
        'max_employees',
        'monthly_whatsapp_quota',
        'monthly_sms_quota',
        'has_offline_mode',
        'has_advanced_reports',
        'has_priority_support',
        'is_active',
    ];

    protected $casts = [
        'monthly_price_omr' => 'float',
        'annual_price_omr' => 'float',
        'monthly_price_php' => 'float',
        'annual_price_php' => 'float',
        'monthly_price_usd' => 'float',
        'annual_price_usd' => 'float',
        'max_employees' => 'integer',
        'monthly_whatsapp_quota' => 'integer',
        'monthly_sms_quota' => 'integer',
        'has_offline_mode' => 'boolean',
        'has_advanced_reports' => 'boolean',
        'has_priority_support' => 'boolean',
        'is_active' => 'boolean',
    ];

    public function priceForCurrency(string $currencyCode, string $billingCycle): float
    {
        $col = ($billingCycle === 'annual' ? 'annual_price_' : 'monthly_price_')
            .strtolower($currencyCode);

        if (array_key_exists($col, $this->attributes)) {
            return (float) $this->{$col};
        }

        return $billingCycle === 'annual'
            ? (float) $this->annual_price_usd
            : (float) $this->monthly_price_usd;
    }
}
