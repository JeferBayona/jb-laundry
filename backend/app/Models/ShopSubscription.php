<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class ShopSubscription extends Model
{
    use BelongsToShop;

    public const STATUS_TRIALING = 'trialing';
    public const STATUS_ACTIVE = 'active';
    public const STATUS_GRACE_PERIOD = 'grace_period';
    public const STATUS_EXPIRED_READONLY = 'expired_readonly';
    public const STATUS_SUSPENDED = 'suspended';

    protected $fillable = [
        'shop_id',
        'plan_id',
        'billing_cycle',
        'status',
        'starts_at',
        'expires_at',
        'grace_ends_at',
        'currency_code',
        'amount_paid',
        'payment_method',
        'payment_reference',
        'whatsapp_used',
        'sms_used',
        'activated_by_user_id',
        'notes',
    ];

    protected $casts = [
        'starts_at' => 'datetime',
        'expires_at' => 'datetime',
        'grace_ends_at' => 'datetime',
        'amount_paid' => 'float',
        'whatsapp_used' => 'integer',
        'sms_used' => 'integer',
    ];

    public function shop(): BelongsTo
    {
        return $this->belongsTo(Shop::class);
    }

    public function plan(): BelongsTo
    {
        return $this->belongsTo(SubscriptionPlan::class, 'plan_id');
    }

    public function resolvedStatus(): string
    {
        if ($this->status === self::STATUS_SUSPENDED) {
            return self::STATUS_SUSPENDED;
        }

        $now = now();
        if ($now->lessThanOrEqualTo($this->expires_at)) {
            return $this->billing_cycle === 'trial'
                ? self::STATUS_TRIALING
                : self::STATUS_ACTIVE;
        }

        if ($now->lessThanOrEqualTo($this->grace_ends_at)) {
            return self::STATUS_GRACE_PERIOD;
        }

        return self::STATUS_EXPIRED_READONLY;
    }

    public function allowsWrites(): bool
    {
        return in_array($this->resolvedStatus(), [
            self::STATUS_TRIALING,
            self::STATUS_ACTIVE,
            self::STATUS_GRACE_PERIOD,
        ], true);
    }
}
