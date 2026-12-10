<#
  tool/build-apk.ps1 — একটিই বিল্ড-স্ক্রিপ্ট: টার্মিনাল, VS Code টাস্ক — সব পথেই
  **বিল্ড নম্বর (এবং চাইলে ভার্সন নেমও) স্বয়ংক্রিয়ভাবে বাড়ে**।

  ⚠️ সরাসরি `flutter build apk` চালালে pubspec.yaml-এর নম্বর বাড়ে **না**। Android-এ
  আপডেট-ইনস্টল কাজ করতে প্রতিটি APK-র build number আগেরটার চেয়ে বড় হতে হয়,
  তাই এই স্ক্রিপ্ট (বা রুটের build_*.bat) দিয়েই বিল্ড করুন।

  চালান (PowerShell 7 বা Windows PowerShell 5.1 — দুটোতেই):
    pwsh -File tool/build-apk.ps1                        # build+1 (version-name অপরিবর্তিত)
    pwsh -File tool/build-apk.ps1 -VersionBump patch      # build+1 এবং 2.1.1 → 2.1.2
    pwsh -File tool/build-apk.ps1 -VersionBump minor      # build+1 এবং 2.1.1 → 2.2.0
    pwsh -File tool/build-apk.ps1 -Universal              # এক ফাইল, সব ABI
    pwsh -File tool/build-apk.ps1 -Trial -TrialDays 30    # ৩০ দিনের ট্রায়াল APK
    pwsh -File tool/build-apk.ps1 -NoBump                 # নম্বর না বাড়িয়ে বিল্ড
    pwsh -File tool/build-apk.ps1 -DryRun                 # শুধু হিসাব দেখায়, বিল্ড নয়
    pwsh -File tool/build-apk.ps1 -NoBump -CopyOnly       # existing APK শুধু প্রমোশন

  ⚠️ রুটের build_*.bat ফাইলগুলো এখন **পাতলা ASCII লঞ্চার** (এই স্ক্রিপ্টকেই
  ডাকে)। কারণ: বাংলা-লেখা .bat-এ `chcp 65001`-এর পর cmd ভুল বাইট-অফসেট থেকে
  পড়া শুরু করে — মাপা ২০২৬-১১-০৩, বিল্ড সফল কিন্তু `:copy_apk` লেবেল-রুটিন
  চলেনি, তাই `updates/`-এর ABI-ফাইল পুরোনো (+66) থেকে গেছে (গেট B15)।

  VS Code: Ctrl+Shift+B → "APK: বিল্ড (build+1)"
