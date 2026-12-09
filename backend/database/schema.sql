-- =============================================================================
-- LAUNDRYEXPRESS POS SAAS PLATFORM - POSTGRESQL 16 MULTI-TENANT SCHEMA
-- Company: JB Technologies LLC
-- Product: LaundryExpress POS (Android POS, Order Tracking, WhatsApp/SMS & SaaS Admin)
-- =============================================================================

-- 1. SUBSCRIPTION PLANS (Managed by JB Technologies Administrators)
CREATE TABLE IF NOT EXISTS subscription_plans (
    id BIGSERIAL PRIMARY KEY,
    code VARCHAR(40) NOT NULL UNIQUE,               -- 'starter', 'standard'
    name VARCHAR(100) NOT NULL,
    description TEXT,
    monthly_price_omr NUMERIC(14, 3) NOT NULL DEFAULT 0,
    annual_price_omr NUMERIC(14, 3) NOT NULL DEFAULT 0,
    monthly_price_php NUMERIC(14, 3) NOT NULL DEFAULT 0,
    annual_price_php NUMERIC(14, 3) NOT NULL DEFAULT 0,
    monthly_price_usd NUMERIC(14, 3) NOT NULL DEFAULT 0,
    annual_price_usd NUMERIC(14, 3) NOT NULL DEFAULT 0,
    max_employees INTEGER NOT NULL DEFAULT 2,
    monthly_whatsapp_quota INTEGER NOT NULL DEFAULT 250,
    monthly_sms_quota INTEGER NOT NULL DEFAULT 100,
    has_offline_mode BOOLEAN NOT NULL DEFAULT TRUE,
    has_advanced_reports BOOLEAN NOT NULL DEFAULT FALSE,
    has_priority_support BOOLEAN NOT NULL DEFAULT FALSE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- 2. LAUNDRY SHOPS (TENANTS - Multi-Branch Ready via parent_shop_id)
CREATE TABLE IF NOT EXISTS shops (
    id BIGSERIAL PRIMARY KEY,
    uuid VARCHAR(36) NOT NULL UNIQUE,
    parent_shop_id BIGINT REFERENCES shops(id) ON DELETE SET NULL,
    name VARCHAR(160) NOT NULL,
    order_prefix VARCHAR(12) NOT NULL DEFAULT 'JB', -- Generates JB-1001, JB-1002...
    next_order_sequence BIGINT NOT NULL DEFAULT 1001,
    owner_name VARCHAR(140) NOT NULL,
    phone VARCHAR(30) NOT NULL UNIQUE,
    email VARCHAR(160),
    address TEXT,
    currency_code VARCHAR(8) NOT NULL DEFAULT 'PHP', -- Configurable: PHP, OMR, USD, AED, SAR
    currency_decimals SMALLINT NOT NULL DEFAULT 2,   -- 2 for PHP/USD, 3 for OMR
    vat_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    vat_rate NUMERIC(6, 3) NOT NULL DEFAULT 12.000,  -- e.g. 12% PH VAT or 5% Oman VAT
    vat_registration_number VARCHAR(64),
    default_locale VARCHAR(8) NOT NULL DEFAULT 'en', -- 'en' or 'ar'
    receipt_width_mm SMALLINT NOT NULL DEFAULT 58,   -- 58 or 80
    receipt_footer_note VARCHAR(255),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    suspended_at TIMESTAMP,
    suspension_reason TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- 3. SHOP SUBSCRIPTIONS & BILLING HISTORY
CREATE TABLE IF NOT EXISTS shop_subscriptions (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    plan_id BIGINT NOT NULL REFERENCES subscription_plans(id),
    billing_cycle VARCHAR(20) NOT NULL,             -- 'trial', 'monthly', 'annual'
    status VARCHAR(30) NOT NULL,                    -- 'trialing', 'active', 'grace_period', 'expired_readonly', 'suspended'
    starts_at TIMESTAMP NOT NULL,
    expires_at TIMESTAMP NOT NULL,
    grace_ends_at TIMESTAMP NOT NULL,
    currency_code VARCHAR(8) NOT NULL DEFAULT 'OMR',
    amount_paid NUMERIC(14, 3) NOT NULL DEFAULT 0,
    payment_method VARCHAR(40),
    payment_reference VARCHAR(120),
    whatsapp_used INTEGER NOT NULL DEFAULT 0,
    sms_used INTEGER NOT NULL DEFAULT 0,
    activated_by_user_id BIGINT,
    notes TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_shop_subscriptions_shop_status ON shop_subscriptions(shop_id, status);
CREATE INDEX IF NOT EXISTS idx_shop_subscriptions_expires_at ON shop_subscriptions(expires_at);

-- 4. USERS (Shop Owners, Managers, Cashiers, Laundry Staff & JB Platform Admins)
CREATE TABLE IF NOT EXISTS users (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT REFERENCES shops(id) ON DELETE CASCADE, -- NULL only for JB Platform Super Admins
    is_platform_admin BOOLEAN NOT NULL DEFAULT FALSE,
    name VARCHAR(140) NOT NULL,
    mobile VARCHAR(30) NOT NULL,
    email VARCHAR(160),
    password VARCHAR(255) NOT NULL,
    role VARCHAR(30) NOT NULL DEFAULT 'cashier',    -- 'platform_admin', 'owner', 'manager', 'cashier', 'staff'
    locale VARCHAR(8) NOT NULL DEFAULT 'en',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    password_reset_otp VARCHAR(12),
    password_reset_expires_at TIMESTAMP,
    last_login_at TIMESTAMP,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, mobile)
);
CREATE INDEX IF NOT EXISTS idx_users_mobile ON users(mobile);

-- 5. CUSTOMERS (Strict Tenant Isolation via shop_id)
CREATE TABLE IF NOT EXISTS customers (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    client_uuid VARCHAR(36) NOT NULL,
    name VARCHAR(150) NOT NULL,
    mobile VARCHAR(30) NOT NULL,
    alt_mobile VARCHAR(30),
    address TEXT,
    whatsapp_opt_in BOOLEAN NOT NULL DEFAULT TRUE,
    sms_opt_in BOOLEAN NOT NULL DEFAULT TRUE,
    credit_balance NUMERIC(14, 3) NOT NULL DEFAULT 0,
    registered_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, client_uuid),
    UNIQUE (shop_id, mobile)
);
CREATE INDEX IF NOT EXISTS idx_customers_shop_mobile ON customers(shop_id, mobile);
CREATE INDEX IF NOT EXISTS idx_customers_shop_name ON customers(shop_id, name);

-- 6. CONFIGURABLE GARMENTS, SERVICES & PRICE MATRIX (Module 04)
CREATE TABLE IF NOT EXISTS garment_items (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    name_en VARCHAR(100) NOT NULL,
    name_ar VARCHAR(100),
    icon_key VARCHAR(40) NOT NULL DEFAULT 'shirt',
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS service_types (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    name_en VARCHAR(100) NOT NULL,
    name_ar VARCHAR(100),
    pricing_unit VARCHAR(20) NOT NULL DEFAULT 'per_piece', -- 'per_piece' or 'per_kg'
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS garment_prices (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    garment_item_id BIGINT NOT NULL REFERENCES garment_items(id) ON DELETE CASCADE,
    service_type_id BIGINT NOT NULL REFERENCES service_types(id) ON DELETE CASCADE,
    pricing_unit VARCHAR(20) NOT NULL DEFAULT 'per_piece', -- 'per_piece' or 'per_kg'
    rate NUMERIC(14, 3) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, garment_item_id, service_type_id)
);

-- 7. CONFIGURABLE ORDER WORKFLOW STAGES (Module 05)
CREATE TABLE IF NOT EXISTS workflow_stages (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    code VARCHAR(40) NOT NULL,                      -- received, processing, washing, ironing, ready, delivered
    name_en VARCHAR(80) NOT NULL,
    name_ar VARCHAR(80),
    color_hex VARCHAR(10) NOT NULL DEFAULT '#2563EB',
    sequence_order SMALLINT NOT NULL,
    triggers_notification VARCHAR(40),              -- NULL, 'order_received', 'order_ready'
    is_terminal BOOLEAN NOT NULL DEFAULT FALSE,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, code)
);

-- 8. LAUNDRY ORDERS & ORDER LINE ITEMS (Modules 04, 05, 08, 10)
CREATE TABLE IF NOT EXISTS laundry_orders (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    client_uuid VARCHAR(36) NOT NULL,               -- Offline sync idempotency key
    order_number VARCHAR(40) NOT NULL,              -- e.g. JB-1001 or JB-OFF-8F2A (mapped cleanly)
    local_offline_number VARCHAR(40),               -- Preserves printed offline receipt number for search/QR!
    invoice_number VARCHAR(50) NOT NULL,
    qr_code_value VARCHAR(120) NOT NULL,
    customer_id BIGINT REFERENCES customers(id) ON DELETE SET NULL, -- NULL allowed for Walk-in Customers!
    walk_in_name VARCHAR(150),
    walk_in_mobile VARCHAR(30),
    total_garments INTEGER NOT NULL DEFAULT 0,
    total_weight_kg NUMERIC(10, 3) NOT NULL DEFAULT 0,
    subtotal NUMERIC(14, 3) NOT NULL DEFAULT 0,
    discount_type VARCHAR(16) NOT NULL DEFAULT 'fixed', -- 'fixed' or 'percentage'
    discount_value NUMERIC(14, 3) NOT NULL DEFAULT 0,
    discount_amount NUMERIC(14, 3) NOT NULL DEFAULT 0,
    vat_rate NUMERIC(6, 3) NOT NULL DEFAULT 0,
    vat_amount NUMERIC(14, 3) NOT NULL DEFAULT 0,
    total_amount NUMERIC(14, 3) NOT NULL DEFAULT 0,
    amount_paid NUMERIC(14, 3) NOT NULL DEFAULT 0,
    balance_due NUMERIC(14, 3) NOT NULL DEFAULT 0,
    payment_status VARCHAR(20) NOT NULL DEFAULT 'unpaid', -- 'unpaid', 'partial', 'paid', 'refunded'
    current_stage_code VARCHAR(40) NOT NULL DEFAULT 'received',
    expected_collection_at TIMESTAMP,
    delivered_at TIMESTAMP,
    special_instructions TEXT,
    created_offline BOOLEAN NOT NULL DEFAULT FALSE,
    ordered_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, client_uuid),
    UNIQUE (shop_id, order_number)
);
CREATE INDEX IF NOT EXISTS idx_orders_shop_stage ON laundry_orders(shop_id, current_stage_code);
CREATE INDEX IF NOT EXISTS idx_orders_shop_ordered_at ON laundry_orders(shop_id, ordered_at);
CREATE INDEX IF NOT EXISTS idx_orders_shop_qr ON laundry_orders(shop_id, qr_code_value);

