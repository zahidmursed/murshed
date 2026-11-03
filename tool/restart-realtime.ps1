# tool/restart-realtime.ps1 - restart the realtime (WebSocket) server DETACHED.
#
# Why a script: (1) editing server.js does nothing until the process restarts
# (measured: an old process kept serving stale code), and (2) a process started
# as a background task dies when that task ends - the phones then silently fall
# back to 4s polling. Start-Process keeps it alive independent of this shell.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tool/restart-realtime.ps1
#
# ASCII-only on purpose: Windows PowerShell 5.1 mis-decodes non-ASCII script
# text without a BOM (learned the hard way with enable-wss.ps1).
$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot

# 1) stop whoever owns :8090 (two servers on one port = confusing failures)
foreach ($c in (Get-NetTCPConnection -LocalPort 8090 -State Listen)) {
  Stop-Process -Id $c.OwningProcess -Force
  Write-Host ("purged pid " + $c.OwningProcess)
}
Start-Sleep -Milliseconds 600

# 2) start detached; logs land in tool/.realtime.log (stdout) / .err.log
$log = Join-Path $root 'tool\.realtime.log'
$err = Join-Path $root 'tool\.realtime.err.log'
Start-Process -FilePath 'node' `
  -ArgumentList 'tool/realtime-server/server.js', '--api-base', 'http://127.0.0.1/Jamiatussunnah_apps' `
  -WorkingDirectory $root -WindowStyle Hidden `
  -RedirectStandardOutput $log -RedirectStandardError $err
Start-Sleep -Seconds 3

# 3) prove it answers - print the presence policy so tuning is visible
try {
  $h = Invoke-RestMethod -Uri 'http://127.0.0.1:8090/health' -TimeoutSec 8
  Write-Host ("HEALTH ok up_s=" + $h.up_s + " ping_ms=" + $h.ping_ms +
              " alive_ms=" + $h.alive_ms + " tail_id=" + $h.tail_id)
} catch {
  Write-Host 'HEALTH_FAIL - check tool/.realtime.err.log'
  exit 1
}
