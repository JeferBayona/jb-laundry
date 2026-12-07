# Database Design & Offline Synchronization Specification

## 1. Multi-Tenant Data Isolation (`shop_id`)
Every operational table in PostgreSQL (`users`, `customers`, `garment_items`, `service_types`, `garment_prices`, `workflow_stages`, `laundry_orders`, `laundry_order_items`, `order_status_histories`, `payments`, `shop_messaging_credentials`, `message_templates`, `notification_logs`, `sync_operations`, `support_tickets`) carries a foreign-key `shop_id` column and uses the `BelongsToShop` global Eloquent scope:
- Tenant A can never query, mutate, or enumerate Tenant B's customers, orders, prices, or invoices.
- `NUMERIC(14, 3)` is used for all monetary columns to support both 2-decimal currencies (`PHP`, `USD`, `AED`, `SAR`) and 3-decimal currencies (`OMR`) without floating-point rounding drift.
- `shops.parent_shop_id` is included in v1.0 so Phase 3 multi-branch hierarchies require zero breaking schema migrations.

## 2. Offline Operation & Synchronization Protocol (Module 10)
1. **Immediate Local Persistence**: On Android, `LocalDatabaseService` (`sqflite`) writes new customers, orders (`JB-1001` local sequence), status transitions, and payments immediately to SQLite in `< 50 ms` and appends an immutable entry to `sync_queue` with a V4 `operation_uuid` and `client_timestamp`.
2. **Receipt Continuity**: Receipts printed while offline encode `local_offline_number` (`JB-1001`) in the QR code. Upon cloud sync, `OfflineSyncService` assigns the canonical shop `order_number` while storing `local_offline_number` and indexing both columns so scanning an offline-printed receipt always resolves the order.
3. **Deduplication (Zero Duplicate Orders/Payments)**:
   - `(shop_id, operation_uuid)` unique constraint on `sync_operations`.
   - `(shop_id, client_uuid)` unique constraints on `customers`, `laundry_orders`, and `payments`.
   - Retrying a batch over flaky mobile data returns `duplicate_ignored` safely.
4. **Conflict Resolution**:
   - **Order Status Updates**: Resolved monotonically using `workflow_stages.sequence_order`. If Device A updates an order offline to `washing` (seq 3) and Device B updates it to `ready` (seq 5), `ready` is preserved while both transitions are logged in `order_status_histories`.
   - **Customer Profile Edits**: Last-Write-Wins comparing `client_timestamp` against `customers.updated_at`.

## 3. Backup & Data Recovery Procedure
- PostgreSQL daily logical dump via cron/container: `pg_dump -Fc -U jb_admin jb_laundry > /backups/jb_laundry_$(date +%F).dump` retained for 30 days with encrypted off-site object storage replication.
- Point-in-time restore command: `pg_restore -U jb_admin -d jb_laundry --clean /backups/jb_laundry_YYYY-MM-DD.dump`.
