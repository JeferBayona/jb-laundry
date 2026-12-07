<?php

namespace App\Services\Messaging;

use App\Jobs\DispatchCustomerNotificationJob;
use App\Models\LaundryOrder;
use App\Models\MessageTemplate;
use App\Models\NotificationLog;
use App\Models\ShopMessagingCredential;
use App\Services\BillingCalculatorService;

class OrderNotificationDispatcher
{
    public function __construct(
        private readonly WhatsAppCloudService $whatsAppService,
        private readonly SmsGatewayService $smsService,
        private readonly BillingCalculatorService $calculator
    ) {}

    /**
     * Queues or immediately sends an order notification ('order_received', 'order_ready', 'payment_reminder')
     * via WhatsApp Cloud API (primary) and/or pluggable SMS API (fallback or explicit channel).
     */
    public function queueOrderNotification(
        LaundryOrder $order,
        string $eventType,
        bool $manualTrigger = false,
        ?string $preferredChannel = null
    ): ?NotificationLog {
        $shop = $order->shop()->first();
        if (! $shop) {
            return null;
        }

        $mobile = $order->recipientMobile();
        if (empty($mobile)) {
            return null;
        }

        $customer = $order->customer()->first();
        $credential = ShopMessagingCredential::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->first();

        if (! $credential) {
            return null;
        }

        if (! $manualTrigger) {
            if ($eventType === 'order_received' && ! $credential->auto_send_order_received) {
                return null;
            }
            if ($eventType === 'order_ready' && ! $credential->auto_send_order_ready) {
                return null;
            }
            if ($eventType === 'payment_reminder' && ! $credential->auto_send_payment_reminder) {
                return null;
            }
        }

        // Determine primary channel while respecting customer opt-in consent
        $channel = $preferredChannel;
        if ($channel === null) {
            $canWhatsApp = $credential->whatsapp_enabled && ($customer === null || $customer->whatsapp_opt_in);
            $canSms = $credential->sms_enabled && ($customer === null || $customer->sms_opt_in);

            if ($canWhatsApp) {
                $channel = 'whatsapp';
            } elseif ($canSms) {
                $channel = 'sms';
            } else {
                return null;
            }
        }

        $locale = $shop->default_locale ?: 'en';
        $template = MessageTemplate::withoutGlobalScopes()
            ->where('shop_id', $shop->id)
            ->where('event_type', $eventType)
            ->where('locale', $locale)
            ->where('channel', $channel)
            ->where('is_active', true)
            ->first();

        $variables = [
            'order_number' => $order->order_number,
            'shop_name' => $shop->name,
            'customer_name' => $order->customerDisplayName(),
            'expected_date' => $order->expected_collection_at?->format('Y-m-d H:i') ?? 'Soon',
            'total_formatted' => $this->calculator->formatMoney($order->total_amount, $shop->currency_code, $shop->currency_decimals),
            'balance_formatted' => $this->calculator->formatMoney($order->balance_due, $shop->currency_code, $shop->currency_decimals),
        ];

        $rawTemplate = $template?->body_text
            ?? config("messaging.default_templates.{$eventType}.{$locale}")
            ?? "Order {$order->order_number} update from {$shop->name}.";

        $rendered = $this->interpolate($rawTemplate, $variables);

        $log = NotificationLog::withoutGlobalScopes()->create([
            'shop_id' => $shop->id,
            'order_id' => $order->id,
            'customer_id' => $customer?->id,
            'channel' => $channel,
            'event_type' => $eventType,
            'recipient_mobile' => $mobile,
            'rendered_message' => $rendered,
            'delivery_status' => NotificationLog::STATUS_QUEUED,
            'triggered_manually' => $manualTrigger,
            'retry_count' => 0,
        ]);

        DispatchCustomerNotificationJob::dispatch($log->id, $template?->meta_template_name, $locale, $variables);

        return $log;
    }

