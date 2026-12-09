$ErrorActionPreference = "Stop"

$JAVA_HOME = "C:\Users\ACER\AppData\Local\Programs\Microsoft\jdk-17.0.10.7-hotspot"
$env:JAVA_HOME = $JAVA_HOME
$env:PATH = "$JAVA_HOME\bin;$env:PATH"

$SDK_DIR = "C:\Users\ACER\AppData\Local\Android\Sdk"
$BUILD_TOOLS = "$SDK_DIR\build-tools\35.0.0"
$PLATFORM_JAR = "$SDK_DIR\platforms\android-36\android.jar"

$AAPT2 = "$BUILD_TOOLS\aapt2.exe"
$D8 = "$BUILD_TOOLS\d8.bat"
$ZIPALIGN = "$BUILD_TOOLS\zipalign.exe"
$APKSIGNER = "$BUILD_TOOLS\apksigner.bat"
$JAVAC = "$JAVA_HOME\bin\javac.exe"
$JAR = "$JAVA_HOME\bin\jar.exe"
$KEYTOOL = "$JAVA_HOME\bin\keytool.exe"

$PROJECT_ROOT = "C:\Users\ACER\.gemini\antigravity\scratch\jb-laundry"
$APK_BUILD_ROOT = "$PROJECT_ROOT\android_apk_build"
$DIST_DIR = "$PROJECT_ROOT\dist"
Set-Location $APK_BUILD_ROOT

Write-Host "=== Step 1: Compiling LaundryExpress POS Android Resources with AAPT2 ===" -ForegroundColor Cyan
if (Test-Path "$APK_BUILD_ROOT\build") { Remove-Item -Recurse -Force "$APK_BUILD_ROOT\build" }
New-Item -ItemType Directory -Force -Path "$APK_BUILD_ROOT\build\classes" | Out-Null
New-Item -ItemType Directory -Force -Path $DIST_DIR | Out-Null

& $AAPT2 compile --dir "$APK_BUILD_ROOT\res" -o "$APK_BUILD_ROOT\build\resources.zip"
if ($LASTEXITCODE -ne 0) { throw "AAPT2 resource compile failed!" }

Write-Host "=== Step 2: Linking Manifest, Assets & Resources ===" -ForegroundColor Cyan
& $AAPT2 link -I $PLATFORM_JAR --manifest "$APK_BUILD_ROOT\AndroidManifest.xml" -A "$APK_BUILD_ROOT\assets" -o "$APK_BUILD_ROOT\build\unaligned.apk" --java "$APK_BUILD_ROOT\src" "$APK_BUILD_ROOT\build\resources.zip" --auto-add-overlay
if ($LASTEXITCODE -ne 0) { throw "AAPT2 link failed!" }

Write-Host "=== Step 3: Compiling Native Android Java Sources (JDK 17) ===" -ForegroundColor Cyan
$javaFiles = Get-ChildItem -Path "$APK_BUILD_ROOT\src" -Filter "*.java" -Recurse | Select-Object -ExpandProperty FullName
& $JAVAC -source 11 -target 11 -encoding UTF-8 -d "$APK_BUILD_ROOT\build\classes" -cp $PLATFORM_JAR $javaFiles
if ($LASTEXITCODE -ne 0) { throw "JAVAC failed!" }

Write-Host "=== Step 4: Dexing Bytecode with D8 ===" -ForegroundColor Cyan
$classFiles = Get-ChildItem -Path "$APK_BUILD_ROOT\build\classes" -Filter "*.class" -Recurse | Select-Object -ExpandProperty FullName
& $D8 --min-api 24 --output "$APK_BUILD_ROOT\build" --lib $PLATFORM_JAR $classFiles
if ($LASTEXITCODE -ne 0) { throw "D8 dexing failed!" }

Write-Host "=== Step 5: Packaging classes.dex into APK ===" -ForegroundColor Cyan
Set-Location "$APK_BUILD_ROOT\build"
& $JAR -uf "$APK_BUILD_ROOT\build\unaligned.apk" "classes.dex"
if ($LASTEXITCODE -ne 0) { throw "JAR add classes.dex failed!" }
Set-Location $APK_BUILD_ROOT

Write-Host "=== Step 6: Zipaligning APK ===" -ForegroundColor Cyan
& $ZIPALIGN -f -p 4 "$APK_BUILD_ROOT\build\unaligned.apk" "$APK_BUILD_ROOT\build\aligned.apk"
if ($LASTEXITCODE -ne 0) { throw "Zipalign failed!" }

Write-Host "=== Step 7: Generating JB Technologies Release Keystore ===" -ForegroundColor Cyan
$KEYSTORE = "$APK_BUILD_ROOT\jblaundry.keystore"
if (-not (Test-Path $KEYSTORE)) {
    & $KEYTOOL -genkeypair -keystore $KEYSTORE -storepass "jblaundry2026" -alias "jblaundry" -keypass "jblaundry2026" -dname "CN=LaundryExpress POS, OU=Mobile, O=JB Technologies LLC, L=Manila, S=NCR, C=PH" -validity 10000 -keyalg RSA -keysize 2048
}

Write-Host "=== Step 8: Signing APK (v1 + v2 + v3 Schemes) ===" -ForegroundColor Cyan
$FINAL_APK = "$DIST_DIR\JBLaundry.apk"
& $APKSIGNER sign --ks $KEYSTORE --ks-pass "pass:jblaundry2026" --ks-key-alias "jblaundry" --key-pass "pass:jblaundry2026" --out $FINAL_APK "$APK_BUILD_ROOT\build\aligned.apk"
if ($LASTEXITCODE -ne 0) { throw "APKSIGNER failed!" }

Write-Host "=== Step 9: Verifying APK Cryptographic Signature ===" -ForegroundColor Cyan
& $APKSIGNER verify --verbose $FINAL_APK
if ($LASTEXITCODE -ne 0) { throw "APK signature verification failed!" }

Write-Host "=== Step 10: Copying LaundryExpressPOS.apk to Downloads Folder ===" -ForegroundColor Cyan
$DOWNLOADS_APK = "C:\Users\ACER\Downloads\LaundryExpressPOS.apk"
$DOWNLOADS_LEGACY_APK = "C:\Users\ACER\Downloads\JBLaundry.apk"
Copy-Item $FINAL_APK -Destination $DOWNLOADS_APK -Force
Copy-Item $FINAL_APK -Destination $DOWNLOADS_LEGACY_APK -Force

$apkSizeKb = [math]::Round((Get-Item $FINAL_APK).Length / 1KB, 2)
Write-Host "SUCCESS! Signed LaundryExpressPOS.apk built ($apkSizeKb KB)" -ForegroundColor Green
Write-Host "1) $FINAL_APK" -ForegroundColor Green
Write-Host "2) $DOWNLOADS_APK" -ForegroundColor Green
