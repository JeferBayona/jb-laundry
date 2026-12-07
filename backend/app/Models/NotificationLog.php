<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;

class NotificationLog extends Model
{
    use BelongsToShop;

    public const STATUS_QUEUED = 'queued';
    public const STATUS_SUBMITTED = 'submitted'; // Accepted by Meta/SMS API
    public const STATUS_DELIVERED = 'delivered'; // Confirmed handset delivery via Webhook
    public const STATUS_READ = 'read';
    public const STATUS_FAILED = 'failed';

    protected $fillable = [
        'shop_id',
        'order_id',
        'customer_id',
        'channel',
        'event_type',
        'recipient_mobile',
        'rendered_message',
        'external_message_id',
        'delivery_status',
        'triggered_manually',
        'retry_count',
        'submitted_at',
        'delivered_at',
        'read_at',
        'failed_at',
        'provider_error_code',
        'provider_error_message',
    ];

    protected $casts = [
        'triggered_manually' => 'boolean',
        'retry_count' => 'integer',
        'submitted_at' => 'datetime',
        'delivered_at' => 'datetime',
        'read_at' => 'datetime',
        'failed_at' => 'datetime',
    ];
}
