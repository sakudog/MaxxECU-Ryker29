<#
.SYNOPSIS
  Exact node-by-node XML differ for MaxxECU .MaxxECU-save files (and embedded tunes inside .MaxxECU-Zip-log).
  Prints exact scalar diffs, axis diffs, DynamicMemoryAddress diffs, and axis-labeled (X, Y, Z) table cell diffs.
  Use after every calibration edit (mandatory verification) AND on every incoming log from a previously tuned
  vehicle to automatically surface any settings or table changes made between revisions.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File diff_maxxecu.ps1 -BasePath V27.MaxxECU-save -TargetPath V28.MaxxECU-save
  powershell -NoProfile -ExecutionPolicy Bypass -File diff_maxxecu.ps1 -BasePath Paul_V5.MaxxECU-save -TargetPath NewLog.MaxxECU-Zip-log
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BasePath,

    [Parameter(Mandatory = $true)]
    [string]$TargetPath,

    [switch]$IncludeUnusedPdm,
    [int]$MaxCellsPerTable = 40
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Load-TuneXml([string]$path) {
    if (-not (Test-Path $path)) { throw "File not found: $path" }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $raw = ''
    $label = [System.IO.Path]::GetFileName($path)
    if ($bytes.Length -ge 4 -and $bytes[0] -eq 0x50 -and $bytes[1] -eq 0x4B) {
        $z = [System.IO.Compression.ZipFile]::OpenRead($path)
        try {
            $entry = $z.Entries | Where-Object { $_.Name -match '\.MaxxECU-save$' } | Select-Object -First 1
            if (-not $entry) { throw "No embedded .MaxxECU-save found inside archive: $path" }
            $label = "$label::$($entry.Name)"
            $ms = New-Object System.IO.MemoryStream
            $s = $entry.Open(); $s.CopyTo($ms); $s.Close()
            $raw = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
        } finally { $z.Dispose() }
    } else {
        $raw = [System.Text.Encoding]::UTF8.GetString($bytes)
    }
    $clean = $raw -replace 'encoding="utf-16"', 'encoding="utf-8"'
    [xml]$doc = $clean
    return [pscustomobject]@{ Label = $label; Xml = $doc }
}

function Parse-Axis([System.Xml.XmlElement]$tbl, [string]$axName) {
    if (-not $tbl) { return @() }
    $ax = $tbl.SelectSingleNode("DynamicTableAxis[@name='$axName']")
    if (-not $ax -or [string]::IsNullOrWhiteSpace($ax.InnerText)) { return @() }
    return @($ax.InnerText.Trim().Split(',') | ForEach-Object { $_.Trim() })
}

$a = Load-TuneXml $BasePath
$b = Load-TuneXml $TargetPath

Write-Output "================================================================"
Write-Output "MAXXECU EXACT XML DIFF"
Write-Output "================================================================"
Write-Output "Base   : $($a.Label)"
Write-Output "Target : $($b.Label)"
Write-Output ""

$sA = @{}; foreach ($n in $a.Xml.SelectNodes('//ECUSettingsItem')) { $sA[$n.GetAttribute('name')] = $n.InnerText }
$sB = @{}; foreach ($n in $b.Xml.SelectNodes('//ECUSettingsItem')) { $sB[$n.GetAttribute('name')] = $n.InnerText }

$sDiffs = 0
$pdmSkipped = 0
foreach ($k in (($sA.Keys + $sB.Keys) | Sort-Object -Unique)) {
    if ($sA[$k] -ne $sB[$k]) {
        if (-not $IncludeUnusedPdm -and $k -match '^PDM[12] ' -and ($sB[$k] -eq '0' -or $sA[$k] -eq '0')) {
            $pdmSkipped++
            continue
        }
        $sDiffs++
        Write-Output ("SETTING: {0} : '{1}' -> '{2}'" -f $k, $sA[$k], $sB[$k])
    }
}
Write-Output ("Total Setting Diffs: {0}{1}" -f $sDiffs, $(if ($pdmSkipped -gt 0) { " ($pdmSkipped unused PDM1/PDM2 default diffs omitted; pass -IncludeUnusedPdm to show)" } else { "" }))
Write-Output ""

$tA = @{}; foreach ($n in $a.Xml.SelectNodes('//DynamicTable')) { $tA[$n.GetAttribute('name')] = $n }
$tB = @{}; foreach ($n in $b.Xml.SelectNodes('//DynamicTable')) { $tB[$n.GetAttribute('name')] = $n }

