import 'dart:async';
import 'package:uuid/uuid.dart';
import '../../domain/models/customer_and_catalog.dart';
import '../../domain/models/order_and_payment.dart';
import '../../domain/models/shop_and_user.dart';
import '../../domain/use_cases/billing_calculator.dart';
import '../services/api_client_service.dart';
import '../services/local_database_service.dart';
import '../services/sync_engine_service.dart';

/// Offline-First Repository:
/// Writes immediately to local SQLite so POS billing & tracking work in < 50ms even without internet,
/// enqueues every transaction into `sync_queue` with an idempotent UUID, and triggers cloud sync.
class LaundryRepository {
  LaundryRepository({
    required LocalDatabaseService localDb,
    required ApiClientService apiClient,
    required SyncEngineService syncEngine,
  })  : _localDb = localDb,
        _apiClient = apiClient,
        _syncEngine = syncEngine;

  final LocalDatabaseService _localDb;
  final ApiClientService _apiClient;
  final SyncEngineService _syncEngine;
  final Uuid _uuid = const Uuid();
  final BillingCalculator _calculator = const BillingCalculator();

  Future<List<CatalogPriceItem>> getCatalog() => _localDb.getCatalogPrices();

  Future<void> saveCatalogItem(CatalogPriceItem item) =>
      _localDb.upsertCatalogPrice(item);

  Future<List<WorkflowStageModel>> getWorkflowStages() =>
      _localDb.getWorkflowStages();

  Future<List<CustomerModel>> searchCustomers(String query) =>
      _localDb.searchCustomers(query);

  Future<CustomerModel> createCustomer({
    required String name,
    required String mobile,
    String? altMobile,
    String? address,
    bool whatsappOptIn = true,
  }) async {
    final now = DateTime.now();
    final customer = CustomerModel(
      clientUuid: _uuid.v4(),
      name: name.trim(),
      mobile: mobile.trim(),
      altMobile: altMobile?.trim(),
      address: address?.trim(),
      whatsappOptIn: whatsappOptIn,
      registeredAt: now,
    );

    await _localDb.upsertCustomer(customer);
    await _localDb.enqueueSyncOperation(
      operationUuid: _uuid.v4(),
      entityType: 'customer',
      entityClientUuid: customer.clientUuid,
      action: 'upsert',
      clientTimestamp: now,
      payload: customer.toLocalMap(),
    );
    unawaited(_syncEngine.synchronizeNow());

    return customer;
  }

