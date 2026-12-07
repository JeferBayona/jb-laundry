<?php

namespace App\Http\Controllers\Api;

use App\Models\AuditLog;
use App\Models\LaundryOrder;
use App\Models\MessageTemplate;
use App\Models\NotificationLog;
use App\Models\ShopMessagingCredential;
use App\Services\Messaging\OrderNotificationDispatcher;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;

class MessagingController extends Controller
{
    public function status(Request $request): JsonResponse
    {
        $shopId = $request->user()->shop_id;
        $cred = ShopMessagingCredential::firstOrCreate(['shop_id' => $shopId]);

        return response()->json([
            'ok' => true,
            'configuration' => [
                'whatsapp_enabled' => $cred->whatsapp_enabled,
                'whatsapp_business_account_id' => $cred->whatsapp_business_account_id,
                'whatsapp_phone_number_id' => $cred->whatsapp_phone_number_id,
                'whatsapp_display_phone' => $cred->whatsapp_display_phone,
                'has_whatsapp_access_token' => ! empty($cred->whatsapp_access_token_encrypted),
                'sms_enabled' => $cred->sms_enabled,
                'sms_fallback_on_whatsapp_fail' => $cred->sms_fallback_on_whatsapp_fail,
                'sms_driver' => $cred->sms_driver,
                'sms_sender_id' => $cred->sms_sender_id,
                'has_sms_api_key' => ! empty($cred->sms_api_key_encrypted),
                'sms_custom_endpoint' => $cred->sms_custom_endpoint,
                'auto_send_order_received' => $cred->auto_send_order_received,
                'auto_send_order_ready' => $cred->auto_send_order_ready,
                'auto_send_payment_reminder' => $cred->auto_send_payment_reminder,
                'connection_status' => $cred->connection_status,
                'last_verified_at' => $cred->last_verified_at?->toIso8601String(),
                'last_error_message' => $cred->last_error_message,
            ],
            'templates' => MessageTemplate::orderBy('event_type')->get(),
        ]);
    }

    public function updateCredentials(Request $request): JsonResponse
    {
        $owner = $request->user();
        $validated = $request->validate([
            'whatsapp_enabled' => ['sometimes', 'boolean'],
            'whatsapp_business_account_id' => ['nullable', 'string', 'max:80'],
            'whatsapp_phone_number_id' => ['nullable', 'string', 'max:80'],
            'whatsapp_display_phone' => ['nullable', 'string', 'max:30'],
            'whatsapp_access_token' => ['nullable', 'string', 'max:1024'],
            'sms_enabled' => ['sometimes', 'boolean'],
            'sms_fallback_on_whatsapp_fail' => ['sometimes', 'boolean'],
            'sms_driver' => ['sometimes', 'string', 'in:semaphore,twilio,generic_http'],
            'sms_sender_id' => ['nullable', 'string', 'max:30'],
            'sms_api_key' => ['nullable', 'string', 'max:512'],
            'sms_api_secret' => ['nullable', 'string', 'max:512'],
            'sms_custom_endpoint' => ['nullable', 'url', 'max:255'],
            'auto_send_order_received' => ['sometimes', 'boolean'],
            'auto_send_order_ready' => ['sometimes', 'boolean'],
            'auto_send_payment_reminder' => ['sometimes', 'boolean'],
        ]);

        $cred = ShopMessagingCredential::firstOrCreate(['shop_id' => $owner->shop_id]);

        $updates = collect($validated)->except(['whatsapp_access_token', 'sms_api_key', 'sms_api_secret'])->toArray();

        if (! empty($validated['whatsapp_access_token'])) {
            $updates['whatsapp_access_token_encrypted'] = $validated['whatsapp_access_token'];
            $updates['connection_status'] = 'connected';
            $updates['last_verified_at'] = now();
        }
        if (! empty($validated['sms_api_key'])) {
            $updates['sms_api_key_encrypted'] = $validated['sms_api_key'];
        }
        if (! empty($validated['sms_api_secret'])) {
            $updates['sms_api_secret_encrypted'] = $validated['sms_api_secret'];
        }

        $cred->update($updates);

        AuditLog::record($owner->shop_id, $owner->id, $owner->role, 'messaging.credentials_updated', 'shop_messaging_credential', (string) $cred->id);

        return $this->status($request);
    }

    public function updateTemplate(Request $request): JsonResponse
    {
        $shopId = $request->user()->shop_id;
        $validated = $request->validate([
            'event_type' => ['required', 'string', 'in:order_received,order_ready,payment_reminder'],
            'locale' => ['required', 'string', 'in:en,ar'],
            'channel' => ['required', 'string', 'in:whatsapp,sms'],
            'meta_template_name' => ['nullable', 'string', 'max:120'],
            'body_text' => ['required', 'string', 'max:1500'],
            'is_active' => ['sometimes', 'boolean'],
        ]);

        $template = MessageTemplate::updateOrCreate(
            [
                'shop_id' => $shopId,
                'event_type' => $validated['event_type'],
                'locale' => $validated['locale'],
                'channel' => $validated['channel'],
            ],
            [
                'meta_template_name' => $validated['meta_template_name'] ?? null,
                'body_text' => $validated['body_text'],
                'is_active' => (bool) ($validated['is_active'] ?? true),
            ]
        );

        return response()->json([
            'ok' => true,
            'template' => $template,
        ]);
    }

    public function sendManualNotification(
        Request $request,
        int $orderId,
        OrderNotificationDispatcher $dispatcher
    ): JsonResponse {
        $validated = $request->validate([
            'event_type' => ['required', 'string', 'in:order_received,order_ready,payment_reminder'],
            'channel' => ['nullable', 'string', 'in:whatsapp,sms'],
        ]);

        $order = LaundryOrder::findOrFail($orderId);
        $log = $dispatcher->queueOrderNotification(
            order: $order,
            eventType: $validated['event_type'],
            manualTrigger: true,
            preferredChannel: $validated['channel'] ?? null
        );

        if (! $log) {
            return response()->json([
                'ok' => false,
                'code' => 'NOTIFICATION_SKIPPED',
                'message' => 'Could not queue notification. Verify customer mobile number and WhatsApp/SMS configuration.',
            ], 422);
        }

        return response()->json([
            'ok' => true,
            'notification' => $log,
        ]);
    }

    public function history(Request $request): JsonResponse
    {
        $logs = NotificationLog::orderByDesc('created_at')->limit(150)->get();

        return response()->json([
            'ok' => true,
            'notifications' => $logs,
            'counts' => [
                'queued' => $logs->where('delivery_status', NotificationLog::STATUS_QUEUED)->count(),
                'submitted' => $logs->where('delivery_status', NotificationLog::STATUS_SUBMITTED)->count(),
                'delivered' => $logs->where('delivery_status', NotificationLog::STATUS_DELIVERED)->count(),
                'read' => $logs->where('delivery_status', NotificationLog::STATUS_READ)->count(),
                'failed' => $logs->where('delivery_status', NotificationLog::STATUS_FAILED)->count(),
            ],
        ]);
    }
}
