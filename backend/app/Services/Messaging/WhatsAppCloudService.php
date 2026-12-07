<?php

namespace App\Services\Messaging;

use App\Models\ShopMessagingCredential;
use Illuminate\Support\Facades\Http;

/**
 * Official Meta WhatsApp Business Platform Cloud API Integration.
 *
 * Security & Compliance:
 * - Credentials are AES-256 encrypted per shop on the backend and never exposed to Android clients.
 * - Distinguishes 'submitted' (Meta Graph API HTTP 200 acceptance with wamid)
 *   from 'delivered' / 'read' (confirmed asynchronously via WhatsApp Webhook).
 */
class WhatsAppCloudService
{
    public function sendMessage(
        ShopMessagingCredential $credential,
        string $recipientMobile,
        string $renderedBody,
        ?string $metaTemplateName = null,
        string $locale = 'en',
        array $templateVariables = []
    ): array {
        if (! $credential->whatsapp_enabled) {
            return [
                'ok' => false,
                'retryable' => false,
                'error_code' => 'WHATSAPP_DISABLED',
                'error_message' => 'WhatsApp integration is disabled for this shop.',
            ];
        }

        $phoneNumberId = $credential->whatsapp_phone_number_id;
        $accessToken = $credential->whatsapp_access_token_encrypted;

        if (empty($phoneNumberId) || empty($accessToken)) {
            return [
                'ok' => false,
                'retryable' => false,
                'error_code' => 'MISSING_CREDENTIALS',
                'error_message' => 'Shop WhatsApp Phone Number ID or Access Token is missing.',
            ];
        }

        $normalizedPhone = preg_replace('/[^0-9]/', '', $recipientMobile);
        $graphUrl = rtrim((string) config('messaging.whatsapp.graph_url'), '/');
        $version = config('messaging.whatsapp.graph_version', 'v21.0');
        $endpoint = "{$graphUrl}/{$version}/{$phoneNumberId}/messages";

        // Use official Meta approved template payload when configured, otherwise standard text message inside 24h customer window
        if (! empty($metaTemplateName) && ! empty($templateVariables)) {
            $parameters = array_map(
                fn ($val) => ['type' => 'text', 'text' => (string) $val],
                array_values($templateVariables)
            );

            $payload = [
                'messaging_product' => 'whatsapp',
                'recipient_type' => 'individual',
                'to' => $normalizedPhone,
                'type' => 'template',
                'template' => [
                    'name' => $metaTemplateName,
                    'language' => ['code' => $locale === 'ar' ? 'ar' : 'en_US'],
                    'components' => [
                        [
                            'type' => 'body',
                            'parameters' => $parameters,
                        ],
                    ],
                ],
            ];
        } else {
            $payload = [
                'messaging_product' => 'whatsapp',
                'recipient_type' => 'individual',
                'to' => $normalizedPhone,
                'type' => 'text',
                'text' => [
                    'preview_url' => false,
                    'body' => $renderedBody,
                ],
            ];
        }

        $response = Http::withToken($accessToken)
            ->timeout((int) config('messaging.whatsapp.timeout_seconds', 15))
            ->acceptJson()
            ->post($endpoint, $payload);

        if ($response->successful()) {
            $body = $response->json();
            $wamid = $body['messages'][0]['id'] ?? null;

            return [
                'ok' => true,
                'status' => 'submitted', // Explicitly 'submitted'; 'delivered' updates on webhook callback!
                'external_message_id' => $wamid,
            ];
        }

        $status = $response->status();
        $err = $response->json('error') ?? [];

        return [
            'ok' => false,
            'retryable' => $status === 429 || $status >= 500,
            'error_code' => (string) ($err['code'] ?? "HTTP_{$status}"),
            'error_message' => (string) ($err['message'] ?? $response->body()),
        ];
    }
}
