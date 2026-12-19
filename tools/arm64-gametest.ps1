param(
    [string]$Root = 'C:\PCLTest'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$mcVersion = '26.4'

function Say($m) { Write-Host "[264] $m" }

New-Item -ItemType Directory $Root -Force | Out-Null
Remove-Item (Join-Path $Root 'PCL') -Recurse -Force -ErrorAction SilentlyContinue

# ---------- 1. PCL ----------
$exe = Join-Path $Root 'Plain Craft Launcher 2.exe'
Copy-Item (Join-Path $env:GITHUB_WORKSPACE 'Plain Craft Launcher 2.exe') $exe -Force
Say "PCL exe: $((Get-Item $exe).Length) bytes"

# ---------- 2. Minecraft 26.4 files ----------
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
foreach ($lib in $json.libraries) {
    $art = $lib.downloads.artifact
    if (-not $art -or -not $art.url) { continue }
    $dest = Join-Path $mc ('libraries\' + ($art.path -replace '/', '\'))
    if (Test-Path $dest) { continue }
    New-Item -ItemType Directory (Split-Path $dest) -Force | Out-Null
    try { Invoke-WebRequest $art.url -OutFile $dest -TimeoutSec 120; $libCount++ }
    catch { Say "lib fail: $($art.url)" }
}
Say "libraries downloaded: $libCount"

# assets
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
    Say "assets downloaded"
}

# ---------- 3. settings ----------
$reg = 'HKCU:\Software\PCLDebug'
New-Item -Path $reg -Force | Out-Null
New-ItemProperty -Path $reg -Name 'SystemEulaVersion' -Value 2 -PropertyType DWord -Force | Out-Null
Say 'registry EULA=2'

# ---------- 4. start PCL with auto launch ----------
$env:PCL_TEST_AUTOLAUNCH = '1'
$pcl = Start-Process -FilePath $exe -WorkingDirectory $Root -PassThru
Say "PCL pid=$($pcl.Id)"

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class W {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern IntPtr PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
Add-Type -AssemblyName System.Drawing, System.Windows.Forms

function PressKey([byte]$vk) {
    [W]::keybd_event($vk, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 80
    [W]::keybd_event($vk, 0, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 80
}

# wait for the game window
$hwnd = [IntPtr]::Zero
for ($i = 0; $i -lt 36; $i++) {
    Start-Sleep -Seconds 10
    $java = Get-Process java -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($java) {
        $java.Refresh()
        $t = $java.MainWindowTitle
        Say "t=$($i*10+10)s java title='$t' hwnd=$($java.MainWindowHandle)"
        if ($t -like '*Minecraft*') { $hwnd = [IntPtr]$java.MainWindowHandle; break }
    } else {
        Say "t=$($i*10+10)s no java"
    }
}

if ($hwnd -ne [IntPtr]::Zero) {
    [void][W]::ShowWindow($hwnd, 9)
    [void][W]::SetForegroundWindow($hwnd)
    Start-Sleep -Seconds 2
    Say 'sending F3'
    PressKey 0x72
    [void][W]::PostMessage($hwnd, 0x0100, [IntPtr]0x72, [IntPtr]0)
    [void][W]::PostMessage($hwnd, 0x0101, [IntPtr]0x72, [IntPtr]0)
    Start-Sleep -Seconds 3
    Say 'sending F2'
    PressKey 0x71
    [void][W]::PostMessage($hwnd, 0x0100, [IntPtr]0x71, [IntPtr]0)
    [void][W]::PostMessage($hwnd, 0x0101, [IntPtr]0x71, [IntPtr]0)
    Start-Sleep -Seconds 4

    # screen + window capture
    try {
        $r = New-Object W+RECT
        [void][W]::GetWindowRect($hwnd, [ref]$r)
        $bw = $r.Right - $r.Left; $bh = $r.Bottom - $r.Top
        $bmp = New-Object System.Drawing.Bitmap $bw, $bh
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $hdc = $g.GetHdc(); [void][W]::PrintWindow($hwnd, $hdc, 2); $g.ReleaseHdc($hdc); $g.Dispose()
        $bmp.Save((Join-Path $Root 'game-window.png'))
        Say "game window shot ${bw}x${bh}"
    } catch { Say "window shot fail: $($_.Exception.Message)" }

    try {
        $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
        $bmp.Save((Join-Path $Root 'screen.png'))
        Say 'screen shot saved'
    } catch { Say "screen shot fail: $($_.Exception.Message)" }
} else {
    Say 'game window not found'
}

# ---------- 5. collect ----------
$shots = @()
foreach ($d in @((Join-Path $mc "versions\$mcVersion\screenshots"), (Join-Path $mc 'screenshots'))) {
    if (Test-Path $d) { $shots += Get-ChildItem $d -Filter *.png -ErrorAction SilentlyContinue }
}
Say "game screenshots: $($shots.Count)"
$shots | ForEach-Object { Say "  $($_.FullName) $($_.Length)" }
$shotDir = Join-Path $Root 'shots'
New-Item -ItemType Directory $shotDir -Force | Out-Null
$shots | ForEach-Object { Copy-Item $_.FullName (Join-Path $shotDir $_.Name) -Force }

$pclLog = Join-Path $Root 'PCL\Log1.txt'
if (Test-Path $pclLog) {
    Say '===== PCL log tail ====='
    Get-Content $pclLog | Select-Object -Last 60 | ForEach-Object { Say $_ }
}
foreach ($lg in @((Join-Path $mc "versions\$mcVersion\logs\latest.log"), (Join-Path $mc 'logs\latest.log'))) {
    if (Test-Path $lg) {
        Say "===== MC log: $lg ====="
        Get-Content $lg | Select-Object -First 60 | ForEach-Object { Say $_ }
        Get-Content $lg | Select-Object -Last 40 | ForEach-Object { Say $_ }
        Copy-Item $lg (Join-Path $Root 'mc-latest.log') -Force
    }
}

if (-not $pcl.HasExited) { Stop-Process -Id $pcl.Id -Force }
Get-Process java -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Say 'done'
