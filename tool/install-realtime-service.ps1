# tool/install-realtime-service.ps1  (ASCII ONLY - see commit 7a3a92f and
# tool/restart-realtime.ps1: Windows PowerShell 5.1 mis-decodes non-ASCII .ps1
# text, and a garbled comment once broke a whole APK build. Console output here
# is therefore English; the .bat wrapper explains the steps in Bengali.)
#
# Why: the realtime WebSocket server (tool/realtime-server/server.js) is what
# makes chat push, presence and incoming-call rings work. If this office PC
# reboots, the server dies silently and every phone falls back to 4-second
# polling - which cannot deliver a call ring fast enough (measured, PLAN
# -MESSAGING-CALL.md 11.8). This script makes it start again on its own:
#   1. probes node.exe (no install, no PATH change)
#   2. opens firewall TCP <Port> for the LAN subnets only (never 0.0.0.0/0)
#   3. writes a tiny ASCII wrapper: tool/realtime-service.cmd
#   4. registers Scheduled Task "Jamiatussunnah-Realtime" (at logon) and runs it
#   5. verifies http://127.0.0.1:<Port>/health answers
#
# Nothing is deleted besides the task/rules this script itself owns (by name).
# Firewall + task registration need administrator rights: run it through
# tool/install-realtime-service.bat (double-click, accept UAC).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tool\install-realtime-service.ps1 [-DryRun] [-Uninstall] [-Verify]

[CmdletBinding()]
param(
  [int]$Port = 8090,
  [string]$ApiBase = 'http://127.0.0.1/Jamiatussunnah_apps',
  [switch]$DryRun,
  [switch]$Uninstall,
  [switch]$Verify
)

$ErrorActionPreference = 'Stop'
$taskName = 'Jamiatussunnah-Realtime'
$ruleName = 'Jamiatussunnah Realtime WS'
$root   = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$server = Join-Path $root 'tool\realtime-server\server.js'
$logFile = Join-Path $root 'tool\.realtime.log'        # same file restart-realtime.ps1 writes
$errFile = Join-Path $root 'tool\.realtime.err.log'
$wrapper = Join-Path $root 'tool\realtime-service.cmd'

function Step($msg) { Write-Host $msg -ForegroundColor Cyan }
function Warn($msg) { Write-Host $msg -ForegroundColor Yellow }

function HealthCheck([int]$tries) {
  for ($i = 1; $i -le $tries; $i++) {
    try {
      $h = Invoke-RestMethod -Uri ("http://127.0.0.1:$Port/health") -TimeoutSec 4
      if ($h.ok) {
        Step ("HEALTH OK up_s=" + $h.up_s + " sockets=" + $h.sockets +
              " users=" + $h.users + " tail_id=" + $h.tail_id +
              " ping_ms=" + $h.ping_ms + " alive_ms=" + $h.alive_ms +
              " has_key=" + $h.has_key)
        return $true
      }
    } catch {
      Warn ("  attempt " + $i + " of " + $tries + ": " + $_.Exception.Message)
      Start-Sleep -Seconds 2
    }
  }
  return $false
}

Step ("repo root: " + $root)
Step ("task: " + $taskName + "   port: " + $Port + "   api-base: " + $ApiBase)

if (-not (Test-Path $server)) { throw ("server.js not found: " + $server) }

if ($Uninstall) {
  Step 'Removing the task and firewall rules this script owns (no files deleted)...'
  if (-not $DryRun) {
    schtasks /Delete /TN $taskName /F 2>$null | Out-Null
    netsh advfirewall firewall delete rule name="$ruleName" 2>$null | Out-Null
    if (Test-Path $wrapper) { Remove-Item $wrapper -Force }
  }
  Step 'Uninstall done. If a detached server is still running: tool/restart-realtime.ps1 or stop it in Task Manager.'
  return
}

if ($Verify) {
  # Status in one place: is the task configured to autostart, what did its last
  # run return, and does the server actually answer? (2026-11-07: "Last Result
  # 0xC000013A" with a logon-only trigger explained a whole-morning outage that
  # the panel could only report as "realtime down".)
  try {
    $t = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
    $i = $t | Get-ScheduledTaskInfo
    $tNames = @($t.Triggers | ForEach-Object { $_.CimClass.CimClassName -replace 'MSFT_Task', '' })
    Write-Host ("task state=" + $t.State + " lastRun=" + $i.LastRunTime +
                " lastResult=0x" + ('{0:X8}' -f ($i.LastTaskResult)) +
                " triggers=" + ($tNames -join '+'))
    Write-Host ("settings: StartWhenAvailable=" + $t.Settings.StartWhenAvailable +
                " DisallowStartIfOnBatteries=" + $t.Settings.DisallowStartIfOnBatteries +
                " RestartCount=" + $t.Settings.RestartCount +
                " ExecutionTimeLimit=" + $t.Settings.ExecutionTimeLimit +
                " Multiple=" + $t.Settings.MultipleInstances)
    if ($tNames -notcontains 'BootTrigger') {
      Warn '  no At-startup trigger - a reboot leaves realtime down until the next logon. Re-run the .bat.'
    }
  } catch {
    Warn ("task not registered: " + $_.Exception.Message)
  }
  if (HealthCheck 3) { return }
  throw ("No /health answer on 127.0.0.1:$Port - check: schtasks /Query /TN $taskName /V /FL")
}

$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) { throw 'node.exe not on PATH - install Node (this PC had v24) before registering the task' }
Step ("node: " + $node.Source)

