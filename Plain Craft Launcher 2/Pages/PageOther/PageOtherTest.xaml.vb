Imports System.Globalization
Imports System.Runtime.InteropServices
Imports System.Security.Cryptography

Public Class PageOtherTest

#Region "随机文案"

    Private Shared ReadOnly Hints As String() = {
        "在版本设置中可以单独调整每个版本的 Java 与内存分配。",
        "启动失败时，可以点击日志页右上角的导出按钮，把错误报告发出来。",
        "按住 Ctrl 再滚动鼠标滚轮，可以快速缩放启动器界面。",
        "把整合包压缩包直接拖进启动器窗口，可以快速安装整合包。",
        "在 设置 → 个性化 中，可以把启动器背景换成自己喜欢的图片。",
        "如果游戏卡顿，可以在版本设置中调整分配的内存，或尝试内存优化。",
        "模组冲突导致崩溃时，可以先移除最近添加的模组再逐个排查。",
        "下载速度很慢时，可以在设置中切换下载源后重试。",
        "使用 ARM64 原生 Java 启动游戏，可以获得更好的运行性能。",
        "Java 下载页面支持按版本、架构与下载源筛选需要的 Java。",
        "遇到问题时，可以在 更多 → 帮助 中搜索到多数常见问题的答案。",
        "在版本设置中开启版本隔离，可以让不同版本的模组互不干扰。"
    }

    Private Shared ReadOnly Caves As String() = {
        "据说在凌晨三点打开启动器，会看到一只路过的猫。",
        "如果把 PCL 放在桌面上，它可能会吃掉你的快捷方式……开玩笑的。",
        "钻石镐在熔岩里游泳时，会变成烤面包机。",
        "苦力怕其实很怕孤独，所以它总喜欢贴着你。",
        "末影人不是高冷，只是有社交恐惧症。",
        "据说认真阅读帮助文档的玩家，遇到的 Bug 会少一半。",
        "MC 里最危险的生物不是监守者，而是凌晨两点还不睡觉的你。",
        "时间就像红石中继器，调得太短会出错，调得太长会错过。"
    }

    Private Shared ReadOnly PresetHints As String() = {
        "你可以用自定义事件把多个操作串成一条命令。",
        "把常用的启动器设置记下来，重装系统后也能快速恢复习惯。",
        "下载前先确认磁盘剩余空间，能避免很多安装到一半失败的烦恼。",
        "定期备份存档，比崩溃后再想办法恢复要轻松得多。"
    }

    Public Shared Function GetRandomHint() As String
        Return RandomOne(Hints)
    End Function
    Public Shared Function GetRandomCave() As String
        Return RandomOne(Caves)
    End Function
    Public Shared Function GetRandomPresetHint() As String
        Return RandomOne(PresetHints)
    End Function

#End Region

