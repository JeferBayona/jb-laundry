<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;

class MessageTemplate extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'event_type',
        'locale',
        'channel',
        'meta_template_name',
        'meta_approval_status',
        'body_text',
        'is_active',
    ];

    protected $casts = [
        'is_active' => 'boolean',
    ];
}
