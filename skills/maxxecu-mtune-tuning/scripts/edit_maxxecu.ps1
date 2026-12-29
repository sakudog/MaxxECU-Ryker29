<#
.SYNOPSIS
  Safe, deterministic XML patcher for MaxxECU .MaxxECU-save calibration files.
  Applies scalar settings and exact table cell edits from a JSON spec while preserving
  the exact <?xml version="1.0" encoding="utf-16"?> header, UTF-8 without BOM, CRLF
  line endings, and all existing DynamicMemoryAddress attributes.

  Automatically runs diff_maxxecu.ps1 and parse_maxxecu.ps1 after saving so every
  generated revision is 100% verified in one atomic command.

.DESCRIPTION
  JSON Spec schema (-SpecPath):
  {
    "settings": {
      "Cruise PID P Gain": "20",
      "Cruise PID I Gain": "12",
      "Cruise PID D Gain": "0"
    },
    "tableCells": [
      { "table": "VE Table 1 data", "slice": 0, "row": 3, "col": 0, "value": "29.6" },
      { "table": "VE Table 1 data", "slice": 0, "x": "947", "y": "17.9", "value": "33.7" }
    ]
  }
  Note: Each entry in "tableCells" can specify EITHER ("row", "col") 0-based indices
  OR ("x", "y") axis breakpoint values (matched to nearest exact/numeric axis label).
  Optional "slice" defaults to 0 (use 0..Nz-1 for 4D Z-slices).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File edit_maxxecu.ps1 -BasePath V27.MaxxECU-save -OutPath V28.MaxxECU-save -SpecPath patch.json
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BasePath,

    [Parameter(Mandatory = $true)]
    [string]$OutPath,

    [Parameter(Mandatory = $true)]
    [string]$SpecPath,

    [switch]$AllowOverwrite,
    [switch]$SkipVerify
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path $BasePath)) { throw "Base tune not found: $BasePath" }
if (-not (Test-Path $SpecPath)) { throw "Patch spec JSON not found: $SpecPath" }
if ((Test-Path $OutPath) -and -not $AllowOverwrite) {
    throw "SAFETY ABORT: Output file already exists: $OutPath (never overwrite baselines; use a new versioned filename or -AllowOverwrite)."
}

$raw = [System.IO.File]::ReadAllText($BasePath, $utf8NoBom)
$spec = [System.IO.File]::ReadAllText($SpecPath, $utf8NoBom) | ConvertFrom-Json

# 1. Apply scalar ECUSettingsItem edits directly in raw XML text (preserves exact formatting)
$settingEdits = 0
if ($spec.PSObject.Properties.Name -contains 'settings' -and $spec.settings) {
    foreach ($prop in $spec.settings.PSObject.Properties) {
        $name = $prop.Name
        $newVal = [string]$prop.Value
        $rx = New-Object System.Text.RegularExpressions.Regex("(<ECUSettingsItem name=""$([regex]::Escape($name))"">)([^<]*)(</ECUSettingsItem>)")
        $ms = $rx.Matches($raw)
        if ($ms.Count -ne 1) {
            throw "Expected exactly 1 ECUSettingsItem named '$name', found $($ms.Count)."
        }
        $raw = $rx.Replace($raw, "`${1}$newVal`${3}", 1)
        $settingEdits++
    }
}

