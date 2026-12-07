<?php

namespace App\Http\Controllers\Api;

use App\Models\LaundryOrder;
use App\Models\LaundryOrderItem;
use App\Models\Payment;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;
use Symfony\Component\HttpFoundation\StreamedResponse;

class ReportController extends Controller
{
    /**
     * Module 09: All 10 non-accountant-friendly business metrics in one clean overview.
     */
    public function overview(Request $request): JsonResponse
    {
        $todayStart = now()->startOfDay();
        $todayEnd = now()->endOfDay();
        $monthStart = now()->startOfMonth();
        $monthEnd = now()->endOfMonth();

        $dailySales = (float) LaundryOrder::whereBetween('ordered_at', [$todayStart, $todayEnd])->sum('total_amount');
        $monthlySales = (float) LaundryOrder::whereBetween('ordered_at', [$monthStart, $monthEnd])->sum('total_amount');

        $totalOrders = LaundryOrder::whereBetween('ordered_at', [$monthStart, $monthEnd])->count();
        $pendingOrders = LaundryOrder::whereIn('current_stage_code', ['received', 'processing', 'washing', 'ironing'])->count();
        $readyOrders = LaundryOrder::where('current_stage_code', 'ready')->count();
        $deliveredOrders = LaundryOrder::where('current_stage_code', 'delivered')
            ->whereBetween('updated_at', [$monthStart, $monthEnd])
            ->count();

        $cashCollections = (float) Payment::where('transaction_type', 'payment')
            ->where('payment_method', 'cash')
            ->whereBetween('paid_at', [$monthStart, $monthEnd])
            ->sum('amount');

        $cardCollections = (float) Payment::where('transaction_type', 'payment')
            ->where('payment_method', 'card')
            ->whereBetween('paid_at', [$monthStart, $monthEnd])
            ->sum('amount');

        $otherCollections = (float) Payment::where('transaction_type', 'payment')
            ->whereNotIn('payment_method', ['cash', 'card'])
            ->whereBetween('paid_at', [$monthStart, $monthEnd])
            ->sum('amount');

        $outstandingPayments = (float) LaundryOrder::where('balance_due', '>', 0)->sum('balance_due');

        $topServices = LaundryOrderItem::select(
            'garment_name',
            'service_name',
            DB::raw('SUM(quantity) as total_quantity'),
            DB::raw('SUM(line_total) as total_revenue'),
            DB::raw('COUNT(*) as order_lines_count')
        )
            ->groupBy('garment_name', 'service_name')
            ->orderByDesc('total_revenue')
            ->limit(10)
            ->get();

        return response()->json([
            'ok' => true,
            'period_month' => now()->format('Y-m'),
            'reports' => [
                'daily_sales' => $dailySales,
                'monthly_sales' => $monthlySales,
                'total_orders' => $totalOrders,
                'pending_orders' => $pendingOrders,
                'ready_orders' => $readyOrders,
                'delivered_orders' => $deliveredOrders,
                'cash_collections' => $cashCollections,
                'card_collections' => $cardCollections,
                'other_collections' => $otherCollections,
                'outstanding_payments' => $outstandingPayments,
                'most_frequently_used_services' => $topServices,
            ],
        ]);
    }

    /**
     * Section 5 Compliance: Historical invoice & order export remains accessible
     * even when a shop's subscription has expired (read-only mode).
     */
    public function exportCsv(): StreamedResponse
    {
        $orders = LaundryOrder::with('customer')->orderByDesc('ordered_at')->get();

        return response()->streamDownload(function () use ($orders): void {
            $out = fopen('php://output', 'w');
            fputcsv($out, [
                'Order Number',
                'Invoice Number',
                'Order Date',
                'Customer Name',
                'Customer Mobile',
                'Stage',
                'Subtotal',
                'Discount',
                'VAT',
                'Total Amount',
                'Amount Paid',
                'Balance Due',
                'Payment Status',
            ]);

            foreach ($orders as $o) {
                fputcsv($out, [
                    $o->order_number,
                    $o->invoice_number,
                    $o->ordered_at?->toIso8601String(),
                    $o->customerDisplayName(),
                    $o->recipientMobile(),
                    $o->current_stage_code,
                    $o->subtotal,
                    $o->discount_amount,
                    $o->vat_amount,
                    $o->total_amount,
                    $o->amount_paid,
                    $o->balance_due,
                    $o->payment_status,
                ]);
            }

            fclose($out);
        }, 'jb-laundry-orders-export-'.now()->format('Ymd-His').'.csv', [
            'Content-Type' => 'text/csv; charset=UTF-8',
        ]);
    }
}
