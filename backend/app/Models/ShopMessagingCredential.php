<?php

namespace App\Models;

use App\Models\Concerns\BelongsToShop;
use Illuminate\Database\Eloquent\Model;

class ShopMessagingCredential extends Model
{
    use BelongsToShop;

    protected $fillable = [
        'shop_id',
        'whatsapp_enabled',
        'whatsapp_business_account_id',
        'whatsapp_phone_number_id',
        'whatsapp_display_phone',
        'whatsapp_access_token_encrypted',
        'whatsapp_webhook_verify_token',
        'sms_enabled',
        'sms_fallback_on_whatsapp_fail',
        'sms_driver',
        'sms_sender_id',
        'sms_api_key_encrypted',
        'sms_api_secret_encrypted',
        'sms_custom_endpoint',
        'auto_send_order_received',
        'auto_send_order_ready',
        'auto_send_payment_reminder',
        'connection_status',
        'last_verified_at',
        'last_error_message',
    ];

    protected $hidden = [
        'whatsapp_access_token_encrypted',
        'sms_api_key_encrypted',
        'sms_api_secret_encrypted',
    ];

    protected $casts = [
        'whatsapp_enabled' => 'boolean',
        'sms_enabled' => 'boolean',
        'sms_fallback_on_whatsapp_fail' => 'boolean',
        'auto_send_order_received' => 'boolean',
        'auto_send_order_ready' => 'boolean',
        'auto_send_payment_reminder' => 'boolean',
        'whatsapp_access_token_encrypted' => 'encrypted',
        'sms_api_key_encrypted' => 'encrypted',
        'sms_api_secret_encrypted' => 'encrypted',
        'last_verified_at' => 'datetime',
    ];
}
