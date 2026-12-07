<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;

class LaundryOrderItem extends Model
{
    use BelongsToShop;

    public $timestamps = false;

    protected $fillable = [
        'shop_id',
        'order_id',
        'garment_item_id',
        'service_type_id',
        'garment_name',
        'service_name',
        'pricing_unit',
        'quantity',
        'unit_rate',
        'line_total',
        'notes',
        'created_at',
    ];

    protected $casts = [
        'quantity' => 'float',
        'unit_rate' => 'float',
        'line_total' => 'float',
        'created_at' => 'datetime',
    ];
}
