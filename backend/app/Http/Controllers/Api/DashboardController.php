<?php

namespace App\Http\Controllers\Api;

use App\Models\LaundryOrder;
use App\Models\Payment;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;

class DashboardController extends Controller
{
    public function summary(Request $request): JsonResponse
    {
        $todayStart = now()->startOfDay();
        $todayEnd = now()->endOfDay();

        $todaysOrders = LaundryOrder::whereBetween('ordered_at', [$todayStart, $todayEnd])->count();
        $todaysSales = (float) LaundryOrder::whereBetween('ordered_at', [$todayStart, $todayEnd])->sum('total_amount');
        $todaysCollections = (float) Payment::where('transaction_type', 'payment')
            ->whereBetween('paid_at', [$todayStart, $todayEnd])
            ->sum('amount');

        $pendingOrders = LaundryOrder::where('current_stage_code', 'received')->count();
        $processingOrders = LaundryOrder::whereIn('current_stage_code', ['processing', 'washing', 'ironing'])->count();
        $readyForCollection = LaundryOrder::where('current_stage_code', 'ready')->count();
        $deliveredToday = LaundryOrder::where('current_stage_code', 'delivered')
            ->whereBetween('updated_at', [$todayStart, $todayEnd])
            ->count();

        $outstandingCustomerPayments = (float) LaundryOrder::where('balance_due', '>', 0)->sum('balance_due');

        return response()->json([
            'ok' => true,
            'summary' => [
                'todays_total_orders' => $todaysOrders,
                'todays_sales' => $todaysSales,
                'todays_collections' => $todaysCollections,
                'pending_orders' => $pendingOrders,
                'processing_orders' => $processingOrders,
                'ready_for_collection' => $readyForCollection,
                'delivered_orders' => $deliveredToday,
                'outstanding_customer_payments' => $outstandingCustomerPayments,
                'generated_at' => now()->toIso8601String(),
            ],
        ]);
    }
}
