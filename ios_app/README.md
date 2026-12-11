# LaundryExpress POS — Dedicated iOS Application (iPhone & iPad)

LaundryExpress POS provides **two official ways** to run as a dedicated full-screen iOS app on any **iPhone** or **iPad** (iOS / iPadOS 15+):

---

## Option 1: Instant Full-Screen iPhone / iPad App ($0 Apple Developer Fee — Recommended)

Every iPhone and iPad can install the dedicated standalone iOS app directly from your live cloud server in **10 seconds** without needing an Apple $99/year Developer Account, App Store review, or a Mac computer:

1. Open **Safari** on the iPhone or iPad and visit:
   `https://jb-laundry-cloud.onrender.com/ios`
2. Tap the **Share** button (`⬆️` at the bottom of Safari on iPhone, or top-right on iPad).
3. Scroll down and tap **Add to Home Screen** → tap **Add**.
4. Launch **LaundryExpress** from your iPhone/iPad Home Screen!

### What works in Standalone Home Screen Mode:
- **100% Full-Screen Native iOS Layout** (no Safari address bar, automatic Notch / Dynamic Island & Home Indicator safe areas, no input auto-zoom).
- **100% Offline POS Operation** powered by `/ios-sw.js` Service Worker + persistent device storage.
- **Zero-Touch Cloud Auto-Sync** for Owner & Staff accounts, Multi-Store Switching, and Owner View Locks.
- **AirPrint & Bluetooth/Wi-Fi Thermal / PDF Receipts** (`58mm` & `80mm`) + scannable **Live QR Digital Receipts**.
- **Native iOS Messages (`sms:`) & WhatsApp Receipts** for both saved and Walk-in customers.
- **Native iOS Share Sheet Excel (`.xlsx`) Export** directly to Apple **Files**, AirDrop, Mail, or Numbers.
- **Automatic In-App Updates** whenever a new release is deployed.

---

## Option 2: Native Swift / Xcode iOS `.ipa` Application (`ios_app/`)

For **Apple App Store / TestFlight** distribution or direct `.ipa` sideloading (**Sideloadly / AltStore / Apple Configurator 2**):

### Architecture (`ios_app/`)
- `LaundryExpressPOS/AppDelegate.swift` — Native UIKit lifecycle & full-screen window bootstrap.
- `LaundryExpressPOS/POSViewController.swift` — Native `WKWebView` container implementing the `window.JBiOS` / `window.JBAndroid` native Swift bridge:
  - **Persistent File Vault:** Atomic JSON persistence inside iOS `Application Support/LaundryExpressPOS/` (never evicted by Safari cache cleanup).
  - **Real-Time Network Monitor:** Apple `NWPathMonitor` triggers instant cloud auto-sync as soon as Wi-Fi or 4G/5G reconnects.
  - **Native AirPrint:** `UIPrintInteractionController` prints `58mm`/`80mm` receipts directly to AirPrint printers or PDF.
  - **Native SMS Composer:** `MFMessageComposeViewController` pre-fills customer mobile numbers & itemized receipts.
  - **Native Excel Share Sheet:** Writes `.xlsx` files to Documents and opens `UIActivityViewController` (with iPad popover support).
  - **Live Cloud OTA UI Sync:** Downloads and caches updated POS UI releases on demand without reinstalling the `.ipa`.
- `LaundryExpressPOS/Assets.xcassets/AppIcon.appiconset` — Opaque 24-bit RGB Apple App Store & Home Screen icons (`120px`, `152px`, `167px`, `180px`, `1024px`).
- `sync_ios_assets.py` — Automatically invoked by `build_production_apk.ps1` so Android and iOS versions (`CFBundleShortVersionString` / `CFBundleVersion`) stay 100% synchronized.

### Automated `.ipa` Build (No Mac Required)
Every `git push` to `main` automatically triggers **`.github/workflows/build_ios_ipa.yml`** on GitHub's macOS Xcode runner and produces **`LaundryExpressPOS-iOS.ipa`**:
1. Open your GitHub repository → **Actions** tab → **Build Dedicated iOS Application (.ipa)**.
2. Click the latest green workflow run and download **`LaundryExpressPOS-iOS-IPA`** (`LaundryExpressPOS-iOS.ipa`).
3. Install onto any iPhone/iPad using **Sideloadly** (Windows/macOS, free Apple ID) or sign with your Apple Developer Certificate for **TestFlight / App Store Connect**.

### Building Locally on a Mac with Xcode
```bash
python3 ios_app/sync_ios_assets.py
open ios_app/LaundryExpressPOS.xcodeproj
```
Select your **Signing Team** under **Signing & Capabilities** in Xcode, choose your connected iPhone/iPad (or **Any iOS Device** → **Product → Archive**), and press **Run (`⌘R`)**.
