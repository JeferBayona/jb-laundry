import 'package:flutter/material.dart';
import '../../../../data/repositories/laundry_repository.dart';
import '../../../../data/services/receipt_printer_service.dart';
import '../../../../domain/models/customer_and_catalog.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../../../domain/use_cases/billing_calculator.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../core/app_theme.dart';
import '../view_models/pos_billing_view_model.dart';
import 'receipt_preview_sheet.dart';

class PosBillingScreen extends StatefulWidget {
  const PosBillingScreen({
    super.key,
    required this.viewModel,
    required this.repository,
    required this.printerService,
    required this.shop,
    required this.onOrderCreated,
  });

  final PosBillingViewModel viewModel;
  final LaundryRepository repository;
  final ReceiptPrinterService printerService;
  final ShopProfile shop;
  final VoidCallback onOrderCreated;

  @override
  State<PosBillingScreen> createState() => _PosBillingScreenState();
}

class _PosBillingScreenState extends State<PosBillingScreen> {
  final _discountCtrl = TextEditingController();
  final _partialPaidCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _walkInMobileCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.viewModel.loadCatalog();
  }

  @override
  void dispose() {
    _discountCtrl.dispose();
    _partialPaidCtrl.dispose();
    _notesCtrl.dispose();
    _walkInMobileCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final localeCode = Localizations.localeOf(context).languageCode;

    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isWideTablet = constraints.maxWidth > 840;
            if (isWideTablet) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    flex: 6,
                    child: _buildGarmentSelectorPane(l10n, localeCode),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    flex: 5,
                    child: _buildCartAndCheckoutPane(l10n),
                  ),
                ],
              );
            }

            return ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: <Widget>[
                _buildCustomerSelectorBar(l10n),
                _buildGarmentGrid(l10n, localeCode, shrinkWrap: true),
                _buildCartAndCheckoutPane(l10n, shrinkWrap: true),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildGarmentSelectorPane(AppLocalizations l10n, String localeCode) {
    return Column(
      children: <Widget>[
        _buildCustomerSelectorBar(l10n),
        Expanded(child: _buildGarmentGrid(l10n, localeCode, shrinkWrap: false)),
      ],
    );
  }

  Widget _buildCustomerSelectorBar(AppLocalizations l10n) {
    final selected = widget.viewModel.selectedCustomer;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(Icons.person_pin, color: AppTheme.primaryBlue),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      selected != null
                          ? '${selected.name} (${selected.mobile})'
                          : l10n.walkInCustomer,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  if (selected != null)
                    IconButton(
                      tooltip: 'Switch to Walk-in',
                      onPressed: () => widget.viewModel.selectCustomer(null),
                      icon: const Icon(Icons.clear),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: _openCustomerPickerDialog,
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Select / Add'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(120, 44),
                    ),
                  ),
                ],
              ),
              if (selected == null) ...<Widget>[
                const SizedBox(height: 8),
                TextField(
                  onChanged: (v) =>
                      widget.viewModel.setWalkInDetails(name: v),
                  decoration: const InputDecoration(
                    labelText: 'Walk-in Customer Name (Optional)',
                    isDense: true,
                    prefixIcon: Icon(Icons.person_outline, size: 18),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _walkInMobileCtrl,
                  keyboardType: TextInputType.phone,
                  onChanged: (v) =>
                      widget.viewModel.setWalkInDetails(mobile: v),
                  decoration: const InputDecoration(
                    labelText: 'Walk-in Mobile Number for SMS (Optional)',
                    hintText: 'e.g. 09171234567 for SMS receipt & ready alert',
                    isDense: true,
                    prefixIcon: Icon(Icons.sms_outlined, size: 18),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGarmentGrid(
    AppLocalizations l10n,
    String localeCode, {
    required bool shrinkWrap,
  }) {
    final catalog = widget.viewModel.catalog;
    String fmt(double v) => BillingCalculator.formatCurrency(
          v,
          currencyCode: widget.shop.currencyCode,
          decimals: widget.shop.currencyDecimals,
        );

    return GridView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      shrinkWrap: shrinkWrap,
      physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
      itemCount: catalog.length,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 210,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.25,
      ),
      itemBuilder: (context, idx) {
        final item = catalog[idx];
        final inCart = widget.viewModel.cart
            .where((c) => c.catalogPriceId == item.id)
            .firstOrNull;

        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => widget.viewModel.addOrIncrementItem(
            item,
            step: item.isPerKg ? 1.0 : 1.0,
          ),
          onLongPress: item.isPerKg ? () => _promptExactWeight(item) : null,
          child: Ink(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: inCart != null ? const Color(0xFFE0F2FE) : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: inCart != null
                    ? AppTheme.primaryBlue
                    : const Color(0xFFE2E8F0),
                width: inCart != null ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Icon(
                      item.isPerKg
                          ? Icons.scale_outlined
                          : Icons.checkroom_outlined,
                      color: AppTheme.primaryBlue,
                      size: 26,
                    ),
                    if (inCart != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.primaryBlue,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          item.isPerKg
                              ? '${inCart.quantity.toStringAsFixed(1)} kg'
                              : '${inCart.quantity.toInt()}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.localizedGarmentName(localeCode),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      item.localizedServiceName(localeCode),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${fmt(item.rate)} / ${item.isPerKg ? "kg" : "pc"}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: AppTheme.accentGreen,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCartAndCheckoutPane(
    AppLocalizations l10n, {
    bool shrinkWrap = false,
  }) {
    final vm = widget.viewModel;
    final totals = vm.previewTotals(widget.shop);
    String fmt(double v) => BillingCalculator.formatCurrency(
          v,
          currencyCode: widget.shop.currencyCode,
          decimals: widget.shop.currencyDecimals,
        );

    final children = <Widget>[
      if (vm.cart.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(
            child: Text(
              'Tap any garment button to add items to this bill.',
              style: TextStyle(color: Color(0xFF64748B)),
            ),
          ),
        )
      else
        ...vm.cart.map(
          (line) => Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          line.garmentName,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${line.serviceName} · ${fmt(line.lineTotal)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: () => vm.decrementItem(
                      line.catalogPriceId,
                      step: line.isPerKg ? 0.5 : 1.0,
                    ),
                    icon: const Icon(Icons.remove),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      line.isPerKg
                          ? '${line.quantity.toStringAsFixed(1)} kg'
                          : '${line.quantity.toInt()}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    onPressed: () {
                      final cat = vm.catalog
                          .where((c) => c.id == line.catalogPriceId)
                          .firstOrNull;
                      if (cat != null) {
                        vm.addOrIncrementItem(
                          cat,
                          step: line.isPerKg ? 0.5 : 1.0,
                        );
                      }
                    },
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
          ),
        ),
      const SizedBox(height: 10),
      Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: _discountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: l10n.discount,
                isDense: true,
              ),
              onChanged: (v) => vm.setDiscount(
                type: vm.discountType,
                value: double.tryParse(v) ?? 0.0,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SegmentedButton<String>(
            segments: <ButtonSegment<String>>[
              ButtonSegment<String>(
                value: 'fixed',
                label: Text(widget.shop.currencyCode),
              ),
              const ButtonSegment<String>(
                value: 'percentage',
                label: Text('%'),
              ),
            ],
            selected: <String>{vm.discountType},
            onSelectionChanged: (s) => vm.setDiscount(
              type: s.first,
              value: double.tryParse(_discountCtrl.text) ?? 0.0,
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      // Expected Collection Date Quick Chips
      Wrap(
        spacing: 8,
        children: <Widget>[
          ChoiceChip(
            label: const Text('Ready Tomorrow'),
            selected: vm.collectionDaysOffset == 1,
            onSelected: (_) => vm.setCollectionDaysOffset(1),
          ),
          ChoiceChip(
            label: const Text('2 Days'),
            selected: vm.collectionDaysOffset == 2,
            onSelected: (_) => vm.setCollectionDaysOffset(2),
          ),
          ChoiceChip(
            label: const Text('Express Today'),
            selected: vm.collectionDaysOffset == 0,
            onSelected: (_) => vm.setCollectionDaysOffset(0),
          ),
        ],
      ),
      const SizedBox(height: 12),
      // Payment Mode Selection (Full / Partial / Pay Later)
      SegmentedButton<String>(
        segments: <ButtonSegment<String>>[
          ButtonSegment<String>(value: 'full', label: Text(l10n.payFull)),
          ButtonSegment<String>(value: 'partial', label: Text(l10n.payPartial)),
          ButtonSegment<String>(value: 'pay_later', label: Text(l10n.payLater)),
        ],
        selected: <String>{vm.paymentMode},
        onSelectionChanged: (s) => vm.setPaymentMode(s.first),
      ),
      if (vm.paymentMode == 'partial') ...<Widget>[
        const SizedBox(height: 10),
        TextField(
          controller: _partialPaidCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: l10n.amountPaid,
            isDense: true,
          ),
          onChanged: (v) => vm.setPartialAmount(double.tryParse(v) ?? 0.0),
        ),
      ],
      if (vm.paymentMode != 'pay_later') ...<Widget>[
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: const <String>['cash', 'card', 'bank_transfer', 'other']
              .map(
                (method) => ChoiceChip(
                  label: Text(method.replaceAll('_', ' ').toUpperCase()),
                  selected: vm.paymentMethod == method,
                  onSelected: (_) => vm.setPaymentMethod(method),
                ),
              )
              .toList(),
        ),
      ],
      const SizedBox(height: 10),
      TextField(
        controller: _notesCtrl,
        onChanged: vm.setSpecialInstructions,
        decoration: const InputDecoration(
          labelText: 'Special Instructions (Optional)',
          isDense: true,
        ),
      ),
      const Divider(height: 24),
      _summaryLine(l10n.subtotal, fmt(totals.subtotal)),
      if (totals.discountAmount > 0)
        _summaryLine(l10n.discount, '-${fmt(totals.discountAmount)}'),
      if (widget.shop.vatEnabled)
        _summaryLine(
          '${l10n.vat} (${widget.shop.vatRate.toStringAsFixed(1)}%)',
          fmt(totals.vatAmount),
        ),
      _summaryLine(l10n.totalAmount, fmt(totals.totalAmount), large: true),
      _summaryLine(l10n.amountPaid, fmt(totals.appliedPaid)),
      _summaryLine(l10n.balanceDue, fmt(totals.balanceDue)),
      const SizedBox(height: 14),
      FilledButton.icon(
        onPressed: (vm.cart.isEmpty ||
                vm.isSaving ||
                widget.shop.isReadOnlyExpired)
            ? null
            : _completeCheckout,
        icon: const Icon(Icons.receipt_long),
        label: Text(l10n.saveAndPrint),
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.accentGreen,
          minimumSize: const Size.fromHeight(60),
        ),
      ),
    ];

    if (shrinkWrap) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: children,
    );
  }

  Widget _summaryLine(String left, String right, {bool large = false}) {
    final style = TextStyle(
      fontSize: large ? 19 : 14,
      fontWeight: large ? FontWeight.w800 : FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(left, style: style),
          Text(right, style: style),
        ],
      ),
    );
  }

  Future<void> _promptExactWeight(CatalogPriceItem item) async {
    final ctrl = TextEditingController(text: '2.5');
    final weight = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Enter Weight (kg) — ${item.garmentNameEn}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(suffixText: 'kg'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(ctx, double.tryParse(ctrl.text) ?? 1.0),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (weight != null && weight > 0) {
      widget.viewModel.addOrIncrementItem(item, step: 0);
      widget.viewModel.setItemQuantity(item.id, weight);
    }
  }

  Future<void> _openCustomerPickerDialog() async {
    var results = await widget.repository.searchCustomers('');
    if (!mounted) return;

    final searchCtrl = TextEditingController();
    final newNameCtrl = TextEditingController();
    final newMobileCtrl = TextEditingController();

    final picked = await showModalBottomSheet<CustomerModel>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.viewInsetsOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text(
                'Select or Quick-Add Customer',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: searchCtrl,
                decoration: const InputDecoration(
                  hintText: 'Search by mobile number or name...',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (q) async {
                  final found = await widget.repository.searchCustomers(q);
                  setSheetState(() => results = found);
                },
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 180,
                child: results.isEmpty
                    ? const Center(child: Text('No matching customer yet.'))
                    : ListView.builder(
                        itemCount: results.length,
                        itemBuilder: (_, i) {
                          final c = results[i];
                          return ListTile(
                            title: Text(
                              c.name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(c.mobile),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.pop(ctx, c),
                          );
                        },
                      ),
              ),
              const Divider(),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: newNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'New Customer Name',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: newMobileCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Mobile Number',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () async {
                  if (newNameCtrl.text.trim().isEmpty ||
                      newMobileCtrl.text.trim().isEmpty) {
                    return;
                  }
                  final created = await widget.repository.createCustomer(
                    name: newNameCtrl.text,
                    mobile: newMobileCtrl.text,
                  );
                  if (ctx.mounted) Navigator.pop(ctx, created);
                },
                child: const Text('Save & Select Customer'),
              ),
            ],
          ),
        ),
      ),
    );

    if (picked != null) {
      widget.viewModel.selectCustomer(picked);
    }
  }

  Future<void> _completeCheckout() async {
    final created = await widget.viewModel.checkout(widget.shop);
    _discountCtrl.clear();
    _partialPaidCtrl.clear();
    _notesCtrl.clear();
    _walkInMobileCtrl.clear();
    widget.onOrderCreated();

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ReceiptPreviewSheet(
        shop: widget.shop,
        order: created,
        printerService: widget.printerService,
      ),
    );
  }
}