  Future<LaundryOrderModel> createPosOrder({
    required ShopProfile shop,
    CustomerModel? customer,
    String? walkInName,
    String? walkInMobile,
    required List<OrderLineItem> items,
    String discountType = 'fixed',
    double discountValue = 0.0,
    required String paymentMode, // 'full' | 'partial' | 'pay_later'
    double enteredPaid = 0.0,
    String paymentMethod = 'cash',
    DateTime? expectedCollectionAt,
    String? specialInstructions,
  }) async {
    if (shop.isReadOnlyExpired) {
      throw const ApiException(
        statusCode: 402,
        code: 'SUBSCRIPTION_EXPIRED_READONLY',
        message:
            'Subscription expired. Read-only mode is active; renew to create new orders.',
      );
    }

    final now = DateTime.now();
    final seq = await _localDb.nextLocalOrderSequence();
    final orderClientUuid = _uuid.v4();
    final localNumber = '${shop.orderPrefix}-$seq';
    final invoiceNumber = 'INV-${now.year}-${seq.toString().padLeft(6, '0')}';

    final calc = _calculator.compute(
      rawItems: items,
      discountType: discountType,
      discountValue: discountValue,
      vatEnabled: shop.vatEnabled,
      vatRate: shop.vatRate,
      paymentMode: paymentMode,
      enteredPaid: enteredPaid,
      decimals: shop.currencyDecimals,
    );

    final order = LaundryOrderModel(
      clientUuid: orderClientUuid,
      orderNumber: localNumber,
      localOfflineNumber: localNumber,
      invoiceNumber: invoiceNumber,
      qrCodeValue: localNumber,
      customerClientUuid: customer?.clientUuid,
      customerName: customer?.name ??
          (walkInName != null && walkInName.trim().isNotEmpty
              ? walkInName.trim()
              : 'Walk-in Customer'),
      customerMobile: customer?.mobile ?? walkInMobile?.trim(),
      items: calc.lines,
      totalGarments: calc.totalGarments,
      totalWeightKg: calc.totalWeightKg,
      subtotal: calc.subtotal,
      discountType: discountType,
      discountValue: discountValue,
      discountAmount: calc.discountAmount,
      vatRate: shop.vatEnabled ? shop.vatRate : 0.0,
      vatAmount: calc.vatAmount,
      totalAmount: calc.totalAmount,
      amountPaid: calc.appliedPaid,
      balanceDue: calc.balanceDue,
      paymentStatus: calc.paymentStatus,
      currentStageCode: 'received',
      orderedAt: now,
      expectedCollectionAt:
          expectedCollectionAt ?? now.add(const Duration(hours: 24)),
      specialInstructions: specialInstructions,
      isSynced: false,
    );

    await _localDb.upsertOrder(order);

    final initPaymentUuid = _uuid.v4();
    if (calc.appliedPaid > 0) {
      await _localDb.insertPayment(
        PaymentRecord(
          clientUuid: initPaymentUuid,
          orderClientUuid: orderClientUuid,
          transactionType: 'payment',
          paymentMethod: paymentMethod,
          amount: calc.appliedPaid,
          paidAt: now,
        ),
      );
    }

    await _localDb.enqueueSyncOperation(
      operationUuid: _uuid.v4(),
      entityType: 'order',
      entityClientUuid: orderClientUuid,
      action: 'create',
      clientTimestamp: now,
      payload: <String, dynamic>{
        'local_offline_number': localNumber,
        'customer_client_uuid': customer?.clientUuid,
        'customer_mobile': customer?.mobile,
        'walk_in_name': order.customerName,
        'walk_in_mobile': order.customerMobile,
        'items': calc.lines.map((l) => l.toMap()).toList(),
        'discount_type': discountType,
        'discount_value': discountValue,
        'initial_payment_amount': calc.appliedPaid,
        'initial_payment_uuid': initPaymentUuid,
        'payment_method': paymentMethod,
        'current_stage_code': 'received',
        'expected_collection_at':
            order.expectedCollectionAt?.toIso8601String(),
        'special_instructions': specialInstructions,
      },
    );

    unawaited(_syncEngine.synchronizeNow());
    return order;
  }

  Future<List<LaundryOrderModel>> searchOrders({
    String query = '',
    String? stageFilter,
  }) =>
      _localDb.searchOrders(query: query, stageFilter: stageFilter);

  Future<LaundryOrderModel> updateOrderStatus({
    required ShopProfile shop,
    required LaundryOrderModel order,
    required String toStageCode,
  }) async {
    if (shop.isReadOnlyExpired) {
      throw const ApiException(
        statusCode: 402,
        code: 'SUBSCRIPTION_EXPIRED_READONLY',
        message: 'Subscription expired. Renew to update order status.',
      );
    }

    final now = DateTime.now();
    final updated = order.copyWith(
      currentStageCode: toStageCode,
      isSynced: false,
    );
    await _localDb.upsertOrder(updated);

    await _localDb.enqueueSyncOperation(
      operationUuid: _uuid.v4(),
      entityType: 'status_update',
      entityClientUuid: order.clientUuid,
      action: 'update_status',
      clientTimestamp: now,
      payload: <String, dynamic>{
        'to_stage_code': toStageCode,
      },
    );

    unawaited(_syncEngine.synchronizeNow());
    return updated;
  }

