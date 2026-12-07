class OrderLineItem {
  const OrderLineItem({
    required this.catalogPriceId,
    required this.garmentName,
    required this.serviceName,
    required this.pricingUnit,
    required this.quantity,
    required this.unitRate,
    required this.lineTotal,
    this.notes,
  });

  final int catalogPriceId;
  final String garmentName;
  final String serviceName;
  final String pricingUnit; // 'per_piece' | 'per_kg'
  final double quantity;
  final double unitRate;
  final double lineTotal;
  final String? notes;

  bool get isPerKg => pricingUnit == 'per_kg';

  OrderLineItem copyWith({double? quantity, double? lineTotal, String? notes}) {
    return OrderLineItem(
      catalogPriceId: catalogPriceId,
      garmentName: garmentName,
      serviceName: serviceName,
      pricingUnit: pricingUnit,
      quantity: quantity ?? this.quantity,
      unitRate: unitRate,
      lineTotal: lineTotal ?? this.lineTotal,
      notes: notes ?? this.notes,
    );
  }

  factory OrderLineItem.fromMap(Map<String, dynamic> map) {
    return OrderLineItem(
      catalogPriceId: (map['catalog_price_id'] as num?)?.toInt() ?? 0,
      garmentName: (map['garment_name'] as String?) ?? '',
      serviceName: (map['service_name'] as String?) ?? '',
      pricingUnit: (map['pricing_unit'] as String?) ?? 'per_piece',
      quantity: (map['quantity'] as num?)?.toDouble() ?? 1.0,
      unitRate: (map['unit_rate'] as num?)?.toDouble() ?? 0.0,
      lineTotal: (map['line_total'] as num?)?.toDouble() ?? 0.0,
      notes: map['notes'] as String?,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'catalog_price_id': catalogPriceId,
        'garment_name': garmentName,
        'service_name': serviceName,
        'pricing_unit': pricingUnit,
        'quantity': quantity,
        'unit_rate': unitRate,
        'line_total': lineTotal,
        'notes': notes,
      };
}

class LaundryOrderModel {
  const LaundryOrderModel({
    required this.clientUuid,
    required this.orderNumber,
    required this.invoiceNumber,
    required this.qrCodeValue,
    required this.customerName,
    required this.items,
    required this.totalGarments,
    required this.totalWeightKg,
    required this.subtotal,
    required this.discountType,
    required this.discountValue,
    required this.discountAmount,
    required this.vatRate,
    required this.vatAmount,
    required this.totalAmount,
    required this.amountPaid,
    required this.balanceDue,
    required this.paymentStatus,
    required this.currentStageCode,
    required this.orderedAt,
    this.serverId,
    this.localOfflineNumber,
    this.customerClientUuid,
    this.customerMobile,
    this.expectedCollectionAt,
    this.specialInstructions,
    this.isSynced = false,
  });

  final int? serverId;
  final String clientUuid;
  final String orderNumber;
  final String? localOfflineNumber;
  final String invoiceNumber;
  final String qrCodeValue;
  final String? customerClientUuid;
  final String customerName;
  final String? customerMobile;
  final List<OrderLineItem> items;
  final int totalGarments;
  final double totalWeightKg;
  final double subtotal;
  final String discountType;
  final double discountValue;
  final double discountAmount;
  final double vatRate;
  final double vatAmount;
  final double totalAmount;
  final double amountPaid;
  final double balanceDue;
  final String paymentStatus; // 'unpaid', 'partial', 'paid', 'refunded'
  final String currentStageCode;
  final DateTime orderedAt;
  final DateTime? expectedCollectionAt;
  final String? specialInstructions;
  final bool isSynced;

  LaundryOrderModel copyWith({
    int? serverId,
    String? orderNumber,
    String? invoiceNumber,
    double? amountPaid,
    double? balanceDue,
    String? paymentStatus,
    String? currentStageCode,
    bool? isSynced,
  }) {
    return LaundryOrderModel(
      serverId: serverId ?? this.serverId,
      clientUuid: clientUuid,
      orderNumber: orderNumber ?? this.orderNumber,
      localOfflineNumber: localOfflineNumber,
      invoiceNumber: invoiceNumber ?? this.invoiceNumber,
      qrCodeValue: qrCodeValue,
      customerClientUuid: customerClientUuid,
      customerName: customerName,
      customerMobile: customerMobile,
      items: items,
      totalGarments: totalGarments,
      totalWeightKg: totalWeightKg,
      subtotal: subtotal,
      discountType: discountType,
      discountValue: discountValue,
      discountAmount: discountAmount,
      vatRate: vatRate,
      vatAmount: vatAmount,
      totalAmount: totalAmount,
      amountPaid: amountPaid ?? this.amountPaid,
      balanceDue: balanceDue ?? this.balanceDue,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      currentStageCode: currentStageCode ?? this.currentStageCode,
      orderedAt: orderedAt,
      expectedCollectionAt: expectedCollectionAt,
      specialInstructions: specialInstructions,
      isSynced: isSynced ?? this.isSynced,
    );
  }
}

class PaymentRecord {
  const PaymentRecord({
    required this.clientUuid,
    required this.orderClientUuid,
    required this.transactionType,
    required this.paymentMethod,
    required this.amount,
    required this.paidAt,
    this.referenceNumber,
    this.notes,
  });

  final String clientUuid;
  final String orderClientUuid;
  final String transactionType; // 'payment' | 'refund'
  final String paymentMethod; // 'cash' | 'card' | 'bank_transfer' | 'other'
  final double amount;
  final DateTime paidAt;
  final String? referenceNumber;
  final String? notes;

  Map<String, dynamic> toLocalMap() => <String, dynamic>{
        'client_uuid': clientUuid,
        'order_client_uuid': orderClientUuid,
        'transaction_type': transactionType,
        'payment_method': paymentMethod,
        'amount': amount,
        'reference_number': referenceNumber,
        'notes': notes,
        'paid_at': paidAt.toIso8601String(),
      };
}

class DashboardSummary {
  const DashboardSummary({
    required this.todaysOrders,
    required this.todaysSales,
    required this.pendingOrders,
    required this.processingOrders,
    required this.readyOrders,
    required this.deliveredToday,
    required this.outstandingPayments,
    required this.pendingSyncOperations,
  });

  final int todaysOrders;
  final double todaysSales;
  final int pendingOrders;
  final int processingOrders;
  final int readyOrders;
  final int deliveredToday;
  final double outstandingPayments;
  final int pendingSyncOperations;
}
