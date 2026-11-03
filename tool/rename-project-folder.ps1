#Requires -RunAsAdministrator
<#
.SYNOPSIS
    প্রজেক্ট-ফোল্ডার রিনেম করে (dakhila_camera → Jamiatussunnah_apps) এবং
    পুরনো URL চালু রাখার জন্য Apache Alias বসায়, তারপর Apache রিস্টার্ট ও লাইভ যাচাই করে।

.DESCRIPTION
    ধাপসমূহ:
      ১. প্রস্তুতি — VS Code বন্ধ আছে কি না, লক্ষ্য-নাম খালি আছে কি না দেখা
      ২. ফোল্ডার রিনেম (লক থাকলে ৫ বার চেষ্টা)
      ৩. httpd-vhosts.conf-এ Alias /dakhila_camera + /Jamiatussunnah_apps (ইডেম্পোটেন্ট)
      ৪. httpd -t সিনট্যাক্স-পরীক্ষা (ব্যর্থ হলে ব্যাকআপ ফিরিয়ে সব আগের অবস্থায়)
      ৫. Apache2.4 রিস্টার্ট
      ৬. localhost ও LAN IP-তে পুরনো ও নতুন — দুই URL-তেই ping.php যাচাই

    চালান (VS Code ও অন্য IDE বন্ধ করে, অ্যাডমিন PowerShell-এ):
      pwsh -ExecutionPolicy Bypass -File tool\rename-project-folder.ps1

.NOTES
    * ডাটাবেজের নাম `dakhila_camera` অপরিবর্থিত থাকে (api/config.php DB_NAME) —
      ফোল্ডারের নামের সাথে এর কোনো সম্পর্ক নেই।
    * মোবাইল অ্যাপে পুরনো URL (…/dakhila_camera) সেভ থাকলেও Alias-এ চলবে।
    * পুনরায় চালানো নিরাপদ (idempotent) — Alias থাকলে বাদ দেয়।