  Future<LaundryOrderModel> recordPaymentOrRefund({
    required ShopProfile shop,
    required LaundryOrderModel order,
    required double amount,
    required String paymentMethod,
    String transactionType = 'payment', // 'payment' | 'refund'
    String? notes,
  }) async {
    if (shop.isReadOnlyExpired) {
      throw const ApiException(
        statusCode: 402,
        code: 'SUBSCRIPTION_EXPIRED_READONLY',
        message: 'Subscription expired. Renew to record payments.',
      );
    }

    final now = DateTime.now();
    final paymentUuid = _uuid.v4();
    final calc = const BillingCalculator();

    final newPaid = transactionType == 'refund'
        ? calc.roundToDecimals(
            (order.amountPaid - amount).clamp(0.0, order.totalAmount),
            shop.currencyDecimals,
          )
        : calc.roundToDecimals(
            (order.amountPaid + amount).clamp(0.0, order.totalAmount),
            shop.currencyDecimals,
          );

    final newBalance = calc.roundToDecimals(
      (order.totalAmount - newPaid).clamp(0.0, order.totalAmount),
      shop.currencyDecimals,
    );

    final newStatus = transactionType == 'refund' && newPaid <= 0
        ? 'refunded'
        : (newBalance <= 0.0001
            ? 'paid'
            : (newPaid > 0 ? 'partial' : 'unpaid'));

    await _localDb.insertPayment(
      PaymentRecord(
        clientUuid: paymentUuid,
        orderClientUuid: order.clientUuid,
        transactionType: transactionType,
        paymentMethod: paymentMethod,
        amount: amount,
        notes: notes,
        paidAt: now,
      ),
    );

    final updatedOrder = order.copyWith(
      amountPaid: newPaid,
      balanceDue: newBalance,
      paymentStatus: newStatus,
      isSynced: false,
    );
    await _localDb.upsertOrder(updatedOrder);

    await _localDb.enqueueSyncOperation(
      operationUuid: _uuid.v4(),
      entityType: 'payment',
      entityClientUuid: paymentUuid,
      action: transactionType,
      clientTimestamp: now,
      payload: <String, dynamic>{
        'order_client_uuid': order.clientUuid,
        'transaction_type': transactionType,
        'payment_method': paymentMethod,
        'amount': amount,
        'notes': notes,
      },
    );

    unawaited(_syncEngine.synchronizeNow());
    return updatedOrder;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final allOrders = await _localDb.searchOrders();
    final now = DateTime.now();
    bool isToday(DateTime dt) =>
        dt.year == now.year && dt.month == now.month && dt.day == now.day;

    final todayOrders = allOrders.where((o) => isToday(o.orderedAt)).toList();
    final todaysSales =
        todayOrders.fold<double>(0.0, (sum, o) => sum + o.totalAmount);

    final pending =
        allOrders.where((o) => o.currentStageCode == 'received').length;
    final processing = allOrders
        .where(
          (o) => const <String>['processing', 'washing', 'ironing']
              .contains(o.currentStageCode),
        )
        .length;
    final ready = allOrders.where((o) => o.currentStageCode == 'ready').length;
    final deliveredToday = allOrders
        .where((o) => o.currentStageCode == 'delivered' && isToday(o.orderedAt))
        .length;
    final outstanding =
        allOrders.fold<double>(0.0, (sum, o) => sum + o.balanceDue);
    final pendingSync = await _localDb.countPendingSyncOperations();

    return DashboardSummary(
      todaysOrders: todayOrders.length,
      todaysSales: todaysSales,
      pendingOrders: pending,
      processingOrders: processing,
      readyOrders: ready,
      deliveredToday: deliveredToday,
      outstandingPayments: outstanding,
      pendingSyncOperations: pendingSync,
    );
  }

  Future<List<PaymentRecord>> getAllPayments() => _localDb.getAllPayments();

  Future<void> triggerManualCloudNotification({
    required int serverOrderId,
    required String eventType,
    String? channel,
  }) async {
    await _apiClient.postJson(
      '/orders/$serverOrderId/notify',
      <String, dynamic>{
        'event_type': eventType,
        if (channel != null) 'channel': channel,
      },
    );
  }
}
