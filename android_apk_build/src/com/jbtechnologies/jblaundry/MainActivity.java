package com.jbtechnologies.jblaundry;

import android.app.Activity;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;
import android.graphics.Color;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkInfo;
import android.net.NetworkRequest;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.print.PrintAttributes;
import android.print.PrintDocumentAdapter;
import android.print.PrintManager;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Toast;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Iterator;

public class MainActivity extends Activity {
    private static final String CLOUD_ORIGIN = "https://jb-laundry-cloud.onrender.com";
    private WebView webView;
    private LocalSqliteStore sqliteStore;
    private ConnectivityManager.NetworkCallback networkCallback;
    private volatile boolean pageLoaded = false;
    private volatile String pendingNativeReleaseJson = null;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        sqliteStore = new LocalSqliteStore(this);

        Window window = getWindow();
        window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
        window.clearFlags(WindowManager.LayoutParams.FLAG_TRANSLUCENT_STATUS);
        window.setStatusBarColor(Color.parseColor("#0369A1"));
        window.setNavigationBarColor(Color.parseColor("#FFFFFF"));

        webView = new WebView(this);
        setContentView(webView);

        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        settings.setAllowFileAccess(true);
        settings.setAllowContentAccess(true);
        settings.setAllowFileAccessFromFileURLs(true);
        settings.setAllowUniversalAccessFromFileURLs(true);
        settings.setUseWideViewPort(true);
        settings.setLoadWithOverviewMode(true);
        settings.setSupportZoom(false);
        settings.setBuiltInZoomControls(false);
        settings.setDisplayZoomControls(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);

        webView.clearCache(true);
        webView.setBackgroundColor(Color.parseColor("#F8FAFC"));
        webView.setOverScrollMode(View.OVER_SCROLL_NEVER);
        webView.addJavascriptInterface(new JbNativeBridge(), "JBAndroid");

