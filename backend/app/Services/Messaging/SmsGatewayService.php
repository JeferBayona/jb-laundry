<?php

namespace App\Services\Messaging;

use App\Models\ShopMessagingCredential;
use Illuminate\Support\Facades\Http;

/**
 * Pluggable SMS API Gateway Service.
 * Supports Semaphore (Philippines), Twilio (Global/GCC), and Generic HTTP Telecom APIs.
 */
class SmsGatewayService
{
    public function sendSms(
        ShopMessagingCredential $credential,
        string $recipientMobile,
        string $messageBody
    ): array {
        if (! $credential->sms_enabled) {
            return [
                'ok' => false,
                'retryable' => false,
                'error_code' => 'SMS_DISABLED',
                'error_message' => 'SMS notifications are disabled for this shop.',
            ];
        }

        $driver = $credential->sms_driver ?: config('messaging.sms.default_driver', 'semaphore');
        $apiKey = $credential->sms_api_key_encrypted;

        if (empty($apiKey)) {
            return [
                'ok' => false,
                'retryable' => false,
                'error_code' => 'MISSING_SMS_API_KEY',
                'error_message' => 'SMS API key is not configured for this shop.',
            ];
        }

        return match ($driver) {
            'semaphore' => $this->sendViaSemaphore($apiKey, $credential->sms_sender_id, $recipientMobile, $messageBody),
            'twilio' => $this->sendViaTwilio($apiKey, (string) $credential->sms_api_secret_encrypted, (string) $credential->sms_sender_id, $recipientMobile, $messageBody),
            default => $this->sendViaGenericHttp($credential, $apiKey, $recipientMobile, $messageBody),
        };
    }

    private function sendViaSemaphore(string $apiKey, ?string $senderId, string $to, string $body): array
    {
        $endpoint = config('messaging.sms.drivers.semaphore.endpoint');
        $payload = [
            'apikey' => $apiKey,
            'number' => $to,
            'message' => $body,
        ];
        if (! empty($senderId)) {
            $payload['sendername'] = $senderId;
        }

        $res = Http::timeout(15)->asForm()->post($endpoint, $payload);
        if ($res->successful()) {
            $first = $res->json()[0] ?? [];
            return [
                'ok' => true,
                'status' => 'submitted',
                'external_message_id' => (string) ($first['message_id'] ?? uniqid('sem_', true)),
            ];
        }

        return [
            'ok' => false,
            'retryable' => $res->status() === 429 || $res->status() >= 500,
            'error_code' => 'SEMAPHORE_'.$res->status(),
            'error_message' => $res->body(),
        ];
    }

    private function sendViaTwilio(string $accountSid, string $authToken, string $from, string $to, string $body): array
    {
        $base = rtrim((string) config('messaging.sms.drivers.twilio.endpoint'), '/');
        $endpoint = "{$base}/Accounts/{$accountSid}/Messages.json";

        $res = Http::withBasicAuth($accountSid, $authToken)
            ->timeout(15)
            ->asForm()
            ->post($endpoint, [
                'From' => $from,
                'To' => $to,
                'Body' => $body,
            ]);

        if ($res->successful()) {
            return [
                'ok' => true,
                'status' => 'submitted',
                'external_message_id' => (string) $res->json('sid'),
            ];
        }

        return [
            'ok' => false,
            'retryable' => $res->status() === 429 || $res->status() >= 500,
            'error_code' => (string) ($res->json('code') ?? 'TWILIO_'.$res->status()),
            'error_message' => (string) ($res->json('message') ?? $res->body()),
        ];
    }

    private function sendViaGenericHttp(ShopMessagingCredential $cred, string $apiKey, string $to, string $body): array
    {
        $endpoint = $cred->sms_custom_endpoint;
        if (empty($endpoint)) {
            return [
                'ok' => false,
                'retryable' => false,
                'error_code' => 'MISSING_SMS_ENDPOINT',
                'error_message' => 'Custom SMS gateway URL is required for generic_http driver.',
            ];
        }

        $res = Http::withToken($apiKey)
            ->timeout(15)
            ->acceptJson()
            ->post($endpoint, [
                'sender_id' => $cred->sms_sender_id,
                'to' => $to,
                'message' => $body,
            ]);

        if ($res->successful()) {
            return [
                'ok' => true,
                'status' => 'submitted',
                'external_message_id' => (string) ($res->json('message_id') ?? uniqid('sms_', true)),
            ];
        }

        return [
            'ok' => false,
            'retryable' => $res->status() === 429 || $res->status() >= 500,
            'error_code' => 'HTTP_'.$res->status(),
            'error_message' => $res->body(),
        ];
    }
}
