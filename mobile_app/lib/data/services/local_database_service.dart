import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../../domain/models/customer_and_catalog.dart';
import '../../domain/models/order_and_payment.dart';

class LocalDatabaseService {
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'jb_laundry_offline.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: _onCreate,
    );
    return _db!;
  }

  Future<void> initWithCustomDatabase(Database customDb) async {
    _db = customDb;
    await _onCreate(customDb, 1);
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS customers (
        client_uuid TEXT PRIMARY KEY,
        server_id INTEGER,
        name TEXT NOT NULL,
        mobile TEXT NOT NULL,
        alt_mobile TEXT,
        address TEXT,
        whatsapp_opt_in INTEGER NOT NULL DEFAULT 1,
        sms_opt_in INTEGER NOT NULL DEFAULT 1,
        credit_balance REAL NOT NULL DEFAULT 0,
        registered_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS catalog_prices (
        id INTEGER PRIMARY KEY,
        garment_name_en TEXT NOT NULL,
        garment_name_ar TEXT,
        service_name_en TEXT NOT NULL,
        service_name_ar TEXT,
        pricing_unit TEXT NOT NULL,
        rate REAL NOT NULL,
        icon_key TEXT NOT NULL DEFAULT 'shirt'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS workflow_stages (
        code TEXT PRIMARY KEY,
        name_en TEXT NOT NULL,
        name_ar TEXT,
        sequence_order INTEGER NOT NULL,
        color_hex TEXT NOT NULL,
        triggers_notification TEXT,
        is_terminal INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS orders (
        client_uuid TEXT PRIMARY KEY,
        server_id INTEGER,
        order_number TEXT NOT NULL,
        local_offline_number TEXT,
        invoice_number TEXT NOT NULL,
        qr_code_value TEXT NOT NULL,
        customer_client_uuid TEXT,
        customer_name TEXT NOT NULL,
        customer_mobile TEXT,
        items_json TEXT NOT NULL,
        total_garments INTEGER NOT NULL,
        total_weight_kg REAL NOT NULL,
        subtotal REAL NOT NULL,
        discount_type TEXT NOT NULL,
        discount_value REAL NOT NULL,
        discount_amount REAL NOT NULL,
        vat_rate REAL NOT NULL,
        vat_amount REAL NOT NULL,
        total_amount REAL NOT NULL,
        amount_paid REAL NOT NULL,
        balance_due REAL NOT NULL,
        payment_status TEXT NOT NULL,
        current_stage_code TEXT NOT NULL,
        ordered_at TEXT NOT NULL,
        expected_collection_at TEXT,
        special_instructions TEXT,
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS payments (
        client_uuid TEXT PRIMARY KEY,
        order_client_uuid TEXT NOT NULL,
        transaction_type TEXT NOT NULL,
        payment_method TEXT NOT NULL,
        amount REAL NOT NULL,
        reference_number TEXT,
        notes TEXT,
        paid_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        operation_uuid TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_client_uuid TEXT NOT NULL,
        action TEXT NOT NULL,
        client_timestamp TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        retry_count INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'pending'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_counters (
        counter_key TEXT PRIMARY KEY,
        counter_val INTEGER NOT NULL
      )
    ''');

    await _seedDefaultsIfNeeded(db);
  }

  Future<void> _seedDefaultsIfNeeded(Database db) async {
    final stageCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM workflow_stages'),
        ) ??
        0;
    if (stageCount == 0) {
      for (final stage in WorkflowStageModel.defaults) {
        await db.insert('workflow_stages', stage.toLocalMap());
      }
    }

    final catalogCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM catalog_prices'),
        ) ??
        0;
    if (catalogCount == 0) {
      const defaults = <CatalogPriceItem>[
        CatalogPriceItem(
          id: 1,
          garmentNameEn: 'Regular Load (Kg)',
          garmentNameAr: 'ملابس عادية (كجم)',
          serviceNameEn: 'Washing & Ironing',
          serviceNameAr: 'غسيل وكي',
          pricingUnit: 'per_kg',
          rate: 25.00,
          iconKey: 'scale',
        ),
        CatalogPriceItem(
          id: 2,
          garmentNameEn: 'Shirt',
          garmentNameAr: 'قميص',
          serviceNameEn: 'Washing & Ironing',
          serviceNameAr: 'غسيل وكي',
          pricingUnit: 'per_piece',
          rate: 35.00,
          iconKey: 'shirt',
        ),
        CatalogPriceItem(
          id: 3,
          garmentNameEn: 'Trousers',
          garmentNameAr: 'بنطلون',
          serviceNameEn: 'Washing & Ironing',
          serviceNameAr: 'غسيل وكي',
          pricingUnit: 'per_piece',
          rate: 40.00,
          iconKey: 'trousers',
        ),
        CatalogPriceItem(
          id: 4,
          garmentNameEn: 'Abaya',
          garmentNameAr: 'عباية',
          serviceNameEn: 'Washing',
          serviceNameAr: 'غسيل فقط',
          pricingUnit: 'per_piece',
          rate: 90.00,
          iconKey: 'abaya',
        ),
        CatalogPriceItem(
          id: 5,
          garmentNameEn: 'Kandura',
          garmentNameAr: 'كندورة',
          serviceNameEn: 'Washing & Ironing',
          serviceNameAr: 'غسيل وكي',
          pricingUnit: 'per_piece',
          rate: 85.00,
          iconKey: 'kandura',
        ),
        CatalogPriceItem(
          id: 6,
          garmentNameEn: 'Blanket',
          garmentNameAr: 'بطانية',
          serviceNameEn: 'Washing',
          serviceNameAr: 'غسيل فقط',
          pricingUnit: 'per_piece',
          rate: 180.00,
          iconKey: 'blanket',
        ),
        CatalogPriceItem(
          id: 7,
          garmentNameEn: 'Bedsheet',
          garmentNameAr: 'ملاءة سرير',
          serviceNameEn: 'Washing',
          serviceNameAr: 'غسيل فقط',
          pricingUnit: 'per_piece',
          rate: 100.00,
          iconKey: 'bedsheet',
        ),
        CatalogPriceItem(
          id: 8,
          garmentNameEn: 'Suit (2-Pc)',
          garmentNameAr: 'بدلة رسمية',
          serviceNameEn: 'Dry Cleaning',
          serviceNameAr: 'تنظيف جاف',
          pricingUnit: 'per_piece',
          rate: 350.00,
          iconKey: 'suit',
        ),
      ];
      for (final item in defaults) {
        await db.insert('catalog_prices', item.toLocalMap());
      }
    }

    await db.insert(
      'local_counters',
      <String, Object>{'counter_key': 'offline_order_seq', 'counter_val': 1001},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<int> nextLocalOrderSequence() async {
    final db = await database;
    return db.transaction<int>((txn) async {
      final rows = await txn.query(
        'local_counters',
        where: 'counter_key = ?',
        whereArgs: <Object>['offline_order_seq'],
      );
      final current = rows.isEmpty ? 1001 : (rows.first['counter_val'] as int);
      await txn.insert(
        'local_counters',
        <String, Object>{
          'counter_key': 'offline_order_seq',
          'counter_val': current + 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return current;
    });
  }

  Future<List<CatalogPriceItem>> getCatalogPrices() async {
    final db = await database;
    final rows = await db.query('catalog_prices', orderBy: 'id ASC');
    return rows.map(CatalogPriceItem.fromMap).toList();
  }

  Future<void> upsertCatalogPrice(CatalogPriceItem item) async {
    final db = await database;
    await db.insert(
      'catalog_prices',
      item.toLocalMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<WorkflowStageModel>> getWorkflowStages() async {
    final db = await database;
    final rows =
        await db.query('workflow_stages', orderBy: 'sequence_order ASC');
    return rows.map(WorkflowStageModel.fromMap).toList();
  }

  Future<void> upsertCustomer(CustomerModel customer) async {
    final db = await database;
    await db.insert(
      'customers',
      customer.toLocalMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<CustomerModel>> searchCustomers(String query) async {
    final db = await database;
    final trimmed = query.trim();
    final rows = trimmed.isEmpty
        ? await db.query('customers', orderBy: 'registered_at DESC', limit: 100)
        : await db.query(
            'customers',
            where: 'mobile LIKE ? OR name LIKE ?',
            whereArgs: <Object>['%$trimmed%', '%$trimmed%'],
            orderBy: 'registered_at DESC',
            limit: 100,
          );
    return rows.map(CustomerModel.fromMap).toList();
  }

  Future<void> upsertOrder(LaundryOrderModel order) async {
    final db = await database;
    await db.insert(
      'orders',
      <String, Object?>{
        'client_uuid': order.clientUuid,
        'server_id': order.serverId,
        'order_number': order.orderNumber,
        'local_offline_number': order.localOfflineNumber,
        'invoice_number': order.invoiceNumber,
        'qr_code_value': order.qrCodeValue,
        'customer_client_uuid': order.customerClientUuid,
        'customer_name': order.customerName,
        'customer_mobile': order.customerMobile,
        'items_json':
            jsonEncode(order.items.map((i) => i.toMap()).toList()),
        'total_garments': order.totalGarments,
        'total_weight_kg': order.totalWeightKg,
        'subtotal': order.subtotal,
        'discount_type': order.discountType,
        'discount_value': order.discountValue,
        'discount_amount': order.discountAmount,
        'vat_rate': order.vatRate,
        'vat_amount': order.vatAmount,
        'total_amount': order.totalAmount,
        'amount_paid': order.amountPaid,
        'balance_due': order.balanceDue,
        'payment_status': order.paymentStatus,
        'current_stage_code': order.currentStageCode,
        'ordered_at': order.orderedAt.toIso8601String(),
        'expected_collection_at':
            order.expectedCollectionAt?.toIso8601String(),
        'special_instructions': order.specialInstructions,
        'is_synced': order.isSynced ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<LaundryOrderModel>> searchOrders({
    String query = '',
    String? stageFilter,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object>[];

    if (stageFilter != null && stageFilter.isNotEmpty) {
      whereParts.add('current_stage_code = ?');
      args.add(stageFilter);
    }

    final q = query.trim();
    if (q.isNotEmpty) {
      whereParts.add(
        '(order_number LIKE ? OR local_offline_number LIKE ? OR qr_code_value = ? OR customer_name LIKE ? OR customer_mobile LIKE ?)',
      );
      args.addAll(<Object>['%$q%', '%$q%', q, '%$q%', '%$q%']);
    }

    final rows = await db.query(
      'orders',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'ordered_at DESC',
      limit: 200,
    );

    return rows.map(_mapRowToOrder).toList();
  }

  Future<LaundryOrderModel?> getOrderByUuid(String clientUuid) async {
    final db = await database;
    final rows = await db.query(
      'orders',
      where: 'client_uuid = ?',
      whereArgs: <Object>[clientUuid],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _mapRowToOrder(rows.first);
  }

  Future<void> insertPayment(PaymentRecord payment) async {
    final db = await database;
    await db.insert(
      'payments',
      payment.toLocalMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<PaymentRecord>> getAllPayments() async {
    final db = await database;
    final rows = await db.query('payments', orderBy: 'paid_at DESC');
    return rows
        .map(
          (r) => PaymentRecord(
            clientUuid: r['client_uuid'] as String,
            orderClientUuid: r['order_client_uuid'] as String,
            transactionType: r['transaction_type'] as String,
            paymentMethod: r['payment_method'] as String,
            amount: (r['amount'] as num).toDouble(),
            referenceNumber: r['reference_number'] as String?,
            notes: r['notes'] as String?,
            paidAt: DateTime.parse(r['paid_at'] as String),
          ),
        )
        .toList();
  }

  Future<void> enqueueSyncOperation({
    required String operationUuid,
    required String entityType,
    required String entityClientUuid,
    required String action,
    required DateTime clientTimestamp,
    required Map<String, dynamic> payload,
  }) async {
    final db = await database;
    await db.insert(
      'sync_queue',
      <String, Object>{
        'operation_uuid': operationUuid,
        'entity_type': entityType,
        'entity_client_uuid': entityClientUuid,
        'action': action,
        'client_timestamp': clientTimestamp.toIso8601String(),
        'payload_json': jsonEncode(payload),
        'retry_count': 0,
        'status': 'pending',
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<Map<String, dynamic>>> getPendingSyncOperations({
    int limit = 50,
  }) async {
    final db = await database;
    return db.query(
      'sync_queue',
      where: "status = 'pending'",
      orderBy: 'client_timestamp ASC',
      limit: limit,
    );
  }

  Future<int> countPendingSyncOperations() async {
    final db = await database;
    return Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COUNT(*) FROM sync_queue WHERE status = 'pending'",
          ),
        ) ??
        0;
  }

  Future<void> markSyncOperationDone(String operationUuid) async {
    final db = await database;
    await db.update(
      'sync_queue',
      <String, Object>{'status': 'synced'},
      where: 'operation_uuid = ?',
      whereArgs: <Object>[operationUuid],
    );
  }

  LaundryOrderModel _mapRowToOrder(Map<String, Object?> row) {
    final decodedItems =
        (jsonDecode(row['items_json'] as String) as List<dynamic>)
            .map((e) => OrderLineItem.fromMap(e as Map<String, dynamic>))
            .toList();

    return LaundryOrderModel(
      clientUuid: row['client_uuid'] as String,
      serverId: (row['server_id'] as num?)?.toInt(),
      orderNumber: row['order_number'] as String,
      localOfflineNumber: row['local_offline_number'] as String?,
      invoiceNumber: row['invoice_number'] as String,
      qrCodeValue: row['qr_code_value'] as String,
      customerClientUuid: row['customer_client_uuid'] as String?,
      customerName: row['customer_name'] as String,
      customerMobile: row['customer_mobile'] as String?,
      items: decodedItems,
      totalGarments: (row['total_garments'] as num).toInt(),
      totalWeightKg: (row['total_weight_kg'] as num).toDouble(),
      subtotal: (row['subtotal'] as num).toDouble(),
      discountType: row['discount_type'] as String,
      discountValue: (row['discount_value'] as num).toDouble(),
      discountAmount: (row['discount_amount'] as num).toDouble(),
      vatRate: (row['vat_rate'] as num).toDouble(),
      vatAmount: (row['vat_amount'] as num).toDouble(),
      totalAmount: (row['total_amount'] as num).toDouble(),
      amountPaid: (row['amount_paid'] as num).toDouble(),
      balanceDue: (row['balance_due'] as num).toDouble(),
      paymentStatus: row['payment_status'] as String,
      currentStageCode: row['current_stage_code'] as String,
      orderedAt: DateTime.parse(row['ordered_at'] as String),
      expectedCollectionAt: row['expected_collection_at'] != null
          ? DateTime.tryParse(row['expected_collection_at'] as String)
          : null,
      specialInstructions: row['special_instructions'] as String?,
      isSynced: (row['is_synced'] as num?) == 1,
    );
  }
}
