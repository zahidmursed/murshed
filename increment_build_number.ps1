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
    # IMPORTANT: read with explicit UTF-8, never plain Get-Content.
    # Windows PowerShell 5.1 decodes BOM-less files using the ANSI codepage,
    # so Bangla text in pubspec.yaml would be mangled and written back mangled,
    # and the build would then fail on YAML (this broke builds before - 7a3a92f).
    $content = [System.IO.File]::ReadAllText($pubspec, [System.Text.Encoding]::UTF8)
    if ($content -match '(?m)^(version:\s*(\d+\.\d+\.\d+)\+(\d+))\s*$') {
        $oldLine = $Matches[1]
        $oldBuild = [int]$Matches[3]
        $newBuild = $oldBuild + 1
        $newLine = "version: $($Matches[2])+$newBuild"

        # Replace only the version line (never -replace across the whole file),
        # so no other line - Bangla comments included - moves by even one bit.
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

        # Safety net: re-read and confirm the line count did not change.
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
