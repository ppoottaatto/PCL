param(
    [string]$Root = 'C:\PCLTest',
    [string]$McVersion = '1.16.5'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$ev = Join-Path $Root 'evidence'

function Say($m) {
    Write-Host "[1165] $m"
    if (Test-Path $ev) { Add-Content -Path (Join-Path $ev 'run.txt') -Value $m -Encoding UTF8 }
}

if (Test-Path $Root) { Remove-Item $Root -Recurse -Force -ErrorAction SilentlyContinue }
New-Item -ItemType Directory $ev -Force | Out-Null

# ---------- 1. PCL ----------
$exe = Join-Path $Root 'Plain Craft Launcher 2.exe'
Copy-Item (Join-Path $env:GITHUB_WORKSPACE 'Plain Craft Launcher 2.exe') $exe -Force
Say "PCL exe: $((Get-Item $exe).Length) bytes"

# ---------- 2. 预装 ARM64 Java 25（模拟用户已安装 Java 25） ----------
$jdk25zip = Join-Path $env:TEMP 'jdk25-arm64.zip'
Say 'Downloading Microsoft OpenJDK 25 ARM64...'
Invoke-WebRequest 'https://aka.ms/download-jdk/microsoft-jdk-25-windows-aarch64.zip' -OutFile $jdk25zip -TimeoutSec 600
New-Item -ItemType Directory 'C:\Program Files\Microsoft' -Force | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::ExtractToDirectory($jdk25zip, 'C:\Program Files\Microsoft')
$jdk25 = Get-ChildItem 'C:\Program Files\Microsoft' -Directory -Filter 'jdk-25*' | Select-Object -First 1
Say "Installed JDK25: $($jdk25.FullName)"
& (Join-Path $jdk25.FullName 'bin\java.exe') -version 2>&1 | ForEach-Object { Say "JDK25: $_" }

# ---------- 3. Minecraft 1.16.5 文件（LWJGL 留给 PCL 自己下载，便于验证） ----------
$mc = Join-Path $Root '.minecraft'
$verDir = Join-Path $mc "versions\$McVersion"
New-Item -ItemType Directory $verDir, (Join-Path $mc 'libraries'), (Join-Path $mc 'assets\indexes') -Force | Out-Null
$man = Invoke-RestMethod 'https://piston-meta.mojang.com/mc/game/version_manifest_v2.json'
$entry = $man.versions | Where-Object { $_.id -eq $McVersion } | Select-Object -First 1
$jsonPath = Join-Path $verDir "$McVersion.json"
Invoke-WebRequest $entry.url -OutFile $jsonPath
$json = Get-Content $jsonPath -Raw | ConvertFrom-Json
Invoke-WebRequest $json.downloads.client.url -OutFile (Join-Path $verDir "$McVersion.jar")
Say "client jar: $((Get-Item (Join-Path $verDir "$McVersion.jar")).Length) bytes"

$libCount = 0
foreach ($lib in $json.libraries) {
    if ($lib.name -like 'org.lwjgl*') { continue } # 交给 PCL：验证它下载的是 ARM64 LWJGL 3.3.1 而不是 3.2.2
    $art = $lib.downloads.artifact
    if (-not $art -or -not $art.url) { continue }
    $dest = Join-Path $mc ('libraries\' + ($art.path -replace '/', '\'))
    if (Test-Path $dest) { continue }
    New-Item -ItemType Directory (Split-Path $dest) -Force | Out-Null
    try { Invoke-WebRequest $art.url -OutFile $dest -TimeoutSec 120; $libCount++ }
    catch { Say "lib fail: $($art.url)" }
}
Say "non-LWJGL libraries downloaded: $libCount"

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
        try { Invoke-WebRequest "https://resources.download.minecraft.net/$($h.Substring(0,2))/$h" -OutFile $p -TimeoutSec 60 } catch { }
    } -ThrottleLimit 32
    Say 'assets downloaded'
}

