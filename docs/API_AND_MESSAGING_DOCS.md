# REST API & WhatsApp / SMS Integration Documentation

## 1. Authentication & Headers
All protected endpoints under `/api/v1/*` require:
- `Authorization: Bearer <sanctum_token>`
- `Accept: application/json`
- `Content-Type: application/json`

### Key Endpoints
| Method | Endpoint | Roles | Purpose |
|---|---|---|---|
| `POST` | `/api/v1/auth/register-shop` | Public | Provision shop (`JB-` prefix), owner user, default catalog & free trial |
| `POST` | `/api/v1/auth/login` | Public | Owner / employee mobile login |
| `POST` | `/api/v1/auth/forgot-password` | Public | Request 6-digit OTP reset |
| `GET` | `/api/v1/dashboard/summary` | All | Today's 7 KPI counters & outstanding balance |
| `GET/POST` | `/api/v1/employees` | `owner` | Manage staff accounts (enforces Starter/Standard limit) |
| `GET/POST` | `/api/v1/customers` | `owner,manager,cashier` | Search by mobile, register customer |
| `GET` | `/api/v1/catalog` | All | Garments, services, rates & workflow stages |
| `POST` | `/api/v1/orders` | `owner,manager,cashier` | Create POS order (walk-in or registered, full/partial/pay-later) |
| `PATCH` | `/api/v1/orders/{id}/status` | All | 1-tap stage update + auto `order_ready` notification |
| `POST` | `/api/v1/orders/{id}/payments` | `owner,manager,cashier` | Record balance payment, credit, or refund |
| `GET` | `/api/v1/reports/overview` | `owner,manager` | All 10 business reports |
| `GET` | `/api/v1/reports/export` | `owner,manager` | CSV invoice export (allowed even when subscription expired!) |
| `POST` | `/api/v1/sync/push` | All | Batch push offline SQLite queue |
| `GET` | `/api/v1/sync/pull` | All | Delta pull updated shop entities |
| `GET/POST` | `/api/v1/webhooks/whatsapp` | Meta Cloud | Webhook challenge & `submitted` $\rightarrow$ `delivered` / `read` updates |

## 2. Official WhatsApp Business Cloud API & Pluggable SMS Setup
1. **Security**: WhatsApp System User Access Tokens and SMS API keys are stored only on the Laravel backend using AES-256 encryption (`encrypted` Eloquent cast in `ShopMessagingCredential`). Zero messaging credentials exist in the Android APK.
2. **Multi-Tenant Isolation**: Each laundry shop connects its own `whatsapp_phone_number_id` and `whatsapp_business_account_id` via `PATCH /api/v1/messaging/credentials`.
3. **Submitted vs Delivered Lifecycle**:
   - When Meta Graph API (`POST /{version}/{phone_number_id}/messages`) returns HTTP 200 with `wamid.*`, `notification_logs.delivery_status` is set to **`submitted`** (`submitted_at` recorded).
   - Only when Meta posts a webhook event with `status: "delivered"` (or `"read"`) does `WhatsAppWebhookController` transition `delivery_status` to **`delivered`** (`delivered_at` recorded).
4. **Retries & SMS Fallback**:
   - Transient `429` or `5xx` errors are retried automatically by `DispatchCustomerNotificationJob` with `[15s, 60s, 300s]` backoff.
   - If WhatsApp fails permanently and `sms_fallback_on_whatsapp_fail` is enabled, `OrderNotificationDispatcher` automatically delivers the message via the shop's configured SMS driver (`semaphore`, `twilio`, or `generic_http`).
