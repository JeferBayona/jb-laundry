import 'package:flutter/material.dart';
import '../../../../data/repositories/laundry_repository.dart';
import '../../../../domain/models/customer_and_catalog.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../../../domain/use_cases/billing_calculator.dart';
import '../../../../l10n/app_localizations.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({
    super.key,
    required this.repository,
    required this.shop,
  });

  final LaundryRepository repository;
  final ShopProfile shop;

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _searchCtrl = TextEditingController();
  List<CustomerModel> _customers = <CustomerModel>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final rows = await widget.repository.searchCustomers(_searchCtrl.text);
    if (!mounted) return;
    setState(() => _customers = rows);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => _load(),
                  decoration: InputDecoration(
                    hintText: l10n.searchCustomerByMobile,
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                height: 54,
                child: FilledButton.icon(
                  onPressed: widget.shop.isReadOnlyExpired
                      ? null
                      : _showAddCustomerDialog,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: Text(l10n.addCustomer),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _customers.isEmpty
              ? const Center(
                  child: Text(
                    'No registered customers yet.',
                    style: TextStyle(color: Color(0xFF64748B)),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _customers.length,
                  itemBuilder: (context, idx) {
                    final c = _customers[idx];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.person)),
                        title: Text(
                          c.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${c.mobile}${c.address != null && c.address!.isNotEmpty ? " · ${c.address}" : ""}',
                        ),
                        trailing: const Icon(Icons.history),
                        onTap: () => _showCustomerOrderHistory(c),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _showAddCustomerDialog() async {
    final nameCtrl = TextEditingController();
    final mobileCtrl = TextEditingController();
    final altCtrl = TextEditingController();
    final addrCtrl = TextEditingController();
    var waConsent = true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Register Customer'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Customer Name *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: mobileCtrl,
                  keyboardType: TextInputType.phone,
                  decoration:
                      const InputDecoration(labelText: 'Mobile Number *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: altCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Alternative Number (Optional)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: addrCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Address (Optional)',
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: waConsent,
                  onChanged: (v) => setDialogState(() => waConsent = v),
                  title: const Text(
                    'WhatsApp & SMS Order Notification Consent',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty ||
                    mobileCtrl.text.trim().isEmpty) {
                  return;
                }
                await widget.repository.createCustomer(
                  name: nameCtrl.text,
                  mobile: mobileCtrl.text,
                  altMobile: altCtrl.text,
                  address: addrCtrl.text,
                  whatsappOptIn: waConsent,
                );
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save Customer'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) await _load();
  }

  Future<void> _showCustomerOrderHistory(CustomerModel customer) async {
    final orders = await widget.repository.searchOrders(query: customer.mobile);
    if (!mounted) return;
    final pendingTotal =
        orders.fold<double>(0.0, (sum, o) => sum + o.balanceDue);

    String fmt(double v) => BillingCalculator.formatCurrency(
          v,
          currencyCode: widget.shop.currencyCode,
          decimals: widget.shop.currencyDecimals,
        );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: SizedBox(
          height: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${customer.name} (${customer.mobile})',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Pending Balance: ${fmt(pendingTotal)} · Previous Invoices: ${orders.length}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFE11D48),
                ),
              ),
              const Divider(height: 20),
              Expanded(
                child: orders.isEmpty
                    ? const Center(child: Text('No previous invoices found.'))
                    : ListView.builder(
                        itemCount: orders.length,
                        itemBuilder: (_, i) {
                          final o = orders[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${o.orderNumber} (${o.invoiceNumber})',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              '${o.orderedAt.toIso8601String().substring(0, 10)} · ${o.currentStageCode.toUpperCase()}',
                            ),
                            trailing: Text(
                              '${fmt(o.totalAmount)}\nDue: ${fmt(o.balanceDue)}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(fontSize: 12),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
