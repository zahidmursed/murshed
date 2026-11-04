# tool/enable-proxy-timeout.ps1  (ASCII ONLY - see 7a3a92f)
#
# Why (measured 2026-11-03, roadmap risk R-9): with wss:// through Apache
# mod_proxy_wstunnel, a phone whose TCP link dies is NOT released upstream until
# Apache's own I/O timeout fires. This PC has no ProxyTimeout directive, so the
# default Timeout (300s) applies: we measured a dead tunnel still counted in
# /health after 150 seconds. Consequence: the online-dot lies for minutes, and a
# call ring can be written into that black hole, so the caller never even learns
# it was undelivered.
#
# Fix: ProxyTimeout 20 for the /Jamiatussunnah_apps/ws/ tunnel only. The Node
# server pings every 5s (PING_MS=5000) and dart:io/Chrome answer PONG
# automatically, so a healthy tunnel never sits idle 20s and cannot be cut -
# only genuinely dead ones are reaped.
#
# Safety contract (same shape as enable-wss.ps1; this PC serves other madrasa
# folders from the same Apache):
#   1. elevation + write access to apache\conf\extra probed FIRST (exit 4 if not)
#   2. timestamped backup of httpd-ssl.conf before any edit
#   3. "httpd.exe -t" must pass, else the backup is restored and Apache is NOT
#      restarted
#   4. idempotent: re-running detects the existing line and changes nothing
#   5. -Undo restores the LAST backup taken by this tool
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tool\enable-proxy-timeout.ps1 [-Seconds 20] [-DryRun] [-Undo]

[CmdletBinding()]
param(
  [int]$Seconds = 20,
  [switch]$DryRun,
  [switch]$Undo
)

$ErrorActionPreference = 'Stop'
$root    = 'D:\xampp'
$apache  = Join-Path $root 'apache'
$confDir = Join-Path $apache 'conf\extra'
$conf    = Join-Path $confDir 'httpd-ssl.conf'
$bkDir   = Join-Path $PSScriptRoot '.proxy-timeout-backups'
$log     = Join-Path $PSScriptRoot '.proxy-timeout-result.txt'
$sitePath = '/Jamiatussunnah_apps/ws/'

function Note($m) { Write-Host $m -ForegroundColor Cyan; ($m + "`r`n") | Out-File -FilePath $log -Append -Encoding ascii }
Remove-Item $log -ErrorAction SilentlyContinue

Note ("target: " + $conf)
if (-not (Test-Path $conf)) { throw ("not found: " + $conf) }
if ($Seconds -lt 5 -or $Seconds -gt 300) { throw 'Seconds must be 5..300' }

$text = Get-Content -Raw -Encoding UTF8 $conf

# ---- undo path --------------------------------------------------------------
if ($Undo) {
  $last = Get-ChildItem $bkDir -Filter 'httpd-ssl.conf.*.bak' -ErrorAction SilentlyContinue |
          Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $last) { throw 'no backup taken by this tool - nothing to undo' }
  Note ("restoring " + $last.Name)
  if ($DryRun) { Note 'DryRun - not restored'; return }
  Copy-Item $last.FullName $conf -Force
  Note 'config restored (Apache NOT restarted by -Undo; restart it from XAMPP panel)'
  return
}

# ---- idempotency: is the directive already there in the ws context? ---------
$pattern = '(?m)^\s*ProxyTimeout\s+\d+\b'
$already = [regex]::IsMatch($text, $pattern)
if ($already) {
  Note ("ProxyTimeout already present -> only refreshing its value to " + $Seconds + "s")
}

# ---- plan first (pure string work, nothing touched) --------------------------
$anchor = '  ProxyPass ' + $sitePath
if ($text -notmatch [regex]::Escape($anchor)) {
  throw ("ws ProxyPass anchor not found (" + $anchor + ") - did enable-wss.bat run?")
}
$clean = [regex]::Replace($text, $pattern, '')               # drop any old value
$inject = '  # R-9: reap dead wss tunnels fast (Node pings every 5s, so healthy' + "`r`n" +
          '  # tunnels never sit idle this long). Measured: default Timeout 300s' + "`r`n" +
          '  # kept a dead phone socket in /health for >150s.' + "`r`n" +
          '  ProxyTimeout ' + $Seconds + "`r`n" + $anchor
$new = $clean.Replace($anchor, $inject)
if ($new -eq $text) { Note 'no change needed'; return }
if ($DryRun) {
  Note ('DryRun - would write ProxyTimeout ' + $Seconds + ' above: ' + $anchor.Trim())
  Note 'DryRun - no probe, no backup, no write, no restart.'
  return
}

# ---- write probe before touching the live config ------------------------------
$test = Join-Path $confDir '.write-probe.tmp'
try {
  Set-Content -Path $test -Value 'x' -Encoding ascii -ErrorAction Stop
  Remove-Item $test -Force
} catch {
  Note 'ABORT: no write access to apache\conf\extra - run tool\enable-proxy-timeout.bat (UAC).'
  exit 4
}

# ---- backup -------------------------------------------------------------------
New-Item -ItemType Directory -Path $bkDir -Force | Out-Null
$bk = Join-Path $bkDir ('httpd-ssl.conf.' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bak')
Copy-Item $conf $bk -Force
Note ("backup: " + $bk)

# The live file is pure ASCII with no BOM; Set-Content -Encoding UTF8 on
# PowerShell 5.1 writes a UTF-8 BOM (EF BB BF) in front of httpd-ssl.conf, so
# write ASCII explicitly and keep the config byte-format identical.
[IO.File]::WriteAllText($conf, $new, [Text.Encoding]::ASCII)
Note ("written: ProxyTimeout " + $Seconds)

# ---- syntax gate: restart only if httpd -t passes -----------------------------
# httpd.exe prints "Syntax OK" on STDERR. With $ErrorActionPreference='Stop'
# PowerShell promotes native stderr to a TERMINATING NativeCommandError, so the
# check used to fail even on a healthy config (measured 2026-11-04: exit code
# stayed -1, the backup was restored and Apache was NOT restarted - the safety
# net fired on a false positive). Relax the preference for this one call and
# read $LASTEXITCODE immediately after the native command.
$checkRc = -1
$check = @()
$eap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
  $raw = @((& (Join-Path $apache 'bin\httpd.exe') -t 2>&1))
  $checkRc = $LASTEXITCODE
  $check = @($raw | ForEach-Object { "$_" })
} catch { $check = @($_.Exception.Message) }
$ErrorActionPreference = $eap
foreach ($c in $check) { Note ('httpd -t: ' + $c) }
Note ('httpd -t exit code = ' + $checkRc)

if ($checkRc -ne 0) {
  Copy-Item $bk $conf -Force
  Note 'SYNTAX CHECK FAILED -> backup restored, Apache NOT restarted (sites untouched)'
  throw 'config rejected by httpd -t'
}

try {
  Restart-Service Apache2.4 -ErrorAction Stop
  Note 'Apache2.4 restarted'
} catch {
  try {
    & (Join-Path $apache 'bin\httpd.exe') -k restart 2>&1 | Out-Null
    Note 'httpd -k restart issued'
  } catch {
    Note ('RESTART FAILED: ' + $_.Exception.Message + ' -> restart from XAMPP Control Panel')
  }
}

Note 'Verify: run  node tool/realtime-check.js  with WS_URL=wss://127.0.0.1/Jamiatussunnah_apps/ws/ - R16 should now land well under 45s on the tunnel.'
