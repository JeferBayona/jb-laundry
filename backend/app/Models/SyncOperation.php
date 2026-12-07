<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;

class SyncOperation extends Model
{
    use BelongsToShop;

    public $timestamps = false;

    protected $fillable = [
        'shop_id',
        'device_id',
        'operation_uuid',
        'entity_type',
        'entity_client_uuid',
        'action',
        'client_timestamp',
        'status',
        'resolution_note',
        'processed_at',
    ];

    protected $casts = [
        'client_timestamp' => 'datetime',
        'processed_at' => 'datetime',
    ];
}
