<#
    tool/prune-apache-logs.ps1 — rotatelogs-এর ঘোরানো পুরোনো লগ ৭ দিন পর মুছে ফেলে।
    (২০২৬-১১-০৭: `access.log` ১৫ GB / `Jamiatussunnah_apps-access.log` ৪৫০ MB
    বেড়ে যাওয়ার মূল কারণ লগ কখনোই ঘোরানো/মোছা হতো না।)

    চালানোর নিয়ম: `tool/clean-apache-logs.ps1` এটিকেই প্রতিদিন ০৪:১৫-এর
    টাস্ক হিসেবে বসায় (`JamiatussunnahApacheLogPrune`); হাতেও চলে।

    ফল: `tool/prune-apache-logs.log` (ছোট, ASCII-প্রধান)।
#>
param(
    [string]$LogDir = 'D:\xampp\apache\logs',
    [int]$KeepDays = 7,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$out = Join-Path (Split-Path -Parent $PSCommandPath) 'prune-apache-logs.log'
$cut = (Get-Date).AddDays(-$KeepDays)

function Log($m) {
    Add-Content -Path $out -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding UTF8
}

$files = @(Get-ChildItem -Path $LogDir -Filter '*-????-??-??.log' -File -ErrorAction SilentlyContinue)
Log ("START  dir=$LogDir keep=$KeepDays days scanned=$($files.Count) dry=$DryRun")
$freed = 0
foreach ($f in $files) {
    if ($f.LastWriteTime -lt $cut) {
        $bytes = $f.Length
        if ($DryRun) { Log ("DRYRUN would delete {0}  {1:N0} bytes" -f $f.Name, $bytes) }
        else {
            Remove-Item -LiteralPath $f.FullName -Force
            $freed += $bytes
            Log ("DELETED {0}  {1:N0} bytes" -f $f.Name, $bytes)
        }
    } else {
        Log ("KEPT    {0}  (LastWriteTime={1})" -f $f.Name, $f.LastWriteTime.ToString('yyyy-MM-dd'))
    }
}
Log ("DONE    files=$($files.Count) freed=$($freed.ToString('N0')) bytes")
Write-Output ("PRUNE_DONE scanned=" + $files.Count + " freed=" + $freed + " log=$out")
