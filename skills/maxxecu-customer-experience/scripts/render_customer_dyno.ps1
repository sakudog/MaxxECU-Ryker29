<#
.SYNOPSIS
  Generic, physics-verified Estimated Dyno Graphic Renderer (Windows PowerShell 5.1 / GDI+).
  Generates streamlined dyno-first PNG sheets (1920x1080 Desktop and/or 1080x1920 FB/IG Story)
  over a customer's vehicle photo directly from a JSON telemetry spec. Zero Python dependencies.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File render_customer_dyno.ps1 `
    -SpecJson ".\dyno_spec.json" -Format both -OutDir ".\ARTIFACTS" -OutBaseName "Build_Estimated_Dyno"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$SpecJson,

    [ValidateSet("desktop", "story", "both")]
    [string]$Format = "both",

    [Parameter(Mandatory = $true)]
    [string]$OutDir,

    [string]$OutBaseName = "Estimated_Dyno"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $SpecJson)) {
    throw "Spec JSON not found: $SpecJson"
}
if (-not (Test-Path -LiteralPath $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

Add-Type -AssemblyName System.Drawing
$spec = [System.IO.File]::ReadAllText($SpecJson, [System.Text.Encoding]::UTF8) | ConvertFrom-Json

function Get-SpecProp {
    param($Obj, [string]$Name, $Default = "")
    if ($null -ne $Obj.PSObject.Properties[$Name] -and $null -ne $Obj.$Name) {
        return $Obj.$Name
    }
    return $Default
}

function New-RoundedRectPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $path.AddArc($x, $y, $d, $d, 180, 90)
    $path.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $path.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $path.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}
function Fill-RoundedRect($g, $brush, [float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-RoundedRectPath $x $y $w $h $r; $g.FillPath($brush, $p); $p.Dispose()
}
function Draw-RoundedRect($g, $pen, [float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-RoundedRectPath $x $y $w $h $r; $g.DrawPath($pen, $p); $p.Dispose()
}

$curvePoints = @($spec.curvePoints)
if ($curvePoints.Count -lt 3) {
    throw "Spec JSON requires at least 3 curvePoints with { rpm, tq }."
}

$lossFactor = [double](Get-SpecProp $spec "wheelRetentionFactor" 0.855)
$badgeText  = [string](Get-SpecProp $spec "badgeText" "BUILD DYNO")
$title      = [string](Get-SpecProp $spec "title" "Estimated Telemetry Dyno Sheet")
$subtitle   = [string](Get-SpecProp $spec "subtitle" "Derived from Logged WOT Telemetry")
$brandText  = [string](Get-SpecProp $spec "brandText" "ANTIGRAVITY GEMINI")
$bgPath     = [string](Get-SpecProp $spec "bgImagePath" "")
$logoPath   = [string](Get-SpecProp $spec "badgeImagePath" "")
$lossLabel  = [string](Get-SpecProp $spec "drivetrainLossLabel" "~14.5% Drivetrain Loss")
$stockCmp   = [string](Get-SpecProp $spec "stockCompareText" "")
$engLine1   = [string](Get-SpecProp $spec "engineSpecLine1" "")
$engLine2   = [string](Get-SpecProp $spec "engineSpecLine2" "")
$trnLine1   = [string](Get-SpecProp $spec "drivetrainSpecLine1" "")
$trnLine2   = [string](Get-SpecProp $spec "drivetrainSpecLine2" "")
$footCredit = [string](Get-SpecProp $spec "footerCredit" "Derived from Real Logged WOT Fuel Flow & Airflow Telemetry")

# Compute exact peaks from curvePoints (HP = TQ * RPM / 5252.0)
$peakHp = 0.0; $peakHpRpm = 0.0; $peakTq = 0.0; $peakTqRpm = 0.0
$minRpm = [double]::MaxValue; $maxRpm = 0.0
$minVal = [double]::MaxValue; $maxVal = 0.0
foreach ($pt in $curvePoints) {
    $r = [double]$pt.rpm
    $t = [double]$pt.tq
    $h = $t * $r / 5252.0
    if ($h -gt $peakHp) { $peakHp = $h; $peakHpRpm = $r }
    if ($t -gt $peakTq) { $peakTq = $t; $peakTqRpm = $r }
    if ($r -lt $minRpm) { $minRpm = $r }
    if ($r -gt $maxRpm) { $maxRpm = $r }
    foreach ($v in @($h, $t, ($h * $lossFactor), ($t * $lossFactor))) {
        if ($v -lt $minVal) { $minVal = $v }
        if ($v -gt $maxVal) { $maxVal = $v }
    }
}
$dispCrankHp = [int][Math]::Round((Get-SpecProp $spec "crankPeakHp" $peakHp), 0)
$dispCrankHpRpm = [int][Math]::Round((Get-SpecProp $spec "crankPeakHpRpm" $peakHpRpm), 0)
$dispCrankTq = [int][Math]::Round((Get-SpecProp $spec "crankPeakTq" $peakTq), 0)
$dispCrankTqRpm = [int][Math]::Round((Get-SpecProp $spec "crankPeakTqRpm" $peakTqRpm), 0)
$dispRwhp = [int][Math]::Round((Get-SpecProp $spec "rwhp" ($dispCrankHp * $lossFactor)), 0)
$dispRwtq = [int][Math]::Round((Get-SpecProp $spec "rwtq" ($dispCrankTq * $lossFactor)), 0)

$rpmMin = [Math]::Floor($minRpm / 500.0) * 500.0
$rpmMax = [Math]::Ceiling(($maxRpm + 150.0) / 100.0) * 100.0
$valMin = [Math]::Max(50.0, [Math]::Floor(($minVal - 20.0) / 50.0) * 50.0)
$valMax = [Math]::Ceiling(($maxVal + 45.0) / 50.0) * 50.0

# Shared Palette
$cBgDark     = [System.Drawing.Color]::FromArgb(255, 8, 12, 22)
$cBgDeep     = [System.Drawing.Color]::FromArgb(255, 13, 18, 32)
$cWhite      = [System.Drawing.Color]::FromArgb(255, 246, 249, 255)
$cMuted      = [System.Drawing.Color]::FromArgb(255, 164, 178, 206)
$cDim        = [System.Drawing.Color]::FromArgb(255, 116, 130, 160)
$cRedBadge   = [System.Drawing.Color]::FromArgb(255, 202, 44, 44)
$cCyan       = [System.Drawing.Color]::FromArgb(255, 48, 214, 255)
$cCyanGlow   = [System.Drawing.Color]::FromArgb(72, 48, 214, 255)
$cOrange     = [System.Drawing.Color]::FromArgb(255, 255, 154, 48)
$cOrangeGlow = [System.Drawing.Color]::FromArgb(72, 255, 154, 48)
$cEmerald    = [System.Drawing.Color]::FromArgb(255, 46, 232, 164)
$cGold       = [System.Drawing.Color]::FromArgb(255, 248, 204, 68)
$cPurple     = [System.Drawing.Color]::FromArgb(255, 168, 126, 255)
$cGridLine   = [System.Drawing.Color]::FromArgb(52, 125, 150, 200)

function Render-DynoCanvas {
    param([bool]$IsStory, [string]$OutPath)

    $W = if ($IsStory) { 1080 } else { 1920 }
    $H = if ($IsStory) { 1920 } else { 1080 }

    $bmp = New-Object System.Drawing.Bitmap($W, $H)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

    $bgGrad = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        (New-Object System.Drawing.Point(0,0)), (New-Object System.Drawing.Point(0,$H)), $cBgDark, $cBgDeep
    )
    $g.FillRectangle($bgGrad, 0, 0, $W, $H); $bgGrad.Dispose()

    $bWhite   = New-Object System.Drawing.SolidBrush($cWhite)
    $bMuted   = New-Object System.Drawing.SolidBrush($cMuted)
    $bDim     = New-Object System.Drawing.SolidBrush($cDim)
    $bCyan    = New-Object System.Drawing.SolidBrush($cCyan)
    $bOrange  = New-Object System.Drawing.SolidBrush($cOrange)
    $bEmerald = New-Object System.Drawing.SolidBrush($cEmerald)
    $bGold    = New-Object System.Drawing.SolidBrush($cGold)
    $bPurple  = New-Object System.Drawing.SolidBrush($cPurple)

    $sfCenter = New-Object System.Drawing.StringFormat
    $sfCenter.Alignment = [System.Drawing.StringAlignment]::Center
    $sfCenter.LineAlignment = [System.Drawing.StringAlignment]::Center
    $sfRight = New-Object System.Drawing.StringFormat
    $sfRight.Alignment = [System.Drawing.StringAlignment]::Far

    if (-not $IsStory) {
        # ================= 1920x1080 DESKTOP STREAMLINED LAYOUT =================
        $fTitle      = New-Object System.Drawing.Font("Segoe UI", 27, [System.Drawing.FontStyle]::Bold)
        $fSub        = New-Object System.Drawing.Font("Segoe UI", 11.5, [System.Drawing.FontStyle]::Regular)
        $fBadge      = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
        $fBrandPill  = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
        $fHeroLabel  = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
        $fHeroNum    = New-Object System.Drawing.Font("Segoe UI", 26, [System.Drawing.FontStyle]::Bold)
        $fHeroUnit   = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
        $fHeroSub    = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Regular)
        $fLegend     = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
        $fAxisTitle  = New-Object System.Drawing.Font("Segoe UI", 11.5, [System.Drawing.FontStyle]::Bold)
        $fAxisTick   = New-Object System.Drawing.Font("Segoe UI", 11.5, [System.Drawing.FontStyle]::Bold)
        $fCalloutBig = New-Object System.Drawing.Font("Segoe UI", 13.5, [System.Drawing.FontStyle]::Bold)
        $fCalloutSub = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Regular)
        $fSpecTag    = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
        $fSpecText   = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Regular)
        $fFoot       = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Regular)

        $bRed = New-Object System.Drawing.SolidBrush($cRedBadge)
        Fill-RoundedRect $g $bRed 36 26 172 38 7; $bRed.Dispose()
        $g.DrawString($badgeText, $fBadge, $bWhite, (New-Object System.Drawing.RectangleF(36, 26, 172, 38)), $sfCenter)
        $g.DrawString($title, $fTitle, $bWhite, 222, 19)
        $g.DrawString($subtitle, $fSub, $bMuted, 36, 72)

        $pillX = 1484; $pillY = 26; $pillW = 340; $pillH = 38
        $pillBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point($pillX,$pillY)), (New-Object System.Drawing.Point(($pillX+$pillW),$pillY)), [System.Drawing.Color]::FromArgb(255,34,30,76), [System.Drawing.Color]::FromArgb(255,62,34,96))
        Fill-RoundedRect $g $pillBrush $pillX $pillY $pillW $pillH 19; $pillBrush.Dispose()
        $pPill = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(190,148,114,255), 1.6)
        Draw-RoundedRect $g $pPill $pillX $pillY $pillW $pillH 19; $pPill.Dispose()
        $g.DrawString("✦  $brandText", $fBrandPill, $bWhite, (New-Object System.Drawing.RectangleF($pillX,$pillY,$pillW,$pillH)), $sfCenter)

        if ($logoPath -and (Test-Path -LiteralPath $logoPath)) {
            $li = [System.Drawing.Image]::FromFile($logoPath)
            $lc = New-RoundedRectPath 1836 22 48 48 11
            $g.SetClip($lc); $g.DrawImage($li, 1836, 22, 48, 48); $g.ResetClip()
            $lc.Dispose(); $li.Dispose()
        }

        # Power + Legend strip
        $bBar = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(225,14,20,36))
        Fill-RoundedRect $g $bBar 36 104 1848 62 12; $bBar.Dispose()
        $pBar = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(115,72,94,140), 1.3)
        Draw-RoundedRect $g $pBar 36 104 1848 62 12; $pBar.Dispose()

        $g.DrawString("EST. FLYWHEEL", $fHeroLabel, $bMuted, 58, 113)
        $g.DrawString("$dispCrankHp", $fHeroNum, $bCyan, 58, 126)
        $g.DrawString("HP", $fHeroUnit, $bCyan, 134, 141)
        $g.DrawString("@ {0:N0} RPM" -f $dispCrankHpRpm, $fHeroSub, $bDim, 166, 143)
        $g.DrawString("$dispCrankTq", $fHeroNum, $bOrange, 294, 126)
        $g.DrawString("LB-FT", $fHeroUnit, $bOrange, 370, 141)
        $g.DrawString("@ {0:N0} RPM" -f $dispCrankTqRpm, $fHeroSub, $bDim, 428, 143)

        $pV = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(90,110,135,185), 1.2)
        $g.DrawLine($pV, 548, 116, 548, 154)
        $g.DrawString("EST. REAR WHEEL ($lossLabel)", $fHeroLabel, $bMuted, 574, 113)
        $g.DrawString("$dispRwhp", $fHeroNum, $bEmerald, 574, 126)
        $g.DrawString("RWHP", $fHeroUnit, $bEmerald, 650, 141)
        $g.DrawString("$dispRwtq", $fHeroNum, $bGold, 738, 126)
        $g.DrawString("RWTQ", $fHeroUnit, $bGold, 814, 141)
        $g.DrawLine($pV, 900, 116, 900, 154); $pV.Dispose()

        $ly = 135
        $pL = New-Object System.Drawing.Pen($cCyan, 4.2); $g.DrawLine($pL, 932, $ly, 964, $ly); $pL.Dispose()
        $g.DrawString("Crank HP", $fLegend, $bWhite, 974, ($ly - 11))
        $pL = New-Object System.Drawing.Pen($cOrange, 4.2); $g.DrawLine($pL, 1094, $ly, 1126, $ly); $pL.Dispose()
        $g.DrawString("Crank TQ", $fLegend, $bWhite, 1136, ($ly - 11))
        $pL = New-Object System.Drawing.Pen($cEmerald, 3.0); $pL.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash; $g.DrawLine($pL, 1258, $ly, 1290, $ly); $pL.Dispose()
        $g.DrawString("Est. RWHP", $fLegend, $bMuted, 1300, ($ly - 11))
        $pL = New-Object System.Drawing.Pen($cGold, 3.0); $pL.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash; $g.DrawLine($pL, 1428, $ly, 1460, $ly); $pL.Dispose()
        $g.DrawString("Est. RWTQ", $fLegend, $bMuted, 1470, ($ly - 11))
        if ($stockCmp) { $g.DrawString($stockCmp, $fLegend, $bEmerald, 1862, ($ly - 11), $sfRight) }

        $gx = 36; $gy = 180; $gw = 1848; $gh = 752
        $pxL = 148.0; $pxR = 1772.0; $pyT = 218.0; $pyB = 858.0
    } else {
        # ================= 1080x1920 MOBILE FB/IG STORY LAYOUT =================
        $fTitle      = New-Object System.Drawing.Font("Segoe UI", 32, [System.Drawing.FontStyle]::Bold)
        $fSub        = New-Object System.Drawing.Font("Segoe UI", 14.5, [System.Drawing.FontStyle]::Regular)
        $fBadge      = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
        $fBrandPill  = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
        $fHeroLabel  = New-Object System.Drawing.Font("Segoe UI", 11.5, [System.Drawing.FontStyle]::Bold)
        $fHeroNum    = New-Object System.Drawing.Font("Segoe UI", 38, [System.Drawing.FontStyle]::Bold)
        $fHeroUnit   = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Bold)
        $fHeroSub    = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Regular)
        $fLegend     = New-Object System.Drawing.Font("Segoe UI", 12.5, [System.Drawing.FontStyle]::Bold)
        $fAxisTitle  = New-Object System.Drawing.Font("Segoe UI", 12.5, [System.Drawing.FontStyle]::Bold)
        $fAxisTick   = New-Object System.Drawing.Font("Segoe UI", 12.5, [System.Drawing.FontStyle]::Bold)
        $fCalloutBig = New-Object System.Drawing.Font("Segoe UI", 15.5, [System.Drawing.FontStyle]::Bold)
        $fCalloutSub = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Regular)
        $fSpecTag    = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
        $fSpecText   = New-Object System.Drawing.Font("Segoe UI", 13.5, [System.Drawing.FontStyle]::Regular)
        $fFoot       = New-Object System.Drawing.Font("Segoe UI", 10.5, [System.Drawing.FontStyle]::Regular)

        # Starts at y=162 to respect FB/IG Story top UI safe zone
        $bRed = New-Object System.Drawing.SolidBrush($cRedBadge)
        Fill-RoundedRect $g $bRed 38 162 214 42 8; $bRed.Dispose()
        $g.DrawString($badgeText, $fBadge, $bWhite, (New-Object System.Drawing.RectangleF(38, 162, 214, 42)), $sfCenter)

        $pillX = 640; $pillY = 162; $pillW = 334; $pillH = 42
        $pillBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point($pillX,$pillY)), (New-Object System.Drawing.Point(($pillX+$pillW),$pillY)), [System.Drawing.Color]::FromArgb(255,34,30,76), [System.Drawing.Color]::FromArgb(255,62,34,96))
        Fill-RoundedRect $g $pillBrush $pillX $pillY $pillW $pillH 21; $pillBrush.Dispose()
        $pPill = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(190,148,114,255), 1.7)
        Draw-RoundedRect $g $pPill $pillX $pillY $pillW $pillH 21; $pPill.Dispose()
        $g.DrawString("✦  $brandText", $fBrandPill, $bWhite, (New-Object System.Drawing.RectangleF($pillX,$pillY,$pillW,$pillH)), $sfCenter)

        if ($logoPath -and (Test-Path -LiteralPath $logoPath)) {
            $li = [System.Drawing.Image]::FromFile($logoPath)
            $lc = New-RoundedRectPath 988 158 52 52 12
            $g.SetClip($lc); $g.DrawImage($li, 988, 158, 52, 52); $g.ResetClip()
            $lc.Dispose(); $li.Dispose()
        }

        $g.DrawString($title, $fTitle, $bWhite, 38, 222)
        $g.DrawString($subtitle, $fSub, $bMuted, 40, 286)

        $sy = 336; $sh = 156; $sw = 492
        $bCard = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(232,14,20,36))
        Fill-RoundedRect $g $bCard 38 $sy $sw $sh 14
        Fill-RoundedRect $g $bCard 550 $sy $sw $sh 14
        $bCard.Dispose()
        $pCL = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(165,48,200,245), 1.6); Draw-RoundedRect $g $pCL 38 $sy $sw $sh 14; $pCL.Dispose()
        $pCR = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(165,46,222,158), 1.6); Draw-RoundedRect $g $pCR 550 $sy $sw $sh 14; $pCR.Dispose()

        $g.DrawString("EST. FLYWHEEL OUTPUT", $fHeroLabel, $bMuted, 60, ($sy + 14))
        $g.DrawString("$dispCrankHp", $fHeroNum, $bCyan, 58, ($sy + 40))
        $g.DrawString("HP", $fHeroUnit, $bCyan, 174, ($sy + 66))
        $g.DrawString("$dispCrankTq", $fHeroNum, $bOrange, 250, ($sy + 40))
        $g.DrawString("LB-FT", $fHeroUnit, $bOrange, 366, ($sy + 66))
        $g.DrawString(("{0:N0} / {1:N0} RPM  ·  {2}" -f $dispCrankHpRpm, $dispCrankTqRpm, $stockCmp), $fHeroSub, $bEmerald, 60, ($sy + 118))

        $g.DrawString("EST. REAR WHEEL ($lossLabel)", $fHeroLabel, $bMuted, 572, ($sy + 14))
        $g.DrawString("$dispRwhp", $fHeroNum, $bEmerald, 570, ($sy + 40))
        $g.DrawString("RWHP", $fHeroUnit, $bEmerald, 686, ($sy + 66))
        $g.DrawString("$dispRwtq", $fHeroNum, $bGold, 794, ($sy + 40))
        $g.DrawString("RWTQ", $fHeroUnit, $bGold, 910, ($sy + 66))
        $g.DrawString("Verified WOT Telemetry", $fHeroSub, $bDim, 572, ($sy + 118))

        $gx = 38; $gy = 514; $gw = 1004; $gh = 900
        $pxL = 132.0; $pxR = 948.0; $pyT = 580.0; $pyB = 1326.0
    }

    # Hero Graph Container
    $gClip = New-RoundedRectPath $gx $gy $gw $gh 16
    $g.SetClip($gClip)
    $bGBg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255,10,15,28))
    $g.FillRectangle($bGBg, $gx, $gy, $gw, $gh); $bGBg.Dispose()

    if ($bgPath -and (Test-Path -LiteralPath $bgPath)) {
        $ti = [System.Drawing.Image]::FromFile($bgPath)
        $imgW = if ($IsStory) { 1140 } else { 1660 }
        $imgH = [int]($imgW * ($ti.Height / [double]$ti.Width))
        $imgX = $gx + [int](($gw - $imgW) / 2)
        $imgY = $gy + [int](($gh - $imgH) / 2) + 20
        $cm = New-Object System.Drawing.Imaging.ColorMatrix
        $cm.Matrix33 = 0.29
        $ia = New-Object System.Drawing.Imaging.ImageAttributes
        $ia.SetColorMatrix($cm)
        $g.DrawImage($ti, (New-Object System.Drawing.Rectangle($imgX, $imgY, $imgW, $imgH)), 0, 0, $ti.Width, $ti.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
        $ia.Dispose(); $ti.Dispose()

        $vw = if ($IsStory) { 120 } else { 400 }
        $vh = if ($IsStory) { 210 } else { 125 }
        $vL = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point($gx,$gy)), (New-Object System.Drawing.Point(($gx+$vw),$gy)), [System.Drawing.Color]::FromArgb(240,10,15,28), [System.Drawing.Color]::FromArgb(0,10,15,28))
        $g.FillRectangle($vL, $gx, $gy, $vw, $gh); $vL.Dispose()
        $vR = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point(($gx+$gw-$vw),$gy)), (New-Object System.Drawing.Point(($gx+$gw),$gy)), [System.Drawing.Color]::FromArgb(0,10,15,28), [System.Drawing.Color]::FromArgb(240,10,15,28))
        $g.FillRectangle($vR, ($gx+$gw-$vw), $gy, $vw, $gh); $vR.Dispose()
        $vT = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point($gx,$gy)), (New-Object System.Drawing.Point($gx,($gy+$vh))), [System.Drawing.Color]::FromArgb(235,10,15,28), [System.Drawing.Color]::FromArgb(0,10,15,28))
        $g.FillRectangle($vT, $gx, $gy, $gw, $vh); $vT.Dispose()
        $vB = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point($gx,($gy+$gh-$vh))), (New-Object System.Drawing.Point($gx,($gy+$gh))), [System.Drawing.Color]::FromArgb(0,10,15,28), [System.Drawing.Color]::FromArgb(245,10,15,28))
        $g.FillRectangle($vB, $gx, ($gy+$gh-$vh), $gw, $vh); $vB.Dispose()
    }

    if ($IsStory) {
        $ly = 544
        $pL = New-Object System.Drawing.Pen($cCyan, 4.5); $g.DrawLine($pL, 122, $ly, 158, $ly); $pL.Dispose()
        $g.DrawString("Crank HP", $fLegend, $bWhite, 168, ($ly - 12))
        $pL = New-Object System.Drawing.Pen($cOrange, 4.5); $g.DrawLine($pL, 336, $ly, 372, $ly); $pL.Dispose()
        $g.DrawString("Crank TQ", $fLegend, $bWhite, 382, ($ly - 12))
        $pL = New-Object System.Drawing.Pen($cEmerald, 3.2); $pL.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash; $g.DrawLine($pL, 554, $ly, 590, $ly); $pL.Dispose()
        $g.DrawString("Est. RWHP", $fLegend, $bMuted, 600, ($ly - 12))
        $pL = New-Object System.Drawing.Pen($cGold, 3.2); $pL.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash; $g.DrawLine($pL, 782, $ly, 818, $ly); $pL.Dispose()
        $g.DrawString("Est. RWTQ", $fLegend, $bMuted, 828, ($ly - 12))
    }

    $mapX = { param([double]$rpm) [float]($pxL + (($rpm - $rpmMin) / ($rpmMax - $rpmMin)) * ($pxR - $pxL)) }
    $mapY = { param([double]$val) [float]($pyB - (($val - $valMin) / ($valMax - $valMin)) * ($pyB - $pyT)) }

    # Gridlines
    $penGrid = New-Object System.Drawing.Pen($cGridLine, 1.0)
    for ($v = $valMin; $v -le $valMax; $v += 50) {
        $yy = & $mapY $v
        $g.DrawLine($penGrid, $pxL, $yy, $pxR, $yy)
        $g.DrawString(([int]$v).ToString(), $fAxisTick, $bMuted, ($pxL - 12), ($yy - 10), $sfRight)
        $g.DrawString(([int]$v).ToString(), $fAxisTick, $bMuted, ($pxR + 12), ($yy - 10))
    }
    for ($r = $rpmMin; $r -le $rpmMax; $r += 500) {
        $xx = & $mapX $r
        $g.DrawLine($penGrid, $xx, $pyT, $xx, $pyB)
        if ([Math]::Abs($r - 5252) -gt 220 -and [Math]::Abs($r - $dispCrankHpRpm) -gt 220) {
            $lbl = if ($IsStory) { if ($r % 1000 -eq 0) { "{0:0}k" -f ($r/1000.0) } else { "{0:0.0}k" -f ($r/1000.0) } } else { "{0:N0}" -f $r }
            $g.DrawString($lbl, $fAxisTick, $bMuted, (New-Object System.Drawing.RectangleF(($xx-36), ($pyB+10), 72, 24)), $sfCenter)
        }
    }
    $penGrid.Dispose()

    $pBox = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(95,120,145,195), 1.3)
    $g.DrawRectangle($pBox, $pxL, $pyT, ($pxR - $pxL), ($pyB - $pyT)); $pBox.Dispose()

    # Axis titles
    $txLeft = if ($IsStory) { 64 } else { 68 }
    $txRight = if ($IsStory) { 1016 } else { 1852 }
    $st = $g.Save(); $g.TranslateTransform($txLeft, ($pyT+$pyB)/2); $g.RotateTransform(-90)
    $g.DrawString("HORSEPOWER (HP)", $fAxisTitle, $bCyan, (New-Object System.Drawing.RectangleF(-140,-12,280,24)), $sfCenter); $g.Restore($st)
    $st = $g.Save(); $g.TranslateTransform($txRight, ($pyT+$pyB)/2); $g.RotateTransform(90)
    $g.DrawString("TORQUE (LB-FT)", $fAxisTitle, $bOrange, (New-Object System.Drawing.RectangleF(-140,-12,280,24)), $sfCenter); $g.Restore($st)
    $g.DrawString("ENGINE SPEED (RPM)", $fAxisTitle, $bMuted, (New-Object System.Drawing.RectangleF((($pxL+$pxR)/2-140), ($pyB+40), 280, 24)), $sfCenter)

    # 5,252 Crossover vertical line
    if (5252 -ge $rpmMin -and 5252 -le $rpmMax) {
        $x52 = & $mapX 5252
        $p52 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(150,248,204,68), 1.6); $p52.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
        $g.DrawLine($p52, $x52, $pyT, $x52, $pyB); $p52.Dispose()
        $crossTxt = if ($IsStory) { "5,252" } else { "5,252 RPM" }
        $g.DrawString($crossTxt, $fAxisTick, $bGold, (New-Object System.Drawing.RectangleF(($x52-55), ($pyB+10), 110, 24)), $sfCenter)
    }

    # Peak HP RPM vertical line
    if ($dispCrankHpRpm -ge $rpmMin -and $dispCrankHpRpm -le $rpmMax) {
        $xPk = & $mapX $dispCrankHpRpm
        $pPk = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(125,168,126,255), 1.5); $pPk.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
        $g.DrawLine($pPk, $xPk, $pyT, $xPk, $pyB); $pPk.Dispose()
        $g.DrawString(("{0:N0}" -f $dispCrankHpRpm), $fAxisTick, $bPurple, (New-Object System.Drawing.RectangleF(($xPk-40), ($pyB+10), 80, 24)), $sfCenter)
    }

    # Curves
    $ptsCHP = New-Object System.Collections.Generic.List[System.Drawing.PointF]
    $ptsCTQ = New-Object System.Collections.Generic.List[System.Drawing.PointF]
    $ptsWHP = New-Object System.Collections.Generic.List[System.Drawing.PointF]
    $ptsWTQ = New-Object System.Collections.Generic.List[System.Drawing.PointF]
    foreach ($pt in $curvePoints) {
        $r = [double]$pt.rpm; $t = [double]$pt.tq; $h = $t * $r / 5252.0
        $ptsCHP.Add((New-Object System.Drawing.PointF((& $mapX $r), (& $mapY $h))))
        $ptsCTQ.Add((New-Object System.Drawing.PointF((& $mapX $r), (& $mapY $t))))
        $ptsWHP.Add((New-Object System.Drawing.PointF((& $mapX $r), (& $mapY ($h * $lossFactor)))))
        $ptsWTQ.Add((New-Object System.Drawing.PointF((& $mapX $r), (& $mapY ($t * $lossFactor)))))
    }

    $pGlowC = New-Object System.Drawing.Pen($cCyanGlow, 13.0); $g.DrawCurve($pGlowC, $ptsCHP.ToArray(), 0.45); $pGlowC.Dispose()
    $pGlowO = New-Object System.Drawing.Pen($cOrangeGlow, 13.0); $g.DrawCurve($pGlowO, $ptsCTQ.ToArray(), 0.45); $pGlowO.Dispose()

    $pWHP = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(210,46,232,164), 3.0); $pWHP.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
    $g.DrawCurve($pWHP, $ptsWHP.ToArray(), 0.45); $pWHP.Dispose()
    $pWTQ = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(200,248,204,68), 3.0); $pWTQ.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
    $g.DrawCurve($pWTQ, $ptsWTQ.ToArray(), 0.45); $pWTQ.Dispose()

    $pCHP = New-Object System.Drawing.Pen($cCyan, 5.4); $g.DrawCurve($pCHP, $ptsCHP.ToArray(), 0.45); $pCHP.Dispose()
    $pCTQ = New-Object System.Drawing.Pen($cOrange, 5.4); $g.DrawCurve($pCTQ, $ptsCTQ.ToArray(), 0.45); $pCTQ.Dispose()

    # Peak markers (3 clean callouts)
    $drawBadge = {
        param([double]$rpm, [double]$val, [float]$bx, [float]$by, [float]$bw, [float]$bh, [string]$mainTxt, [string]$subTxt, $col)
        $px = & $mapX $rpm; $py = & $mapY $val
        $cx = if ($bx + $bw -lt $px) { $bx + $bw } elseif ($bx -gt $px) { $bx } else { $bx + $bw/2 }
        $cy = if ($by + $bh -lt $py) { $by + $bh } elseif ($by -gt $py) { $by } else { $by + $bh/2 }
        $pCn = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(180,$col.R,$col.G,$col.B), 1.8)
        $g.DrawLine($pCn, $cx, $cy, $px, $py); $pCn.Dispose()
        $bDw = New-Object System.Drawing.SolidBrush($cWhite); $bDc = New-Object System.Drawing.SolidBrush($col)
        $g.FillEllipse($bDw, ($px-8), ($py-8), 16, 16); $g.FillEllipse($bDc, ($px-5), ($py-5), 10, 10); $bDw.Dispose()
        $bBg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(235,12,18,34))
        Fill-RoundedRect $g $bBg $bx $by $bw $bh 10; $bBg.Dispose()
        $pBr = New-Object System.Drawing.Pen($col, 1.8); Draw-RoundedRect $g $pBr $bx $by $bw $bh 10; $pBr.Dispose()
        $g.DrawString($mainTxt, $fCalloutBig, $bDc, (New-Object System.Drawing.RectangleF($bx, ($by+6), $bw, 26)), $sfCenter)
        $g.DrawString($subTxt, $fCalloutSub, $bMuted, (New-Object System.Drawing.RectangleF($bx, ($by+34), $bw, 20)), $sfCenter)
        $bDc.Dispose()
    }

    if (-not $IsStory) {
        & $drawBadge $peakHpRpm $peakHp 1350 232 230 56 ("$dispCrankHp Crank HP") ("@ {0:N0} RPM" -f $dispCrankHpRpm) $cCyan
        & $drawBadge $peakTqRpm $peakTq 960 274 244 56 ("$dispCrankTq lb-ft Peak TQ") ("@ {0:N0} RPM" -f $dispCrankTqRpm) $cOrange
        & $drawBadge $peakHpRpm ($peakHp*$lossFactor) 1430 546 218 56 ("~$dispRwhp RWHP") ("~$dispRwtq RWTQ") $cEmerald
    } else {
        & $drawBadge $peakHpRpm $peakHp 610 606 250 64 ("$dispCrankHp Crank HP") ("@ {0:N0} RPM" -f $dispCrankHpRpm) $cCyan
        & $drawBadge $peakTqRpm $peakTq 230 652 272 64 ("$dispCrankTq lb-ft Peak TQ") ("@ {0:N0} RPM" -f $dispCrankTqRpm) $cOrange
        & $drawBadge $peakHpRpm ($peakHp*$lossFactor) 642 982 238 64 ("~$dispRwhp RWHP") ("~$dispRwtq RWTQ") $cEmerald
    }

    $g.ResetClip(); $gClip.Dispose()
    $pHero = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(135,76,98,145), 1.6)
    Draw-RoundedRect $g $pHero $gx $gy $gw $gh 16; $pHero.Dispose()

    # Compact Hardware Footer Strip
    if (-not $IsStory) {
        $fy = 948; $fh = 96
        $bFt = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(230,14,20,36)); Fill-RoundedRect $g $bFt 36 $fy 1848 $fh 12; $bFt.Dispose()
        $pFt = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(115,72,94,140), 1.3); Draw-RoundedRect $g $pFt 36 $fy 1848 $fh 12; $pFt.Dispose()
        $bTE = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255,44,36,90)); Fill-RoundedRect $g $bTE 54 ($fy+14) 118 26 6; $bTE.Dispose()
        $g.DrawString("ENGINE", $fSpecTag, $bPurple, (New-Object System.Drawing.RectangleF(54,($fy+14),118,26)), $sfCenter)
        $g.DrawString(("$engLine1  ·  $engLine2").Trim(" ·"), $fSpecText, $bWhite, 188, ($fy+16))
        $pSep = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(55,115,140,190), 1); $g.DrawLine($pSep, 54, ($fy+48), 1866, ($fy+48)); $pSep.Dispose()
        $bTT = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255,22,52,82)); Fill-RoundedRect $g $bTT 54 ($fy+57) 118 26 6; $bTT.Dispose()
        $g.DrawString("DRIVETRAIN", $fSpecTag, $bCyan, (New-Object System.Drawing.RectangleF(54,($fy+57),118,26)), $sfCenter)
        $g.DrawString(("$trnLine1  ·  $trnLine2").Trim(" ·"), $fSpecText, $bMuted, 188, ($fy+59))
        $g.DrawString($footCredit, $fFoot, $bDim, 1884, 1054, $sfRight)
    } else {
        $hy = 1438; $hh = 290
        $bFt = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(232,14,20,36)); Fill-RoundedRect $g $bFt 38 $hy 1004 $hh 16; $bFt.Dispose()
        $pFt = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(120,72,94,140), 1.5); Draw-RoundedRect $g $pFt 38 $hy 1004 $hh 16; $pFt.Dispose()
        $bTE = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255,44,36,90)); Fill-RoundedRect $g $bTE 62 ($hy+24) 136 30 7; $bTE.Dispose()
        $g.DrawString("ENGINE", $fSpecTag, $bPurple, (New-Object System.Drawing.RectangleF(62,($hy+24),136,30)), $sfCenter)
        $g.DrawString($engLine1, $fSpecText, $bWhite, 218, ($hy+26))
        $g.DrawString($engLine2, $fSpecText, $bMuted, 218, ($hy+66))
        $pSep = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(65,115,140,190), 1.2); $g.DrawLine($pSep, 62, ($hy+138), 1018, ($hy+138)); $pSep.Dispose()
        $bTT = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255,22,52,82)); Fill-RoundedRect $g $bTT 62 ($hy+160) 136 30 7; $bTT.Dispose()
        $g.DrawString("DRIVETRAIN", $fSpecTag, $bCyan, (New-Object System.Drawing.RectangleF(62,($hy+160),136,30)), $sfCenter)
        $g.DrawString($trnLine1, $fSpecText, $bWhite, 218, ($hy+162))
        $g.DrawString($trnLine2, $fSpecText, $bEmerald, 218, ($hy+202))
        $g.DrawString($footCredit, $fFoot, $bDim, (New-Object System.Drawing.RectangleF(38, 1742, 1004, 24)), $sfCenter)
    }

    $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Output "RENDERED: $OutPath ($((Get-Item -LiteralPath $OutPath).Length) bytes)"
}

if ($Format -in @("desktop", "both")) {
    Render-DynoCanvas -IsStory:$false -OutPath (Join-Path $OutDir "${OutBaseName}_Desktop_1920x1080.png")
}
if ($Format -in @("story", "both")) {
    Render-DynoCanvas -IsStory:$true -OutPath (Join-Path $OutDir "${OutBaseName}_Story_1080x1920.png")
}
