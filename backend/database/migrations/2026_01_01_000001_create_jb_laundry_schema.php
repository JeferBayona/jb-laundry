<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('subscription_plans', function (Blueprint $table): void {
            $table->id();
            $table->string('code', 40)->unique();
            $table->string('name', 100);
            $table->text('description')->nullable();
            $table->decimal('monthly_price_omr', 14, 3)->default(0);
            $table->decimal('annual_price_omr', 14, 3)->default(0);
            $table->decimal('monthly_price_php', 14, 3)->default(0);
            $table->decimal('annual_price_php', 14, 3)->default(0);
            $table->decimal('monthly_price_usd', 14, 3)->default(0);
            $table->decimal('annual_price_usd', 14, 3)->default(0);
            $table->integer('max_employees')->default(2);
            $table->integer('monthly_whatsapp_quota')->default(250);
            $table->integer('monthly_sms_quota')->default(100);
            $table->boolean('has_offline_mode')->default(true);
            $table->boolean('has_advanced_reports')->default(false);
            $table->boolean('has_priority_support')->default(false);
            $table->boolean('is_active')->default(true);
            $table->timestamps();
        });

        Schema::create('shops', function (Blueprint $table): void {
            $table->id();
            $table->uuid('uuid')->unique();
            $table->foreignId('parent_shop_id')->nullable()->constrained('shops')->nullOnDelete();
            $table->string('name', 160);
            $table->string('order_prefix', 12)->default('JB');
            $table->unsignedBigInteger('next_order_sequence')->default(1001);
            $table->string('owner_name', 140);
            $table->string('phone', 30)->unique();
            $table->string('email', 160)->nullable();
            $table->text('address')->nullable();
            $table->string('currency_code', 8)->default('PHP');
            $table->unsignedTinyInteger('currency_decimals')->default(2);
            $table->boolean('vat_enabled')->default(true);
            $table->decimal('vat_rate', 6, 3)->default(12.000);
            $table->string('vat_registration_number', 64)->nullable();
            $table->string('default_locale', 8)->default('en');
            $table->unsignedSmallInteger('receipt_width_mm')->default(58);
            $table->string('receipt_footer_note', 255)->nullable();
            $table->boolean('is_active')->default(true);
            $table->timestamp('suspended_at')->nullable();
            $table->text('suspension_reason')->nullable();
            $table->timestamps();
        });

        Schema::create('shop_subscriptions', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->foreignId('plan_id')->constrained('subscription_plans');
            $table->string('billing_cycle', 20);
            $table->string('status', 30);
            $table->timestamp('starts_at');
            $table->timestamp('expires_at');
            $table->timestamp('grace_ends_at');
            $table->string('currency_code', 8)->default('OMR');
            $table->decimal('amount_paid', 14, 3)->default(0);
            $table->string('payment_method', 40)->nullable();
            $table->string('payment_reference', 120)->nullable();
            $table->integer('whatsapp_used')->default(0);
            $table->integer('sms_used')->default(0);
            $table->unsignedBigInteger('activated_by_user_id')->nullable();
            $table->text('notes')->nullable();
            $table->timestamps();
            $table->index(['shop_id', 'status']);
            $table->index('expires_at');
        });

        Schema::create('users', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->nullable()->constrained('shops')->cascadeOnDelete();
            $table->boolean('is_platform_admin')->default(false);
            $table->string('name', 140);
            $table->string('mobile', 30);
            $table->string('email', 160)->nullable();
            $table->string('password');
            $table->string('role', 30)->default('cashier');
            $table->string('locale', 8)->default('en');
            $table->boolean('is_active')->default(true);
            $table->string('password_reset_otp', 12)->nullable();
            $table->timestamp('password_reset_expires_at')->nullable();
            $table->timestamp('last_login_at')->nullable();
            $table->timestamps();
            $table->unique(['shop_id', 'mobile']);
        });

        Schema::create('personal_access_tokens', function (Blueprint $table): void {
            $table->id();
            $table->morphs('tokenable');
            $table->string('name');
            $table->string('token', 64)->unique();
            $table->text('abilities')->nullable();
            $table->timestamp('last_used_at')->nullable();
            $table->timestamp('expires_at')->nullable();
            $table->timestamps();
        });

        Schema::create('customers', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->string('client_uuid', 36);
            $table->string('name', 150);
            $table->string('mobile', 30);
            $table->string('alt_mobile', 30)->nullable();
            $table->text('address')->nullable();
            $table->boolean('whatsapp_opt_in')->default(true);
            $table->boolean('sms_opt_in')->default(true);
            $table->decimal('credit_balance', 14, 3)->default(0);
            $table->timestamp('registered_at')->useCurrent();
            $table->timestamps();
            $table->unique(['shop_id', 'client_uuid']);
            $table->unique(['shop_id', 'mobile']);
        });

        Schema::create('garment_items', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->string('name_en', 100);
            $table->string('name_ar', 100)->nullable();
            $table->string('icon_key', 40)->default('shirt');
            $table->integer('sort_order')->default(0);
            $table->boolean('is_active')->default(true);
            $table->timestamps();
        });

        Schema::create('service_types', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->string('name_en', 100);
            $table->string('name_ar', 100)->nullable();
            $table->string('pricing_unit', 20)->default('per_piece');
            $table->integer('sort_order')->default(0);
            $table->boolean('is_active')->default(true);
            $table->timestamps();
        });

        Schema::create('garment_prices', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->foreignId('garment_item_id')->constrained('garment_items')->cascadeOnDelete();
            $table->foreignId('service_type_id')->constrained('service_types')->cascadeOnDelete();
            $table->string('pricing_unit', 20)->default('per_piece');
            $table->decimal('rate', 14, 3);
            $table->boolean('is_active')->default(true);
            $table->timestamps();
            $table->unique(['shop_id', 'garment_item_id', 'service_type_id']);
        });

        Schema::create('workflow_stages', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->string('code', 40);
            $table->string('name_en', 80);
            $table->string('name_ar', 80)->nullable();
            $table->string('color_hex', 10)->default('#2563EB');
            $table->unsignedSmallInteger('sequence_order');
            $table->string('triggers_notification', 40)->nullable();
            $table->boolean('is_terminal')->default(false);
            $table->boolean('is_active')->default(true);
            $table->timestamps();
            $table->unique(['shop_id', 'code']);
        });

        Schema::create('laundry_orders', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->string('client_uuid', 36);
            $table->string('order_number', 40);
            $table->string('local_offline_number', 40)->nullable();
            $table->string('invoice_number', 50);
            $table->string('qr_code_value', 120);
            $table->foreignId('customer_id')->nullable()->constrained('customers')->nullOnDelete();
            $table->string('walk_in_name', 150)->nullable();
            $table->string('walk_in_mobile', 30)->nullable();
            $table->integer('total_garments')->default(0);
            $table->decimal('total_weight_kg', 10, 3)->default(0);
            $table->decimal('subtotal', 14, 3)->default(0);
            $table->string('discount_type', 16)->default('fixed');
            $table->decimal('discount_value', 14, 3)->default(0);
            $table->decimal('discount_amount', 14, 3)->default(0);
            $table->decimal('vat_rate', 6, 3)->default(0);
            $table->decimal('vat_amount', 14, 3)->default(0);
            $table->decimal('total_amount', 14, 3)->default(0);
            $table->decimal('amount_paid', 14, 3)->default(0);
            $table->decimal('balance_due', 14, 3)->default(0);
            $table->string('payment_status', 20)->default('unpaid');
            $table->string('current_stage_code', 40)->default('received');
            $table->timestamp('expected_collection_at')->nullable();
            $table->timestamp('delivered_at')->nullable();
            $table->text('special_instructions')->nullable();
            $table->boolean('created_offline')->default(false);
            $table->timestamp('ordered_at')->useCurrent();
            $table->foreignId('created_by_user_id')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamps();
            $table->unique(['shop_id', 'client_uuid']);
            $table->unique(['shop_id', 'order_number']);
            $table->index(['shop_id', 'current_stage_code']);
            $table->index(['shop_id', 'ordered_at']);
        });

        Schema::create('laundry_order_items', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->foreignId('order_id')->constrained('laundry_orders')->cascadeOnDelete();
            $table->foreignId('garment_item_id')->nullable()->constrained('garment_items')->nullOnDelete();
            $table->foreignId('service_type_id')->nullable()->constrained('service_types')->nullOnDelete();
            $table->string('garment_name', 100);
            $table->string('service_name', 100);
            $table->string('pricing_unit', 20)->default('per_piece');
            $table->decimal('quantity', 10, 3);
            $table->decimal('unit_rate', 14, 3);
            $table->decimal('line_total', 14, 3);
            $table->string('notes', 255)->nullable();
            $table->timestamp('created_at')->useCurrent();
        });

        Schema::create('order_status_histories', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->foreignId('order_id')->constrained('laundry_orders')->cascadeOnDelete();
            $table->string('client_uuid', 36)->nullable();
            $table->string('from_stage_code', 40)->nullable();
            $table->string('to_stage_code', 40);
            $table->foreignId('changed_by_user_id')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('changed_at')->useCurrent();
            $table->string('notes', 255)->nullable();
        });

        Schema::create('payments', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->foreignId('order_id')->constrained('laundry_orders')->cascadeOnDelete();
            $table->foreignId('customer_id')->nullable()->constrained('customers')->nullOnDelete();
            $table->string('client_uuid', 36);
            $table->string('transaction_type', 20)->default('payment');
            $table->string('payment_method', 30)->default('cash');
            $table->decimal('amount', 14, 3);
            $table->string('reference_number', 100)->nullable();
            $table->string('notes', 255)->nullable();
            $table->timestamp('paid_at')->useCurrent();
            $table->foreignId('recorded_by_user_id')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('created_at')->useCurrent();
            $table->unique(['shop_id', 'client_uuid']);
        });

        Schema::create('shop_messaging_credentials', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->unique()->constrained('shops')->cascadeOnDelete();
            $table->boolean('whatsapp_enabled')->default(false);
            $table->string('whatsapp_business_account_id', 80)->nullable();
            $table->string('whatsapp_phone_number_id', 80)->nullable();
            $table->string('whatsapp_display_phone', 30)->nullable();
            $table->text('whatsapp_access_token_encrypted')->nullable();
            $table->string('whatsapp_webhook_verify_token', 120)->nullable();
            $table->boolean('sms_enabled')->default(false);
            $table->boolean('sms_fallback_on_whatsapp_fail')->default(true);
            $table->string('sms_driver', 30)->default('semaphore');
            $table->string('sms_sender_id', 30)->nullable();
            $table->text('sms_api_key_encrypted')->nullable();
            $table->text('sms_api_secret_encrypted')->nullable();
            $table->string('sms_custom_endpoint', 255)->nullable();
            $table->boolean('auto_send_order_received')->default(true);
            $table->boolean('auto_send_order_ready')->default(true);
            $table->boolean('auto_send_payment_reminder')->default(false);
            $table->string('connection_status', 30)->default('disconnected');
            $table->timestamp('last_verified_at')->nullable();
            $table->text('last_error_message')->nullable();
            $table->timestamps();
        });

        Schema::create('message_templates', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->string('event_type', 40);
            $table->string('locale', 8)->default('en');
            $table->string('channel', 20)->default('whatsapp');
            $table->string('meta_template_name', 120)->nullable();
            $table->string('meta_approval_status', 30)->default('approved');
            $table->text('body_text');
            $table->boolean('is_active')->default(true);
            $table->timestamps();
            $table->unique(['shop_id', 'event_type', 'locale', 'channel']);
        });

        Schema::create('notification_logs', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->foreignId('order_id')->nullable()->constrained('laundry_orders')->nullOnDelete();
            $table->foreignId('customer_id')->nullable()->constrained('customers')->nullOnDelete();
            $table->string('channel', 20);
            $table->string('event_type', 40);
            $table->string('recipient_mobile', 30);
            $table->text('rendered_message');
            $table->string('external_message_id', 140)->nullable()->index();
            $table->string('delivery_status', 24)->default('queued');
            $table->boolean('triggered_manually')->default(false);
            $table->unsignedSmallInteger('retry_count')->default(0);
            $table->timestamp('submitted_at')->nullable();
            $table->timestamp('delivered_at')->nullable();
            $table->timestamp('read_at')->nullable();
            $table->timestamp('failed_at')->nullable();
            $table->string('provider_error_code', 50)->nullable();
            $table->text('provider_error_message')->nullable();
            $table->timestamps();
            $table->index(['shop_id', 'delivery_status']);
        });

        Schema::create('sync_operations', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->string('device_id', 80);
            $table->string('operation_uuid', 36);
            $table->string('entity_type', 40);
            $table->string('entity_client_uuid', 36);
            $table->string('action', 30);
            $table->timestamp('client_timestamp');
            $table->string('status', 24)->default('applied');
            $table->text('resolution_note')->nullable();
            $table->timestamp('processed_at')->useCurrent();
            $table->unique(['shop_id', 'operation_uuid']);
        });

        Schema::create('support_tickets', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->constrained('shops')->cascadeOnDelete();
            $table->foreignId('created_by_user_id')->nullable()->constrained('users')->nullOnDelete();
            $table->string('subject', 180);
            $table->string('category', 40)->default('general');
            $table->string('priority', 20)->default('normal');
            $table->string('status', 24)->default('open');
            $table->text('description');
            $table->boolean('allow_admin_transaction_inspection')->default(false);
            $table->timestamp('inspection_expires_at')->nullable();
            $table->timestamp('resolved_at')->nullable();
            $table->timestamps();
        });

        Schema::create('audit_logs', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('shop_id')->nullable()->constrained('shops')->cascadeOnDelete();
            $table->foreignId('actor_user_id')->nullable()->constrained('users')->nullOnDelete();
            $table->string('actor_role', 30)->nullable();
            $table->string('action', 80);
            $table->string('entity_type', 50)->nullable();
            $table->string('entity_id', 60)->nullable();
            $table->string('ip_address', 45)->nullable();
            $table->text('metadata_json')->nullable();
            $table->timestamp('created_at')->useCurrent();
            $table->index(['shop_id', 'created_at']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('audit_logs');
        Schema::dropIfExists('support_tickets');
        Schema::dropIfExists('sync_operations');
        Schema::dropIfExists('notification_logs');
        Schema::dropIfExists('message_templates');
        Schema::dropIfExists('shop_messaging_credentials');
        Schema::dropIfExists('payments');
        Schema::dropIfExists('order_status_histories');
        Schema::dropIfExists('laundry_order_items');
        Schema::dropIfExists('laundry_orders');
        Schema::dropIfExists('workflow_stages');
        Schema::dropIfExists('garment_prices');
        Schema::dropIfExists('service_types');
        Schema::dropIfExists('garment_items');
        Schema::dropIfExists('customers');
        Schema::dropIfExists('personal_access_tokens');
        Schema::dropIfExists('users');
        Schema::dropIfExists('shop_subscriptions');
        Schema::dropIfExists('shops');
        Schema::dropIfExists('subscription_plans');
    }
};
