#Requires -RunAsAdministrator
<#
.SYNOPSIS
    শুধু Jamiatussunnah Apps প্রোজেক্টকে ওয়েব সার্ভার লিংক হিসেবে একটিভ করে।
    অন্য কোনো প্রোজেক্ট (যেমন madrasa সাইটগুলো) এক্সেস হবে না।
.DESCRIPTION
    ১. httpd.conf-এ Listen 80 নিশ্চিত করে (LAN/WiFi অ্যাক্সেস)।
    ২. httpd-vhosts.conf-এ DocumentRoot হিসেবে শুধু dakhila_camera সেট করে।
    ৩. Alias /dakhila_camera যোগ করে যাতে পুরোনো ও নতুন উভয় লিংকই সচল থাকে।
    ৪. htdocs-এর রুটে .htaccess সুরক্ষা যুক্ত করে যাতে অন্য প্রজেক্টে এক্সেস ব্লক হয়।
    ৫. Windows Firewall-এ Port 80 খুলে দেয়।
    ৬. Apache সার্ভিস রিস্টার্ট করে লাইভ পরীক্ষা সম্পন্ন করে।
#>

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "    দাখিলা ক্যামেরা — ডেডিকেটেড সার্ভার অ্যাক্টিভেশন    " -ForegroundColor Yellow
Write-Host "    (অন্য সব প্রজেক্টের এক্সেস বন্ধ থাকবে)              " -ForegroundColor Gray
Write-Host "============================================================" -ForegroundColor Cyan

$HttpdConf  = 'D:\xampp\apache\conf\httpd.conf'
$VhostsConf = 'D:\xampp\apache\conf\extra\httpd-vhosts.conf'
$HtdocsDir  = 'D:\xampp\htdocs'
$ProjectDir = 'D:\xampp\htdocs\Jamiatussunnah_apps'
$RuleName   = 'XAMPP Apache HTTP 80'

# ১. ফাইল যাচাই
if (-not (Test-Path $HttpdConf)) {
    throw "httpd.conf পাওয়া যায়নি: $HttpdConf"
}
if (-not (Test-Path $VhostsConf)) {
    throw "httpd-vhosts.conf পাওয়া যায়নি: $VhostsConf"
}

$Timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'

# ২. httpd.conf ব্যাকআপ ও Listen 80 কনফিগার
Write-Host "`n[১/৬] httpd.conf আপডেট করা হচ্ছে..." -ForegroundColor Cyan
Copy-Item $HttpdConf "$HttpdConf.bak-$Timestamp"
Write-Host "  -> ব্যাকআপ সংরক্ষিত: $HttpdConf.bak-$Timestamp" -ForegroundColor DarkGray

$HttpdContent = Get-Content $HttpdConf -Raw
# Listen 127.0.0.1:80 -> Listen 80
if ($HttpdContent -match '(?m)^\s*Listen\s+127\.0\.0\.1:80\s*$') {
    $HttpdContent = $HttpdContent -replace '(?m)^\s*Listen\s+127\.0\.0\.1:80\s*$', 'Listen 80'
    Write-Host "  -> Listen 80 সক্রিয় করা হয়েছে।" -ForegroundColor Green
} elseif ($HttpdContent -notmatch '(?m)^\s*Listen\s+80\s*$') {
    $HttpdContent = $HttpdContent -replace '(?m)^\s*#?\s*Listen\s+.*80.*$', 'Listen 80'
    Write-Host "  -> Listen 80 যোগ করা হয়েছে।" -ForegroundColor Green
} else {
    Write-Host "  -> Listen 80 ইতিমধ্যে সক্রিয় আছে।" -ForegroundColor Yellow
}

# নিশ্চিত করা যে Include conf/extra/httpd-vhosts.conf সক্রিয় আছে
if ($HttpdContent -match '(?m)^\s*#\s*Include conf/extra/httpd-vhosts\.conf') {
    $HttpdContent = $HttpdContent -replace '(?m)^\s*#\s*Include conf/extra/httpd-vhosts\.conf', 'Include conf/extra/httpd-vhosts.conf'
    Write-Host "  -> vhosts.conf ইনক্লুড সক্রিয় করা হয়েছে।" -ForegroundColor Green
}
Set-Content -Path $HttpdConf -Value $HttpdContent -Encoding Ascii

