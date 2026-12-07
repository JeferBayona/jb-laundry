import 'dart:convert';
import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../domain/models/order_and_payment.dart';
import '../../domain/models/shop_and_user.dart';
import '../../domain/use_cases/billing_calculator.dart';

/// Module 08: Professional Receipt Generator for 58mm & 80mm ESC/POS Thermal Printers,
/// PDF Invoices, and WhatsApp Receipt Sharing.
class ReceiptPrinterService {
  /// Builds raw ESC/POS byte stream compatible with standard 58mm (32 cols) and 80mm (48 cols) Android printers.
  List<int> buildEscPosBytes({
    required ShopProfile shop,
    required LaundryOrderModel order,
  }) {
    final cols = shop.receiptWidthMm >= 80 ? 48 : 32;
    final divider = '-' * cols;
    final bytes = <int>[];

    void addCmd(List<int> cmd) => bytes.addAll(cmd);
    void addLine(String text) {
      bytes.addAll(utf8.encode('$text\n'));
    }

    String padLeftRight(String left, String right) {
      final maxLeft = cols - right.length - 1;
      final cleanLeft =
          left.length > maxLeft ? left.substring(0, maxLeft) : left;
      final spaces = ' ' * (cols - cleanLeft.length - right.length);
      return '$cleanLeft$spaces$right';
    }

    String fmt(double amount) => BillingCalculator.formatCurrency(
          amount,
          currencyCode: shop.currencyCode,
          decimals: shop.currencyDecimals,
        );

    // ESC @ (Initialize printer)
    addCmd(<int>[0x1B, 0x40]);
    // Center align + Bold On
    addCmd(<int>[0x1B, 0x61, 0x01, 0x1B, 0x45, 0x01]);
    addLine(shop.name.toUpperCase());
    addCmd(<int>[0x1B, 0x45, 0x00]); // Bold off
    if (shop.address.isNotEmpty) addLine(shop.address);
    addLine('Tel: ${shop.phone}');
    if (shop.vatRegistrationNumber != null &&
        shop.vatRegistrationNumber!.isNotEmpty) {
      addLine('VAT Reg: ${shop.vatRegistrationNumber}');
    }
    addLine(divider);

    // Left align
    addCmd(<int>[0x1B, 0x61, 0x00]);
    addLine(padLeftRight('Order No:', order.orderNumber));
    addLine(padLeftRight('Invoice:', order.invoiceNumber));
    addLine(
      padLeftRight(
        'Date:',
        order.orderedAt.toIso8601String().substring(0, 16).replaceAll('T', ' '),
      ),
    );
    addLine(padLeftRight('Customer:', order.customerName));
    if (order.customerMobile != null && order.customerMobile!.isNotEmpty) {
      addLine(padLeftRight('Mobile:', order.customerMobile!));
    }
    if (order.expectedCollectionAt != null) {
      addLine(
        padLeftRight(
          'Ready Date:',
          order.expectedCollectionAt!.toIso8601String().substring(0, 10),
        ),
      );
    }
    addLine(divider);

    for (final item in order.items) {
      final unitLabel = item.isPerKg
          ? '${item.quantity.toStringAsFixed(2)}kg'
          : '${item.quantity.toInt()}pc';
      addLine('${item.garmentName} (${item.serviceName})');
      addLine(
        padLeftRight(
          '  $unitLabel x ${item.unitRate.toStringAsFixed(shop.currencyDecimals)}',
          fmt(item.lineTotal),
        ),
      );
    }

    addLine(divider);
    addLine(padLeftRight('Subtotal:', fmt(order.subtotal)));
    if (order.discountAmount > 0) {
      addLine(padLeftRight('Discount:', '-${fmt(order.discountAmount)}'));
    }
    if (shop.vatEnabled) {
      addLine(
        padLeftRight(
          'VAT (${order.vatRate.toStringAsFixed(1)}%):',
          fmt(order.vatAmount),
        ),
      );
    }
    addCmd(<int>[0x1B, 0x45, 0x01]); // Bold Total
    addLine(padLeftRight('TOTAL:', fmt(order.totalAmount)));
    addCmd(<int>[0x1B, 0x45, 0x00]);
    addLine(padLeftRight('Paid:', fmt(order.amountPaid)));
    addLine(padLeftRight('Balance Due:', fmt(order.balanceDue)));
    addLine(padLeftRight('Status:', order.paymentStatus.toUpperCase()));
    addLine(divider);

    // Center align + Native ESC/POS QR Code (GS ( k)
    addCmd(<int>[0x1B, 0x61, 0x01]);
    final qrBytes = utf8.encode(order.qrCodeValue);
    final pL = (qrBytes.length + 3) % 256;
    final pH = (qrBytes.length + 3) ~/ 256;
    addCmd(<int>[0x1D, 0x28, 0x6B, 0x04, 0x00, 0x31, 0x41, 0x32, 0x00]);
    addCmd(<int>[0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x43, 0x06]);
    addCmd(<int>[0x1D, 0x28, 0x6B, pL, pH, 0x31, 0x50, 0x30, ...qrBytes]);
    addCmd(<int>[0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x51, 0x30]);

    addLine('\n${shop.receiptFooterNote}\n\n');
    // Partial Cut
    addCmd(<int>[0x1D, 0x56, 0x42, 0x00]);

    return bytes;
  }

  Future<bool> printViaBluetoothThermal({
    required ShopProfile shop,
    required LaundryOrderModel order,
  }) async {
    final connected = await PrintBluetoothThermal.connectionStatus;
    if (!connected) return false;
    final bytes = buildEscPosBytes(shop: shop, order: order);
    return PrintBluetoothThermal.writeBytes(bytes);
  }

