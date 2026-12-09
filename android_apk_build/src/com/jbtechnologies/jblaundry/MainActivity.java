package com.jbtechnologies.jblaundry;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.PendingIntent;
import android.app.ProgressDialog;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ContentValues;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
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
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.print.PrintAttributes;
import android.print.PrintDocumentAdapter;
import android.print.PrintManager;
import android.provider.MediaStore;
import android.provider.Settings;
import android.telephony.SmsManager;
import android.util.Base64;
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
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicBoolean;

public class MainActivity extends Activity {
    private static final String CLOUD_ORIGIN = "https://jb-laundry-cloud.onrender.com";
    private static final int REQ_SEND_SMS_PERMISSION = 4102;

    private static class PendingSmsItem {
        final String reqId;
        final String phone;
        final String message;

        PendingSmsItem(String reqId, String phone, String message) {
            this.reqId = reqId;
            this.phone = phone;
            this.message = message;
        }
    }

    private WebView webView;
    private LocalSqliteStore sqliteStore;
    private ConnectivityManager.NetworkCallback networkCallback;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final ConcurrentLinkedQueue<PendingSmsItem> pendingSmsQueue = new ConcurrentLinkedQueue<>();
    private volatile boolean pageLoaded = false;
    private volatile boolean activityVisible = false;
    private volatile boolean otaCheckInFlight = false;
    private volatile boolean apkDownloadInFlight = false;
    private volatile int dismissedNativeUpdateCode = 0;
    private volatile int activeDialogUpdateCode = 0;
    private AlertDialog activeUpdateDialog = null;
    private volatile String pendingInstallApkUrl = null;
    private volatile String pendingInstallVersionName = null;

