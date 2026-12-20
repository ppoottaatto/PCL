param(
    [string]$Root = 'C:\PCLTest',
    [ValidateSet('llvmpipe', 'lavapipe')]
    [string]$Mode = 'llvmpipe'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$mcVersion = '26.4'
$MesaVersion = '26.3.2'
$MesaBase = "https://github.com/mmozeiko/build-mesa/releases/download/$MesaVersion"

New-Item -ItemType Directory $Root -Force | Out-Null
$script:summary = Join-Path $Root 'summary.txt'
Set-Content -Path $script:summary -Value "[$Mode] start $(Get-Date -Format o)" -Encoding UTF8

function Say($m) {
    $line = "[$Mode] $m"
    Write-Host $line
    Add-Content -Path $script:summary -Value $line -Encoding UTF8
}

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class W {
  public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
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
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint mapType);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
Add-Type -AssemblyName System.Drawing, System.Windows.Forms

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

function PressKey([byte]$vk) {
    $scan = [byte]([W]::MapVirtualKey([uint32]$vk, 0))
    $fg = [W]::GetForegroundWindow()
    if ($fg -eq $script:hwnd) {
        [W]::keybd_event($vk, $scan, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 120
        [W]::keybd_event($vk, $scan, 2, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 120
        Say "key 0x$($vk.ToString('X2')) sent via keybd_event"
    } else {
        $down = 1 + ([long]$scan * 65536)
        $up = $down + 3221225472
        [void][W]::PostMessage($script:hwnd, 0x0100, [IntPtr][long]$vk, [IntPtr]$down)
        Start-Sleep -Milliseconds 80
        [void][W]::PostMessage($script:hwnd, 0x0101, [IntPtr][long]$vk, [IntPtr]$up)
        Say "key 0x$($vk.ToString('X2')) sent via PostMessage; foreground=$(Describe-Window $fg)"
    }
}

function Save-WindowShot([string]$path) {
    try {
        $r = New-Object W+RECT
        [void][W]::GetWindowRect($script:hwnd, [ref]$r)
        $bw = $r.Right - $r.Left; $bh = $r.Bottom - $r.Top
        if ($bw -le 0 -or $bh -le 0) { Say "window rect invalid: $bw x $bh"; return }
        $bmp = New-Object System.Drawing.Bitmap $bw, $bh
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc(); [void][W]::PrintWindow($script:hwnd, $hdc, 2); $g.ReleaseHdc($hdc); $g.Dispose()
        $bmp.Save($path)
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
        $bmp.Save($path)
        Say "saved screen shot $path ($($b.Width)x$($b.Height))"
    } catch { Say "screen shot fail: $($_.Exception.Message)" }
}

function Find-JavaWindow([int]$targetPid) {
    $script:enumHwnd = [IntPtr]::Zero
    $script:enumTitle = ''
    $script:targetPid = $targetPid
    $cb = [W+EnumWindowsProc]{
        param($h, $l)
        $p = [uint32]0
        [void][W]::GetWindowThreadProcessId($h, [ref]$p)
        if ($p -eq $script:targetPid -and [W]::IsWindowVisible($h)) {
            $sb = New-Object System.Text.StringBuilder 512
            [void][W]::GetWindowText($h, $sb, 512)
            $t = $sb.ToString()
            if ($script:enumHwnd -eq [IntPtr]::Zero) {
                $script:enumHwnd = $h
                $script:enumTitle = $t
            }
            if ($t -like '*Minecraft*') {
                $script:enumHwnd = $h
                $script:enumTitle = $t
                return $false
            }
        }
        return $true
    }
    [void][W]::EnumWindows($cb, [IntPtr]::Zero)
    if ($script:enumHwnd -ne [IntPtr]::Zero) { return @($script:enumHwnd, $script:enumTitle) }
    return $null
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
            $t = $sb.ToString()
            if ($t) { [void]$script:winRows.Add(@($h, [int]$p, $t)) }
        }
        return $true
    }
    [void][W]::EnumWindows($cb, [IntPtr]::Zero)
    $out = @()
    foreach ($row in $script:winRows) {
        $pn = ''
        try { $pn = (Get-Process -Id $row[1] -ErrorAction SilentlyContinue | Select-Object -First 1).ProcessName } catch { }
        $out += [pscustomobject]@{ Hwnd = $row[0]; Pid = $row[1]; Title = $row[2]; Proc = $pn }
    }
    return $out
}

function Close-Oobe {
    # 关闭 Windows 首次登录的 OOBE 隐私设置等置顶窗口，否则它们会挡住游戏窗口并抢走键盘焦点
    # 先直接结束 OOBE 相关进程（窗口可能不在普通窗口枚举中）
    foreach ($pn in @('CloudExperienceHost', 'CloudExperienceHostBroker', 'CloudExperienceHostUser', 'UserOOBEBroker', 'WWAHost', 'SystemSettings', 'SystemPropertiesPerformance')) {
        foreach ($p in @(Get-Process -Name $pn -ErrorAction SilentlyContinue)) {
            Say "killing OOBE process $pn pid=$($p.Id)"
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 600
    $wins = @(Get-TopWindows)
    foreach ($w in $wins) {
        $byTitle = $w.Title -match 'privacy settings|Choose privacy|finish setting up|隐私设置|完成设备设置|System Properties|Microsoft account'
        $byProc = $w.Proc -match 'UserOOBEBroker|CloudExperienceHost|SystemSettings|SystemPropertiesPerformance'
        if ($byTitle -or $byProc) {
            Say "closing blocking window: [$($w.Proc) pid=$($w.Pid) hwnd=$($w.Hwnd)] '$($w.Title)'"
            [void][W]::PostMessage($w.Hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
            Start-Sleep -Milliseconds 800
            $still = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
            if ($still) {
                Start-Sleep -Seconds 1
                $still = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
                if ($still -and $w.Proc -notmatch 'explorer') {
                    Say "killing blocking process $($w.Proc) pid=$($w.Pid)"
                    Stop-Process -Id $w.Pid -Force -ErrorAction SilentlyContinue
                }
            }
            Start-Sleep -Milliseconds 800
        }
    }
}

function Focus-GameWindow() {
    Close-Oobe
    # 关闭/结束可能抢占前台的 Shell 弹窗（SearchHost 等）
    foreach ($pn in @('SearchHost', 'SearchApp', 'StartMenuExperienceHost', 'ShellExperienceHost', 'TextInputHost')) {
        foreach ($p in @(Get-Process -Name $pn -ErrorAction SilentlyContinue)) {
            Say "killing shell popup process $pn pid=$($p.Id)"
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 800
    $fg0 = [W]::GetForegroundWindow()
    Say "fg before: $(Describe-Window $fg0)"
    # 解除前台锁定超时限制
    [void][W]::SystemParametersInfo(0x2001, 0, [IntPtr]::Zero, 0)
    # 置顶游戏窗口，确保盖住任何残留窗口
    $sw1 = [W]::ShowWindow($script:hwnd, 9)
    $sp = [W]::SetWindowPos($script:hwnd, [IntPtr](-1), 0, 0, 0, 0, 0x0043) # HWND_TOPMOST|SWP_NOSIZE|SWP_NOMOVE|SWP_SHOWWINDOW
    $e1 = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    Say "window restore=$sw1 topmost=$sp lastErr=$e1"
    # 模拟 Alt 键，解除 Windows 的前台锁定
    [W]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [W]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 100
    $sf = [W]::SetForegroundWindow($script:hwnd)
    $e2 = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    Say "SetForegroundWindow=$sf lastErr=$e2"
    [void][W]::BringWindowToTop($script:hwnd)
    [void][W]::SwitchToThisWindow($script:hwnd, $true)
    Start-Sleep -Milliseconds 300
    # 用 AttachThreadInput 把当前线程附加到前台窗口线程与游戏 UI 线程的输入队列，绕过前台窗口锁定
    try {
        $fg = [W]::GetForegroundWindow()
        if ($fg -ne $script:hwnd) {
            $fgPid = [uint32]0
            $fgThread = [W]::GetWindowThreadProcessId($fg, [ref]$fgPid)
            $gamePid = [uint32]0
            $gameThread = [W]::GetWindowThreadProcessId($script:hwnd, [ref]$gamePid)
            $curThread = [W]::GetCurrentThreadId()
            $a1 = [W]::AttachThreadInput($curThread, $fgThread, $true)
            $a2 = $true
            if ($gameThread -ne 0 -and $gameThread -ne $fgThread) { $a2 = [W]::AttachThreadInput($curThread, $gameThread, $true) }
            $sf2 = [W]::SetForegroundWindow($script:hwnd)
            [void][W]::BringWindowToTop($script:hwnd)
            [void][W]::SetActiveWindow($script:hwnd)
            [void][W]::SetFocus($script:hwnd)
            [void][W]::AttachThreadInput($curThread, $fgThread, $false)
            if ($gameThread -ne 0 -and $gameThread -ne $fgThread) { [void][W]::AttachThreadInput($curThread, $gameThread, $false) }
            Say "attach cur=$curThread fg=$fgThread game=$gameThread a1=$a1 a2=$a2 SetForegroundWindow=$sf2"
        }
    } catch { Say "attach foreground fail: $($_.Exception.Message)" }
    Start-Sleep -Milliseconds 400
    # 点击游戏窗口标题栏中间激活（避开右上角最小化/最大化/关闭按钮）
    try {
        $r = New-Object W+RECT
        [void][W]::GetWindowRect($script:hwnd, [ref]$r)
        $x = [int](($r.Left + $r.Right) / 2)
        $y = [int]($r.Top + 12)
        Say "clicking title bar at $x,$y (rect $($r.Left),$($r.Top),$($r.Right),$($r.Bottom))"
        [void][W]::SetCursorPos($x, $y)
        Start-Sleep -Milliseconds 80
        [W]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 60
        [W]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 500
    } catch { Say "focus click fail: $($_.Exception.Message)" }
    $fgNow = [W]::GetForegroundWindow()
    if ($fgNow -ne $script:hwnd -and @(Get-Process java -ErrorAction SilentlyContinue).Count -gt 0) {
        # 兜底：最小化再恢复，Windows 通常会把恢复的窗口提到前台
        Say "still not foreground, trying minimize + restore"
        [void][W]::ShowWindow($script:hwnd, 6)
        Start-Sleep -Milliseconds 600
        [void][W]::ShowWindow($script:hwnd, 9)
        Start-Sleep -Milliseconds 800
        [void][W]::SetForegroundWindow($script:hwnd)
        Start-Sleep -Milliseconds 400
        $fgNow = [W]::GetForegroundWindow()
    }
    Say "focus: foreground before=$(Describe-Window $fg0) after=$(Describe-Window $fgNow) game=$($script:hwnd) isGame=$($fgNow -eq $script:hwnd)"
}

Say "Mode: $Mode / MC $mcVersion / Mesa $MesaVersion (rev3: OOBE cleanup + focus fix)"
Say "OS: $([System.Environment]::OSVersion.VersionString) / $env:PROCESSOR_ARCHITECTURE / session=$env:SESSIONNAME / interactive=$([Environment]::UserInteractive)"
try {
    $vc = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name) (driver $($_.DriverVersion), status $($_.Status))" }
    Say "Video controllers: $($vc -join ' | ')"
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    Say "Primary screen: $($scr.Width)x$($scr.Height)"
} catch { Say "diag fail: $($_.Exception.Message)" }
foreach ($dll in @('C:\Windows\System32\vulkan-1.dll', 'C:\Windows\System32\opengl32.dll')) {
    if (Test-Path $dll) {
        $vi = (Get-Item $dll).VersionInfo
        Say "System DLL: $dll size=$((Get-Item $dll).Length) version=$($vi.FileVersion) desc=$($vi.FileDescription)"
    } else { Say "System DLL missing: $dll" }
}

# ---------- 1. PCL ----------
Remove-Item (Join-Path $Root 'PCL') -Recurse -Force -ErrorAction SilentlyContinue
$exe = Join-Path $Root 'Plain Craft Launcher 2.exe'
Copy-Item (Join-Path $env:GITHUB_WORKSPACE 'Plain Craft Launcher 2.exe') $exe -Force
Say "PCL exe: $((Get-Item $exe).Length) bytes"

# ---------- 2. Mesa (software renderer) ----------
$mesaDir = Join-Path $Root 'mesa'
New-Item -ItemType Directory $mesaDir -Force | Out-Null
$mesa7z = Join-Path $Root "mesa-$Mode-arm64.7z"
if ($Mode -eq 'lavapipe') {
    Say "Downloading mesa-lavapipe-arm64-$MesaVersion.7z ..."
    Invoke-WebRequest "$MesaBase/mesa-lavapipe-arm64-$MesaVersion.7z" -OutFile $mesa7z -TimeoutSec 300
} else {
    Say "Downloading mesa-llvmpipe-arm64-$MesaVersion.7z ..."
    Invoke-WebRequest "$MesaBase/mesa-llvmpipe-arm64-$MesaVersion.7z" -OutFile $mesa7z -TimeoutSec 300
}
$mesaExtract = Join-Path $mesaDir $Mode
New-Item -ItemType Directory $mesaExtract -Force | Out-Null
& (Join-Path $env:SystemRoot 'System32\tar.exe') -xf $mesa7z -C $mesaExtract
$mesaFiles = (Get-ChildItem $mesaExtract -File | ForEach-Object { "$($_.Name)=$($_.Length)" }) -join ', '
Say "Mesa extracted: $mesaFiles"

if ($Mode -eq 'lavapipe') {
    $icd = Join-Path $mesaExtract 'lvp_icd.aarch64.json'
    if (Test-Path $icd) {
        # 将 ICD 的 library_path 改写为绝对路径，并在注册表登记，兼容 Windows 自带的 Vulkan Loader
        $icdObj = Get-Content $icd -Raw | ConvertFrom-Json
        $icdObj.ICD.library_path = (Join-Path $mesaExtract 'vulkan_lvp.dll')
        $icdObj | ConvertTo-Json -Depth 5 | Set-Content -Path $icd -Encoding Ascii
        $env:VK_DRIVER_FILES = $icd
        $env:VK_ICD_FILENAMES = $icd
        $env:VK_LOADER_DEBUG = 'error,warn,driver'
        Say "VK_DRIVER_FILES=$icd"
        $drvKey = 'HKLM:\SOFTWARE\Khronos\Vulkan\Drivers'
        New-Item -Path $drvKey -Force | Out-Null
        New-ItemProperty -Path $drvKey -Name $icd -Value 0 -PropertyType DWord -Force | Out-Null
        Say "Registered ICD in $drvKey : $((Get-ItemProperty -Path $drvKey).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { $_.Name }) -join '; '"
    } else {
        Say 'ERROR: lvp_icd.aarch64.json missing'
    }
} else {
    Remove-Item Env:VK_DRIVER_FILES -ErrorAction SilentlyContinue
    Remove-Item Env:VK_ICD_FILENAMES -ErrorAction SilentlyContinue
}

# ---------- 3. Install Microsoft OpenJDK 25 ARM64 ----------
$jdk25zip = Join-Path $env:TEMP 'jdk25-arm64.zip'
Say 'Downloading Microsoft OpenJDK 25 ARM64...'
Invoke-WebRequest 'https://aka.ms/download-jdk/microsoft-jdk-25-windows-aarch64.zip' -OutFile $jdk25zip -TimeoutSec 600
New-Item -ItemType Directory 'C:\Program Files\Microsoft' -Force | Out-Null
Get-ChildItem 'C:\Program Files\Microsoft' -Directory -Filter 'jdk-25*' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::ExtractToDirectory($jdk25zip, 'C:\Program Files\Microsoft')
$jdk25 = Get-ChildItem 'C:\Program Files\Microsoft' -Directory -Filter 'jdk-25*' | Select-Object -First 1
Say "Installed JDK25: $($jdk25.FullName)"
& (Join-Path $jdk25.FullName 'bin\java.exe') -version 2>&1 | ForEach-Object { Say "JDK25: $_" }

if ($Mode -eq 'llvmpipe') {
    $mesaGl = Join-Path $mesaExtract 'opengl32.dll'
    if (Test-Path $mesaGl) {
        $dst = Join-Path $jdk25.FullName 'bin\opengl32.dll'
        Copy-Item $mesaGl $dst -Force
        Say "Copied Mesa opengl32.dll -> $dst ($((Get-Item $dst).Length) bytes)"
    } else {
        Say 'ERROR: Mesa opengl32.dll missing'
    }
}

# ---------- 4. Minecraft 26.4 files ----------
$mc = Join-Path $Root '.minecraft'
$verDir = Join-Path $mc "versions\$mcVersion"
New-Item -ItemType Directory $verDir, (Join-Path $mc 'libraries'), (Join-Path $mc 'assets\indexes') -Force | Out-Null
$man = Invoke-RestMethod 'https://piston-meta.mojang.com/mc/game/version_manifest_v2.json'
$entry = $man.versions | Where-Object { $_.id -eq $mcVersion } | Select-Object -First 1
Invoke-WebRequest $entry.url -OutFile (Join-Path $verDir "$mcVersion.json")
$json = Get-Content (Join-Path $verDir "$mcVersion.json") -Raw | ConvertFrom-Json
Invoke-WebRequest $json.downloads.client.url -OutFile (Join-Path $verDir "$mcVersion.jar")
Say "client jar: $((Get-Item (Join-Path $verDir "$mcVersion.jar")).Length) bytes"

$libCount = 0
$libFail = 0
foreach ($lib in $json.libraries) {
    $art = $lib.downloads.artifact
    if (-not $art -or -not $art.url) { continue }
    $dest = Join-Path $mc ('libraries\' + ($art.path -replace '/', '\'))
    if (Test-Path $dest) { continue }
    New-Item -ItemType Directory (Split-Path $dest) -Force | Out-Null
    try { Invoke-WebRequest $art.url -OutFile $dest -TimeoutSec 120; $libCount++ }
    catch { $libFail++; Say "lib fail: $($art.url)" }
}
Say "libraries downloaded: $libCount (failed $libFail)"

if ($json.assetIndex) {
    $assetIndexPath = Join-Path $mc "assets\indexes\$($json.assetIndex.id).json"
    Invoke-WebRequest $json.assetIndex.url -OutFile $assetIndexPath
    $idx = Get-Content $assetIndexPath -Raw | ConvertFrom-Json
    $objects = @($idx.objects.PSObject.Properties)
    Say "assets to check: $($objects.Count)"
    $base = Join-Path $mc 'assets'
    $objects | ForEach-Object -Parallel {
        $h = $_.Value.hash
        $p = Join-Path $using:base ("objects\" + $h.Substring(0, 2) + "\" + $h)
        if (Test-Path $p) { return }
        New-Item -ItemType Directory (Split-Path $p) -Force | Out-Null
        try {
            Invoke-WebRequest "https://resources.download.minecraft.net/$($h.Substring(0,2))/$h" -OutFile $p -TimeoutSec 60
        } catch { }
    } -ThrottleLimit 32
    Say 'assets downloaded'
}

# ---------- 5. settings / start PCL ----------
Close-Oobe
$topWins = @(Get-TopWindows)
Say "Visible top-level windows after OOBE cleanup: $(($topWins | ForEach-Object { "[$($_.Proc) pid=$($_.Pid)] '$($_.Title)'" }) -join ' | ')"
$mainWins = @(Get-Process | Where-Object { $_.MainWindowHandle -ne 0 } | ForEach-Object { "[$($_.ProcessName) pid=$($_.Id) hwnd=$($_.MainWindowHandle)] '$($_.MainWindowTitle)'" })
Say "Processes with main window: $($mainWins -join ' | ')"
$reg = 'HKCU:\Software\PCLDebug'
New-Item -Path $reg -Force | Out-Null
New-ItemProperty -Path $reg -Name 'SystemEulaVersion' -Value 2 -PropertyType DWord -Force | Out-Null
Remove-Item Env:JAVA_HOME -ErrorAction SilentlyContinue
Remove-Item Env:JDK_HOME -ErrorAction SilentlyContinue
$env:PCL_TEST_AUTOLAUNCH = '1'
$pcl = Start-Process -FilePath $exe -WorkingDirectory $Root -PassThru
Say "PCL pid=$($pcl.Id)"
$t0 = Get-Date

$javaSeen = $false
$hwnd = [IntPtr]::Zero
$winTitle = ''
for ($i = 0; $i -lt 90; $i++) {
    Start-Sleep -Seconds 10
    $t = [int]((Get-Date) - $t0).TotalSeconds
    $procs = @(Get-Process java -ErrorAction SilentlyContinue)
    if ($procs.Count -gt 0) {
        $jp = $procs | Sort-Object StartTime -Descending | Select-Object -First 1
        if (-not $javaSeen) {
            $javaSeen = $true
            $javaInfo = Get-CimInstance Win32_Process -Filter "ProcessId=$($jp.Id)" -ErrorAction SilentlyContinue
            Say "t=${t}s java appeared: pid=$($jp.Id) exe=$($jp.Path)"
            if ($javaInfo -and $javaInfo.CommandLine) {
                Say "java cmdline: $($javaInfo.CommandLine)"
                Add-Content -Path (Join-Path $Root 'java-cmdline.txt') -Value $javaInfo.CommandLine -Encoding UTF8
            }
        }
        $h = [IntPtr]$jp.MainWindowHandle
        $ttl = $jp.MainWindowTitle
        if ($h -eq [IntPtr]::Zero) {
            $res = Find-JavaWindow $jp.Id
            if ($res) { $h = $res[0]; $ttl = $res[1] }
        }
        if ($h -ne [IntPtr]::Zero) {
            $hwnd = $h; $winTitle = $ttl
            Say "t=${t}s game window found: hwnd=$hwnd title='$winTitle'"
            break
        }
        Say "t=${t}s java running, window not yet created"
    } elseif ($javaSeen) {
        Say "t=${t}s java exited before window appeared"
        break
    } else {
        if ($i % 3 -eq 2) { Say "t=${t}s waiting for java" }
    }
    if ($pcl.HasExited) { Say "PCL exited code=$($pcl.ExitCode) at t=${t}s"; break }
}

$screenshotDirs = @((Join-Path $verDir 'screenshots'), (Join-Path $mc 'screenshots'))
function Get-Shots {
    $list = @()
    foreach ($d in $screenshotDirs) {
        if (Test-Path $d) { $list += Get-ChildItem $d -Filter *.png -ErrorAction SilentlyContinue }
    }
    return $list
}

if ($hwnd -ne [IntPtr]::Zero) {
    $script:hwnd = $hwnd
    Focus-GameWindow

    # wait for title-screen resources to finish loading (software rendering can be slow)
    $mcLog = Join-Path $verDir 'logs\latest.log'
    $ready = $false
    for ($j = 0; $j -lt 54; $j++) {
        Start-Sleep -Seconds 10
        $t = [int]((Get-Date) - $t0).TotalSeconds
        $alive = @(Get-Process java -ErrorAction SilentlyContinue).Count -gt 0
        $txt = ''
        if (Test-Path $mcLog) { $txt = Get-Content $mcLog -Raw -ErrorAction SilentlyContinue }
        if ($txt -match 'Sound engine started') {
            Say "t=${t}s title screen likely ready (Sound engine started), settling 20s"
            Start-Sleep -Seconds 20
            $ready = $true
            break
        }
        if ($txt -match 'OpenAL initialized') {
            Say "t=${t}s title screen likely ready (OpenAL initialized), settling 20s"
            Start-Sleep -Seconds 20
            $ready = $true
            break
        }
        if ($txt -match 'Reloading ResourceManager' -and $txt -match 'Created: ') {
            Say "t=${t}s title screen likely ready (resource reload created atlases), settling 20s"
            Start-Sleep -Seconds 20
            $ready = $true
            break
        }
        if ($txt -match 'Stopping!|FATAL ERROR') {
            Say "t=${t}s MC log indicates crash/stop: $($Matches[0])"
            break
        }
        if (-not $alive) {
            Say "t=${t}s java process exited while waiting for title screen"
            break
        }
        if ($j % 3 -eq 2) {
            $tail = ''
            if ($txt) { $tail = ($txt -split "`r?`n" | Where-Object { $_ } | Select-Object -Last 1) }
            Say "t=${t}s waiting for title screen; last log: $tail"
        }
    }
    if (-not $ready) {
        if (@(Get-Process java -ErrorAction SilentlyContinue).Count -gt 0) {
            Say 'readiness markers not confirmed, waiting extra 60s before keys'
            Start-Sleep -Seconds 60
        }
    }

    $before = @(Get-Shots | ForEach-Object { $_.FullName })
    Say "screenshots before keys: $($before.Count)"

    if (@(Get-Process java -ErrorAction SilentlyContinue).Count -gt 0) {
        for ($attempt = 1; $attempt -le 2; $attempt++) {
            Say "attempt ${attempt}: focus + F3"
            Focus-GameWindow
            PressKey 0x72
            Start-Sleep -Seconds 20
            Save-WindowShot (Join-Path $Root "game-f3-window-a$attempt.png")
            Save-ScreenShot (Join-Path $Root "screen-f3-a$attempt.png")
            Say "attempt ${attempt}: F2"
            PressKey 0x71
            $got = $false
            for ($k = 0; $k -lt 12; $k++) {
                Start-Sleep -Seconds 5
                $after = @(Get-Shots)
                $newShots = @($after | Where-Object { $before -notcontains $_.FullName })
                if ($newShots.Count -gt 0) {
                    $desc = ($newShots | ForEach-Object { "$($_.FullName) ($($_.Length) bytes)" }) -join ' ; '
                    Say "new game screenshot(s): $desc"
                    $got = $true
                    break
                }
            }
            Save-WindowShot (Join-Path $Root 'game-window.png')
            Save-ScreenShot (Join-Path $Root 'screen.png')
            if ($got) { break }
            Say "attempt ${attempt}: no F2 screenshot detected yet"
            if ($attempt -eq 1) {
                Say 'retrying keys with longer waits'
                Start-Sleep -Seconds 10
            }
        }
    } else {
        Say 'java not running at key-send stage'
    }
} else {
    Say 'game window not found'
}

# ---------- 6. collect ----------
$shots = @(Get-Shots)
Say "game screenshots total: $($shots.Count)"
$shotDir = Join-Path $Root 'shots'
New-Item -ItemType Directory $shotDir -Force | Out-Null
foreach ($s in $shots) {
    Say "  $($s.FullName) $($s.Length)"
    Copy-Item $s.FullName (Join-Path $shotDir $s.Name) -Force
}

$pclLog = Join-Path $Root 'PCL\Log1.txt'
if (Test-Path $pclLog) {
    Say '===== PCL log tail ====='
    Get-Content $pclLog | Select-Object -Last 80 | ForEach-Object { Say $_ }
}
foreach ($lg in @((Join-Path $verDir 'logs\latest.log'), (Join-Path $mc 'logs\latest.log'))) {
    if (Test-Path $lg) {
        Say "===== MC log: $lg ($((Get-Item $lg).Length) bytes) ====="
        Get-Content $lg | Select-Object -First 80 | ForEach-Object { Say $_ }
        Say '----- tail -----'
        Get-Content $lg | Select-Object -Last 80 | ForEach-Object { Say $_ }
        Copy-Item $lg (Join-Path $Root 'mc-latest.log') -Force
    }
}
$crashDir = Join-Path $verDir 'crash-reports'
if (Test-Path $crashDir) {
    foreach ($c in Get-ChildItem $crashDir -Filter *.txt -ErrorAction SilentlyContinue) {
        Say "===== crash report: $($c.FullName) ====="
        Get-Content $c.FullName | Select-Object -First 80 | ForEach-Object { Say $_ }
    }
}

if (-not $pcl.HasExited) { Stop-Process -Id $pcl.Id -Force -ErrorAction SilentlyContinue }
Get-Process java -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Say 'done'
