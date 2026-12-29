<#
.SYNOPSIS
  Native Windows UI Automation & Win32 helper for MaxxECU MTune 1.162+ (zero Python required).
  Verified live against MaxxECU MTune 1.162.1 WinForms UI (top-left icon toolbar + SysTreeView32).

  Use ONLY for MTune-specific UI tasks that direct XML editing cannot perform:
    - Allocating new 4D table axes / resizing table breakpoints (DynamicMemoryAddress allocation)
    - Opening MTune's native A|B Compare File visual diff viewer
    - Capturing DPI-aware PrintWindow PNG screenshots (works even if occluded)
    - Safety-gated Save As to a new versioned .MaxxECU-save template

  For all normal scalar and 2D/3D/4D cell edits, ALWAYS use edit_maxxecu.ps1 (direct XML)
  and diff_maxxecu.ps1 (exact node-by-node cell diff).

.DESCRIPTION
  Actions:
    status       - Report running MaxxECU.exe (MTune) PID, window title, and visible dialogs.
    inspect-tree - Dump WinForms toolbar buttons, SysTreeView32 / pane rects, and named UIA controls.
    open         - Open a .MaxxECU-save file in offline MTune via Toolbar Open button + #32770 readback gate.
    compare      - Open MTune's A|B Compare File dialog against -FilePath via Toolbar Compare button.
    click-nav    - Select/click a named UIA element (supports -RightClick and -DoubleClick).
    screenshot   - Capture a DPI-aware PrintWindow PNG screenshot of MTune to -OutPath.
    save-as      - Safety-gated Save As to a brand-new .MaxxECU-save (Edit 1001 readback verified; never overwrites).

  SAFETY: This script NEVER touches Toolbar button #0 (Connect/Disconnect), provides NO ECU
  connect/write/flash capability, and refuses to overwrite existing .MaxxECU-save files.
#>

