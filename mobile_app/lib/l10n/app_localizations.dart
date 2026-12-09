import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// English localization bundle matching `app_en.arb`.
class AppLocalizations {
  AppLocalizations(this.localeName);

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        AppLocalizations('en');
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
  ];

  String get appTitle => 'LaundryExpress POS';
  String get appTagline => 'Simple Billing. Smart Tracking. Better Business.';
  String get loginTitle => 'Sign In to LaundryExpress POS';
  String get registerShopTitle => 'Register New Laundry Shop';
  String get mobileNumber => 'Mobile Number';
  String get password => 'Password';
  String get forgotPassword => 'Forgot Password?';
  String get signIn => 'Sign In';

  String get navDashboard => 'Dashboard';
  String get navNewOrder => 'New Billing';
  String get navOrders => 'All Orders';
  String get navTracking => 'Order Tracking';
  String get navCustomers => 'Customers';
  String get navReports => 'Reports';
  String get navSettings => 'Settings';

  String get kpiTodayOrders => "Today's Orders";
  String get kpiTodaySales => "Today's Sales";
  String get kpiPending => 'Pending';
  String get kpiProcessing => 'Processing';
  String get kpiReady => 'Ready for Collection';
  String get kpiDelivered => 'Delivered Today';
  String get kpiOutstanding => 'Outstanding Payments';

  String get walkInCustomer => 'Walk-in Customer';
  String get searchCustomerByMobile => 'Search customer by mobile or name...';
  String get addCustomer => 'Add New Customer';
  String get discount => 'Discount';
  String get vat => 'VAT';
  String get subtotal => 'Subtotal';
  String get totalAmount => 'Total Amount';
  String get amountPaid => 'Amount Paid';
  String get balanceDue => 'Outstanding Balance';
  String get payFull => 'Full Payment';
  String get payPartial => 'Partial Payment';
  String get payLater => 'Pay Later';
  String get saveAndPrint => 'Save Order & Print Receipt';

  String get stageReceived => 'Received';
  String get stageProcessing => 'Processing';
  String get stageWashing => 'Washing';
  String get stageIroning => 'Ironing';
  String get stageReady => 'Ready for Collection';
  String get stageDelivered => 'Delivered';

  String get syncOnline => 'Cloud Synced';
  String syncOfflinePending(int count) => 'Offline Mode ($count queued)';

  String get subscriptionReadOnlyBanner =>
      'Subscription expired — Read-Only Mode active. Historical invoices and exports remain available. Renew to create new bills.';

  String get shareWhatsApp => 'Share via WhatsApp';
  String get printThermal => 'Print Thermal Receipt';
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations('en'));

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}
