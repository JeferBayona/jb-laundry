import 'package:flutter/material.dart';
import '../../../../data/repositories/laundry_repository.dart';
import '../../../../domain/models/order_and_payment.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../../../domain/use_cases/billing_calculator.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../core/app_theme.dart';

class HomeDashboardViewModel extends ChangeNotifier {
  HomeDashboardViewModel({required LaundryRepository repository})
      : _repository = repository;

  final LaundryRepository _repository;

  DashboardSummary _summary = const DashboardSummary(
    todaysOrders: 0,
    todaysSales: 0,
    pendingOrders: 0,
    processingOrders: 0,
    readyOrders: 0,
    deliveredToday: 0,
    outstandingPayments: 0,
    pendingSyncOperations: 0,
  );
  bool _isLoading = false;

  DashboardSummary get summary => _summary;
  bool get isLoading => _isLoading;

  Future<void> refresh() async {
    _isLoading = true;
    notifyListeners();
    try {
      _summary = await _repository.getDashboardSummary();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}

class HomeDashboardScreen extends StatelessWidget {
  const HomeDashboardScreen({
    super.key,
    required this.viewModel,
    required this.shop,
    required this.user,
    required this.onNavigateTab,
  });

  final HomeDashboardViewModel viewModel;
  final ShopProfile shop;
  final UserAccount user;
  final ValueChanged<int> onNavigateTab;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    String fmt(double amount) => BillingCalculator.formatCurrency(
          amount,
          currencyCode: shop.currencyCode,
          decimals: shop.currencyDecimals,
        );

    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final s = viewModel.summary;

        return RefreshIndicator(
          onRefresh: viewModel.refresh,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: <Widget>[
              // Prominent Hero CTA: New Billing (Module 02 requirement)
              if (user.role.canCreateBilling) ...<Widget>[
                SizedBox(
                  height: 76,
                  child: FilledButton.icon(
                    onPressed:
                        shop.isReadOnlyExpired ? null : () => onNavigateTab(1),
                    icon: const Icon(Icons.point_of_sale, size: 32),
                    label: Text(
                      l10n.navNewOrder.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.accentGreen,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],

              // 7 Daily Business Summary KPI Cards
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth > 900
                      ? 4
                      : (constraints.maxWidth > 540 ? 2 : 2);
                  return GridView.count(
                    crossAxisCount: cols,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: constraints.maxWidth > 540 ? 2.2 : 1.65,
                    children: <Widget>[
                      _KpiTile(
                        label: l10n.kpiTodayOrders,
                        value: '${s.todaysOrders}',
                        color: AppTheme.primaryBlue,
                        icon: Icons.receipt_long,
                      ),
                      _KpiTile(
                        label: l10n.kpiTodaySales,
                        value: fmt(s.todaysSales),
                        color: AppTheme.accentGreen,
                        icon: Icons.payments_outlined,
                      ),
                      _KpiTile(
                        label: l10n.kpiPending,
                        value: '${s.pendingOrders}',
                        color: AppTheme.stageColor('received'),
                        icon: Icons.inbox_outlined,
                      ),
                      _KpiTile(
                        label: l10n.kpiProcessing,
                        value: '${s.processingOrders}',
                        color: AppTheme.stageColor('washing'),
                        icon: Icons.local_laundry_service_outlined,
                      ),
                      _KpiTile(
                        label: l10n.kpiReady,
                        value: '${s.readyOrders}',
                        color: AppTheme.stageColor('ready'),
                        icon: Icons.check_circle_outline,
                      ),
                      _KpiTile(
                        label: l10n.kpiDelivered,
                        value: '${s.deliveredToday}',
                        color: AppTheme.stageColor('delivered'),
                        icon: Icons.task_alt,
                      ),
                      _KpiTile(
                        label: l10n.kpiOutstanding,
                        value: fmt(s.outstandingPayments),
                        color: AppTheme.dangerRose,
                        icon: Icons.account_balance_wallet_outlined,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 24),

              // 6 Large Accessible Action Buttons (Module 02 Layout)
              Text(
                'Quick Actions',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth > 760 ? 3 : 2;
                  final actions = <_ActionCardSpec>[
                    if (user.role.canCreateBilling)
                      _ActionCardSpec(
                        title: l10n.navNewOrder,
                        icon: Icons.add_shopping_cart,
                        color: AppTheme.accentGreen,
                        tabIndex: 1,
                      ),
                    _ActionCardSpec(
                      title: l10n.navOrders,
                      icon: Icons.list_alt,
                      color: AppTheme.primaryBlue,
                      tabIndex: 2,
                    ),
                    _ActionCardSpec(
                      title: l10n.navTracking,
                      icon: Icons.qr_code_scanner,
                      color: const Color(0xFF7C3AED),
                      tabIndex: 2,
                    ),
                    if (user.role.canManageCustomers)
                      _ActionCardSpec(
                        title: l10n.navCustomers,
                        icon: Icons.people_alt_outlined,
                        color: const Color(0xFF0891B2),
                        tabIndex: 3,
                      ),
                    if (user.role.canViewReports)
                      _ActionCardSpec(
                        title: l10n.navReports,
                        icon: Icons.bar_chart_rounded,
                        color: AppTheme.warningAmber,
                        tabIndex: 4,
                      ),
                    _ActionCardSpec(
                      title: l10n.navSettings,
                      icon: Icons.settings_outlined,
                      color: const Color(0xFF475569),
                      tabIndex: 5,
                    ),
                  ];

                  return GridView.builder(
                    itemCount: actions.length,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 1.8,
                    ),
                    itemBuilder: (context, idx) {
                      final a = actions[idx];
                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => onNavigateTab(a.tabIndex),
                        child: Ink(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(a.icon, size: 34, color: a.color),
                              const SizedBox(height: 8),
                              Text(
                                a.title,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ActionCardSpec {
  const _ActionCardSpec({
    required this.title,
    required this.icon,
    required this.color,
    required this.tabIndex,
  });

  final String title;
  final IconData icon;
  final Color color;
  final int tabIndex;
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
