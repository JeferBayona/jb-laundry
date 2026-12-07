<?php

return [
    'whatsapp' => [
        'graph_url' => env('WHATSAPP_GRAPH_URL', 'https://graph.facebook.com'),
        'graph_version' => env('WHATSAPP_GRAPH_VERSION', 'v21.0'),
        'platform_verify_token' => env('WHATSAPP_PLATFORM_WEBHOOK_VERIFY_TOKEN', 'jb_laundry_meta_verify_token'),
        'timeout_seconds' => 15,
        'max_retries' => 3,
    ],

    'sms' => [
        'default_driver' => env('SMS_DEFAULT_DRIVER', 'semaphore'),
        'drivers' => [
            'semaphore' => [
                'endpoint' => env('SMS_SEMAPHORE_ENDPOINT', 'https://api.semaphore.co/api/v4/messages'),
            ],
            'twilio' => [
                'endpoint' => env('SMS_TWILIO_ENDPOINT', 'https://api.twilio.com/2010-04-01'),
            ],
            'generic_http' => [
                'timeout_seconds' => 15,
            ],
        ],
    ],

    'default_templates' => [
        'order_received' => [
            'en' => "Dear Customer,\n\nYour laundry order has been received successfully.\n\nOrder No: {{order_number}}\nExpected Ready: {{expected_date}}\nTotal: {{total_formatted}}\n\nThank you for choosing {{shop_name}}.",
            'ar' => "عميلنا العزيز،\n\nتم استلام طلب الغسيل الخاص بك بنجاح.\n\nرقم الطلب: {{order_number}}\nموعد التسليم المتوقع: {{expected_date}}\nالإجمالي: {{total_formatted}}\n\nشكراً لاختياركم {{shop_name}}.",
            'meta_template_name' => 'jb_order_received_v1',
        ],
        'order_ready' => [
            'en' => "Dear Customer,\n\nYour laundry order {{order_number}} is ready for collection at {{shop_name}}.\nBalance Due: {{balance_formatted}}\n\nThank you.",
            'ar' => "عميلنا العزيز،\n\nطلب الغسيل رقم {{order_number}} جاهز للاستلام من {{shop_name}}.\nالمبلغ المتبقي: {{balance_formatted}}\n\nشكراً لكم.",
            'meta_template_name' => 'jb_order_ready_v1',
        ],
        'payment_reminder' => [
            'en' => "Dear Customer,\n\nThis is a reminder regarding your pending laundry payment of {{balance_formatted}}.\n\nOrder No: {{order_number}}\n\nPlease contact {{shop_name}} for details.",
            'ar' => "عميلنا العزيز،\n\nهذا تذكير بخصوص دفعة الغسيل المستحقة بقيمة {{balance_formatted}}.\n\nرقم الطلب: {{order_number}}\n\nيرجى التواصل مع {{shop_name}} للتفاصيل.",
            'meta_template_name' => 'jb_payment_reminder_v1',
        ],
    ],
];
