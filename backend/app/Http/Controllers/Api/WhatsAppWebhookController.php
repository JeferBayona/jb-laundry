<?php

namespace App\Http\Controllers\Api;

use App\Models\NotificationLog;
use App\Models\ShopMessagingCredential;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Http\Response;
use Illuminate\Routing\Controller;

/**
 * Handles Official Meta WhatsApp Cloud API Webhooks.
 *
 * Updates NotificationLog lifecycle asynchronously from 'submitted' -> 'delivered' -> 'read' (or 'failed'),
 * fulfilling Module 06's requirement to distinguish submitted vs actually delivered messages.
 */
class WhatsAppWebhookController extends Controller
{
    public function verify(Request $request): Response
    {
        $mode = $request->query('hub_mode') ?? $request->query('hub.mode');
        $token = $request->query('hub_verify_token') ?? $request->query('hub.verify_token');
        $challenge = $request->query('hub_challenge') ?? $request->query('hub.challenge');

        $platformToken = config('messaging.whatsapp.platform_verify_token');
        $shopMatch = $token
            ? ShopMessagingCredential::withoutGlobalScopes()->where('whatsapp_webhook_verify_token', $token)->exists()
            : false;

        if ($mode === 'subscribe' && ($token === $platformToken || $shopMatch)) {
            return response((string) $challenge, 200)->header('Content-Type', 'text/plain');
        }

        return response('Forbidden', 403);
    }

    public function handleCallback(Request $request): JsonResponse
    {
        $entries = (array) $request->input('entry', []);
        $updatedCount = 0;

        foreach ($entries as $entry) {
            foreach ((array) ($entry['changes'] ?? []) as $change) {
                $statuses = (array) ($change['value']['statuses'] ?? []);
                foreach ($statuses as $statusEvent) {
                    $wamid = $statusEvent['id'] ?? null;
                    $metaStatus = $statusEvent['status'] ?? null;
                    if (! $wamid || ! $metaStatus) {
                        continue;
                    }

                    $log = NotificationLog::withoutGlobalScopes()
                        ->where('external_message_id', $wamid)
                        ->first();

                    if (! $log) {
                        continue;
                    }

                    if ($metaStatus === 'sent' && $log->delivery_status === NotificationLog::STATUS_QUEUED) {
                        $log->update([
                            'delivery_status' => NotificationLog::STATUS_SUBMITTED,
                            'submitted_at' => $log->submitted_at ?? now(),
                        ]);
                        $updatedCount++;
                    } elseif ($metaStatus === 'delivered') {
                        $log->update([
                            'delivery_status' => NotificationLog::STATUS_DELIVERED,
                            'delivered_at' => now(),
                        ]);
                        $updatedCount++;
                    } elseif ($metaStatus === 'read') {
                        $log->update([
                            'delivery_status' => NotificationLog::STATUS_READ,
                            'delivered_at' => $log->delivered_at ?? now(),
                            'read_at' => now(),
                        ]);
                        $updatedCount++;
                    } elseif ($metaStatus === 'failed') {
                        $err = $statusEvent['errors'][0] ?? [];
                        $log->update([
                            'delivery_status' => NotificationLog::STATUS_FAILED,
                            'failed_at' => now(),
                            'provider_error_code' => (string) ($err['code'] ?? 'WEBHOOK_FAILED'),
                            'provider_error_message' => (string) ($err['title'] ?? 'Delivery failed on handset.'),
                        ]);
                        $updatedCount++;
                    }
                }
            }
        }

        return response()->json([
            'ok' => true,
            'updated' => $updatedCount,
        ]);
    }
}
