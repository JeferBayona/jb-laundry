<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class GarmentPrice extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'garment_item_id',
        'service_type_id',
        'pricing_unit',
        'rate',
        'is_active',
    ];

    protected $casts = [
        'rate' => 'float',
        'is_active' => 'boolean',
    ];

    public function garment(): BelongsTo
    {
        return $this->belongsTo(GarmentItem::class, 'garment_item_id');
    }

    public function service(): BelongsTo
    {
        return $this->belongsTo(ServiceType::class, 'service_type_id');
    }
}
