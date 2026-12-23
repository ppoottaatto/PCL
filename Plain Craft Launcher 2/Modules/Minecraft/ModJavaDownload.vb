Imports System.Net

''' <summary>
''' Java 下载页的数据获取与安装逻辑。
''' </summary>
Public Module ModJavaDownload

#Region "数据类型"

    ''' <summary>
    ''' 表示一个可下载的 Java 发行包。
    ''' </summary>
    Public Class JavaPackageInfo
        Public Property Vendor As String = ""
        Public Property VendorName As String = ""
        Public Property Major As Integer
        Public Property VersionName As String = ""
        ''' <summary>ARM64 或 x64。</summary>
        Public Property Arch As String = "x64"
        ''' <summary>LTS、STS 或 EA。</summary>
        Public Property Channel As String = ""
        Public Property ReleaseDate As String = ""
        Public Property FileName As String = ""
        ''' <summary>文件大小，未知时为 -1。</summary>
        Public Property Size As Long = -1
        Public Property Url As String = ""
        ''' <summary>SHA-1 或 SHA-256 校验值，未知时为空。</summary>
        Public Property Hash As String = ""
    End Class

    ''' <summary>
    ''' 表示一个 Java 主版本及其支持通道。
    ''' </summary>
    Public Class JavaVersionInfo
        Public Property Major As Integer
        ''' <summary>LTS、STS 或 EA。</summary>
        Public Property Channel As String = "LTS"
    End Class

    Public Class JavaSearchFilter
        ''' <summary>0 表示全部版本。</summary>
        Public Property Major As Integer = 0
        ''' <summary>all、ARM64 或 x64。</summary>
        Public Property Arch As String = "all"
        ''' <summary>all 或具体下载源 ID。</summary>
        Public Property Vendor As String = "all"
    End Class

    Public Class JavaSearchResult
        Public Property Versions As New List(Of JavaVersionInfo)
        Public Property Packages As New List(Of JavaPackageInfo)
        Public Property Errors As New List(Of String)
    End Class

    Private Structure JavaVersionKey
        Public Parts As Integer()
        Public Build As Integer
    End Structure

#End Region

#Region "版本列表"

    ''' <summary>
    ''' 在没有网络时使用的 Java 版本列表。
    ''' </summary>
    Public Function GetFallbackJavaVersions() As List(Of JavaVersionInfo)
        Return New List(Of JavaVersionInfo) From {
            New JavaVersionInfo With {.Major = 8, .Channel = "LTS"},
            New JavaVersionInfo With {.Major = 11, .Channel = "LTS"},
            New JavaVersionInfo With {.Major = 17, .Channel = "LTS"},
            New JavaVersionInfo With {.Major = 21, .Channel = "LTS"},
            New JavaVersionInfo With {.Major = 25, .Channel = "LTS"},
            New JavaVersionInfo With {.Major = 27, .Channel = "STS"},
            New JavaVersionInfo With {.Major = 28, .Channel = "EA"}
        }
    End Function

    ''' <summary>
    ''' 从 Adoptium 的公开信息中获取当前所有 LTS、仍受支持的 STS 以及最新的 EA 版本。
    ''' </summary>
    Public Function FetchJavaVersions() As List(Of JavaVersionInfo)
        Try
            Dim Raw As String = NetRequestByClient("https://api.adoptium.net/v3/info/available_releases",
                RequireJson:=True, Timeout:=12000, SimulateBrowserHeaders:=True, MakeLog:=False)
            Dim Json = Raw.DeserializeJson(Of JObject)()
            Dim LtsList As New List(Of Integer)
            Dim LtsToken = Json("available_lts_releases")
            If LtsToken IsNot Nothing AndAlso LtsToken.Type = JTokenType.Array Then
                LtsList = LtsToken.ToObject(Of List(Of Integer))()
            End If
            If LtsList Is Nothing OrElse Not LtsList.Any() Then Return GetFallbackJavaVersions()

            Dim RecentRelease As Integer = 0
            Dim ReleaseToken = Json("most_recent_feature_release")
            If ReleaseToken IsNot Nothing AndAlso ReleaseToken.Type <> JTokenType.Null Then RecentRelease = ReleaseToken.ToObject(Of Integer)()
            Dim RecentVersion As Integer = 0
            Dim VersionToken = Json("most_recent_feature_version")
            If VersionToken IsNot Nothing AndAlso VersionToken.Type <> JTokenType.Null Then RecentVersion = VersionToken.ToObject(Of Integer)()

            Dim Result As New List(Of JavaVersionInfo)
            For Each Major In LtsList
                Result.Add(New JavaVersionInfo With {.Major = Major, .Channel = "LTS"})
            Next
            If RecentRelease > 0 AndAlso Not LtsList.Contains(RecentRelease) Then
                Result.Add(New JavaVersionInfo With {.Major = RecentRelease, .Channel = "STS"})
            End If
            If RecentVersion > RecentRelease AndAlso Not LtsList.Contains(RecentVersion) Then
                Result.Add(New JavaVersionInfo With {.Major = RecentVersion, .Channel = "EA"})
            End If
            If Not Result.Any() Then Return GetFallbackJavaVersions()
            Return Result.OrderBy(Function(v) v.Major).ToList()
        Catch ex As Exception
            ex.ThrowIfCanceled()
            Logger.Warn(ex, "获取 Java 版本列表失败，已使用内置版本列表")
            Return GetFallbackJavaVersions()
        End Try
    End Function

#End Region

#Region "列表获取"

    ''' <summary>
    ''' 按筛选条件获取所有下载源的 Java 发行包。
    ''' </summary>
    Public Function LoadJavaPackages(Filter As JavaSearchFilter, Token As CancellationToken) As JavaSearchResult
        Dim Result As New JavaSearchResult
        Dim Versions = FetchJavaVersions()
        Token.ThrowIfCancellationRequested()

        Dim TargetVersions As List(Of JavaVersionInfo)
        If Filter.Major > 0 Then
            TargetVersions = Versions.Where(Function(v) v.Major = Filter.Major).ToList()
            If Not TargetVersions.Any() Then
                TargetVersions.Add(New JavaVersionInfo With {.Major = Filter.Major, .Channel = If(Filter.Major >= 28, "EA", "LTS")})
            End If
        Else
            TargetVersions = Versions
        End If
        Result.Versions = Versions

        Dim Bag As New ConcurrentBag(Of JavaPackageInfo)
        Dim Errors As New ConcurrentDictionary(Of String, String)

        ' 固定地址的下载源不需要查询接口
        AddStaticPackages(TargetVersions, Filter.Arch, Filter.Vendor, Bag)

        ' 并行获取：打开页面时现场下载下载源图标（仅缺失或无效时）
        Dim Tasks As New List(Of System.Threading.Tasks.Task)
        Tasks.Add(System.Threading.Tasks.Task.Run(Sub() EnsureJavaVendorLogos(Token)))

        ' 需要查询接口的下载源并行获取
        For Each Info In TargetVersions
            Dim VersionInfo = Info
            If Filter.Vendor = "all" OrElse Filter.Vendor = "temurin" Then
                Tasks.Add(System.Threading.Tasks.Task.Run(Sub() FetchAdoptiumSafe(VersionInfo, Filter.Arch, Bag, Errors, Token)))
            End If
            If Filter.Vendor = "all" OrElse Filter.Vendor = "zulu" Then
                Tasks.Add(System.Threading.Tasks.Task.Run(Sub() FetchAzulSafe(VersionInfo, Filter.Arch, Bag, Errors, Token)))
            End If
            If Filter.Vendor = "all" OrElse Filter.Vendor = "liberica" Then
                Tasks.Add(System.Threading.Tasks.Task.Run(Sub() FetchLibericaSafe(VersionInfo, Filter.Arch, Bag, Errors, Token)))
            End If
        Next
        If Tasks.Any() Then
            Try
                System.Threading.Tasks.Task.WaitAll(Tasks.ToArray())
            Catch ex As AggregateException
                Logger.Warn(ex, "等待 Java 列表查询任务时出现异常")
            End Try
        End If
        Token.ThrowIfCancellationRequested()

        Result.Errors = Errors.Values.OrderBy(Function(s) s).ToList()
        Result.Packages = Bag.ToList().OrderByDescending(Function(p) p.Major).ThenBy(Function(p) p.VendorName).ThenBy(Function(p) p.Arch).ToList()
        Return Result
    End Function

    Private Function IsNotFound(ex As Exception) As Boolean
        Return TypeOf ex Is HttpRequestCodeException AndAlso CType(ex, HttpRequestCodeException).StatusCode = HttpStatusCode.NotFound
    End Function

    Private Sub RecordFetchError(Errors As ConcurrentDictionary(Of String, String), VendorName As String, ex As Exception)
        If ex Is Nothing OrElse ex.IsCanceled OrElse IsNotFound(ex) Then Return
        Errors.TryAdd(VendorName, $"{VendorName}（{ex.Message}）")
    End Sub

    Private Function JsonLong(Token As JToken, Optional DefaultValue As Long = -1) As Long
        If Token Is Nothing OrElse Token.Type = JTokenType.Null Then Return DefaultValue
        Dim Value As Long
        If Long.TryParse(Token.ToString(), Value) Then Return Value
        Return DefaultValue
    End Function

    Private Function JsonBool(Token As JToken) As Boolean
        If Token Is Nothing OrElse Token.Type = JTokenType.Null Then Return False
        If Token.Type = JTokenType.Boolean Then Return Token.Value(Of Boolean)()
        Dim Value As Boolean
        Boolean.TryParse(Token.ToString(), Value)
        Return Value
    End Function

    Private Function ParseJavaVersionKey(Text As String) As JavaVersionKey
        Dim Main As String = Text
        Dim Build As Integer = 0
        Dim PlusIndex As Integer = Text.IndexOf("+"c)
        If PlusIndex >= 0 Then
            Main = Text.Substring(0, PlusIndex)
            Integer.TryParse(Text.Substring(PlusIndex + 1), Build)
        End If
        Dim Segments = Main.Split({"."c, "u"c, "-"c}, StringSplitOptions.RemoveEmptyEntries)
        Dim Parts As New List(Of Integer)
        For Each Segment In Segments
            Dim Number As Integer
            If Integer.TryParse(Segment, Number) Then
                Parts.Add(Number)
            Else
                Parts.Add(0)
            End If
        Next
        Return New JavaVersionKey With {.Parts = Parts.ToArray(), .Build = Build}
    End Function

    Private Function CompareJavaVersionKey(A As JavaVersionKey, B As JavaVersionKey) As Integer
        Dim Length As Integer = Math.Max(A.Parts.Length, B.Parts.Length)
        For i = 0 To Length - 1
            Dim X As Integer = If(i < A.Parts.Length, A.Parts(i), 0)
            Dim Y As Integer = If(i < B.Parts.Length, B.Parts(i), 0)
            If X <> Y Then Return X.CompareTo(Y)
        Next
        Return A.Build.CompareTo(B.Build)
    End Function

