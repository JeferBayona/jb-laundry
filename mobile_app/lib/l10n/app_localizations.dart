import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// Type-safe English & Arabic (RTL) localization bundle matching `app_en.arb` and `app_ar.arb`.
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
    Locale('ar'),
  ];

  bool get isAr => localeName.startsWith('ar');

  String get appTitle => isAr ? 'جي بي للمغاسل' : 'JB Laundry';
  String get appTagline => isAr
      ? 'فوترة سهلة. تتبع ذكي. عمل أفضل.'
      : 'Simple Billing. Smart Tracking. Better Business.';
  String get loginTitle =>
      isAr ? 'تسجيل الدخول إلى جي بي للمغاسل' : 'Sign In to JB Laundry';
  String get registerShopTitle =>
      isAr ? 'تسجيل مغسلة جديدة' : 'Register New Laundry Shop';
  String get mobileNumber => isAr ? 'رقم الجوال' : 'Mobile Number';
  String get password => isAr ? 'كلمة المرور' : 'Password';
  String get forgotPassword =>
      isAr ? 'هل نسيت كلمة المرور؟' : 'Forgot Password?';
  String get signIn => isAr ? 'تسجيل الدخول' : 'Sign In';

  String get navDashboard => isAr ? 'لوحة التحكم' : 'Dashboard';
  String get navNewOrder => isAr ? 'فاتورة جديدة' : 'New Billing';
  String get navOrders => isAr ? 'جميع الطلبات' : 'All Orders';
  String get navTracking => isAr ? 'تتبع الطلبات' : 'Order Tracking';
  String get navCustomers => isAr ? 'العملاء' : 'Customers';
  String get navReports => isAr ? 'التقارير' : 'Reports';
  String get navSettings => isAr ? 'الإعدادات' : 'Settings';

  String get kpiTodayOrders => isAr ? 'طلبات اليوم' : "Today's Orders";
  String get kpiTodaySales => isAr ? 'مبيعات اليوم' : "Today's Sales";
  String get kpiPending => isAr ? 'قيد الانتظار' : 'Pending';
  String get kpiProcessing => isAr ? 'قيد المعالجة' : 'Processing';
  String get kpiReady => isAr ? 'جاهز للاستلام' : 'Ready for Collection';
  String get kpiDelivered => isAr ? 'تم التسليم اليوم' : 'Delivered Today';
  String get kpiOutstanding =>
      isAr ? 'مدفوعات مستحقة' : 'Outstanding Payments';

  String get walkInCustomer => isAr ? 'عميل مباشر' : 'Walk-in Customer';
  String get searchCustomerByMobile => isAr
      ? 'ابحث عن عميل برقم الجوال أو الاسم...'
      : 'Search customer by mobile or name...';
  String get addCustomer => isAr ? 'إضافة عميل جديد' : 'Add New Customer';
  String get discount => isAr ? 'الخصم' : 'Discount';
  String get vat => isAr ? 'ضريبة القيمة المضافة' : 'VAT';
  String get subtotal => isAr ? 'المجموع الفرعي' : 'Subtotal';
  String get totalAmount => isAr ? 'المبلغ الإجمالي' : 'Total Amount';
  String get amountPaid => isAr ? 'المبلغ المدفوع' : 'Amount Paid';
  String get balanceDue => isAr ? 'المبلغ المتبقي' : 'Outstanding Balance';
  String get payFull => isAr ? 'دفع كامل' : 'Full Payment';
  String get payPartial => isAr ? 'دفع جزئي' : 'Partial Payment';
  String get payLater => isAr ? 'الدفع لاحقاً' : 'Pay Later';
  String get saveAndPrint =>
      isAr ? 'حفظ الطلب وطباعة الإيصال' : 'Save Order & Print Receipt';

  String get stageReceived => isAr ? 'تم الاستلام' : 'Received';
  String get stageProcessing => isAr ? 'قيد المعالجة' : 'Processing';
  String get stageWashing => isAr ? 'قيد الغسيل' : 'Washing';
  String get stageIroning => isAr ? 'قيد الكي' : 'Ironing';
  String get stageReady => isAr ? 'جاهز للاستلام' : 'Ready for Collection';
  String get stageDelivered => isAr ? 'تم التسليم' : 'Delivered';

  String get syncOnline => isAr ? 'متصل بالسحابة' : 'Cloud Synced';
  String syncOfflinePending(int count) => isAr
      ? 'وضع عدم الاتصال ($count بالانتظار)'
      : 'Offline Mode ($count queued)';

  String get subscriptionReadOnlyBanner => isAr
      ? 'انتهى الاشتراك — وضع القراءة فقط مفعل. الفواتير السابقة وتصدير البيانات متاحة. يرجى التجديد لإنشاء طلبات جديدة.'
      : 'Subscription expired — Read-Only Mode active. Historical invoices and exports remain available. Renew to create new bills.';

  String get shareWhatsApp =>
      isAr ? 'مشاركة عبر واتساب' : 'Share via WhatsApp';
  String get printThermal =>
      isAr ? 'طباعة إيصال حراري' : 'Print Thermal Receipt';
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ar'].contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations(locale.languageCode));

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}
