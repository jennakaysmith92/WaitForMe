# Builds Data\GameData.lua (Wait For Me's quest data) from the in-game export.
#
# Steps (see Export.lua):
#   1. In game, with Questie loaded:  /wfm export   (wait for "Export done")
#   2. /reload, so the game writes the export to its saved variables file
#   3. From the WaitForMe folder, run:
#        powershell -ExecutionPolicy Bypass -File tools\build-data.ps1
#   4. In game:  /wfm export clear   then /reload
#
# The game saves the export as a list of text lines inside WaitForMe.lua in
# WTF\Account\<your account>\SavedVariables. This script finds the newest such
# file, takes those lines back out (undoing the game's escaping), and writes them
# to Data\GameData.lua. It only reads the saved variables file; it never changes it.

$ErrorActionPreference = "Stop"
$addonDir = Split-Path -Parent $PSScriptRoot                  # ...\AddOns\WaitForMe
$gameDir = Resolve-Path (Join-Path $addonDir "..\..\..")      # ...\_forever_
$outFile = Join-Path $addonDir "Data\GameData.lua"

# Find the newest WaitForMe saved variables file that holds an export.
$candidates = Get-ChildItem (Join-Path $gameDir "WTF\Account\*\SavedVariables\WaitForMe.lua") -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending
$source = $candidates | Where-Object { Select-String -Path $_.FullName -Pattern '^WaitForMeExport = \{' -Quiet } |
    Select-Object -First 1
if (-not $source) {
    Write-Output "No export found. In game: /wfm export, wait for 'Export done', then /reload and run this again."
    exit 1
}
Write-Output "Reading $($source.FullName) (saved $($source.LastWriteTime))"

# Undo the game's escaping inside one saved string: \\ \" \n \r \t and \ddd.
function Unescape([string]$s) {
    return [regex]::Replace($s, '\\(\d{1,3}|.)', {
        param($m)
        $c = $m.Groups[1].Value
        switch -CaseSensitive ($c) {
            'n' { return "`n" }
            'r' { return "`r" }
            't' { return "`t" }
            default {
                if ($c -match '^\d+$') { return [string][char][int]$c }
                return $c # \\ -> \   and   \" -> "
            }
        }
    })
}

# Read the file as UTF-8 and collect the strings of WaitForMeExport.lines, in order.
$inExport = $false
$inLines = $false
$lines = New-Object System.Collections.Generic.List[string]
foreach ($line in [System.IO.File]::ReadLines($source.FullName, [System.Text.Encoding]::UTF8)) {
    if (-not $inExport) {
        if ($line -match '^WaitForMeExport = \{') { $inExport = $true }
        continue
    }
    if ($line -match '^\}') { break }                         # end of WaitForMeExport
    if (-not $inLines) {
        if ($line -match '^\s*\["lines"\] = \{') { $inLines = $true }
        continue
    }
    if ($line -match '^\s*\},?\s*$') { $inLines = $false; continue } # end of the list
    $m = [regex]::Match($line, '^\s*"(.*)",\s*(--.*)?$')
    if ($m.Success) { $lines.Add((Unescape $m.Groups[1].Value)) }
}

if ($lines.Count -lt 10) {
    Write-Output "The export looks empty or unfinished ($($lines.Count) lines). Run /wfm export again and wait for 'Export done' before /reload."
    exit 1
}

New-Item -ItemType Directory -Force (Split-Path $outFile) | Out-Null
# UTF-8 without a byte-order mark, which is what the game expects.
[System.IO.File]::WriteAllLines($outFile, $lines, (New-Object System.Text.UTF8Encoding($false)))
$size = [math]::Round((Get-Item $outFile).Length / 1MB, 2)
Write-Output "Wrote $outFile ($($lines.Count) lines, $size MB)."
Write-Output $lines[1]
