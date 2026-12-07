import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'api_client_service.dart';
import 'local_database_service.dart';

class SyncEngineService extends ChangeNotifier {
  SyncEngineService({
    required LocalDatabaseService localDb,
    required ApiClientService apiClient,
  })  : _localDb = localDb,
        _apiClient = apiClient;

  final LocalDatabaseService _localDb;
  final ApiClientService _apiClient;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  bool _isOnline = true;
  bool _isSyncing = false;
  int _pendingCount = 0;
  DateTime? _lastSyncedAt;
  String? _lastSyncError;

  bool get isOnline => _isOnline;
  bool get isSyncing => _isSyncing;
  int get pendingCount => _pendingCount;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  String? get lastSyncError => _lastSyncError;

  Future<void> initialize() async {
    await refreshPendingCount();
    final initial = await Connectivity().checkConnectivity();
    _updateConnectivity(initial);
    _connectivitySub =
        Connectivity().onConnectivityChanged.listen(_updateConnectivity);
  }

  void _updateConnectivity(List<ConnectivityResult> results) {
    final connected = results.any((r) => r != ConnectivityResult.none);
    final wasOffline = !_isOnline;
    _isOnline = connected;
    notifyListeners();

    if (connected && (wasOffline || _pendingCount > 0)) {
      unawaited(synchronizeNow());
    }
  }

  Future<void> refreshPendingCount() async {
    _pendingCount = await _localDb.countPendingSyncOperations();
    notifyListeners();
  }

  /// Pushes queued offline operations to `/api/v1/sync/push` and reconciles server order numbers.
  Future<void> synchronizeNow({String deviceId = 'android-pos-device'}) async {
    if (_isSyncing || !_isOnline) return;
    final token = await _apiClient.getAuthToken();
    if (token == null || token.isEmpty) {
      await refreshPendingCount();
      return;
    }

    _isSyncing = true;
    _lastSyncError = null;
    notifyListeners();

    try {
      final pending = await _localDb.getPendingSyncOperations(limit: 50);
      if (pending.isNotEmpty) {
        final formattedOps = pending
            .map(
              (row) => <String, dynamic>{
                'operation_uuid': row['operation_uuid'],
                'entity_type': row['entity_type'],
                'entity_client_uuid': row['entity_client_uuid'],
                'action': row['action'],
                'client_timestamp': row['client_timestamp'],
                'payload':
                    jsonDecode(row['payload_json'] as String) as Map<String, dynamic>,
              },
            )
            .toList();

        final response = await _apiClient.postJson(
          '/sync/push',
          <String, dynamic>{
            'device_id': deviceId,
            'operations': formattedOps,
          },
        );

        final results = (response['results'] as List<dynamic>?) ?? <dynamic>[];
        for (final raw in results) {
          final res = raw as Map<String, dynamic>;
          final opUuid = res['operation_uuid'] as String?;
          final status = res['status'] as String?;
          final entityUuid = res['entity_client_uuid'] as String?;

          if (opUuid != null &&
              (status == 'applied' ||
                  status == 'duplicate_ignored' ||
                  status == 'conflict_resolved')) {
            await _localDb.markSyncOperationDone(opUuid);

            if (entityUuid != null && res['server_order_number'] != null) {
              final localOrder = await _localDb.getOrderByUuid(entityUuid);
              if (localOrder != null) {
                await _localDb.upsertOrder(
                  localOrder.copyWith(
                    serverId: (res['server_id'] as num?)?.toInt(),
                    orderNumber: res['server_order_number'] as String,
                    invoiceNumber:
                        (res['invoice_number'] as String?) ?? localOrder.invoiceNumber,
                    isSynced: true,
                  ),
                );
              }
            }
          }
        }
      }

      _lastSyncedAt = DateTime.now();
    } catch (e) {
      _lastSyncError = e.toString();
    } finally {
      _isSyncing = false;
      await refreshPendingCount();
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    super.dispose();
  }
}
