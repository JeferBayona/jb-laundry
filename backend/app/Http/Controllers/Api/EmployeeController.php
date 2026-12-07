<?php

namespace App\Http\Controllers\Api;

use App\Models\AuditLog;
use App\Models\ShopSubscription;
use App\Models\User;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Hash;

class EmployeeController extends Controller
{
    public function index(Request $request): JsonResponse
    {
        $employees = User::withoutGlobalScopes()
            ->where('shop_id', $request->user()->shop_id)
            ->orderByRaw("CASE WHEN role = 'owner' THEN 0 ELSE 1 END")
            ->orderBy('name')
            ->get();

        return response()->json([
            'ok' => true,
            'employees' => $employees,
        ]);
    }

    public function store(Request $request): JsonResponse
    {
        $owner = $request->user();
        $validated = $request->validate([
            'name' => ['required', 'string', 'max:140'],
            'mobile' => ['required', 'string', 'max:30'],
            'email' => ['nullable', 'email', 'max:160'],
            'password' => ['required', 'string', 'min:6'],
            'role' => ['required', 'string', 'in:manager,cashier,staff'],
            'locale' => ['nullable', 'string', 'in:en,ar'],
        ]);

        // Enforce Subscription Package Employee Quota (Starter: 1-2, Standard: up to 5)
        $sub = ShopSubscription::withoutGlobalScopes()
            ->with('plan')
            ->where('shop_id', $owner->shop_id)
            ->latest('id')
            ->first();

        $maxEmployees = $sub?->plan?->max_employees ?? 2;
        $activeEmployeeCount = User::withoutGlobalScopes()
            ->where('shop_id', $owner->shop_id)
            ->where('role', '!=', User::ROLE_OWNER)
            ->where('is_active', true)
            ->count();

        if ($activeEmployeeCount >= $maxEmployees) {
            return response()->json([
                'ok' => false,
                'code' => 'EMPLOYEE_LIMIT_REACHED',
                'max_employees' => $maxEmployees,
                'message' => "Your current plan allows up to {$maxEmployees} active employee accounts. Upgrade to Standard for more accounts.",
            ], 422);
        }

        if (User::withoutGlobalScopes()->where('shop_id', $owner->shop_id)->where('mobile', $validated['mobile'])->exists()) {
            return response()->json([
                'ok' => false,
                'code' => 'DUPLICATE_EMPLOYEE_MOBILE',
                'message' => 'An employee with this mobile number already exists in your shop.',
            ], 422);
        }

        $employee = User::withoutGlobalScopes()->create([
            'shop_id' => $owner->shop_id,
            'is_platform_admin' => false,
            'name' => $validated['name'],
            'mobile' => $validated['mobile'],
            'email' => $validated['email'] ?? null,
            'password' => Hash::make($validated['password']),
            'role' => $validated['role'],
            'locale' => $validated['locale'] ?? $owner->locale,
            'is_active' => true,
        ]);

        AuditLog::record($owner->shop_id, $owner->id, $owner->role, 'employee.created', 'user', (string) $employee->id, [
            'role' => $employee->role,
        ]);

        return response()->json([
            'ok' => true,
            'employee' => $employee,
        ], 201);
    }

    public function update(Request $request, int $id): JsonResponse
    {
        $owner = $request->user();
        $employee = User::withoutGlobalScopes()
            ->where('shop_id', $owner->shop_id)
            ->findOrFail($id);

        if ($employee->role === User::ROLE_OWNER && $request->has('is_active') && ! $request->boolean('is_active')) {
            return response()->json([
                'ok' => false,
                'code' => 'CANNOT_DEACTIVATE_OWNER',
                'message' => 'The primary shop owner account cannot be deactivated.',
            ], 422);
        }

        $validated = $request->validate([
            'name' => ['sometimes', 'string', 'max:140'],
            'role' => ['sometimes', 'string', 'in:manager,cashier,staff'],
            'is_active' => ['sometimes', 'boolean'],
            'password' => ['nullable', 'string', 'min:6'],
            'locale' => ['sometimes', 'string', 'in:en,ar'],
        ]);

        if (! empty($validated['password'])) {
            $validated['password'] = Hash::make($validated['password']);
        } else {
            unset($validated['password']);
        }

        $employee->update($validated);

        if (isset($validated['is_active']) && ! $validated['is_active']) {
            $employee->tokens()->delete();
        }

        AuditLog::record($owner->shop_id, $owner->id, $owner->role, 'employee.updated', 'user', (string) $employee->id);

        return response()->json([
            'ok' => true,
            'employee' => $employee,
        ]);
    }
}
