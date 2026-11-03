# tool/enable-wss.ps1  (ASCII ONLY - do not add Bengali here; see commit 7a3a92f)
#
# F1: serve the madrasa app over HTTPS and tunnel the realtime WebSocket through
# Apache, so phones can use wss://<LAN-IP>/Jamiatussunnah_apps/ws/ instead of a
# plain ws://<LAN-IP>:8090/ connection.
#
#   wss :443 (Apache, TLS)  ->  ws 127.0.0.1:8090 (Node realtime server)
#
# Safety contract (this PC also serves 20+ other madrasa folders from htdocs):
#   1. Elevation and real write access to apache\conf are PROBED first; without
#      access the script aborts before touching anything (exit 4).
#   2. Both config files are timestamp-backed up BEFORE any edit.
#   3. "httpd.exe -t" must pass. If it does NOT, the backups are restored and
#      Apache is NOT restarted - the live sites can never be left broken.
#   4. Idempotent: a second run changes nothing and still restarts, so it is
#      safe to re-run after a partial attempt.
#   5. Private keys come from tool/lan-tls (git-ignored) into Apache's own conf
#      store; nothing secret is served from htdocs (tool/lan-tls/.htaccess).
#
# Run it through tool/enable-wss.bat (double-click, accept UAC), or from an
# elevated prompt:  powershell -NoProfile -ExecutionPolicy Bypass -File <this file>

$ErrorActionPreference = 'Stop'

$root     = 'D:\xampp'
$apache   = Join-Path $root 'apache'
$conf     = Join-Path $apache 'conf'
$src      = Join-Path $PSScriptRoot 'lan-tls'
$log      = Join-Path $PSScriptRoot '.wss-result.txt'
$sitePath = '/Jamiatussunnah_apps'
$backend  = 'ws://127.0.0.1:8090/'

function Note([string]$m) {
    $line = (Get-Date -Format 'HH:mm:ss') + '  ' + $m
    Write-Host $line
    Add-Content -Path $log -Value $line
}

Set-Content -Path $log -Value ('ENABLE_WSS start ' + (Get-Date -Format 's'))

# ---- LAN IP (goes into ServerName so hostname validation matches the cert) ----
$ip = (Get-NetIPAddress -AddressFamily IPv4 |
       Where-Object { $_.IPAddress -like '192.168.137.*' -or $_.IPAddress -like '192.168.*' } |
       Select-Object -ExpandProperty IPAddress -First 1)
if (-not $ip) { $ip = '127.0.0.1' }
Note ('LAN ip = ' + $ip)

# ---- pre-flight: elevated token AND a real write probe ----
# (2026-11-02: the old "net session" check claimed admin while writes to
#  apache\conf were denied - so both are tested now.)
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
         ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Note ('WindowsIdentity = ' + [Security.Principal.WindowsIdentity]::GetCurrent().Name)
