<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class SupportTicket extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'created_by_user_id',
        'subject',
        'category',
        'priority',
        'status',
        'description',
        'allow_admin_transaction_inspection',
        'inspection_expires_at',
        'resolved_at',
    ];

    protected $casts = [
        'allow_admin_transaction_inspection' => 'boolean',
        'inspection_expires_at' => 'datetime',
        'resolved_at' => 'datetime',
    ];

    public function shop(): BelongsTo
    {
        return $this->belongsTo(Shop::class);
    }
}