#>
param(
  # version-name কীভাবে বাড়বে: none (ডিফল্ট) | patch | minor | major
  [ValidateSet('none', 'patch', 'minor', 'major')] [string] $VersionBump = 'none',
  # বিল্ড নম্বর (+N) বাড়াবে না
  [switch] $NoBump,
  # split-per-abi ছাড়া এক ফাইল (সব ফোনে চলে, ফাইল বড়)
  [switch] $Universal,
  # ট্রায়াল বিল্ড (TRIAL_DAYS dart-define)
  [switch] $Trial,
  [ValidateSet(30, 60)] [int] $TrialDays = 30,
  # flutter clean/pub get বাদ দাও
  [switch] $SkipClean,
  # বিল্ডই বাদ — build\app\outputs-এর existing APK শুধু updates/-এ বসায় (রিকভারি)
  [switch] $CopyOnly,
  # updates/ ফোল্ডারে কপি করবে না
  [switch] $NoDeploy,
  # শুধু হিসাব + কমান্ড দেখায় (কিছু বিল্ড/কপি করে না)
  [switch] $DryRun,
  # রিপো-রুট (ডিফল্ট: এই স্ক্রিপ্টের এক ধাপ উপরের ফোল্ডার)
  [string] $Root = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
function Say([string] $m) { Write-Host $m }
function Die([string] $m) {
  Write-Host "ERROR: $m" -ForegroundColor Red
  exit 1
}

# Get-FileHash সব PowerShell-এ মডিউল-অটোলোডের উপর নির্ভর করে; মাপা ২০২৬-১১-০৮:
# বিল্ড-শেল থেকে চালালে `Get-FileHash` পাওয়া যায়নি → কপি-যাচাই ব্যর্থ, trial
# latest.apk কপি হয়েও ABI-ফাইল পুরোনো (B15 split-brain)। তাই সরাসরি .NET।
function Get-Sha256([string] $path) {
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $fs = [System.IO.File]::OpenRead($path)
  try {
    $bytes = $sha.ComputeHash($fs)
    return ([System.BitConverter]::ToString($bytes)).Replace('-', '')
  } finally {
    $fs.Dispose()
    $sha.Dispose()
  }
}

$pubspec = Join-Path $Root 'pubspec.yaml'
if (-not (Test-Path $pubspec)) { Die "pubspec.yaml পাওয়া যায়নি: $pubspec" }

# --- ১) pubspec.yaml পড়া (UTF-8; `Get-Content` নয় — বাংলা ম্ল্যাঞ্জড হয়ে যায়) ---
$text = [IO.File]::ReadAllText($pubspec, [Text.Encoding]::UTF8)
# ⚠️ লাইন CRLF হলে `$` ম্যাচ করে `\n`-এর ঠিক আগে, অর্থাৎ `\r`-এর পরে —
# তাই শেষে `[ \t]*\r?$` দিতে হয় (`\s*$` দিলে `\r` ম্যাচে ঢুকে লাইন-মিলন ভাঙে)।
$rx = '(?m)^version:[ \t]*(\d+)\.(\d+)\.(\d+)\+(\d+)[ \t]*\r?$'
if ($text -notmatch $rx) { Die "pubspec.yaml-এ 'version: x.y.z+N' লাইন নেই" }
$major = [int]$Matches[1]
$minor = [int]$Matches[2]
$patch = [int]$Matches[3]
$build = [int]$Matches[4]
$oldLine = $Matches[0].TrimEnd()

$newBuild = if ($NoBump) { $build } else { $build + 1 }
switch ($VersionBump) {
  'patch' { $patch = $patch + 1 }
  'minor' { $minor = $minor + 1; $patch = 0 }
  'major' { $major = $major + 1; $minor = 0; $patch = 0 }
}
$versionName = "$major.$minor.$patch"
$newLine = "version: $versionName+$newBuild"

# --- ২) শুধু version-লাইনটি বদলাই (বাকি ফাইল এক বিটও নড়ে না) ---
if ($oldLine -ne $newLine) {
  $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = $text -split "`r?`n"
  $hit = 0
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -eq $oldLine) { $lines[$i] = $newLine; $hit++ }
  }
  if ($hit -ne 1) { Die "version লাইন $hit বার মিলেছে (১ বার হওয়া উচিত)" }
  $newText = ($lines -join $nl)
  if ($DryRun) {
    # ⚠️ DryRun কখনো pubspec.yaml লিখবে না (মাপা ২০২৬-১১-০৪: আগের সংস্করণ
    # লিখে ফেলত, ফলে -DryRun-এ +71 দগ্ধ হয়েছে, পরের আসল বিল্ড +72 হয়েছে —
    # "শুধু হিসাব দেখাও" দাবি মিথ্যা ছিল)।
    Say "• (DryRun) সংস্করণ বদলাত: $oldLine  →  $newLine"
  } else {
    [IO.File]::WriteAllText($pubspec, $newText,
      (New-Object Text.UTF8Encoding($false)))
    # নিরাপত্তা-জাল: লেখার পর আবার পড়ে দেখি অন্য কোনো লাইন হারায়নি
    $after = [IO.File]::ReadAllText($pubspec, [Text.Encoding]::UTF8) -split "`r?`n"
    if ($after.Count -ne $lines.Count) { Die 'pubspec.yaml-এর লাইন-সংখ্যা বদলে গেছে' }
    Say "✔ সংস্করণ হালনাগাদ: $oldLine  →  $newLine"
  }
} else {
  Say "• সংস্করণ অপরিবর্তিত: $newLine"
}

# --- ৩) বিল্ড-কমান্ড তৈরি ---
$buildArgs = @('build', 'apk', '--release',
  "--build-number=$newBuild", "--build-name=$versionName")
if (-not $Universal) { $buildArgs += '--split-per-abi' }
if ($Trial) { $buildArgs += "--dart-define=TRIAL_DAYS=$TrialDays" }

if ($DryRun) {
  Say ''
  Say '  (DryRun) যা করা হতো:'
  Say '    flutter clean'
  Say '    flutter pub get'
  Say ("    flutter " + [string]::Join(' ', $buildArgs))
  Say '    APK কপি → updates\jamiatussunnah-apps-latest.apk (+ server\updates)'
  Say ("  ফল: version: $versionName+$newBuild")
  exit 0
}

if (-not (Test-Path (Join-Path $Root 'android\key.properties'))) {
  Die 'Release keystore নেই (android\key.properties) — আগে create_release_keystore.bat চালান'
}

$modeLabel = if ($Universal) { 'universal (সব ABI এক ফাইলে)' } else { 'split-per-abi' }
$trialLabel = if ($Trial) { " · ট্রায়াল $TrialDays দিন" } else { '' }

Push-Location $Root
try {
  if ($CopyOnly) {
    # রিকভারি পথ: APK আগেই তৈরি (যেমন build আটকানো রান থেকে), শুধু প্রমোশন
    Say ''
    Say '[১/৩–২/৩] বাদ (CopyOnly) — existing build\app\outputs\flutter-apk প্রমোশন'
  } else {
    if (-not $SkipClean) {
      Say ''
      Say '[১/৩] flutter clean + pub get ...'
      & flutter clean
      if ($LASTEXITCODE -ne 0) { Die 'flutter clean ব্যর্থ' }
      & flutter pub get
      if ($LASTEXITCODE -ne 0) { Die 'flutter pub get ব্যর্থ' }
    }
    Say ''
    Say "[২/৩] বিল্ড: $versionName+$newBuild · $modeLabel$trialLabel"
    & flutter @buildArgs
    if ($LASTEXITCODE -ne 0) { Die 'flutter build apk ব্যর্থ' }
  }
} finally {
  Pop-Location
}