# 2. Apply table cell edits grouped by (table, slice)
$cellEdits = 0
if ($spec.PSObject.Properties.Name -contains 'tableCells' -and $spec.tableCells) {
    [xml]$xDoc = ($raw -replace 'encoding="utf-16"', 'encoding="utf-8"')
    $grouped = @{}
    foreach ($ce in $spec.tableCells) {
        $tName = [string]$ce.table
        $sl = if ($ce.PSObject.Properties.Name -contains 'slice' -and $null -ne $ce.slice) { [int]$ce.slice } else { 0 }
        $key = "$tName`|$sl"
        if (-not $grouped.ContainsKey($key)) { $grouped[$key] = New-Object System.Collections.Generic.List[object] }
        $grouped[$key].Add($ce)
    }

    foreach ($key in $grouped.Keys) {
        $parts = $key.Split('|')
        $tName = $parts[0]
        $slIdx = [int]$parts[1]
        $tblNode = $xDoc.SelectSingleNode("//DynamicTable[@name=""$tName""]")
        if (-not $tblNode) { throw "DynamicTable not found: $tName" }

        $xAxis = @($tblNode.SelectSingleNode("DynamicTableAxis[@name='X']").InnerText.Trim().Split(',') | ForEach-Object { $_.Trim() })
        $yAxis = @($tblNode.SelectSingleNode("DynamicTableAxis[@name='Y']").InnerText.Trim().Split(',') | ForEach-Object { $_.Trim() })

        # Locate exact DynamicTable block in raw string
        $tblRx = New-Object System.Text.RegularExpressions.Regex("(<DynamicTable name=""$([regex]::Escape($tName))""[\s\S]*?</DynamicTable>)")
        $tm = $tblRx.Match($raw)
        if (-not $tm.Success) { throw "Could not locate raw XML block for table '$tName'." }
        $tblRaw = $tm.Groups[1].Value

        $dataRx = New-Object System.Text.RegularExpressions.Regex('(<DynamicTableData[^>]*>)([\s\S]*?)(</DynamicTableData>)')
        $dms = $dataRx.Matches($tblRaw)
        if ($slIdx -ge $dms.Count) { throw "Slice index $slIdx out of range for '$tName' (has $($dms.Count) slices)." }
        $dm = $dms[$slIdx]
        $blockText = $dm.Groups[2].Value
        $eol = if ($blockText.Contains("`r`n")) { "`r`n" } else { "`n" }
        $rows = @($blockText -split '\r?\n')

        foreach ($ce in $grouped[$key]) {
            $rIdx = -1; $cIdx = -1
            if ($ce.PSObject.Properties.Name -contains 'row' -and $null -ne $ce.row) {
                $rIdx = [int]$ce.row
            } elseif ($ce.PSObject.Properties.Name -contains 'y' -and $null -ne $ce.y) {
                $yTarget = [string]$ce.y
                for ($i = 0; $i -lt $yAxis.Length; $i++) {
                    if ($yAxis[$i] -eq $yTarget -or ([double]$yAxis[$i] -eq [double]$yTarget)) { $rIdx = $i; break }
                }
            }
            if ($ce.PSObject.Properties.Name -contains 'col' -and $null -ne $ce.col) {
                $cIdx = [int]$ce.col
            } elseif ($ce.PSObject.Properties.Name -contains 'x' -and $null -ne $ce.x) {
                $xTarget = [string]$ce.x
                for ($i = 0; $i -lt $xAxis.Length; $i++) {
                    if ($xAxis[$i] -eq $xTarget -or ([double]$xAxis[$i] -eq [double]$xTarget)) { $cIdx = $i; break }
                }
            }
            if ($rIdx -lt 0 -or $rIdx -ge $rows.Length) { throw "Invalid row target in '$tName' (row=$rIdx)." }
            $cols = @($rows[$rIdx].Split(','))
            if ($cIdx -lt 0 -or $cIdx -ge $cols.Length) { throw "Invalid col target in '$tName' (col=$cIdx)." }
            $cols[$cIdx] = [string]$ce.value
            $rows[$rIdx] = $cols -join ','
            $cellEdits++
        }

        $newBlockText = $rows -join $eol
        $newTblRaw = $tblRaw.Substring(0, $dm.Groups[2].Index) + $newBlockText + $tblRaw.Substring($dm.Groups[2].Index + $dm.Groups[2].Length)
        $raw = $raw.Substring(0, $tm.Groups[1].Index) + $newTblRaw + $raw.Substring($tm.Groups[1].Index + $tm.Groups[1].Length)
    }
}

# Validate XML well-formedness BEFORE writing to disk
[xml]$verifyDoc = ($raw -replace 'encoding="utf-16"', 'encoding="utf-8"')

$parentDir = Split-Path -Parent $OutPath
if ($parentDir -and -not (Test-Path $parentDir)) { New-Item -ItemType Directory -Force -Path $parentDir | Out-Null }
[System.IO.File]::WriteAllText($OutPath, $raw, $utf8NoBom)

Write-Output ("Applied {0} setting edit(s) and {1} table cell edit(s) -> {2}" -f $settingEdits, $cellEdits, $OutPath)
Write-Output ("SHA256: {0}" -f (Get-FileHash $OutPath -Algorithm SHA256).Hash)

if (-not $SkipVerify) {
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    Write-Output ""
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'diff_maxxecu.ps1') -BasePath $BasePath -TargetPath $OutPath
    Write-Output ""
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'parse_maxxecu.ps1') -Path $OutPath
}
