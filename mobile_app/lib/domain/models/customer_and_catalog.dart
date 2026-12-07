class CustomerModel {
  const CustomerModel({
    required this.clientUuid,
    required this.name,
    required this.mobile,
    this.serverId,
    this.altMobile,
    this.address,
    this.whatsappOptIn = true,
    this.smsOptIn = true,
    this.creditBalance = 0.0,
    this.pendingBalance = 0.0,
    required this.registeredAt,
  });

  final int? serverId;
  final String clientUuid;
  final String name;
  final String mobile;
  final String? altMobile;
  final String? address;
  final bool whatsappOptIn;
  final bool smsOptIn;
  final double creditBalance;
  final double pendingBalance;
  final DateTime registeredAt;

  factory CustomerModel.fromMap(Map<String, dynamic> map) {
    return CustomerModel(
      serverId: (map['server_id'] ?? map['id'] as num?) != null
          ? ((map['server_id'] ?? map['id']) as num).toInt()
          : null,
      clientUuid: (map['client_uuid'] as String?) ?? '',
      name: (map['name'] as String?) ?? '',
      mobile: (map['mobile'] as String?) ?? '',
      altMobile: map['alt_mobile'] as String?,
      address: map['address'] as String?,
      whatsappOptIn: map['whatsapp_opt_in'] == true || map['whatsapp_opt_in'] == 1,
      smsOptIn: map['sms_opt_in'] == true || map['sms_opt_in'] == 1,
      creditBalance: (map['credit_balance'] as num?)?.toDouble() ?? 0.0,
      pendingBalance:
          (map['pending_payments_total'] as num?)?.toDouble() ?? 0.0,
      registeredAt: DateTime.tryParse(
            (map['registered_at'] ?? '').toString(),
          ) ??
          DateTime.now(),
    );
  }

  Map<String, dynamic> toLocalMap() => <String, dynamic>{
        'server_id': serverId,
        'client_uuid': clientUuid,
        'name': name,
        'mobile': mobile,
        'alt_mobile': altMobile,
        'address': address,
        'whatsapp_opt_in': whatsappOptIn ? 1 : 0,
        'sms_opt_in': smsOptIn ? 1 : 0,
        'credit_balance': creditBalance,
        'registered_at': registeredAt.toIso8601String(),
      };
}

class CatalogPriceItem {
  const CatalogPriceItem({
    required this.id,
    required this.garmentNameEn,
    required this.serviceNameEn,
    required this.pricingUnit,
    required this.rate,
    this.garmentNameAr,
    this.serviceNameAr,
    this.iconKey = 'shirt',
  });

  final int id;
  final String garmentNameEn;
  final String? garmentNameAr;
  final String serviceNameEn;
  final String? serviceNameAr;
  final String pricingUnit; // 'per_piece' or 'per_kg'
  final double rate;
  final String iconKey;

  bool get isPerKg => pricingUnit == 'per_kg';

  String localizedGarmentName(String locale) =>
      (locale.startsWith('ar') && garmentNameAr != null && garmentNameAr!.isNotEmpty)
          ? garmentNameAr!
          : garmentNameEn;

  String localizedServiceName(String locale) =>
      (locale.startsWith('ar') && serviceNameAr != null && serviceNameAr!.isNotEmpty)
          ? serviceNameAr!
          : serviceNameEn;

  factory CatalogPriceItem.fromMap(Map<String, dynamic> map) {
    final garment = map['garment'] as Map<String, dynamic>?;
    final service = map['service'] as Map<String, dynamic>?;
    return CatalogPriceItem(
      id: (map['id'] as num?)?.toInt() ?? 0,
      garmentNameEn: (map['garment_name_en'] as String?) ??
          (garment?['name_en'] as String?) ??
          'Garment',
      garmentNameAr: (map['garment_name_ar'] as String?) ??
          (garment?['name_ar'] as String?),
      serviceNameEn: (map['service_name_en'] as String?) ??
          (service?['name_en'] as String?) ??
          'Washing',
      serviceNameAr: (map['service_name_ar'] as String?) ??
          (service?['name_ar'] as String?),
      pricingUnit: (map['pricing_unit'] as String?) ?? 'per_piece',
      rate: (map['rate'] as num?)?.toDouble() ?? 0.0,
      iconKey: (map['icon_key'] as String?) ??
          (garment?['icon_key'] as String?) ??
          'shirt',
    );
  }

