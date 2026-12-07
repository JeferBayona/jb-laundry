import 'package:flutter_test/flutter_test.dart';
import 'package:jb_laundry/domain/models/order_and_payment.dart';
import 'package:jb_laundry/domain/use_cases/billing_calculator.dart';

void main() {
  const calculator = BillingCalculator();

  group('BillingCalculator (PHP 2-decimal & OMR 3-decimal POS tests)', () {
    test('calculates multi-garment per-kg and per-piece order with VAT and partial payment', () {
      final items = <OrderLineItem>[
        const OrderLineItem(
          catalogPriceId: 1,
          garmentName: 'Regular Load (Kg)',
          serviceName: 'Washing & Ironing',
          pricingUnit: 'per_kg',
          quantity: 3.5,
          unitRate: 25.00,
          lineTotal: 87.50,
        ),
        const OrderLineItem(
          catalogPriceId: 2,
          garmentName: 'Shirt',
          serviceName: 'Washing & Ironing',
          pricingUnit: 'per_piece',
          quantity: 2,
          unitRate: 35.00,
          lineTotal: 70.00,
        ),
      ];

      final result = calculator.compute(
        rawItems: items,
        discountType: 'fixed',
        discountValue: 7.50,
        vatEnabled: true,
        vatRate: 12.0,
        paymentMode: 'partial',
        enteredPaid: 100.00,
        decimals: 2,
      );

      // Subtotal = 87.50 + 70.00 = 157.50
      // Taxable = 157.50 - 7.50 = 150.00
      // VAT (12%) = 18.00 -> Total = 168.00
      // Partial Paid = 100.00 -> Balance Due = 68.00 ('partial')
      expect(result.subtotal, 157.50);
      expect(result.discountAmount, 7.50);
      expect(result.vatAmount, 18.00);
      expect(result.totalAmount, 168.00);
      expect(result.appliedPaid, 100.00);
      expect(result.balanceDue, 68.00);
      expect(result.paymentStatus, 'partial');
    });

    test('supports OMR 3-decimal currency precision without rounding drift', () {
      final items = <OrderLineItem>[
        const OrderLineItem(
          catalogPriceId: 4,
          garmentName: 'Abaya',
          serviceName: 'Washing',
          pricingUnit: 'per_piece',
          quantity: 3,
          unitRate: 0.800,
          lineTotal: 2.400,
        ),
      ];

      final result = calculator.compute(
        rawItems: items,
        vatEnabled: true,
        vatRate: 5.0,
        paymentMode: 'full',
        decimals: 3,
      );

      expect(result.subtotal, 2.400);
      expect(result.vatAmount, 0.120);
      expect(result.totalAmount, 2.520);
      expect(result.balanceDue, 0.0);
      expect(result.paymentStatus, 'paid');
      expect(
        BillingCalculator.formatCurrency(
          result.totalAmount,
          currencyCode: 'OMR',
        ),
        'OMR 2.520',
      );
    });
  });
}