#End Region

#Region "下载源图标"

    Private ReadOnly JavaVendorIds As String() = {"temurin", "zulu", "liberica", "corretto", "microsoft", "graalvm"}

    ''' <summary>
    ''' 获取下载源对应的官方厂商图标地址。
    ''' </summary>
    Private Function GetJavaVendorLogoUrl(Vendor As String) As String
        Select Case Vendor
            Case "temurin" 'Adoptium 官方组织头像（渐变 A）
                Return "https://avatars.githubusercontent.com/u/67165372?v=4&s=160"
            Case "zulu" 'Azul 官方组织头像（白底 azul 字标）
                Return "https://avatars.githubusercontent.com/u/7771895?v=4&s=160"
            Case "liberica" 'BellSoft 官网 Liberica 六边形图标
                Return "https://bell-sw.com/assets/images/favicon.png"
            Case "corretto" 'Amazon Corretto 官方组织头像（a + 微笑箭头）
                Return "https://avatars.githubusercontent.com/u/44104058?v=4&s=160"
            Case "microsoft" 'Microsoft 官方组织头像（四色方块）
                Return "https://avatars.githubusercontent.com/u/6154722?v=4&s=160"
            Case "graalvm" 'GraalVM 官方组织头像
                Return "https://avatars.githubusercontent.com/u/10176827?v=4&s=160"
            Case Else
                Return ""
        End Select
    End Function

    Private Function GetJavaVendorLogoCachePath(Vendor As String) As String
        If String.IsNullOrEmpty(Vendor) OrElse Array.IndexOf(JavaVendorIds, Vendor) < 0 Then Return ""
        Return PathTemp & "Cache\JavaVendors\" & Vendor & ".png"
    End Function

    ''' <summary>
    ''' 获取下载源图标的本地缓存路径；尚未下载或下载失败时回退为默认图标。
    ''' </summary>
    Public Function GetJavaVendorLogo(Vendor As String) As String
        Dim LogoPath As String = GetJavaVendorLogoCachePath(Vendor)
        If LogoPath <> "" AndAlso IsValidPngFile(LogoPath) Then Return LogoPath
        Return PathImage & "Icons/NoIcon.png"
    End Function

    ''' <summary>
    ''' 在打开下载界面时现场下载缺失的下载源图标到临时缓存目录，失败不影响列表显示。
    ''' </summary>
    Public Sub EnsureJavaVendorLogos(Optional Token As CancellationToken = Nothing)
        Try
            DirectoryUtils.Create(PathTemp & "Cache\JavaVendors\")
        Catch
            Return
        End Try
        Dim Tasks As New List(Of System.Threading.Tasks.Task)
        For Each Id In JavaVendorIds
            Dim Vendor As String = Id
            Dim LocalPath As String = GetJavaVendorLogoCachePath(Vendor)
            If IsValidPngFile(LocalPath) Then Continue For
            Tasks.Add(System.Threading.Tasks.Task.Run(Sub()
                Try
                    If Token.IsCancellationRequested Then Return
                    If FileUtils.Exists(LocalPath) Then FileUtils.Delete(LocalPath)
                    NetDownloadByLoader(GetJavaVendorLogoUrl(Vendor), LocalPath, SimulateBrowserHeaders:=True)
                    If Not IsValidPngFile(LocalPath) AndAlso FileUtils.Exists(LocalPath) Then FileUtils.Delete(LocalPath)
                Catch
                    Try
                        If FileUtils.Exists(LocalPath) Then FileUtils.Delete(LocalPath)
                    Catch
                    End Try
                    ' 图标下载失败不影响 Java 列表，列表项会回退为默认图标
                End Try
            End Sub))
        Next
        If Not Tasks.Any() Then Return
        Try
            System.Threading.Tasks.Task.WaitAll(Tasks.ToArray())
        Catch ex As AggregateException
            Logger.Warn(ex, "等待 Java 下载源图标下载任务时出现异常")
        End Try
    End Sub

    Private Function IsValidPngFile(Path As String) As Boolean
        Try
            If String.IsNullOrEmpty(Path) OrElse Not FileUtils.Exists(Path) Then Return False
            Using Reader As Stream = File.OpenRead(Path)
                If Reader.Length < 24 Then Return False
                Dim Header(7) As Byte
                If Reader.Read(Header, 0, 8) < 8 Then Return False
                Return Header(0) = &H89 AndAlso Header(1) = &H50 AndAlso Header(2) = &H4E AndAlso Header(3) = &H47
            End Using
        Catch
            Return False
        End Try
    End Function

#End Region

#Region "各下载源"


    Private Sub FetchAdoptiumSafe(Info As JavaVersionInfo, ArchFilter As String, Bag As ConcurrentBag(Of JavaPackageInfo), Errors As ConcurrentDictionary(Of String, String), Token As CancellationToken)
        Try
            FetchAdoptium(Info, ArchFilter, Bag, Token)
        Catch ex As Exception
            RecordFetchError(Errors, "Eclipse Temurin", ex)
        End Try
    End Sub

    Private Sub FetchAdoptium(Info As JavaVersionInfo, ArchFilter As String, Bag As ConcurrentBag(Of JavaPackageInfo), Token As CancellationToken)
        Dim ReleaseType As String = If(Info.Channel = "EA", "ea", "ga")
        Dim Archs As String()
        If ArchFilter = "all" Then
            Archs = {"x64", "aarch64"}
        ElseIf ArchFilter = "ARM64" Then
            Archs = {"aarch64"}
        Else
            Archs = {"x64"}
        End If
        For Each Arch In Archs
            If Token.IsCancellationRequested Then Return
            Dim Url As String = $"https://api.adoptium.net/v3/assets/feature_releases/{Info.Major}/{ReleaseType}?os=windows&architecture={Arch}&image_type=jdk&page_size=1"
            Dim Raw As String
            Try
                Raw = NetRequestByClient(Url, RequireJson:=True, Timeout:=15000, SimulateBrowserHeaders:=True, MakeLog:=False)
            Catch ex As Exception
                If IsNotFound(ex) Then Continue For
                Throw
            End Try
            If String.IsNullOrWhiteSpace(Raw) Then Continue For
            Dim Releases = Raw.DeserializeJson(Of JArray)()
            If Releases Is Nothing OrElse Releases.Count = 0 Then Continue For
            Dim Release = TryCast(Releases(0), JObject)
            If Release Is Nothing Then Continue For
            Dim Binaries = TryCast(Release("binaries"), JArray)
            If Binaries Is Nothing Then Continue For
            For Each BinToken In Binaries
                Dim Bin = TryCast(BinToken, JObject)
                If Bin Is Nothing Then Continue For
                If Bin("architecture")?.ToString() <> Arch Then Continue For
                Dim BinType As String = If(Bin("image_type")?.ToString(), "")
                If BinType <> "" AndAlso BinType <> "jdk" Then Continue For
                Dim Pkg = TryCast(Bin("package"), JObject)
                If Pkg Is Nothing Then Continue For
                Dim Link As String = If(Pkg("link")?.ToString(), "")
                If Not Link.StartsWithF("http") Then Continue For
                Dim FileName As String = If(Pkg("name")?.ToString(), Link.Split("/"c).Last())
                Dim DateStr As String = ""
                Dim Timestamp As String = If(Release("timestamp")?.ToString(), "")
                If Timestamp.Length >= 10 Then DateStr = Timestamp.Substring(0, 10)
                Dim VersionName As String = If(Release("release_name")?.ToString(), "")
                Dim ReleaseTypeName As String = If(Release("release_type")?.ToString(), "")
                Bag.Add(New JavaPackageInfo With {
                    .Vendor = "temurin",
                    .VendorName = "Eclipse Temurin",
                    .Major = Info.Major,
                    .VersionName = VersionName,
                    .Arch = If(Arch = "aarch64", "ARM64", "x64"),
                    .Channel = If(ReleaseTypeName = "ea", "EA", Info.Channel),
                    .ReleaseDate = DateStr,
                    .FileName = FileName,
                    .Size = JsonLong(Pkg("size")),
                    .Url = Link,
                    .Hash = If(Pkg("checksum")?.ToString(), "")
                })
                Exit For
            Next
        Next
    End Sub

    Private Sub FetchAzulSafe(Info As JavaVersionInfo, ArchFilter As String, Bag As ConcurrentBag(Of JavaPackageInfo), Errors As ConcurrentDictionary(Of String, String), Token As CancellationToken)
        Try
            FetchAzul(Info, ArchFilter, Bag, Token)
        Catch ex As Exception
            RecordFetchError(Errors, "Azul Zulu", ex)
        End Try
    End Sub

    Private Sub FetchAzul(Info As JavaVersionInfo, ArchFilter As String, Bag As ConcurrentBag(Of JavaPackageInfo), Token As CancellationToken)
        Dim Status As String = If(Info.Channel = "EA", "ea", "ga")
        Dim Url As String = $"https://api.azul.com/metadata/v1/zulu/packages/?java_version={Info.Major}&os=windows&archive_type=zip&java_package_type=jdk&release_status={Status}&latest=true&page_size=100"
        Dim Raw As String
        Try
            Raw = NetRequestByClient(Url, RequireJson:=True, Timeout:=15000, SimulateBrowserHeaders:=True, MakeLog:=False)
        Catch ex As Exception
            If IsNotFound(ex) Then Return
            Throw
        End Try
        If String.IsNullOrWhiteSpace(Raw) Then Return
        Dim Packages = Raw.DeserializeJson(Of JArray)()
        If Packages Is Nothing Then Return
        Dim FoundArm As Boolean = False
        Dim FoundX64 As Boolean = False
        For Each PackageToken In Packages
            If Token.IsCancellationRequested Then Return
            Dim Pkg = TryCast(PackageToken, JObject)
            If Pkg Is Nothing Then Continue For
            Dim PkgName As String = If(Pkg("name")?.ToString(), "")
            If PkgName = "" Then Continue For
            Dim LowerName As String = PkgName.ToLowerInvariant()
            If Not LowerName.Contains("-ca-jdk") AndAlso Not LowerName.Contains("-beta-jdk") Then Continue For
            If LowerName.Contains("-crac-") OrElse LowerName.Contains("-fx-") OrElse LowerName.Contains("-lite-") Then Continue For
            Dim PkgArch As String
            If LowerName.EndsWith("-win_x64.zip") Then
                PkgArch = "x64"
            ElseIf LowerName.EndsWith("-win_aarch64.zip") Then
                PkgArch = "ARM64"
            Else
                Continue For
            End If
            If ArchFilter <> "all" AndAlso PkgArch <> ArchFilter Then Continue For
            If PkgArch = "ARM64" Then
                If FoundArm Then Continue For
                FoundArm = True
            Else
                If FoundX64 Then Continue For
                FoundX64 = True
            End If
            Dim Link As String = If(Pkg("download_url")?.ToString(), "")
            If Link = "" Then Continue For
            Dim VersionName As String = ""
            Dim VerToken = Pkg("java_version")
            If VerToken IsNot Nothing AndAlso VerToken.Type = JTokenType.Array Then
                VersionName = String.Join(".", CType(VerToken, JArray).Select(Function(x) x.ToString()))
            End If
            If VersionName = "" Then VersionName = PkgName
            Bag.Add(New JavaPackageInfo With {
                .Vendor = "zulu",
                .VendorName = "Azul Zulu",
                .Major = Info.Major,
                .VersionName = VersionName,
                .Arch = PkgArch,
                .Channel = Info.Channel,
                .FileName = PkgName,
                .Url = Link
            })
        Next
    End Sub

    Private Sub FetchLibericaSafe(Info As JavaVersionInfo, ArchFilter As String, Bag As ConcurrentBag(Of JavaPackageInfo), Errors As ConcurrentDictionary(Of String, String), Token As CancellationToken)
        Try
            FetchLiberica(Info, ArchFilter, Bag, Token)
        Catch ex As Exception
            RecordFetchError(Errors, "BellSoft Liberica", ex)
        End Try
    End Sub

    Private Sub FetchLiberica(Info As JavaVersionInfo, ArchFilter As String, Bag As ConcurrentBag(Of JavaPackageInfo), Token As CancellationToken)
        Dim Url As String = $"https://api.bell-sw.com/v1/liberica/releases?version-feature={Info.Major}&os=windows&package-type=zip&bundle-type=jdk&output=json"
        Dim Raw As String
        Try
            Raw = NetRequestByClient(Url, RequireJson:=True, Timeout:=15000, SimulateBrowserHeaders:=True, MakeLog:=False)
        Catch ex As Exception
            If IsNotFound(ex) Then Return
            Throw
        End Try
        If String.IsNullOrWhiteSpace(Raw) Then Return
        Dim Releases = Raw.DeserializeJson(Of JArray)()
        If Releases Is Nothing Then Return
        Dim BestArm As JObject = Nothing
        Dim KeyArm As JavaVersionKey = Nothing
        Dim BestX64 As JObject = Nothing
        Dim KeyX64 As JavaVersionKey = Nothing
        For Each ReleaseToken In Releases
            If Token.IsCancellationRequested Then Return
            Dim Pkg = TryCast(ReleaseToken, JObject)
            If Pkg Is Nothing Then Continue For
            If Not JsonBool(Pkg("GA")) Then Continue For
            If JsonLong(Pkg("bitness"), 0) <> 64 Then Continue For
            Dim RawArch As String = If(Pkg("architecture")?.ToString(), "").ToLowerInvariant()
            Dim PkgArch As String = ""
            If RawArch = "arm" Then
                PkgArch = "ARM64"
            ElseIf RawArch = "x86" Then
                PkgArch = "x64"
            End If
            If PkgArch = "" Then Continue For
            If ArchFilter <> "all" AndAlso PkgArch <> ArchFilter Then Continue For
            Dim Key = ParseJavaVersionKey(If(Pkg("version")?.ToString(), ""))
            If PkgArch = "ARM64" Then
                If BestArm Is Nothing OrElse CompareJavaVersionKey(Key, KeyArm) > 0 Then
                    BestArm = Pkg
                    KeyArm = Key
                End If
            Else
                If BestX64 Is Nothing OrElse CompareJavaVersionKey(Key, KeyX64) > 0 Then
                    BestX64 = Pkg
                    KeyX64 = Key
                End If
            End If
        Next
        Dim Chosen() As JObject = {BestArm, BestX64}
        For Each Pkg In Chosen
            If Pkg Is Nothing Then Continue For
            Dim Link As String = If(Pkg("downloadUrl")?.ToString(), "")
            If Link = "" Then Continue For
            Dim RawArch As String = If(Pkg("architecture")?.ToString(), "").ToLowerInvariant()
            Bag.Add(New JavaPackageInfo With {
                .Vendor = "liberica",
                .VendorName = "BellSoft Liberica",
                .Major = Info.Major,
                .VersionName = If(Pkg("version")?.ToString(), ""),
                .Arch = If(RawArch = "arm", "ARM64", "x64"),
                .Channel = If(JsonBool(Pkg("LTS")), "LTS", Info.Channel),
                .FileName = If(Pkg("filename")?.ToString(), ""),
                .Size = JsonLong(Pkg("size")),
                .Url = Link,
                .Hash = If(Pkg("sha1")?.ToString(), "")
            })
        Next
    End Sub

    ''' <summary>
    ''' 添加使用固定下载地址的下载源：Microsoft OpenJDK、Amazon Corretto、Oracle GraalVM。
    ''' </summary>
    Private Sub AddStaticPackages(Versions As List(Of JavaVersionInfo), ArchFilter As String, VendorFilter As String, Bag As ConcurrentBag(Of JavaPackageInfo))
        For Each Info In Versions
            Dim Channel As String = Info.Channel
            ' Microsoft Build of OpenJDK（提供 x64 与 ARM64）
            If (VendorFilter = "all" OrElse VendorFilter = "microsoft") AndAlso
               (Info.Major = 11 OrElse Info.Major = 17 OrElse Info.Major = 21 OrElse Info.Major = 25) Then
                If ArchFilter = "all" OrElse ArchFilter = "ARM64" Then
                    Bag.Add(New JavaPackageInfo With {
                        .Vendor = "microsoft",
                        .VendorName = "Microsoft OpenJDK",
                        .Major = Info.Major,
                        .VersionName = $"{Info.Major}（最新）",
                        .Arch = "ARM64",
                        .Channel = Channel,
                        .FileName = $"microsoft-jdk-{Info.Major}-windows-aarch64.zip",
                        .Url = $"https://aka.ms/download-jdk/microsoft-jdk-{Info.Major}-windows-aarch64.zip"
                    })
                End If
                If ArchFilter = "all" OrElse ArchFilter = "x64" Then
                    Bag.Add(New JavaPackageInfo With {
                        .Vendor = "microsoft",
                        .VendorName = "Microsoft OpenJDK",
                        .Major = Info.Major,
                        .VersionName = $"{Info.Major}（最新）",
                        .Arch = "x64",
                        .Channel = Channel,
                        .FileName = $"microsoft-jdk-{Info.Major}-windows-x64.zip",
                        .Url = $"https://aka.ms/download-jdk/microsoft-jdk-{Info.Major}-windows-x64.zip"
                    })
                End If
            End If
            ' Amazon Corretto（仅提供 x64）
            If (VendorFilter = "all" OrElse VendorFilter = "corretto") AndAlso
               (ArchFilter = "all" OrElse ArchFilter = "x64") AndAlso
               (Info.Major = 8 OrElse Info.Major = 11 OrElse Info.Major = 17 OrElse Info.Major = 21 OrElse Info.Major = 25) Then
                Bag.Add(New JavaPackageInfo With {
                    .Vendor = "corretto",
                    .VendorName = "Amazon Corretto",
                    .Major = Info.Major,
                    .VersionName = $"{Info.Major}（最新）",
                    .Arch = "x64",
                    .Channel = Channel,
                    .FileName = $"amazon-corretto-{Info.Major}-x64-windows-jdk.zip",
                    .Url = $"https://corretto.aws/downloads/latest/amazon-corretto-{Info.Major}-x64-windows-jdk.zip"
                })
            End If
            ' Oracle GraalVM（仅提供 x64）
            If (VendorFilter = "all" OrElse VendorFilter = "graalvm") AndAlso
               (ArchFilter = "all" OrElse ArchFilter = "x64") Then
                Dim Url As String = ""
                Dim VersionName As String = ""
                If Info.Major = 17 Then
                    Url = "https://download.oracle.com/graalvm/17/archive/graalvm-jdk-17.0.12_windows-x64_bin.zip"
                    VersionName = "17.0.12"
                ElseIf Info.Major = 21 Then
                    Url = "https://download.oracle.com/graalvm/21/latest/graalvm-jdk-21_windows-x64_bin.zip"
                    VersionName = "21（最新）"
                ElseIf Info.Major = 25 Then
                    Url = "https://download.oracle.com/graalvm/25/latest/graalvm-jdk-25_windows-x64_bin.zip"
                    VersionName = "25（最新）"
                End If
                If Url <> "" Then
                    Bag.Add(New JavaPackageInfo With {
                        .Vendor = "graalvm",
                        .VendorName = "Oracle GraalVM",
                        .Major = Info.Major,
                        .VersionName = VersionName,
                        .Arch = "x64",
                        .Channel = Channel,
                        .FileName = Url.Split("/"c).Last(),
                        .Url = Url
                    })
                End If
            End If
        Next
    End Sub

