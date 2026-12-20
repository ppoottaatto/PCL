param(
    [string]$Root = 'C:\CPUTest-x64'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$outDir = Join-Path $Root 'out'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$script:log = Join-Path $outDir 'run.txt'

function Say($m) {
    $line = "[cpuz] $(Get-Date -Format 'HH:mm:ss') $m"
    Write-Host $line
    Add-Content -Path $script:log -Value $line -Encoding UTF8
}

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

$script:uiaOk = $false
try {
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $script:uiaOk = $true
} catch {
    Say "UIA load failed: $($_.Exception.Message)"
}

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class W {
  public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent, EnumWindowsProc cb, IntPtr lParam);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder sb, int max);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
  [DllImport("user32.dll", SetLastError = true)] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", SetLastError = true)] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SwitchToThisWindow(IntPtr h, bool altTab);
  [DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint param, IntPtr vparam, uint winini);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint attach, uint attachTo, bool fAttach);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern IntPtr SetFocus(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SetActiveWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint mapType);
  public struct RECT { public int Left, Top, Right, Bottom; }
  public struct POINT { public int X, Y; }
}
"@

function Describe-Window([IntPtr]$h) {
    if ($h -eq [IntPtr]::Zero) { return 'null' }
    $p = [uint32]0
    [void][W]::GetWindowThreadProcessId($h, [ref]$p)
    $sb = New-Object System.Text.StringBuilder 256
    [void][W]::GetWindowText($h, $sb, 256)
    $cn = New-Object System.Text.StringBuilder 256
    [void][W]::GetClassName($h, $cn, 256)
    $pn = ''
    try { $pn = (Get-Process -Id $p -ErrorAction SilentlyContinue | Select-Object -First 1).ProcessName } catch { }
    return "hwnd=$h pid=$p proc=$pn class='$($cn.ToString())' title='$($sb.ToString())'"
}

function Get-TopWindows {
    $script:winRows = New-Object System.Collections.ArrayList
    $cb = [W+EnumWindowsProc]{
        param($h, $l)
        if ([W]::IsWindowVisible($h)) {
            $p = [uint32]0
            [void][W]::GetWindowThreadProcessId($h, [ref]$p)
            $sb = New-Object System.Text.StringBuilder 512
            [void][W]::GetWindowText($h, $sb, 512)
            $cn = New-Object System.Text.StringBuilder 256
            [void][W]::GetClassName($h, $cn, 256)
            [void]$script:winRows.Add(@($h, [int]$p, $sb.ToString(), $cn.ToString()))
        }
        return $true
    }
    [void][W]::EnumWindows($cb, [IntPtr]::Zero)
    $out = @()
    foreach ($row in $script:winRows) {
        $pn = ''
        try { $pn = (Get-Process -Id $row[1] -ErrorAction SilentlyContinue | Select-Object -First 1).ProcessName } catch { }
        $out += [pscustomobject]@{ Hwnd = $row[0]; Pid = $row[1]; Title = $row[2]; Class = $row[3]; Proc = $pn }
    }
    return $out
}

function Get-ChildWindows([IntPtr]$parent) {
    $script:childRows = New-Object System.Collections.ArrayList
    $cb = [W+EnumWindowsProc]{
        param($h, $l)
        $sb = New-Object System.Text.StringBuilder 512
        [void][W]::GetWindowText($h, $sb, 512)
        $cn = New-Object System.Text.StringBuilder 256
        [void][W]::GetClassName($h, $cn, 256)
        $r = New-Object W+RECT
        [void][W]::GetWindowRect($h, [ref]$r)
        [void]$script:childRows.Add([pscustomobject]@{ Hwnd = $h; Class = $cn.ToString(); Text = $sb.ToString(); Rect = "$($r.Left),$($r.Top),$($r.Right),$($r.Bottom)" })
        return $true
    }
    [void][W]::EnumChildWindows($parent, $cb, [IntPtr]::Zero)
    return $script:childRows
}

function Save-WindowShot([IntPtr]$h, [string]$path) {
    try {
        $r = New-Object W+RECT
        [void][W]::GetWindowRect($h, [ref]$r)
        $bw = $r.Right - $r.Left; $bh = $r.Bottom - $r.Top
        if ($bw -le 0 -or $bh -le 0) { Say "window rect invalid: $bw x $bh"; return }
        $bmp = New-Object System.Drawing.Bitmap $bw, $bh
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc()
        [void][W]::PrintWindow($h, $hdc, 2)
        $g.ReleaseHdc($hdc)
        $g.Dispose()
        $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        Say "saved window shot $path (${bw}x${bh})"
    } catch { Say "window shot fail: $($_.Exception.Message)" }
}

