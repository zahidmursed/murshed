# ============================================================
# increment_build_number.ps1 - bumps the build number (+N) in
# pubspec.yaml by 1, saves it, and prints the new number.
# Called by build_*.bat via for /f.
# NOTE: ASCII-only messages (Windows PowerShell 5.1 parses
# non-BOM UTF-8 files as ANSI and chokes on Bangla strings).
# ============================================================
$ErrorActionPreference = "Stop"
$pubspec = Join-Path $PSScriptRoot "pubspec.yaml"

try {
    # **গুরুত্বপূর্ণ:** `Get-Content -Raw` ছাড়া সরাসরি UTF-8 দিয়ে পড়ি।
    # Windows PowerShell 5.1 `Get-Content` স্বয়ংক্রিয়ভাবে ANSI কোডপেজে
    # পড়ে — ফলে ফাইলের বাংলা ম্ল্যাঞ্জড হয়ে আবার UTF-8 হিসেবে লেখা হয়
    # (প্রতিবার আরেক ধাপ বেশি ক্ষতি)। বিল্ড তখন YAML-ই পার্স করতে পারে না।
    $content = [System.IO.File]::ReadAllText($pubspec, [System.Text.Encoding]::UTF8)
    if ($content -match '(?m)^(version:\s*(\d+\.\d+\.\d+)\+(\d+))\s*$') {
        $oldLine = $Matches[1]
        $oldBuild = [int]$Matches[3]
        $newBuild = $oldBuild + 1
        $newLine = "version: $($Matches[2])+$newBuild"

        # শুধু version-লাইনটি বদলাই (পুরো ফাইলে -replace নয়) — যাতে
        # অন্য কোনো লাইন (বাংলা কমেন্টসহ) এক বিটও না নডে।
        $nl = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
        $lines = $content -split "`r?`n"
        $hit = 0
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -eq $oldLine) { $lines[$i] = $newLine; $hit++ }
        }
        if ($hit -ne 1) {
            Write-Error "version line found $hit times (expected 1) - aborted"
            exit 1
        }
        [System.IO.File]::WriteAllText($pubspec, ($lines -join $nl),
            (New-Object System.Text.UTF8Encoding($false)))

        # নিরাপত্তা-জাল: লেখার পর আবার পড়ে দেখি অন্য লাইন অক্ষত কি না।
        $after = [System.IO.File]::ReadAllText($pubspec, [System.Text.Encoding]::UTF8) -split "`r?`n"
        if ($after.Count -ne $lines.Count) {
            Write-Error "pubspec.yaml line count changed unexpectedly"
            exit 1
        }
        [Console]::Error.WriteLine("pubspec.yaml build number incremented: $oldBuild -> $newBuild")
        Write-Output $newBuild
    } else {
        Write-Error "Pattern 'version: x.y.z+N' not found in pubspec.yaml"
        exit 1
    }
} catch {
    Write-Error "Failed to increment build number: $_"
    exit 1
}
