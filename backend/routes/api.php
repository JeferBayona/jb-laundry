<?php

use App\Http\Controllers\Api\AuthController;
use App\Http\Controllers\Api\CatalogController;
use App\Http\Controllers\Api\CustomerController;
use App\Http\Controllers\Api\DashboardController;
use App\Http\Controllers\Api\EmployeeController;
use App\Http\Controllers\Api\MessagingController;
use App\Http\Controllers\Api\OrderController;
use App\Http\Controllers\Api\PaymentController;
use App\Http\Controllers\Api\ReportController;
use App\Http\Controllers\Api\SubscriptionController;
use App\Http\Controllers\Api\SyncController;
use App\Http\Controllers\Api\WhatsAppWebhookController;
use Illuminate\Support\Facades\Route;

Route::prefix('v1')->group(function (): void {
    // Public Authentication & Onboarding
    Route::post('/auth/register-shop', [AuthController::class, 'registerShop']);
    Route::post('/auth/login', [AuthController::class, 'login']);
    Route::post('/auth/forgot-password', [AuthController::class, 'requestPasswordReset']);
    Route::post('/auth/reset-password', [AuthController::class, 'confirmPasswordReset']);

    // Public Subscription Packages Listing
    Route::get('/subscriptions/plans', [SubscriptionController::class, 'plans']);

    // Official Meta WhatsApp Cloud API Webhooks
    Route::get('/webhooks/whatsapp', [WhatsAppWebhookController::class, 'verify']);
    Route::post('/webhooks/whatsapp', [WhatsAppWebhookController::class, 'handleCallback']);

    // Authenticated Multi-Tenant Laundry Shop Endpoints
    Route::middleware(['auth:sanctum', 'tenant.isolation', 'subscription.access'])->group(function (): void {
        Route::get('/auth/me', [AuthController::class, 'me']);
        Route::post('/auth/logout', [AuthController::class, 'logout']);

        // Module 01: Employee Management (Owner only)
        Route::middleware('role:owner')->group(function (): void {
            Route::get('/employees', [EmployeeController::class, 'index']);
            Route::post('/employees', [EmployeeController::class, 'store']);
            Route::patch('/employees/{id}', [EmployeeController::class, 'update']);
        });

        // Module 02: Home Dashboard
        Route::get('/dashboard/summary', [DashboardController::class, 'summary']);

        // Module 03: Customer Management (Owner, Manager, Cashier)
        Route::middleware('role:owner,manager,cashier')->group(function (): void {
            Route::get('/customers', [CustomerController::class, 'index']);
            Route::post('/customers', [CustomerController::class, 'store']);
            Route::get('/customers/{id}', [CustomerController::class, 'show']);
            Route::patch('/customers/{id}', [CustomerController::class, 'update']);
        });

        // Module 04 & 05: Garments, Services, Prices & Workflow Stages
        Route::get('/catalog', [CatalogController::class, 'index']);
        Route::middleware('role:owner')->group(function (): void {
            Route::post('/catalog/prices', [CatalogController::class, 'upsertGarmentPrice']);
            Route::put('/catalog/workflow-stages', [CatalogController::class, 'updateWorkflowStages']);
            Route::patch('/shop/settings', [CatalogController::class, 'updateShopSettings']);
        });

        // Module 04, 05 & 08: POS Billing, Order Tracking & Receipt Payload
        Route::get('/orders', [OrderController::class, 'index']);
        Route::get('/orders/{id}', [OrderController::class, 'show']);
        Route::post('/orders', [OrderController::class, 'store'])->middleware('role:owner,manager,cashier');
        Route::patch('/orders/{id}/status', [OrderController::class, 'updateStatus'])
            ->middleware('role:owner,manager,cashier,staff');

        // Module 07: Payments, Refunds, Customer Credit & Daily Collections
        Route::middleware('role:owner,manager,cashier')->group(function (): void {
            Route::post('/orders/{orderId}/payments', [PaymentController::class, 'recordPayment']);
            Route::post('/customers/{customerId}/credit', [PaymentController::class, 'addCustomerCredit']);
            Route::get('/payments/daily-summary', [PaymentController::class, 'dailyCollectionSummary']);
        });

        // Module 09: Business Reports & Read-Only Safe Export
        Route::middleware('role:owner,manager')->group(function (): void {
            Route::get('/reports/overview', [ReportController::class, 'overview']);
            Route::get('/reports/export', [ReportController::class, 'exportCsv']);
        });

        // Module 06: WhatsApp Business Cloud API & Pluggable SMS Management
        Route::get('/messaging/history', [MessagingController::class, 'history'])
            ->middleware('role:owner,manager,cashier');
        Route::post('/orders/{orderId}/notify', [MessagingController::class, 'sendManualNotification'])
            ->middleware('role:owner,manager,cashier');
        Route::middleware('role:owner')->group(function (): void {
            Route::get('/messaging/status', [MessagingController::class, 'status']);
            Route::patch('/messaging/credentials', [MessagingController::class, 'updateCredentials']);
            Route::put('/messaging/templates', [MessagingController::class, 'updateTemplate']);
        });

        // Section 5: Subscription Status & Renewal
        Route::get('/subscriptions/current', [SubscriptionController::class, 'current']);
        Route::post('/subscriptions/renew', [SubscriptionController::class, 'renew'])->middleware('role:owner');

        // Module 10: Offline Sync Push & Delta Pull
        Route::post('/sync/push', [SyncController::class, 'push']);
        Route::get('/sync/pull', [SyncController::class, 'pull']);
    });
});
