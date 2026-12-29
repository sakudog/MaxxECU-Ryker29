<#
.SYNOPSIS
  Native Windows UI Automation & Win32 helper for MaxxECU MTune (zero Python required).
  Use ONLY for MTune-specific UI tasks that direct XML editing cannot perform:
    - Allocating new 4D table axes / resizing table breakpoints (DynamicMemoryAddress allocation)
    - Opening MTune's native File -> Compare File visual diff viewer
    - Capturing high-DPI PNG screenshots of MTune views/comparisons
    - Safety-gated Save As to a new versioned .MaxxECU-save template

  For all normal scalar and 2D/3D/4D cell value edits, ALWAYS edit .MaxxECU-save XML
  directly (faster, deterministic, exact XML diff via diff_maxxecu.ps1).

.DESCRIPTION
  Actions:
    status       - Report running MaxxECU.exe (MTune) PID, window title, and visible dialogs.
    inspect-tree - Dump UIA navigation tree / menu / active panel controls for discovery.
    open         - Open a .MaxxECU-save file in offline MTune via File -> Open dialog.
    compare      - Open MTune's File -> Compare File dialog against -FilePath.
    click-nav    - Select/invoke a navigation tree node or UI control by exact/partial name (supports -RightClick).
    screenshot   - Capture a DPI-aware PNG screenshot of the MTune window to -OutPath.
    save-as      - Safety-gated File -> Save As to a brand-new .MaxxECU-save (Edit 1001 readback verified; never overwrites).

  SAFETY: This script intentionally provides NO ECU connect, NO live-write, NO Flash,
  and NO Ctrl+S overwrite capability. Always review File -> Compare File before flashing.
#>

