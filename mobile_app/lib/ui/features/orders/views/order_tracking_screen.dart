import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../../../data/repositories/laundry_repository.dart';
import '../../../../data/services/receipt_printer_service.dart';
import '../../../../domain/models/customer_and_catalog.dart';
import '../../../../domain/models/order_and_payment.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../../../domain/use_cases/billing_calculator.dart';
import '../../../core/app_theme.dart';
import '../../billing/views/receipt_preview_sheet.dart';

class OrderTrackingScreen extends StatefulWidget {
  const OrderTrackingScreen({
    super.key,
    required this.repository,
    required this.printerService,
    required this.shop,
    required this.user,
  });

  final LaundryRepository repository;
  final ReceiptPrinterService printerService;
  final ShopProfile shop;
  final UserAccount user;

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  final _searchCtrl = TextEditingController();
  List<WorkflowStageModel> _stages = WorkflowStageModel.defaults;
  List<LaundryOrderModel> _orders = <LaundryOrderModel>[];
  String? _selectedStage;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final stages = await widget.repository.getWorkflowStages();
    final orders = await widget.repository.searchOrders(
      query: _searchCtrl.text,
      stageFilter: _selectedStage,
    );
    if (!mounted) return;
    setState(() {
      if (stages.isNotEmpty) _stages = stages;
      _orders = orders;
      _loading = false;
    });
  }

  String? _nextStageFor(String currentCode) {
    final idx = _stages.indexWhere((s) => s.code == currentCode);
    if (idx < 0 || idx + 1 >= _stages.length) return null;
    return _stages[idx + 1].code;
  }

  String _stageLabel(String code, String locale) {
    final match = _stages.where((s) => s.code == code).firstOrNull;
    return match?.localizedName(locale) ?? code.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    String fmt(double v) => BillingCalculator.formatCurrency(
          v,
          currencyCode: widget.shop.currencyCode,
          decimals: widget.shop.currencyDecimals,
        );

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => _reload(),
                  decoration: const InputDecoration(
                    hintText:
                        'Search Order No (JB-1001), Customer Name, or Mobile...',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 54,
                child: FilledButton.tonalIcon(
                  onPressed: _openQrScannerModal,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan QR'),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: const Text('All Stages'),
                  selected: _selectedStage == null,
                  onSelected: (_) {
                    setState(() => _selectedStage = null);
                    _reload();
                  },
                ),
              ),
              ..._stages.map(
                (stage) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: Text(stage.localizedName(locale)),
                    selected: _selectedStage == stage.code,
                    onSelected: (_) {
                      setState(() => _selectedStage = stage.code);
                      _reload();
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _orders.isEmpty
                  ? const Center(
                      child: Text(
                        'No orders match your search criteria.',
                        style: TextStyle(color: Color(0xFF64748B)),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _orders.length,
                      itemBuilder: (context, idx) {
                        final order = _orders[idx];
                        final nextStage =
                            _nextStageFor(order.currentStageCode);
                        final stageColor =
                            AppTheme.stageColor(order.currentStageCode);

                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: <Widget>[
                                    Row(
                                      children: <Widget>[
                                        Text(
                                          order.orderNumber,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 18,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        if (!order.isSynced)
                                          const Tooltip(
                                            message:
                                                'Saved offline — queued for cloud sync',
                                            child: Icon(
                                              Icons.cloud_upload_outlined,
                                              size: 18,
                                              color: AppTheme.warningAmber,
                                            ),
                                          ),
                                      ],
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: stageColor.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Text(
                                        _stageLabel(
                                          order.currentStageCode,
                                          locale,
                                        ),
                                        style: TextStyle(
                                          color: stageColor,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '${order.customerName} ${order.customerMobile != null ? "· ${order.customerMobile}" : ""}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Garments: ${order.totalGarments} · Total: ${fmt(order.totalAmount)} · Balance: ${fmt(order.balanceDue)} (${order.paymentStatus.toUpperCase()})',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: <Widget>[
                                    // 1-Tap Status Advance Button for Laundry Staff, Cashiers & Owners
                                    if (nextStage != null &&
                                        !widget.shop.isReadOnlyExpired)
                                      FilledButton.icon(
                                        onPressed: () async {
                                          await widget.repository
                                              .updateOrderStatus(
                                            shop: widget.shop,
                                            order: order,
                                            toStageCode: nextStage,
                                          );
                                          await _reload();
                                        },
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(180, 46),
                                          backgroundColor:
                                              AppTheme.stageColor(nextStage),
                                        ),
                                        icon: const Icon(
                                          Icons.arrow_forward,
                                          size: 18,
                                        ),
                                        label: Text(
                                          'Move to ${_stageLabel(nextStage, locale)}',
                                        ),
                                      ),
                                    if (widget.user.role.canRecordPayments &&
                                        order.balanceDue > 0 &&
                                        !widget.shop.isReadOnlyExpired)
                                      OutlinedButton.icon(
                                        onPressed: () =>
                                            _promptRecordPayment(order),
                                        icon: const Icon(Icons.payments),
                                        label: const Text('Collect Balance'),
                                      ),
                                    OutlinedButton.icon(
                                      onPressed: () => showModalBottomSheet<void>(
                                        context: context,
                                        isScrollControlled: true,
                                        builder: (_) => ReceiptPreviewSheet(
                                          shop: widget.shop,
                                          order: order,
                                          printerService: widget.printerService,
                                        ),
                                      ),
                                      icon: const Icon(Icons.receipt_outlined),
                                      label: const Text('Receipt / WhatsApp'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Future<void> _openQrScannerModal() async {
    final scannedCode = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SizedBox(
        height: 360,
        child: Column(
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Scan Receipt QR / Barcode',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            Expanded(
              child: MobileScanner(
                onDetect: (capture) {
                  final code = capture.barcodes.firstOrNull?.rawValue;
                  if (code != null && code.isNotEmpty) {
                    Navigator.pop(ctx, code);
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );

    if (scannedCode != null && scannedCode.isNotEmpty) {
      _searchCtrl.text = scannedCode;
      await _reload();
    }
  }

  Future<void> _promptRecordPayment(LaundryOrderModel order) async {
    final amountCtrl = TextEditingController(
      text: order.balanceDue.toStringAsFixed(widget.shop.currencyDecimals),
    );
    var method = 'cash';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Collect Payment — ${order.orderNumber}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: amountCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Amount (${widget.shop.currencyCode})',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: method,
                decoration:
                    const InputDecoration(labelText: 'Payment Method'),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem(value: 'cash', child: Text('Cash')),
                  DropdownMenuItem(value: 'card', child: Text('Card')),
                  DropdownMenuItem(
                    value: 'bank_transfer',
                    child: Text('Bank Transfer'),
                  ),
                  DropdownMenuItem(value: 'other', child: Text('Other')),
                ],
                onChanged: (v) {
                  if (v != null) setDialogState(() => method = v);
                },
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Record Payment'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      final amount = double.tryParse(amountCtrl.text) ?? 0.0;
      if (amount > 0) {
        await widget.repository.recordPaymentOrRefund(
          shop: widget.shop,
          order: order,
          amount: amount,
          paymentMethod: method,
        );
        await _reload();
      }
    }
  }
}
