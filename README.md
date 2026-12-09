# LaundryExpress POS — Android POS Billing, Order Tracking & SaaS Platform

**Company:** JB Technologies LLC  
**Product:** LaundryExpress POS (*Simple Billing. Smart Tracking. Better Business.*)  
**Version:** 1.0 (Phase 1 + Phase 2 Full Stack Implementation)

---

## 1. Architecture Overview

`Android Flutter App (Phone & Tablet, Offline SQLite)` $\rightarrow$ `HTTPS REST API (Laravel 11 / Sanctum)` $\rightarrow$ `PostgreSQL 16 (Multi-Tenant)`

Integrated cloud services:
- **Official WhatsApp Business Platform Cloud API (`v21.0`)**: Per-shop encrypted credentials, approved template & session dispatch, exponential-backoff retry queue, and Meta webhook handler distinguishing **`submitted`** (API accepted) vs **`delivered` / `read`** (confirmed handset delivery).
- **Pluggable SMS API Gateway**: Automatic or explicit fallback via **Semaphore** (Philippines), **Twilio** (Global/GCC), or **Generic HTTP** telecom endpoints.
- **JB Technologies Web Administration Portal**: Tenant provisioning, Starter/Standard multi-currency subscription management (`PHP`, `OMR`, `USD`, `AED`, `SAR`), revenue analytics, system error monitoring, and consent-gated support troubleshooting.

---

## 2. Repository Structure

- `docker-compose.yml` — Production Linux VPS container stack (`app`, `nginx`, `postgres:16`, `redis:7`, `queue`, `scheduler`).
- `backend/` — Laravel 11 REST API, Offline Sync Engine, WhatsApp/SMS Services, and Blade Web Admin Panel.
- `mobile_app/` — Flutter Android application (MVVM + Repository + `sqflite` offline queue, English LTR + Arabic RTL, 58mm/80mm ESC/POS Bluetooth/USB thermal printing & PDF invoices).
- `docs/` — Database & Offline Sync Spec, REST API & WhatsApp/SMS Documentation, 16-Point Acceptance Test Plan, Admin Manual, and Shop User Manual.
- `scripts/verify_and_run_acceptance_tests.py` — Automated static analyzer & 16-point end-to-end acceptance test runner.

---

## 3. Quick Deployment (Linux VPS via Docker)

```bash
cd jb-laundry
cp backend/.env.example backend/.env
docker compose up -d --build
docker compose exec app composer install --optimize-autoloader --no-dev
docker compose exec app php artisan key:generate
docker compose exec app php artisan migrate --seed
```

- **REST API Base URL:** `http://localhost:8080/api/v1`
- **JB Technologies Web Admin Panel:** `http://localhost:8080/admin/login`
  - Seeded Super Admin: `admin@jbtechnologies.com` / `JBAdmin@2026!`
  - Seeded Demo Shop A (Philippines, PHP): `+639171234567` / `Owner@12345`
  - Seeded Demo Shop B (Oman, OMR, Arabic): `+96891234567` / `Owner@12345`

---

## 4. Building & Running the Flutter Android App

```bash
cd mobile_app
flutter pub get
flutter analyze
flutter test
flutter build apk --release --dart-define=JB_API_BASE_URL=https://api.jblaundry.com/api/v1
```
