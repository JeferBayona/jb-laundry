<?php

use App\Http\Controllers\Admin\PlatformAdminController;
use Illuminate\Support\Facades\Route;

Route::get('/', fn () => redirect()->route('admin.dashboard'));

Route::prefix('admin')->name('admin.')->group(function (): void {
    Route::get('/login', [PlatformAdminController::class, 'showLogin'])->name('login');
    Route::post('/login', [PlatformAdminController::class, 'login'])->name('login.submit');

    Route::middleware(['auth', 'platform.admin'])->group(function (): void {
        Route::post('/logout', [PlatformAdminController::class, 'logout'])->name('logout');
        Route::get('/dashboard', [PlatformAdminController::class, 'dashboard'])->name('dashboard');

        Route::get('/shops', [PlatformAdminController::class, 'shops'])->name('shops');
        Route::post('/shops', [PlatformAdminController::class, 'registerShop'])->name('shops.register');
        Route::post('/shops/{shopId}/suspension', [PlatformAdminController::class, 'toggleSuspension'])->name('shops.suspension');
        Route::post('/shops/{shopId}/activate-subscription', [PlatformAdminController::class, 'manualActivateSubscription'])->name('shops.activate_subscription');

        Route::get('/subscriptions', [PlatformAdminController::class, 'subscriptions'])->name('subscriptions');
        Route::post('/subscriptions/plans/{planId}', [PlatformAdminController::class, 'updatePlan'])->name('plans.update');

        Route::get('/support', [PlatformAdminController::class, 'supportAndSystemHealth'])->name('support');
        Route::get('/support/tickets/{ticketId}/inspect', [PlatformAdminController::class, 'inspectAuthorizedTicketTransactions'])->name('support.inspect');
    });
});