function Save-ScreenShot([string]$path) {
    try {
        $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
        $g.Dispose()
        $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        Say "saved screen shot $path ($($b.Width)x$($b.Height))"
    } catch { Say "screen shot fail: $($_.Exception.Message)" }
}

function Save-Upscaled([string]$src, [string]$dst, [int]$scale = 2) {
    try {
        $img = [System.Drawing.Image]::FromFile($src)
        $bmp = New-Object System.Drawing.Bitmap ([int]($img.Width * $scale)), ([int]($img.Height * $scale))
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.DrawImage($img, 0, 0, $bmp.Width, $bmp.Height)
        $g.Dispose()
        $img.Dispose()
        $bmp.Save($dst, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        Say "saved upscaled $dst (${scale}x)"
    } catch { Say "upscale fail: $($_.Exception.Message)" }
}

function Click-Point([int]$x, [int]$y) {
    [void][W]::SetCursorPos($x, $y)
    Start-Sleep -Milliseconds 100
    [W]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 70
    [W]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 150
}

function Close-BlockingWindows {
    foreach ($pn in @('ServerManager', 'mmc', 'CloudExperienceHost', 'CloudExperienceHostBroker', 'CloudExperienceHostUser', 'UserOOBEBroker', 'WWAHost', 'SystemSettings', 'SystemPropertiesPerformance', 'SearchHost', 'SearchApp', 'StartMenuExperienceHost', 'ShellExperienceHost', 'TextInputHost')) {
        foreach ($p in @(Get-Process -Name $pn -ErrorAction SilentlyContinue)) {
            Say "killing blocking process $pn pid=$($p.Id)"
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 700
    $wins = @(Get-TopWindows)
    foreach ($w in $wins) {
        $byTitle = $w.Title -match 'privacy settings|Choose privacy|finish setting up|System Properties|Microsoft account'
        $byProc = $w.Proc -match 'UserOOBEBroker|CloudExperienceHost|SystemSettings|SystemPropertiesPerformance'
        if ($byTitle -or $byProc) {
            Say "closing blocking window: [$($w.Proc) pid=$($w.Pid) hwnd=$($w.Hwnd)] '$($w.Title)'"
            [void][W]::PostMessage($w.Hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
            Start-Sleep -Milliseconds 700
            $still = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
            if ($still -and $w.Proc -notmatch 'explorer') {
                Say "killing blocking process $($w.Proc) pid=$($w.Pid)"
                Stop-Process -Id $w.Pid -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

function Focus-Window([IntPtr]$h) {
    $fg0 = [W]::GetForegroundWindow()
    Say "fg before: $(Describe-Window $fg0)"
    [void][W]::SystemParametersInfo(0x2001, 0, [IntPtr]::Zero, 0)
    $sw1 = [W]::ShowWindow($h, 9)
    $sp = [W]::SetWindowPos($h, [IntPtr](-1), 0, 0, 0, 0, 0x0043)
    Say "window restore=$sw1 topmost=$sp"
    [W]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [W]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 100
    $sf = [W]::SetForegroundWindow($h)
    [void][W]::BringWindowToTop($h)
    [void][W]::SwitchToThisWindow($h, $true)
    Start-Sleep -Milliseconds 300
    try {
        $fg = [W]::GetForegroundWindow()
        if ($fg -ne $h) {
            $fgPid = [uint32]0
            $fgThread = [W]::GetWindowThreadProcessId($fg, [ref]$fgPid)
            $targetPid = [uint32]0
            $targetThread = [W]::GetWindowThreadProcessId($h, [ref]$targetPid)
            $curThread = [W]::GetCurrentThreadId()
            $a1 = [W]::AttachThreadInput($curThread, $fgThread, $true)
            $a2 = $true
            if ($targetThread -ne 0 -and $targetThread -ne $fgThread) { $a2 = [W]::AttachThreadInput($curThread, $targetThread, $true) }
            $sf2 = [W]::SetForegroundWindow($h)
            [void][W]::BringWindowToTop($h)
            [void][W]::SetActiveWindow($h)
            [void][W]::SetFocus($h)
            [void][W]::AttachThreadInput($curThread, $fgThread, $false)
            if ($targetThread -ne 0 -and $targetThread -ne $fgThread) { [void][W]::AttachThreadInput($curThread, $targetThread, $false) }
            Say "attach cur=$curThread fg=$fgThread target=$targetThread a1=$a1 a2=$a2 SetForegroundWindow=$sf2"
        }
    } catch { Say "attach foreground fail: $($_.Exception.Message)" }
    Start-Sleep -Milliseconds 400
    try {
        $r = New-Object W+RECT
        [void][W]::GetWindowRect($h, [ref]$r)
        $x = [int](($r.Left + $r.Right) / 2)
        $y = [int]($r.Top + 12)
        Say "clicking title bar at $x,$y (rect $($r.Left),$($r.Top),$($r.Right),$($r.Bottom))"
        Click-Point $x $y
    } catch { Say "title click fail: $($_.Exception.Message)" }
    Start-Sleep -Milliseconds 300
    $fgNow = [W]::GetForegroundWindow()
    Say "focus: foreground before=$(Describe-Window $fg0) after=$(Describe-Window $fgNow) target=$h isTarget=$($fgNow -eq $h)"
}

function Get-UiaElements([IntPtr]$h) {
    $res = @()
    if (-not $script:uiaOk) { return $res }
    try {
        $root = [System.Windows.Automation.AutomationElement]::FromHandle($h)
        if ($null -eq $root) { return $res }
        $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
        for ($i = 0; $i -lt $all.Count; $i++) { $res += $all.Item($i) }
    } catch { Say "UIA enumerate failed: $($_.Exception.Message)" }
    return $res
}

function Format-UiaElement($el) {
    try {
        $c = $el.Current
        $r = $c.BoundingRectangle
        $pats = @()
        $defs = @(
            @('Invoke', [System.Windows.Automation.InvokePattern]::Pattern),
            @('SelItem', [System.Windows.Automation.SelectionItemPattern]::Pattern),
            @('Toggle', [System.Windows.Automation.TogglePattern]::Pattern),
            @('Value', [System.Windows.Automation.ValuePattern]::Pattern)
        )
        foreach ($d in $defs) {
            $po = $null
            if ($el.TryGetCurrentPattern($d[1], [ref]$po)) { $pats += $d[0] }
        }
        return "type=$($c.ControlType.ProgrammaticName -replace 'ControlType\.','') name='$($c.Name)' aid='$($c.AutomationId)' class='$($c.ClassName)' enabled=$($c.IsEnabled) rect=$([int]$r.X),$([int]$r.Y),$([int]$r.Width),$([int]$r.Height) pats=$($pats -join ',')"
    } catch {
        return "ERR $($_.Exception.Message)"
    }
}

function Dump-Uia([IntPtr]$h, [string]$path) {
    $els = @(Get-UiaElements $h)
    $lines = @()
    foreach ($el in $els) { $lines += Format-UiaElement $el }
    Set-Content -Path $path -Value $lines -Encoding UTF8
    Say "UIA dump $path elements=$($els.Count)"
    return $els
}

function Get-UiaNames([IntPtr]$h) {
    $names = @()
    foreach ($el in @(Get-UiaElements $h)) {
        try {
            $n = [string]$el.Current.Name
            if ($n) { $names += $n }
        } catch { }
    }
    return $names
}

function Click-UiaElement($el) {
    try {
        $r = $el.Current.BoundingRectangle
        if ($r.Width -le 0 -or $r.Height -le 0) { Say "element '$($el.Current.Name)' has empty rect"; return $false }
        $x = [int]($r.X + $r.Width / 2)
        $y = [int]($r.Y + $r.Height / 2)
        Say "click element '$($el.Current.Name)' type=$($el.Current.ControlType.ProgrammaticName) at $x,$y rect=$([int]$r.X),$([int]$r.Y),$([int]$r.Width),$([int]$r.Height)"
        Click-Point $x $y
        return $true
    } catch {
        Say "click element failed: $($_.Exception.Message)"
        return $false
    }
}

Say "start $(Get-Date -Format o)"
Say "OS: $([System.Environment]::OSVersion.VersionString) / arch=$env:PROCESSOR_ARCHITECTURE / session=$env:SESSIONNAME / interactive=$([Environment]::UserInteractive)"
try {
    $os = Get-CimInstance Win32_OperatingSystem
    Say "OS caption: $($os.Caption) version=$($os.Version) build=$($os.BuildNumber)"
} catch { Say "OS info fail: $($_.Exception.Message)" }
try {
    $cpus = @(Get-CimInstance Win32_Processor)
    Say "CPU: $($cpus[0].Name) cores=$($cpus[0].NumberOfCores) threads=$($cpus[0].NumberOfLogicalProcessors) maxclock=$($cpus[0].MaxClockSpeed)MHz"
} catch { Say "CPU info fail: $($_.Exception.Message)" }
try {
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    Say "Screen: $($scr.Width)x$($scr.Height)"
} catch { Say "screen info fail: $($_.Exception.Message)" }
Say "UIA available=$($script:uiaOk)"

# 1. Download CPU-Z 3.02.1 (x86/x64 package) and verify Authenticode signature
$zipName = 'cpu-z_3.02.1-en.zip'
$zipPath = Join-Path $Root $zipName
$urls = @(
    'https://download.cpuid.com/cpu-z/cpu-z_3.02.1-en.zip',
    'https://www.cpuid.com/downloads/cpu-z/cpu-z_3.02.1-en.zip'
)
foreach ($u in $urls) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Say "downloading $u"
        Invoke-WebRequest -Uri $u -OutFile $zipPath -UseBasicParsing -UserAgent 'Mozilla/5.0' -MaximumRedirection 5
        if ((Test-Path $zipPath) -and ((Get-Item $zipPath).Length -gt 1000000)) { break }
        Say "download too small from $u"
    } catch { Say "download failed ($u): $($_.Exception.Message)" }
}
if (-not (Test-Path $zipPath)) { Say 'ERROR: zip missing'; exit 1 }
$zipLen = (Get-Item $zipPath).Length
$sha = (Get-FileHash $zipPath -Algorithm SHA256).Hash.ToUpperInvariant()
Say "zip=$zipName sha256=$sha size=$zipLen"
if ($zipLen -lt 1000000) { Say 'ERROR: zip unexpectedly small'; exit 1 }
$fs = [IO.File]::OpenRead($zipPath)
$mb1 = $fs.ReadByte(); $mb2 = $fs.ReadByte(); $fs.Close()
if ($mb1 -ne 0x50 -or $mb2 -ne 0x4B) { Say "ERROR: not a zip (magic=$mb1,$mb2)"; exit 1 }

$exeDir = Join-Path $Root 'cpuz'
if (Test-Path $exeDir) { Remove-Item $exeDir -Recurse -Force }
Expand-Archive -Path $zipPath -DestinationPath $exeDir -Force
$files = @(Get-ChildItem $exeDir -Recurse -File)
Say "zip contents: $(($files | ForEach-Object { $_.Name + ':' + $_.Length }) -join ', ')"

function Get-PeMachine([string]$path) {
    try {
        $bytes = [IO.File]::ReadAllBytes($path)
        $pe = [BitConverter]::ToInt32($bytes, 0x3C)
        return ('0x{0:X4}' -f [BitConverter]::ToUInt16($bytes, $pe + 4))
    } catch { return 'unknown' }
}

$exeCandidates = @($files | Where-Object { $_.Extension -ieq '.exe' })
foreach ($c in $exeCandidates) { Say "candidate exe=$($c.FullName) size=$($c.Length) machine=$(Get-PeMachine $c.FullName)" }
$exeFile = $exeCandidates | Where-Object { (Get-PeMachine $_.FullName) -eq '0x8664' } | Select-Object -First 1
if (-not $exeFile) { $exeFile = $exeCandidates | Where-Object { $_.Name -match 'x64' } | Select-Object -First 1 }
if (-not $exeFile) { $exeFile = $exeCandidates | Select-Object -First 1 }
if (-not $exeFile) { Say 'ERROR: no exe in zip'; exit 1 }
$exe = $exeFile.FullName
Say "exe=$exe size=$((Get-Item $exe).Length) machine=$(Get-PeMachine $exe)"
Say "exe sha256=$((Get-FileHash $exe -Algorithm SHA256).Hash.ToUpperInvariant())"
try {
    $sig = Get-AuthenticodeSignature $exe
    $subj = ''
    if ($null -ne $sig.SignerCertificate) { $subj = $sig.SignerCertificate.Subject }
    Say "signature status=$($sig.Status) subject=$subj"
    if ($sig.Status -eq 'NotSigned' -or $sig.Status -eq 'HashMismatch' -or ($subj -notmatch 'CPUID')) {
        Say 'ERROR: signature check failed'
        exit 1
    }
} catch { Say "signature check error: $($_.Exception.Message)" }

function Minimize-RunnerConsole {
    foreach ($w in @(Get-TopWindows)) {
        if ($w.Title -match 'HostedComputeAgent|hosted-compute-agent' -or ($w.Proc -eq 'WindowsTerminal' -and $w.Title -match 'ProgramData')) {
            Say "minimizing runner console: [$($w.Proc) pid=$($w.Pid) hwnd=$($w.Hwnd)] '$($w.Title)'"
            [void][W]::ShowWindow($w.Hwnd, 6)
        }
    }
    Start-Sleep -Milliseconds 500
}

function Find-CpuzWindow([int]$procId, [int]$timeoutSec) {
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    $n = 0
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        $n++
        foreach ($w in @(Get-TopWindows)) {
            if ($w.Pid -ne $procId) { continue }
            $rr = New-Object W+RECT
            [void][W]::GetWindowRect($w.Hwnd, [ref]$rr)
            $rw = $rr.Right - $rr.Left; $rh = $rr.Bottom - $rr.Top
            if (($n % 10) -eq 0) { Say "waiting cpuz window: hwnd=$($w.Hwnd) class='$($w.Class)' title='$($w.Title)' rect=${rw}x${rh}" }
            if ($w.Title -match 'CPU-Z' -and $rw -gt 100 -and $rh -gt 100) { return $w.Hwnd }
        }
    }
    return [IntPtr]::Zero
}

# 2. Clean desktop overlays (Windows OOBE privacy screen, Server Manager, etc.)
Close-BlockingWindows

# 3. Launch CPU-Z x64
# CPU-Z 3.x creates a hidden 0x0 owner window before the real main window, so
# Process.MainWindowHandle may point at the hidden one. Pick a visible titled
# window with a real rectangle belonging to the CPU-Z process instead.
$hwnd = [IntPtr]::Zero
$p = $null
for ($attempt = 1; $attempt -le 2 -and $hwnd -eq [IntPtr]::Zero; $attempt++) {
    if ($attempt -gt 1) {
        Say "retrying CPU-Z launch (attempt $attempt)"
        try { if ($null -ne $p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } } catch { }
        Start-Sleep -Seconds 1
    }
    $p = Start-Process -FilePath $exe -WorkingDirectory $exeDir -PassThru
    Say "started cpuz pid=$($p.Id) attempt=$attempt"
    $hwnd = Find-CpuzWindow $p.Id 50
    if ($p.HasExited) { Say "ERROR: cpuz exited code=$($p.ExitCode)"; $hwnd = [IntPtr]::Zero; break }
}
if ($hwnd -eq [IntPtr]::Zero) {
    Say 'ERROR: no main window found'
    Save-ScreenShot (Join-Path $outDir 'screen-no-window.png')
    foreach ($w in @(Get-TopWindows)) { Say "top: [$($w.Proc) pid=$($w.Pid) class='$($w.Class)'] '$($w.Title)' hwnd=$($w.Hwnd)" }
    try { if ($null -ne $p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } } catch { }
    exit 1
}
Say "main window: $(Describe-Window $hwnd)"
Start-Sleep -Seconds 3
Minimize-RunnerConsole
foreach ($w in @(Get-TopWindows)) { Say "top: [$($w.Proc) pid=$($w.Pid) class='$($w.Class)'] '$($w.Title)' hwnd=$($w.Hwnd)" }
Save-ScreenShot (Join-Path $outDir 'screen-initial.png')
Save-WindowShot $hwnd (Join-Path $outDir 'window-initial.png')

# 4. Bring CPU-Z to foreground
Focus-Window $hwnd
Start-Sleep -Milliseconds 600
Save-WindowShot $hwnd (Join-Path $outDir 'window-focused.png')
Save-ScreenShot (Join-Path $outDir 'screen-main.png')
Save-Upscaled (Join-Path $outDir 'window-focused.png') (Join-Path $outDir 'cpuz-x64-main.png') 3
Save-WindowShot $hwnd (Join-Path $outDir 'window-main.png')

foreach ($c in @(Get-ChildWindows $hwnd)) {
    Say "child: class='$($c.Class)' text='$($c.Text)' rect=$($c.Rect) hwnd=$($c.Hwnd)"
}

# 5. UIA inspection and switch to Bench tab
$els1 = @(Dump-Uia $hwnd (Join-Path $outDir 'uia-1-initial.txt'))
$benchTab = $null
foreach ($el in $els1) {
    try { if ($el.Current.Name -eq 'Bench') { $benchTab = $el; break } } catch { }
}
if ($null -ne $benchTab) {
    Say "found Bench tab: $(Format-UiaElement $benchTab)"
    [void](Click-UiaElement $benchTab)
} else {
    Say 'Bench tab not found via UIA, fallback coordinate click'
    $r = New-Object W+RECT
    [void][W]::GetWindowRect($hwnd, [ref]$r)
    $w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
    Click-Point ([int]($r.Left + $w * 0.71)) ([int]($r.Top + $h * 0.12))
}
Start-Sleep -Milliseconds 1000
Save-WindowShot $hwnd (Join-Path $outDir 'window-bench-tab.png')
Save-ScreenShot (Join-Path $outDir 'screen-bench-tab.png')
$els2 = @(Dump-Uia $hwnd (Join-Path $outDir 'uia-2-bench-tab.txt'))

# 6. Click "Bench CPU"
$benchBtn = $null
foreach ($el in $els2) {
    try { if ($el.Current.Name -eq 'Bench CPU') { $benchBtn = $el; break } } catch { }
}
if ($null -eq $benchBtn) {
    foreach ($el in $els2) {
        try {
            if ($el.Current.Name -match 'Bench' -and $el.Current.ControlType.ProgrammaticName -match 'Button') { $benchBtn = $el; break }
        } catch { }
    }
}
if ($null -eq $benchBtn) {
    Say 'Bench CPU button not found via UIA, fallback coordinate click'
    $names2 = @(Get-UiaNames $hwnd)
    Say "current UIA names: $($names2 -join ' | ')"
    $r2 = New-Object W+RECT
    [void][W]::GetWindowRect($hwnd, [ref]$r2)
    $w2 = $r2.Right - $r2.Left; $h2 = $r2.Bottom - $r2.Top
    Click-Point ([int]($r2.Left + $w2 * 0.20)) ([int]($r2.Top + $h2 * 0.66))
    $clicked = $true
} else {
    $baseNames = @(Get-UiaNames $hwnd)
    $baseNums = @($baseNames | Where-Object { $_ -match '^\d{3,6}(\.\d+)?$' } | Select-Object -Unique)
    Say "baseline numeric names: $($baseNums -join ', ')"
    Say "found Bench CPU: $(Format-UiaElement $benchBtn)"
    $clicked = Click-UiaElement $benchBtn
    if (-not $clicked) {
        $po = $null
        if ($benchBtn.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$po)) {
            $po.Invoke()
            Say 'invoked Bench CPU via InvokePattern'
            $clicked = $true
        }
    }
}

# 7. Wait for benchmark to complete; sample screenshots and UIA names.
# CPU-Z exposes score fields as owner-drawn text, so UIA numbers are unreliable;
# wait a fixed 130s and capture progress shots for evidence.
$t0 = Get-Date
$waitS = 130
for ($i = 1; $i -le 65; $i++) {
    Start-Sleep -Seconds 2
    $elapsed = [int]((Get-Date) - $t0).TotalSeconds
    if (($i % 10) -eq 0) {
        Save-WindowShot $hwnd (Join-Path $outDir ("window-progress-{0:D3}s.png" -f $elapsed))
        $names = @(Get-UiaNames $hwnd)
        Say "t=${elapsed}s names: $($names -join ' | ')"
    }
    if ($elapsed -ge $waitS) { break }
}
Say "benchmark wait finished at t=$([int]((Get-Date) - $t0).TotalSeconds)s clicked=$clicked"

# 8. Final evidence
Start-Sleep -Milliseconds 800
Save-WindowShot $hwnd (Join-Path $outDir 'window-final.png')
Save-ScreenShot (Join-Path $outDir 'screen-final.png')
Save-Upscaled (Join-Path $outDir 'window-final.png') (Join-Path $outDir 'window-final-2x.png') 2
Save-Upscaled (Join-Path $outDir 'window-final.png') (Join-Path $outDir 'cpuz-x64-benchmark.png') 3
$els3 = @(Dump-Uia $hwnd (Join-Path $outDir 'uia-3-final.txt'))
$finalNames = @(Get-UiaNames $hwnd)
Set-Content -Path (Join-Path $outDir 'uia-final-names.txt') -Value $finalNames -Encoding UTF8
Say "final UIA names: $($finalNames -join ' | ')"
foreach ($w in @(Get-TopWindows)) { Say "top-end: [$($w.Proc) pid=$($w.Pid) class='$($w.Class)'] '$($w.Title)' hwnd=$($w.Hwnd)" }

if (-not $p.HasExited) {
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    Say "stopped cpuz pid=$($p.Id)"
}
Say "out files: $((Get-ChildItem $outDir | ForEach-Object { $_.Name }) -join ', ')"
Say "done"
