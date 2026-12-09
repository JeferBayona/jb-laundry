enum UserRole {
  owner,
  manager,
  cashier,
  staff;

  static UserRole fromString(String value) {
    return UserRole.values.firstWhere(
      (r) => r.name == value.toLowerCase(),
      orElse: () => UserRole.cashier,
    );
  }

  bool get canCreateBilling =>
      this == UserRole.owner ||
      this == UserRole.manager ||
      this == UserRole.cashier;

  bool get canManageCustomers =>
      this == UserRole.owner ||
      this == UserRole.manager ||
      this == UserRole.cashier;

  bool get canRecordPayments =>
      this == UserRole.owner ||
      this == UserRole.manager ||
      this == UserRole.cashier;

  bool get canViewReports =>
      this == UserRole.owner || this == UserRole.manager;

  bool get canManageSettingsAndEmployees => this == UserRole.owner;
}

class UserAccount {
  const UserAccount({
    required this.id,
    required this.shopId,
    required this.name,
    required this.mobile,
    required this.role,
    this.email,
    this.locale = 'en',
    this.isActive = true,
  });

  final int id;
  final int shopId;
  final String name;
  final String mobile;
  final String? email;
  final UserRole role;
  final String locale;
  final bool isActive;

  factory UserAccount.fromJson(Map<String, dynamic> json) {
    return UserAccount(
      id: (json['id'] as num?)?.toInt() ?? 0,
      shopId: (json['shop_id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      mobile: (json['mobile'] as String?) ?? '',
      email: json['email'] as String?,
      role: UserRole.fromString((json['role'] as String?) ?? 'cashier'),
      locale: (json['locale'] as String?) ?? 'en',
      isActive: (json['is_active'] as bool?) ?? true,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'shop_id': shopId,
        'name': name,
        'mobile': mobile,
        'email': email,
        'role': role.name,
        'locale': locale,
        'is_active': isActive,
      };
}

class ShopProfile {
  const ShopProfile({
    required this.id,
    required this.name,
    required this.phone,
    this.orderPrefix = 'JB',
    this.address = '',
    this.currencyCode = 'PHP',
    this.currencyDecimals = 2,
    this.vatEnabled = true,
    this.vatRate = 12.0,
    this.vatRegistrationNumber,
    this.defaultLocale = 'en',
    this.receiptWidthMm = 58,
    this.receiptFooterNote =
        'Simple Billing. Smart Tracking. Better Business. — LaundryExpress POS',
    this.subscriptionStatus = 'trialing',
    this.subscriptionPlanName = 'Starter',
    this.subscriptionExpiresAt,
  });

  final int id;
  final String name;
  final String phone;
  final String orderPrefix;
  final String address;
  final String currencyCode;
  final int currencyDecimals;
  final bool vatEnabled;
  final double vatRate;
  final String? vatRegistrationNumber;
  final String defaultLocale;
  final int receiptWidthMm;
  final String receiptFooterNote;
  final String subscriptionStatus;
  final String subscriptionPlanName;
  final DateTime? subscriptionExpiresAt;

  /// Enforces Section 5 Rule: Expired subscriptions switch to read-only mode (retaining historical views & export).
  bool get isReadOnlyExpired =>
      subscriptionStatus == 'expired_readonly' ||
      subscriptionStatus == 'suspended';

  bool get isInGracePeriod => subscriptionStatus == 'grace_period';

  ShopProfile copyWith({
    String? name,
    String? address,
    String? currencyCode,
    int? currencyDecimals,
    bool? vatEnabled,
    double? vatRate,
    String? vatRegistrationNumber,
    String? defaultLocale,
    int? receiptWidthMm,
    String? subscriptionStatus,
    String? subscriptionPlanName,
  }) {
    return ShopProfile(
      id: id,
      name: name ?? this.name,
      phone: phone,
      orderPrefix: orderPrefix,
      address: address ?? this.address,
      currencyCode: currencyCode ?? this.currencyCode,
      currencyDecimals: currencyDecimals ?? this.currencyDecimals,
      vatEnabled: vatEnabled ?? this.vatEnabled,
      vatRate: vatRate ?? this.vatRate,
      vatRegistrationNumber:
          vatRegistrationNumber ?? this.vatRegistrationNumber,
      defaultLocale: defaultLocale ?? this.defaultLocale,
      receiptWidthMm: receiptWidthMm ?? this.receiptWidthMm,
      receiptFooterNote: receiptFooterNote,
      subscriptionStatus: subscriptionStatus ?? this.subscriptionStatus,
      subscriptionPlanName: subscriptionPlanName ?? this.subscriptionPlanName,
      subscriptionExpiresAt: subscriptionExpiresAt,
    );
  }

  factory ShopProfile.fromJson(
    Map<String, dynamic> json, {
    Map<String, dynamic>? subscriptionJson,
  }) {
    final planJson = subscriptionJson?['plan'] as Map<String, dynamic>?;
    final currency = (json['currency_code'] as String?) ?? 'PHP';
    return ShopProfile(
      id: (json['id'] as num?)?.toInt() ?? 1,
      name: (json['name'] as String?) ?? 'LaundryExpress POS',
      phone: (json['phone'] as String?) ?? '',
      orderPrefix: (json['order_prefix'] as String?) ?? 'JB',
      address: (json['address'] as String?) ?? '',
      currencyCode: currency,
      currencyDecimals: (json['currency_decimals'] as num?)?.toInt() ??
          (currency == 'OMR' ? 3 : 2),
      vatEnabled: (json['vat_enabled'] as bool?) ?? true,
      vatRate: (json['vat_rate'] as num?)?.toDouble() ?? 12.0,
      vatRegistrationNumber: json['vat_registration_number'] as String?,
      defaultLocale: (json['default_locale'] as String?) ?? 'en',
      receiptWidthMm: (json['receipt_width_mm'] as num?)?.toInt() ?? 58,
      receiptFooterNote: (json['receipt_footer_note'] as String?) ??
          'Simple Billing. Smart Tracking. Better Business. — LaundryExpress POS',
      subscriptionStatus:
          (subscriptionJson?['status'] as String?) ?? 'trialing',
      subscriptionPlanName: (planJson?['name'] as String?) ?? 'Starter',
      subscriptionExpiresAt: subscriptionJson?['expires_at'] != null
          ? DateTime.tryParse(subscriptionJson!['expires_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'phone': phone,
        'order_prefix': orderPrefix,
        'address': address,
        'currency_code': currencyCode,
        'currency_decimals': currencyDecimals,
        'vat_enabled': vatEnabled,
        'vat_rate': vatRate,
        'vat_registration_number': vatRegistrationNumber,
        'default_locale': defaultLocale,
        'receipt_width_mm': receiptWidthMm,
        'receipt_footer_note': receiptFooterNote,
      };
}