CREATE TABLE IF NOT EXISTS laundry_order_items (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    order_id BIGINT NOT NULL REFERENCES laundry_orders(id) ON DELETE CASCADE,
    garment_item_id BIGINT REFERENCES garment_items(id) ON DELETE SET NULL,
    service_type_id BIGINT REFERENCES service_types(id) ON DELETE SET NULL,
    garment_name VARCHAR(100) NOT NULL,
    service_name VARCHAR(100) NOT NULL,
    pricing_unit VARCHAR(20) NOT NULL DEFAULT 'per_piece',
    quantity NUMERIC(10, 3) NOT NULL,               -- piece count or kg weight
    unit_rate NUMERIC(14, 3) NOT NULL,
    line_total NUMERIC(14, 3) NOT NULL,
    notes VARCHAR(255),
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS order_status_histories (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    order_id BIGINT NOT NULL REFERENCES laundry_orders(id) ON DELETE CASCADE,
    client_uuid VARCHAR(36),
    from_stage_code VARCHAR(40),
    to_stage_code VARCHAR(40) NOT NULL,
    changed_by_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    changed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    notes VARCHAR(255)
);

-- 9. PAYMENTS & REFUNDS (Module 07)
CREATE TABLE IF NOT EXISTS payments (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    order_id BIGINT NOT NULL REFERENCES laundry_orders(id) ON DELETE CASCADE,
    customer_id BIGINT REFERENCES customers(id) ON DELETE SET NULL,
    client_uuid VARCHAR(36) NOT NULL,
    transaction_type VARCHAR(20) NOT NULL DEFAULT 'payment', -- 'payment', 'refund', 'credit_applied'
    payment_method VARCHAR(30) NOT NULL DEFAULT 'cash',      -- 'cash', 'card', 'bank_transfer', 'ewallet', 'other'
    amount NUMERIC(14, 3) NOT NULL,
    reference_number VARCHAR(100),
    notes VARCHAR(255),
    paid_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    recorded_by_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, client_uuid)
);
CREATE INDEX IF NOT EXISTS idx_payments_shop_paid_at ON payments(shop_id, paid_at);

