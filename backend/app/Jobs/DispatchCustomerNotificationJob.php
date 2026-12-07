<?php

namespace App\Jobs;

use App\Models\NotificationLog;
use App\Services\Messaging\OrderNotificationDispatcher;
use Illuminate\Bus\Queueable;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Bus\Dispatchable;
use Illuminate\Queue\InteractsWithQueue;
use Illuminate\Queue\SerializesModels;

class DispatchCustomerNotificationJob implements ShouldQueue
{
    use Dispatchable, InteractsWithQueue, Queueable, SerializesModels;

    public int $tries = 3;

    /** @var array<int, int> */
    public array $backoff = [15, 60, 300];

    public function __construct(
        public readonly int $notificationLogId,
        public readonly ?string $metaTemplateName = null,
        public readonly string $locale = 'en',
        public readonly array $variables = []
    ) {}

    public function handle(OrderNotificationDispatcher $dispatcher): void
    {
        $log = NotificationLog::withoutGlobalScopes()->find($this->notificationLogId);
        if (! $log || in_array($log->delivery_status, [NotificationLog::STATUS_SUBMITTED, NotificationLog::STATUS_DELIVERED, NotificationLog::STATUS_READ], true)) {
            return;
        }

        $dispatcher->executeDelivery($log, $this->metaTemplateName, $this->locale, $this->variables);
    }
}
