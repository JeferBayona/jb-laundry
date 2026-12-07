import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../../data/services/receipt_printer_service.dart';
import '../../../../domain/models/order_and_payment.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../../../domain/use_cases/billing_calculator.dart';
import '../../../../l10n/app_localizations.dart';

class ReceiptPreviewSheet extends StatelessWidget {
  const ReceiptPreviewSheet({
    super.key,
    required this.shop,
    required this.order,
    required this.printerService,
  });

  final ShopProfile shop;
  final LaundryOrderModel order;
  final ReceiptPrinterService printerService;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String fmt(double v) => BillingCalculator.formatCurrency(
          v,
          currencyCode: shop.currencyCode,
          decimals: shop.currencyDecimals,
        );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Receipt — ${order.orderNumber}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Column(
                  children: <Widget>[
                    Text(
                      shop.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      '${shop.phone} · ${shop.receiptWidthMm}mm Thermal Ready',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const Divider(height: 20),
                    _row('Invoice No', order.invoiceNumber),
                    _row('Customer', order.customerName),
                    if (order.customerMobile != null)
                      _row('Mobile', order.customerMobile!),
                    const Divider(height: 20),
                    ...order.items.map(
                      (i) => _row(
                        '${i.garmentName} (${i.isPerKg ? "${i.quantity}kg" : "${i.quantity.toInt()}pc"})',
                        fmt(i.lineTotal),
                      ),
                    ),
                    const Divider(height: 20),
                    _row(l10n.subtotal, fmt(order.subtotal)),
                    if (order.discountAmount > 0)
                      _row(l10n.discount, '-${fmt(order.discountAmount)}'),
                    if (shop.vatEnabled) _row(l10n.vat, fmt(order.vatAmount)),
                    _row(l10n.totalAmount, fmt(order.totalAmount), bold: true),
                    _row(l10n.amountPaid, fmt(order.amountPaid)),
                    _row(l10n.balanceDue, fmt(order.balanceDue), bold: true),
                    _row('Status', order.paymentStatus.toUpperCase()),
                    const SizedBox(height: 12),
                    QrImageView(
                      data: order.qrCodeValue,
                      size: 108,
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () async {
                  final ok = await printerService.printViaBluetoothThermal(
                    shop: shop,
                    order: order,
                  );
                  if (!ok && context.mounted) {
                    await printerService.previewOrPrintSystemDialog(
                      shop: shop,
                      order: order,
                    );
                  }
                },
                icon: const Icon(Icons.print),
                label: Text('${l10n.printThermal} (${shop.receiptWidthMm}mm / PDF)'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => printerService.shareInvoiceViaWhatsApp(
                  shop: shop,
                  order: order,
                ),
                icon: const Icon(Icons.chat_outlined, color: Color(0xFF16A34A)),
                label: Text(l10n.shareWhatsApp),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String left, String right, {bool bold = false}) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
      fontSize: bold ? 15 : 13,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Expanded(child: Text(left, style: style)),
          Text(right, style: style),
        ],
      ),
    );
  }
}
