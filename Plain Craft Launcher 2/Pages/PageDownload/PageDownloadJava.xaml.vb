Public Class PageDownloadJava

    Private Loader As LoaderTask(Of JavaSearchFilter, JavaSearchResult) = Nothing
    Private IsLoaderInitialized As Boolean = False
    Private LastVersionSignature As String = ""

#Region "加载"

    Private Sub PageDownloadJava_Loaded(sender As Object, e As EventArgs) Handles Me.Loaded
        If IsLoaderInitialized Then Return
        IsLoaderInitialized = True
        Loader = New LoaderTask(Of JavaSearchFilter, JavaSearchResult)("获取 Java 列表", AddressOf LoadJavaList, AddressOf GetFilter)
        PageLoaderInit(Load, PanLoad, PanContent, PanAlways, Loader, AddressOf Load_OnFinish, AddressOf GetFilter)
        RefreshFilters()
    End Sub

    Private Sub LoadJavaList(Task As LoaderTask(Of JavaSearchFilter, JavaSearchResult))
        Task.Output = LoadJavaPackages(Task.Input, Task.CreateCancellationToken())
    End Sub

    Private Function GetFilter() As JavaSearchFilter
        Return New JavaSearchFilter With {
            .Major = GetSelectedMajor(),
            .Arch = GetSelectedTag(FilterArch, "all"),
            .Vendor = GetSelectedTag(FilterVendor, "all")
        }
    End Function

    Private Function GetSelectedMajor() As Integer
        Dim Item = FilterVersion.Options.FirstOrDefault(Function(o) o.IsChecked)
        If Item Is Nothing OrElse Item.Tag Is Nothing Then Return 0
        Return Val(Item.Tag.ToString())
    End Function

    Private Function GetSelectedTag(Group As ResourceFilter, DefaultValue As String) As String
        Dim Item = Group.Options.FirstOrDefault(Function(o) o.IsChecked)
        If Item Is Nothing OrElse Item.Tag Is Nothing Then Return DefaultValue
        Return CStr(Item.Tag)
    End Function

    Private Sub Load_OnFinish(RealLoader As LoaderTask(Of JavaSearchFilter, JavaSearchResult))
        Try
            Dim Result = RealLoader.Output
            If Result Is Nothing Then Return
            UpdateVersionFilter(Result.Versions, RealLoader.Input.Major)
            RefreshFilters()
            PanProjects.Children.Clear()
            For Each Pkg In Result.Packages
                PanProjects.Children.Add(CreateJavaItem(Pkg))
            Next
            Dim HasResults As Boolean = Result.Packages.Any()
            PanResults.Visibility = HasResults.ToVisibility()
            LabCount.Text = $"共找到 {Result.Packages.Count} 个 Java 发行包"
            CardEmpty.Visibility = (Not HasResults).ToVisibility()
            If Not HasResults Then
                LoadEmpty.TextError = "没有找到符合条件的 Java，请尝试调整筛选条件"
                LoadEmpty.State.LoadingState = MyLoading.MyLoadingState.Error
            End If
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
    ''' 根据实际可用的 Java 版本刷新版本筛选项。
    ''' </summary>
    Private Sub UpdateVersionFilter(Versions As List(Of JavaVersionInfo), SelectedMajor As Integer)
        If Versions Is Nothing OrElse Not Versions.Any() Then Return
        Dim Signature As String = String.Join(",", Versions.Select(Function(v) v.Major & v.Channel))
        If Signature = LastVersionSignature Then Return
        LastVersionSignature = Signature
        FilterVersion.Options.Clear()
        For Each Info In Versions.OrderBy(Function(v) v.Major)
            FilterVersion.Options.Add(New MyMenuItem With {
                .Header = $"Java {Info.Major} ({Info.Channel})",
                .Tag = Info.Major.ToString(),
                .Padding = New Thickness(15, 0, 11, 0)
            })
        Next
        If SelectedMajor > 0 Then
            For Each Item In FilterVersion.Options
                If Val(CStr(Item.Tag)) = SelectedMajor Then
                    Item.IsChecked = True
                    Exit For
                End If
            Next
        End If
    End Sub

    Private Sub RefreshFilters()
        FilterVersion.Refresh()
        FilterArch.Refresh()
        FilterVendor.Refresh()
    End Sub

#End Region

#Region "列表项与下载"

    Private Function CreateJavaItem(Pkg As JavaPackageInfo) As MyJavaItem
        Dim Item As New MyJavaItem
        Item.SetPackage(Pkg)
        AddHandler Item.DownloadRequested, Sub(sender As Object, e As EventArgs) DownloadJavaPackage(Pkg)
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

#Region "筛选"

    Private Sub StartNewSearch()
        If Not IsLoaderInitialized Then Return
        Loader.Start(GetFilter(), IsForceRestart:=True)
    End Sub

    Private Sub ClearFilter(Group As ResourceFilter) Handles FilterVersion.ClearRequested, FilterArch.ClearRequested, FilterVendor.ClearRequested
        Group.ClearSelection()
        Group.Refresh()
        StartNewSearch()
    End Sub

    Private Sub OpenFilter(Group As ResourceFilter) Handles FilterVersion.Click, FilterArch.Click, FilterVendor.Click
        PanFilterMenu.Width = If(Group Is FilterVendor, 218, If(Group Is FilterVersion, 152, 148))
        PanOptions.DataContext = Group
        ScrollFilter.ScrollToTop()
        '扣除阴影留白，使菜单左边缘与按钮对齐，顶部距按钮底部 5
        Dim Shadow = PanFilterMenu.Margin
        Dim Pos = Group.TranslatePoint(New Point(-Shadow.Left, Group.ActualHeight + 5 - Shadow.Top), PanAlways)
        PopupFilter.PlacementRectangle = New Rect(Pos.X, Pos.Y, PanFilterMenu.Width + Shadow.Left + Shadow.Right, 0)
        PopupFilter.Open(Group.PanBack)
        Group.SetMenuOpen(True)
    End Sub

    Private Sub OptionClick(sender As Object, e As RoutedEventArgs)
        Dim Clicked = TryCast(e.OriginalSource, MyMenuItem)
        If Clicked Is Nothing Then Clicked = TryCast(e.Source, MyMenuItem)
        If Clicked Is Nothing Then Return
        Dim Group = TryCast(PanOptions.DataContext, ResourceFilter)
        If Group Is Nothing Then Return
        If Clicked.IsChecked Then
            For Each Item In Group.Options
                If Item IsNot Clicked Then Item.IsChecked = False
            Next
        End If
        Group.Refresh()
        PopupFilter.IsOpen = False
        StartNewSearch()
    End Sub

    Private Sub FilterClosing() Handles PanFilterMenu.Closing
        Dim Group = TryCast(PanOptions.DataContext, ResourceFilter)
        If Group IsNot Nothing Then Group.SetMenuOpen(False)
    End Sub

    Private Sub FilterOpened() Handles PopupFilter.Opened
        PanFilterMenu.Focus()
    End Sub

#End Region

End Class
