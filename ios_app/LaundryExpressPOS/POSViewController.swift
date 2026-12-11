import Foundation
import UIKit
import WebKit
import Network
import MessageUI
import CoreBluetooth

final class POSViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, MFMessageComposeViewControllerDelegate, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let cloudOrigin = "https://jb-laundry-cloud.onrender.com"
    private static let stateKey = "jb_laundry_v1_state"

    private var webView: WKWebView!
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.jbtechnologies.jblaundry.network")
    private var isNetworkOnline: Bool = true
    private var pageLoaded: Bool = false

    // CoreBluetooth BLE ESC/POS Thermal Printer Engine (works with Dual-Mode BLE 58mm/80mm printers like PT-210, MTP-2, Xprinter)
    private var centralManager: CBCentralManager?
    private var discoveredPeripherals: [String: CBPeripheral] = [:]
    private var activePrinterPeripheral: CBPeripheral?
    private var pendingBleReqId: String = ""
    private var pendingBleTargetId: String = ""
    private var pendingBleData: Data?
    private var blePrintDispatched: Bool = false

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 3.0 / 255.0, green: 105.0 / 255.0, blue: 161.0 / 255.0, alpha: 1.0)

        setupWebView()
        startNetworkMonitor()
        loadPOSApplication()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    deinit {
        pathMonitor.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Persistent Local File Vault (Application Support)

    private func appSupportDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("LaundryExpressPOS", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func stateFileURL(for key: String) -> URL {
        let safeKey = key.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return appSupportDirectory().appendingPathComponent("\(safeKey).json")
    }

    private func cachedCloudHtmlURL() -> URL {
        return appSupportDirectory().appendingPathComponent("cached_cloud_jblaundry.html")
    }

    private func loadPersistedState(key: String) -> String {
        let url = stateFileURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    private func savePersistedState(key: String, value: String) {
        let url = stateFileURL(for: key)
        if let data = value.data(using: .utf8) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    private func installedVersionCode() -> Int {
        if let raw = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
           let num = Int(raw) {
            return num
        }
        return 16
    }

    private func installedVersionName() -> String {
        return (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.16"
    }

    // MARK: - WKWebView & Native JS Bridge Setup

    private func buildBootstrapUserScript() -> WKUserScript {
        let initialState = loadPersistedState(key: Self.stateKey)
        let stateJsonData = (try? JSONSerialization.data(withJSONObject: [Self.stateKey: initialState])) ?? Data("{}".utf8)
        let stateMapLiteral = String(data: stateJsonData, encoding: .utf8) ?? "{}"
        let vCode = installedVersionCode()
        let vName = installedVersionName()
        let onlineStr = isNetworkOnline ? "true" : "false"

        let js = """
        (function() {
          window.__JB_IOS_NATIVE__ = true;
          window.__JBIOS_STATE_CACHE__ = \(stateMapLiteral);
          window.__JBIOS_ONLINE__ = \(onlineStr);
          window.__JBIOS_VER_CODE__ = \(vCode);
          window.__JBIOS_VER_NAME__ = "\(vName)";
          window.__JBIOS_BT_ON__ = true;
          window.__JBIOS_BLE_DEVICES__ = [];

          function postNative(action, payload) {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.jbios) {
                window.webkit.messageHandlers.jbios.postMessage(Object.assign({ action: action }, payload || {}));
              }
            } catch (e) {}
          }

          window.JBAndroid = {
            loadState: function(key) {
              return (window.__JBIOS_STATE_CACHE__ && window.__JBIOS_STATE_CACHE__[key]) || "";
            },
            saveState: function(key, val) {
              if (!window.__JBIOS_STATE_CACHE__) window.__JBIOS_STATE_CACHE__ = {};
              window.__JBIOS_STATE_CACHE__[key] = String(val || "");
              postNative("saveState", { key: String(key || ""), value: String(val || "") });
            },
            getInstalledVersionCode: function() {
              return Number(window.__JBIOS_VER_CODE__) || 16;
            },
            getInstalledVersionName: function() {
              return String(window.__JBIOS_VER_NAME__ || "1.0.16");
            },
            isNetworkConnected: function() {
              return !!window.__JBIOS_ONLINE__;
            },
            httpRequestAsync: function(reqId, method, url, headersJson, body) {
              postNative("httpRequestAsync", {
                reqId: String(reqId || ""),
                method: String(method || "GET"),
                url: String(url || ""),
                headersJson: String(headersJson || "{}"),
                body: String(body || "")
              });
            },
            printCurrentView: function(jobName) {
              postNative("printCurrentView", { jobName: String(jobName || "LaundryExpress_POS_Receipt") });
            },
            isBluetoothPrintSupported: function() {
              return true;
            },
            hasBluetoothPermission: function() {
              return true;
            },
            requestBluetoothPermission: function() {
              postNative("scanBlePrinters", {});
            },
            scanBlePrinters: function() {
              postNative("scanBlePrinters", {});
            },
            listPairedBluetoothPrinters: function() {
              return JSON.stringify({
                ok: true,
                supported: true,
                isBleMode: true,
                bluetoothEnabled: window.__JBIOS_BT_ON__ !== false,
                permissionGranted: true,
                devices: window.__JBIOS_BLE_DEVICES__ || []
              });
            },
            openBluetoothSettings: function() {
              postNative("scanBlePrinters", {});
            },
            printEscPosBluetoothAsync: function(reqId, address, base64EscPos) {
              postNative("printEscPosBluetoothAsync", {
                reqId: String(reqId || ""),
                address: String(address || ""),
                base64EscPos: String(base64EscPos || "")
              });
            },
            openSms: function(phoneNumber, message) {
              postNative("openSms", { phone: String(phoneNumber || ""), message: String(message || "") });
            },
            openWhatsApp: function(phoneDigits, message) {
              postNative("openWhatsApp", { phone: String(phoneDigits || ""), message: String(message || "") });
            },
            saveAndShareExcel: function(fileName, base64Xlsx) {
              postNative("saveAndShareExcel", { fileName: String(fileName || "Orders_Summary.xlsx"), base64Xlsx: String(base64Xlsx || "") });
            },
            shareText: function(subject, body) {
              postNative("shareText", { subject: String(subject || ""), body: String(body || "") });
            },
            showToast: function(msg) {
              postNative("showToast", { message: String(msg || "") });
            },
            applyIosLiveUpdate: function() {
              postNative("applyIosLiveUpdate", {});
            }
          };
          window.JBiOS = window.JBAndroid;
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    private func setupWebView() {
        let contentController = WKUserContentController()
        contentController.addUserScript(buildBootstrapUserScript())
        contentController.add(self, name: "jbios")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.scrollView.bounces = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.isOpaque = true
        wv.backgroundColor = UIColor(red: 248.0 / 255.0, green: 250.0 / 255.0, blue: 252.0 / 255.0, alpha: 1.0)

        view.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: view.topAnchor),
            wv.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            wv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        self.webView = wv
    }

    private func loadPOSApplication() {
        let otaCached = cachedCloudHtmlURL()
        if FileManager.default.fileExists(atPath: otaCached.path),
           let html = try? String(contentsOf: otaCached, encoding: .utf8),
           html.contains("LaundryExpress POS") {
            webView.loadHTMLString(html, baseURL: URL(string: Self.cloudOrigin))
            return
        }

        if let bundledURL = Bundle.main.url(forResource: "jblaundry", withExtension: "html"),
           let html = try? String(contentsOf: bundledURL, encoding: .utf8) {
            webView.loadHTMLString(html, baseURL: URL(string: Self.cloudOrigin))
        } else if let remoteURL = URL(string: "\(Self.cloudOrigin)/ios") {
            webView.load(URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        }
    }

    // MARK: - Network Monitoring (Zero-Touch Auto-Sync)

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self = self else { return }
            let online = (path.status == .satisfied)
            self.isNetworkOnline = online
            DispatchQueue.main.async {
                guard self.pageLoaded, let wv = self.webView else { return }
                wv.evaluateJavaScript("window.__JBIOS_ONLINE__ = \(online ? "true" : "false");", completionHandler: nil)
                if online {
                    wv.evaluateJavaScript("window.__onNativeNetworkOnline && window.__onNativeNetworkOnline();", completionHandler: nil)
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    @objc private func appDidBecomeActive() {
        guard pageLoaded, let wv = webView else { return }
        wv.evaluateJavaScript("window.__onNativeNetworkOnline && window.__onNativeNetworkOnline();", completionHandler: nil)
    }

    // MARK: - WKNavigationDelegate & WKUIDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        if isNetworkOnline {
            webView.evaluateJavaScript("window.__onNativeNetworkOnline && window.__onNativeNetworkOnline();", completionHandler: nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if let url = navigationAction.request.url {
            let scheme = (url.scheme ?? "").lowercased()
            if ["sms", "tel", "whatsapp", "mailto", "rawbt"].contains(scheme) || url.host == "wa.me" {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: "LaundryExpress POS", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(title: "Confirm", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "Confirm", style: .destructive) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let alert = UIAlertController(title: "LaundryExpress POS", message: prompt, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert, animated: true)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "jbios",
              let dict = message.body as? [String: Any],
              let action = dict["action"] as? String else {
            return
        }

        switch action {
        case "saveState":
            let key = (dict["key"] as? String) ?? Self.stateKey
            let val = (dict["value"] as? String) ?? ""
            savePersistedState(key: key, value: val)

        case "httpRequestAsync":
            handleHttpRequestAsync(dict)

        case "printCurrentView":
            let jobName = (dict["jobName"] as? String) ?? "LaundryExpress_POS_Receipt"
            handleAirPrint(jobName: jobName)

        case "scanBlePrinters":
            startBlePrinterScan()

        case "printEscPosBluetoothAsync":
            let reqId = (dict["reqId"] as? String) ?? ""
            let addr = (dict["address"] as? String) ?? ""
            let b64 = (dict["base64EscPos"] as? String) ?? ""
            handleBleEscPosPrint(reqId: reqId, targetUuid: addr, base64EscPos: b64)

        case "openSms":
            let phone = (dict["phone"] as? String) ?? ""
            let text = (dict["message"] as? String) ?? ""
            handleOpenSms(phone: phone, body: text)

        case "openWhatsApp":
            let phone = (dict["phone"] as? String) ?? ""
            let text = (dict["message"] as? String) ?? ""
            handleOpenWhatsApp(phone: phone, body: text)

        case "saveAndShareExcel":
            let fileName = (dict["fileName"] as? String) ?? "Orders_Summary.xlsx"
            let b64 = (dict["base64Xlsx"] as? String) ?? ""
            handleSaveAndShareExcel(fileName: fileName, base64Xlsx: b64)

        case "shareText":
            let subject = (dict["subject"] as? String) ?? "LaundryExpress POS"
            let body = (dict["body"] as? String) ?? ""
            handleShareItems([body], subject: subject)

        case "showToast":
            let msg = (dict["message"] as? String) ?? ""
            showNativeToast(msg)

        case "applyIosLiveUpdate":
            handleIosLiveOtaUpdate()

        default:
            break
        }
    }

    // MARK: - Native Actions (HTTP, AirPrint, SMS, WhatsApp, Excel Share, OTA)

    private func handleHttpRequestAsync(_ dict: [String: Any]) {
        let reqId = (dict["reqId"] as? String) ?? ""
        let method = ((dict["method"] as? String) ?? "GET").uppercased()
        let urlStr = (dict["url"] as? String) ?? ""
        let headersJson = (dict["headersJson"] as? String) ?? "{}"
        let bodyStr = (dict["body"] as? String) ?? ""

        guard let url = URL(string: urlStr) else {
            resolveNativeHttp(reqId: reqId, status: 0, body: "", error: "Invalid URL")
            return
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 48.0)
        request.httpMethod = method
        if let hData = headersJson.data(using: .utf8),
           let hMap = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
            for (k, v) in hMap {
                request.setValue(String(describing: v), forHTTPHeaderField: k)
            }
        }
        if method != "GET" && method != "HEAD" && !bodyStr.isEmpty {
            request.httpBody = bodyStr.data(using: .utf8)
        }

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            if let error = error {
                self?.resolveNativeHttp(reqId: reqId, status: 0, body: "", error: error.localizedDescription)
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            self?.resolveNativeHttp(reqId: reqId, status: status, body: text, error: "")
        }.resume()
    }

    private func resolveNativeHttp(reqId: String, status: Int, body: String, error: String) {
        let payload: [String: Any] = [
            "reqId": reqId,
            "status": status,
            "body": body,
            "error": error
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let jsonStr = String(data: data, encoding: .utf8) else { return }

        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__resolveNativeHttp && window.__resolveNativeHttp(\(jsonStr));", completionHandler: nil)
        }
    }

    private func handleAirPrint(jobName: String) {
        let printInfo = UIPrintInfo(dictionary: nil)
        printInfo.jobName = jobName.isEmpty ? "LaundryExpress_POS_Receipt" : jobName
        printInfo.outputType = .general

        let controller = UIPrintInteractionController.shared
        controller.printInfo = printInfo
        controller.printFormatter = webView.viewPrintFormatter()
        controller.present(animated: true, completionHandler: nil)
    }

    // MARK: - CoreBluetooth BLE ESC/POS Thermal Printing

    private func ensureCentralManager() {
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: .main)
        }
    }

    private func isLikelyBlePrinterName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let hints = ["printer", "print", "pt-", "pt210", "mtp", "pos", "xp-", "xprinter", "rpp", "thermal", "bt-p", "mht", "hoin", "goojprt", "deli", "bixolon", "epson", "star", "58mm", "80mm", "zj-"]
        for h in hints {
            if lower.contains(h) { return true }
        }
        return false
    }

    private func pushBleDeviceListToJs() {
        var rows: [[String: Any]] = []
        for (uuid, p) in discoveredPeripherals {
            let nm = (p.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if nm.isEmpty { continue }
            rows.append([
                "name": nm,
                "address": uuid,
                "isPrinterLikely": isLikelyBlePrinterName(nm)
            ])
        }
        rows.sort { a, b in
            let la = (a["isPrinterLikely"] as? Bool) ?? false
            let lb = (b["isPrinterLikely"] as? Bool) ?? false
            if la != lb { return la && !lb }
            return ((a["name"] as? String) ?? "") < ((b["name"] as? String) ?? "")
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows),
              let jsonStr = String(data: data, encoding: .utf8) else { return }
        let btOn = (centralManager?.state == .poweredOn) ? "true" : "false"
        webView?.evaluateJavaScript(
            "window.__JBIOS_BT_ON__ = \(btOn); window.__JBIOS_BLE_DEVICES__ = \(jsonStr); window.__onNativeBtStateChanged && window.__onNativeBtStateChanged();",
            completionHandler: nil
        )
    }

    private func startBlePrinterScan() {
        ensureCentralManager()
        guard let cm = centralManager else { return }
        if cm.state == .poweredOn {
            showNativeToast("Scanning for nearby Bluetooth BLE thermal printers...")
            cm.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                self?.centralManager?.stopScan()
                self?.pushBleDeviceListToJs()
            }
        } else {
            pushBleDeviceListToJs()
        }
    }

    private func notifyJsBlePrintResult(reqId: String, ok: Bool, printerName: String, address: String, error: String) {
        let payload: [String: Any] = [
            "reqId": reqId,
            "ok": ok,
            "printerName": printerName,
            "address": address,
            "error": error
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let jsonStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__onNativeBtPrintResult && window.__onNativeBtPrintResult(\(jsonStr));", completionHandler: nil)
        }
    }

    private func handleBleEscPosPrint(reqId: String, targetUuid: String, base64EscPos: String) {
        guard let rawData = Data(base64Encoded: base64EscPos, options: .ignoreUnknownCharacters), !rawData.isEmpty else {
            notifyJsBlePrintResult(reqId: reqId, ok: false, printerName: "", address: targetUuid, error: "Empty ESC/POS receipt data.")
            return
        }
        ensureCentralManager()
        guard let cm = centralManager, cm.state == .poweredOn else {
            notifyJsBlePrintResult(reqId: reqId, ok: false, printerName: "", address: targetUuid, error: "Please turn ON Bluetooth on your iPhone/iPad.")
            return
        }

        var target = discoveredPeripherals[targetUuid]
        if target == nil, let parsedUuid = UUID(uuidString: targetUuid) {
            let retrieved = cm.retrievePeripherals(withIdentifiers: [parsedUuid])
            if let first = retrieved.first {
                discoveredPeripherals[targetUuid] = first
                target = first
            }
        }

        guard let peripheral = target else {
            startBlePrinterScan()
            notifyJsBlePrintResult(reqId: reqId, ok: false, printerName: "", address: targetUuid, error: "Scanning for Bluetooth printer — select your printer from the list.")
            return
        }

        pendingBleReqId = reqId
        pendingBleTargetId = targetUuid
        pendingBleData = rawData
        blePrintDispatched = false
        activePrinterPeripheral = peripheral
        peripheral.delegate = self
        cm.stopScan()
        cm.connect(peripheral, options: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
                self?.centralManager?.stopScan()
                self?.pushBleDeviceListToJs()
            }
        } else {
            pushBleDeviceListToJs()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return }
        let key = peripheral.identifier.uuidString
        discoveredPeripherals[key] = peripheral
        pushBleDeviceListToJs()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if !pendingBleReqId.isEmpty {
            let rId = pendingBleReqId
            pendingBleReqId = ""
            pendingBleData = nil
            notifyJsBlePrintResult(reqId: rId, ok: false, printerName: peripheral.name ?? "Printer", address: peripheral.identifier.uuidString, error: "Could not connect to Bluetooth printer.")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for svc in services {
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard !blePrintDispatched,
              let data = pendingBleData,
              let chars = service.characteristics else { return }

        let preferredCharUuids: Set<String> = ["2AF1", "FF02", "FFE1", "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F", "49535343-8841-43F4-A8D4-ECBE34729BB3"]
        var chosen: CBCharacteristic?
        for ch in chars {
            let u = ch.uuid.uuidString.uppercased()
            if preferredCharUuids.contains(u) && (ch.properties.contains(.writeWithoutResponse) || ch.properties.contains(.write)) {
                chosen = ch
                break
            }
        }
        if chosen == nil {
            for ch in chars where (ch.properties.contains(.writeWithoutResponse) || ch.properties.contains(.write)) {
                chosen = ch
                break
            }
        }
        guard let writeChar = chosen else { return }

        blePrintDispatched = true
        let rId = pendingBleReqId
        let pName = peripheral.name ?? "BLE Printer"
        let pAddr = peripheral.identifier.uuidString
        pendingBleReqId = ""
        pendingBleData = nil

        let writeType: CBCharacteristicWriteType = writeChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let maxChunk = max(20, min(140, peripheral.maximumWriteValueLength(for: writeType)))
        var offset = 0
        var chunks: [Data] = []
        while offset < data.count {
            let end = min(offset + maxChunk, data.count)
            chunks.append(data.subdata(in: offset..<end))
            offset = end
        }

        func sendNext(_ idx: Int) {
            if idx >= chunks.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    if let cm = self?.centralManager {
                        cm.cancelPeripheralConnection(peripheral)
                    }
                    self?.showNativeToast("Printed on \(pName)!")
                    self?.notifyJsBlePrintResult(reqId: rId, ok: true, printerName: pName, address: pAddr, error: "")
                }
                return
            }
            peripheral.writeValue(chunks[idx], for: writeChar, type: writeType)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.018) {
                sendNext(idx + 1)
            }
        }
        sendNext(0)
    }

    private func handleOpenSms(phone: String, body: String) {
        let cleanPhone = phone.replacingOccurrences(of: "[^0-9+]", with: "", options: .regularExpression)
        if MFMessageComposeViewController.canSendText() {
            let composer = MFMessageComposeViewController()
            composer.messageComposeDelegate = self
            if !cleanPhone.isEmpty {
                composer.recipients = [cleanPhone]
            }
            composer.body = body
            present(composer, animated: true)
            return
        }
        let encoded = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let smsURL = URL(string: "sms:\(cleanPhone)&body=\(encoded)") {
            UIApplication.shared.open(smsURL, options: [:], completionHandler: nil)
        }
    }

    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        controller.dismiss(animated: true) { [weak self] in
            if result == .sent {
                self?.showNativeToast("SMS sent!")
            }
        }
    }

    private func handleOpenWhatsApp(phone: String, body: String) {
        let digits = phone.replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression)
        let encoded = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let appUrlStr = digits.isEmpty ? "whatsapp://send?text=\(encoded)" : "whatsapp://send?phone=\(digits)&text=\(encoded)"
        if let appURL = URL(string: appUrlStr), UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL, options: [:], completionHandler: nil)
            return
        }
        let webUrlStr = digits.isEmpty ? "https://wa.me/?text=\(encoded)" : "https://wa.me/\(digits)?text=\(encoded)"
        if let webURL = URL(string: webUrlStr) {
            UIApplication.shared.open(webURL, options: [:], completionHandler: nil)
        }
    }

    private func handleSaveAndShareExcel(fileName: String, base64Xlsx: String) {
        var cleanName = fileName.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        if cleanName.isEmpty { cleanName = "Orders_Summary.xlsx" }
        if !cleanName.lowercased().hasSuffix(".xlsx") { cleanName += ".xlsx" }

        guard let xlsxData = Data(base64Encoded: base64Xlsx, options: .ignoreUnknownCharacters) else {
            showNativeToast("Excel export failed: invalid data")
            return
        }

        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let fileURL = docsDir.appendingPathComponent(cleanName)
        do {
            try xlsxData.write(to: fileURL, options: [.atomic])
            handleShareItems([fileURL], subject: cleanName)
        } catch {
            showNativeToast("Could not write Excel file: \(error.localizedDescription)")
        }
    }

    private func handleShareItems(_ items: [Any], subject: String) {
        let activityVC = UIActivityViewController(activityItems: items, applicationActivities: nil)
        activityVC.setValue(subject, forKey: "subject")
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = self.view
            popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        present(activityVC, animated: true)
    }

    private func handleIosLiveOtaUpdate() {
        guard let url = URL(string: "\(Self.cloudOrigin)/ios?t=\(Int(Date().timeIntervalSince1970))") else { return }
        showNativeToast("Downloading latest LaundryExpress POS update...")
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("text/html", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if err == nil, code == 200, let data = data,
               let html = String(data: data, encoding: .utf8),
               html.contains("LaundryExpress POS") {
                try? data.write(to: self.cachedCloudHtmlURL(), options: [.atomic])
                DispatchQueue.main.async {
                    self.showNativeToast("Update installed! Reloading...")
                    self.webView.loadHTMLString(html, baseURL: URL(string: Self.cloudOrigin))
                }
            } else {
                DispatchQueue.main.async {
                    self.showNativeToast("Could not download update — check internet connection.")
                }
            }
        }.resume()
    }

    private func showNativeToast(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return }

        let label = UILabel()
        label.text = "  \(trimmed)  "
        label.textColor = .white
        label.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        label.numberOfLines = 2
        label.textAlignment = .center
        label.backgroundColor = UIColor(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0, alpha: 0.94)
        label.layer.cornerRadius = 18
        label.layer.masksToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -76),
            label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.9),
            label.heightAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])

        label.alpha = 0
        UIView.animate(withDuration: 0.2, animations: {
            label.alpha = 1
        }) { _ in
            UIView.animate(withDuration: 0.25, delay: 2.6, options: [], animations: {
                label.alpha = 0
            }) { _ in
                label.removeFromSuperview()
            }
        }
    }
}
