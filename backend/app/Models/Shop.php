<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Database\Eloquent\Relations\HasOne;

class Shop extends Model
{
    protected $fillable = [
        'uuid',
        'parent_shop_id',
        'name',
        'order_prefix',
        'next_order_sequence',
        'owner_name',
        'phone',
        'email',
        'address',
        'currency_code',
        'currency_decimals',
        'vat_enabled',
        'vat_rate',
        'vat_registration_number',
        'default_locale',
        'receipt_width_mm',
        'receipt_footer_note',
        'is_active',
        'suspended_at',
        'suspension_reason',
    ];

    protected $casts = [
        'vat_enabled' => 'boolean',
        'vat_rate' => 'float',
        'is_active' => 'boolean',
        'currency_decimals' => 'integer',
        'receipt_width_mm' => 'integer',
        'next_order_sequence' => 'integer',
        'suspended_at' => 'datetime',
    ];

    public function users(): HasMany
    {
        return $this->hasMany(User::class);
    }

    public function subscriptions(): HasMany
    {
        return $this->hasMany(ShopSubscription::class);
    }

    public function currentSubscription(): HasOne
    {
        return $this->hasOne(ShopSubscription::class)->latestOfMany('id');
    }

    public function messagingCredential(): HasOne
    {
        return $this->hasOne(ShopMessagingCredential::class);
    }

    public function workflowStages(): HasMany
    {
        return $this->hasMany(WorkflowStage::class)->orderBy('sequence_order');
    }
}
