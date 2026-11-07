<#
    tool/clean-apache-logs.ps1 — Apache-র ফুলে-ওঠা অ্যাক্সেস-লগ মোছে দৈনিক
    rotatelogs বসায়, আর পুরোনো ঘোরানো ফাইল ৭ দিন পর স্বয়ংক্রিয়ভাবে মুছার
    টাস্ক বানায়। (২০২৬-১১-০৭: `access.log` ১৫ GB,
    `Jamiatussunnah_apps-access.log` ৪৫০ MB মাপা — কারণ প্রতি-অনুরোধেই লাইন,
    প্রায় ৯৯৪টি `realtime_tail` নমুনা-মিনিটে।)

    চালানোর নিয়ম: এই পিসিতে লগ ফাইল Apache-র হাতে লক, তাই সার্ভিস থামাতেই
    হবে (কিছু সেকেন্ড সব সাইট থামে) — ব্যবহারকারীর অনুমোদিত।
    ফল সব লেখা হয় `tool/clean-apache-logs-<সময়>.log`-এ; কনসোলের বাংলা
    mojibake হতে পারে, তাই ফাইলটিই প্রমাণ।

    শুকানো-পরে লগের নাম বদলায়: `access-YYYY-MM-DD.log`,
    `Jamiatussunnah_apps-access-YYYY-MM-DD.log` (মাপার টুল:
    `tool/ota-download-log.ps1` নতুনতম ফাইল নিজে থেকেই বেছে নেয়)।

    ব্যবহার:
      powershell -NoProfile -ExecutionPolicy Bypass -File tool/clean-apache-logs.ps1 -DryRun
      powershell -NoProfile -ExecutionPolicy Bypass -File tool/clean-apache-logs.ps1
#>
param([switch]$DryRun)

$ErrorActionPreference = 'Stop'
$svc       = 'Apache2.4'
$appRoot   = 'D:\xampp\htdocs\Jamiatussunnah_apps'
$logDir    = 'D:\xampp\apache\logs'
$confMain  = 'D:\xampp\apache\conf\httpd.conf'
$confVhost = 'D:\xampp\apache\conf\extra\httpd-vhosts.conf'
$confSsl   = 'D:\xampp\apache\conf\extra\httpd-ssl.conf'
$stamp     = Get-Date -Format 'yyyyMMdd-HHmmss'
$outLog    = Join-Path $appRoot "tool\clean-apache-logs-$stamp.log"
$backupDir = Join-Path $appRoot "tool\.conf-backup-$stamp"

# শুধু এই দুটি বড় অ্যাক্সেস-লগ মোছা হবে; error.log / ssl_request.log অক্ষত
$targets  = @('access.log', 'Jamiatussunnah_apps-access.log')
$rotate   = @(
    @{ File = $confMain;  From = 'CustomLog "logs/access.log" combined';
       To   = 'CustomLog "|bin/rotatelogs.exe -l -v logs/access-%Y-%m-%d.log 86400" combined' },
    @{ File = $confVhost; From = 'CustomLog "logs/Jamiatussunnah_apps-access.log" combined';
       To   = 'CustomLog "|bin/rotatelogs.exe -l -v logs/Jamiatussunnah_apps-access-%Y-%m-%d.log 86400" combined' },
    # ১৫ GB-অঙ্কের আসল জেনারেটর: 443-ভিহার্স্টের TransferLog (HTTPS = ফোন-ট্রাফিক),
    # সেটিতে কোনো রোটেশন ছিল না (`httpd-ssl.conf:141`)
    @{ File = $confSsl;   From = 'TransferLog "D:/xampp/apache/logs/access.log"';
       To   = 'CustomLog "|bin/rotatelogs.exe -l -v logs/ssl-access-%Y-%m-%d.log 86400" combined' }
)

function Log($m) { Add-Content -Path $outLog -Value $m -Encoding UTF8; Write-Output $m }

Log "=== clean-apache-logs ($stamp)  DryRun=$DryRun"

foreach ($t in $targets) {
    $p = Join-Path $logDir $t
    if (Test-Path -LiteralPath $p) {
        Log ("BEFORE  {0,-32} {1:N0} bytes" -f $t, (Get-Item -LiteralPath $p).Length)
    } else { Log ("BEFORE  $t  (নেই)") }
}

New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
Copy-Item -LiteralPath $confMain  -Destination $backupDir -Force
Copy-Item -LiteralPath $confVhost -Destination $backupDir -Force
Copy-Item -LiteralPath $confSsl   -Destination $backupDir -Force
Log ("BACKUP  কনফিগ (তিনটি ফাইল) → $backupDir")

if ($DryRun) {
    Log "DRYRUN  কিছুই বদলায়নি; চলবে: Stop-Service → লগ মোছা → CustomLog-এ rotatelogs → configtest → Start-Service → প্রুনিং-টাস্ক"
    exit 0
}

Log "STEP    Stop-Service $svc (কিছু সেকেন্ড সব সাইট থামবে)"
try { Stop-Service -Name $svc -Force } catch { Log ("NOTE    Stop-Service-এ অসুবিধা: " + $_.Exception.Message) }
$waited = 0
while ((Get-Service -Name $svc).Status -ne 'Stopped' -and $waited -lt 40) { Start-Sleep -Milliseconds 500; $waited++ }
$status = (Get-Service -Name $svc).Status
Log ("STATUS  " + $status + " (${waited}x0.5s)")
if ($status -ne 'Stopped') {
    Log "ABORT   Apache থামেনি — ফাইল লক থাকতে পারে, কিছুই মোছা হলো না"
    exit 2
}

