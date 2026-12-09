import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../data/repositories/laundry_repository.dart';
import '../../../../domain/models/order_and_payment.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../../../domain/use_cases/billing_calculator.dart';
import '../../../core/app_theme.dart';

/// Module 09: All 10 non-accountant-friendly business metrics + Read-Only CSV Data Export.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({
    super.key,
    required this.repository,
    required this.shop,
  });

  final LaundryRepository repository;
  final ShopProfile shop;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  List<LaundryOrderModel> _orders = <LaundryOrderModel>[];
  List<PaymentRecord> _payments = <PaymentRecord>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final orders = await widget.repository.searchOrders();
    final payments = await widget.repository.getAllPayments();
    if (!mounted) return;
    setState(() {
      _orders = orders;
      _payments = payments;
    });
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    bool isToday(DateTime d) =>
        d.year == now.year && d.month == now.month && d.day == now.day;
    bool isThisMonth(DateTime d) => d.year == now.year && d.month == now.month;

    final dailySales = _orders
        .where((o) => isToday(o.orderedAt))
        .fold<double>(0.0, (s, o) => s + o.totalAmount);
    final monthlySales = _orders
        .where((o) => isThisMonth(o.orderedAt))
        .fold<double>(0.0, (s, o) => s + o.totalAmount);
    final totalOrders = _orders.length;
    final pendingOrders = _orders
        .where(
          (o) => const <String>[
            'received',
            'processing',
            'washing',
            'ironing',
          ].contains(o.currentStageCode),
        )
        .length;
    final readyOrders =
        _orders.where((o) => o.currentStageCode == 'ready').length;
    final deliveredOrders =
        _orders.where((o) => o.currentStageCode == 'delivered').length;

    final cashCollections = _payments
        .where(
          (p) => p.transactionType == 'payment' && p.paymentMethod == 'cash',
        )
        .fold<double>(0.0, (s, p) => s + p.amount);
    final cardCollections = _payments
        .where(
          (p) => p.transactionType == 'payment' && p.paymentMethod == 'card',
        )
        .fold<double>(0.0, (s, p) => s + p.amount);
    final outstandingPayments =
        _orders.fold<double>(0.0, (s, o) => s + o.balanceDue);

    final serviceFreq = <String, double>{};
    for (final order in _orders) {
      for (final line in order.items) {
        final key = '${line.garmentName} — ${line.serviceName}';
        serviceFreq[key] = (serviceFreq[key] ?? 0.0) + line.lineTotal;
      }
    }
    final topServices = serviceFreq.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    String fmt(double v) => BillingCalculator.formatCurrency(
          v,
          currencyCode: widget.shop.currencyCode,
          decimals: widget.shop.currencyDecimals,
        );

    return ListView(
      padding: const EdgeInsets.all(20),
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              'Business Summary Reports',
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            // Available even if subscription is expired (Section 5 requirement)
            FilledButton.tonalIcon(
              onPressed: _exportCsv,
              icon: const Icon(Icons.download),
              label: const Text('Export CSV'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(140, 44),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: <Widget>[
            _metricCard('1. Daily Sales', fmt(dailySales), AppTheme.accentGreen),
            _metricCard(
              '2. Monthly Sales',
              fmt(monthlySales),
              AppTheme.primaryBlue,
            ),
            _metricCard('3. Total Orders', '$totalOrders', AppTheme.primaryBlue),
            _metricCard(
              '4. Pending Orders',
              '$pendingOrders',
              AppTheme.warningAmber,
            ),
            _metricCard(
              '5. Ready Orders',
              '$readyOrders',
              AppTheme.accentGreen,
            ),
            _metricCard(
              '6. Delivered Orders',
              '$deliveredOrders',
              const Color(0xFF475569),
            ),
            _metricCard(
              '7. Cash Collections',
              fmt(cashCollections),
              AppTheme.accentGreen,
            ),
            _metricCard(
              '8. Card Collections',
              fmt(cardCollections),
              const Color(0xFF7C3AED),
            ),
            _metricCard(
              '9. Outstanding Payments',
              fmt(outstandingPayments),
              AppTheme.dangerRose,
            ),
          ],
        ),
        const SizedBox(height: 24),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  '10. Most Frequently Used Services (By Revenue)',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                const Divider(height: 20),
                if (topServices.isEmpty)
                  const Text(
                    'No billed services recorded yet.',
                    style: TextStyle(color: Color(0xFF64748B)),
                  )
                else
                  ...topServices.take(8).map(
                        (e) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  e.key,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                fmt(e.value),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _metricCard(String title, String value, Color color) {
    return SizedBox(
      width: 220,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportCsv() async {
    final csv = StringBuffer()
      ..writeln(
        'OrderNumber,InvoiceNumber,Date,Customer,Mobile,Stage,Total,Paid,BalanceDue,PaymentStatus',
      );
    for (final o in _orders) {
      csv.writeln(
        '${o.orderNumber},${o.invoiceNumber},${o.orderedAt.toIso8601String()},"${o.customerName}",${o.customerMobile ?? ""},${o.currentStageCode},${o.totalAmount},${o.amountPaid},${o.balanceDue},${o.paymentStatus}',
      );
    }
    await Share.share(
      csv.toString(),
      subject: 'LaundryExpress POS Historical Invoices Export',
    );
  }
}