#Region "今日人品"

    ''' <summary>
    ''' 根据日期与本机用户名计算今日人品指数，并在弹窗中展示。
    ''' </summary>
    Public Shared Sub Jrrp()
        Dim Today As String = Date.Now.ToString("yyyyMMdd", CultureInfo.InvariantCulture)
        Dim Seed As String = $"{Today}|{Environment.UserName}|{Environment.MachineName}|PCL2-ARM64"
        Dim Hash As Byte()
        Using Sha As SHA256 = SHA256.Create()
            Hash = Sha.ComputeHash(Encoding.UTF8.GetBytes(Seed))
        End Using
        Dim Value As Integer = CInt(BitConverter.ToUInt32(Hash, 0) Mod 101UI)
        Dim Comment As String
        If Value >= 95 Then
            Comment = "欧皇附体！今天抽卡必出金，挖矿必出钻石！"
        ElseIf Value >= 80 Then
            Comment = "运气相当不错，适合去挑战平时不敢碰的难关。"
        ElseIf Value >= 60 Then
            Comment = "今天运气还不错，按部就班也能有意外收获。"
        ElseIf Value >= 40 Then
            Comment = "平平淡淡才是真，稳稳当当地安排今天吧。"
        ElseIf Value >= 20 Then
            Comment = "今天可能不太顺，重要的决定不妨缓一缓。"
        Else
            Comment = "非酋附体……今天还是多检查几遍存档，谨慎行事吧。"
        End If
        Dim Message As String = $"你今天的人品指数是 {Value}！{vbCrLf}{vbCrLf}{Comment}{vbCrLf}{vbCrLf}（该结果仅根据日期与本机用户名计算，每天 0 点刷新）"
        RunInUi(Sub() MyMsgBox(Message, "今日人品"))
    End Sub

#End Region

#Region "内存优化"

    <DllImport("psapi.dll", SetLastError:=True)>
    Private Shared Function EmptyWorkingSet(hProcess As IntPtr) As Boolean
    End Function

    ''' <summary>
    ''' 整理各进程工作集并回收本进程空闲内存。
    ''' 若通过 --memory 参数在独立进程中调用，调用方可根据可用物理内存的变化来计算释放量。
    ''' </summary>
    Public Shared Sub MemoryOptimizeInternal(ShowHint As Boolean)
        '回收本进程的托管内存
        GC.Collect()
        GC.WaitForPendingFinalizers()
        GC.Collect()
        '让系统回收各进程的工作集
        Dim Current As Process = Process.GetCurrentProcess()
        Dim CurrentId As Integer = Current.Id
        Try
            Dim Processes As Process() = Process.GetProcesses()
            For Each Proc As Process In Processes
                Try
                    If Proc.Id <> CurrentId Then EmptyWorkingSet(Proc.Handle)
                Catch
                    '无法访问的进程直接跳过
                Finally
                    Proc.Dispose()
                End Try
            Next
            '释放本进程的工作集
            EmptyWorkingSet(Current.Handle)
        Catch ex As Exception
            Logger.Warn(ex, "释放进程工作集失败")
        Finally
            Current.Dispose()
        End Try
        GC.Collect()
    End Sub

    ''' <summary>
    ''' 执行内存优化，并按需显示提示。
    ''' </summary>
    Public Shared Sub MemoryOptimize(ShowHint As Boolean)
        If ShowHint Then Hint("正在进行内存优化……", Log:=False)
        Dim RamBefore As Long = CLng(My.Computer.Info.AvailablePhysicalMemory)
        MemoryOptimizeInternal(False)
        If ShowHint Then
            Dim RamAfter As Long = CLng(My.Computer.Info.AvailablePhysicalMemory)
            Dim Freed As Long = Math.Max(0, RamAfter - RamBefore)
            Hint($"内存优化完成，可用内存增加了约 {FormatSize(Freed)}", HintType.Green)
        End If
    End Sub

#End Region

