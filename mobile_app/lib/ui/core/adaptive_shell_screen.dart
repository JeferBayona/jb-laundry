import 'package:flutter/material.dart';
import '../../data/repositories/laundry_repository.dart';
import '../../data/services/receipt_printer_service.dart';
import '../../data/services/sync_engine_service.dart';
import '../../l10n/app_localizations.dart';
import '../features/auth/view_models/app_session_view_model.dart';
import '../features/billing/view_models/pos_billing_view_model.dart';
import '../features/billing/views/pos_billing_screen.dart';
import '../features/customers/views/customers_screen.dart';
import '../features/dashboard/views/home_dashboard_screen.dart';
import '../features/orders/views/order_tracking_screen.dart';
import '../features/reports/views/reports_screen.dart';
import '../features/settings/views/settings_screen.dart';
import 'app_theme.dart';

class AdaptiveShellScreen extends StatefulWidget {
  const AdaptiveShellScreen({
    super.key,
    required this.sessionVm,
    required this.repository,
    required this.syncEngine,
    required this.printerService,
  });

  final AppSessionViewModel sessionVm;
  final LaundryRepository repository;
  final SyncEngineService syncEngine;
  final ReceiptPrinterService printerService;

  @override
  State<AdaptiveShellScreen> createState() => _AdaptiveShellScreenState();
}

class _AdaptiveShellScreenState extends State<AdaptiveShellScreen> {
  int _selectedIndex = 0;
  late final HomeDashboardViewModel _dashboardVm;
  late final PosBillingViewModel _posVm;

  @override
  void initState() {
    super.initState();
    _dashboardVm = HomeDashboardViewModel(repository: widget.repository);
    _posVm = PosBillingViewModel(repository: widget.repository);
    _dashboardVm.refresh();
  }

  @override
  void dispose() {
    _dashboardVm.dispose();
    _posVm.dispose();
    super.dispose();
  }

  void _switchTab(int idx) {
    setState(() => _selectedIndex = idx);
    if (idx == 0) {
      _dashboardVm.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final shop = widget.sessionVm.currentShop!;
    final user = widget.sessionVm.currentUser!;

    final pages = <Widget>[
      HomeDashboardScreen(
        viewModel: _dashboardVm,
        shop: shop,
        user: user,
        onNavigateTab: _switchTab,
      ),
      PosBillingScreen(
        viewModel: _posVm,
        repository: widget.repository,
        printerService: widget.printerService,
        shop: shop,
        onOrderCreated: _dashboardVm.refresh,
      ),
      OrderTrackingScreen(
        repository: widget.repository,
        printerService: widget.printerService,
        shop: shop,
        user: user,
      ),
      CustomersScreen(
        repository: widget.repository,
        shop: shop,
      ),
      ReportsScreen(
        repository: widget.repository,
        shop: shop,
      ),
      SettingsScreen(
        sessionVm: widget.sessionVm,
        repository: widget.repository,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              shop.name,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
            Text(
              '${user.name} · ${user.role.name.toUpperCase()}',
              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
            ),
          ],
        ),
        actions: <Widget>[
          ListenableBuilder(
            listenable: widget.syncEngine,
            builder: (context, _) {
              final pending = widget.syncEngine.pendingCount;
              final online = widget.syncEngine.isOnline;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ActionChip(
                  onPressed: () => widget.syncEngine.synchronizeNow(),
                  avatar: Icon(
                    online ? Icons.cloud_done : Icons.cloud_off,
                    size: 18,
                    color: online && pending == 0
                        ? AppTheme.accentGreen
                        : AppTheme.warningAmber,
                  ),
                  label: Text(
                    online && pending == 0
                        ? l10n.syncOnline
                        : l10n.syncOfflinePending(pending),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          // Section 5 Subscription Expired Read-Only Banner
          if (shop.isReadOnlyExpired)
            Container(
              width: double.infinity,
              color: const Color(0xFFFFF1F2),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.lock_clock, color: AppTheme.dangerRose),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.subscriptionReadOnlyBanner,
                      style: const TextStyle(
                        color: Color(0xFF9F1239),
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Adaptive layout per Flutter responsive best practices (> 720dp uses NavigationRail)
                if (constraints.maxWidth > 720) {
                  return Row(
                    children: <Widget>[
                      NavigationRail(
                        selectedIndex: _selectedIndex,
                        onDestinationSelected: _switchTab,
                        labelType: NavigationRailLabelType.all,
                        destinations: <NavigationRailDestination>[
                          NavigationRailDestination(
                            icon: const Icon(Icons.dashboard_outlined),
                            label: Text(l10n.navDashboard),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.point_of_sale),
                            label: Text(l10n.navNewOrder),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.local_laundry_service),
                            label: Text(l10n.navOrders),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.people_outline),
                            label: Text(l10n.navCustomers),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.bar_chart),
                            label: Text(l10n.navReports),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.settings_outlined),
                            label: Text(l10n.navSettings),
                          ),
                        ],
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: pages[_selectedIndex]),
                    ],
                  );
                }

                return pages[_selectedIndex];
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: MediaQuery.sizeOf(context).width <= 720
          ? NavigationBar(
              selectedIndex: _selectedIndex,
              onDestinationSelected: _switchTab,
              destinations: <NavigationDestination>[
                NavigationDestination(
                  icon: const Icon(Icons.dashboard_outlined),
                  label: l10n.navDashboard,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.point_of_sale),
                  label: l10n.navNewOrder,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.local_laundry_service),
                  label: l10n.navOrders,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.people_outline),
                  label: l10n.navCustomers,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.bar_chart),
                  label: l10n.navReports,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.settings_outlined),
                  label: l10n.navSettings,
                ),
              ],
            )
          : null,
    );
  }
}