$tDiffs = 0
foreach ($k in (($tA.Keys + $tB.Keys) | Sort-Object -Unique)) {
    $xmlA = if ($tA.ContainsKey($k)) { $tA[$k].OuterXml } else { '' }
    $xmlB = if ($tB.ContainsKey($k)) { $tB[$k].OuterXml } else { '' }
    if ($xmlA -ne $xmlB) {
        $tDiffs++
        Write-Output "TABLE  : $k"
        foreach ($ax in @('X', 'Y', 'Z')) {
            $axA = if ($tA.ContainsKey($k)) { $tA[$k].SelectSingleNode("DynamicTableAxis[@name='$ax']") } else { $null }
            $axB = if ($tB.ContainsKey($k)) { $tB[$k].SelectSingleNode("DynamicTableAxis[@name='$ax']") } else { $null }
            $strA = if ($axA) { "Src=$($axA.GetAttribute('AxisDataSource')) [$($axA.InnerText)]" } else { '(none)' }
            $strB = if ($axB) { "Src=$($axB.GetAttribute('AxisDataSource')) [$($axB.InnerText)]" } else { '(none)' }
            if ($strA -ne $strB) {
                Write-Output "  Axis $ax OLD: $strA"
                Write-Output "  Axis $ax NEW: $strB"
            }
        }

        $xLabels = Parse-Axis $tB[$k] 'X'
        if ($xLabels.Length -eq 0) { $xLabels = Parse-Axis $tA[$k] 'X' }
        $yLabels = Parse-Axis $tB[$k] 'Y'
        if ($yLabels.Length -eq 0) { $yLabels = Parse-Axis $tA[$k] 'Y' }
        $zLabels = Parse-Axis $tB[$k] 'Z'
        if ($zLabels.Length -eq 0) { $zLabels = Parse-Axis $tA[$k] 'Z' }

        $nodesA = $null; if ($tA.ContainsKey($k)) { $nodesA = $tA[$k].SelectNodes('DynamicTableData') }
        $nodesB = $null; if ($tB.ContainsKey($k)) { $nodesB = $tB[$k].SelectNodes('DynamicTableData') }
        $cntA = if ($null -ne $nodesA) { $nodesA.Count } else { 0 }
        $cntB = if ($null -ne $nodesB) { $nodesB.Count } else { 0 }
        $maxSlices = [Math]::Max($cntA, $cntB)
        $cellDiffs = 0

        for ($sl = 0; $sl -lt $maxSlices; $sl++) {
            $dmaA = if ($sl -lt $cntA) { $nodesA.Item($sl).GetAttribute('DynamicMemoryAddress') } else { '(none)' }
            $dmaB = if ($sl -lt $cntB) { $nodesB.Item($sl).GetAttribute('DynamicMemoryAddress') } else { '(none)' }
            if ($dmaA -ne $dmaB) {
                Write-Output ("  [WARN] Slice {0} DynamicMemoryAddress CHANGED: '{1}' -> '{2}'" -f $sl, $dmaA, $dmaB)
            }

            $txtA = if ($sl -lt $cntA) { $nodesA.Item($sl).InnerText.Trim() } else { '' }
            $txtB = if ($sl -lt $cntB) { $nodesB.Item($sl).InnerText.Trim() } else { '' }
            $l1 = if ($txtA) { @($txtA -split '\r?\n') } else { @() }
            $l2 = if ($txtB) { @($txtB -split '\r?\n') } else { @() }
            $maxR = [Math]::Max($l1.Length, $l2.Length)
            $zTag = if ($maxSlices -gt 1) {
                $zv = if ($sl -lt $zLabels.Length) { $zLabels[$sl] } else { $sl }
                "Z[$sl]=$zv | "
            } else { "" }

            for ($r = 0; $r -lt $maxR; $r++) {
                $r1 = if ($r -lt $l1.Length) { ([string]$l1[$r]).Trim() } else { '' }
                $r2 = if ($r -lt $l2.Length) { ([string]$l2[$r]).Trim() } else { '' }
                if ($r1 -ne $r2) {
                    $c1 = if ($r1) { @($r1.Split(',')) } else { @() }
                    $c2 = if ($r2) { @($r2.Split(',')) } else { @() }
                    $maxC = [Math]::Max($c1.Length, $c2.Length)
                    $yVal = if ($r -lt $yLabels.Length) { $yLabels[$r] } else { "row$r" }
                    for ($c = 0; $c -lt $maxC; $c++) {
                        $v1 = if ($c -lt $c1.Length) { ([string]$c1[$c]).Trim() } else { '(none)' }
                        $v2 = if ($c -lt $c2.Length) { ([string]$c2[$c]).Trim() } else { '(none)' }
                        if ($v1 -ne $v2) {
                            $cellDiffs++
                            if ($cellDiffs -le $MaxCellsPerTable) {
                                $xVal = if ($c -lt $xLabels.Length) { $xLabels[$c] } else { "col$c" }
                                Write-Output ("  {0}X={1}, Y={2} (r{3},c{4}): '{5}' -> '{6}'" -f $zTag, $xVal, $yVal, $r, $c, $v1, $v2)
                            }
                        }
                    }
                }
            }
        }
        if ($cellDiffs -gt $MaxCellsPerTable) {
            Write-Output ("  ... and {0} more changed cell(s) (pass -MaxCellsPerTable to show all)" -f ($cellDiffs - $MaxCellsPerTable))
        }
    }
}
Write-Output "Total Table Diffs  : $tDiffs"