Note ('admin token present = ' + $admin)
$probe = Join-Path $conf ('.wss-write-probe-' + (Get-Date -Format 'fffffff'))
try {
    Set-Content -Path $probe -Value 'probe' -ErrorAction Stop
    Remove-Item $probe -Force
    Note ('write probe in ' + $conf + ' = OK')
} catch {
    Note ('WRITE BLOCKED in ' + $conf + ' : ' + $_.Exception.Message)
    Note 'ABORTED before any change - configs untouched, Apache NOT restarted.'
    Note 'Fix: run tool\enable-wss.bat again and click YES on UAC, or use an elevated prompt:'
    Note ('  powershell -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $PSScriptRoot 'enable-wss.ps1') + '"')
    exit 4
}

# ---- inputs ----
$caCrt = Join-Path $src 'dakhila-lan-ca.crt'
$svCrt = Join-Path $src 'dakhila-lan-server.crt'
$svKey = Join-Path $src 'dakhila-lan-server.key'
foreach ($f in @($caCrt, $svCrt, $svKey)) {
    if (-not (Test-Path $f)) {
        Note ('MISSING ' + $f + ' -> regenerate (F1 in PLAN-MESSAGING-CALL-V4-REVIEW-ROADMAP.md)')
        exit 2
    }
}

$httpdConf = Join-Path $conf 'httpd.conf'
$sslConf   = Join-Path $conf 'extra\httpd-ssl.conf'
$stamp     = Get-Date -Format 'yyyyMMdd-HHmmss'
$bak1      = "$httpdConf.bak-wss-$stamp"
$bak2      = "$sslConf.bak-wss-$stamp"
Copy-Item $httpdConf $bak1 -Force
Copy-Item $sslConf   $bak2 -Force
Note ('backed up: ' + (Split-Path $bak1 -Leaf) + ' , ' + (Split-Path $bak2 -Leaf))

# ---- 1) certificates into Apache's own store (server + CA as one full chain) ----
Copy-Item $svKey (Join-Path $conf 'ssl.key\dakhila-lan-server.key') -Force
Copy-Item $caCrt (Join-Path $conf 'ssl.crt\dakhila-lan-ca.crt') -Force
Copy-Item $svCrt (Join-Path $conf 'ssl.crt\dakhila-lan-server.crt') -Force
Set-Content -Path (Join-Path $conf 'ssl.crt\dakhila-lan-fullchain.crt') `
            -Value ((Get-Content $svCrt -Raw) + (Get-Content $caCrt -Raw)) `
            -Encoding ASCII -NoNewline
Note 'certs installed (server + fullchain + ca)'

# ---- 2) enable the two proxy modules (idempotent) ----
$t = Get-Content $httpdConf -Raw
$before = $t
$t = $t -replace '#(LoadModule proxy_http_module)',     '$1'
$t = $t -replace '#(LoadModule proxy_wstunnel_module)', '$1'
if ($t -ne $before) {
    Set-Content $httpdConf $t -Encoding ASCII -NoNewline
    Note 'modules enabled: proxy_http, proxy_wstunnel'
} else {
    Note 'modules already enabled (no change)'
}

# ---- 3) the :443 vhost: our cert, real ServerName, /ws tunnel ----
# NB: [^\r\n]* instead of an anchored $ keeps CRLF endings intact (a stray \r
# makes ".*$" fail to match in .NET regex - seen on this PC).
$s = Get-Content $sslConf -Raw
$changed = $false

if ($s -notmatch 'dakhila-lan-fullchain') {
    $s2 = $s -replace '(?m)^SSLCertificateFile [^\r\n]*', 'SSLCertificateFile "conf/ssl.crt/dakhila-lan-fullchain.crt"'
    if ($s2 -ne $s) { $s = $s2; $changed = $true }
}
if ($s -notmatch 'dakhila-lan-server\.key') {
    $s2 = $s -replace '(?m)^SSLCertificateKeyFile [^\r\n]*', 'SSLCertificateKeyFile "conf/ssl.key/dakhila-lan-server.key"'
    if ($s2 -ne $s) { $s = $s2; $changed = $true }
}
$s2 = $s -replace '(?m)^ServerName [^\r\n]*:443', ('ServerName ' + $ip + ':443')
if ($s2 -ne $s) { $s = $s2; $changed = $true }

if ($s -notmatch [regex]::Escape($sitePath + '/ws/')) {
    $inject = "`$1`r`n`r`n  # F1: realtime WebSocket tunnel (Node listens on 127.0.0.1:8090)`r`n" +
              "  ProxyPass $sitePath/ws/ $backend`r`n" +
              "  ProxyPassReverse $sitePath/ws/ $backend`r`n"
    $s2 = $s -replace '(<VirtualHost _default_:443>)', $inject
    if ($s2 -ne $s) { $s = $s2; $changed = $true }
}

if ($changed) {
    Set-Content $sslConf $s -Encoding ASCII -NoNewline
    Note 'httpd-ssl.conf patched (cert + ServerName + /ws ProxyPass)'
} else {
    Note 'httpd-ssl.conf already configured (no change)'
}

# ---- 4) syntax gate: restart ONLY if httpd -t passes ----
# httpd.exe prints "Syntax OK" on STDERR. With ErrorActionPreference=Stop that
# became a NativeCommandError and killed the run (2026-11-02 21:34) although the
# config was valid. So: relax the preference for this call only, and read the
# real exit code immediately.
$ErrorActionPreference = 'Continue'
$check = @(& (Join-Path $apache 'bin\httpd.exe') -t 2>&1 | ForEach-Object { "$_" })
$checkRc = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
foreach ($c in $check) { Note ('httpd -t: ' + $c) }
Note ('httpd -t exit code = ' + $checkRc)
if ($checkRc -ne 0) {
    Copy-Item $bak1 $httpdConf -Force
    Copy-Item $bak2 $sslConf -Force
    Note 'SYNTAX CHECK FAILED -> backups restored, Apache NOT restarted (sites untouched)'
    exit 1
}
Note 'syntax OK'

try {
    Restart-Service -Name 'Apache2.4' -Force
    Start-Sleep -Seconds 3
    Note 'Apache2.4 restarted'
} catch {
    Note ('RESTART FAILED: ' + $_.Exception.Message + ' -> restart from XAMPP Control Panel if needed')
    exit 3
}

# ---- 5) live self-checks ----
foreach ($u in @(
    ('https://127.0.0.1' + $sitePath + '/api/ping.php'),
    ('https://' + $ip + $sitePath + '/api/ping.php')
)) {
    try {
        $r = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 8
        Note ('HTTPS ok ' + $u + ' -> ' + $r.StatusCode + ' ' + $r.Content.Trim())
    } catch {
        Note ('HTTPS FAILED ' + $u + ' : ' + $_.Exception.Message)
    }
}
try {
    $plain = Invoke-WebRequest -Uri ('http://' + $ip + $sitePath + '/api/ping.php') -UseBasicParsing -TimeoutSec 8
    Note ('HTTP still ok -> ' + $plain.StatusCode + ' (old installs keep working)')
} catch {
    Note ('HTTP REGRESSION: ' + $_.Exception.Message)
}
Note 'NEXT: WS_URL=wss://127.0.0.1/Jamiatussunnah_apps/ws/ node tool/realtime-check.js'
Note 'ENABLE_WSS done'
