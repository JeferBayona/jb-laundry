<?php

namespace App\Http\Controllers\Api;

use App\Models\GarmentItem;
use App\Models\GarmentPrice;
use App\Models\ServiceType;
use App\Models\WorkflowStage;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;

class CatalogController extends Controller
{
    public function index(): JsonResponse
    {
        return response()->json([
            'ok' => true,
            'garments' => GarmentItem::orderBy('sort_order')->get(),
            'services' => ServiceType::orderBy('sort_order')->get(),
            'prices' => GarmentPrice::with(['garment', 'service'])->where('is_active', true)->get(),
            'workflow_stages' => WorkflowStage::where('is_active', true)->orderBy('sequence_order')->get(),
        ]);
    }

    public function upsertGarmentPrice(Request $request): JsonResponse
    {
        $shopId = $request->user()->shop_id;
        $validated = $request->validate([
            'garment_name_en' => ['required', 'string', 'max:100'],
            'garment_name_ar' => ['nullable', 'string', 'max:100'],
            'icon_key' => ['nullable', 'string', 'max:40'],
            'service_name_en' => ['required', 'string', 'max:100'],
            'service_name_ar' => ['nullable', 'string', 'max:100'],
            'pricing_unit' => ['required', 'string', 'in:per_piece,per_kg'],
            'rate' => ['required', 'numeric', 'min:0'],
        ]);

        $garment = GarmentItem::firstOrCreate(
            ['shop_id' => $shopId, 'name_en' => $validated['garment_name_en']],
            [
                'name_ar' => $validated['garment_name_ar'] ?? null,
                'icon_key' => $validated['icon_key'] ?? 'shirt',
                'is_active' => true,
            ]
        );

        $service = ServiceType::firstOrCreate(
            ['shop_id' => $shopId, 'name_en' => $validated['service_name_en']],
            [
                'name_ar' => $validated['service_name_ar'] ?? null,
                'pricing_unit' => $validated['pricing_unit'],
                'is_active' => true,
            ]
        );

        $price = GarmentPrice::updateOrCreate(
            [
                'shop_id' => $shopId,
                'garment_item_id' => $garment->id,
                'service_type_id' => $service->id,
            ],
            [
                'pricing_unit' => $validated['pricing_unit'],
                'rate' => $validated['rate'],
                'is_active' => true,
            ]
        );

        return response()->json([
            'ok' => true,
            'price' => $price->load(['garment', 'service']),
        ]);
    }

    public function updateWorkflowStages(Request $request): JsonResponse
    {
        $shopId = $request->user()->shop_id;
        $validated = $request->validate([
            'stages' => ['required', 'array', 'min:2'],
            'stages.*.code' => ['required', 'string', 'max:40'],
            'stages.*.name_en' => ['required', 'string', 'max:80'],
            'stages.*.name_ar' => ['nullable', 'string', 'max:80'],
            'stages.*.color_hex' => ['required', 'string', 'max:10'],
            'stages.*.sequence_order' => ['required', 'integer', 'min:1'],
            'stages.*.triggers_notification' => ['nullable', 'string', 'in:order_received,order_ready'],
            'stages.*.is_terminal' => ['nullable', 'boolean'],
            'stages.*.is_active' => ['nullable', 'boolean'],
        ]);

        foreach ($validated['stages'] as $stageData) {
            WorkflowStage::updateOrCreate(
                ['shop_id' => $shopId, 'code' => $stageData['code']],
                [
                    'name_en' => $stageData['name_en'],
                    'name_ar' => $stageData['name_ar'] ?? null,
                    'color_hex' => $stageData['color_hex'],
                    'sequence_order' => $stageData['sequence_order'],
                    'triggers_notification' => $stageData['triggers_notification'] ?? null,
                    'is_terminal' => (bool) ($stageData['is_terminal'] ?? false),
                    'is_active' => (bool) ($stageData['is_active'] ?? true),
                ]
            );
        }

        return response()->json([
            'ok' => true,
            'workflow_stages' => WorkflowStage::orderBy('sequence_order')->get(),
        ]);
    }

    public function updateShopSettings(Request $request): JsonResponse
    {
        $shop = $request->user()->shop;
        $validated = $request->validate([
            'name' => ['sometimes', 'string', 'max:160'],
            'address' => ['nullable', 'string', 'max:500'],
            'order_prefix' => ['sometimes', 'string', 'max:12'],
            'currency_code' => ['sometimes', 'string', 'in:PHP,OMR,USD,AED,SAR'],
            'vat_enabled' => ['sometimes', 'boolean'],
            'vat_rate' => ['sometimes', 'numeric', 'min:0', 'max:50'],
            'vat_registration_number' => ['nullable', 'string', 'max:64'],
            'default_locale' => ['sometimes', 'string', 'in:en,ar'],
            'receipt_width_mm' => ['sometimes', 'integer', 'in:58,80'],
            'receipt_footer_note' => ['nullable', 'string', 'max:255'],
        ]);

        if (isset($validated['currency_code'])) {
            $currencies = config('subscriptions.currencies', []);
            $validated['currency_decimals'] = $currencies[$validated['currency_code']]['decimals'] ?? 2;
        }

        $shop->update($validated);

        return response()->json([
            'ok' => true,
            'shop' => $shop->fresh(),
        ]);
    }
}
