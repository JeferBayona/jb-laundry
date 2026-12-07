import 'dart:math' as math;
import '../models/order_and_payment.dart';

class BillingComputation {
  const BillingComputation({
    required this.lines,
    required this.totalGarments,
    required this.totalWeightKg,
    required this.subtotal,
    required this.discountAmount,
    required this.vatAmount,
    required this.totalAmount,
    required this.appliedPaid,
    required this.changeDue,
    required this.balanceDue,
    required this.paymentStatus,
  });

  final List<OrderLineItem> lines;
  final int totalGarments;
  final double totalWeightKg;
  final double subtotal;
  final double discountAmount;
  final double vatAmount;
  final double totalAmount;
  final double appliedPaid;
  final double changeDue;
  final double balanceDue;
  final String paymentStatus;
}

class BillingCalculator {
  const BillingCalculator();

  double roundToDecimals(double value, int decimals) {
    final factor = math.pow(10, decimals).toDouble();
    return (value * factor).roundToDouble() / factor;
  }

  BillingComputation compute({
    required List<OrderLineItem> rawItems,
    String discountType = 'fixed',
    double discountValue = 0.0,
    bool vatEnabled = true,
    double vatRate = 12.0,
    String paymentMode = 'full', // 'full' | 'partial' | 'pay_later'
    double enteredPaid = 0.0,
    int decimals = 2,
  }) {
    var subtotal = 0.0;
    var totalGarments = 0;
    var totalWeightKg = 0.0;
    final computedLines = <OrderLineItem>[];

    for (final item in rawItems) {
      final qty = math.max(0.0, item.quantity);
      final rate = math.max(0.0, item.unitRate);
      final lineTotal = roundToDecimals(qty * rate, decimals);
      subtotal = roundToDecimals(subtotal + lineTotal, decimals);

      if (item.isPerKg) {
        totalWeightKg = roundToDecimals(totalWeightKg + qty, 3);
        totalGarments += 1;
      } else {
        totalGarments += qty.round();
      }

      computedLines.add(item.copyWith(quantity: qty, lineTotal: lineTotal));
    }

    final safeDiscountVal = math.max(0.0, discountValue);
    final discountAmount = discountType == 'percentage'
        ? roundToDecimals(
            subtotal * (math.min(100.0, safeDiscountVal) / 100.0),
            decimals,
          )
        : math.min(subtotal, roundToDecimals(safeDiscountVal, decimals));

    final taxable = math.max(
      0.0,
      roundToDecimals(subtotal - discountAmount, decimals),
    );
    final effectiveVatRate = vatEnabled ? math.max(0.0, vatRate) : 0.0;
    final vatAmount = roundToDecimals(
      taxable * (effectiveVatRate / 100.0),
      decimals,
    );
    final totalAmount = roundToDecimals(taxable + vatAmount, decimals);

    final rawPaid = switch (paymentMode) {
      'full' => totalAmount,
      'partial' => math.max(0.0, roundToDecimals(enteredPaid, decimals)),
      _ => 0.0,
    };

    final appliedPaid = math.min(totalAmount, rawPaid);
    final changeDue = math.max(
      0.0,
      roundToDecimals(rawPaid - totalAmount, decimals),
    );
    var balanceDue = math.max(
      0.0,
      roundToDecimals(totalAmount - appliedPaid, decimals),
    );

    var paymentStatus = 'unpaid';
    if (totalAmount <= 0 || balanceDue <= 0.0001) {
      paymentStatus = 'paid';
      balanceDue = 0.0;
    } else if (appliedPaid > 0) {
      paymentStatus = 'partial';
    }

    return BillingComputation(
      lines: computedLines,
      totalGarments: totalGarments,
      totalWeightKg: totalWeightKg,
      subtotal: subtotal,
      discountAmount: discountAmount,
      vatAmount: vatAmount,
      totalAmount: totalAmount,
      appliedPaid: appliedPaid,
      changeDue: changeDue,
      balanceDue: balanceDue,
      paymentStatus: paymentStatus,
    );
  }

  static String formatCurrency(
    double amount, {
    String currencyCode = 'PHP',
    int? decimals,
  }) {
    final resolvedDecimals = decimals ?? (currencyCode == 'OMR' ? 3 : 2);
    final prefix = switch (currencyCode) {
      'PHP' => '₱',
      'USD' => '\$',
      _ => currencyCode,
    };
    return '$prefix ${amount.toStringAsFixed(resolvedDecimals)}';
  }
}
