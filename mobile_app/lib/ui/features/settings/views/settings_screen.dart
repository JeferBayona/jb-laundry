import 'package:flutter/material.dart';
import '../../../../data/repositories/laundry_repository.dart';
import '../../../../domain/models/customer_and_catalog.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../auth/view_models/app_session_view_model.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.sessionVm,
    required this.repository,
  });

  final AppSessionViewModel sessionVm;
  final LaundryRepository repository;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<CatalogPriceItem> _catalog = <CatalogPriceItem>[];

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    final items = await widget.repository.getCatalog();
    if (!mounted) return;
    setState(() => _catalog = items);
  }

  @override
  Widget build(BuildContext context) {
    final shop = widget.sessionVm.currentShop!;
    final user = widget.sessionVm.currentUser!;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Shop Profile, Language & Thermal Printer',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    shop.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    'Logged in as ${user.name} (${user.role.name.toUpperCase()}) · Prefix: ${shop.orderPrefix}-',
                  ),
                ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    const Text('Interface Language (EN / Arabic RTL)'),
                    SegmentedButton<String>(
                      segments: const <ButtonSegment<String>>[
                        ButtonSegment<String>(
                          value: 'en',
                          label: Text('English'),
                        ),
                        ButtonSegment<String>(
                          value: 'ar',
                          label: Text('العربية'),
                        ),
                      ],
                      selected: <String>{
                        widget.sessionVm.locale.languageCode,
                      },
                      onSelectionChanged: (s) =>
                          widget.sessionVm.setLocale(Locale(s.first)),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (user.role.canManageSettingsAndEmployees) ...<Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Text('Thermal Receipt Paper Width'),
                      SegmentedButton<int>(
                        segments: const <ButtonSegment<int>>[
                          ButtonSegment<int>(value: 58, label: Text('58 mm')),
                          ButtonSegment<int>(value: 80, label: Text('80 mm')),
                        ],
                        selected: <int>{shop.receiptWidthMm},
                        onSelectionChanged: (s) =>
                            widget.sessionVm.updateShopSettings(
                          shop.copyWith(receiptWidthMm: s.first),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    value: shop.currencyCode,
                    decoration: const InputDecoration(
                      labelText: 'Shop Currency',
                    ),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem(
                        value: 'PHP',
                        child: Text('PHP (₱ — 2 decimals)'),
                      ),
                      DropdownMenuItem(
                        value: 'OMR',
                        child: Text('OMR (3 decimals)'),
                      ),
                      DropdownMenuItem(
                        value: 'USD',
                        child: Text('USD (\$ — 2 decimals)'),
                      ),
                      DropdownMenuItem(value: 'AED', child: Text('AED')),
                      DropdownMenuItem(value: 'SAR', child: Text('SAR')),
                    ],
                    onChanged: (code) {
                      if (code != null) {
                        widget.sessionVm.updateShopSettings(
                          shop.copyWith(
                            currencyCode: code,
                            currencyDecimals: code == 'OMR' ? 3 : 2,
                          ),
                        );
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Subscription Package & Read-Only Grace Rule Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'JB Laundry SaaS Subscription',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  'Current Package: ${shop.subscriptionPlanName} · Status: ${shop.subscriptionStatus.toUpperCase()}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Starter: OMR 5/mo (OMR 50/yr) | PHP 699/mo · Standard: OMR 8/mo (OMR 80/yr) | PHP 1,199/mo',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 12),
                if (user.role.canManageSettingsAndEmployees)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: shop.isReadOnlyExpired,
                    onChanged: (expired) {
                      widget.sessionVm.updateShopSettings(
                        shop.copyWith(
                          subscriptionStatus:
                              expired ? 'expired_readonly' : 'active',
                        ),
                      );
                    },
                    title: const Text(
                      'Simulate Expired Subscription (Read-Only Mode Test)',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: const Text(
                      'Verifies Section 5 rule: blocks new billing while keeping historical invoices & CSV export open.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Owner-configurable Garment & Service Prices
        if (user.role.canManageSettingsAndEmployees)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Text(
                        'Garments, Services & Rates',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: shop.isReadOnlyExpired
                            ? null
                            : _showAddGarmentDialog,
                        icon: const Icon(Icons.add),
                        label: const Text('Add Rate'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(120, 42),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  ..._catalog.map(
                    (c) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${c.garmentNameEn} — ${c.serviceNameEn}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        c.isPerKg ? 'Priced per Kilogram' : 'Priced per Piece',
                      ),
                      trailing: Text(
                        '${shop.currencyCode} ${c.rate.toStringAsFixed(shop.currencyDecimals)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: widget.sessionVm.signOut,
          icon: const Icon(Icons.logout),
          label: const Text('Sign Out of JB Laundry'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),
      ],
    );
  }

  Future<void> _showAddGarmentDialog() async {
    final garmentCtrl = TextEditingController();
    final serviceCtrl = TextEditingController(text: 'Washing & Ironing');
    final rateCtrl = TextEditingController(text: '50.00');
    var unit = 'per_piece';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Garment / Service Rate'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: garmentCtrl,
                decoration:
                    const InputDecoration(labelText: 'Garment Name (e.g. Coat)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: serviceCtrl,
                decoration: const InputDecoration(labelText: 'Service Name'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: unit,
                decoration: const InputDecoration(labelText: 'Pricing Unit'),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem(
                    value: 'per_piece',
                    child: Text('Per Piece'),
                  ),
                  DropdownMenuItem(
                    value: 'per_kg',
                    child: Text('Per Kilogram (kg)'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setDialogState(() => unit = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: rateCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Rate'),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (garmentCtrl.text.trim().isEmpty) return;
                final nextId = _catalog.isEmpty
                    ? 1
                    : (_catalog.map((e) => e.id).reduce((a, b) => a > b ? a : b) +
                        1);
                await widget.repository.saveCatalogItem(
                  CatalogPriceItem(
                    id: nextId,
                    garmentNameEn: garmentCtrl.text.trim(),
                    serviceNameEn: serviceCtrl.text.trim(),
                    pricingUnit: unit,
                    rate: double.tryParse(rateCtrl.text) ?? 0.0,
                  ),
                );
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) await _loadCatalog();
  }
}