param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'inspect-tree', 'open', 'compare', 'click-nav', 'screenshot', 'save-as')]
    [string]$Action,

    [string]$FilePath = '',
    [string]$OutPath = '',
    [string]$Target = '',
    [string]$ControlType = '',
    [int]$MaxDepth = 4,
    [switch]$RightClick,
    [switch]$DoubleClick,
    [switch]$AllowOverwrite
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ([System.Management.Automation.PSTypeName]'MtuneWin32').Type) {
    Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;

public class MtuneWin32 {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, StringBuilder lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr hwndCtl);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    public const uint MOUSEEVENTF_LEFTDOWN  = 0x02;
    public const uint MOUSEEVENTF_LEFTUP    = 0x04;
    public const uint MOUSEEVENTF_RIGHTDOWN = 0x08;
    public const uint MOUSEEVENTF_RIGHTUP   = 0x10;
    public const uint WM_GETTEXT            = 0x000D;

    public static IntPtr FindDialog32770ForPid(uint targetPid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid == targetPid && IsWindowVisible(h)) {
                var cls = new StringBuilder(64);
                GetClassName(h, cls, 64);
                if (cls.ToString() == "#32770") {
                    found = h;
                    return false;
                }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static IntPtr FindEdit1001(IntPtr hDlg) {
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(hDlg, (h, l) => {
            var cls = new StringBuilder(64);
            GetClassName(h, cls, 64);
            if (cls.ToString() == "Edit" && GetDlgCtrlID(h) == 1001) {
                found = h;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static string ReadWindowText(IntPtr hWnd) {
        var sb = new StringBuilder(1024);
        SendMessage(hWnd, WM_GETTEXT, (IntPtr)1024, sb);
        return sb.ToString();
    }

    public static string GetTitle(IntPtr hWnd) {
        var sb = new StringBuilder(512);
        GetWindowText(hWnd, sb, 512);
        return sb.ToString();
    }
}
"@
}

[MtuneWin32]::SetProcessDPIAware() | Out-Null

function Get-MtuneProcess {
    $proc = Get-Process -Name 'MaxxECU' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    if (-not $proc) {
        $proc = Get-Process -Name 'MTune*' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    }
    return $proc
}

function Focus-Mtune($proc) {
    if ([MtuneWin32]::IsIconic($proc.MainWindowHandle)) {
        [MtuneWin32]::ShowWindow($proc.MainWindowHandle, 9) | Out-Null
    }
    [MtuneWin32]::SetForegroundWindow($proc.MainWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 180
}

function Click-Point([int]$x, [int]$y, [switch]$Right, [switch]$Double) {
    [MtuneWin32]::SetCursorPos($x, $y) | Out-Null
    Start-Sleep -Milliseconds 60
    if ($Right) {
        [MtuneWin32]::mouse_event([MtuneWin32]::MOUSEEVENTF_RIGHTDOWN, 0, 0, 0, [UIntPtr]::Zero)
        [MtuneWin32]::mouse_event([MtuneWin32]::MOUSEEVENTF_RIGHTUP,   0, 0, 0, [UIntPtr]::Zero)
    } else {
        [MtuneWin32]::mouse_event([MtuneWin32]::MOUSEEVENTF_LEFTDOWN, 0, 0, 0, [UIntPtr]::Zero)
        [MtuneWin32]::mouse_event([MtuneWin32]::MOUSEEVENTF_LEFTUP,   0, 0, 0, [UIntPtr]::Zero)
        if ($Double) {
            Start-Sleep -Milliseconds 70
            [MtuneWin32]::mouse_event([MtuneWin32]::MOUSEEVENTF_LEFTDOWN, 0, 0, 0, [UIntPtr]::Zero)
            [MtuneWin32]::mouse_event([MtuneWin32]::MOUSEEVENTF_LEFTUP,   0, 0, 0, [UIntPtr]::Zero)
        }
    }
    Start-Sleep -Milliseconds 120
}

function Drive-FileDialog32770([uint32]$targetPid, [string]$targetPath, [string]$confirmKey) {
    $dlg = [IntPtr]::Zero
    for ($i = 0; $i -lt 30; $i++) {
        $dlg = [MtuneWin32]::FindDialog32770ForPid($targetPid)
        if ($dlg -ne [IntPtr]::Zero) { break }
        Start-Sleep -Milliseconds 150
    }
    if ($dlg -eq [IntPtr]::Zero) { throw "Timed out waiting for #32770 file dialog." }

    [MtuneWin32]::SetForegroundWindow($dlg) | Out-Null
    Start-Sleep -Milliseconds 150

    $edit = [MtuneWin32]::FindEdit1001($dlg)
    if ($edit -eq [IntPtr]::Zero) { throw "Could not find Edit(1001) filename box in #32770 dialog." }

    # DPI-proof Alt+N -> clipboard Ctrl+V -> WM_GETTEXT readback gate
    [System.Windows.Forms.Clipboard]::SetText($targetPath)
    [System.Windows.Forms.SendKeys]::SendWait('%n')
    Start-Sleep -Milliseconds 120
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    Start-Sleep -Milliseconds 80
    [System.Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep -Milliseconds 180

    $readBack = [MtuneWin32]::ReadWindowText($edit)
    if ($readBack.Trim() -ne $targetPath.Trim()) {
        throw "SAFETY ABORT: Edit(1001) readback mismatch! Expected '$targetPath', got '$readBack'."
    }

    [System.Windows.Forms.SendKeys]::SendWait($confirmKey)
    Start-Sleep -Milliseconds 400
    return @{ dialogTitle = [MtuneWin32]::GetTitle($dlg); readBack = $readBack; verified = $true }
}

function Dump-UiaTree($el, [int]$depth, [int]$maxD, $outList) {
    if (-not $el -or $depth -gt $maxD) { return }
    $ct = $el.Current.ControlType.ProgrammaticName -replace '^ControlType\.', ''
    $nm = $el.Current.Name
    $aid = $el.Current.AutomationId
    $rect = $el.Current.BoundingRectangle
    if (-not [string]::IsNullOrWhiteSpace($nm) -or -not [string]::IsNullOrWhiteSpace($aid)) {
        $rectStr = if ($rect.IsEmpty) { "" } else { ("{0:0},{1:0},{2:0},{3:0}" -f $rect.Left, $rect.Top, $rect.Width, $rect.Height) }
        $outList.Add([pscustomobject]@{
            depth = $depth
            type  = $ct
            name  = $nm
            id    = $aid
            rect  = $rectStr
        })
    }
    if ($depth -lt $maxD) {
        $walker = [System.Windows.Automation.TreeWalker]::ControlViewWalker
        $child = $walker.GetFirstChild($el)
        while ($child -ne $null) {
            Dump-UiaTree $child ($depth + 1) $maxD $outList
            $child = $walker.GetNextSibling($child)
        }
    }
}

$proc = Get-MtuneProcess

if ($Action -eq 'status') {
    $exePath = 'C:\Program Files (x86)\MaxxECU MTune\MaxxECU.exe'
    if (-not $proc) {
        [pscustomobject]@{
            running        = $false
            installed      = (Test-Path $exePath)
            executablePath = $exePath
            hint           = "Launch offline MTune in a daemon command: Start-Process '$exePath' -ArgumentList '<path-to-tune.MaxxECU-save>' -Wait"
        } | ConvertTo-Json -Depth 4
        exit 0
    }
    $dlg = [MtuneWin32]::FindDialog32770ForPid([uint32]$proc.Id)
    [pscustomobject]@{
        running     = $true
        pid         = $proc.Id
        processName = $proc.ProcessName
        title       = $proc.MainWindowTitle
        hasDialog   = ($dlg -ne [IntPtr]::Zero)
        dialogTitle = if ($dlg -ne [IntPtr]::Zero) { [MtuneWin32]::GetTitle($dlg) } else { "" }
    } | ConvertTo-Json -Depth 4
    exit 0
}

if (-not $proc) {
    throw "MaxxECU MTune (MaxxECU.exe) is not running. Launch it first in a daemon command with Start-Process 'C:\Program Files (x86)\MaxxECU MTune\MaxxECU.exe' -Wait."
}

$root = [System.Windows.Automation.AutomationElement]::FromHandle($proc.MainWindowHandle)

switch ($Action) {
    'inspect-tree' {
        $items = New-Object System.Collections.Generic.List[object]
        Dump-UiaTree $root 0 $MaxDepth $items
        $items | ConvertTo-Json -Depth 4
    }

    'screenshot' {
        if ([string]::IsNullOrWhiteSpace($OutPath)) { throw "-OutPath is required for -Action screenshot." }
        Focus-Mtune $proc
        $rect = New-Object MtuneWin32+RECT
        [MtuneWin32]::GetWindowRect($proc.MainWindowHandle, [ref]$rect) | Out-Null
        $w = [Math]::Max(1, $rect.Right - $rect.Left)
        $h = [Math]::Max(1, $rect.Bottom - $rect.Top)
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $gfx = [System.Drawing.Graphics]::FromImage($bmp)
        $gfx.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bmp.Size)
        $parentDir = Split-Path -Parent $OutPath
        if ($parentDir -and -not (Test-Path $parentDir)) { New-Item -ItemType Directory -Force -Path $parentDir | Out-Null }
        $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $gfx.Dispose(); $bmp.Dispose()
        [pscustomobject]@{ action = 'screenshot'; outPath = $OutPath; width = $w; height = $h; title = $proc.MainWindowTitle } | ConvertTo-Json
    }

    'open' {
        if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path $FilePath)) { throw "Valid -FilePath is required for -Action open." }
        $abs = (Resolve-Path $FilePath).Path
        Focus-Mtune $proc
        # Open File -> Open via Ctrl+O (non-blocking)
        [System.Windows.Forms.SendKeys]::SendWait('^o')
        $res = Drive-FileDialog32770 ([uint32]$proc.Id) $abs '%o'
        [pscustomobject]@{ action = 'open'; filePath = $abs; verified = $res.verified; readBack = $res.readBack } | ConvertTo-Json
    }

    'compare' {
        if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path $FilePath)) { throw "Valid -FilePath is required for -Action compare." }
        $abs = (Resolve-Path $FilePath).Path
        Focus-Mtune $proc
        # File menu -> Compare File (Alt+F, then click 'Compare' menu item without blocking InvokePattern)
        [System.Windows.Forms.SendKeys]::SendWait('%f')
        Start-Sleep -Milliseconds 250
        $cond = [System.Windows.Automation.Condition]::TrueCondition
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
        $cmpItem = $null
        foreach ($el in $all) {
            if ($el.Current.Name -match 'Compare') { $cmpItem = $el; break }
        }
        if (-not $cmpItem) { throw "Could not find 'Compare' menu item under File menu. Run -Action inspect-tree to check menu labels." }
        $r = $cmpItem.Current.BoundingRectangle
        Click-Point ([int]($r.Left + $r.Width / 2)) ([int]($r.Top + $r.Height / 2))
        $res = Drive-FileDialog32770 ([uint32]$proc.Id) $abs '%o'
        [pscustomobject]@{ action = 'compare'; compareFile = $abs; verified = $res.verified; readBack = $res.readBack } | ConvertTo-Json
    }

    'click-nav' {
        if ([string]::IsNullOrWhiteSpace($Target)) { throw "-Target is required for -Action click-nav." }
        Focus-Mtune $proc
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        $match = $null
        foreach ($el in $all) {
            $nm = $el.Current.Name
            if ([string]::IsNullOrWhiteSpace($nm)) { continue }
            $ct = $el.Current.ControlType.ProgrammaticName -replace '^ControlType\.', ''
            if ($ControlType -and $ct -ne $ControlType) { continue }
            if ($nm -eq $Target) { $match = $el; break }
        }
        if (-not $match) {
            foreach ($el in $all) {
                $nm = $el.Current.Name
                if ([string]::IsNullOrWhiteSpace($nm)) { continue }
                $ct = $el.Current.ControlType.ProgrammaticName -replace '^ControlType\.', ''
                if ($ControlType -and $ct -ne $ControlType) { continue }
                if ($nm -like "*$Target*") { $match = $el; break }
            }
        }
        if (-not $match) { throw "UI element matching '$Target' not found. Run -Action inspect-tree to inspect visible controls." }
        $r = $match.Current.BoundingRectangle
        if ($r.IsEmpty -or $r.Width -le 0 -or $r.Height -le 0) {
            throw "Matched element '$($match.Current.Name)' has empty BoundingRectangle (may be offscreen or collapsed)."
        }
        $cx = [int]($r.Left + $r.Width / 2)
        $cy = [int]($r.Top + $r.Height / 2)
        Click-Point $cx $cy -Right:$RightClick -Double:$DoubleClick
        [pscustomobject]@{
            action = 'click-nav'
            matchedName = $match.Current.Name
            controlType = ($match.Current.ControlType.ProgrammaticName -replace '^ControlType\.', '')
            clickedX = $cx; clickedY = $cy; rightClick = [bool]$RightClick
        } | ConvertTo-Json
    }

    'save-as' {
        if ([string]::IsNullOrWhiteSpace($OutPath)) { throw "-OutPath is required for -Action save-as." }
        if ((Test-Path $OutPath) -and -not $AllowOverwrite) {
            throw "SAFETY ABORT: Target file already exists: $OutPath (refusing to overwrite; pass a new versioned filename or -AllowOverwrite)."
        }
        $parentDir = Split-Path -Parent $OutPath
        if ($parentDir -and -not (Test-Path $parentDir)) { New-Item -ItemType Directory -Force -Path $parentDir | Out-Null }
        Focus-Mtune $proc
        # Open File menu -> Save As (never Ctrl+S!)
        [System.Windows.Forms.SendKeys]::SendWait('%f')
        Start-Sleep -Milliseconds 250
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        $saveAsItem = $null
        foreach ($el in $all) {
            if ($el.Current.Name -match 'Save.*As') { $saveAsItem = $el; break }
        }
        if (-not $saveAsItem) { throw "Could not locate 'Save As' item under File menu." }
        $r = $saveAsItem.Current.BoundingRectangle
        Click-Point ([int]($r.Left + $r.Width / 2)) ([int]($r.Top + $r.Height / 2))
        $res = Drive-FileDialog32770 ([uint32]$proc.Id) $OutPath '%s'
        Start-Sleep -Milliseconds 400
        $exists = Test-Path $OutPath
        [pscustomobject]@{
            action   = 'save-as'
            outPath  = $OutPath
            verified = ($res.verified -and $exists)
            readBack = $res.readBack
            fileSize = if ($exists) { (Get-Item $OutPath).Length } else { 0 }
        } | ConvertTo-Json
    }
}