# ---------- 4. settings ----------
$reg = 'HKCU:\Software\PCLDebug'
New-Item -Path $reg -Force | Out-Null
New-ItemProperty -Path $reg -Name 'SystemEulaVersion' -Value 2 -PropertyType DWord -Force | Out-Null

# ---------- 5. start PCL with auto launch ----------
Remove-Item Env:JAVA_HOME -ErrorAction SilentlyContinue
Remove-Item Env:JDK_HOME -ErrorAction SilentlyContinue
$env:PCL_TEST_AUTOLAUNCH = '1'
$env:PCL_TEST_MC_FOLDER = "$mc\"
$env:PCL_TEST_VERSION = $McVersion
$pcl = Start-Process -FilePath $exe -WorkingDirectory $Root -PassThru
Say "PCL pid=$($pcl.Id)"

$javaSeen = $null
$finished = $false
for ($i = 0; $i -lt 90; $i++) {
    Start-Sleep -Seconds 5
    $java = Get-CimInstance Win32_Process -Filter "Name='java.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($java -and -not $javaSeen) {
        $javaSeen = $java.CommandLine
        Say "java process appeared: $($java.ExecutablePath)"
        Say "java command line: $($javaSeen)"
        Add-Content -Path (Join-Path $ev 'java-cmdline.txt') -Value $javaSeen -Encoding UTF8
    }
    $log = Get-ChildItem $Root -Recurse -Filter 'Log*.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($log) {
        $txt = Get-Content $log.FullName -Raw -ErrorAction SilentlyContinue
        if ($javaSeen -and $txt -match '已启动游戏进程') {
            Say "game process launched at t=$($i*5+5)s, waiting 75s..."
            Start-Sleep -Seconds 75
            $still = Get-CimInstance Win32_Process -Filter "Name='java.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
            Say "java still running after 75s: $([bool]$still)"
            foreach ($gl in @((Join-Path $verDir 'logs\latest.log'), (Join-Path $mc 'logs\latest.log'), (Join-Path $verDir 'crash-reports\*.txt'))) {
                foreach ($f in (Get-Item $gl -ErrorAction SilentlyContinue)) {
                    if ($f.Length -gt 0) {
                        Say "===== game file: $($f.FullName) ($($f.Length) bytes) ====="
                        Get-Content $f.FullName -Tail 60 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
                    } else {
                        Say "===== game file empty: $($f.FullName) ====="
                    }
                }
            }
            $finished = $true
            break
        }
        if ($txt -match '启动成功！' -or $txt -match 'Minecraft 启动失败') {
            Say "log terminal marker found at t=$($i*5+5)s"
            $finished = $true
            break
        }
    }
    if ($pcl.HasExited) { Say "PCL exited with code $($pcl.ExitCode)"; break }
    if (($i % 6) -eq 5) { Say "waiting... t=$(($i+1)*5)s java=$([bool]$java)" }
}
if (-not $finished) { Say 'test loop ended without terminal marker' }

# ---------- 6. collect ----------
$allLogs = @()
foreach ($dir in @((Join-Path $Root 'PCL'), (Join-Path $env:APPDATA 'PCL'), (Join-Path $mc 'logs'), (Join-Path $verDir 'logs'))) {
    if (Test-Path $dir) {
        $allLogs += Get-ChildItem $dir -Recurse -File -Include *.txt,*.log -ErrorAction SilentlyContinue
    }
}
foreach ($l in $allLogs) {
    $rel = ($l.FullName -replace '[:\\\/]', '_')
    try { Copy-Item $l.FullName (Join-Path $ev $rel) -Force } catch { }
}
Say "collected logs: $($allLogs.Count)"
if (-not $pcl.HasExited) { Stop-Process -Id $pcl.Id -Force -ErrorAction SilentlyContinue }
Get-Process java -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

# 打印 PCL 日志关键行
$pclLog = $allLogs | Where-Object { $_.FullName -like '*PCL*' -and $_.Extension -eq '.txt' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($pclLog) {
    Say "===== PCL log: $($pclLog.FullName) ====="
    Get-Content $pclLog.FullName -Encoding UTF8 | ForEach-Object { Write-Host $_ }
}
Say 'done'
