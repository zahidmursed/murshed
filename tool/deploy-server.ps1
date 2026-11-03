<#
  tool/deploy-server.ps1 — server/ ফোল্ডার থেকে লাইভ Apache রুটে ডিপ্লয়।

  প্রেক্ষাপট: এই পিসিতে Apache হোস্ট করে `http://localhost/Jamiatussunnah_apps/api/`,
  অর্থাৎ রিপো-রুট নিজেই ওয়েবরুট (ডিপ্লয় আর্টিফ্যাক্ট: api/, schema.sql,
  smoke-test.ps1, SETUP-XAMPP.md, uploads/) — সেগুলো git-এ নয় (.gitignore দেখুন)।

  ব্যবহার:
    pwsh -File tool/deploy-server.ps1                     # এই রিপো-রুটে
    pwsh -File tool/deploy-server.ps1 -Target D:\xampp\htdocs\dakhila

  নীতি:
    * config.php কখনোই চুপচাপ ওভাররাইট হয় না — টার্গেটে ভিন্ন কনটেন্ট থাকলে
      স্কিপ করে সতর্কবার্তা দেয় (`-ForceConfig` দিলে কপি করবে)।
    * `uploads/` এর ছবি/ডক ছোঁয়া হয় না (শুধু uploads/.htaccess কপি)।
    * DB-তে কিছু লেখা হয় না; কপির পর প্রতিটি ফাইলের হ্যাশ মিলিয়ে যাচাই হয়।
#>
param(
  [string]$Target = (Join-Path $PSScriptRoot '..'),
  [switch]$ForceConfig,
  # server/updates/*.apk (~২৪MB) কপি না করে শুধু API/অ্যাডমিন ডিপ্লয় করতে।
  # নতুন বিল্ড প্রকাশের সময় সাধারণত বাদ দিলেই হবে — APK তো
  # "flutter build" + ম্যানুয়াল কপির পর ইতিমধ্যেই ওয়েবরুটে থাকে।
  [switch]$SkipUpdates
)

$ErrorActionPreference = 'Stop'
$serverDir = (Resolve-Path (Join-Path $PSScriptRoot '..\server')).Path
$targetDir = (Resolve-Path $Target).Path

Write-Host "ডিপ্লয়: $serverDir  →  $targetDir" -ForegroundColor Cyan

$files = @()
$files += Get-ChildItem (Join-Path $serverDir 'api') -File | ForEach-Object {
  @{ Src = $_.FullName; Rel = "api/$($_.Name)" }
}
# api/data/ — ট্রান্সলিটার লুকআপ-টেবিল (নাম → ইংরেজি/আরবি)
$apiData = Join-Path $serverDir 'api\data'
if (Test-Path $apiData) {
  Get-ChildItem $apiData -Recurse -File -Force | ForEach-Object {
    $rel = $_.FullName.Substring($apiData.Length + 1) -replace '\\', '/'
    $files += @{ Src = $_.FullName; Rel = "api/data/$rel" }
  }
}
# updates/ — সার্ভার-চালিত APK আপডেট। এখানে .apk ও .apk_hash.json
# এলে deploy-server.ps1 এখন সেগুলোও কপি করে (আগে শুধু api/data ছিল)।
# বাদ দিতে চাইলে -SkipUpdates সুইচ ব্যবহার করুন (APK বড়, ~২৪MB)।
if (-not $SkipUpdates) {
  $updDir = Join-Path $serverDir 'updates'
  if (Test-Path $updDir) {
    Get-ChildItem $updDir -Recurse -File -Force | ForEach-Object {
      $rel = $_.FullName.Substring($updDir.Length + 1) -replace '\\', '/'
      $files += @{ Src = $_.FullName; Rel = "updates/$rel" }
    }
  }
}
foreach ($f in @('schema.sql', 'smoke-test.ps1', 'SETUP-XAMPP.md')) {
  $p = Join-Path $serverDir $f
  if (Test-Path $p) { $files += @{ Src = $p; Rel = $f } }
}
$upHt = Join-Path $serverDir 'uploads\.htaccess'
if (Test-Path $upHt) { $files += @{ Src = $upHt; Rel = 'uploads/.htaccess' } }
# রুট `.htaccess` — ডিরেক্টরি-লিস্টিং/সোর্স/ডেটা/ডাম্প ওয়েব থেকে বন্ধ রাখে
$rootHt = Join-Path $serverDir 'htdocs.htaccess'
if (Test-Path $rootHt) { $files += @{ Src = $rootHt; Rel = '.htaccess' } }
# admin/ ওয়েব-প্যানেল (পুরো ট্রি, dotfile সহ)
$adminDir = Join-Path $serverDir 'admin'
if (Test-Path $adminDir) {
  Get-ChildItem $adminDir -Recurse -File -Force | ForEach-Object {
    $rel = $_.FullName.Substring($adminDir.Length + 1) -replace '\\', '/'
    $files += @{ Src = $_.FullName; Rel = "admin/$rel" }
  }
}

$copied = 0; $same = 0; $skipped = 0
foreach ($f in $files) {
  $dst = Join-Path $targetDir ($f.Rel -replace '/', '\')
  $dstDir = Split-Path $dst -Parent
  if (-not (Test-Path $dstDir)) { New-Item -ItemType Directory -Force $dstDir | Out-Null }

  $srcHash = (Get-FileHash $f.Src).Hash
  $dstExists = Test-Path $dst
  if ($dstExists) {
    $dstHash = (Get-FileHash $dst).Hash
    if ($dstHash -eq $srcHash) { $same++; continue }
    if ($f.Rel -eq 'api/config.php' -and -not $ForceConfig) {
      Write-Warning "স্কিপ: $($f.Rel) — টার্গেটে ভিন্ন কনফিগ (ক্রেডেনশিয়াল?) আছে। ওভাররাইট করতে -ForceConfig দিন।"
      $skipped++; continue
    }
  }

  Copy-Item $f.Src $dst -Force
  $newHash = (Get-FileHash $dst).Hash
  if ($newHash -ne $srcHash) { throw "কপি-যাচাই ব্যর্থ: $($f.Rel)" }
  Write-Host ("  [COPY] {0}" -f $f.Rel) -ForegroundColor Green
  $copied++
}

Write-Host "সম্পন্ন — কপি: $copied · আগেই সমান: $same · স্কিপ: $skipped" -ForegroundColor Cyan
Write-Host "যাচাই: http://localhost/Jamiatussunnah_apps/api/ping.php" -ForegroundColor Yellow