#End Region

#Region "安装"

    ''' <summary>
    ''' 获取下载的 Java 解压到的文件夹名。
    ''' </summary>
    Public Function GetJavaInstallFolderName(Pkg As JavaPackageInfo) As String
        Return $"{Pkg.Vendor}-jdk-{Pkg.Major}-{If(Pkg.Arch = "ARM64", "arm64", "x64")}"
    End Function

    ''' <summary>
    ''' 解压已下载的 Java 压缩包，并加入 Java 列表。
    ''' </summary>
    Public Function InstallJavaPackage(Pkg As JavaPackageInfo, BaseDir As String, ZipPath As String, Optional c As CancellationToken = Nothing, Optional p As ProgressProvider = Nothing) As Java
        Try
            If DirectoryUtils.Exists(BaseDir) Then DirectoryUtils.Delete(BaseDir)
            DirectoryUtils.Create(BaseDir)
            p?.Set(0.2)
            c.ThrowIfCancellationRequested()
            System.IO.Compression.ZipFile.ExtractToDirectory(ZipPath, BaseDir)
            p?.Set(0.7)
            c.ThrowIfCancellationRequested()
            Dim JavaExe = Directory.GetFiles(BaseDir, "java.exe", SearchOption.AllDirectories).FirstOrDefault()
            If JavaExe Is Nothing Then Throw New Exception($"解压后未找到 java.exe（{BaseDir}）")
            Dim JavaBin = Path.GetDirectoryName(JavaExe) & "\"
            Dim Result As New Java(JavaBin)
            If Not Result.CheckAsync(c).Run() Then Throw New Exception($"下载的 Java 无法运行：{JavaBin}")
            If Not Configs.JavaList.Get().Contains(Result) Then Configs.JavaList.Edit(Sub(ByRef List) List.Add(Result))
            UpdateJavaLists()
            Logger.Info($"Java 安装完成：{Result}")
            p?.Set(1)
            Return Result
        Catch
            Try
                If DirectoryUtils.Exists(BaseDir) Then DirectoryUtils.Delete(BaseDir)
            Catch ex As Exception
                Logger.Warn(ex, $"清理安装失败的 Java 文件夹失败：{BaseDir}")
            End Try
            Throw
        End Try
    End Function

#End Region

End Module
