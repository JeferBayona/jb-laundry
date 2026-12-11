param(
    [Parameter(Mandatory = $true)]
    [string]$CloudUrl,

    [switch]$BumpVersion,

    [string]$ReleaseNotes = "",

    [switch]$ForceUpdate,

    [switch]$DevTestMode
)

$ErrorActionPreference = "Stop"

$projectRoot = "C:\Users\ACER\.gemini\antigravity\scratch\jb-laundry"
$releaseJsonPath = "$projectRoot\app_release.json"
$manifestPath = "$projectRoot\android_apk_build\AndroidManifest.xml"
$htmlPath = "$projectRoot\android_apk_build\assets\jblaundry.html"

# 1. Load & optionally increment app version
$rel = Get-Content -Path $releaseJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
$verCode = [int]$rel.version_code
$verName = [string]$rel.version_name

if ($BumpVersion) {
    $verCode = $verCode + 1
    $verName = "1.0.$verCode"
    $rel.version_code = $verCode
    $rel.version_name = $verName
}
if ($ReleaseNotes.Trim() -ne "") {
    $rel.release_notes = $ReleaseNotes.Trim()
}
if ($PSBoundParameters.ContainsKey('ForceUpdate')) {
    $rel.force_update = [bool]$ForceUpdate
}

$relJsonOut = $rel | ConvertTo-Json -Depth 4
[System.IO.File]::WriteAllText($releaseJsonPath, $relJsonOut, (New-Object System.Text.UTF8Encoding($false)))

# 2. Sync versionCode & versionName into AndroidManifest.xml (ensures smooth Android in-place upgrade)
$manifest = Get-Content -Path $manifestPath -Raw -Encoding UTF8
$manifest = [regex]::Replace($manifest, 'android:versionCode="\d+"', "android:versionCode=`"$verCode`"")
$manifest = [regex]::Replace($manifest, 'android:versionName="[^"]+"', "android:versionName=`"$verName`"")
[System.IO.File]::WriteAllText($manifestPath, $manifest, (New-Object System.Text.UTF8Encoding($false)))

# 3. Normalize URL & inject version + SaaS mode into jblaundry.html
$cleanUrl = $CloudUrl.Trim().TrimEnd('/')
if (-not $cleanUrl.EndsWith('/api/v1')) {
    $apiUrl = "$cleanUrl/api/v1"
} else {
    $apiUrl = $cleanUrl
}
$prodBool = if ($DevTestMode) { "false" } else { "true" }

$html = Get-Content -Path $htmlPath -Raw -Encoding UTF8
$html = [regex]::Replace($html, '/\*__VER_CODE__\*/[\s\S]*?/\*__END_VER_CODE__\*/', "/*__VER_CODE__*/ $verCode /*__END_VER_CODE__*/")
$html = [regex]::Replace($html, '/\*__VER_NAME__\*/[\s\S]*?/\*__END_VER_NAME__\*/', "/*__VER_NAME__*/ `"$verName`" /*__END_VER_NAME__*/")
$html = [regex]::Replace($html, '/\*__PROD_MODE__\*/[\s\S]*?/\*__END_PROD_MODE__\*/', "/*__PROD_MODE__*/ $prodBool /*__END_PROD_MODE__*/")
$html = [regex]::Replace($html, '/\*__CLOUD_URL__\*/[\s\S]*?/\*__END_CLOUD_URL__\*/', "/*__CLOUD_URL__*/ `"$apiUrl`" /*__END_CLOUD_URL__*/")
[System.IO.File]::WriteAllText($htmlPath, $html, (New-Object System.Text.UTF8Encoding($false)))

Write-Host "Configured APK -> v$verName (Build #$verCode) | ProductionSaaSMode=$prodBool | CloudApiUrl=$apiUrl" -ForegroundColor Yellow

# 4. Sync iOS Application Bundle (Resources/jblaundry.html, Info.plist, project.yml, Assets.xcassets)
if (Test-Path "$projectRoot\ios_app\sync_ios_assets.py") {
    & python "$projectRoot\ios_app\sync_ios_assets.py"
}

& powershell -ExecutionPolicy Bypass -File "$projectRoot\android_apk_build\build_apk.ps1"

Write-Host ""
Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host "COMMERCIAL CUSTOMER APK READY (v$verName - Build #$verCode)!" -ForegroundColor Green
Write-Host "Locked Cloud Server : $apiUrl" -ForegroundColor Green
Write-Host "Phone Install File  : C:\Users\ACER\Downloads\LaundryExpressPOS.apk" -ForegroundColor Green
Write-Host "Next: Run 'git add -A ; git commit -m `"Release v$verName`" ; git push'" -ForegroundColor Yellow
Write-Host "      All connected shop phones will automatically get the Update Popup!" -ForegroundColor Yellow
Write-Host "=================================================================" -ForegroundColor Cyan
