<#
.SYNOPSIS
  Automated regression & privacy hygiene test suite for maxxecu-tuning plugin (v1.6.0+).
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$passed = 0; $failed = 0

function Assert-Test([string]$Name, [scriptblock]$Block) {
    try {
        & $Block
        Write-Output ("[PASS] {0}" -f $Name)
        $script:passed++
    } catch {
        Write-Output ("[FAIL] {0}: {1}" -f $Name, $_.Exception.Message)
        $script:failed++
    }
}

Write-Output ("=== MAXXECU PLUGIN REGRESSION SUITE ({0}) ===" -f $repoRoot)

Assert-Test "plugin.json schema & version" {
    $pj = Get-Content -Raw (Join-Path $repoRoot "plugin.json") | ConvertFrom-Json
    if ($pj.name -ne "maxxecu-tuning") { throw "Unexpected name: $($pj.name)" }
    if ($pj.version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid semver: $($pj.version)" }
}

Assert-Test "All .ps1 scripts have zero AST syntax errors" {
    $scripts = Get-ChildItem -Path $repoRoot -Filter "*.ps1" -Recurse
    if ($scripts.Count -lt 4) { throw "Expected >=4 scripts, found $($scripts.Count)" }
    foreach ($s in $scripts) {
        $tok = $null; $err = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($s.FullName, [ref]$tok, [ref]$err)
        if ($err.Count -gt 0) { throw "$($s.Name): $($err[0].Message)" }
    }
}

Assert-Test "Privacy hygiene scan (no personal emails or hardcoded user paths)" {
    $hits = Get-ChildItem -Path $repoRoot -Recurse -File |
        Where-Object { $_.Extension -notin @('.png', '.jpg', '.jpeg', '.svg') -and $_.FullName -notmatch '\\\.git\\' -and $_.Name -ne 'run_tests.ps1' } |
        Select-String -Pattern "C:\\Users\\(?!<YourUsername>)[A-Za-z0-9._-]+|@gmail\.com" -SimpleMatch:$false
    if ($hits) {
        $msg = ($hits | ForEach-Object { "$($_.Filename):$($_.LineNumber)" }) -join ", "
        throw "Found personal data references: $msg"
    }
}

Assert-Test "render_customer_dyno.ps1 renders verified 1920x1080 desktop & 1080x1920 story PNGs" {
    $renderer = Join-Path $repoRoot "skills\maxxecu-customer-experience\scripts\render_customer_dyno.ps1"
    $tmpD = Join-Path $env:TEMP ("mx_dyno_" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $tmpD -Force | Out-Null
    try {
        $sp = Join-Path $tmpD "spec.json"
        $so = @{
            badgeText = "SYNTH MAXX"
            title = "Synthetic MaxxECU Estimated Dyno"
            subtitle = "Test WOT Telemetry"
            engineSpecLine1 = "6.2L LS3 · NA"
            drivetrainSpecLine1 = "ZF 8HP70 CAN"
            curvePoints = @(@{ rpm = 3000; tq = 380 }, @{ rpm = 5252; tq = 400 }, @{ rpm = 6500; tq = 355 })
        }
        [System.IO.File]::WriteAllText($sp, ($so | ConvertTo-Json -Depth 5), $utf8NoBom)
        & $renderer -SpecJson $sp -Format both -OutDir $tmpD -OutBaseName "TestDyno" | Out-Null
        Add-Type -AssemblyName System.Drawing
        $dI = [System.Drawing.Image]::FromFile((Join-Path $tmpD "TestDyno_Desktop_1920x1080.png"))
        $sI = [System.Drawing.Image]::FromFile((Join-Path $tmpD "TestDyno_Story_1080x1920.png"))
        try {
            if ($dI.Width -ne 1920 -or $dI.Height -ne 1080) { throw "Bad desktop dimensions" }
            if ($sI.Width -ne 1080 -or $sI.Height -ne 1920) { throw "Bad story dimensions" }
        } finally { $dI.Dispose(); $sI.Dispose() }
    } finally {
        Remove-Item -LiteralPath $tmpD -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Output ""
Write-Output ("Results: {0} PASSED, {1} FAILED" -f $passed, $failed)
if ($failed -gt 0) { exit 1 }
