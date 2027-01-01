Public Class MyJavaItem

    Public Uuid As Integer = GetUuid()

    ''' <summary>
    ''' 点击条目或右侧下载按钮时触发。
    ''' </summary>
    Public Event DownloadRequested(sender As Object, e As EventArgs)

    Private IsInfoHoverHooked As Boolean = False
    Private Sub MyJavaItem_Loaded() Handles Me.Loaded
        LogoOutline.BorderThickness = New Thickness(1 / VisualTreeHelper.GetDpi(Me).DpiScaleX)
        If Not IsInfoHoverHooked Then
            IsInfoHoverHooked = True
            AddHandler LabInfo.MouseEnter, Sub() LabInfo.ToolTip = If(IsTextTrimmed(LabInfo), LabInfo.Text, Nothing)
        End If
    End Sub
    Protected Overrides Sub OnDpiChanged(oldDpi As DpiScale, newDpi As DpiScale)
        MyBase.OnDpiChanged(oldDpi, newDpi)
        LogoOutline.BorderThickness = New Thickness(1 / newDpi.DpiScaleX)
    End Sub

    Public Sub SetPackage(Pkg As JavaPackageInfo)
        Dim ChannelDesc As String = If(String.IsNullOrEmpty(Pkg.Channel), "", $" · {Pkg.Channel}")
        LabTitle.Inlines.Clear()
        LabTitle.Inlines.Add(New Run(Pkg.VendorName))
        LabTitle.Inlines.Add(New Run($" | Java {Pkg.Major}{ChannelDesc}") With {.FontSize = 12, .Foreground = New MyColor("#88909090")})
        LabInfo.Text = If(String.IsNullOrEmpty(Pkg.VersionName), Pkg.FileName, $"版本 {Pkg.VersionName}　{Pkg.FileName}")
        LabVersion.Text = If(Pkg.Arch = "ARM64", "ARM64（原生）", "x64（模拟运行）")
        LabDownload.Text = If(Pkg.Size > 0, FormatFileSize(Pkg.Size), "未知")
        LabTime.Text = If(String.IsNullOrEmpty(Pkg.ReleaseDate), "未知", Pkg.ReleaseDate)
        LabTags.Text = If(String.IsNullOrEmpty(Pkg.Channel), "未知", Pkg.Channel)
        PathLogo.Source = GetJavaVendorLogo(Pkg.Vendor)
        PathLogo.FallbackSource = GetJavaVendorLogoFallback(Pkg.Vendor)
        AddHandler BtnAction.Click, Sub() RaiseEvent DownloadRequested(Me, EventArgs.Empty)
    End Sub

    Private Shared Function FormatFileSize(Size As Long) As String
        If Size >= 1024L * 1024 * 1024 Then Return (Size / 1024.0 / 1024 / 1024).ToString("0.##") & " GB"
        Return (Size / 1024.0 / 1024).ToString("0.0") & " MB"
    End Function

#Region "点击"

    '触发点击事件
    Private Sub Button_MouseUp(sender As Object, e As MouseButtonEventArgs) Handles Me.PreviewMouseLeftButtonUp
        If IsMouseDown AndAlso Not PanAction.IsMouseOver Then
            RaiseEvent DownloadRequested(Me, EventArgs.Empty)
        End If
    End Sub

    '鼠标点击判定
    Private IsMouseDown As Boolean = False
    Private Sub Button_MouseDown(sender As Object, e As MouseButtonEventArgs) Handles Me.PreviewMouseLeftButtonDown
        If IsMouseOver AndAlso Not PanAction.IsMouseOver Then IsMouseDown = True
    End Sub
    Private Sub Button_MouseLeave(sender As Object, e As Object) Handles Me.MouseLeave, Me.PreviewMouseLeftButtonUp
        IsMouseDown = False
    End Sub

#End Region

#Region "后加载指向背景"

    Private _RectBack As Border = Nothing
    Public ReadOnly Property RectBack As Border
        Get
            If _RectBack Is Nothing Then
                Dim Rect As New Border With {
                    .Name = "RectBack",
                    .CornerRadius = New CornerRadius(6),
                    .RenderTransform = New ScaleTransform(0.8, 0.8),
                    .RenderTransformOrigin = New Point(0.5, 0.5),
                    .BorderThickness = New Thickness(1 / VisualTreeHelper.GetDpi(Me).DpiScaleX),
                    .SnapsToDevicePixels = True,
                    .IsHitTestVisible = False,
                    .Opacity = 0
                }
                Rect.SetResourceReference(Border.BackgroundProperty, "ColorBrush7")
                Rect.SetResourceReference(Border.BorderBrushProperty, "ColorBrush6")
                SetColumnSpan(Rect, 999)
                SetRowSpan(Rect, 999)
                Children.Insert(0, Rect)
                _RectBack = Rect
            End If
            Return _RectBack
        End Get
    End Property

#End Region

    Private StateLast As String
    Public Sub RefreshColor(sender As Object, e As EventArgs) Handles Me.MouseEnter, Me.MouseLeave, Me.MouseLeftButtonDown, Me.MouseLeftButtonUp
        '判断当前颜色
        Dim StateNew As String, Time As Integer
        If IsMouseOver Then
            If IsMouseDown Then
                StateNew = "MouseDown"
                Time = 120
            Else
                StateNew = "MouseOver"
                Time = 120
            End If
        Else
            StateNew = "Idle"
            Time = 180
        End If
        If StateLast = StateNew Then Return
        StateLast = StateNew
        '触发颜色动画
        If IsLoaded AndAlso AniControlEnabled = 0 Then '防止默认属性变更触发动画
            Dim Ani As New List(Of AniData)
            If IsMouseOver Then
                Ani.AddRange({
                    AaColor(RectBack, Border.BackgroundProperty, If(IsMouseDown, "ColorBrush6", "ColorBrushBg1"), Time),
                    AaOpacity(RectBack, 1 - RectBack.Opacity, Time,, New AniEaseOutFluent)
                })
                If IsMouseDown Then
                    Ani.Add(AaScaleTransform(RectBack, 0.996 - CType(RectBack.RenderTransform, ScaleTransform).ScaleX, Time * 1.2,, New AniEaseOutFluent))
                Else
                    Ani.Add(AaScaleTransform(RectBack, 1 - CType(RectBack.RenderTransform, ScaleTransform).ScaleX, Time * 1.2,, New AniEaseOutFluent))
                End If
            Else
                Ani.AddRange({
                    AaOpacity(RectBack, -RectBack.Opacity, Time),
                    AaColor(RectBack, Border.BackgroundProperty, If(IsMouseDown, "ColorBrush6", "ColorBrush7"), Time),
                    AaScaleTransform(RectBack, 0.996 - CType(RectBack.RenderTransform, ScaleTransform).ScaleX, Time,, New AniEaseOutFluent),
                    AaScaleTransform(RectBack, -0.196, 1,,, True)
                })
            End If
            AniStart(Ani, "MyJavaItem Color " & Uuid)
        Else
            '无动画
            AniStop("MyJavaItem Color " & Uuid)
            If _RectBack IsNot Nothing Then RectBack.Opacity = 0
        End If
    End Sub

End Class
