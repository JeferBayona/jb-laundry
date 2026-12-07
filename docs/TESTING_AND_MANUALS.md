# Testing & Acceptance Plan, Administrator Manual, and User Manual

## 1. 16-Point Acceptance Criteria Checklist (Section 10)
1. **New laundry business registration**: Register shop with `JB-` prefix, currency (`PHP` or `OMR`), and default catalog seeded.
2. **Subscription activation**: Starter (`OMR 5/mo`, `PHP 699/mo`) & Standard (`OMR 8/mo`, `PHP 1,199/mo`) activation and free trial provisioning.
3. **Employee login & RBAC**: Owner creates Manager, Cashier, and Laundry Staff accounts; permissions and plan seat limits enforced.
4. **Customer registration**: Register customer with mobile number and WhatsApp consent; retrieve order history and pending balances.
5. **Billing for multiple garments**: Combine per-kg items (`Regular Load 25.00/kg`) and per-piece items (`Shirt`, `Abaya`, `Kandura`, `Blanket`).
6. **Automatic price calculation**: Deterministic subtotal, fixed/percentage discount, and VAT calculation across 2-decimal (`PHP`) and 3-decimal (`OMR`) currencies.
7. **Invoice generation**: Sequential `JB-1001` order number, `INV-YYYY-001001` invoice number, and QR payload.
8. **Thermal receipt printing**: Raw ESC/POS byte stream tested for 58 mm (32-col) and 80 mm (48-col) Bluetooth thermal printers + PDF/USB print + WhatsApp share.
9. **Order status updates**: 1-tap progression (`Received` $\rightarrow$ `Processing` $\rightarrow$ `Washing` $\rightarrow$ `Ironing` $\rightarrow$ `Ready for Collection` $\rightarrow$ `Delivered`).
10. **WhatsApp order-ready notification**: Automatic trigger on `ready` stage; tracks `submitted` vs webhook-confirmed `delivered`.
11. **Payment & outstanding balance calculation**: Full, Partial, Pay-Later, and Refund calculations update `balance_due` and `payment_status`.
12. **Daily sales reporting**: Non-accountant dashboard & 10 business reports match order/payment ledgers.
13. **Offline order creation**: Disconnect Wi-Fi/mobile data, create orders & status updates in local SQLite, and print thermal receipts.
14. **Automatic synchronization**: Reconnect network; `SyncEngineService` pushes `sync_queue` with zero duplicate orders and preserves offline timestamps.
15. **Subscription expiry & renewal**: Expired shop enters `expired_readonly` mode (blocking new orders while keeping historical invoices & CSV export available); renewal restores write access immediately.
16. **Multi-tenant data separation**: Two registered laundry shops cannot view, search, or modify each other's customers, orders, or reports.

---

## 2. JB Technologies Administrator Manual
1. Open `/admin/login` and sign in with your JB Technologies Platform Admin account.
2. **Overview & Revenue**: Monitor active/suspended shops, subscriptions expiring within 7 days, aggregate 30-day order volume, WhatsApp integration count, and revenue grouped by currency.
3. **Laundry Businesses**: Provision new shops directly, search by owner/mobile, or suspend/reactivate accounts.
4. **Subscriptions & Plans**: Adjust Starter/Standard pricing (`OMR` & `PHP`), employee seat limits, and monthly WhatsApp/SMS allowances.
5. **Privacy Rule**: Individual shop customer transactions remain locked unless a shop owner submits a support ticket with `allow_admin_transaction_inspection` enabled; every troubleshooting view is recorded in `audit_logs`.

---

## 3. Laundry Shop Owner & Employee User Manual
1. **30-Second POS Billing**: Tap **NEW BILLING** on the Home Dashboard $\rightarrow$ keep *Walk-in Customer* (or tap *Select / Add* to look up by mobile) $\rightarrow$ tap large garment tiles (long-press per-kg tiles for exact weight) $\rightarrow$ choose *Full Payment*, *Partial Payment*, or *Pay Later* $\rightarrow$ tap **Save Order & Print Receipt**.
2. **58mm / 80mm Thermal Printer Setup**: Pair your Bluetooth thermal printer in Android Bluetooth settings, select `58 mm` or `80 mm` in **Settings**, and tap **Print Thermal Receipt** on any order.
3. **Order Tracking**: Open **All Orders / Order Tracking**, scan the customer's receipt QR code (or type their mobile/order number), and tap **Move to Ready for Collection** to notify the customer automatically on WhatsApp.