foreach ($t in $targets) {
    $p = Join-Path $logDir $t
    if (Test-Path -LiteralPath $p) {
        Remove-Item -LiteralPath $p -Force
        Log ("DELETE  $t → " + (-not (Test-Path -LiteralPath $p)))
    }
}

foreach ($r in $rotate) {
    # BOM যোগ না-হওয়ায় UTF-8 (BOM-বিহীন) লিখি — Apache কনফিগ-পার্সার BOM সহ্য করে না
    $text = [System.IO.File]::ReadAllText($r.File, [System.Text.UTF8Encoding]::new($false))
    if ($text.Contains($r.To)) { Log ("CONFIG  আগে থেকেই rotatelogs: " + (Split-Path $r.File -Leaf)); continue }
    if (-not $text.Contains($r.From)) {
        Log ("CONFIG  MISS  " + (Split-Path $r.File -Leaf) + " → মূল লাইন খুঁজে পাওয়া যায়নি; " + $r.From)
        continue
    }
    $text = $text.Replace($r.From, $r.To)
    [System.IO.File]::WriteAllText($r.File, $text, [System.Text.UTF8Encoding]::new($false))
    Log ("CONFIG  rotatelogs বসানো হলো: " + (Split-Path $r.File -Leaf))
}

# `httpd.exe -t` PowerShell-স্ট্রিম-ক্যাপচারে আটকে গিয়েছিল (১৪:৪২-এ মাপা) →
# তাই cmd-রিডাইরেকশনে ফাইলে লেখা হচ্ছে, সেটিই পড়া হয়
Log "STEP    httpd -t (configtest)"
$testFile = Join-Path $env:TEMP "httpd-t-$stamp.txt"
& cmd.exe /c "D:\xampp\apache\bin\httpd.exe -t > `"$testFile`" 2>&1" | Out-Null
$test = ''
if (Test-Path -LiteralPath $testFile) { $test = [System.IO.File]::ReadAllText($testFile) }
Log ("CONFIGTEST  " + $test.Trim())
if ($test -notmatch 'Syntax OK') {
    foreach ($r in $rotate) {
        $name = Split-Path -Leaf $r.File
        Copy-Item -LiteralPath (Join-Path $backupDir $name) -Destination $r.File -Force
    }
    Log "ROLLBACK  কনফিগ ফিরিয়ে আনা হলো (Syntax OK না-হওয়ায়)"
    Start-Service -Name $svc
    Log "FAIL      rotatelogs বসেনি; লগ মোছা হয়েছে, কনফিগ আগের মতো"
    exit 1
}

Log "STEP    Start-Service $svc"
try { Start-Service -Name $svc } catch { Log ("NOTE    Start-Service-এ অসুবিধা: " + $_.Exception.Message) }
$waited = 0
while ((Get-Service -Name $svc).Status -ne 'Running' -and $waited -lt 60) { Start-Sleep -Milliseconds 500; $waited++ }
$status = (Get-Service -Name $svc).Status
Log ("STATUS  " + $status + " (${waited}x0.5s)")
if ($status -ne 'Running') { Log "WARN    Apache চলছে না — XAMPP Control Panel থেকে Start দিন" }

Start-Sleep -Seconds 2
[Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
foreach ($u in @('http://127.0.0.1/Jamiatussunnah_apps/api/version.php',
                 'https://192.168.100.119/Jamiatussunnah_apps/api/version.php',
                 'http://127.0.0.1/Jamiatussunnah_apps/admin/login.php')) {
    try {
        $r = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 12
        Log ("VERIFY  200 " + $u + "  bytes=" + $r.Content.Length)
    } catch { Log ("VERIFY  FAIL " + $u + "  " + $_.Exception.Message) }
}

$newest = Get-ChildItem -Path $logDir -Filter '*.log' | Sort-Object LastWriteTime -Descending | Select-Object -First 6
foreach ($f in $newest) { Log ("AFTER   {0,-40} {1,14:N0} bytes  {2}" -f $f.Name, $f.Length, $f.LastWriteTime) }
$rot = @(Get-ChildItem -Path $logDir -Filter 'access-*.log' -ErrorAction SilentlyContinue)
$rot2 = @(Get-ChildItem -Path $logDir -Filter 'Jamiatussunnah_apps-access-*.log' -ErrorAction SilentlyContinue)
Log ("ROTATED count: access-*.log=" + $rot.Count + "  Jamiatussunnah_apps-access-*.log=" + $rot2.Count)

$taskName = 'JamiatussunnahApacheLogPrune'
$tr = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $appRoot 'tool\prune-apache-logs.ps1') + '"'
if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
    Log "TASK    already exists: $taskName"
} else {
    schtasks /create /f /tn $taskName /sc daily /st 04:15 /tr $tr | Out-Null
    Log ("TASK    created: $taskName (প্রতিদিন ০৪:১৫, ৭ দিনের পুরোনো ঘোরানো লগ মোছবে) → " +
         [bool](Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue))
}

Log "DONE"