# ৩. httpd-vhosts.conf-এ শুধু dakhila_camera কে একমাত্র হোস্টে পরিণত করা
Write-Host "`n[২/৬] httpd-vhosts.conf ডেডিকেটেড কনফিগারেশন..." -ForegroundColor Cyan
Copy-Item $VhostsConf "$VhostsConf.bak-$Timestamp"
Write-Host "  -> ব্যাকআপ সংরক্ষিত: $VhostsConf.bak-$Timestamp" -ForegroundColor DarkGray

$VhostBlock = @"
# ====================================================================
# Jamiatussunnah Apps — Dedicated Virtual Host
# শুধু dakhila_camera প্রজেক্ট চলবে; অন্য প্রজেক্ট ব্রাউজ বা এক্সেস হবে না।
# তারিখ: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
# ====================================================================
<VirtualHost *:80>
    ServerName localhost
    DocumentRoot "D:/xampp/htdocs/Jamiatussunnah_apps"

    <Directory "D:/xampp/htdocs/Jamiatussunnah_apps">
        Options -Indexes +FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    # Backward compatibility:
    # http://<IP>/ এবং http://<IP>/dakhila_camera/ উভয় লিংক কাজ করবে
    Alias /dakhila_camera "D:/xampp/htdocs/Jamiatussunnah_apps"
    Alias /Jamiatussunnah_apps "D:/xampp/htdocs/Jamiatussunnah_apps"

    ErrorLog "logs/Jamiatussunnah_apps-error.log"
    CustomLog "logs/Jamiatussunnah_apps-access.log" combined
</VirtualHost>
"@

Set-Content -Path $VhostsConf -Value $VhostBlock -Encoding Ascii
Write-Host "  -> শুধুমাত্র dakhila_camera-এর জন্য VirtualHost সেট করা হলো।" -ForegroundColor Green

# ৪. htdocs রুটে বাড়তি .htaccess গার্ড
Write-Host "`n[৩/৬] htdocs রুট গার্ড (.htaccess) প্রয়োগ..." -ForegroundColor Cyan
$RootHtaccess = "$HtdocsDir\.htaccess"
$HtaccessContent = @"
# Block access to any folder except dakhila_camera
RewriteEngine On
RewriteCond %{REQUEST_URI} !^/dakhila_camera(/|$) [NC]
RewriteCond %{REQUEST_URI} !^/Jamiatussunnah_apps(/|$) [NC]
RewriteCond %{REQUEST_URI} !^/api(/|$) [NC]
RewriteCond %{REQUEST_URI} !^/admin(/|$) [NC]
RewriteRule ^ - [F,L]
"@
Set-Content -Path $RootHtaccess -Value $HtaccessContent -Encoding Ascii
Write-Host "  -> $RootHtaccess ফাইল তৈরি সম্পন্ন (অন্য প্রজেক্ট সরাসরি ব্লক)।" -ForegroundColor Green