#>
param(
    [string]$NewName = 'Jamiatussunnah_apps'
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

$Htdocs    = 'D:\xampp\htdocs'
$OldName   = 'dakhila_camera'
$OldPath   = Join-Path $Htdocs $OldName
$NewPath   = Join-Path $Htdocs $NewName
$Vhosts    = 'D:\xampp\apache\conf\extra\httpd-vhosts.conf'
$HttpdExe  = 'D:\xampp\apache\bin\httpd.exe'
$Service   = 'Apache2.4'

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  ফোল্ডার রিনেম: $OldName → $NewName" -ForegroundColor Yellow
Write-Host "  (পুরনো URL Apache Alias-এ অপরিবর্তিত থাকবে)" -ForegroundColor Gray
Write-Host "============================================================" -ForegroundColor Cyan

# ---- ০. নিজেকে টেম্পে কপি করে চালানো ----
# ফোল্ডার রিনেমের সময় ভেতরের স্ক্রিপ্ট-ফাইলটি লক হয়ে যেতে পারে — তাই বাইরে থেকে চালাই।
if ($PSScriptRoot -and ($PSScriptRoot -like "$OldPath*")) {
    $tmp = Join-Path $env:TEMP 'rename-dakhila-folder.ps1'
    Copy-Item -Path $PSCommandPath -Destination $tmp -Force
    Write-Host "`n[০] স্ক্রিপ্ট টেম্পে কপি করে চালানো হচ্ছে (ফোল্ডার রিনেমের জন্য)..." -ForegroundColor DarkGray
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tmp -NewName $NewName
    exit $LASTEXITCODE
}

# ---- ১. প্রস্তুতি যাচাই ----
Write-Host "`n[১/৬] প্রস্তুতি যাচাই..." -ForegroundColor Cyan
if (-not (Test-Path $OldPath)) {
    if (-not (Test-Path $NewPath)) { throw "পুরনো ফোল্ডার পাওয়া যায়নি: $OldPath" }
    Write-Host "  রিনেম আগে থেকেই সম্পন্ন — বাকি ধাপ (Alias + রিস্টার্ট + যাচাই) চলবে।" -ForegroundColor Yellow
    $SkipRename = $true
    # (নতুন ফোল্ডারও না থাকলে উপরের if-এই ফেলে দেওয়া হচ্ছে)
}
if (-not $SkipRename -and (Test-Path $NewPath)) { throw "লক্ষ্য-নাম ইতিমধ্যে ব্যস্ত: $NewPath" }
if ($NewName -notmatch '^[A-Za-z0-9_-]+$') { throw "ফোল্ডার-নামে শুধু ইংরেজি অক্ষর/সংখ্যা/_/- চলবে: $NewName" }

$code = Get-Process -Name Code -ErrorAction SilentlyContinue
if ($code -and -not $SkipRename) {
    Write-Host "  [✗] VS Code চালু আছে ($($code.Count) প্রসেস)। ফোল্ডার-লক ছাড়তে পারে না।" -ForegroundColor Red
    Write-Host "       VS Code সম্পূর্ণ বন্ধ করে আবার চালান।" -ForegroundColor Yellow
    exit 1
}
Write-Host "  [✓] প্রস্তুত — $(if ($SkipRename) { $NewPath } else { $OldPath })" -ForegroundColor Green

# ---- ২. ফোল্ডার রিনেম (লক থাকলে পুনরায় চেষ্টা) ----

if ($SkipRename) {
    Write-Host "  রিনেম-ধাপ বাদ — ফোল্ডার আগে থেকেই নতুন নামে।" -ForegroundColor DarkGray
} else {
    Write-Host "`n[২/৬] ফোল্ডার রিনেম..." -ForegroundColor Cyan
    $renamed = $false
    for ($i = 1; $i -le 5 -and -not $renamed; $i++) {
        try {
            Rename-Item -Path $OldPath -NewName $NewName -ErrorAction Stop
            $renamed = $true
        } catch {
            Write-Host "  চেষ্টা $i/5 ব্যর্থ — ২ সেকেন্ড পরে আবার ($($_.Exception.Message))" -ForegroundColor Yellow
            Start-Sleep -Seconds 2
        }
    }
    if (-not $renamed) {
        foreach ($d in Get-ChildItem $OldPath -Directory -ErrorAction SilentlyContinue) {
            $probe = "$($d.FullName).__probe"
            try { Rename-Item $d.FullName $probe -ErrorAction Stop; Rename-Item $probe $d.Name } catch { Write-Host "  লক-সম্ভাব্য: $($d.Name)" -ForegroundColor Red }
        }
        throw "রিনেম ব্যর্থ — VS Code/এক্সপ্লোরার বন্ধ করে আবার চেষ্টা করুন।"
    }
    Write-Host "  [✓] রিনেম সফল → $NewPath" -ForegroundColor Green
}


# ---- ৩. Apache Alias (ইডেম্পোটেন্ট) ----
Write-Host "`n[৩/৬] Apache Alias কনফিগ..." -ForegroundColor Cyan
$marker = "# RENAME-BACKWARD-COMPAT"
if ((Get-Content $Vhosts -Raw) -match [regex]::Escape($marker)) {
    Write-Host "  Alias আগে থেকেই আছে — বাদ দেওয়া হলো।" -ForegroundColor Yellow
} else {
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $newPathUnix = $NewPath -replace '\\', '/'
    $block = @"

$marker
# ফোল্ডার রিনেম ($OldName → $NewName) — $ts
# মোবাইল অ্যাপে/বুকমার্কে পুরনো URL অপরিবর্তিত চলার জন্য দুই ঠিকানাই একই ফোল্ডারে।
Alias /$OldName "$newPathUnix"
Alias /$NewName "$newPathUnix"
<Directory "$newPathUnix">
    Options -Indexes +FollowSymLinks
    AllowOverride All
    Require all granted
</Directory>
"@
    Copy-Item $Vhosts "$Vhosts.bak-rename-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $vi = Get-Item $Vhosts; if ($vi.IsReadOnly) { $vi.IsReadOnly = $false }
    Add-Content -Path $Vhosts -Value $block -Encoding UTF8
    Write-Host "  [✓] Alias যোগ হয়েছে (ব্যাকআপ সহ)।" -ForegroundColor Green
}

# ---- ৪. সিনট্যাক্স পরীক্ষা ----
Write-Host "`n[৪/৬] Apache সিনট্যাক্স যাচাই..." -ForegroundColor Cyan
$syntax = & $HttpdExe -t 2>&1
if ($LASTEXITCODE -ne 0 -or ($syntax -join ' ') -notmatch 'Syntax OK') {
    Write-Host "  [✗] সিনট্যাক্স ত্রুটি — ব্যাকআপ ফিরিয়ে আনা হচ্ছে..." -ForegroundColor Red
    Get-ChildItem 'D:\xampp\apache\conf\extra\httpd-vhosts.conf.bak-rename-*' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 |
        ForEach-Object { Copy-Item $_.FullName $Vhosts -Force; Write-Host "  ফিরিয়ে আনা হলো: $($_.Name)" }
    if (-not $SkipRename) { Rename-Item $NewPath $OldName -ErrorAction SilentlyContinue }
    throw "Apache কনফিগ ব্যর্থ: $syntax"
}
Write-Host "  [✓] Syntax OK" -ForegroundColor Green

# ---- ৫. Apache রিস্টার্ট ----
Write-Host "`n[৫/৬] $Service রিস্টার্ট..." -ForegroundColor Cyan
Restart-Service $Service -Force
Start-Sleep -Seconds 3
Write-Host "  অবস্থা: $((Get-Service $Service).Status)" -ForegroundColor Green

# ---- ৬. লাইভ যাচাই ----
Write-Host "`n[৬/৬] লাইভ যাচাই..." -ForegroundColor Cyan
$IPs = Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
    Select-Object -ExpandProperty IPAddress
$fail = 0
foreach ($Target in (@('127.0.0.1') + $IPs)) {
    foreach ($Path in @("/$NewName/api/ping.php", "/$OldName/api/ping.php")) {
        $Url = "http://$Target$Path"
        try {
            $R = Invoke-WebRequest $Url -UseBasicParsing -TimeoutSec 8
            if ($R.Content -match '"ok"\s*:\s*true') {
                Write-Host "OK   $Url" -ForegroundColor Green
            } else { Write-Host "BAD  $Url (JSON ঠিক নয়)" -ForegroundColor Yellow; $fail++ }
        } catch {
            Write-Host "FAIL $Url  ($($_.Exception.Message))" -ForegroundColor Red
            $fail++
        }
    }
}

Write-Host @"

============================================================
  সম্পন্ন! ফোল্ডার: $NewPath
$(if ($fail -eq 0) { "  সব URL সচল — পুরনো ও নতুন উভয়ই কাজ করছে।" } else { "  সতর্কতা: $fail টি URL ব্যর্থ — Apache লগ দেখুন।" })
============================================================
এখন যা করবেন:
  ১. VS Code খুলুন নতুন ফোল্ডার থেকে: $NewPath
  ২. ফোনে অ্যাপের সার্ভার-ঠিকানা নতুন URL দিন (পুরনোটাও চলবে):
       http://<পিসির IP>/$NewName
  ৩. প্রথমবার বিল্ডের আগে: flutter pub get (নতুন পাথে ক্যাশ রিজেনারেট হবে)

ফেরত নিতে চাইলে: ফোল্ডারের নাম আবার $OldName করে Alias-ব্লকটি
httpd-vhosts.conf থেকে তুলে দিন এবং Apache রিস্টার্ট করুন。
"@ -ForegroundColor Cyan

return  # এখানে শেষ — রিনেম ধাপে ২-এ (উপরে) হয়ে গেছে; নিচের পুরনো ব্লক নিষ্ক্রিয়
$renamed = $false
for ($i = 1; $i -le 5 -and -not $renamed; $i++) {
    try {
        Rename-Item -Path $OldPath -NewName $NewName -ErrorAction Stop
        $renamed = $true
    } catch {
        Write-Host "  চেষ্টা $i/5 ব্যর্থ — ২ সেকেন্ড পরে আবার ($($_.Exception.Message))" -ForegroundColor Yellow
        Start-Sleep -Seconds 2
    }
}
if (-not $renamed) {
    foreach ($d in Get-ChildItem $OldPath -Directory -ErrorAction SilentlyContinue) {
        $probe = "$($d.FullName).__probe"
        try { Rename-Item $d.FullName $probe -ErrorAction Stop; Rename-Item $probe $d.Name } catch { Write-Host "  লক-সম্ভাব্য: $($d.Name)" -ForegroundColor Red }
    }
    throw "রিনেম ব্যর্থ — উপরের ফোল্ডারগুলো ব্যবহার বন্ধ করে আবার চেষ্টা করুন (Gradle daemon: gradlew --stop)।"
}
Write-Host "  [✓] রিনেম সফল → $NewPath" -ForegroundColor Green