        webView.setWebViewClient(new WebViewClient() {
            @Override
            public void onPageFinished(WebView view, String url) {
                super.onPageFinished(view, url);
                pageLoaded = true;
                if (pendingNativeReleaseJson != null) {
                    deliverNativeReleaseToJs(pendingNativeReleaseJson);
                }
                triggerNativeOtaCheck();
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, String url) {
                if (url != null && (url.startsWith("https://wa.me/") || url.startsWith("whatsapp://") || url.startsWith("tel:") || url.startsWith("sms:") || url.startsWith("smsto:") || url.contains("/download-apk") || url.endsWith(".apk"))) {
                    try {
                        Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(url));
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(intent);
                    } catch (Exception e) {
                        Toast.makeText(MainActivity.this, "Unable to open external app or browser.", Toast.LENGTH_SHORT).show();
                    }
                    return true;
                }
                return false;
            }
        });

        webView.setWebChromeClient(new WebChromeClient());
        webView.loadUrl("file:///android_asset/jblaundry.html");

        registerRealtimeNetworkListener();
    }

    @Override
    protected void onResume() {
        super.onResume();
        triggerNativeOtaCheck();
        notifyJsNetworkOnline();
    }

    private void registerRealtimeNetworkListener() {
        try {
            ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return;
            networkCallback = new ConnectivityManager.NetworkCallback() {
                @Override
                public void onAvailable(Network network) {
                    triggerNativeOtaCheck();
                    notifyJsNetworkOnline();
                }
            };
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                cm.registerDefaultNetworkCallback(networkCallback);
            } else {
                NetworkRequest req = new NetworkRequest.Builder()
                        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                        .build();
                cm.registerNetworkCallback(req, networkCallback);
            }
        } catch (Exception ignored) {
        }
    }

    private void notifyJsNetworkOnline() {
        if (!pageLoaded || webView == null) return;
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (webView != null) {
                    webView.evaluateJavascript("window.__onNativeNetworkOnline && window.__onNativeNetworkOnline()", null);
                }
            }
        });
    }

    private void deliverNativeReleaseToJs(final String releaseJson) {
        if (!pageLoaded || webView == null || releaseJson == null) return;
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (webView != null) {
                    String quoted = JSONObject.quote(releaseJson);
                    webView.evaluateJavascript("window.__onNativeUpdateJson && window.__onNativeUpdateJson(" + quoted + ")", null);
                }
            }
        });
    }

    private void triggerNativeOtaCheck() {
        new Thread(new Runnable() {
            @Override
            public void run() {
                HttpURLConnection conn = null;
                try {
                    URL url = new URL(CLOUD_ORIGIN + "/api/v1/app-version?t=" + System.currentTimeMillis());
                    conn = (HttpURLConnection) url.openConnection();
                    conn.setRequestMethod("GET");
                    conn.setConnectTimeout(20000);
                    conn.setReadTimeout(25000);
                    conn.setUseCaches(false);
                    conn.setRequestProperty("Accept", "application/json");
                    conn.setRequestProperty("Cache-Control", "no-cache");
                    int code = conn.getResponseCode();
                    if (code >= 200 && code < 300) {
                        String body = readStream(conn.getInputStream());
                        pendingNativeReleaseJson = body;
                        deliverNativeReleaseToJs(body);
                    }
                } catch (Exception ignored) {
                } finally {
                    if (conn != null) conn.disconnect();
                }
            }
        }).start();
    }

    private static String readStream(InputStream is) throws Exception {
        if (is == null) return "";
        ByteArrayOutputStream baos = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int n;
        while ((n = is.read(buf)) != -1) {
            baos.write(buf, 0, n);
        }
        return new String(baos.toByteArray(), StandardCharsets.UTF_8);
    }

    public class JbNativeBridge {
        @JavascriptInterface
        public void saveState(String storeKey, String jsonPayload) {
            sqliteStore.put(storeKey, jsonPayload);
        }

        @JavascriptInterface
        public String loadState(String storeKey) {
            return sqliteStore.get(storeKey);
        }

        @JavascriptInterface
        public int getInstalledVersionCode() {
            try {
                PackageInfo pInfo = getPackageManager().getPackageInfo(getPackageName(), 0);
                return pInfo.versionCode;
            } catch (Exception e) {
                return 1;
            }
        }

        @JavascriptInterface
        public String getInstalledVersionName() {
            try {
                PackageInfo pInfo = getPackageManager().getPackageInfo(getPackageName(), 0);
                return pInfo.versionName != null ? pInfo.versionName : "1.0.0";
            } catch (Exception e) {
                return "1.0.0";
            }
        }

        @JavascriptInterface
        public boolean isNetworkConnected() {
            try {
                ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
                if (cm == null) return false;
                NetworkInfo info = cm.getActiveNetworkInfo();
                return info != null && info.isConnected();
            } catch (Exception e) {
                return true;
            }
        }

        @JavascriptInterface
        public void httpRequestAsync(final String reqId, final String method, final String urlStr, final String headersJson, final String bodyStr) {
            new Thread(new Runnable() {
                @Override
                public void run() {
                    int status = 0;
                    String respBody = "";
                    String errMsg = "";
                    HttpURLConnection conn = null;
                    try {
                        URL url = new URL(urlStr);
                        conn = (HttpURLConnection) url.openConnection();
                        conn.setRequestMethod(method == null || method.isEmpty() ? "GET" : method);
                        conn.setConnectTimeout(20000);
                        conn.setReadTimeout(25000);
                        conn.setUseCaches(false);
                        conn.setRequestProperty("Cache-Control", "no-cache");

                        if (headersJson != null && !headersJson.isEmpty()) {
                            JSONObject hdrs = new JSONObject(headersJson);
                            Iterator<String> keys = hdrs.keys();
                            while (keys.hasNext()) {
                                String k = keys.next();
                                conn.setRequestProperty(k, hdrs.optString(k, ""));
                            }
                        }

                        if (bodyStr != null && !bodyStr.isEmpty() && !"GET".equalsIgnoreCase(method)) {
                            conn.setDoOutput(true);
                            byte[] outBytes = bodyStr.getBytes(StandardCharsets.UTF_8);
                            conn.setFixedLengthStreamingMode(outBytes.length);
                            OutputStream os = conn.getOutputStream();
                            os.write(outBytes);
                            os.flush();
                            os.close();
                        }

                        status = conn.getResponseCode();
                        InputStream is = (status >= 200 && status < 400) ? conn.getInputStream() : conn.getErrorStream();
                        respBody = readStream(is);
                    } catch (Exception e) {
                        errMsg = e.getMessage() != null ? e.getMessage() : "Network error";
                    } finally {
                        if (conn != null) conn.disconnect();
                    }

                    try {
                        JSONObject payload = new JSONObject();
                        payload.put("reqId", reqId);
                        payload.put("status", status);
                        payload.put("body", respBody);
                        payload.put("error", errMsg);
                        final String quoted = JSONObject.quote(payload.toString());
                        runOnUiThread(new Runnable() {
                            @Override
                            public void run() {
                                if (webView != null) {
                                    webView.evaluateJavascript("window.__resolveNativeHttp && window.__resolveNativeHttp(" + quoted + ")", null);
                                }
                            }
                        });
                    } catch (Exception ignored) {
                    }
                }
            }).start();
        }

        @JavascriptInterface
        public void printCurrentView(final String jobName) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    try {
                        PrintManager printManager = (PrintManager) getSystemService(Context.PRINT_SERVICE);
                        if (printManager != null && webView != null) {
                            String cleanName = (jobName == null || jobName.isEmpty()) ? "JB_Laundry_Receipt" : jobName;
                            PrintDocumentAdapter adapter = webView.createPrintDocumentAdapter(cleanName);
                            PrintAttributes attrs = new PrintAttributes.Builder()
                                    .setMediaSize(PrintAttributes.MediaSize.ISO_A7)
                                    .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
                                    .build();
                            printManager.print(cleanName, adapter, attrs);
                        }
                    } catch (Exception e) {
                        Toast.makeText(MainActivity.this, "Print error: " + e.getMessage(), Toast.LENGTH_LONG).show();
                    }
                }
            });
        }

        @JavascriptInterface
        public void downloadApkUpdate(String apkUrl) {
            try {
                Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(apkUrl));
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(intent);
                showToast("Downloading JB Laundry update — tap Open/Update when finished.");
            } catch (Exception e) {
                showToast("Unable to start update download: " + e.getMessage());
            }
        }

        @JavascriptInterface
        public void openSms(String phoneNumber, String message) {
            try {
                String cleanPhone = phoneNumber == null ? "" : phoneNumber.replaceAll("[^0-9+]", "");
                Intent intent = new Intent(Intent.ACTION_SENDTO);
                intent.setData(Uri.parse("smsto:" + cleanPhone));
                intent.putExtra("sms_body", message == null ? "" : message);
                startActivity(intent);
            } catch (Exception e) {
                Toast.makeText(MainActivity.this, "Unable to open SMS Messages app.", Toast.LENGTH_SHORT).show();
            }
        }

        @JavascriptInterface
        public void openWhatsApp(String phoneDigits, String message) {
            try {
                String cleanPhone = phoneDigits == null ? "" : phoneDigits.replaceAll("[^0-9]", "");
                String encoded = Uri.encode(message == null ? "" : message);
                String url = cleanPhone.isEmpty()
                        ? "https://wa.me/?text=" + encoded
                        : "https://wa.me/" + cleanPhone + "?text=" + encoded;
                Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(url));
                startActivity(intent);
            } catch (Exception e) {
                Toast.makeText(MainActivity.this, "Unable to open WhatsApp.", Toast.LENGTH_SHORT).show();
            }
        }

        @JavascriptInterface
        public void shareText(String subject, String body) {
            try {
                Intent sendIntent = new Intent(Intent.ACTION_SEND);
                sendIntent.setType("text/plain");
                sendIntent.putExtra(Intent.EXTRA_SUBJECT, subject);
                sendIntent.putExtra(Intent.EXTRA_TEXT, body);
                startActivity(Intent.createChooser(sendIntent, subject));
            } catch (Exception e) {
                Toast.makeText(MainActivity.this, "Share failed.", Toast.LENGTH_SHORT).show();
            }
        }

        @JavascriptInterface
        public void showToast(final String msg) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    Toast.makeText(MainActivity.this, msg, Toast.LENGTH_SHORT).show();
                }
            });
        }
    }

    private static class LocalSqliteStore extends SQLiteOpenHelper {
        private static final String DB_NAME = "jb_laundry_offline.db";
        private static final int DB_VER = 1;

        LocalSqliteStore(Context ctx) {
            super(ctx, DB_NAME, null, DB_VER);
        }

        @Override
        public void onCreate(SQLiteDatabase db) {
            db.execSQL("CREATE TABLE IF NOT EXISTS kv_store (k TEXT PRIMARY KEY, v TEXT NOT NULL, updated_at INTEGER NOT NULL)");
        }

        @Override
        public void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion) {
            onCreate(db);
        }

        synchronized void put(String key, String val) {
            SQLiteDatabase db = getWritableDatabase();
            ContentValues cv = new ContentValues();
            cv.put("k", key);
            cv.put("v", val);
            cv.put("updated_at", System.currentTimeMillis());
            db.insertWithOnConflict("kv_store", null, cv, SQLiteDatabase.CONFLICT_REPLACE);
        }

        synchronized String get(String key) {
            SQLiteDatabase db = getReadableDatabase();
            Cursor c = db.rawQuery("SELECT v FROM kv_store WHERE k = ?", new String[]{key});
            try {
                if (c.moveToFirst()) {
                    return c.getString(0);
                }
                return "";
            } finally {
                c.close();
            }
        }
    }

    @Override
    public void onBackPressed() {
        if (webView != null) {
            webView.evaluateJavascript("window.__handleAndroidBack ? window.__handleAndroidBack() : false", value -> {
                if (!"true".equals(value)) {
                    MainActivity.super.onBackPressed();
                }
            });
        } else {
            super.onBackPressed();
        }
    }

    @Override
    protected void onDestroy() {
        try {
            if (networkCallback != null) {
                ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
                if (cm != null) cm.unregisterNetworkCallback(networkCallback);
            }
        } catch (Exception ignored) {
        }
        if (webView != null) {
            webView.destroy();
        }
        if (sqliteStore != null) {
            sqliteStore.close();
        }
        super.onDestroy();
    }
}
