<?php

namespace App\Http\Controllers\Api;

use App\Models\Customer;
use App\Models\GarmentPrice;
use App\Models\LaundryOrder;
use App\Models\WorkflowStage;
use App\Services\OfflineSyncService;
use Carbon\Carbon;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;

class SyncController extends Controller
{
    public function push(Request $request, OfflineSyncService $syncService): JsonResponse
    {
        $actor = $request->user();
        $validated = $request->validate([
            'device_id' => ['required', 'string', 'max:80'],
            'operations' => ['required', 'array', 'max:200'],
            'operations.*.operation_uuid' => ['required', 'string', 'max:36'],
            'operations.*.entity_type' => ['required', 'string', 'in:customer,order,status_update,payment'],
            'operations.*.entity_client_uuid' => ['required', 'string', 'max:36'],
            'operations.*.action' => ['required', 'string', 'max:30'],
            'operations.*.client_timestamp' => ['required', 'date'],
            'operations.*.payload' => ['required', 'array'],
        ]);

        $results = $syncService->processPushBatch(
            shop: $actor->shop,
            actor: $actor,
            deviceId: $validated['device_id'],
            operations: $validated['operations']
        );

        return response()->json([
            'ok' => true,
            'server_time' => now()->toIso8601String(),
            'results' => $results,
        ]);
    }

    public function pull(Request $request): JsonResponse
    {
        $sinceParam = $request->query('since');
        $since = $sinceParam ? Carbon::parse((string) $sinceParam) : now()->subDays(30);

        return response()->json([
            'ok' => true,
            'server_time' => now()->toIso8601String(),
            'shop' => $request->user()->shop,
            'workflow_stages' => WorkflowStage::where('is_active', true)->orderBy('sequence_order')->get(),
            'catalog_prices' => GarmentPrice::with(['garment', 'service'])->where('is_active', true)->get(),
            'customers' => Customer::where('updated_at', '>=', $since)->limit(500)->get(),
            'orders' => LaundryOrder::with(['items', 'payments'])
                ->where('updated_at', '>=', $since)
                ->orderByDesc('updated_at')
                ->limit(500)
                ->get(),
        ]);
    }
}
