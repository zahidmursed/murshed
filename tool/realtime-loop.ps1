# tool/realtime-loop.ps1 - SUPERVISOR: keeps the realtime (WebSocket) server up.
#
# Why (measured 2026-11-04 morning): the detached node process died silently
# during the night - last log line was "TAIL_FAIL http 500 DB_ERROR", no stack
# trace, no STOPPING. Result: admin panel said "realtime server off" and phones
# got no message push / no call ringing until a human noticed. One transient
# MySQL/Apache hiccup must not take realtime down for hours.
#
# It restarts node after any exit, with backoff while crashes repeat, and keeps
# the previous cycle's log (*.prev.log) so a crash loop stays readable.
#
# Stop it: create tool/.realtime.stop (restart-realtime.ps1 does this when it
# replaces the server). ASCII-only + CRLF on purpose (PowerShell 5.1).
param(
  [string] $Root = (Split-Path -Parent $PSScriptRoot),
  [string] $ApiBase = 'http://127.0.0.1/Jamiatussunnah_apps',
  [int] $DelaySec = 3,
  [int] $MaxDelaySec = 60
)
$ErrorActionPreference = 'SilentlyContinue'

$stop = Join-Path $Root 'tool\.realtime.stop'
$log  = Join-Path $Root 'tool\.realtime.log'
$err  = Join-Path $Root 'tool\.realtime.err.log'
$prev = Join-Path $Root 'tool\.realtime.prev.log'
$prevErr = Join-Path $Root 'tool\.realtime.prev.err.log'

function Stamp([string]$m) {
  Add-Content -Path $log -Value ((Get-Date).ToString('s') + ' SUPERVISOR ' + $m)
}

$delay = $DelaySec
while (-not (Test-Path $stop)) {
  # keep evidence of the previous cycle instead of truncating it away
  if ((Test-Path $log) -and (Get-Item $log).Length -gt 0) {
    Move-Item -Path $log -Destination $prev -Force
    if (Test-Path $err) { Move-Item -Path $err -Destination $prevErr -Force }
  }
  $t0 = Get-Date
  $p = Start-Process -FilePath 'node' `
        -ArgumentList 'tool/realtime-server/server.js', '--api-base', $ApiBase `
        -WorkingDirectory $Root -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError $err
  Stamp ("started node pid=" + $p.Id + " api=" + $ApiBase)

  while ($p -and -not $p.HasExited) {
    if (Test-Path $stop) { break }
    Start-Sleep -Milliseconds 1000
  }

  if (Test-Path $stop) {
    if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Stamp 'stop file found - supervisor exiting'
    break
  }

  $ran = [int]((Get-Date) - $t0).TotalSeconds
  if ($ran -lt 15) {
    # crash loop: back off (3 -> 6 -> 12 ... capped) so logs/CPU stay sane
    $delay = [Math]::Min($MaxDelaySec, $delay * 2)
    Stamp ("node exited after ${ran}s (fast failure) - retry in ${delay}s")
  } else {
    $delay = $DelaySec
    Stamp ("node exited after ${ran}s - retry in ${delay}s")
  }
  Start-Sleep -Seconds $delay
}
