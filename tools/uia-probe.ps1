param(
    [string]$Root = 'C:\PCLTest'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
New-Item -ItemType Directory $Root -Force | Out-Null

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class PW {
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
"@

$exe = Join-Path $Root 'Plain Craft Launcher 2.exe'
Copy-Item (Join-Path $env:GITHUB_WORKSPACE 'Plain Craft Launcher 2.exe') $exe -Force
Remove-Item (Join-Path $Root 'PCL') -Recurse -Force -ErrorAction SilentlyContinue

$p = Start-Process -FilePath $exe -WorkingDirectory $Root -PassThru
Start-Sleep -Seconds 30
$p.Refresh()
"pid=$($p.Id) exited=$($p.HasExited) hwnd=$($p.MainWindowHandle) title='$($p.MainWindowTitle)'"

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("pid=$($p.Id) hwnd=$($p.MainWindowHandle) title='$($p.MainWindowTitle)'")

$rootEl = [System.Windows.Automation.AutomationElement]::RootElement
$cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $p.Id)
$win = $rootEl.FindFirst([System.Windows.Automation.TreeScope]::Children, $cond)
if ($win -ne $null) {
    $lines.Add("window name='$($win.Current.Name)' class='$($win.Current.ClassName)' rect=$($win.Current.BoundingRectangle)")
    $all = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    $lines.Add("descendants=$($all.Count)")
    foreach ($e in $all) {
        try {
            $c = $e.Current
            $lines.Add("$($c.ControlType.ProgrammaticName) | Name='$($c.Name)' | AutoId='$($c.AutomationId)' | Rect=$($c.BoundingRectangle) | Enabled=$($c.IsEnabled)")
        } catch { }
    }
} else {
    $lines.Add('PCL window not found via UIA; listing top-level windows:')
    $wins = $rootEl.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
    foreach ($w in $wins) {
        try { $lines.Add("TOP | pid=$($w.Current.ProcessId) | Name='$($w.Current.Name)' | Class='$($w.Current.ClassName)'") } catch { }
    }
}
$lines | Set-Content (Join-Path $Root 'uia.txt') -Encoding utf8

# window capture
try {
    $hwnd = $p.MainWindowHandle
    $r = New-Object PW+RECT
    [void][PW]::GetWindowRect($hwnd, [ref]$r)
    $w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    $ok = [PW]::PrintWindow($hwnd, $hdc, 2)
    $g.ReleaseHdc($hdc); $g.Dispose()
    $bmp.Save((Join-Path $Root 'window.png'))
    $lines.Add("printwindow=$ok size=${w}x${h}")
    $lines | Set-Content (Join-Path $Root 'uia.txt') -Encoding utf8
} catch { }

Get-Content (Join-Path $Root 'uia.txt') | Write-Host
if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
