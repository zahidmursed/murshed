# tool/restart-realtime.ps1 - restart the realtime (WebSocket) server DETACHED.
#
# Why a script: (1) editing server.js does nothing until the process restarts
# (measured: an old process kept serving stale code), and (2) a process started
# as a background task dies when that task ends - the phones then silently fall
# back to 4s polling. Start-Process keeps it alive independent of this shell.
#
# Since 2026-11-04 it starts tool/realtime-loop.ps1 (a supervisor) instead of
# node directly: the detached node died once during the night with no stack
# trace, and realtime stayed down (admin panel: "server off") until a human
# restarted it. The loop restarts node after any exit, with backoff.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tool/restart-realtime.ps1
#
# ASCII-only on purpose: Windows PowerShell 5.1 mis-decodes non-ASCII script
# text without a BOM (learned the hard way with enable-wss.ps1).
$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
$stop = Join-Path $root 'tool\.realtime.stop'

# 1) tell the supervisor to stop (it then kills its node child)
New-Item -ItemType File -Path $stop -Force | Out-Null

# 2) stop any supervisor loops, then whoever still owns :8090
#    (two servers on one port = confusing failures)
foreach ($proc in (Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
                   Where-Object { $_.CommandLine -like '*realtime-loop.ps1*' })) {
  Stop-Process -Id $proc.ProcessId -Force
  Write-Host ("purged supervisor pid " + $proc.ProcessId)
}
foreach ($c in (Get-NetTCPConnection -LocalPort 8090 -State Listen)) {
  Stop-Process -Id $c.OwningProcess -Force
  Write-Host ("purged pid " + $c.OwningProcess)
}
Start-Sleep -Milliseconds 800
Remove-Item $stop -Force

# 3) start the supervisor detached; node logs to tool/.realtime.log (+ .prev.log)
$loop = Join-Path $root 'tool\realtime-loop.ps1'
Start-Process -FilePath 'powershell' `
  -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File', $loop `
  -WorkingDirectory $root -WindowStyle Hidden
Start-Sleep -Seconds 4

# 4) prove it answers - print the policies that actually matter when debugging
try {
  $h = Invoke-RestMethod -Uri 'http://127.0.0.1:8090/health' -TimeoutSec 10
  Write-Host ("HEALTH ok up_s=" + $h.up_s + " ping_ms=" + $h.ping_ms +
              " alive_ms=" + $h.alive_ms + " tail_id=" + $h.tail_id +
              " tail_fails=" + $h.tail_fails + " sweep_ok=" + $h.sweep_ok +
              " sweep_fails=" + $h.sweep_fails + " faults=" + $h.faults)
} catch {
  Write-Host 'HEALTH_FAIL - check tool/.realtime.log and tool/.realtime.err.log'
  exit 1
}
