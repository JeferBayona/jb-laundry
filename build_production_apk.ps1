param(
    [Parameter(Mandatory = $true)]
    [string]$CloudUrl,

    [switch]$DevTestMode
)

$ErrorActionPreference = "Stop"

# Normalize URL to https://your-app.onrender.com/api/v1
$cleanUrl = $CloudUrl.Trim().TrimEnd('/')
if (-not $cleanUrl.EndsWith('/api/v1')) {
    $apiUrl = "$cleanUrl/api/v1"
} else {
    $apiUrl = $cleanUrl
}

$prodBool = if ($DevTestMode) { "false" } else { "true" }

$htmlPath = "C:\Users\ACER\.gemini\antigravity\scratch\jb-laundry\android_apk_build\assets\jblaundry.html"
$html = Get-Content -Path $htmlPath -Raw -Encoding UTF8

$html = [regex]::Replace(
    $html,
    '/\*__PROD_MODE__\*/[\s\S]*?/\*__END_PROD_MODE__\*/',
    "/*__PROD_MODE__*/ $prodBool /*__END_PROD_MODE__*/"
)

$html = [regex]::Replace(
    $html,
    '/\*__CLOUD_URL__\*/[\s\S]*?/\*__END_CLOUD_URL__\*/',
    "/*__CLOUD_URL__*/ `"$apiUrl`" /*__END_CLOUD_URL__*/"
)

[System.IO.File]::WriteAllText($htmlPath, $html, (New-Object System.Text.UTF8Encoding($false)))

Write-Host "Configured APK -> ProductionSaaSMode=$prodBool | CloudApiUrl=$apiUrl" -ForegroundColor Yellow

& powershell -ExecutionPolicy Bypass -File "C:\Users\ACER\.gemini\antigravity\scratch\jb-laundry\android_apk_build\build_apk.ps1"

Write-Host ""
Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host "COMMERCIAL CUSTOMER APK READY!" -ForegroundColor Green
Write-Host "Locked Cloud Server : $apiUrl" -ForegroundColor Green
Write-Host "Phone Install File  : C:\Users\ACER\Downloads\JBLaundry.apk" -ForegroundColor Green
Write-Host "=================================================================" -ForegroundColor Cyan
