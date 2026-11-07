<#
    tool/ota-download-log.ps1 — ফোন সত্যিই OTA নামিয়েছে কি না লগ থেকে মাপে।

    কেন দরকার: Apache-র প্রতি-সাইট লগ (`Jamiatussunnah_apps-access.log`) লিখতে
    ব্যস্ত থাকায় Git Bash-এর `grep` "Device or resource busy" দেয়, আর পুরোনো
    মাপ পুনরুত্পাদন-যোগ্য থাকে না। এখানে .NET FileStream `FileShare::ReadWrite`
    দিয়ে লকের ভেতর থেকেই শেষ অংশ পড়া হয়।

    ব্যবহার:
      powershell -NoProfile -ExecutionPolicy Bypass -File tool/ota-download-log.ps1
      powershell ... -File tool/ota-download-log.ps1 -Pattern "call_state.php" -TailMB 30
#>
param(
    [string]$Path = '',
    [string]$Pattern = 'download_apk',
    [string]$DateRegex = (Get-Date -Format 'dd\/MMM\/yyyy'),
    [int]$TailMB = 12
)

$ErrorActionPreference = 'Stop'
# ০৭/Nov ১৪:৪৭ থেকে লগ rotatelogs-এ ঘোরানো → নাম `Jamiatussunnah_apps-access-YYYY-MM-DD.log`;
# পথ না-দিলে আজকের-নামের ফাইলটি (না-থাকলে সবচেয়ে নতুনটি) নিজে থেকেই বেছে নেওয়া হয়
if (-not $Path) {
    $dir = 'D:\xampp\apache\logs'
    $cands = @(Get-ChildItem -Path $dir -Filter 'Jamiatussunnah_apps-access*.log' -File -ErrorAction SilentlyContinue |
               Sort-Object LastWriteTime -Descending)
    if ($cands.Count -eq 0) { throw "লগ পাওয়া যায়নি: $dir\Jamiatussunnah_apps-access*.log" }
    $today = Get-Date -Format 'yyyy-MM-dd'
    $pick = $cands | Where-Object { $_.Name -like "*$today*" } | Select-Object -First 1
    if (-not $pick) { $pick = $cands[0] }
    $Path = $pick.FullName
}
if (-not (Test-Path -LiteralPath $Path)) { throw "লগ পাওয়া যায়নি: $Path" }

$fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
try {
    $bytes = [Math]::Min($fs.Length, ($TailMB * 1MB))
    $fs.Seek($fs.Length - $bytes, [System.IO.SeekOrigin]::Begin) | Out-Null
    $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::ASCII)
    $hits = New-Object System.Collections.Generic.List[string]
    $dateLines = 0
    $matched = 0
    while (-not $sr.EndOfStream) {
        $line = $sr.ReadLine()
        if ($line -match $DateRegex) {
            $dateLines++
            if ($line -match $Pattern) { $matched++; $hits.Add($line) }
        }
    }
    $sr.Close()
} finally {
    $fs.Close()
}

Write-Output ("LOG=" + $Path)
Write-Output ("TAIL_MB=" + $TailMB + "  DATE_LINES=" + $dateLines + "  PATTERN=" + $Pattern + "  HITS=" + $matched)
foreach ($h in $hits | Select-Object -Last 20) {
    Write-Output $h.Substring(0, [Math]::Min(118, $h.Length))
}
