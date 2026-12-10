<#
  tool/release-ota.ps1 — এক ক্লিকে সম্পূর্ণ রিলিজ ও OTA প্যাকেজ প্রস্তুতকরণ:
    ১. build-apk.ps1 -VersionBump patch (সংস্করণ বৃদ্ধি ও ৪টি রিলিজ APK বিল্ড)
    ২. php tool/apk-abi-check.php (B1-B16 গেট টেস্ট ও নিরাপত্তা যাচাই)
    ৩. php tool/deploy/build-updates-zip.php (updates/ + api/version.php সহ জিপ তৈরি)
#>
param(
  [ValidateSet('none', 'patch', 'minor', 'major')] [string] $VersionBump = 'patch',
  [switch] $NoBump,
  [switch] $SkipClean,
  [switch] $Universal,
  [switch] $CopyOnly,
  [string] $Root = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host " [Jamiatussunnah Apps] এক ক্লিকে রিলিজ ও OTA প্যাকেজ তৈরি" -ForegroundColor Cyan
Write-Host "=================================================================" -ForegroundColor Cyan
Write-Host ""

# ধাপ ১: APK বিল্ড ও প্রমোশন
Write-Host "[1/3] APK বিল্ড ও সংস্করণ বৃদ্ধি..." -ForegroundColor Yellow
$buildParams = @{}
if ($NoBump -or $CopyOnly) {
    $buildParams['NoBump'] = $true
} elseif ($VersionBump -ne 'none') {
    $buildParams['VersionBump'] = $VersionBump
}
if ($SkipClean) { $buildParams['SkipClean'] = $true }
if ($Universal) { $buildParams['Universal'] = $true }
if ($CopyOnly)  { $buildParams['CopyOnly'] = $true }

& "$PSScriptRoot\build-apk.ps1" @buildParams
if (-not $?) {
    Write-Host ""
    Write-Host "ধাপ ১ ব্যর্থ: APK বিল্ড সম্পন্ন হয়নি!" -ForegroundColor Red
    exit 1
}

# ধাপ ২: ABI ও নিরাপত্তা গেট যাচাই (B1-B16)
Write-Host ""
Write-Host "[2/3] APK ও ABI নিরাপত্তা গেট যাচাই (B1-B16)..." -ForegroundColor Yellow
& php "$PSScriptRoot\apk-abi-check.php"
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "ধাপ ২ ব্যর্থ: গেট যাচাই পাস করেনি!" -ForegroundColor Red
    exit $LASTEXITCODE
}

# ধাপ ৩: OTA আপডেট জিপ তৈরি (updates/ + api/version.php)
Write-Host ""
Write-Host "[3/3] লাইভ সার্ভারের জন্য OTA আপডেট জিপ তৈরি..." -ForegroundColor Yellow
& php "$PSScriptRoot\deploy\build-updates-zip.php"
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "ধাপ ৩ ব্যর্থ: OTA জিপ তৈরি সম্পন্ন হয়নি!" -ForegroundColor Red
    exit $LASTEXITCODE
}

$zipPath = "$PSScriptRoot\deploy\jamiatussunnah-updates.zip"
$zipSize = if (Test-Path $zipPath) { [Math]::Round((Get-Item $zipPath).Length / 1MB, 1) } else { 0 }

Write-Host ""
Write-Host "=================================================================" -ForegroundColor Green
Write-Host " সম্পূর্ণ সফল! রিলিজ ও OTA প্যাকেজ প্রস্তুত।" -ForegroundColor Green
Write-Host "=================================================================" -ForegroundColor Green
Write-Host ""
Write-Host " প্রস্তুতকৃত প্যাকেজ: $zipPath ($zipSize MB)" -ForegroundColor White
Write-Host ""
Write-Host " লাইভ সার্ভারে ডেপ্লয় করার সহজ ধাপ (এক ক্লিকে Extract):" -ForegroundColor Cyan
Write-Host "   1. cPanel File Manager খুলুন।"
Write-Host "   2. লাইভ সাইটের Document Root-এ যান (যেখানে admin, api, updates থাকে)।"
Write-Host "   3. Upload বাটনে ক্লিক করে jamiatussunnah-updates.zip ফাইলটি দিন।"
Write-Host "   4. ফাইলে Right Click করে Extract চাপুন।"
Write-Host "   -> updates ফোল্ডার এবং api/version.php দুটিই একসাথে আপডেট হয়ে যাবে!" -ForegroundColor Green
Write-Host ""