#Region "清理缓存"

    ''' <summary>
    ''' 清理缓存文件夹中超过 1 天未更新的临时文件。
    ''' </summary>
    Public Shared Sub RubbishClear()
        Dim Root As String = PathTemp
        If String.IsNullOrEmpty(Root) OrElse Not Directory.Exists(Root) Then
            RunInUi(Sub() Hint("没有找到可清理的缓存文件夹……", HintType.Red))
            Return
        End If
        Dim Count As Integer = 0
        Dim Freed As Long = 0
        Dim Now As DateTime = DateTime.UtcNow
        Dim Files As New List(Of String)
        Try
            Files.AddRange(Directory.EnumerateFiles(Root, "*", SearchOption.AllDirectories))
        Catch ex As Exception
            Logger.Warn(ex, "枚举缓存文件失败")
        End Try
        For Each FilePath As String In Files
            Try
                Dim Info As New FileInfo(FilePath)
                '保留最近仍在使用的缓存
                If (Now - Info.LastWriteTimeUtc).TotalHours < 24 Then Continue For
                Dim Length As Long = Info.Length
                Info.Delete()
                Count += 1
                Freed += Length
            Catch
                '被占用或无权限的文件直接跳过
            End Try
        Next
        '删除清理后变空的子文件夹，保留缓存根目录
        Try
            For Each Folder As String In Directory.EnumerateDirectories(Root, "*", SearchOption.AllDirectories).OrderByDescending(Function(f) f.Length).ToList()
                Try
                    If Not Directory.EnumerateFileSystemEntries(Folder).Any() Then Directory.Delete(Folder)
                Catch
                End Try
            Next
        Catch ex As Exception
            Logger.Warn(ex, "清理缓存空文件夹失败")
        End Try
        RunInUi(Sub() Hint($"缓存清理完成：删除了 {Count} 个文件，释放约 {FormatSize(Freed)}", HintType.Green))
    End Sub

#End Region

#Region "自定义下载"

    ''' <summary>
    ''' 通过下载引擎下载任意文件。
    ''' </summary>
    ''' <param name="Url">下载链接，仅支持 http 与 https。</param>
    ''' <param name="FileName">保存的文件名。</param>
    ''' <param name="Folder">保存文件夹；留空时保存到 PCL\Downloads，相对路径会相对于 PCL\Downloads。</param>
    Public Shared Sub StartCustomDownload(Url As String, FileName As String, Optional Folder As String = Nothing)
        If String.IsNullOrWhiteSpace(Url) Then
            Hint("下载链接不能为空！", HintType.Red)
            Return
        End If
        Url = Url.Trim()
        If Not (Url.StartsWithF("http://", True) OrElse Url.StartsWithF("https://", True)) Then
            Hint("仅支持 http 或 https 链接！", HintType.Red)
            Return
        End If
        '确定保存位置
        Dim BaseFolder As String = Paths.Base & "PCL\Downloads\"
        Dim TargetFolder As String
        If String.IsNullOrWhiteSpace(Folder) Then
            TargetFolder = BaseFolder
        ElseIf Path.IsPathRooted(Folder) Then
            TargetFolder = Folder
        Else
            TargetFolder = Path.Combine(BaseFolder, Folder)
        End If
        TargetFolder = PathUtils.AddSlashSuffix(TargetFolder)
        '整理文件名
        FileName = If(String.IsNullOrWhiteSpace(FileName), PathUtils.GetLastPart(Url).Split("?"c)(0), FileName.Trim())
        For Each Invalid As Char In Path.GetInvalidFileNameChars()
            FileName = FileName.Replace(Invalid, "_"c)
        Next
        If String.IsNullOrWhiteSpace(FileName) Then FileName = "unknown"
        Dim LocalPath As String = TargetFolder & FileName
        Try
            DirectoryUtils.Create(TargetFolder)
        Catch ex As Exception
            Logger.Warn(ex, $"创建自定义下载文件夹失败：{TargetFolder}")
            Hint("无法创建下载文件夹：" & ex.Message, HintType.Red)
            Return
        End Try
        Try
            Dim Loaders As New List(Of LoaderBase) From {
                New LoaderDownload($"自定义下载 {FileName}", New List(Of NetFile) From {
                    New NetFile({Url}, LocalPath, Nothing, SimulateBrowserHeaders:=True)
                })
            }
            Dim Combo As New LoaderCombo(Of String)($"自定义下载 {FileName}", Loaders) With {.OnStateChanged = AddressOf LoaderStateChangedHintOnly}
            Combo.Start(FileName)
            LoaderTaskbarAdd(Combo)
            FrmMain.BtnExtraDownload.ShowRefresh()
            FrmMain.BtnExtraDownload.Ribble()
            Hint($"已开始下载：{FileName}", HintType.Blue)
        Catch ex As Exception
            Logger.Error(ex, "开始自定义下载失败")
            Hint("开始下载失败：" & ex.Message, HintType.Red)
        End Try
    End Sub

#End Region

    Private Shared Function FormatSize(Bytes As Long) As String
        If Bytes >= 1024L * 1024 * 1024 Then Return (Bytes / 1024.0 / 1024 / 1024).ToString("0.##") & " GB"
        If Bytes >= 1024L * 1024 Then Return (Bytes / 1024.0 / 1024).ToString("0.0") & " MB"
        If Bytes >= 1024 Then Return (Bytes / 1024.0).ToString("0.0") & " KB"
        Return Bytes & " B"
    End Function

#Region "页面按钮"

    Private Sub BtnJrrp_Click(sender As Object, e As MouseButtonEventArgs) Handles BtnJrrp.Click
        Jrrp()
    End Sub

    Private Sub BtnMemory_Click(sender As Object, e As MouseButtonEventArgs) Handles BtnMemory.Click
        RunInNewThread(Sub() MemoryOptimize(True), "MemoryOptimize", ThreadPriority.BelowNormal)
    End Sub

    Private Sub BtnClean_Click(sender As Object, e As MouseButtonEventArgs) Handles BtnClean.Click
        RunInNewThread(Sub() RubbishClear(), "RubbishClear", ThreadPriority.BelowNormal)
    End Sub

    Private Sub BtnDownload_Click(sender As Object, e As MouseButtonEventArgs) Handles BtnDownload.Click
        Dim Url As String = TextUrl.Text.Trim()
        If Not (Url.StartsWithF("http://", True) OrElse Url.StartsWithF("https://", True)) Then
            Hint("请输入有效的下载链接（以 http:// 或 https:// 开头）", HintType.Red)
            Return
        End If
        Dim Name As String = TextFileName.Text.Trim()
        If Name = "" Then
            Name = PathUtils.GetLastPart(Url).Split("?"c)(0)
            If Name = "" Then Name = "download"
        End If
        StartCustomDownload(Url, Name)
        TextUrl.Text = ""
        TextFileName.Text = ""
    End Sub

#End Region

End Class