  /// Generates a clean 58mm or 80mm roll PDF receipt (also works with USB/Wi-Fi Android Print Service).
  Future<Uint8List> buildPdfInvoice({
    required ShopProfile shop,
    required LaundryOrderModel order,
  }) async {
    final doc = pw.Document();
    final pageFormat = shop.receiptWidthMm >= 80
        ? PdfPageFormat.roll80
        : PdfPageFormat.roll57;

    String fmt(double amount) => BillingCalculator.formatCurrency(
          amount,
          currencyCode: shop.currencyCode,
          decimals: shop.currencyDecimals,
        );

    doc.addPage(
      pw.Page(
        pageFormat: pageFormat,
        margin: const pw.EdgeInsets.all(10),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: <pw.Widget>[
            pw.Center(
              child: pw.Text(
                shop.name,
                style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            if (shop.address.isNotEmpty)
              pw.Center(
                child: pw.Text(
                  shop.address,
                  style: const pw.TextStyle(fontSize: 8),
                ),
              ),
            pw.Center(
              child: pw.Text(
                'Tel: ${shop.phone}',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ),
            if (shop.vatRegistrationNumber != null)
              pw.Center(
                child: pw.Text(
                  'VAT Reg: ${shop.vatRegistrationNumber}',
                  style: const pw.TextStyle(fontSize: 8),
                ),
              ),
            pw.Divider(),
            pw.Text(
              'Order: ${order.orderNumber}',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(
              'Invoice: ${order.invoiceNumber}',
              style: const pw.TextStyle(fontSize: 8),
            ),
            pw.Text(
              'Customer: ${order.customerName} ${order.customerMobile ?? ""}',
              style: const pw.TextStyle(fontSize: 8),
            ),
            if (order.expectedCollectionAt != null)
              pw.Text(
                'Expected Ready: ${order.expectedCollectionAt!.toIso8601String().substring(0, 10)}',
                style: const pw.TextStyle(fontSize: 8),
              ),
            pw.Divider(),
            ...order.items.map(
              (item) => pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 2),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: <pw.Widget>[
                    pw.Expanded(
                      child: pw.Text(
                        '${item.garmentName} (${item.serviceName}) x ${item.isPerKg ? "${item.quantity}kg" : "${item.quantity.toInt()}"}',
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ),
                    pw.Text(
                      fmt(item.lineTotal),
                      style: const pw.TextStyle(fontSize: 8),
                    ),
                  ],
                ),
              ),
            ),
            pw.Divider(),
            _pdfRow('Subtotal', fmt(order.subtotal)),
            if (order.discountAmount > 0)
              _pdfRow('Discount', '-${fmt(order.discountAmount)}'),
            if (shop.vatEnabled) _pdfRow('VAT', fmt(order.vatAmount)),
            _pdfRow('TOTAL', fmt(order.totalAmount), bold: true),
            _pdfRow('Paid', fmt(order.amountPaid)),
            _pdfRow('Balance Due', fmt(order.balanceDue), bold: true),
            _pdfRow('Payment Status', order.paymentStatus.toUpperCase()),
            pw.SizedBox(height: 8),
            pw.Center(
              child: pw.BarcodeWidget(
                barcode: pw.Barcode.qrCode(),
                data: order.qrCodeValue,
                width: 68,
                height: 68,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Center(
              child: pw.Text(
                shop.receiptFooterNote,
                textAlign: pw.TextAlign.center,
                style: const pw.TextStyle(fontSize: 7),
              ),
            ),
          ],
        ),
      ),
    );

    return doc.save();
  }

  Future<void> previewOrPrintSystemDialog({
    required ShopProfile shop,
    required LaundryOrderModel order,
  }) async {
    await Printing.layoutPdf(
      name: '${order.orderNumber}-receipt.pdf',
      onLayout: (_) => buildPdfInvoice(shop: shop, order: order),
    );
  }

  Future<bool> shareInvoiceViaWhatsApp({
    required ShopProfile shop,
    required LaundryOrderModel order,
  }) async {
    String fmt(double amount) => BillingCalculator.formatCurrency(
          amount,
          currencyCode: shop.currencyCode,
          decimals: shop.currencyDecimals,
        );

    final text = StringBuffer()
      ..writeln('*${shop.name}*')
      ..writeln('Order No: *${order.orderNumber}*')
      ..writeln('Invoice: ${order.invoiceNumber}')
      ..writeln('Customer: ${order.customerName}')
      ..writeln('Total: *${fmt(order.totalAmount)}*')
      ..writeln('Paid: ${fmt(order.amountPaid)}')
      ..writeln('Balance Due: *${fmt(order.balanceDue)}*')
      ..writeln('Status: ${order.currentStageCode.toUpperCase()}')
      ..writeln('Thank you for choosing ${shop.name}!');

    final cleanPhone =
        (order.customerMobile ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    final encoded = Uri.encodeComponent(text.toString());
    final uri = cleanPhone.isNotEmpty
        ? Uri.parse('https://wa.me/$cleanPhone?text=$encoded')
        : Uri.parse('https://wa.me/?text=$encoded');

    if (await canLaunchUrl(uri)) {
      return launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    return false;
  }

  pw.Widget _pdfRow(String label, String value, {bool bold = false}) {
    final style = pw.TextStyle(
      fontSize: bold ? 9.5 : 8,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: <pw.Widget>[
        pw.Text(label, style: style),
        pw.Text(value, style: style),
      ],
    );
  }
}
