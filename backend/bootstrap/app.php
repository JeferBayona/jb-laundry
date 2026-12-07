<?php

use App\Http\Middleware\CheckSubscriptionAccess;
use App\Http\Middleware\EnforceTenantIsolation;
use App\Http\Middleware\RequirePlatformAdmin;
use App\Http\Middleware\RequireRole;
use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        api: __DIR__.'/../routes/api.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware): void {
        $middleware->alias([
            'tenant.isolation' => EnforceTenantIsolation::class,
            'subscription.access' => CheckSubscriptionAccess::class,
            'role' => RequireRole::class,
            'platform.admin' => RequirePlatformAdmin::class,
        ]);
    })
    ->withExceptions(function (Exceptions $exceptions): void {
        // Structured JSON API exception rendering is enabled automatically for /api/*
    })->create();
