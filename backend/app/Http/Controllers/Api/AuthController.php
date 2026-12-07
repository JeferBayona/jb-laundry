<?php

namespace App\Http\Controllers\Api;

use App\Models\AuditLog;
use App\Models\ShopSubscription;
use App\Models\User;
use App\Services\ShopProvisioningService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Hash;

class AuthController extends Controller
{
    public function registerShop(Request $request, ShopProvisioningService $provisioner): JsonResponse
    {
        $validated = $request->validate([
            'shop_name' => ['required', 'string', 'max:160'],
            'owner_name' => ['required', 'string', 'max:140'],
            'mobile' => ['required', 'string', 'max:30', 'unique:shops,phone'],
            'email' => ['nullable', 'email', 'max:160'],
            'password' => ['required', 'string', 'min:8'],
            'address' => ['nullable', 'string', 'max:500'],
            'currency_code' => ['nullable', 'string', 'in:PHP,OMR,USD,AED,SAR'],
            'vat_enabled' => ['nullable', 'boolean'],
            'vat_rate' => ['nullable', 'numeric', 'min:0', 'max:50'],
            'vat_registration_number' => ['nullable', 'string', 'max:64'],
            'default_locale' => ['nullable', 'string', 'in:en,ar'],
            'receipt_width_mm' => ['nullable', 'integer', 'in:58,80'],
            'device_name' => ['nullable', 'string', 'max:100'],
        ]);

        $provisioned = $provisioner->provisionNewShop($validated);
        /** @var User $owner */
        $owner = $provisioned['owner'];
        $shop = $provisioned['shop'];
        $subscription = $provisioned['subscription']->load('plan');

        $token = $owner->createToken($validated['device_name'] ?? 'android-pos')->plainTextToken;

        AuditLog::record($shop->id, $owner->id, $owner->role, 'shop.registered', 'shop', (string) $shop->id);

        return response()->json([
            'ok' => true,
            'token' => $token,
            'user' => $this->serializeUser($owner),
            'shop' => $shop,
            'subscription' => $subscription,
        ], 201);
    }

    public function login(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'mobile' => ['required', 'string', 'max:30'],
            'password' => ['required', 'string'],
            'shop_phone' => ['nullable', 'string', 'max:30'],
            'device_name' => ['nullable', 'string', 'max:100'],
        ]);

        $query = User::withoutGlobalScopes()->with('shop')->where('mobile', $validated['mobile']);
        if (! empty($validated['shop_phone'])) {
            $query->whereHas('shop', fn ($q) => $q->where('phone', $validated['shop_phone']));
        }

        /** @var User|null $user */
        $user = $query->first();

        if (! $user || ! Hash::check($validated['password'], $user->password)) {
            return response()->json([
                'ok' => false,
                'code' => 'INVALID_CREDENTIALS',
                'message' => 'Invalid mobile number or password.',
            ], 401);
        }

        if (! $user->is_active) {
            return response()->json([
                'ok' => false,
                'code' => 'USER_DEACTIVATED',
                'message' => 'Your employee account has been deactivated by the shop owner.',
            ], 403);
        }

        if ($user->shop && ! $user->shop->is_active) {
            return response()->json([
                'ok' => false,
                'code' => 'SHOP_SUSPENDED',
                'message' => 'This shop account is suspended. Please contact JB Technologies support.',
            ], 403);
        }

        $user->update(['last_login_at' => now()]);
        $token = $user->createToken($validated['device_name'] ?? 'android-pos')->plainTextToken;

        $subscription = $user->shop_id
            ? ShopSubscription::withoutGlobalScopes()->with('plan')->where('shop_id', $user->shop_id)->latest('id')->first()
            : null;

        if ($subscription) {
            $resolved = $subscription->resolvedStatus();
            if ($resolved !== $subscription->status) {
                $subscription->update(['status' => $resolved]);
            }
        }

        AuditLog::record($user->shop_id, $user->id, $user->role, 'auth.login', 'user', (string) $user->id);

        return response()->json([
            'ok' => true,
            'token' => $token,
            'user' => $this->serializeUser($user),
            'shop' => $user->shop,
            'subscription' => $subscription,
        ]);
    }

    public function requestPasswordReset(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'mobile' => ['required', 'string', 'max:30'],
        ]);

        $user = User::withoutGlobalScopes()->where('mobile', $validated['mobile'])->first();
        if ($user) {
            $otp = (string) random_int(100000, 999999);
            $user->update([
                'password_reset_otp' => Hash::make($otp),
                'password_reset_expires_at' => now()->addMinutes(10),
            ]);
            AuditLog::record($user->shop_id, $user->id, $user->role, 'auth.password_reset_requested', 'user', (string) $user->id);
        }

        // Always return uniform response to prevent mobile enumeration
        return response()->json([
            'ok' => true,
            'message' => 'If the mobile number is registered, a 6-digit verification code has been dispatched.',
        ]);
    }

    public function confirmPasswordReset(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'mobile' => ['required', 'string', 'max:30'],
            'otp' => ['required', 'string', 'size:6'],
            'new_password' => ['required', 'string', 'min:8'],
        ]);

        $user = User::withoutGlobalScopes()->where('mobile', $validated['mobile'])->first();

        if (
            ! $user
            || ! $user->password_reset_otp
            || ! $user->password_reset_expires_at
            || $user->password_reset_expires_at->isPast()
            || ! Hash::check($validated['otp'], $user->password_reset_otp)
        ) {
            return response()->json([
                'ok' => false,
                'code' => 'INVALID_OR_EXPIRED_OTP',
                'message' => 'Verification code is invalid or expired.',
            ], 422);
        }

        $user->update([
            'password' => Hash::make($validated['new_password']),
            'password_reset_otp' => null,
            'password_reset_expires_at' => null,
        ]);
        $user->tokens()->delete();

        AuditLog::record($user->shop_id, $user->id, $user->role, 'auth.password_reset_completed', 'user', (string) $user->id);

        return response()->json([
            'ok' => true,
            'message' => 'Password updated successfully. You may now log in.',
        ]);
    }

    public function me(Request $request): JsonResponse
    {
        $user = $request->user()->load('shop');
        $subscription = $user->shop_id
            ? ShopSubscription::withoutGlobalScopes()->with('plan')->where('shop_id', $user->shop_id)->latest('id')->first()
            : null;

        return response()->json([
            'ok' => true,
            'user' => $this->serializeUser($user),
            'shop' => $user->shop,
            'subscription' => $subscription,
        ]);
    }

    public function logout(Request $request): JsonResponse
    {
        $request->user()?->currentAccessToken()?->delete();

        return response()->json(['ok' => true]);
    }

    private function serializeUser(User $user): array
    {
        return [
            'id' => $user->id,
            'shop_id' => $user->shop_id,
            'name' => $user->name,
            'mobile' => $user->mobile,
            'email' => $user->email,
            'role' => $user->role,
            'locale' => $user->locale,
            'is_active' => $user->is_active,
            'permissions' => $user->permissions(),
        ];
    }
}
