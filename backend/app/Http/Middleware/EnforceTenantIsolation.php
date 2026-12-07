<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class EnforceTenantIsolation
{
    public function handle(Request $request, Closure $next): Response
    {
        $user = $request->user();

        if (! $user || ! $user->is_active) {
            return response()->json([
                'ok' => false,
                'code' => 'ACCOUNT_INACTIVE',
                'message' => 'Your user account has been deactivated. Contact your shop owner.',
            ], 403);
        }

        if (! $user->is_platform_admin) {
            $shop = $user->shop;
            if (! $shop) {
                return response()->json([
                    'ok' => false,
                    'code' => 'TENANT_MISSING',
                    'message' => 'No laundry shop tenant is bound to this user.',
                ], 403);
            }

            if (! $shop->is_active) {
                return response()->json([
                    'ok' => false,
                    'code' => 'SHOP_SUSPENDED',
                    'message' => 'This laundry shop account is suspended. Please contact JB Technologies support.',
                    'reason' => $shop->suspension_reason,
                ], 403);
            }

            $request->attributes->set('current_shop', $shop);
        }

        return $next($request);
    }
}
