<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

class LaundryOrder extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'client_uuid',
        'order_number',
        'local_offline_number',
        'invoice_number',
        'qr_code_value',
        'customer_id',
        'walk_in_name',
        'walk_in_mobile',
        'total_garments',
        'total_weight_kg',
        'subtotal',
        'discount_type',
        'discount_value',
        'discount_amount',
        'vat_rate',
        'vat_amount',
        'total_amount',
        'amount_paid',
        'balance_due',
        'payment_status',
        'current_stage_code',
        'expected_collection_at',
        'delivered_at',
        'special_instructions',
        'created_offline',
        'ordered_at',
        'created_by_user_id',
    ];

    protected $casts = [
        'total_garments' => 'integer',
        'total_weight_kg' => 'float',
        'subtotal' => 'float',
        'discount_value' => 'float',
        'discount_amount' => 'float',
        'vat_rate' => 'float',
        'vat_amount' => 'float',
        'total_amount' => 'float',
        'amount_paid' => 'float',
        'balance_due' => 'float',
        'created_offline' => 'boolean',
        'expected_collection_at' => 'datetime',
        'delivered_at' => 'datetime',
        'ordered_at' => 'datetime',
    ];

    public function shop(): BelongsTo
    {
        return $this->belongsTo(Shop::class);
    }

    public function customer(): BelongsTo
    {
        return $this->belongsTo(Customer::class);
    }

    public function items(): HasMany
    {
        return $this->hasMany(LaundryOrderItem::class, 'order_id');
    }

    public function statusHistory(): HasMany
    {
        return $this->hasMany(OrderStatusHistory::class, 'order_id')->orderBy('changed_at');
    }

    public function payments(): HasMany
    {
        return $this->hasMany(Payment::class, 'order_id')->orderByDesc('paid_at');
    }

    public function notifications(): HasMany
    {
        return $this->hasMany(NotificationLog::class, 'order_id')->orderByDesc('created_at');
    }

    public function recipientMobile(): ?string
    {
        return $this->customer?->mobile ?? $this->walk_in_mobile;
    }

    public function customerDisplayName(): string
    {
        return $this->customer?->name ?? $this->walk_in_name ?? 'Walk-in Customer';
    }
}