    private final Runnable periodicOtaAndSyncWatcher = new Runnable() {
        @Override
        public void run() {
            if (activityVisible) {
                triggerNativeOtaCheck(false);
                notifyJsNetworkOnline();
                mainHandler.postDelayed(this, 15000);
            }
        }
    };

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
                triggerNativeOtaCheck(false);
                notifyJsNetworkOnline();
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, String url) {
                if (url != null && (url.contains("/download-apk") || url.endsWith(".apk"))) {
                    startInAppApkUpdate(url, "Latest");
                    return true;
                }
                if (url != null && (url.startsWith("https://wa.me/") || url.startsWith("whatsapp://") || url.startsWith("tel:") || url.startsWith("sms:") || url.startsWith("smsto:"))) {
                    try {
                        Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(url));
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(intent);
                    } catch (Exception e) {
                        Toast.makeText(MainActivity.this, "Unable to open external app.", Toast.LENGTH_SHORT).show();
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
        activityVisible = true;
        mainHandler.removeCallbacks(periodicOtaAndSyncWatcher);
        mainHandler.postDelayed(periodicOtaAndSyncWatcher, 12000);

        // If user just returned from granting "Install unknown apps" permission, resume APK download & install automatically!
        if (pendingInstallApkUrl != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (getPackageManager().canRequestPackageInstalls()) {
                final String urlToInstall = pendingInstallApkUrl;
                final String verToInstall = pendingInstallVersionName != null ? pendingInstallVersionName : "Latest";
                pendingInstallApkUrl = null;
                pendingInstallVersionName = null;
                startInAppApkUpdate(urlToInstall, verToInstall);
                return;
            }
        }

        triggerNativeOtaCheck(false);
        notifyJsNetworkOnline();

        // Automatically detect if user just enabled SMS permission in App Info ("Allow restricted settings" -> Permissions -> SMS -> Allow)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            boolean smsGranted = checkSelfPermission(Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED;
            notifyJsSmsPermissionChanged(smsGranted);
            if (smsGranted && !pendingSmsQueue.isEmpty()) {
                Toast.makeText(this, "Free Background SIM Auto-SMS unlocked! Sending queued SMS...", Toast.LENGTH_SHORT).show();
                PendingSmsItem item;
                while ((item = pendingSmsQueue.poll()) != null) {
                    dispatchDirectSimSms(item.reqId, item.phone, item.message);
                }
            }
        }
    }

    private void openAppInfoSettingsInternal() {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                try {
                    Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
                    intent.setData(Uri.fromParts("package", getPackageName(), null));
                    startActivity(intent);
                } catch (Exception e) {
                    Toast.makeText(MainActivity.this, "Open Phone Settings -> Apps -> LaundryExpress POS -> Permissions -> SMS.", Toast.LENGTH_LONG).show();
                }
            }
        });
    }

    private void drainQueueToSmsComposerFallback() {
        PendingSmsItem item;
        boolean openedFirst = false;
        while ((item = pendingSmsQueue.poll()) != null) {
            if (!openedFirst) {
                openSmsComposerInternal(item.phone, item.message);
                openedFirst = true;
            }
            notifyJsSmsResult(item.reqId, false, true, "opened_composer_fallback", "SMS permission restricted");
        }
    }

    private void showRestrictedSmsGuideDialog() {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (isFinishing()) return;
                String guide =
                        "Android 13/14/15 blocks SMS for direct-installed apps until you unlock Restricted Settings once:\n\n" +
                        "1. Tap \"Open App Info\" below.\n" +
                        "2. Tap the ⋮ (3-dots menu) at the top-right corner of App Info (or scroll to the bottom) and tap \"Allow restricted settings\".\n" +
                        "   (Tip: If ⋮ is not visible yet, tap Permissions -> SMS first, tap OK, go back 1 screen to App Info, then tap ⋮ at the top-right.)\n" +
                        "3. Tap Permissions -> SMS -> Allow, then press Back to return here!";

                AlertDialog.Builder b = new AlertDialog.Builder(MainActivity.this)
                        .setTitle("Unlock Free Auto-SMS (1-Time Setup)")
                        .setMessage(guide)
                        .setPositiveButton("Open App Info", new DialogInterface.OnClickListener() {
                            @Override
                            public void onClick(DialogInterface dialog, int which) {
                                openAppInfoSettingsInternal();
                            }
                        });
                if (!pendingSmsQueue.isEmpty()) {
                    b.setNegativeButton("Use SMS App Now", new DialogInterface.OnClickListener() {
                        @Override
                        public void onClick(DialogInterface dialog, int which) {
                            drainQueueToSmsComposerFallback();
                        }
                    });
                } else {
                    b.setNegativeButton("Close", null);
                }
                b.show();
            }
        });
    }

    private void notifyJsSmsResult(final String reqId, final boolean ok, final boolean fallbackOpened, final String statusLabel, final String errorMsg) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (webView == null || !pageLoaded) return;
                try {
                    JSONObject obj = new JSONObject();
                    obj.put("reqId", reqId == null ? "" : reqId);
                    obj.put("ok", ok);
                    obj.put("fallbackOpened", fallbackOpened);
                    obj.put("status", statusLabel == null ? "" : statusLabel);
                    obj.put("error", errorMsg == null ? "" : errorMsg);
                    String quoted = JSONObject.quote(obj.toString());
                    webView.evaluateJavascript("window.__onNativeSmsResult && window.__onNativeSmsResult(" + quoted + ")", null);
                } catch (Exception ignored) {
                }
            }
        });
    }

    private void notifyJsSmsPermissionChanged(final boolean granted) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (webView != null && pageLoaded) {
                    webView.evaluateJavascript("window.__onNativeSmsPermission && window.__onNativeSmsPermission(" + (granted ? "true" : "false") + ")", null);
                }
            }
        });
    }

    private void openSmsComposerInternal(final String cleanPhone, final String message) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                try {
                    Intent intent = new Intent(Intent.ACTION_SENDTO);
                    intent.setData(Uri.parse("smsto:" + cleanPhone));
                    intent.putExtra("sms_body", message == null ? "" : message);
                    startActivity(intent);
                } catch (Exception e) {
                    Toast.makeText(MainActivity.this, "Unable to open SMS Messages app.", Toast.LENGTH_SHORT).show();
                }
            }
        });
    }

    private void dispatchDirectSimSms(final String reqId, final String cleanPhone, final String message) {
        try {
            SmsManager smsManager = null;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                smsManager = getSystemService(SmsManager.class);
            }
            if (smsManager == null) {
                smsManager = SmsManager.getDefault();
            }
            if (smsManager == null) {
                notifyJsSmsResult(reqId, false, false, "no_sim_manager", "No SIM SMS service available on this device.");
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        Toast.makeText(MainActivity.this, "No active SIM card detected for automatic SMS.", Toast.LENGTH_LONG).show();
                    }
                });
                return;
            }

            final String safeMsg = (message == null || message.isEmpty()) ? "LaundryExpress POS Notification" : message;
            final ArrayList<String> parts = smsManager.divideMessage(safeMsg);
            final String actionName = getPackageName() + ".SMS_SENT_" + System.currentTimeMillis() + "_" + Math.abs(cleanPhone.hashCode());
            final AtomicBoolean finished = new AtomicBoolean(false);

            final BroadcastReceiver sentReceiver = new BroadcastReceiver() {
                @Override
                public void onReceive(Context context, Intent intent) {
                    if (!finished.compareAndSet(false, true)) return;
                    try {
                        unregisterReceiver(this);
                    } catch (Exception ignored) {
                    }
                    int rc = getResultCode();
                    if (rc == Activity.RESULT_OK) {
                        notifyJsSmsResult(reqId, true, false, "sent_via_sim", "");
                        Toast.makeText(MainActivity.this, "Auto-SMS sent via SIM to " + cleanPhone, Toast.LENGTH_SHORT).show();
                    } else {
                        String reason = "SIM radio could not send SMS (check SIM signal or Unli-Text load).";
                        notifyJsSmsResult(reqId, false, false, "sim_failed", reason);
                        Toast.makeText(MainActivity.this, reason, Toast.LENGTH_LONG).show();
                    }
                }
            };

            IntentFilter filter = new IntentFilter(actionName);
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(sentReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
            } else {
                registerReceiver(sentReceiver, filter);
            }

            // Safety cleanup after 15 seconds if carrier radio never broadcasts callback
            mainHandler.postDelayed(new Runnable() {
                @Override
                public void run() {
                    if (finished.compareAndSet(false, true)) {
                        try {
                            unregisterReceiver(sentReceiver);
                        } catch (Exception ignored) {
                        }
                        notifyJsSmsResult(reqId, true, false, "submitted_sim", "");
                    }
                }
            }, 15000);

            int pFlags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                pFlags |= PendingIntent.FLAG_IMMUTABLE;
            }

            if (parts != null && parts.size() > 1) {
                ArrayList<PendingIntent> sentIntents = new ArrayList<>();
                for (int i = 0; i < parts.size(); i++) {
                    Intent si = new Intent(actionName);
                    si.setPackage(getPackageName());
                    sentIntents.add(PendingIntent.getBroadcast(this, i, si, pFlags));
                }
                smsManager.sendMultipartTextMessage(cleanPhone, null, parts, sentIntents, null);
            } else {
                Intent si = new Intent(actionName);
                si.setPackage(getPackageName());
                PendingIntent pi = PendingIntent.getBroadcast(this, 0, si, pFlags);
                smsManager.sendTextMessage(cleanPhone, null, safeMsg, pi, null);
            }
        } catch (final Exception e) {
            notifyJsSmsResult(reqId, false, false, "sim_exception", e.getMessage());
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    Toast.makeText(MainActivity.this, "Auto-SMS error: " + e.getMessage(), Toast.LENGTH_LONG).show();
                }
            });
        }
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_SEND_SMS_PERMISSION) {
            boolean granted = grantResults != null && grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED;
            notifyJsSmsPermissionChanged(granted);
            if (granted) {
                Toast.makeText(this, "Free Background SIM Auto-SMS enabled!", Toast.LENGTH_SHORT).show();
                PendingSmsItem item;
                while ((item = pendingSmsQueue.poll()) != null) {
                    dispatchDirectSimSms(item.reqId, item.phone, item.message);
                }
            } else {
                showRestrictedSmsGuideDialog();
            }
        }
    }

    @Override
    protected void onPause() {
        activityVisible = false;
        mainHandler.removeCallbacks(periodicOtaAndSyncWatcher);
        super.onPause();
    }

    private void registerRealtimeNetworkListener() {
        try {
            ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return;
            networkCallback = new ConnectivityManager.NetworkCallback() {
                @Override
                public void onAvailable(Network network) {
                    scheduleReconnectBursts();
                }

                @Override
                public void onCapabilitiesChanged(Network network, NetworkCapabilities networkCapabilities) {
                    if (networkCapabilities != null && networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                        notifyJsNetworkOnline();
                    }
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

    private void scheduleReconnectBursts() {
        triggerNativeOtaCheck(false);
        notifyJsNetworkOnline();
        mainHandler.postDelayed(new Runnable() {
            @Override
            public void run() {
                triggerNativeOtaCheck(false);
                notifyJsNetworkOnline();
            }
        }, 1800);
        mainHandler.postDelayed(new Runnable() {
            @Override
            public void run() {
                notifyJsNetworkOnline();
            }
        }, 5000);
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

    private int getInstalledVersionCodeInternal() {
        try {
            PackageInfo pInfo = getPackageManager().getPackageInfo(getPackageName(), 0);
            if (Build.VERSION.SDK_INT >= 28) {
                return (int) pInfo.getLongVersionCode();
            }
            return pInfo.versionCode;
        } catch (Exception e) {
            return 1;
        }
    }

    private String getInstalledVersionNameInternal() {
        try {
            PackageInfo pInfo = getPackageManager().getPackageInfo(getPackageName(), 0);
            return pInfo.versionName != null ? pInfo.versionName : "1.0.0";
        } catch (Exception e) {
            return "1.0.0";
        }
    }

    private boolean checkNetworkOnline() {
        try {
            ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return true;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Network active = cm.getActiveNetwork();
                if (active == null) return false;
                NetworkCapabilities caps = cm.getNetworkCapabilities(active);
                return caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET);
            } else {
                NetworkInfo info = cm.getActiveNetworkInfo();
                return info != null && info.isConnected();
            }
        } catch (Exception e) {
            return true;
        }
    }

    private void triggerNativeOtaCheck(final boolean manualCheck) {
        if (otaCheckInFlight && !manualCheck) return;
        if (!checkNetworkOnline()) {
            if (manualCheck) {
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        Toast.makeText(MainActivity.this, "Connect to Wi-Fi or Mobile Data to check for updates.", Toast.LENGTH_SHORT).show();
                    }
                });
            }
            return;
        }
        otaCheckInFlight = true;
        if (manualCheck) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    Toast.makeText(MainActivity.this, "Checking LaundryExpress POS Cloud for updates...", Toast.LENGTH_SHORT).show();
                }
            });
        }
        new Thread(new Runnable() {
            @Override
            public void run() {
                HttpURLConnection conn = null;
                try {
                    URL url = new URL(CLOUD_ORIGIN + "/api/v1/app-version?t=" + System.currentTimeMillis());
                    conn = (HttpURLConnection) url.openConnection();
                    conn.setInstanceFollowRedirects(true);
                    conn.setRequestMethod("GET");
                    conn.setConnectTimeout(30000);
                    conn.setReadTimeout(45000);
                    conn.setUseCaches(false);
                    conn.setRequestProperty("Accept", "application/json");
                    conn.setRequestProperty("Cache-Control", "no-cache");
                    int code = conn.getResponseCode();
                    if (code >= 200 && code < 300) {
                        String body = readStream(conn.getInputStream());
                        JSONObject rel = new JSONObject(body);
                        final int remoteCode = rel.optInt("version_code", 0);
                        final String remoteName = rel.optString("version_name", "1.0." + remoteCode);
                        final String notes = rel.optString("release_notes", "New features and improvements are ready to install.");
                        final boolean force = rel.optBoolean("force_update", false);
                        final String dlPath = rel.optString("download_path", "/download-apk?v=" + remoteCode);
                        final String fullApkUrl = dlPath.startsWith("http") ? dlPath : (CLOUD_ORIGIN + dlPath);
                        final int installedCode = getInstalledVersionCodeInternal();

                        if (remoteCode > installedCode) {
                            if (manualCheck || force || dismissedNativeUpdateCode < remoteCode) {
                                showNativeUpdateDialog(remoteCode, remoteName, notes, force, fullApkUrl);
                            }
                        } else if (manualCheck) {
                            runOnUiThread(new Runnable() {
                                @Override
                                public void run() {
                                    Toast.makeText(
                                            MainActivity.this,
                                            "You are on the latest version (v" + getInstalledVersionNameInternal() + " · Build #" + installedCode + ")!",
                                            Toast.LENGTH_LONG
                                    ).show();
                                }
                            });
                        }
                    } else if (manualCheck) {
                        final int fCode = code;
                        runOnUiThread(new Runnable() {
                            @Override
                            public void run() {
                                Toast.makeText(MainActivity.this, "Update server returned HTTP " + fCode, Toast.LENGTH_SHORT).show();
                            }
                        });
                    }
                } catch (Exception e) {
                    if (manualCheck) {
                        runOnUiThread(new Runnable() {
                            @Override
                            public void run() {
                                Toast.makeText(MainActivity.this, "Cloud server is waking up — please wait 10s and try again.", Toast.LENGTH_LONG).show();
                            }
                        });
                    }
                } finally {
                    otaCheckInFlight = false;
                    if (conn != null) conn.disconnect();
                }
            }
        }).start();
    }

    private void showNativeUpdateDialog(final int remoteCode, final String remoteName, final String notes, final boolean forceUpdate, final String apkUrl) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (isFinishing() || apkDownloadInFlight) return;
                if (activeUpdateDialog != null && activeUpdateDialog.isShowing() && activeDialogUpdateCode == remoteCode) {
                    return;
                }
                if (activeUpdateDialog != null && activeUpdateDialog.isShowing()) {
                    try { activeUpdateDialog.dismiss(); } catch (Exception ignored) {}
                }

                activeDialogUpdateCode = remoteCode;
                AlertDialog.Builder builder = new AlertDialog.Builder(MainActivity.this);
                builder.setTitle("New Update Available (v" + remoteName + ")");
                builder.setMessage(
                        "A new LaundryExpress POS update (Build #" + remoteCode + ") is ready to install!\n\n" +
                        "What's New:\n" + notes + "\n\n" +
                        "All your laundry orders, customers, and login stay safely saved."
                );
                builder.setCancelable(!forceUpdate);
                builder.setPositiveButton("Update Now", new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        startInAppApkUpdate(apkUrl, remoteName);
                    }
                });
                if (!forceUpdate) {
                    builder.setNegativeButton("Remind Me Later", new DialogInterface.OnClickListener() {
                        @Override
                        public void onClick(DialogInterface dialog, int which) {
                            dismissedNativeUpdateCode = remoteCode;
                            dialog.dismiss();
                        }
                    });
                }
                activeUpdateDialog = builder.create();
                activeUpdateDialog.show();
            }
        });
    }

    private void startInAppApkUpdate(final String apkUrl, final String versionName) {
        if (apkUrl == null || apkUrl.trim().isEmpty() || apkDownloadInFlight) return;

        // On Android 8.0+ (API 26+), request 1-time permission to install in-app APK updates seamlessly
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !getPackageManager().canRequestPackageInstalls()) {
            pendingInstallApkUrl = apkUrl;
            pendingInstallVersionName = versionName;
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    new AlertDialog.Builder(MainActivity.this)
                            .setTitle("Allow One-Time Auto-Update Permission")
                            .setMessage("Tap 'Allow' on the next screen to let LaundryExpress POS install updates automatically inside the app, then press Back — your update will install right away!")
                            .setCancelable(true)
                            .setPositiveButton("Continue", new DialogInterface.OnClickListener() {
                                @Override
                                public void onClick(DialogInterface d, int w) {
                                    try {
                                        Intent permIntent = new Intent(
                                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                                Uri.parse("package:" + getPackageName())
                                        );
                                        startActivity(permIntent);
                                    } catch (Exception e) {
                                        fallbackBrowserDownload(apkUrl);
                                    }
                                }
                            })
                            .setNegativeButton("Download via Browser", new DialogInterface.OnClickListener() {
                                @Override
                                public void onClick(DialogInterface d, int w) {
                                    pendingInstallApkUrl = null;
                                    fallbackBrowserDownload(apkUrl);
                                }
                            })
                            .show();
                }
            });
            return;
        }

        apkDownloadInFlight = true;
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                final ProgressDialog progress = new ProgressDialog(MainActivity.this);
                progress.setTitle("Updating LaundryExpress POS (v" + versionName + ")");
                progress.setMessage("Downloading update from LaundryExpress POS Cloud...");
                progress.setIndeterminate(false);
                progress.setProgressStyle(ProgressDialog.STYLE_HORIZONTAL);
                progress.setMax(100);
                progress.setCancelable(false);
                progress.show();

                new Thread(new Runnable() {
                    @Override
                    public void run() {
                        HttpURLConnection conn = null;
                        try {
                            String sep = apkUrl.contains("?") ? "&" : "?";
                            URL url = new URL(apkUrl + sep + "ts=" + System.currentTimeMillis());
                            conn = (HttpURLConnection) url.openConnection();
                            conn.setInstanceFollowRedirects(true);
                            conn.setRequestMethod("GET");
                            conn.setConnectTimeout(30000);
                            conn.setReadTimeout(60000);
                            conn.setUseCaches(false);
                            conn.setRequestProperty("Cache-Control", "no-cache");

                            int status = conn.getResponseCode();
                            if (status < 200 || status >= 300) {
                                throw new Exception("HTTP " + status);
                            }

                            int totalLen = conn.getContentLength();
                            File exportDir = new File(getCacheDir(), "exports");
                            if (!exportDir.exists()) exportDir.mkdirs();
                            final File outApk = new File(exportDir, "LaundryExpressPOS-update.apk");
                            if (outApk.exists()) outApk.delete();

                            InputStream is = conn.getInputStream();
                            FileOutputStream fos = new FileOutputStream(outApk);
                            byte[] buf = new byte[8192];
                            int read;
                            int downloaded = 0;
                            byte first0 = 0;
                            byte first1 = 0;
                            boolean capturedMagic = false;

                            while ((read = is.read(buf)) != -1) {
                                if (!capturedMagic && read >= 2) {
                                    first0 = buf[0];
                                    first1 = buf[1];
                                    capturedMagic = true;
                                }
                                fos.write(buf, 0, read);
                                downloaded += read;
                                if (totalLen > 0) {
                                    final int pct = Math.min(100, (int) ((downloaded * 100L) / totalLen));
                                    runOnUiThread(new Runnable() {
                                        @Override
                                        public void run() {
                                            if (progress.isShowing()) progress.setProgress(pct);
                                        }
                                    });
                                }
                            }
                            fos.flush();
                            fos.close();
                            is.close();

                            if (downloaded < 10000 || first0 != 0x50 || first1 != 0x4B) {
                                throw new Exception("Downloaded package incomplete");
                            }

                            final Uri apkUri = Uri.parse("content://" + ExportFileProvider.AUTHORITY + "/LaundryExpressPOS-update.apk");
                            runOnUiThread(new Runnable() {
                                @Override
                                public void run() {
                                    try { if (progress.isShowing()) progress.dismiss(); } catch (Exception ignored) {}
                                    try {
                                        Intent install = new Intent(Intent.ACTION_VIEW);
                                        install.setDataAndType(apkUri, "application/vnd.android.package-archive");
                                        install.setClipData(ClipData.newRawUri("LaundryExpressPOS-update.apk", apkUri));
                                        install.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                                        install.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                                        startActivity(install);
                                    } catch (Exception installErr) {
                                        fallbackBrowserDownload(apkUrl);
                                    }
                                }
                            });
                        } catch (final Exception e) {
                            runOnUiThread(new Runnable() {
                                @Override
                                public void run() {
                                    try { if (progress.isShowing()) progress.dismiss(); } catch (Exception ignored) {}
                                    Toast.makeText(MainActivity.this, "Direct download failed (" + e.getMessage() + ") — opening browser installer...", Toast.LENGTH_LONG).show();
                                    fallbackBrowserDownload(apkUrl);
                                }
                            });
                        } finally {
                            apkDownloadInFlight = false;
                            if (conn != null) conn.disconnect();
                        }
                    }
                }).start();
            }
        });
    }

    private void fallbackBrowserDownload(String apkUrl) {
        try {
            Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(apkUrl));
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
        } catch (Exception e) {
            Toast.makeText(MainActivity.this, "Unable to open update URL.", Toast.LENGTH_SHORT).show();
        }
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
            return getInstalledVersionCodeInternal();
        }

        @JavascriptInterface
        public String getInstalledVersionName() {
            return getInstalledVersionNameInternal();
        }

        @JavascriptInterface
        public boolean isNetworkConnected() {
            return checkNetworkOnline();
        }

        @JavascriptInterface
        public void checkForUpdateNow() {
            triggerNativeOtaCheck(true);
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
                        conn.setInstanceFollowRedirects(true);
                        conn.setRequestMethod(method == null || method.isEmpty() ? "GET" : method);
                        conn.setConnectTimeout(30000);
                        conn.setReadTimeout(45000);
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
                            String cleanName = (jobName == null || jobName.isEmpty()) ? "LaundryExpress_POS_Receipt" : jobName;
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
            startInAppApkUpdate(apkUrl, "Latest");
        }

        @JavascriptInterface
        public boolean canSendDirectSimSms() {
            try {
                return getPackageManager().hasSystemFeature(PackageManager.FEATURE_TELEPHONY);
            } catch (Exception e) {
                return false;
            }
        }

        @JavascriptInterface
        public boolean hasSimSmsPermission() {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                return checkSelfPermission(Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED;
            }
            return true;
        }

        @JavascriptInterface
        public void openAppPermissionSettings() {
            openAppInfoSettingsInternal();
        }

        @JavascriptInterface
        public void requestSimSmsPermission() {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                if (checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            requestPermissions(new String[]{Manifest.permission.SEND_SMS}, REQ_SEND_SMS_PERMISSION);
                        }
                    });
                } else {
                    notifyJsSmsPermissionChanged(true);
                    showToast("Free Background SIM Auto-SMS is already enabled!");
                }
            } else {
                notifyJsSmsPermissionChanged(true);
            }
        }

        @JavascriptInterface
        public void sendAutoSimSms(final String reqId, final String phoneNumber, final String message) {
            final String cleanPhone = phoneNumber == null ? "" : phoneNumber.replaceAll("[^0-9+]", "");
            if (cleanPhone.isEmpty()) {
                notifyJsSmsResult(reqId, false, false, "missing_phone", "Missing customer mobile number.");
                return;
            }
            if (!canSendDirectSimSms()) {
                openSmsComposerInternal(cleanPhone, message);
                notifyJsSmsResult(reqId, false, true, "no_telephony_fallback", "Device has no SIM slot — opened SMS composer.");
                return;
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
                pendingSmsQueue.add(new PendingSmsItem(reqId, cleanPhone, message));
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        requestPermissions(new String[]{Manifest.permission.SEND_SMS}, REQ_SEND_SMS_PERMISSION);
                    }
                });
                return;
            }
            dispatchDirectSimSms(reqId, cleanPhone, message);
        }

        @JavascriptInterface
        public void openSms(String phoneNumber, String message) {
            String cleanPhone = phoneNumber == null ? "" : phoneNumber.replaceAll("[^0-9+]", "");
            openSmsComposerInternal(cleanPhone, message);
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
        public void saveAndShareExcel(final String fileName, final String base64Xlsx) {
            try {
                String cleanName = (fileName == null || fileName.trim().isEmpty())
                        ? "Orders_Summary.xlsx"
                        : fileName.replaceAll("[^A-Za-z0-9._-]", "_");
                if (!cleanName.toLowerCase().endsWith(".xlsx")) {
                    cleanName = cleanName + ".xlsx";
                }
                byte[] xlsxBytes = Base64.decode(base64Xlsx, Base64.DEFAULT);
                String mime = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";

                boolean savedToDownloads = false;
                if (Build.VERSION.SDK_INT >= 29) {
                    try {
                        ContentValues values = new ContentValues();
                        values.put(MediaStore.Downloads.DISPLAY_NAME, cleanName);
                        values.put(MediaStore.Downloads.MIME_TYPE, mime);
                        values.put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
                        Uri dlUri = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
                        if (dlUri != null) {
                            OutputStream os = getContentResolver().openOutputStream(dlUri);
                            if (os != null) {
                                os.write(xlsxBytes);
                                os.flush();
                                os.close();
                                savedToDownloads = true;
                            }
                        }
                    } catch (Exception ignored) {
                    }
                } else {
                    try {
                        File extDl = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS);
                        if (extDl != null) {
                            if (!extDl.exists()) extDl.mkdirs();
                            File outF = new File(extDl, cleanName);
                            FileOutputStream fos = new FileOutputStream(outF);
                            fos.write(xlsxBytes);
                            fos.flush();
                            fos.close();
                        }
                    } catch (Exception ignored) {
                    }
                }

                File exportDir = new File(getCacheDir(), "exports");
                if (!exportDir.exists()) exportDir.mkdirs();
                File cacheFile = new File(exportDir, cleanName);
                FileOutputStream cacheOut = new FileOutputStream(cacheFile);
                cacheOut.write(xlsxBytes);
                cacheOut.flush();
                cacheOut.close();

                final Uri shareUri = Uri.parse("content://" + ExportFileProvider.AUTHORITY + "/" + Uri.encode(cleanName));
                final String finalName = cleanName;
                final boolean wasSavedDl = savedToDownloads;

                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        Toast.makeText(
                                MainActivity.this,
                                wasSavedDl ? ("Excel saved to Downloads/" + finalName) : ("Excel ready: " + finalName),
                                Toast.LENGTH_LONG
                        ).show();
                        try {
                            Intent shareIntent = new Intent(Intent.ACTION_SEND);
                            shareIntent.setType(mime);
                            shareIntent.putExtra(Intent.EXTRA_SUBJECT, finalName);
                            shareIntent.putExtra(Intent.EXTRA_STREAM, shareUri);
                            shareIntent.setClipData(ClipData.newRawUri(finalName, shareUri));
                            shareIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                            Intent chooser = Intent.createChooser(shareIntent, "Export Excel: " + finalName);
                            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                            startActivity(chooser);
                        } catch (Exception e) {
                            Toast.makeText(MainActivity.this, "Saved Excel file: " + finalName, Toast.LENGTH_LONG).show();
                        }
                    }
                });
            } catch (Exception e) {
                showToast("Excel export failed: " + e.getMessage());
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
        mainHandler.removeCallbacks(periodicOtaAndSyncWatcher);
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