# --- ৪) সার্ভার-আপডেট ফোল্ডারে কপি (অ্যাপের "অ্যাপস আপডেট" বোতামের জন্য) ---
if ($NoDeploy) {
  Say '• updates/ ফোল্ডারে কপি বাদ (-NoDeploy)'
} else {
  $src = if ($Universal) {
    Join-Path $Root 'build\app\outputs\flutter-apk\app-release.apk'
  } else {
    Join-Path $Root 'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'
  }
  if (-not (Test-Path $src)) { Die "APK ফাইল পাওয়া যায়নি: $src" }

  # Split mode also publishes per-ABI files: version.php/download_apk.php pick
  # the phone's own variant (server/api/_apk_abi.php) - ~3x smaller than universal.
  $abiFiles = @()
  if (-not $Universal) {
    $abiDir = Join-Path $Root 'build\app\outputs\flutter-apk'
    foreach ($a in @('arm64-v8a', 'armeabi-v7a', 'x86_64')) {
      $f = Join-Path $abiDir ('app-' + $a + '-release.apk')
      if (Test-Path $f) { $abiFiles += ,@($a, $f) }
    }
  }

  foreach ($rel in @('updates', 'server\updates')) {
    $parent = Split-Path -Parent (Join-Path $Root $rel)
    if (-not (Test-Path $parent)) { continue }
    $dir = Join-Path $Root $rel
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }

    # কপি + ** যাচাই**: সাইজ ও sha256 মিলিয়ে না দেখলে "কপি হয়েছে" দাবি অন্ধ
    # (মাপা ২০২৬-১১-০৩: cmd-এর ব্যাচ-রিডার বাগে latest.apk কপি হয়েও
    # ABI-ফাইল পুরোনো ছিল — কেউ টের পায়নি)
    $pairs = @(,@($src, (Join-Path $dir 'jamiatussunnah-apps-latest.apk')))
    foreach ($pair in $abiFiles) {
      $pairs += ,@($pair[1], (Join-Path $dir ('jamiatussunnah-apps-latest-' + $pair[0] + '.apk')))
    }
    foreach ($p in $pairs) {
      $fromFile = $p[0]; $toFile = $p[1]
      Copy-Item $fromFile $toFile -Force
      $a = Get-Item $fromFile; $b = Get-Item $toFile
      if ($a.Length -ne $b.Length) {
        Die ('কপি মিলেনি (সাইজ) — ' + (Split-Path -Leaf $toFile) +
             ': ' + $a.Length + ' vs ' + $b.Length)
      }
      $ha = Get-Sha256 $fromFile
      $hb = Get-Sha256 $toFile
      if ($ha -ne $hb) {
        Die ('কপি মিলেনি (sha256) — ' + (Split-Path -Leaf $toFile) + ' নষ্ট')
      }
      Say ('  + ' + (Split-Path -Leaf $toFile) + ' (' + $b.Length + ' বাইট, sha256 মিলেছে)')
    }
    if ($Universal) {
      # A universal build supersedes everything: stale per-ABI files would be
      # handed to phones that ask for an ABI, with a different build number.
      Get-ChildItem -Path $dir -Filter 'jamiatussunnah-apps-latest-*.apk' -ErrorAction SilentlyContinue |
        Remove-Item -Force
    }
    # পুরনো হ্যাশ-ক্যাশ মুছে দিই — নইলে version.php পুরনো sha256 দেখাবে
    $hashFile = Join-Path $dir '.apk_hash.json'
    if (Test-Path $hashFile) { Remove-Item $hashFile -Force }

    # OTA provenance stamp - gate B16 (tool/apk-abi-check.php) reads this, so a
    # trial (time-bombed) build can never masquerade as the plain "latest.apk".
    # ASCII-only JSON: keys/values above are ASCII; Get-Date/ConvertTo-Json safe.
    $prov = [ordered]@{
      built_at              = (Get-Date).ToString('s')
      script                = 'tool/build-apk.ps1'
      trial_days            = $(if ($Trial) { [int]$TrialDays } else { 0 })
      build_number          = [int]$newBuild
      version               = $versionName
      universal             = [bool]$Universal
      abi_files_promoted    = @($abiFiles | ForEach-Object { $_[0] })
    }
    ($prov | ConvertTo-Json -Compress) |
      Set-Content -LiteralPath (Join-Path $dir '.apk_provenance.json') -Encoding ascii
    Say '  + provenance: .apk_provenance.json (trial_days=উপরে, গেট B16 পড়ে)'
    Say "✔ কপি: $rel\jamiatussunnah-apps-latest.apk"
  }
  Say ''
  Say '[৩/৩] সার্ভার-আপডেট প্রস্তুত — অ্যাপ → সেটিংস → সার্ভার সিঙ্ক → অ্যাপস আপডেট'
  Say '     (দূরের সার্ভারে পাঠাতে: pwsh -File tool/deploy-server.ps1)'
}

Say ''
Say "✔ সম্পন্ন — version: $versionName+$newBuild ($modeLabel$trialLabel)"
Say '  APK: build\app\outputs\flutter-apk\'

