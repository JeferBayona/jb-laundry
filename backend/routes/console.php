<?php

use App\Services\SubscriptionLifecycleService;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('jb:reconcile-subscriptions', function (SubscriptionLifecycleService $service): void {
    $summary = $service->reconcileSubscriptionStatuses();
    $this->info('Reconciled subscriptions: '.json_encode($summary));
})->purpose('Transition expired subscriptions to grace_period and expired_readonly states');

Schedule::command('jb:reconcile-subscriptions')->hourly();