# ---- firewall: LAN subnets only (never 0.0.0.0/0) --------------------------
$rules = @('192.168.100.0/24', '192.168.137.0/24')   # office router / PC hotspot
Step ("firewall inbound TCP " + $Port + " from: " + ($rules -join ', '))
if (-not $DryRun) {
  # Delete first: `netsh add rule` with the same name ADDS a duplicate each
  # re-run (this script has been run several times), so the panel-side audit
  # could not say how many rules it owned. This script owns the name, so
  # removing-and-adding keeps exactly one rule per subnet.
  netsh advfirewall firewall delete rule name="$ruleName" | Out-Null
  foreach ($r in $rules) {
    netsh advfirewall firewall add rule name="$ruleName" dir=in action=allow `
      protocol=TCP localport=$Port remoteip=$r | Out-Null
  }
}

# ---- wrapper: keep the scheduled command short and quoting-safe -------------
# WHY a single string: the old version built these lines with @() + multi-line
# concatenation. Measured 2026-11-04: that produced 17 lines instead of 4 (the
# newlines landed INSIDE the quotes), so tool/realtime-service.cmd was broken
# and the scheduled task returned "Last Result 255" - i.e. "realtime starts
# after a PC reboot" was only a claim on paper. Now: one string with explicit
# CRLF, line count verified after writing, and the wrapper launches the
# SUPERVISOR loop (tool/realtime-loop.ps1) instead of node, so a dead process
# restarts itself. ASCII-only: Windows PowerShell 5.1 mis-decodes non-ASCII
# script text without a BOM.
$loop = Join-Path $root 'tool\realtime-loop.ps1'
if (-not (Test-Path $loop)) { throw ("supervisor loop not found: " + $loop) }
$nl = "`r`n"
$wrapText = '@echo off' + $nl +
  'rem Generated by tool/install-realtime-service.ps1 - do not edit by hand.' + $nl +
  'rem Runs the supervisor (restarts node after any exit); stop via tool\.realtime.stop.' + $nl +
  'cd /d "' + $root + '"' + $nl +
  'powershell -NoProfile -ExecutionPolicy Bypass -File "' + $loop + '" -Root "' + $root + '"' + $nl
Step ("wrapper: " + $wrapper)
if (-not $DryRun) {
  [IO.File]::WriteAllText($wrapper, $wrapText, [Text.Encoding]::ASCII)
  $got = @((([IO.File]::ReadAllText($wrapper)) -split "`r`n") | Where-Object { $_ -ne '' }).Count
  if ($got -ne 5) {
    throw ("wrapper has " + $got + " lines, expected 5 - quoting bug; task NOT registered")
  }
}

# ---- scheduled task: start at logon, then run now --------------------------
Step ("registering task " + $taskName)
if (-not $DryRun) {
  # ONLOGON + LIMITED is enough here: the server only writes inside this project
  # and binds 0.0.0.0:$Port. /F replaces an older copy of THIS task only.
  schtasks /Create /TN $taskName /SC ONLOGON /RL LIMITED /F `
    /TR "`"$wrapper`"" | Out-Null

  # MEASURED 2026-11-07: the panel said "realtime down" all morning. Root cause
  # chain: the only trigger was "at logon", today's logon run died instantly
  # (Last Result 0xC000013A = the console got cancelled) without ever reaching
  # the supervisor loop, and nothing retried - so ws was dead for hours while
  # every phone sat in 4-second polling. A logon-only, never-retried task is
  # not an autostart. Harden it (needs the same elevation this script already
  # requires): At startup + start-when-available + 2 retries + no battery
  # block + no 72-hour kill (the default ExecutionTimeLimit stopped a
  # long-running supervisor after 3 days) + IgnoreNew (supervisor also has an
  # own mutex/port guard, so a double start stays harmless).
  try {
    $t = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
    $triggers = @($t.Triggers)
    if (-not ($triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' })) {
      $triggers += New-ScheduledTaskTrigger -AtStartup
    }
    $s = $t.Settings
    $s.DisallowStartIfOnBatteries = $false
    $s.StopIfGoingOnBatteries = $false
    $s.StartWhenAvailable = $true
    $s.RestartCount = 2
    $s.RestartInterval = 'PT1M'
    $s.ExecutionTimeLimit = 'PT0S'          # long-running service, never auto-killed
    $s.MultipleInstances = 'IgnoreNew'
    Set-ScheduledTask -TaskName $taskName -Trigger $triggers -Settings $s | Out-Null
    Step '  task hardened: AtStartup + AtLogon, StartWhenAvailable, retries 2x/1min, no battery block, no 72h kill'
  } catch {
    Warn ("  could not harden the task: " + $_.Exception.Message)
    Warn '  realtime still works until the next reboot/logon - re-run this script through the .bat (UAC).'
  }

  schtasks /Run /TN $taskName | Out-Null
  Start-Sleep -Seconds 3
}

if ($DryRun) {
  Warn 'DryRun - nothing was written, registered or opened. Plan shown above.'
  return
}

if (HealthCheck 4) {
  Step 'Done. The realtime server now comes back after a reboot/logon.'
  Step ("log: " + $logFile + "   stderr: " + $errFile)
  Step ("status: powershell -NoProfile -ExecutionPolicy Bypass -File tool\install-realtime-service.ps1 -Verify")
  Step ("remove: ... -Uninstall")
  return
}
throw ("Server did not answer /health. Check: schtasks /Query /TN $taskName /V /FL and " + $errFile)
