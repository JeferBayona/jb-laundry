<?php

namespace App\Models\Concerns;

use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;

/**
 * Enforces strict multi-tenant data isolation at the ORM query & creation level.
 * Every shop's data is completely isolated from other laundry businesses.
 */
trait BelongsToShop
{
    public static function bootBelongsToShop(): void
    {
        static::addGlobalScope('shop_tenant', function (Builder $builder): void {
            $user = Auth::user();
            if ($user && ! $user->is_platform_admin && $user->shop_id !== null) {
                $builder->where($builder->getModel()->getTable().'.shop_id', $user->shop_id);
            }
        });

        static::creating(function (Model $model): void {
            $user = Auth::user();
            if (empty($model->shop_id) && $user && $user->shop_id !== null) {
                $model->shop_id = $user->shop_id;
            }
        });
    }
}
