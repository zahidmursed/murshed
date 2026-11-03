# tool/install-lan-ca.ps1  (ASCII ONLY - same reason as install-realtime-service.ps1)
#
# Why: the admin browser call panel (P3b, admin/call.php) needs HTTPS for
# getUserMedia, and HTTPS on this PC uses OUR OWN LAN certificate authority
# (tool/lan-tls, created by tool/enable-wss.bat). Phones already trust it - the
# Flutter app pins the CA inside the APK. A desktop browser does not, so Chrome
# shows a certificate warning and, worse, a page loaded through an untrusted
# connection is treated as non-secure in some flows.
#
# This installs ONLY the CA certificate (never the private key - that stays in
# tool/lan-tls and is git-ignored) into the local machine's Trusted Root store,
# which is what Chrome on Windows reads.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tool\install-lan-ca.ps1 [-Uninstall] [-Verify]
#
# Double-click tool\install-lan-ca.bat instead if you want the UAC prompt handled
# for you. Undo later with -Uninstall (removes only this CA by thumbprint).

[CmdletBinding()]
param(
  [switch]$Uninstall,
  [switch]$Verify
)

$ErrorActionPreference = 'Stop'
$caFile = Join-Path $PSScriptRoot 'lan-tls\dakhila-lan-ca.crt'

function Step($m) { Write-Host $m -ForegroundColor Cyan }
function Warn($m) { Write-Host $m -ForegroundColor Yellow }

if (-not (Test-Path $caFile)) {
  throw ("CA file not found: " + $caFile + " - create it first with tool\enable-wss.bat")
}

$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $caFile
$tp = $cert.Thumbprint
Step ("LAN CA: " + $cert.Subject)
Step ("not after: " + $cert.NotAfter + "   thumbprint: " + $tp)

function InStore() {
  $found = Get-ChildItem Cert:\LocalMachine\Root -ErrorAction SilentlyContinue |
           Where-Object { $_.Thumbprint -eq $tp }
  return [bool]$found
}

if ($Uninstall) {
  if (InStore) {
    Step 'Removing this CA from LocalMachine\Root (only this thumbprint)...'
    certutil -delstore Root $tp | Out-Null
    if (InStore) { throw 'Still present - run from an elevated prompt' }
    Step 'Removed. Phones are unaffected (they pin the CA inside the APK).'
  } else {
    Warn 'Not installed - nothing to remove.'
  }
  return
}

if ($Verify) {
  if (InStore) { Step 'TRUSTED on this PC (LocalMachine\Root)'; return }
  Warn 'NOT in LocalMachine\Root - double-click tool\install-lan-ca.bat (accept UAC).'
  exit 1
}

if (InStore) {
  Step 'Already trusted - nothing changed (idempotent).'
  return
}

# Writing to LocalMachine\Root needs Administrator; say so clearly instead of
# failing with an opaque access-denied.
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()
          ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  throw 'Not elevated - double-click tool\install-lan-ca.bat and accept the UAC prompt.'
}

Step 'Adding the CA certificate to LocalMachine\Root (public cert only, no key)...'
certutil -addstore -f Root $caFile | Out-Null
if (-not (InStore)) { throw 'certutil reported success but the cert is not in the store' }
Step 'Trusted. Chrome/Edge pick this up immediately; if a tab is already open, reload it.'
Step ("Now open: https://127.0.0.1/Jamiatussunnah_apps/admin/call.php  (or the LAN IP)")
