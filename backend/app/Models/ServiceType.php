<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;

class ServiceType extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'name_en',
        'name_ar',
        'pricing_unit',
        'sort_order',
        'is_active',
    ];

    protected $casts = [
        'sort_order' => 'integer',
        'is_active' => 'boolean',
    ];
}
