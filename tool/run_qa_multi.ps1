# Local QA helper: starts the Windows POS host and opens 4 stable role screens
# (waiter, KDS, cashier, accountant) in browser tabs on the host machine.
# PURESIP_TEST_MODE=1 only raises the local user/device quota (10/10) for testing;
# it never changes the issued .lic file, the sealed demo mirror, or production defaults.

param(
    [switch]$RebuildWeb
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$env:PURESIP_TEST_MODE = '1'
$env:TEMP = 'D:\flutter_tmp_qa'
$env:TMP = 'D:\flutter_tmp_qa'
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null

function Test-BuildStale([string]$outFile) {
    if (-not (Test-Path $outFile)) { return $true }
    $outTime = (Get-Item $outFile).LastWriteTime
    $srcDirs = @((Join-Path $root 'lib'), (Join-Path $root 'assets\translations'))
    foreach ($dir in $srcDirs) {
        if (Test-Path $dir) {
            $newer = Get-ChildItem $dir -Recurse -File -Include *.dart, *.json |
                Where-Object { $_.LastWriteTime -gt $outTime } |
                Select-Object -First 1
            if ($newer) { return $true }
        }
    }
    return $false
}

$webMarker = Join-Path $root 'build\web\flutter_bootstrap.js'
$webMain = Join-Path $root 'build\web\main.dart.js'
if ($RebuildWeb -or (Test-BuildStale $webMarker) -or (Test-BuildStale $webMain)) {
    Write-Host 'Building Flutter web client (main.dart.js)...' -ForegroundColor Cyan
    flutter build web --no-tree-shake-icons
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

function Test-HostListening {
    try {
        $r = Invoke-WebRequest -Uri 'http://localhost:8080/' -TimeoutSec 2 -UseBasicParsing
        return ($r.StatusCode -eq 200)
    } catch {
        return $false
    }
}

if (-not (Test-HostListening)) {
    $exe = Join-Path $root 'build\windows\x64\runner\Debug\restaurant_pos.exe'
    if (-not (Test-Path $exe)) {
        Write-Host 'Building Windows host (debug)...' -ForegroundColor Cyan
        flutter build windows --debug
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    Write-Host 'Starting Windows host with PURESIP_TEST_MODE=1 (10 users / 10 devices)...' -ForegroundColor Green
    # GUI exe started without redirected handles inherits PURESIP_TEST_MODE and
    # keeps working in the background; its working dir is the repo root so
    # build/web is served on http://localhost:8080.
    Start-Process -FilePath $exe -WorkingDirectory $root

    $ready = $false
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 2
        if (Test-HostListening) { $ready = $true; break }
    }
    if (-not $ready) {
        Write-Warning 'Host did not answer on port 8080 within 2 minutes. Open the URLs manually once it starts.'
    }
} else {
    Write-Host 'Host already running on http://localhost:8080 (opening screens only).' -ForegroundColor Yellow
}

# Fixed device ids keep one identity per role across re-runs. Tokens are stored
# per-device (device_token_<deviceId>), so tabs never overwrite each other.
$urls = @(
    'http://localhost:8080/?role=waiter&device=qa-web-waiter-1&name=Waiter-Web',
    'http://localhost:8080/?role=kds&device=qa-web-kds-1&name=KDS-Web',
    'http://localhost:8080/?role=cashier&device=qa-web-cashier-1&name=Cashier-Web',
    'http://localhost:8080/?role=accountant&device=qa-web-accountant-1&name=Accountant-Web'
)

foreach ($url in $urls) {
    Start-Process $url
}

Write-Host @'

تم فتح 4 شاشات في المتصفح (ويتر، مطبخ KDS، كاشير، حسابات).

1) الربط لمرة واحدة فقط لكل جهاز:
   - أول مرة هتظهر كارت فيه كود من 6 أرقام في كل تبويب متصفح.
   - من البرنامج الأساسي على الجهاز المضيف افتح شاشة الأجهزة المعلقة (Pending Devices)
     (من شاشة المدير أو أيقونة الأجهزة في شاشة نقطة البيع).
   - هتلاقي نفس الكود جنب الجهاز — اضغط علامة الصح الخضرا (اعتماد). مش محتاج تكتب الكود.
   - الشاشة هتدخل لوحدها على شاشة إدخال الكود السري (PIN) ولن تطلب الربط مرة أخرى.
   - لو ظهرت رسالة "تم رفض الرمز" اضغط زرار "إعادة الربط" ووافق على الكود الجديد مرة واحدة.

2) الدخول بكل شاشة (من المستخدمين الموجودين في القاعدة — كل شاشة بحساب مختلف):
   - B001 : المدير (Bakr)        — يدخل لشاشة الكاشير الحية في المتصفح / المدير على الويندوز
   - B002 : الويتر (Mohamed)     — استخدمه في تبويب الويتر
   - B003 : المطبخ (Aly)         — استخدمه في تبويب المطبخ KDS
   - B004 : الكاشير (Reda)       — استخدمه في تبويب الكاشير
   - B005 : المحاسب (Tamer)      — استخدمه في تبويب المحاسب

3) لفتح الشاشات من موبايل أو جهاز تاني على نفس الشبكة:
   افتح نفس الروابط لكن بدّل localhost بـ IP الجهاز المضيف (مثال: http://192.168.1.x:8080/?role=waiter)
   أو بدون ?device=... علشان كل جهاز ياخد هوية خاصة بيه.

'@ -ForegroundColor Yellow