    public function executeDelivery(
        NotificationLog $log,
        ?string $metaTemplateName = null,
        string $locale = 'en',
        array $variables = []
    ): NotificationLog {
        $credential = ShopMessagingCredential::withoutGlobalScopes()
            ->where('shop_id', $log->shop_id)
            ->first();

        if (! $credential) {
            $log->update([
                'delivery_status' => NotificationLog::STATUS_FAILED,
                'failed_at' => now(),
                'provider_error_code' => 'NO_CREDENTIAL_RECORD',
                'provider_error_message' => 'Shop messaging credentials not initialized.',
            ]);
            return $log;
        }

        // Check monthly plan quota
        $subscription = $credential->shop ?? null;
        $sub = \App\Models\ShopSubscription::withoutGlobalScopes()
            ->with('plan')
            ->where('shop_id', $log->shop_id)
            ->latest('id')
            ->first();

        if ($sub && $sub->plan) {
            if ($log->channel === 'whatsapp' && $sub->whatsapp_used >= $sub->plan->monthly_whatsapp_quota) {
                $log->update([
                    'delivery_status' => NotificationLog::STATUS_FAILED,
                    'failed_at' => now(),
                    'provider_error_code' => 'QUOTA_EXCEEDED',
                    'provider_error_message' => 'Monthly WhatsApp notification allowance reached for current subscription package.',
                ]);
                return $log;
            }
            if ($log->channel === 'sms' && $sub->sms_used >= $sub->plan->monthly_sms_quota) {
                $log->update([
                    'delivery_status' => NotificationLog::STATUS_FAILED,
                    'failed_at' => now(),
                    'provider_error_code' => 'SMS_QUOTA_EXCEEDED',
                    'provider_error_message' => 'Monthly SMS allowance reached for current subscription package.',
                ]);
                return $log;
            }
        }

        if ($log->channel === 'whatsapp') {
            $result = $this->whatsAppService->sendMessage(
                $credential,
                $log->recipient_mobile,
                $log->rendered_message,
                $metaTemplateName,
                $locale,
                $variables
            );

            // Automatic SMS fallback when WhatsApp fails permanently and SMS fallback is enabled
            if (! $result['ok'] && ! ($result['retryable'] ?? false) && $credential->sms_enabled && $credential->sms_fallback_on_whatsapp_fail) {
                $smsResult = $this->smsService->sendSms($credential, $log->recipient_mobile, $log->rendered_message);
                if ($smsResult['ok']) {
                    $log->update([
                        'channel' => 'sms',
                        'delivery_status' => NotificationLog::STATUS_SUBMITTED,
                        'external_message_id' => $smsResult['external_message_id'],
                        'submitted_at' => now(),
                        'provider_error_code' => null,
                        'provider_error_message' => 'Fallback via SMS after WhatsApp failure: '.$result['error_code'],
                    ]);
                    if ($sub) {
                        $sub->increment('sms_used');
                    }
                    return $log;
                }
            }
        } else {
            $result = $this->smsService->sendSms($credential, $log->recipient_mobile, $log->rendered_message);
        }

        if ($result['ok']) {
            $log->update([
                'delivery_status' => NotificationLog::STATUS_SUBMITTED,
                'external_message_id' => $result['external_message_id'] ?? null,
                'submitted_at' => now(),
                'provider_error_code' => null,
                'provider_error_message' => null,
            ]);

            if ($sub) {
                $log->channel === 'whatsapp'
                    ? $sub->increment('whatsapp_used')
                    : $sub->increment('sms_used');
            }

            return $log;
        }

        $log->update([
            'delivery_status' => NotificationLog::STATUS_FAILED,
            'retry_count' => $log->retry_count + 1,
            'failed_at' => now(),
            'provider_error_code' => $result['error_code'] ?? 'SEND_FAILED',
            'provider_error_message' => $result['error_message'] ?? 'Unknown messaging provider error.',
        ]);

        if (! empty($result['retryable'])) {
            throw new \RuntimeException('Transient messaging provider error: '.($result['error_message'] ?? 'retry'));
        }

        return $log;
    }

    private function interpolate(string $template, array $vars): string
    {
        foreach ($vars as $key => $value) {
            $template = str_replace('{{'.$key.'}}', (string) $value, $template);
        }

        return $template;
    }
}
