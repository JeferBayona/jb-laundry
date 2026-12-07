<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;

class WorkflowStage extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'code',
        'name_en',
        'name_ar',
        'color_hex',
        'sequence_order',
        'triggers_notification',
        'is_terminal',
        'is_active',
    ];

    protected $casts = [
        'sequence_order' => 'integer',
        'is_terminal' => 'boolean',
        'is_active' => 'boolean',
    ];
}
