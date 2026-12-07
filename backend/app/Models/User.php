<?php

namespace App\Models;

use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Notifications\Notifiable;
use Laravel\Sanctum\HasApiTokens;

class User extends Authenticatable
{
    use HasApiTokens, Notifiable;

    public const ROLE_PLATFORM_ADMIN = 'platform_admin';
    public const ROLE_OWNER = 'owner';
    public const ROLE_MANAGER = 'manager';
    public const ROLE_CASHIER = 'cashier';
    public const ROLE_STAFF = 'staff';

    protected $fillable = [
        'shop_id',
        'is_platform_admin',
        'name',
        'mobile',
        'email',
        'password',
        'role',
        'locale',
        'is_active',
        'password_reset_otp',
        'password_reset_expires_at',
        'last_login_at',
    ];

    protected $hidden = [
        'password',
        'password_reset_otp',
    ];

    protected $casts = [
        'is_platform_admin' => 'boolean',
        'is_active' => 'boolean',
        'password_reset_expires_at' => 'datetime',
        'last_login_at' => 'datetime',
    ];

    public function shop(): BelongsTo
    {
        return $this->belongsTo(Shop::class);
    }

    public function hasRole(string ...$roles): bool
    {
        return in_array($this->role, $roles, true);
    }

    public function permissions(): array
    {
        return match ($this->role) {
            self::ROLE_OWNER => ['*'],
            self::ROLE_MANAGER => ['orders.manage', 'customers.manage', 'reports.view', 'payments.view'],
            self::ROLE_CASHIER => ['billing.create', 'orders.view', 'orders.update_status', 'customers.manage', 'payments.manage'],
            self::ROLE_STAFF => ['orders.view', 'orders.update_status'],
            default => [],
        };
    }
}