-- 10. WHATSAPP CLOUD API & PLUGGABLE SMS CREDENTIALS, TEMPLATES & DELIVERY LOGS (Module 06)
CREATE TABLE IF NOT EXISTS shop_messaging_credentials (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL UNIQUE REFERENCES shops(id) ON DELETE CASCADE,
    whatsapp_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    whatsapp_business_account_id VARCHAR(80),
    whatsapp_phone_number_id VARCHAR(80),
    whatsapp_display_phone VARCHAR(30),
    whatsapp_access_token_encrypted TEXT,           -- Encrypted via Laravel Crypt (AES-256-CBC)
    whatsapp_webhook_verify_token VARCHAR(120),
    sms_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    sms_fallback_on_whatsapp_fail BOOLEAN NOT NULL DEFAULT TRUE,
    sms_driver VARCHAR(30) NOT NULL DEFAULT 'semaphore', -- 'semaphore', 'twilio', 'generic_http'
    sms_sender_id VARCHAR(30),
    sms_api_key_encrypted TEXT,                     -- Encrypted via Laravel Crypt
    sms_api_secret_encrypted TEXT,
    sms_custom_endpoint VARCHAR(255),
    auto_send_order_received BOOLEAN NOT NULL DEFAULT TRUE,
    auto_send_order_ready BOOLEAN NOT NULL DEFAULT TRUE,
    auto_send_payment_reminder BOOLEAN NOT NULL DEFAULT FALSE,
    connection_status VARCHAR(30) NOT NULL DEFAULT 'disconnected',
    last_verified_at TIMESTAMP,
    last_error_message TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS message_templates (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    event_type VARCHAR(40) NOT NULL,                -- 'order_received', 'order_ready', 'payment_reminder'
    locale VARCHAR(8) NOT NULL DEFAULT 'en',        -- 'en', 'ar'
    channel VARCHAR(20) NOT NULL DEFAULT 'whatsapp',-- 'whatsapp', 'sms'
    meta_template_name VARCHAR(120),
    meta_approval_status VARCHAR(30) NOT NULL DEFAULT 'approved',
    body_text TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, event_type, locale, channel)
);