  Map<String, dynamic> toLocalMap() => <String, dynamic>{
        'id': id,
        'garment_name_en': garmentNameEn,
        'garment_name_ar': garmentNameAr,
        'service_name_en': serviceNameEn,
        'service_name_ar': serviceNameAr,
        'pricing_unit': pricingUnit,
        'rate': rate,
        'icon_key': iconKey,
      };
}

class WorkflowStageModel {
  const WorkflowStageModel({
    required this.code,
    required this.nameEn,
    required this.sequenceOrder,
    required this.colorHex,
    this.nameAr,
    this.triggersNotification,
    this.isTerminal = false,
  });

  final String code;
  final String nameEn;
  final String? nameAr;
  final int sequenceOrder;
  final String colorHex;
  final String? triggersNotification;
  final bool isTerminal;

  String localizedName(String locale) =>
      (locale.startsWith('ar') && nameAr != null && nameAr!.isNotEmpty)
          ? nameAr!
          : nameEn;

  factory WorkflowStageModel.fromMap(Map<String, dynamic> map) {
    return WorkflowStageModel(
      code: (map['code'] as String?) ?? 'received',
      nameEn: (map['name_en'] as String?) ?? 'Received',
      nameAr: map['name_ar'] as String?,
      sequenceOrder: (map['sequence_order'] as num?)?.toInt() ?? 1,
      colorHex: (map['color_hex'] as String?) ?? '#2563EB',
      triggersNotification: map['triggers_notification'] as String?,
      isTerminal: map['is_terminal'] == true || map['is_terminal'] == 1,
    );
  }

  Map<String, dynamic> toLocalMap() => <String, dynamic>{
        'code': code,
        'name_en': nameEn,
        'name_ar': nameAr,
        'sequence_order': sequenceOrder,
        'color_hex': colorHex,
        'triggers_notification': triggersNotification,
        'is_terminal': isTerminal ? 1 : 0,
      };

  static const List<WorkflowStageModel> defaults = <WorkflowStageModel>[
    WorkflowStageModel(
      code: 'received',
      nameEn: 'Received',
      nameAr: 'تم الاستلام',
      sequenceOrder: 1,
      colorHex: '#2563EB',
      triggersNotification: 'order_received',
    ),
    WorkflowStageModel(
      code: 'processing',
      nameEn: 'Processing',
      nameAr: 'قيد المعالجة',
      sequenceOrder: 2,
      colorHex: '#7C3AED',
    ),
    WorkflowStageModel(
      code: 'washing',
      nameEn: 'Washing',
      nameAr: 'قيد الغسيل',
      sequenceOrder: 3,
      colorHex: '#0891B2',
    ),
    WorkflowStageModel(
      code: 'ironing',
      nameEn: 'Ironing',
      nameAr: 'قيد الكي',
      sequenceOrder: 4,
      colorHex: '#D97706',
    ),
    WorkflowStageModel(
      code: 'ready',
      nameEn: 'Ready for Collection',
      nameAr: 'جاهز للاستلام',
      sequenceOrder: 5,
      colorHex: '#16A34A',
      triggersNotification: 'order_ready',
    ),
    WorkflowStageModel(
      code: 'delivered',
      nameEn: 'Delivered',
      nameAr: 'تم التسليم',
      sequenceOrder: 6,
      colorHex: '#475569',
      isTerminal: true,
    ),
  ];
}
