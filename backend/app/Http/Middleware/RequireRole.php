<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class RequireRole
{
    public function handle(Request $request, Closure $next, string ...$allowedRoles): Response
    {
        $user = $request->user();

        if (! $user || ! in_array($user->role, $allowedRoles, true)) {
            return response()->json([
                'ok' => false,
                'code' => 'FORBIDDEN_ROLE',
                'message' => 'Your role ('.($user?->role ?? 'guest').') does not have permission for this action.',
                'required_roles' => $allowedRoles,
            ], 403);
        }

        return $next($request);
    }
}
