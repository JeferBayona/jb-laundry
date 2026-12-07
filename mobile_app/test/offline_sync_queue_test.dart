import 'package:flutter_test/flutter_test.dart';
import 'package:jb_laundry/data/services/local_database_service.dart';
import 'package:jb_laundry/domain/models/order_and_payment.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('Offline SQLite generates sequential local order numbers and enqueues sync operations', () async {
    final inMemoryDb = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final localDb = LocalDatabaseService();
    await localDb.initWithCustomDatabase(inMemoryDb);

    final seq1 = await localDb.nextLocalOrderSequence();
    final seq2 = await localDb.nextLocalOrderSequence();
    expect(seq1, 1001);
    expect(seq2, 1002);

    final order = LaundryOrderModel(
      clientUuid: 'uuid-order-1001',
      orderNumber: 'JB-$seq1',
      localOfflineNumber: 'JB-$seq1',
      invoiceNumber: 'INV-2026-001001',
      qrCodeValue: 'JB-$seq1',
      customerName: 'Walk-in Customer',
      items: const <OrderLineItem>[
        OrderLineItem(
          catalogPriceId: 1,
          garmentName: 'Shirt',
          serviceName: 'Washing & Ironing',
          pricingUnit: 'per_piece',
          quantity: 2,
          unitRate: 35.0,
          lineTotal: 70.0,
        ),
      ],
      totalGarments: 2,
      totalWeightKg: 0,
      subtotal: 70.0,
      discountType: 'fixed',
      discountValue: 0,
      discountAmount: 0,
      vatRate: 12.0,
      vatAmount: 8.4,
      totalAmount: 78.4,
      amountPaid: 0,
      balanceDue: 78.4,
      paymentStatus: 'unpaid',
      currentStageCode: 'received',
      orderedAt: DateTime.utc(2026, 12, 7),
    );

    await localDb.upsertOrder(order);
    await localDb.enqueueSyncOperation(
      operationUuid: 'op-uuid-1',
      entityType: 'order',
      entityClientUuid: order.clientUuid,
      action: 'create',
      clientTimestamp: order.orderedAt,
      payload: <String, dynamic>{'order_number': order.orderNumber},
    );

    expect(await localDb.countPendingSyncOperations(), 1);
    final found = await localDb.searchOrders(query: 'JB-1001');
    expect(found.length, 1);
    expect(found.first.totalAmount, 78.4);

    await localDb.markSyncOperationDone('op-uuid-1');
    expect(await localDb.countPendingSyncOperations(), 0);
    await inMemoryDb.close();
  });
}
