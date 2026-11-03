#Requires -RunAsAdministrator
<#
.SYNOPSIS
    পিসিকে Mobile Hotspot হিসেবে চালু করে।
    মোবাইল সরাসরি পিসির হটস্পটে কানেক্ট হবে — ইন্টারনেট লাগবে না।
    
    পিসির হটস্পট IP: সাধারণত 192.168.137.1
    মোবাইল অ্যাপে সার্ভার ঠিকানা: http://192.168.137.1/Jamiatussunnah_apps
#>

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Write-Host "`n======================================================" -ForegroundColor Cyan
Write-Host "  দাখিলা ক্যামেরা — পিসি হটস্পট সক্রিয়করণ         " -ForegroundColor Yellow
Write-Host "  (ইন্টারনেট ছাড়াই মোবাইল সংযোগের জন্য)          " -ForegroundColor Gray
Write-Host "======================================================" -ForegroundColor Cyan

# ১. ICS / Mobile Hotspot সক্রিয় করা
Write-Host "`n[১/৪] Windows Mobile Hotspot চেক করা হচ্ছে..." -ForegroundColor Cyan

try {
    # WinRT API দিয়ে hotspot চালু করা
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    
    $null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
    $null = [Windows.Network.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
    
    $tetheringManager = $null
    
    # netsh দিয়ে hostednetwork চালু করা (পুরোনো পদ্ধতি — সব Windows সংস্করণে কাজ করে)
    Write-Host "  -> Hosted Network সেটআপ করা হচ্ছে..." -ForegroundColor Gray
    
    $ssid     = "DakhilaCamera"
    $password = "dakhila1234"
    
    # hostednetwork সেটআপ
    netsh wlan set hostednetwork mode=allow ssid="$ssid" key="$password" | Out-Null
    $startResult = netsh wlan start hostednetwork 2>&1
    
    if ($startResult -match 'started' -or $startResult -match 'শুরু') {
        Write-Host "  -> Hosted Network চালু হয়েছে!" -ForegroundColor Green
    } else {
        Write-Host "  -> Hosted Network ফলাফল: $startResult" -ForegroundColor Yellow
    }
} catch {
    Write-Host "  -> সতর্কতা: $($_.Exception.Message)" -ForegroundColor Yellow
}

# ২. ICS (Internet Connection Sharing) চালু করা
Write-Host "`n[২/৪] ICS (ইন্টারনেট শেয়ারিং) কনফিগার করা হচ্ছে..." -ForegroundColor Cyan
Write-Host "  -> Ethernet সংযোগ থেকে Hotspot-এ শেয়ার করা হচ্ছে..." -ForegroundColor Gray

try {
    # regsvr32 netshare অ্যাক্টিভেট
    $netcon = New-Object -ComObject HNetCfg.HNetShare
    
    # সব কানেকশন খোঁজা
    $connections = @{}
    foreach ($conn in $netcon.EnumEveryConnection) {
        $props = $netcon.NetConnectionProps($conn)
        $connections[$props.Name] = $conn
    }
    
    Write-Host "  -> পাওয়া নেটওয়ার্ক অ্যাডাপ্টার:" -ForegroundColor Gray
    foreach ($name in $connections.Keys) {
        Write-Host "     • $name" -ForegroundColor DarkGray
    }
    
    # Ethernet কানেকশনে ICS চালু করা (public side)
    $ethConn = $connections['Ethernet']
    if ($ethConn) {
        $icsEth = $netcon.INetSharingConfigurationForINetConnection($ethConn)
        $icsEth.EnableSharing(0) # 0 = public
        Write-Host "  -> Ethernet ICS সক্রিয় (Public)" -ForegroundColor Green
    }
    
    # Hosted Network কানেকশন খোঁজা
    $hostedConn = $null
    foreach ($name in $connections.Keys) {
        if ($name -like '*Local Area Connection*' -or $name -like '*hostednetwork*' -or $name -like '*Microsoft Hosted*') {
            $hostedConn = $connections[$name]
            Write-Host "  -> Hosted কানেকশন পাওয়া গেছে: $name" -ForegroundColor Green
        }
    }
    
    if ($hostedConn) {
        $icsHosted = $netcon.INetSharingConfigurationForINetConnection($hostedConn)
        $icsHosted.EnableSharing(1) # 1 = private
        Write-Host "  -> Hosted Network ICS সক্রিয় (Private)" -ForegroundColor Green
    }
} catch {
    Write-Host "  -> ICS কনফিগারেশন সতর্কতা: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host "  -> ম্যানুয়ালি: Settings > Network > Mobile Hotspot চালু করুন" -ForegroundColor Yellow
}

# ৩. Hotspot IP যাচাই
Write-Host "`n[৩/৪] Hotspot IP ঠিকানা যাচাই করা হচ্ছে..." -ForegroundColor Cyan
Start-Sleep -Seconds 2

$allIPs = (ipconfig) -join "`n"
Write-Host $allIPs -ForegroundColor DarkGray

# Hosted network IP খোঁজা (সাধারণত 192.168.137.1)
$hostedIP = "192.168.137.1"
if ($allIPs -match '192\.168\.137\.(\d+)') {
    $hostedIP = "192.168.137.$($Matches[1])"
}

# ৪. Apache-তে Firewall নিশ্চিত করা
Write-Host "`n[৪/৪] Firewall যাচাই করা হচ্ছে..." -ForegroundColor Cyan
try {
    $rule = Get-NetFirewallRule -DisplayName "XAMPP Apache HTTP 80" -ErrorAction SilentlyContinue
    if (-not $rule) {
        New-NetFirewallRule -DisplayName "XAMPP Apache HTTP 80" `
            -Direction Inbound -Protocol TCP -LocalPort 80 `
            -Action Allow -Profile Any | Out-Null
        Write-Host "  -> Port 80 Firewall নিয়ম যোগ করা হয়েছে।" -ForegroundColor Green
    } else {
        Write-Host "  -> Port 80 Firewall নিয়ম বিদ্যমান।" -ForegroundColor Green
    }
} catch {
    Write-Host "  -> Firewall সতর্কতা: $($_.Exception.Message)" -ForegroundColor Yellow
}

# সংযোগ পরীক্ষা
Write-Host "`n[যাচাই] সার্ভার পরীক্ষা করা হচ্ছে..." -ForegroundColor Cyan
try {
    $r = Invoke-WebRequest "http://127.0.0.1/Jamiatussunnah_apps/api/ping.php" -UseBasicParsing -TimeoutSec 5
    if ($r.StatusCode -eq 200) {
        Write-Host "  [✓] সার্ভার সচল!" -ForegroundColor Green
    }
} catch {
    Write-Host "  [!] সার্ভার যাচাই ব্যর্থ — XAMPP Apache চালু আছে কি?" -ForegroundColor Red
}

# ফলাফল
Write-Host "`n======================================================" -ForegroundColor Cyan
Write-Host "  হটস্পট তৈরি সম্পন্ন!" -ForegroundColor Green
Write-Host "======================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "WiFi নেটওয়ার্কের নাম (SSID): DakhilaCamera" -ForegroundColor Yellow
Write-Host "WiFi পাসওয়ার্ড:               dakhila1234" -ForegroundColor Yellow
Write-Host ""
Write-Host "মোবাইলে যা করতে হবে:" -ForegroundColor White
Write-Host "  ১. মোবাইলের WiFi settings-এ যান" -ForegroundColor White
Write-Host "  ২. 'DakhilaCamera' নেটওয়ার্কে কানেক্ট করুন" -ForegroundColor White
Write-Host "  ৩. পাসওয়ার্ড: dakhila1234" -ForegroundColor White
Write-Host "  ৪. অ্যাপে সার্ভারের ঠিকানা লিখুন:" -ForegroundColor White
Write-Host ""
Write-Host "     http://192.168.137.1/Jamiatussunnah_apps" -ForegroundColor Green
Write-Host ""
Write-Host "ইন্টারনেট ছাড়াও সংযোগ কাজ করবে!" -ForegroundColor Cyan
Write-Host ""

Read-Host "বের হতে Enter চাপুন"