CREATE TABLE IF NOT EXISTS notification_logs (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    order_id BIGINT REFERENCES laundry_orders(id) ON DELETE SET NULL,
    customer_id BIGINT REFERENCES customers(id) ON DELETE SET NULL,
    channel VARCHAR(20) NOT NULL,                   -- 'whatsapp', 'sms'
    event_type VARCHAR(40) NOT NULL,                -- 'order_received', 'order_ready', 'payment_reminder'
    recipient_mobile VARCHAR(30) NOT NULL,
    rendered_message TEXT NOT NULL,
    external_message_id VARCHAR(140),               -- e.g. wamid.HBgM...
    -- Crucial Module 06 distinction: 'queued' -> 'submitted' (accepted by API) -> 'delivered' (handset webhook) -> 'read' | 'failed'
    delivery_status VARCHAR(24) NOT NULL DEFAULT 'queued',
    triggered_manually BOOLEAN NOT NULL DEFAULT FALSE,
    retry_count SMALLINT NOT NULL DEFAULT 0,
    submitted_at TIMESTAMP,
    delivered_at TIMESTAMP,
    read_at TIMESTAMP,
    failed_at TIMESTAMP,
    provider_error_code VARCHAR(50),
    provider_error_message TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_notifications_external_id ON notification_logs(external_message_id);
CREATE INDEX IF NOT EXISTS idx_notifications_shop_status ON notification_logs(shop_id, delivery_status);

-- 11. OFFLINE SYNC QUEUE RECEIPT LOG, AUDIT LOGS & SUPPORT TICKETS (Modules 06, 08, 10 & Admin)
CREATE TABLE IF NOT EXISTS sync_operations (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    device_id VARCHAR(80) NOT NULL,
    operation_uuid VARCHAR(36) NOT NULL,
    entity_type VARCHAR(40) NOT NULL,               -- 'customer', 'order', 'status_update', 'payment'
    entity_client_uuid VARCHAR(36) NOT NULL,
    action VARCHAR(30) NOT NULL,
    client_timestamp TIMESTAMP NOT NULL,
    status VARCHAR(24) NOT NULL DEFAULT 'applied',  -- 'applied', 'duplicate_ignored', 'conflict_resolved', 'rejected'
    resolution_note TEXT,
    processed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (shop_id, operation_uuid)
);

CREATE TABLE IF NOT EXISTS support_tickets (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    created_by_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    subject VARCHAR(180) NOT NULL,
    category VARCHAR(40) NOT NULL DEFAULT 'general', -- 'whatsapp', 'billing', 'printer', 'subscription', 'general'
    priority VARCHAR(20) NOT NULL DEFAULT 'normal',
    status VARCHAR(24) NOT NULL DEFAULT 'open',
    description TEXT NOT NULL,
    -- Privacy rule (Section 6): Platform Admins can only inspect shop transaction details when authorized for support
    allow_admin_transaction_inspection BOOLEAN NOT NULL DEFAULT FALSE,
    inspection_expires_at TIMESTAMP,
    resolved_at TIMESTAMP,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS audit_logs (
    id BIGSERIAL PRIMARY KEY,
    shop_id BIGINT REFERENCES shops(id) ON DELETE CASCADE,
    actor_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
    actor_role VARCHAR(30),
    action VARCHAR(80) NOT NULL,
    entity_type VARCHAR(50),
    entity_id VARCHAR(60),
    ip_address VARCHAR(45),
    metadata_json TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_audit_logs_shop_created ON audit_logs(shop_id, created_at);