param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'inspect-tree', 'open', 'compare', 'click-nav', 'screenshot', 'save-as')]
    [string]$Action,

    [string]$FilePath = '',
    [string]$OutPath = '',
    [string]$Target = '',
    [string]$ControlType = '',
    [int]$MaxDepth = 5,
    [switch]$RightClick,
    [switch]$DoubleClick,
    [switch]$AllowOverwrite
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ([System.Management.Automation.PSTypeName]'MtuneWin32V2').Type) {
    Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class MtuneWin32V2 {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    public class ChildInfo {
        public IntPtr Hwnd;
        public string ClassName;
        public string Text;
        public RECT Rect;
    }

    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint nFlags);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, StringBuilder lParam);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr hwndCtl);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr hDlg, int nIDDlgItem);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr hwndParent, IntPtr hwndChildAfter, string lpszClass, string lpszWindow);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    public const uint MOUSEEVENTF_LEFTDOWN  = 0x02;
    public const uint MOUSEEVENTF_LEFTUP    = 0x04;
    public const uint MOUSEEVENTF_RIGHTDOWN = 0x08;
    public const uint MOUSEEVENTF_RIGHTUP   = 0x10;
    public const uint WM_GETTEXT            = 0x000D;
    public const uint BM_CLICK              = 0x00F5;

    public static List<ChildInfo> GetVisibleChildren(IntPtr hParent) {
        var list = new List<ChildInfo>();
        EnumChildWindows(hParent, (h, l) => {
            if (!IsWindowVisible(h)) return true;
            var cls = new StringBuilder(128);
            var txt = new StringBuilder(256);
            GetClassName(h, cls, 128);
            GetWindowText(h, txt, 256);
            RECT r;
            GetWindowRect(h, out r);
            list.Add(new ChildInfo { Hwnd = h, ClassName = cls.ToString(), Text = txt.ToString(), Rect = r });
            return true;
        }, IntPtr.Zero);
        return list;
    }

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
        if (found != IntPtr.Zero) return found;

        // Windows 10 classic Open dialog fallback: ComboBoxEx32 -> ComboBox -> Edit (or ctrl 1148)
        IntPtr cbEx = FindWindowEx(hDlg, IntPtr.Zero, "ComboBoxEx32", null);
        if (cbEx != IntPtr.Zero) {
            IntPtr cb = FindWindowEx(cbEx, IntPtr.Zero, "ComboBox", null);
            if (cb != IntPtr.Zero) {
                IntPtr ed = FindWindowEx(cb, IntPtr.Zero, "Edit", null);
                if (ed != IntPtr.Zero) return ed;
            }
        }
        IntPtr by1148 = GetDlgItem(hDlg, 1148);
        if (by1148 != IntPtr.Zero) return by1148;
        // Final fallback: any Edit inside ComboBoxEx32 via EnumChildWindows
        EnumChildWindows(hDlg, (h, l) => {
            var cls = new StringBuilder(64);
            GetClassName(h, cls, 64);
            if (cls.ToString() == "Edit" && IsWindowVisible(h)) {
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

[MtuneWin32V2]::SetProcessDPIAware() | Out-Null

function Get-MtuneProcess {
    $proc = Get-Process -Name 'MaxxECU' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    if (-not $proc) {
        $proc = Get-Process -Name 'MTune*' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    }
    return $proc
}

function Focus-Mtune($proc) {
    if ([MtuneWin32V2]::IsIconic($proc.MainWindowHandle)) {
        [MtuneWin32V2]::ShowWindow($proc.MainWindowHandle, 9) | Out-Null
    }
    [MtuneWin32V2]::SetForegroundWindow($proc.MainWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 180
}

function Click-Point([int]$x, [int]$y, [switch]$Right, [switch]$Double) {
    [MtuneWin32V2]::SetCursorPos($x, $y) | Out-Null
    Start-Sleep -Milliseconds 60
    if ($Right) {
        [MtuneWin32V2]::mouse_event([MtuneWin32V2]::MOUSEEVENTF_RIGHTDOWN, 0, 0, 0, [UIntPtr]::Zero)
        [MtuneWin32V2]::mouse_event([MtuneWin32V2]::MOUSEEVENTF_RIGHTUP,   0, 0, 0, [UIntPtr]::Zero)
    } else {
        [MtuneWin32V2]::mouse_event([MtuneWin32V2]::MOUSEEVENTF_LEFTDOWN, 0, 0, 0, [UIntPtr]::Zero)
        [MtuneWin32V2]::mouse_event([MtuneWin32V2]::MOUSEEVENTF_LEFTUP,   0, 0, 0, [UIntPtr]::Zero)
        if ($Double) {
            Start-Sleep -Milliseconds 70
            [MtuneWin32V2]::mouse_event([MtuneWin32V2]::MOUSEEVENTF_LEFTDOWN, 0, 0, 0, [UIntPtr]::Zero)
            [MtuneWin32V2]::mouse_event([MtuneWin32V2]::MOUSEEVENTF_LEFTUP,   0, 0, 0, [UIntPtr]::Zero)
        }
    }
    Start-Sleep -Milliseconds 140
}

function Get-TopToolbarButtons($proc) {
    # MTune 1.162 top-left icon toolbar buttons sorted left-to-right:
    # [0]=Connect (NEVER TOUCH!), [1]=Open File, [2]=Save File, [3]=Compare (A|B), [4]=Log/Play
    $wRect = New-Object MtuneWin32V2+RECT
    [MtuneWin32V2]::GetWindowRect($proc.MainWindowHandle, [ref]$wRect) | Out-Null
    $dpi = [MtuneWin32V2]::GetDpiForWindow($proc.MainWindowHandle)
    $scale = if ($dpi -gt 0) { $dpi / 96.0 } else { 1.0 }
    $children = [MtuneWin32V2]::GetVisibleChildren($proc.MainWindowHandle)
    $btns = @($children | Where-Object {
        $lTop = ($_.Rect.Top - $wRect.Top) / $scale
        $lLeft = ($_.Rect.Left - $wRect.Left) / $scale
        $lW = ($_.Rect.Right - $_.Rect.Left) / $scale
        $_.ClassName -match 'BUTTON' -and
        $lTop -lt 95 -and
        $lLeft -lt 320 -and
        $lW -ge 16 -and
        $lW -le 60
    } | Sort-Object { $_.Rect.Left })
    return $btns
}

function Drive-FileDialog32770([uint32]$targetPid, [string]$targetPath, [string]$confirmKey) {
    $dlg = [IntPtr]::Zero
    for ($i = 0; $i -lt 30; $i++) {
        $dlg = [MtuneWin32V2]::FindDialog32770ForPid($targetPid)
        if ($dlg -ne [IntPtr]::Zero) { break }
        Start-Sleep -Milliseconds 150
    }
    if ($dlg -eq [IntPtr]::Zero) { throw "Timed out waiting for #32770 file dialog." }

    [MtuneWin32V2]::SetForegroundWindow($dlg) | Out-Null
    Start-Sleep -Milliseconds 150

    $edit = [MtuneWin32V2]::FindEdit1001($dlg)
    if ($edit -eq [IntPtr]::Zero) { throw "Could not find Edit(1001) filename box in #32770 dialog." }

    # DPI-proof Alt+N -> clipboard Ctrl+V -> WM_GETTEXT readback gate
    [System.Windows.Forms.Clipboard]::SetText($targetPath)
    [System.Windows.Forms.SendKeys]::SendWait('%n')
    Start-Sleep -Milliseconds 120
    [System.Windows.Forms.SendKeys]::SendWait('^a')
    Start-Sleep -Milliseconds 80
    [System.Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep -Milliseconds 180

    $readBack = [MtuneWin32V2]::ReadWindowText($edit)
    if ($readBack.Trim() -ne $targetPath.Trim()) {
        throw "SAFETY ABORT: Edit(1001) readback mismatch! Expected '$targetPath', got '$readBack'."
    }

    [System.Windows.Forms.SendKeys]::SendWait($confirmKey)
    Start-Sleep -Milliseconds 450
    return @{ dialogTitle = [MtuneWin32V2]::GetTitle($dlg); readBack = $readBack; verified = $true }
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
    $dlg = [MtuneWin32V2]::FindDialog32770ForPid([uint32]$proc.Id)
    [pscustomobject]@{
        running     = $true
        pid         = $proc.Id
        processName = $proc.ProcessName
        title       = $proc.MainWindowTitle
        hasDialog   = ($dlg -ne [IntPtr]::Zero)
        dialogTitle = if ($dlg -ne [IntPtr]::Zero) { [MtuneWin32V2]::GetTitle($dlg) } else { "" }
    } | ConvertTo-Json -Depth 4
    exit 0
}

if (-not $proc) {
    throw "MaxxECU MTune (MaxxECU.exe) is not running. Launch it first in a daemon command with Start-Process 'C:\Program Files (x86)\MaxxECU MTune\MaxxECU.exe' -Wait."
}

$root = [System.Windows.Automation.AutomationElement]::FromHandle($proc.MainWindowHandle)

switch ($Action) {
    'inspect-tree' {
        $btns = Get-TopToolbarButtons $proc
        $tbOut = @()
        $roles = @('0:Connect[BLOCKED]', '1:Open', '2:Save', '3:Compare(A|B)', '4:Log/Play')
        for ($i = 0; $i -lt $btns.Count; $i++) {
            $b = $btns[$i]
            $tbOut += [pscustomobject]@{
                index = $i
                role  = if ($i -lt $roles.Length) { $roles[$i] } else { "Button$i" }
                rect  = ("{0},{1},{2},{3}" -f $b.Rect.Left, $b.Rect.Top, ($b.Rect.Right - $b.Rect.Left), ($b.Rect.Bottom - $b.Rect.Top))
            }
        }
        $named = @()
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        foreach ($el in $all) {
            $nm = $el.Current.Name
            if ([string]::IsNullOrWhiteSpace($nm)) { continue }
            $r = $el.Current.BoundingRectangle
            $rs = if ($r.IsEmpty) { "" } else { ("{0:0},{1:0},{2:0},{3:0}" -f $r.Left, $r.Top, $r.Width, $r.Height) }
            $named += [pscustomobject]@{
                type = ($el.Current.ControlType.ProgrammaticName -replace '^ControlType\.', '')
                name = $nm
                id   = $el.Current.AutomationId
                rect = $rs
            }
        }
        [pscustomobject]@{
            title          = $proc.MainWindowTitle
            toolbarButtons = $tbOut
            namedElements  = $named
        } | ConvertTo-Json -Depth 5
    }

    'screenshot' {
        if ([string]::IsNullOrWhiteSpace($OutPath)) { throw "-OutPath is required for -Action screenshot." }
        if ([MtuneWin32V2]::IsIconic($proc.MainWindowHandle)) {
            [MtuneWin32V2]::ShowWindow($proc.MainWindowHandle, 9) | Out-Null
            Start-Sleep -Milliseconds 200
        }
        $rect = New-Object MtuneWin32V2+RECT
        [MtuneWin32V2]::GetWindowRect($proc.MainWindowHandle, [ref]$rect) | Out-Null
        $w = [Math]::Max(1, $rect.Right - $rect.Left)
        $h = [Math]::Max(1, $rect.Bottom - $rect.Top)
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $gfx = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $gfx.GetHdc()
        $pwOk = [MtuneWin32V2]::PrintWindow($proc.MainWindowHandle, $hdc, 2)
        $gfx.ReleaseHdc($hdc)
        if (-not $pwOk) {
            Focus-Mtune $proc
            $gfx.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bmp.Size)
        }
        $parentDir = Split-Path -Parent $OutPath
        if ($parentDir -and -not (Test-Path $parentDir)) { New-Item -ItemType Directory -Force -Path $parentDir | Out-Null }
        $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
        $gfx.Dispose(); $bmp.Dispose()
        [pscustomobject]@{ action = 'screenshot'; method = $(if($pwOk){'PrintWindow'}else{'CopyFromScreen'}); outPath = $OutPath; width = $w; height = $h; title = $proc.MainWindowTitle } | ConvertTo-Json
    }

    'open' {
        if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path $FilePath)) { throw "Valid -FilePath is required for -Action open." }
        $abs = (Resolve-Path $FilePath).Path
        $btns = Get-TopToolbarButtons $proc
        if ($btns.Count -lt 2) { throw "Could not locate MTune Toolbar Open button (found $($btns.Count) buttons)." }
        Focus-Mtune $proc
        # Non-blocking PostMessage BM_CLICK on Toolbar[1] (Open)
        [MtuneWin32V2]::PostMessage($btns[1].Hwnd, [MtuneWin32V2]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
        $res = Drive-FileDialog32770 ([uint32]$proc.Id) $abs '%o'
        [pscustomobject]@{ action = 'open'; filePath = $abs; verified = $res.verified; readBack = $res.readBack } | ConvertTo-Json
    }

    'compare' {
        if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path $FilePath)) { throw "Valid -FilePath is required for -Action compare." }
        $abs = (Resolve-Path $FilePath).Path
        $btns = Get-TopToolbarButtons $proc
        if ($btns.Count -lt 4) { throw "Could not locate MTune Toolbar Compare (A|B) button (found $($btns.Count) buttons)." }
        Focus-Mtune $proc
        # Non-blocking PostMessage BM_CLICK on Toolbar[3] (A|B Compare)
        [MtuneWin32V2]::PostMessage($btns[3].Hwnd, [MtuneWin32V2]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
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
            throw "Matched element '$($match.Current.Name)' has empty BoundingRectangle."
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
        $btns = Get-TopToolbarButtons $proc
        if ($btns.Count -lt 3) { throw "Could not locate MTune Toolbar Save button (found $($btns.Count) buttons)." }
        Focus-Mtune $proc
        # Non-blocking PostMessage BM_CLICK on Toolbar[2] (Save As dialog in offline MTune)
        [MtuneWin32V2]::PostMessage($btns[2].Hwnd, [MtuneWin32V2]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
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
