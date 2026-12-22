Public Class PageDownloadJava

    Private Loader As LoaderTask(Of JavaSearchFilter, JavaSearchResult) = Nothing
    Private IsLoaderInitialized As Boolean = False
    Private SuppressSearch As Boolean = False
    Private LastVersionSignature As String = ""

#Region "加载"

    Private Sub PageDownloadJava_Loaded(sender As Object, e As EventArgs) Handles Me.Loaded
        If IsLoaderInitialized Then Return
        IsLoaderInitialized = True
        Loader = New LoaderTask(Of JavaSearchFilter, JavaSearchResult)("获取 Java 列表", AddressOf LoadJavaList, AddressOf GetFilter)
        PageLoaderInit(Load, PanLoad, PanContent, PanAlways, Loader, AddressOf Load_OnFinish, AddressOf GetFilter)
    End Sub

    Private Sub LoadJavaList(Task As LoaderTask(Of JavaSearchFilter, JavaSearchResult))
        Task.Output = LoadJavaPackages(Task.Input, Task.CreateCancellationToken())
    End Sub

    Private Function GetFilter() As JavaSearchFilter
        Dim ArchItem = TryCast(ComboSearchArch.SelectedItem, MyComboBoxItem)
        Dim VendorItem = TryCast(ComboSearchVendor.SelectedItem, MyComboBoxItem)
        Return New JavaSearchFilter With {
            .SearchText = If(TextSearchName.Text, ""),
            .Major = GetSelectedMajor(),
            .Arch = If(ArchItem Is Nothing OrElse ArchItem.Tag Is Nothing, "all", ArchItem.Tag.ToString()),
            .Vendor = If(VendorItem Is Nothing OrElse VendorItem.Tag Is Nothing, "all", VendorItem.Tag.ToString())
        }
    End Function

    Private Function GetSelectedMajor() As Integer
        Dim Item = TryCast(ComboSearchVersion.SelectedItem, MyComboBoxItem)
        If Item Is Nothing OrElse Item.Tag Is Nothing Then Return 0
        Return Val(Item.Tag.ToString())
    End Function

    Private Sub Load_OnFinish(RealLoader As LoaderTask(Of JavaSearchFilter, JavaSearchResult))
        Try
            Dim Result = RealLoader.Output
            If Result Is Nothing Then Return
            UpdateVersionCombo(Result.Versions, RealLoader.Input.Major)
            PanResults.Children.Clear()
            For Each Pkg In Result.Packages
                PanResults.Children.Add(CreateJavaListItem(Pkg))
            Next
            LabCount.Text = $"共找到 {Result.Packages.Count} 个 Java 发行包"
            CardResult.Visibility = If(Result.Packages.Any(), Visibility.Visible, Visibility.Collapsed)
            CardEmpty.Visibility = If(Result.Packages.Any(), Visibility.Collapsed, Visibility.Visible)
            If Result.Errors.Any() Then
                HintError.Visibility = Visibility.Visible
                HintError.Text = "以下下载源获取失败，结果可能不全：" & String.Join("、", Result.Errors)
            Else
                HintError.Visibility = Visibility.Collapsed
            End If
            PanBack.ScrollToHome()
        Catch ex As Exception
            Logger.Error(ex, "显示 Java 列表失败")
        End Try
    End Sub

    ''' <summary>
    ''' 根据实际可用的 Java 版本刷新版本筛选下拉框。
    ''' </summary>
    Private Sub UpdateVersionCombo(Versions As List(Of JavaVersionInfo), SelectedMajor As Integer)
        If Versions Is Nothing OrElse Not Versions.Any() Then Return
        Dim Signature As String = String.Join(",", Versions.Select(Function(v) v.Major & v.Channel))
        If Signature = LastVersionSignature Then Return
        LastVersionSignature = Signature
        SuppressSearch = True
        Try
            ComboSearchVersion.Items.Clear()
            ComboSearchVersion.Items.Add(New MyComboBoxItem With {.Content = "全部版本", .Tag = "0"})
            For Each Info In Versions.OrderBy(Function(v) v.Major)
                ComboSearchVersion.Items.Add(New MyComboBoxItem With {.Content = $"Java {Info.Major} ({Info.Channel})", .Tag = Info.Major.ToString()})
            Next
            Dim TargetItem As MyComboBoxItem = CType(ComboSearchVersion.Items(0), MyComboBoxItem)
            If SelectedMajor > 0 Then
                For Each Item In ComboSearchVersion.Items
                    Dim ComboItem = CType(Item, MyComboBoxItem)
                    If Val(ComboItem.Tag.ToString()) = SelectedMajor Then
                        TargetItem = ComboItem
                        Exit For
                    End If
                Next
            End If
            ComboSearchVersion.SelectedItem = TargetItem
        Finally
            SuppressSearch = False
        End Try
    End Sub

#End Region

#Region "列表项与下载"

    Private Shared Function FormatFileSize(Size As Long) As String
        If Size >= 1024L * 1024 * 1024 Then
            Return (Size / 1024.0 / 1024 / 1024).ToString("0.##") & " GB"
        End If
        Return (Size / 1024.0 / 1024).ToString("0.0") & " MB"
    End Function

    Private Function CreateJavaListItem(Pkg As JavaPackageInfo) As MyListItem
        Dim ArchDesc As String = If(Pkg.Arch = "ARM64", "ARM64（原生）", "x64（模拟运行）")
        Dim ChannelDesc As String = If(String.IsNullOrEmpty(Pkg.Channel), "", $" · {Pkg.Channel}")
        Dim InfoParts As New List(Of String)
        If Not String.IsNullOrEmpty(Pkg.VersionName) Then InfoParts.Add($"版本 {Pkg.VersionName}")
        If Not String.IsNullOrEmpty(Pkg.ReleaseDate) Then InfoParts.Add($"发布于 {Pkg.ReleaseDate}")
        InfoParts.Add(If(Pkg.Size > 0, $"大小 {FormatFileSize(Pkg.Size)}", "大小未知"))
        InfoParts.Add(Pkg.FileName)
        Dim Item As New MyListItem With {
            .Title = $"{Pkg.VendorName} · Java {Pkg.Major}{ChannelDesc} · {ArchDesc}",
            .Info = String.Join("　", InfoParts),
            .Height = 48,
            .IsScaleAnimationEnabled = True,
            .Type = MyListItem.CheckType.Clickable,
            .Tag = Pkg
        }
        Dim SaveButton As New MyIconButton With {
            .Logo = Logo.IconButtonSave,
            .ToolTip = "下载并安装此 Java",
            .Height = 25,
            .Width = 25
        }
        AddHandler SaveButton.Click, Sub(sender As Object, e As EventArgs) DownloadJavaPackage(Pkg)
        Item.Buttons = New List(Of MyIconButton) From {SaveButton}
        AddHandler Item.Click, Sub(sender As Object, e As MouseButtonEventArgs) DownloadJavaPackage(Pkg)
        Return Item
    End Function

    Private Sub DownloadJavaPackage(Pkg As JavaPackageInfo)
        Try
            Dim TaskName As String = $"Java {Pkg.Major} {Pkg.Arch}（{Pkg.VendorName}）安装"
            For Each Ongoing In LoaderTaskbar.ToList()
                If Ongoing.Name = TaskName Then
                    Hint("该 Java 正在下载中！", HintType.Red)
                    Return
                End If
            Next

            Dim FolderName As String = GetJavaInstallFolderName(Pkg)
            Dim BaseDir As String = $"{Paths.AppData}.minecraft\runtime\{FolderName}\"
            Dim ZipPath As String = PathTemp & FolderName & ".zip"
            Dim Checker As New FileChecker With {.MinSize = 1024}
            If Pkg.Size > 0 Then Checker.ActualSize = Pkg.Size
            If Not String.IsNullOrEmpty(Pkg.Hash) Then Checker.Hash = Pkg.Hash

            Dim Loaders As New List(Of LoaderBase)
            Loaders.Add(New LoaderDownload("下载 Java 压缩包", New List(Of NetFile) From {
                New NetFile({Pkg.Url}, ZipPath, Checker, SimulateBrowserHeaders:=True)
            }) With {.ProgressWeight = 15})
            Loaders.Add(New LoaderTask(Of JavaPackageInfo, Java)("安装 Java", Sub(Task As LoaderTask(Of JavaPackageInfo, Java))
                Task.Output = InstallJavaPackage(Task.Input, BaseDir, ZipPath, Task.CreateCancellationToken(), Task.CreateSyncProgressProvider(0.2, 1))
            End Sub) With {.ProgressWeight = 5})

            Dim ComboLoader As New LoaderCombo(Of JavaPackageInfo)(TaskName, Loaders) With {.OnStateChanged = AddressOf LoaderStateChangedHintOnly}
            AddHandler ComboLoader.OnStateChangedUi,
            Sub(L As LoaderBase, NewState As LoadState, OldState As LoadState)
                If NewState = LoadState.Finished OrElse NewState = LoadState.Failed OrElse NewState = LoadState.Canceled Then
                    Try
                        If FileUtils.Exists(ZipPath) Then FileUtils.Delete(ZipPath)
                    Catch ex As Exception
                        Logger.Warn(ex, $"清理 Java 压缩包失败：{ZipPath}")
                    End Try
                End If
            End Sub
            ComboLoader.Start(Pkg)
            LoaderTaskbarAdd(ComboLoader)
            FrmMain.BtnExtraDownload.ShowRefresh()
            FrmMain.BtnExtraDownload.Ribble()
            Hint($"已开始下载 {Pkg.VendorName} Java {Pkg.Major}（{Pkg.Arch}）", HintType.Blue)
        Catch ex As Exception
            Logger.Error(ex, "开始 Java 下载失败")
            Hint("开始下载 Java 失败：" & ex.Message, HintType.Red)
        End Try
    End Sub

#End Region

#Region "搜索与筛选"

    Private Sub StartNewSearch()
        If Not IsLoaderInitialized Then Return
        Loader.Start(GetFilter(), IsForceRestart:=True)
    End Sub

    Private Sub BtnSearchRun_Click(sender As Object, e As RoutedEventArgs) Handles BtnSearchRun.Click
        StartNewSearch()
    End Sub

    Private Sub TextSearchName_KeyDown(sender As Object, e As KeyEventArgs) Handles TextSearchName.KeyDown
        If e.Key <> Key.Enter Then Return
        e.Handled = True
        StartNewSearch()
    End Sub

    Private Sub BtnSearchReset_Click(sender As Object, e As RoutedEventArgs) Handles BtnSearchReset.Click
        SuppressSearch = True
        Try
            TextSearchName.Text = ""
            ComboSearchVersion.SelectedIndex = 0
            ComboSearchArch.SelectedIndex = 0
            ComboSearchVendor.SelectedIndex = 0
        Finally
            SuppressSearch = False
        End Try
        StartNewSearch()
    End Sub

    Private Sub SearchOption_Changed(sender As Object, e As SelectionChangedEventArgs) Handles ComboSearchVersion.SelectionChanged, ComboSearchArch.SelectionChanged, ComboSearchVendor.SelectionChanged
        If Not IsLoaderInitialized OrElse SuppressSearch Then Return
        StartNewSearch()
    End Sub

#End Region

End Class
