<?php

namespace App\Services;

class BillingCalculatorService
{
    /**
     * Deterministically calculates order totals, discounts, VAT, and outstanding balance.
     *
     * @param  array<int, array{quantity: float|int, unit_rate: float|int, pricing_unit?: string}>  $items
     */
    public function calculateOrderTotals(
        array $items,
        string $discountType = 'fixed',
        float $discountValue = 0.0,
        bool $vatEnabled = true,
        float $vatRate = 0.0,
        float $amountPaid = 0.0,
        int $decimals = 2
    ): array {
        $subtotal = 0.0;
        $totalGarments = 0;
        $totalWeightKg = 0.0;
        $computedLines = [];

        foreach ($items as $item) {
            $qty = max(0.0, (float) ($item['quantity'] ?? 0));
            $rate = max(0.0, (float) ($item['unit_rate'] ?? 0));
            $unit = $item['pricing_unit'] ?? 'per_piece';

            $lineTotal = round($qty * $rate, $decimals);
            $subtotal = round($subtotal + $lineTotal, $decimals);

            if ($unit === 'per_kg') {
                $totalWeightKg = round($totalWeightKg + $qty, 3);
                $totalGarments += (int) ($item['piece_count'] ?? 1);
            } else {
                $totalGarments += (int) round($qty);
            }

            $computedLines[] = array_merge($item, [
                'quantity' => $qty,
                'unit_rate' => $rate,
                'pricing_unit' => $unit,
                'line_total' => $lineTotal,
            ]);
        }

        $discountValue = max(0.0, $discountValue);
        if ($discountType === 'percentage') {
            $clampedPct = min(100.0, $discountValue);
            $discountAmount = round($subtotal * ($clampedPct / 100.0), $decimals);
        } else {
            $discountAmount = min($subtotal, round($discountValue, $decimals));
        }

        $taxableAmount = max(0.0, round($subtotal - $discountAmount, $decimals));
        $effectiveVatRate = $vatEnabled ? max(0.0, $vatRate) : 0.0;
        $vatAmount = round($taxableAmount * ($effectiveVatRate / 100.0), $decimals);
        $totalAmount = round($taxableAmount + $vatAmount, $decimals);

        $cleanPaid = max(0.0, round($amountPaid, $decimals));
        $appliedPaid = min($totalAmount, $cleanPaid);
        $balanceDue = max(0.0, round($totalAmount - $appliedPaid, $decimals));

        $paymentStatus = 'unpaid';
        if ($totalAmount <= 0 || $balanceDue <= 0.0001) {
            $paymentStatus = 'paid';
            $balanceDue = 0.0;
        } elseif ($appliedPaid > 0) {
            $paymentStatus = 'partial';
        }

        return [
            'lines' => $computedLines,
            'total_garments' => $totalGarments,
            'total_weight_kg' => $totalWeightKg,
            'subtotal' => $subtotal,
            'discount_type' => $discountType,
            'discount_value' => $discountValue,
            'discount_amount' => $discountAmount,
            'vat_rate' => $effectiveVatRate,
            'vat_amount' => $vatAmount,
            'total_amount' => $totalAmount,
            'amount_paid' => $appliedPaid,
            'change_due' => max(0.0, round($cleanPaid - $totalAmount, $decimals)),
            'balance_due' => $balanceDue,
            'payment_status' => $paymentStatus,
        ];
    }

    public function formatMoney(float $amount, string $currencyCode, int $decimals = 2): string
    {
        $currencies = config('subscriptions.currencies', []);
        $symbol = $currencies[$currencyCode]['symbol'] ?? $currencyCode;
        $dec = $currencies[$currencyCode]['decimals'] ?? $decimals;

        return $symbol.' '.number_format($amount, (int) $dec, '.', ',');
    }
}
