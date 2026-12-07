<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class AuditLog extends Model
{
    public $timestamps = false;

    protected $fillable = [
        'shop_id',
        'actor_user_id',
        'actor_role',
        'action',
        'entity_type',
        'entity_id',
        'ip_address',
        'metadata_json',
        'created_at',
    ];

    protected $casts = [
        'created_at' => 'datetime',
    ];

    public static function record(
        ?int $shopId,
        ?int $actorId,
        ?string $actorRole,
        string $action,
        ?string $entityType = null,
        ?string $entityId = null,
        array $metadata = [],
        ?string $ip = null
    ): self {
        return self::create([
            'shop_id' => $shopId,
            'actor_user_id' => $actorId,
            'actor_role' => $actorRole,
            'action' => $action,
            'entity_type' => $entityType,
            'entity_id' => $entityId,
            'ip_address' => $ip ?? request()?->ip(),
            'metadata_json' => empty($metadata) ? null : json_encode($metadata),
            'created_at' => now(),
        ]);
    }
}