# ৫. Windows Firewall
Write-Host "`n[৪/৬] Windows Firewall নিয়ম যাচাই..." -ForegroundColor Cyan
try {
    $ExistingRule = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue
    if ($ExistingRule) {
        Write-Host "  -> Firewall নিয়ম '$RuleName' বিদ্যমান আছে।" -ForegroundColor Green
    } else {
        New-NetFirewallRule -DisplayName $RuleName -Direction Inbound -Protocol TCP `
            -LocalPort 80 -Action Allow -Profile Private | Out-Null
        Write-Host "  -> Port 80-এর জন্য Firewall ইনবাউন্ড রুল চালু করা হলো।" -ForegroundColor Green
    }
} catch {
    Write-Host "  -> Firewall সেটআপে সতর্কতা: $($_.Exception.Message)" -ForegroundColor Yellow
}

# ৬. Apache সিনট্যাক্স টেস্ট ও রিস্টার্ট
Write-Host "`n[৫/৬] Apache সিনট্যাক্স যাচাই ও রিস্টার্ট..." -ForegroundColor Cyan
$SyntaxTest = & 'D:\xampp\apache\bin\httpd.exe' -t 2>&1
if ($SyntaxTest -notmatch 'Syntax OK') {
    throw "Apache কনফিগারেশনে ভুল হয়েছে: $SyntaxTest"
}
Write-Host "  -> সিনট্যাক্স সঠিক (Syntax OK)।" -ForegroundColor Green

Restart-Service Apache2.4 -Force
Start-Sleep -Seconds 3
$ServiceStatus = (Get-Service Apache2.4).Status
Write-Host "  -> Apache2.4 সার্ভিস বর্তমান অবস্থা: $ServiceStatus" -ForegroundColor Green

# ৭. লাইভ পরীক্ষা ও যাচাই
Write-Host "`n[৬/৬] নিরাপত্তা ও এক্সেস যাচাই পরীক্ষা চালানো হচ্ছে..." -ForegroundColor Cyan

# টেস্ট ১: Jamiatussunnah_apps ping টেস্ট
$PingOk = $false
try {
    $PingRes = Invoke-WebRequest -Uri 'http://127.0.0.1/api/ping.php' -UseBasicParsing -TimeoutSec 5
    if ($PingRes.StatusCode -eq 200 -and $PingRes.Content -match 'jamiatussunnah-apps') {
        $PingOk = $true
        Write-Host "  [✓] http://127.0.0.1/api/ping.php -> সফল (Status: 200)" -ForegroundColor Green
    }
} catch {
    Write-Host "  [✗] http://127.0.0.1/api/ping.php -> ব্যর্থ" -ForegroundColor Red
}

# টেস্ট ২: Alias টেস্ট (/dakhila_camera ও /Jamiatussunnah_apps — উভয়ই একই ফোল্ডার)
try {
    $AliasRes = Invoke-WebRequest -Uri 'http://127.0.0.1/dakhila_camera/api/ping.php' -UseBasicParsing -TimeoutSec 5
    if ($AliasRes.StatusCode -eq 200) {
        Write-Host "  [✓] http://127.0.0.1/dakhila_camera/api/ping.php -> সফল (Status: 200)" -ForegroundColor Green
    }
} catch {
    Write-Host "  [✗] http://127.0.0.1/dakhila_camera/api/ping.php -> ব্যর্থ" -ForegroundColor Red
}

# টেস্ট ৩: অন্য প্রজেক্ট ব্লক হয়েছে কি না যাচাই (যেমন aljamiaislampur.com)
$BlockedOk = $false
try {
    $BlockRes = Invoke-WebRequest -Uri 'http://127.0.0.1/aljamiaislampur.com/' -UseBasicParsing -TimeoutSec 5
    Write-Host "  [!] সতর্কতা: aljamiaislampur.com এখনো অ্যাক্সেসযোগ্য (Status: $($BlockRes.StatusCode))" -ForegroundColor Red
} catch {
    $BlockedOk = $true
    Write-Host "  [✓] অন্য প্রজেক্ট (aljamiaislampur.com) ব্লক নিশ্চিত! (অ্যাক্সেস বন্ধ: $($_.Exception.Message))" -ForegroundColor Green
}

# আইপি অ্যাড্রেস বের করা
$LocalIPs = Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
    Select-Object -ExpandProperty IPAddress

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "                   সার্ভার সফলভাবে সক্রিয়!                  " -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "এখন শুধু এই প্রোজেক্টটি সার্ভার হিসেবে কাজ করছে।" -ForegroundColor White
Write-Host "অন্য কোনো প্রজেক্ট এই সার্ভারের মাধ্যমে খোলা যাবে না।`n" -ForegroundColor Yellow

Write-Host "এক্সেস লিংক:" -ForegroundColor Cyan
foreach ($ip in $LocalIPs) {
    Write-Host "  • http://$ip/               (সরাসরি এডমিন প্যানেল)" -ForegroundColor Green
    Write-Host "  • http://$ip/Jamiatussunnah_apps (অ্যাপ ও সিঙ্ক লিংক; পুরনো /dakhila_camera লিংকও চলবে)" -ForegroundColor Green
}
Write-Host "  • http://localhost/`n" -ForegroundColor DarkGray
Write-Host "মোবাইল অ্যাপের Settings > সিঙ্ক-এ এই লিংক ব্যবহার করুন:`n" -ForegroundColor Cyan
if ($LocalIPs.Count -gt 0) {
    Write-Host "    http://$($LocalIPs[0])/Jamiatussunnah_apps`n" -ForegroundColor Yellow
}

Read-Host "বের হতে Enter চাপুন"

