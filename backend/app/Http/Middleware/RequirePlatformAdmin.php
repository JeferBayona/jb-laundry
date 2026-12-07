<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class RequirePlatformAdmin
{
    public function handle(Request $request, Closure $next): Response
    {
        $user = $request->user();

        if (! $user || ! $user->is_platform_admin) {
            if ($request->expectsJson()) {
                return response()->json([
                    'ok' => false,
                    'code' => 'PLATFORM_ADMIN_REQUIRED',
                    'message' => 'JB Technologies Platform Administrator privileges required.',
                ], 403);
            }

            abort(403, 'JB Technologies Platform Administrator privileges required.');
        }

        return $next($request);
    }
}
