package com.jbtechnologies.jblaundry;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.ProgressDialog;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothClass;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothSocket;
import android.content.ClipData;
import android.content.ContentValues;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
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

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;

public class MainActivity extends Activity {
    private static final String CLOUD_ORIGIN = "https://jb-laundry-cloud.onrender.com";
    private static final UUID SPP_UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB");
    private static final int REQ_BT_PERMISSION = 4201;
    private static final int REQ_ENABLE_BT = 4202;

    private WebView webView;
    private LocalSqliteStore sqliteStore;
    private ConnectivityManager.NetworkCallback networkCallback;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private volatile boolean pageLoaded = false;
    private volatile boolean activityVisible = false;
    private volatile boolean otaCheckInFlight = false;
    private volatile boolean apkDownloadInFlight = false;
    private volatile boolean btPrintInFlight = false;
    private volatile String pendingBtReqId = null;
    private volatile String pendingBtMac = null;
    private volatile String pendingBtBase64 = null;
    private volatile String dismissedNativeBroadcastKey = "";
    private volatile String activeDialogBroadcastKey = "";
    private AlertDialog activeUpdateDialog = null;
    private volatile String pendingInstallApkUrl = null;
    private volatile String pendingInstallVersionName = null;

    private final Runnable periodicOtaAndSyncWatcher = new Runnable() {
        @Override
        public void run() {
            if (activityVisible) {
                triggerNativeOtaCheck(false);
                notifyJsNetworkOnline();
                mainHandler.postDelayed(this, 10000);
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
                if (url != null && (url.startsWith("https://wa.me/") || url.startsWith("whatsapp://") || url.startsWith("tel:") || url.startsWith("sms:") || url.startsWith("smsto:") || url.startsWith("rawbt:"))) {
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
        notifyJsBluetoothStateRefresh();
    }

    private boolean hasBtConnectPermInternal() {
        if (Build.VERSION.SDK_INT >= 31) {
            return checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED;
        }
        return true;
    }

    private void requestBtPermissionInternal() {
        if (Build.VERSION.SDK_INT >= 31) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    List<String> perms = new ArrayList<>();
                    if (checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
                        perms.add(Manifest.permission.BLUETOOTH_CONNECT);
                    }
                    if (checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) != PackageManager.PERMISSION_GRANTED) {
                        perms.add(Manifest.permission.BLUETOOTH_SCAN);
                    }
                    if (!perms.isEmpty()) {
                        requestPermissions(perms.toArray(new String[0]), REQ_BT_PERMISSION);
                    } else {
                        notifyJsBluetoothStateRefresh();
                    }
                }
            });
        } else {
            notifyJsBluetoothStateRefresh();
        }
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_BT_PERMISSION) {
            boolean granted = hasBtConnectPermInternal();
            notifyJsBluetoothStateRefresh();
            if (granted && pendingBtBase64 != null && pendingBtMac != null && !pendingBtMac.isEmpty()) {
                final String rId = pendingBtReqId;
                final String mac = pendingBtMac;
                final String b64 = pendingBtBase64;
                pendingBtReqId = null;
                pendingBtMac = null;
                pendingBtBase64 = null;
                dispatchBluetoothEscPosPrint(rId, mac, b64);
            } else if (!granted && pendingBtReqId != null) {
                notifyJsBtPrintResult(pendingBtReqId, false, "", "", "Bluetooth Nearby Devices permission was denied.");
                pendingBtReqId = null;
                pendingBtMac = null;
                pendingBtBase64 = null;
            }
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_ENABLE_BT) {
            notifyJsBluetoothStateRefresh();
            BluetoothAdapter adapter = BluetoothAdapter.getDefaultAdapter();
            if (adapter != null && adapter.isEnabled() && pendingBtBase64 != null && pendingBtMac != null && !pendingBtMac.isEmpty()) {
                final String rId = pendingBtReqId;
                final String mac = pendingBtMac;
                final String b64 = pendingBtBase64;
                pendingBtReqId = null;
                pendingBtMac = null;
                pendingBtBase64 = null;
                dispatchBluetoothEscPosPrint(rId, mac, b64);
            } else if (pendingBtReqId != null && (adapter == null || !adapter.isEnabled())) {
                notifyJsBtPrintResult(pendingBtReqId, false, "", "", "Bluetooth is turned off.");
                pendingBtReqId = null;
                pendingBtMac = null;
                pendingBtBase64 = null;
            }
        }
    }

    private void notifyJsBluetoothStateRefresh() {
        if (!pageLoaded || webView == null) return;
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (webView != null) {
                    webView.evaluateJavascript("window.__onNativeBtStateChanged && window.__onNativeBtStateChanged()", null);
                }
            }
        });
    }

    private void notifyJsBtPrintResult(final String reqId, final boolean ok, final String printerName, final String address, final String errorMsg) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (webView == null || !pageLoaded) return;
                try {
                    JSONObject obj = new JSONObject();
                    obj.put("reqId", reqId == null ? "" : reqId);
                    obj.put("ok", ok);
                    obj.put("printerName", printerName == null ? "" : printerName);
                    obj.put("address", address == null ? "" : address);
                    obj.put("error", errorMsg == null ? "" : errorMsg);
                    String quoted = JSONObject.quote(obj.toString());
                    webView.evaluateJavascript("window.__onNativeBtPrintResult && window.__onNativeBtPrintResult(" + quoted + ")", null);
                } catch (Exception ignored) {
                }
            }
        });
    }

    private boolean isLikelyThermalPrinter(String name, BluetoothDevice dev) {
        try {
            BluetoothClass btClass = dev.getBluetoothClass();
            if (btClass != null && btClass.getMajorDeviceClass() == BluetoothClass.Device.Major.IMAGING) {
                return true;
            }
        } catch (Exception ignored) {
        }
        String lower = (name == null ? "" : name).toLowerCase(Locale.US);
        String[] hints = new String[]{
                "printer", "print", "pt-", "pt210", "mtp", "pos", "xp-", "xprinter",
                "rpp", "thermal", "bt-p", "mht", "hoin", "goojprt", "deli", "bixolon",
                "epson", "star", "sunmi", "innerprinter", "qs-", "58mm", "80mm", "5802", "5805", "zj-"
        };
        for (String h : hints) {
            if (lower.contains(h)) return true;
        }
        return false;
    }

    private String listPairedBluetoothPrintersInternal() {
        JSONObject res = new JSONObject();
        try {
            BluetoothAdapter adapter = BluetoothAdapter.getDefaultAdapter();
            if (adapter == null) {
                res.put("ok", false);
                res.put("supported", false);
                res.put("bluetoothEnabled", false);
                res.put("permissionGranted", false);
                res.put("devices", new JSONArray());
                return res.toString();
            }
            boolean permOk = hasBtConnectPermInternal();
            res.put("supported", true);
            res.put("permissionGranted", permOk);
            if (!permOk) {
                res.put("ok", false);
                res.put("bluetoothEnabled", true);
                res.put("devices", new JSONArray());
                return res.toString();
            }
            boolean enabled = adapter.isEnabled();
            res.put("bluetoothEnabled", enabled);
            if (!enabled) {
                res.put("ok", false);
                res.put("devices", new JSONArray());
                return res.toString();
            }

            Set<BluetoothDevice> bonded = adapter.getBondedDevices();
            List<JSONObject> items = new ArrayList<>();
            if (bonded != null) {
                for (BluetoothDevice dev : bonded) {
                    if (dev == null) continue;
                    String addr = dev.getAddress();
                    if (addr == null || addr.isEmpty()) continue;
                    String name = dev.getName();
                    if (name == null || name.trim().isEmpty()) {
                        name = "Bluetooth Device (" + addr + ")";
                    }
                    boolean likely = isLikelyThermalPrinter(name, dev);
                    JSONObject item = new JSONObject();
                    item.put("name", name);
                    item.put("address", addr);
                    item.put("isPrinterLikely", likely);
                    items.add(item);
                }
            }
            Collections.sort(items, new Comparator<JSONObject>() {
                @Override
                public int compare(JSONObject a, JSONObject b) {
                    boolean pa = a.optBoolean("isPrinterLikely", false);
                    boolean pb = b.optBoolean("isPrinterLikely", false);
                    if (pa != pb) return pa ? -1 : 1;
                    return a.optString("name", "").compareToIgnoreCase(b.optString("name", ""));
                }
            });

            JSONArray arr = new JSONArray();
            for (JSONObject item : items) {
                arr.put(item);
            }
            res.put("ok", true);
            res.put("devices", arr);
            return res.toString();
        } catch (Exception e) {
            try {
                res.put("ok", false);
                res.put("error", e.getMessage() != null ? e.getMessage() : "Bluetooth query error");
                res.put("devices", new JSONArray());
            } catch (Exception ignored) {
            }
            return res.toString();
        }
    }

    private BluetoothSocket connectRfcommPrinterSocket(BluetoothAdapter adapter, BluetoothDevice device) throws Exception {
        try {
            if (adapter.isDiscovering()) {
                adapter.cancelDiscovery();
            }
        } catch (Exception ignored) {
        }

        Exception lastErr = null;
        // Attempt 1: Standard SPP RFCOMM UUID (00001101-0000-1000-8000-00805F9B34FB)
        try {
            BluetoothSocket s1 = device.createRfcommSocketToServiceRecord(SPP_UUID);
            s1.connect();
            return s1;
        } catch (Exception e1) {
            lastErr = e1;
        }

        // Attempt 2: Insecure SPP RFCOMM (used by many inexpensive PT-210 / MTP-2 thermal printer chips)
        try {
            BluetoothSocket s2 = device.createInsecureRfcommSocketToServiceRecord(SPP_UUID);
            s2.connect();
            return s2;
        } catch (Exception e2) {
            lastErr = e2;
        }

        // Attempt 3: Direct RFCOMM channel 1 reflection fallback (rescues MTK/JL chips when SDP lookup stalls)
        try {
            Method m = device.getClass().getMethod("createRfcommSocket", new Class[]{int.class});
            BluetoothSocket s3 = (BluetoothSocket) m.invoke(device, 1);
            if (s3 != null) {
                s3.connect();
                return s3;
            }
        } catch (Exception e3) {
            if (lastErr == null) lastErr = e3;
        }

        throw (lastErr != null ? lastErr : new Exception("Could not open RFCOMM socket to thermal printer."));
    }

    private void dispatchBluetoothEscPosPrint(final String reqId, final String macAddress, final String base64EscPos) {
        final String cleanMac = macAddress == null ? "" : macAddress.trim().toUpperCase(Locale.US);
        if (cleanMac.isEmpty() || !BluetoothAdapter.checkBluetoothAddress(cleanMac)) {
            notifyJsBtPrintResult(reqId, false, "", cleanMac, "Invalid Bluetooth printer address.");
            return;
        }
        final BluetoothAdapter adapter = BluetoothAdapter.getDefaultAdapter();
        if (adapter == null) {
            notifyJsBtPrintResult(reqId, false, "", cleanMac, "This device does not have Bluetooth hardware.");
            return;
        }
        if (!hasBtConnectPermInternal()) {
            pendingBtReqId = reqId;
            pendingBtMac = cleanMac;
            pendingBtBase64 = base64EscPos;
            requestBtPermissionInternal();
            return;
        }
        if (!adapter.isEnabled()) {
            pendingBtReqId = reqId;
            pendingBtMac = cleanMac;
            pendingBtBase64 = base64EscPos;
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    try {
                        Intent enableBt = new Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE);
                        startActivityForResult(enableBt, REQ_ENABLE_BT);
                    } catch (Exception e) {
                        notifyJsBtPrintResult(reqId, false, "", cleanMac, "Please turn ON Bluetooth in Phone Settings.");
                    }
                }
            });
            return;
        }
        if (btPrintInFlight) {
            notifyJsBtPrintResult(reqId, false, "", cleanMac, "Printer is currently busy printing — please wait 2 seconds.");
            return;
        }

        btPrintInFlight = true;
        new Thread(new Runnable() {
            @Override
            public void run() {
                BluetoothSocket socket = null;
                OutputStream os = null;
                String pName = cleanMac;
                try {
                    byte[] payload = Base64.decode(base64EscPos, Base64.DEFAULT);
                    if (payload == null || payload.length == 0) {
                        throw new Exception("Empty ESC/POS receipt data.");
                    }
                    BluetoothDevice device = adapter.getRemoteDevice(cleanMac);
                    try {
                        if (device.getName() != null && !device.getName().isEmpty()) {
                            pName = device.getName();
                        }
                    } catch (Exception ignored) {
                    }

                    socket = connectRfcommPrinterSocket(adapter, device);
                    os = socket.getOutputStream();

                    // Write in 512-byte paced chunks so 2KB-buffer 58mm printers (PT-210 / MTP-2) never overflow on QR bitmaps
                    int chunkSize = 512;
                    for (int offset = 0; offset < payload.length; offset += chunkSize) {
                        int len = Math.min(chunkSize, payload.length - offset);
                        os.write(payload, offset, len);
                        os.flush();
                        if (offset + len < payload.length) {
                            Thread.sleep(15);
                        }
                    }
                    os.flush();
                    Thread.sleep(380);

                    final String finalName = pName;
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            Toast.makeText(MainActivity.this, "Printed on " + finalName + "!", Toast.LENGTH_SHORT).show();
                        }
                    });
                    notifyJsBtPrintResult(reqId, true, pName, cleanMac, "");
                } catch (final Exception e) {
                    final String friendly = "Printer not reachable — check that " + pName + " is turned ON, loaded with paper, and within range.";
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            Toast.makeText(MainActivity.this, friendly, Toast.LENGTH_LONG).show();
                        }
                    });
                    notifyJsBtPrintResult(reqId, false, pName, cleanMac, friendly);
                } finally {
                    btPrintInFlight = false;
                    try { if (os != null) os.close(); } catch (Exception ignored) {}
                    try { if (socket != null) socket.close(); } catch (Exception ignored) {}
                }
            }
        }).start();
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
        if (manualCheck && !checkNetworkOnline()) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    Toast.makeText(MainActivity.this, "Connect to Wi-Fi or Mobile Data to check for updates.", Toast.LENGTH_SHORT).show();
                }
            });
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
                        final String body = readStream(conn.getInputStream());
                        JSONObject rel = new JSONObject(body);
                        final int remoteCode = rel.optInt("version_code", 0);
                        final String remoteName = rel.optString("version_name", "1.0." + remoteCode);
                        final String notes = rel.optString("release_notes", "New features and improvements are ready to install.");
                        final boolean force = rel.optBoolean("force_update", false);
                        final String updatedAt = rel.optString("updated_at", "");
                        final String broadcastKey = remoteCode + ":" + updatedAt;
                        final String dlPath = rel.optString("download_path", "/download-apk?v=" + remoteCode);
                        final String fullApkUrl = dlPath.startsWith("http") ? dlPath : (CLOUD_ORIGIN + dlPath);
                        final int installedCode = getInstalledVersionCodeInternal();

                        runOnUiThread(new Runnable() {
                            @Override
                            public void run() {
                                if (webView != null && pageLoaded) {
                                    webView.evaluateJavascript("window.__onNativeUpdateJson && window.__onNativeUpdateJson(" + JSONObject.quote(body) + ")", null);
                                }
                            }
                        });

                        if (remoteCode > installedCode) {
                            if (manualCheck || force || !broadcastKey.equals(dismissedNativeBroadcastKey)) {
                                showNativeUpdateDialog(remoteCode, remoteName, notes, force, fullApkUrl, broadcastKey);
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

    private void showNativeUpdateDialog(final int remoteCode, final String remoteName, final String notes, final boolean forceUpdate, final String apkUrl, final String broadcastKey) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (isFinishing() || apkDownloadInFlight) return;
                if (activeUpdateDialog != null && activeUpdateDialog.isShowing() && broadcastKey.equals(activeDialogBroadcastKey)) {
                    return;
                }
                if (activeUpdateDialog != null && activeUpdateDialog.isShowing()) {
                    try { activeUpdateDialog.dismiss(); } catch (Exception ignored) {}
                }

                activeDialogBroadcastKey = broadcastKey;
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
                            dismissedNativeBroadcastKey = broadcastKey;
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
        public boolean isBluetoothPrintSupported() {
            return BluetoothAdapter.getDefaultAdapter() != null;
        }

        @JavascriptInterface
        public boolean hasBluetoothPermission() {
            return hasBtConnectPermInternal();
        }

        @JavascriptInterface
        public void requestBluetoothPermission() {
            requestBtPermissionInternal();
        }

        @JavascriptInterface
        public String listPairedBluetoothPrinters() {
            return listPairedBluetoothPrintersInternal();
        }

        @JavascriptInterface
        public void openBluetoothSettings() {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    try {
                        Intent intent = new Intent(Settings.ACTION_BLUETOOTH_SETTINGS);
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(intent);
                    } catch (Exception e) {
                        Toast.makeText(MainActivity.this, "Open Phone Settings -> Bluetooth to pair your printer (PIN: 0000 or 1234).", Toast.LENGTH_LONG).show();
                    }
                }
            });
        }

        @JavascriptInterface
        public void enableBluetooth() {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    try {
                        BluetoothAdapter adapter = BluetoothAdapter.getDefaultAdapter();
                        if (adapter != null && !adapter.isEnabled()) {
                            Intent enableBt = new Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE);
                            startActivityForResult(enableBt, REQ_ENABLE_BT);
                        }
                    } catch (Exception e) {
                        openBluetoothSettings();
                    }
                }
            });
        }

        @JavascriptInterface
        public void printEscPosBluetoothAsync(String reqId, String macAddress, String base64EscPos) {
            dispatchBluetoothEscPosPrint(reqId, macAddress, base64EscPos);
        }

        @JavascriptInterface
        public void downloadApkUpdate(String apkUrl) {
            startInAppApkUpdate(apkUrl, "Latest");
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
