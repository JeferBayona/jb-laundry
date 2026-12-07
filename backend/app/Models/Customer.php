<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

class Customer extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'client_uuid',
        'name',
        'mobile',
        'alt_mobile',
        'address',
        'whatsapp_opt_in',
        'sms_opt_in',
        'credit_balance',
        'registered_at',
    ];

    protected $casts = [
        'whatsapp_opt_in' => 'boolean',
        'sms_opt_in' => 'boolean',
        'credit_balance' => 'float',
        'registered_at' => 'datetime',
    ];

    public function orders(): HasMany
    {
        return $this->hasMany(LaundryOrder::class)->orderByDesc('ordered_at');
    }

    public function payments(): HasMany
    {
        return $this->hasMany(Payment::class)->orderByDesc('paid_at');
    }
}
