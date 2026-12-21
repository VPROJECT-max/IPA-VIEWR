// IpaViewerStudio/MainWindow.xaml.cs
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.WebSockets;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Microsoft.Win32;

namespace IpaViewerStudio
{
    public sealed class MainWindow : Window
    {
        private const string DefaultRepo = "VPROJECT-max/IPA-VIEWR";
        private const string WorkflowFile = "live-simulator.yml";

        private readonly StartupOptions _startup;
        private readonly HttpClient _http;
        private readonly JavaScriptSerializer _json = new JavaScriptSerializer { MaxJsonLength = 64 * 1024 * 1024 };
        private ClientWebSocket _ws;
        private CancellationTokenSource _wsCts;
        private CancellationTokenSource _provisionCts;

        // UI Elements resolved from embedded MainWindow.xaml
        private ColumnDefinition SidebarColumn;
        private Border SidebarPanel;
        private TextBlock DeviceSubtitle;
        private TextBox LogBox;
        private Button BtnStartSession;
        private Button BtnStopSession;
        private TextBox TxtTunnelUrl;
        private PasswordBox TxtToken;
        private Button BtnManualConnect;
        private Button BtnPickIpa;
        private Button BtnPullGhIpa;
        private CheckBox ChkHotWatch;
        private TextBlock TxtWatchedFile;
        private WrapPanel AppsPanel;
        private Button BtnHome;
        private Button BtnRotate;
        private Button BtnScreenshot;
        private Button BtnToggleSidebar;
        private Ellipse StatusDot;
        private TextBlock TxtMetrics;
        private TextBlock TxtBanner;
        private Border PhoneBezel;
        private Grid PhoneScreenContainer;
        private Image ScreenImage;
        private Border IdleOverlay;
        private TextBlock TxtIdleHint;

        private string _baseHttpUrl = "";
        private string _authToken = "";
        private long? _activeRunId;
        private bool _sidebarVisible = true;

        private int _pointWidth = 430;
        private int _pointHeight = 932;
        private string _orientation = "PORTRAIT";

        // Mouse / Touch gesture tracking
        private bool _mouseDown;
        private Point _downPt;
        private readonly Stopwatch _downSw = new Stopwatch();

        // Stream FPS & Ping metrics
        private int _framesInWindow;
        private int _totalFramesRendered;
        private bool _autoShotCaptured;
        private readonly Stopwatch _fpsSw = Stopwatch.StartNew();
        private int _currentFps;
        private long _lastPingRttMs;
        private byte[] _latestFrameBytes;

        // Hot-watch .ipa
        private FileSystemWatcher _ipaWatcher;
        private string _watchedIpaPath = "";
        private DateTime _lastAutoInstallUtc = DateTime.MinValue;

        public MainWindow(StartupOptions startup = null)
        {
            _startup = startup ?? new StartupOptions();
            _http = new HttpClient { Timeout = TimeSpan.FromMinutes(5) };
            _http.DefaultRequestHeaders.UserAgent.ParseAdd("IpaViewerStudio/1.0");

            InitializeWindowAndXaml();
            AppendLog("Studio ready. Zero third-party binaries loaded.");

            string wsDir = FindWorkspaceRoot();
            string noirIpa = System.IO.Path.Combine(wsDir, "NoirVault-unsigned.ipa");
            string benchIpa = System.IO.Path.Combine(wsDir, "IOSCapabilityBench-unsigned.ipa");
            if (File.Exists(noirIpa))
            {
                SetWatchedIpa(noirIpa, armOnly: true);
            }
            else if (File.Exists(benchIpa))
            {
                SetWatchedIpa(benchIpa, armOnly: true);
            }

            Loaded += MainWindow_Loaded;
        }

        private void InitializeWindowAndXaml()
        {
            Title = "IPA Viewer Studio — Apple Silicon Live Runtime";
            Width = 780;
            Height = 940;
            MinWidth = 420;
            MinHeight = 620;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            Background = new SolidColorBrush(Color.FromRgb(11, 12, 16));
            Foreground = new SolidColorBrush(Color.FromRgb(243, 244, 248));
            AllowDrop = true;

            Grid rootGrid;
            var asm = Assembly.GetExecutingAssembly();
            using (Stream s = asm.GetManifestResourceStream("IpaViewerStudio.MainWindow.xaml"))
            {
                if (s == null)
                {
                    throw new InvalidOperationException("Embedded resource IpaViewerStudio.MainWindow.xaml not found.");
                }
                rootGrid = (Grid)XamlReader.Load(s);
            }

            Content = rootGrid;

            SidebarColumn = RequireControl<ColumnDefinition>(rootGrid, "SidebarColumn");
            SidebarPanel = RequireControl<Border>(rootGrid, "SidebarPanel");
            DeviceSubtitle = RequireControl<TextBlock>(rootGrid, "DeviceSubtitle");
            LogBox = RequireControl<TextBox>(rootGrid, "LogBox");
            BtnStartSession = RequireControl<Button>(rootGrid, "BtnStartSession");
            BtnStopSession = RequireControl<Button>(rootGrid, "BtnStopSession");
            TxtTunnelUrl = RequireControl<TextBox>(rootGrid, "TxtTunnelUrl");
            TxtToken = RequireControl<PasswordBox>(rootGrid, "TxtToken");
            BtnManualConnect = RequireControl<Button>(rootGrid, "BtnManualConnect");
            BtnPickIpa = RequireControl<Button>(rootGrid, "BtnPickIpa");
            BtnPullGhIpa = RequireControl<Button>(rootGrid, "BtnPullGhIpa");
            ChkHotWatch = RequireControl<CheckBox>(rootGrid, "ChkHotWatch");
            TxtWatchedFile = RequireControl<TextBlock>(rootGrid, "TxtWatchedFile");
            AppsPanel = RequireControl<WrapPanel>(rootGrid, "AppsPanel");
            BtnHome = RequireControl<Button>(rootGrid, "BtnHome");
            BtnRotate = RequireControl<Button>(rootGrid, "BtnRotate");
            BtnScreenshot = RequireControl<Button>(rootGrid, "BtnScreenshot");
            BtnToggleSidebar = RequireControl<Button>(rootGrid, "BtnToggleSidebar");
            StatusDot = RequireControl<Ellipse>(rootGrid, "StatusDot");
            TxtMetrics = RequireControl<TextBlock>(rootGrid, "TxtMetrics");
            TxtBanner = RequireControl<TextBlock>(rootGrid, "TxtBanner");
            PhoneBezel = RequireControl<Border>(rootGrid, "PhoneBezel");
            PhoneScreenContainer = RequireControl<Grid>(rootGrid, "PhoneScreenContainer");
            ScreenImage = RequireControl<Image>(rootGrid, "ScreenImage");
            IdleOverlay = RequireControl<Border>(rootGrid, "IdleOverlay");
            TxtIdleHint = RequireControl<TextBlock>(rootGrid, "TxtIdleHint");

            // Wire window & control events
            DragOver += Window_DragOver;
            Drop += Window_Drop;
            Closing += Window_Closing;

            BtnStartSession.Click += BtnStartSession_Click;
            BtnStopSession.Click += BtnStopSession_Click;
            BtnManualConnect.Click += BtnManualConnect_Click;
            BtnPickIpa.Click += BtnPickIpa_Click;
            BtnPullGhIpa.Click += BtnPullGhIpa_Click;
            ChkHotWatch.Checked += ChkHotWatch_Changed;
            ChkHotWatch.Unchecked += ChkHotWatch_Changed;
            BtnHome.Click += BtnHome_Click;
            BtnRotate.Click += BtnRotate_Click;
            BtnScreenshot.Click += BtnScreenshot_Click;
            BtnToggleSidebar.Click += BtnToggleSidebar_Click;

            PhoneScreenContainer.MouseLeftButtonDown += Screen_MouseLeftButtonDown;
            PhoneScreenContainer.MouseMove += Screen_MouseMove;
            PhoneScreenContainer.MouseLeftButtonUp += Screen_MouseLeftButtonUp;
            PhoneScreenContainer.MouseWheel += Screen_MouseWheel;
            PhoneScreenContainer.PreviewTextInput += Screen_PreviewTextInput;
            PhoneScreenContainer.PreviewKeyDown += Screen_PreviewKeyDown;
        }

        private static T RequireControl<T>(FrameworkElement root, string name) where T : class
        {
            var found = root.FindName(name) as T;
            if (found == null)
            {
                throw new InvalidOperationException("Missing required XAML element: " + name);
            }
            return found;
        }

        private async void MainWindow_Loaded(object sender, RoutedEventArgs e)
        {
            if (!string.IsNullOrWhiteSpace(_startup.ConnectUrl))
            {
                TxtTunnelUrl.Text = _startup.ConnectUrl.Trim();
                TxtToken.Password = _startup.Token ?? "";
                BtnStartSession.IsEnabled = false;
                BtnStopSession.IsEnabled = true;
                await ConnectToBridgeAsync(_startup.ConnectUrl.Trim(), _startup.Token ?? "");
            }
        }

        private static string RandomHex(int byteCount)
        {
            byte[] buf = new byte[byteCount];
            using (var rng = RandomNumberGenerator.Create())
            {
                rng.GetBytes(buf);
            }
            return BitConverter.ToString(buf).Replace("-", "").ToLowerInvariant();
        }

        private static double Clamp(double val, double min, double max)
        {
            if (val < min) return min;
            if (val > max) return max;
            return val;
        }

        private static int ClampInt(long val, int min, int max)
        {
            if (val < min) return min;
            if (val > max) return max;
            return (int)val;
        }

        private static string FindWorkspaceRoot()
        {
            string dir = AppDomain.CurrentDomain.BaseDirectory;
            for (int i = 0; i < 6; i++)
            {
                if (File.Exists(System.IO.Path.Combine(dir, "NoirVault-unsigned.ipa")) ||
                    Directory.Exists(System.IO.Path.Combine(dir, "simulator-host")))
                {
                    return dir;
                }
                var parent = Directory.GetParent(dir);
                if (parent == null) break;
                dir = parent.FullName;
            }
            return @"C:\Workspace V2\IPA VIEWER";
        }

        private void AppendLog(string message)
        {
            Dispatcher.InvokeAsync(() =>
            {
                string line = string.Format("[{0:HH:mm:ss}] {1}", DateTime.Now, message);
                LogBox.AppendText(line + Environment.NewLine);
                LogBox.ScrollToEnd();
            });
        }

        private void SetBanner(string text, string metrics = null, Color? dotColor = null)
        {
            Dispatcher.InvokeAsync(() =>
            {
                TxtBanner.Text = text;
                if (metrics != null) TxtMetrics.Text = metrics;
                if (dotColor.HasValue) StatusDot.Fill = new SolidColorBrush(dotColor.Value);
            });
        }

        // -------------------------------------------------------------------------
        // 1. One-Click GitHub Actions Apple Silicon Provisioning
        // -------------------------------------------------------------------------
        private async void BtnStartSession_Click(object sender, RoutedEventArgs e)
        {
            BtnStartSession.IsEnabled = false;
            BtnStopSession.IsEnabled = true;
            if (_provisionCts != null) _provisionCts.Cancel();
            _provisionCts = new CancellationTokenSource();
            var ct = _provisionCts.Token;

            try
            {
                string sessionId = "sess-" + RandomHex(6);
                _authToken = RandomHex(32);
                TxtToken.Password = _authToken;

                SetBanner("Setting encrypted session token via GitHub CLI...", "Provisioning", Color.FromRgb(245, 176, 65));
                TxtIdleHint.Text = "1/4 Uploading encrypted 256-bit session token to GitHub Secrets...";
                AppendLog(string.Format("Generated ephemeral session {0}. Setting IPA_VIEWER_TOKEN secret...", sessionId));

                var secRes = await RunProcessAsync("gh", string.Format("secret set IPA_VIEWER_TOKEN --repo {0} --body \"{1}\"", DefaultRepo, _authToken), ct);
                if (secRes.ExitCode != 0)
                {
                    throw new InvalidOperationException("gh secret set failed: " + secRes.Output);
                }

                SetBanner("Dispatching macOS Apple Silicon Simulator job...", "Booting Mac", Color.FromRgb(245, 176, 65));
                TxtIdleHint.Text = "2/4 Requesting Apple Silicon macos-latest runner & booting iPhone 16 Plus Simulator (~45-90s)...";
                AppendLog(string.Format("Triggering {0} on {1}...", WorkflowFile, DefaultRepo));

                DateTime dispatchUtc = DateTime.UtcNow.AddSeconds(-5);
                var wfRes = await RunProcessAsync("gh", string.Format("workflow run {0} --repo {1} -f session_id={2}", WorkflowFile, DefaultRepo, sessionId), ct);
                if (wfRes.ExitCode != 0)
                {
                    throw new InvalidOperationException("gh workflow run failed: " + wfRes.Output);
                }

                // Locate spawned workflow run ID
                _activeRunId = null;
                string headSha = "";
                for (int i = 0; i < 20 && !ct.IsCancellationRequested; i++)
                {
                    await Task.Delay(2500, ct);
                    var lsRes = await RunProcessAsync("gh", string.Format("run list --repo {0} --workflow {1} --limit 3 --json databaseId,status,headSha,createdAt", DefaultRepo, WorkflowFile), ct);
                    if (lsRes.ExitCode == 0 && !string.IsNullOrWhiteSpace(lsRes.Output))
                    {
                        var arr = _json.DeserializeObject(lsRes.Output) as object[];
                        if (arr != null)
                        {
                            foreach (var raw in arr)
                            {
                                var dict = raw as Dictionary<string, object>;
                                if (dict == null) continue;
                                string caStr = dict.ContainsKey("createdAt") ? Convert.ToString(dict["createdAt"]) : "";
                                DateTime created;
                                if (DateTime.TryParse(caStr, out created) && created.ToUniversalTime() >= dispatchUtc)
                                {
                                    _activeRunId = Convert.ToInt64(dict["databaseId"]);
                                    headSha = dict.ContainsKey("headSha") ? Convert.ToString(dict["headSha"]) : "";
                                    break;
                                }
                            }
                        }
                        if (_activeRunId.HasValue) break;
                    }
                }

                if (_activeRunId.HasValue)
                {
                    string shortSha = headSha.Length > 7 ? headSha.Substring(0, 7) : headSha;
                    AppendLog(string.Format("Attached to GitHub Actions Run #{0} (SHA {1}). Waiting for tunnel...", _activeRunId, shortSha));
                }

                // Poll commit status 'ipa-viewer/live-tunnel' for READY:<sessionId>
                string tunnelUrl = "";
                var sw = Stopwatch.StartNew();
                while (!ct.IsCancellationRequested && sw.Elapsed < TimeSpan.FromMinutes(12))
                {
                    await Task.Delay(3000, ct);
                    int sec = (int)sw.Elapsed.TotalSeconds;

                    if (!string.IsNullOrEmpty(headSha))
                    {
                        var stRes = await RunProcessAsync("gh", string.Format("api repos/{0}/commits/{1}/statuses", DefaultRepo, headSha), ct);
                        if (stRes.ExitCode == 0 && !string.IsNullOrWhiteSpace(stRes.Output))
                        {
                            var arr = _json.DeserializeObject(stRes.Output) as object[];
                            if (arr != null)
                            {
                                foreach (var raw in arr)
                                {
                                    var s = raw as Dictionary<string, object>;
                                    if (s == null) continue;
                                    string ctx = s.ContainsKey("context") ? Convert.ToString(s["context"]) : "";
                                    string desc = s.ContainsKey("description") ? Convert.ToString(s["description"]) : "";
                                    string target = s.ContainsKey("target_url") ? Convert.ToString(s["target_url"]) : "";

                                    if (ctx == "ipa-viewer/live-tunnel" && desc == "READY:" + sessionId && target.Contains("trycloudflare.com"))
                                    {
                                        tunnelUrl = target;
                                        break;
                                    }
                                    if (ctx == "ipa-viewer/live-tunnel" && desc == "BOOTING:" + sessionId)
                                    {
                                        TxtIdleHint.Text = string.Format("3/4 Apple Silicon Mac online ({0}s) — booting iOS Simulator, WebDriverAgent & preloading apps...", sec);
                                        SetBanner(string.Format("Simulator booting on Apple Silicon ({0}s)...", sec), string.Format("Boot {0}s", sec), Color.FromRgb(245, 176, 65));
                                    }
                                }
                            }
                        }
                    }

                    if (!string.IsNullOrEmpty(tunnelUrl)) break;

                    if (_activeRunId.HasValue)
                    {
                        var rRes = await RunProcessAsync("gh", string.Format("run view {0} --repo {1} --json status,conclusion", _activeRunId.Value, DefaultRepo), ct);
                        if (rRes.ExitCode == 0 && !string.IsNullOrWhiteSpace(rRes.Output))
                        {
                            var rDict = _json.DeserializeObject(rRes.Output) as Dictionary<string, object>;
                            if (rDict != null)
                            {
                                string rStatus = rDict.ContainsKey("status") ? Convert.ToString(rDict["status"]) : "";
                                string rConc = rDict.ContainsKey("conclusion") ? Convert.ToString(rDict["conclusion"]) : "";
                                if (rStatus == "completed" && rConc != "success")
                                {
                                    throw new InvalidOperationException(string.Format("GitHub Actions run #{0} ended with conclusion '{1}'.", _activeRunId, rConc));
                                }
                            }
                        }
                    }
                }

                if (string.IsNullOrEmpty(tunnelUrl))
                {
                    throw new TimeoutException("Timed out waiting for live tunnel URL from GitHub Actions.");
                }

                TxtTunnelUrl.Text = tunnelUrl;
                AppendLog("Tunnel ready: " + tunnelUrl);
                TxtIdleHint.Text = "4/4 Connecting encrypted WebSocket stream...";
                await ConnectToBridgeAsync(tunnelUrl, _authToken);
            }
            catch (OperationCanceledException)
            {
                AppendLog("Session provisioning cancelled.");
                ResetDisconnectedUi();
            }
            catch (Exception ex)
            {
                AppendLog("ERROR: " + ex.Message);
                SetBanner("Provisioning failed: " + ex.Message, "Error", Color.FromRgb(235, 77, 75));
                ResetDisconnectedUi();
            }
        }

        private async void BtnManualConnect_Click(object sender, RoutedEventArgs e)
        {
            string url = TxtTunnelUrl.Text.Trim().TrimEnd('/');
            string tok = TxtToken.Password.Trim();
            if (string.IsNullOrEmpty(url))
            {
                MessageBox.Show(this, "Enter the https://*.trycloudflare.com tunnel URL.", "Manual Connect", MessageBoxButton.OK, MessageBoxImage.Information);
                return;
            }
            BtnStartSession.IsEnabled = false;
            BtnStopSession.IsEnabled = true;
            await ConnectToBridgeAsync(url, tok);
        }

        private async Task ConnectToBridgeAsync(string httpUrl, string token)
        {
            await DisconnectWebSocketAsync();

            _baseHttpUrl = httpUrl.TrimEnd('/');
            _authToken = token;

            string wsUrl;
            if (_baseHttpUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            {
                wsUrl = "wss://" + _baseHttpUrl.Substring("https://".Length) + "/ws";
            }
            else if (_baseHttpUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase))
            {
                wsUrl = "ws://" + _baseHttpUrl.Substring("http://".Length) + "/ws";
            }
            else
            {
                wsUrl = "wss://" + _baseHttpUrl + "/ws";
            }

            _wsCts = new CancellationTokenSource();
            _ws = new ClientWebSocket();
            _ws.Options.KeepAliveInterval = TimeSpan.FromSeconds(15);
            _ws.Options.SetRequestHeader("User-Agent", "IpaViewerStudio/1.0");
            if (!string.IsNullOrEmpty(_authToken))
            {
                _ws.Options.SetRequestHeader("Authorization", "Bearer " + _authToken);
            }

            try
            {
                await _ws.ConnectAsync(new Uri(wsUrl), _wsCts.Token);
                IdleOverlay.Visibility = Visibility.Collapsed;
                SetBanner("Connected: " + _baseHttpUrl, "LIVE", Color.FromRgb(46, 213, 115));
                AppendLog("Live WebSocket connected! Mouse, scroll wheel, keyboard & .ipa drop active.");

                var wsRef = _ws;
                var ctRef = _wsCts.Token;
                var _1 = Task.Run(() => ReceiveLoopAsync(wsRef, ctRef));
                var _2 = Task.Run(() => PingLoopAsync(wsRef, ctRef));
            }
            catch (Exception ex)
            {
                AppendLog("WebSocket connection failed: " + ex.Message);
                SetBanner("Connection failed", "Offline", Color.FromRgb(235, 77, 75));
                ResetDisconnectedUi();
            }
        }

        private async Task ReceiveLoopAsync(ClientWebSocket ws, CancellationToken ct)
        {
            byte[] buffer = new byte[256 * 1024];
            var seg = new ArraySegment<byte>(buffer);
            using (var ms = new MemoryStream(512 * 1024))
            {
                try
                {
                    while (ws.State == WebSocketState.Open && !ct.IsCancellationRequested)
                    {
                        ms.SetLength(0);
                        WebSocketReceiveResult result;
                        do
                        {
                            result = await ws.ReceiveAsync(seg, ct);
                            if (result.MessageType == WebSocketMessageType.Close)
                            {
                                await Dispatcher.InvokeAsync(ResetDisconnectedUi);
                                return;
                            }
                            ms.Write(buffer, 0, result.Count);
                        } while (!result.EndOfMessage);

                        if (result.MessageType == WebSocketMessageType.Binary)
                        {
                            byte[] jpeg = ms.ToArray();
                            _latestFrameBytes = jpeg;
                            RenderJpegFrame(jpeg);
                        }
                        else if (result.MessageType == WebSocketMessageType.Text)
                        {
                            string json = Encoding.UTF8.GetString(ms.ToArray());
                            HandleServerJson(json);
                        }
                    }
                }
                catch (OperationCanceledException) { }
                catch (Exception ex)
                {
                    AppendLog("Stream ended: " + ex.Message);
                }
                finally
                {
                    await Dispatcher.InvokeAsync(ResetDisconnectedUi);
                }
            }
        }

        private void RenderJpegFrame(byte[] jpeg)
        {
            try
            {
                using (var stream = new MemoryStream(jpeg))
                {
                    var bmp = new BitmapImage();
                    bmp.BeginInit();
                    bmp.CacheOption = BitmapCacheOption.OnLoad;
                    bmp.StreamSource = stream;
                    bmp.EndInit();
                    bmp.Freeze();

                    _framesInWindow++;
                    if (_fpsSw.ElapsedMilliseconds >= 1000)
                    {
                        _currentFps = (int)Math.Round(_framesInWindow * 1000.0 / _fpsSw.ElapsedMilliseconds);
                        _framesInWindow = 0;
                        _fpsSw.Restart();
                    }

                    Dispatcher.InvokeAsync(() =>
                    {
                        ScreenImage.Source = bmp;
                        if (IdleOverlay.Visibility == Visibility.Visible)
                            IdleOverlay.Visibility = Visibility.Collapsed;
                        TxtMetrics.Text = string.Format("{0} FPS · {1}ms", _currentFps, _lastPingRttMs);

                        _totalFramesRendered++;
                        if (!_autoShotCaptured && !string.IsNullOrEmpty(_startup.AutoScreenshotPath) && _totalFramesRendered >= 25)
                        {
                            _autoShotCaptured = true;
                            CaptureWindowRenderPng(_startup.AutoScreenshotPath);
                        }
                    }, System.Windows.Threading.DispatcherPriority.Render);
                }
            }
            catch { }
        }

        private void CaptureWindowRenderPng(string outPath)
        {
            try
            {
                var contentElem = Content as FrameworkElement;
                if (contentElem == null) return;
                int w = Math.Max(400, (int)Math.Round(contentElem.ActualWidth));
                int h = Math.Max(600, (int)Math.Round(contentElem.ActualHeight));
                var rtb = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
                rtb.Render(contentElem);
                var enc = new PngBitmapEncoder();
                enc.Frames.Add(BitmapFrame.Create(rtb));
                string dir = System.IO.Path.GetDirectoryName(outPath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                using (var fs = new FileStream(outPath, FileMode.Create, FileAccess.Write))
                {
                    enc.Save(fs);
                }
                AppendLog("Saved window capture: " + outPath);
            }
            catch (Exception ex)
            {
                AppendLog("Window capture error: " + ex.Message);
            }
        }

        private List<Tuple<string, string>> ParseAppsList(Dictionary<string, object> root)
        {
            var apps = new List<Tuple<string, string>>();
            if (!root.ContainsKey("installedApps") || root["installedApps"] == null) return apps;
            var enumerable = root["installedApps"] as IEnumerable;
            if (enumerable == null) return apps;
            foreach (var raw in enumerable)
            {
                var item = raw as Dictionary<string, object>;
                if (item == null) continue;
                string bid = item.ContainsKey("bundleId") ? Convert.ToString(item["bundleId"]) : "";
                string nm = item.ContainsKey("appName") ? Convert.ToString(item["appName"]) : bid;
                if (!string.IsNullOrEmpty(bid))
                    apps.Add(Tuple.Create(bid, string.IsNullOrEmpty(nm) ? bid : nm));
            }
            return apps;
        }

        private void HandleServerJson(string json)
        {
            try
            {
                var root = _json.DeserializeObject(json) as Dictionary<string, object>;
                if (root == null) return;
                string type = root.ContainsKey("type") ? Convert.ToString(root["type"]) : "";

                if (type == "hello")
                {
                    int pw = root.ContainsKey("pointWidth") ? Convert.ToInt32(root["pointWidth"]) : 430;
                    int ph = root.ContainsKey("pointHeight") ? Convert.ToInt32(root["pointHeight"]) : 932;
                    string dev = root.ContainsKey("deviceName") ? Convert.ToString(root["deviceName"]) : "iPhone";
                    string ios = root.ContainsKey("iosVersion") ? Convert.ToString(root["iosVersion"]) : "iOS";
                    string ori = root.ContainsKey("orientation") ? Convert.ToString(root["orientation"]) : "PORTRAIT";
                    var apps = ParseAppsList(root);

                    Dispatcher.InvokeAsync(() =>
                    {
                        _pointWidth = pw;
                        _pointHeight = ph;
                        _orientation = ori;
                        PhoneScreenContainer.Width = pw;
                        PhoneScreenContainer.Height = ph;
                        PhoneBezel.Width = pw + 24;
                        PhoneBezel.Height = ph + 24;
                        DeviceSubtitle.Text = string.Format("{0} · {1} ({2}×{3} pt)", dev, ios, pw, ph);
                        RebuildAppButtons(apps);
                    });
                }
                else if (type == "pong")
                {
                    if (root.ContainsKey("ts"))
                    {
                        long sent = Convert.ToInt64(root["ts"]);
                        _lastPingRttMs = Math.Max(1L, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - sent);
                    }
                }
                else if (type == "installed")
                {
                    var apps = ParseAppsList(root);
                    Dispatcher.InvokeAsync(() => RebuildAppButtons(apps));
                }
                else if (type == "error")
                {
                    string msg = root.ContainsKey("message") ? Convert.ToString(root["message"]) : "";
                    AppendLog("Remote error: " + msg);
                }
            }
            catch { }
        }

        private void RebuildAppButtons(List<Tuple<string, string>> apps)
        {
            AppsPanel.Children.Clear();
            foreach (var app in apps)
            {
                string bundleId = app.Item1;
                string name = app.Item2;
                var btn = new Button
                {
                    Content = name,
                    Tag = bundleId,
                    Margin = new Thickness(0, 0, 6, 6),
                    Padding = new Thickness(10, 5, 10, 5),
                    Background = new SolidColorBrush(Color.FromRgb(42, 47, 71)),
                    Foreground = Brushes.White,
                    BorderThickness = new Thickness(0),
                    Cursor = Cursors.Hand,
                    ToolTip = bundleId
                };
                btn.Click += async (_, __) =>
                {
                    AppendLog(string.Format("Launching {0} ({1})...", name, bundleId));
                    await SendControlJsonAsync(new Dictionary<string, object>
                    {
                        { "type", "launch" },
                        { "bundleId", bundleId }
                    });
                };
                AppsPanel.Children.Add(btn);
            }
        }

        private async Task PingLoopAsync(ClientWebSocket ws, CancellationToken ct)
        {
            while (ws.State == WebSocketState.Open && !ct.IsCancellationRequested)
            {
                await SendControlJsonAsync(new Dictionary<string, object>
                {
                    { "type", "ping" },
                    { "ts", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() }
                });
                await Task.Delay(2500, ct);
            }
        }

        private async Task SendControlJsonAsync(object payload)
        {
            var ws = _ws;
            if (ws == null || ws.State != WebSocketState.Open) return;
            try
            {
                string str = _json.Serialize(payload);
                byte[] bytes = Encoding.UTF8.GetBytes(str);
                await ws.SendAsync(new ArraySegment<byte>(bytes), WebSocketMessageType.Text, true, CancellationToken.None);
            }
            catch { }
        }

        // -------------------------------------------------------------------------
        // 2. Touch, Drag, Scroll Wheel & Keyboard Input Forwarding
        // -------------------------------------------------------------------------
        private Point MapToIosPoints(MouseEventArgs e)
        {
            Point p = e.GetPosition(PhoneScreenContainer);
            double x = Clamp(p.X, 0, _pointWidth);
            double y = Clamp(p.Y, 0, _pointHeight);
            return new Point(x, y);
        }

        private void Screen_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
        {
            PhoneScreenContainer.Focus();
            if (_ws == null || _ws.State != WebSocketState.Open) return;
            _mouseDown = true;
            _downPt = MapToIosPoints(e);
            _downSw.Restart();
            PhoneScreenContainer.CaptureMouse();
        }

        private void Screen_MouseMove(object sender, MouseEventArgs e)
        {
        }

        private async void Screen_MouseLeftButtonUp(object sender, MouseButtonEventArgs e)
        {
            if (!_mouseDown) return;
            _mouseDown = false;
            PhoneScreenContainer.ReleaseMouseCapture();

            if (_ws == null || _ws.State != WebSocketState.Open) return;
            Point upPt = MapToIosPoints(e);
            double dx = upPt.X - _downPt.X;
            double dy = upPt.Y - _downPt.Y;
            double dist = Math.Sqrt(dx * dx + dy * dy);
            long elapsed = _downSw.ElapsedMilliseconds;

            if (dist < 7.0 && elapsed < 350)
            {
                await SendControlJsonAsync(new Dictionary<string, object>
                {
                    { "type", "tap" },
                    { "x", Math.Round(upPt.X, 1) },
                    { "y", Math.Round(upPt.Y, 1) }
                });
            }
            else
            {
                int dur = ClampInt(elapsed, 90, 900);
                await SendControlJsonAsync(new Dictionary<string, object>
                {
                    { "type", "drag" },
                    { "x1", Math.Round(_downPt.X, 1) },
                    { "y1", Math.Round(_downPt.Y, 1) },
                    { "x2", Math.Round(upPt.X, 1) },
                    { "y2", Math.Round(upPt.Y, 1) },
                    { "durationMs", dur }
                });
            }
        }

        private async void Screen_MouseWheel(object sender, MouseWheelEventArgs e)
        {
            if (_ws == null || _ws.State != WebSocketState.Open) return;
            Point pt = MapToIosPoints(e);
            double deltaY = e.Delta > 0 ? 220 : -220;
            double endY = Clamp(pt.Y + deltaY, 40, _pointHeight - 40);
            await SendControlJsonAsync(new Dictionary<string, object>
            {
                { "type", "drag" },
                { "x1", Math.Round(pt.X, 1) },
                { "y1", Math.Round(pt.Y, 1) },
                { "x2", Math.Round(pt.X, 1) },
                { "y2", Math.Round(endY, 1) },
                { "durationMs", 180 }
            });
        }

        private async void Screen_PreviewTextInput(object sender, TextCompositionEventArgs e)
        {
            if (_ws == null || _ws.State != WebSocketState.Open || string.IsNullOrEmpty(e.Text)) return;
            if (e.Text == "\r" || e.Text == "\b") return;
            await SendControlJsonAsync(new Dictionary<string, object>
            {
                { "type", "keys" },
                { "text", e.Text }
            });
            e.Handled = true;
        }

        private async void Screen_PreviewKeyDown(object sender, KeyEventArgs e)
        {
            if (_ws == null || _ws.State != WebSocketState.Open) return;
            if (e.Key == Key.Back)
            {
                await SendControlJsonAsync(new Dictionary<string, object>
                {
                    { "type", "keys" },
                    { "text", "\b" }
                });
                e.Handled = true;
            }
            else if (e.Key == Key.Return)
            {
                await SendControlJsonAsync(new Dictionary<string, object>
                {
                    { "type", "keys" },
                    { "text", "\n" }
                });
                e.Handled = true;
            }
        }

        // -------------------------------------------------------------------------
        // 3. Drag & Drop .IPA Upload, Hot-Watch & GitHub Artifact Pull
        // -------------------------------------------------------------------------
        private void Window_DragOver(object sender, DragEventArgs e)
        {
            if (e.Data.GetDataPresent(DataFormats.FileDrop))
            {
                var files = e.Data.GetData(DataFormats.FileDrop) as string[];
                if (files != null && files.Any(f => f.EndsWith(".ipa", StringComparison.OrdinalIgnoreCase)))
                {
                    e.Effects = DragDropEffects.Copy;
                    e.Handled = true;
                    return;
                }
            }
            e.Effects = DragDropEffects.None;
            e.Handled = true;
        }

        private async void Window_Drop(object sender, DragEventArgs e)
        {
            if (!e.Data.GetDataPresent(DataFormats.FileDrop)) return;
            var files = e.Data.GetData(DataFormats.FileDrop) as string[];
            string ipa = files != null ? files.FirstOrDefault(f => f.EndsWith(".ipa", StringComparison.OrdinalIgnoreCase)) : null;
            if (ipa != null)
            {
                SetWatchedIpa(ipa, armOnly: false);
                await UploadAndLaunchIpaAsync(ipa);
            }
        }

        private async void BtnPickIpa_Click(object sender, RoutedEventArgs e)
        {
            var dlg = new OpenFileDialog
            {
                Title = "Select Unencrypted iOS .IPA",
                Filter = "iOS App Package (*.ipa)|*.ipa",
                InitialDirectory = FindWorkspaceRoot()
            };
            if (dlg.ShowDialog(this) == true)
            {
                SetWatchedIpa(dlg.FileName, armOnly: false);
                await UploadAndLaunchIpaAsync(dlg.FileName);
            }
        }

        private void SetWatchedIpa(string ipaPath, bool armOnly)
        {
            _watchedIpaPath = ipaPath;
            TxtWatchedFile.Text = "Watching: " + System.IO.Path.GetFileName(ipaPath);
            if (_ipaWatcher != null)
            {
                _ipaWatcher.Dispose();
                _ipaWatcher = null;
            }

            if (ChkHotWatch.IsChecked != true || !File.Exists(ipaPath)) return;

            string dir = System.IO.Path.GetDirectoryName(ipaPath);
            string file = System.IO.Path.GetFileName(ipaPath);
            if (string.IsNullOrEmpty(dir)) return;

            _ipaWatcher = new FileSystemWatcher(dir, file)
            {
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.FileName,
                EnableRaisingEvents = true
            };
            FileSystemEventHandler onChange = async (_, __) =>
            {
                if ((DateTime.UtcNow - _lastAutoInstallUtc).TotalSeconds < 2.5) return;
                _lastAutoInstallUtc = DateTime.UtcNow;
                await Task.Delay(900);
                if (_ws != null && _ws.State == WebSocketState.Open && File.Exists(_watchedIpaPath))
                {
                    AppendLog(string.Format("Hot-watch detected updated {0}; auto-reinstalling...", file));
                    await await Dispatcher.InvokeAsync(() => UploadAndLaunchIpaAsync(_watchedIpaPath));
                }
            };
            _ipaWatcher.Changed += onChange;
            _ipaWatcher.Created += onChange;
            if (!armOnly) AppendLog("Hot-watch armed on " + file);
        }

        private void ChkHotWatch_Changed(object sender, RoutedEventArgs e)
        {
            if (!string.IsNullOrEmpty(_watchedIpaPath))
                SetWatchedIpa(_watchedIpaPath, armOnly: true);
        }

        private async Task UploadAndLaunchIpaAsync(string ipaPath)
        {
            if (string.IsNullOrEmpty(_baseHttpUrl) || _ws == null || _ws.State != WebSocketState.Open)
            {
                MessageBox.Show(this, "Start or connect to the Live iPhone session first, then drop your .ipa.", "Session Not Connected", MessageBoxButton.OK, MessageBoxImage.Information);
                return;
            }

            string fileName = System.IO.Path.GetFileName(ipaPath);
            SetBanner(string.Format("Uploading & converting {0} via vtool...", fileName), "Installing", Color.FromRgb(124, 92, 255));
            AppendLog(string.Format("Uploading {0} ({1} KB)...", fileName, new FileInfo(ipaPath).Length / 1024));

            try
            {
                using (var fs = new FileStream(ipaPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (var req = new HttpRequestMessage(HttpMethod.Post, _baseHttpUrl + "/upload-ipa"))
                {
                    if (!string.IsNullOrEmpty(_authToken))
                        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _authToken);
                    req.Headers.Add("X-File-Name", fileName);
                    req.Content = new StreamContent(fs);
                    req.Content.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");

                    var sw = Stopwatch.StartNew();
                    using (var resp = await _http.SendAsync(req))
                    {
                        string body = await resp.Content.ReadAsStringAsync();
                        sw.Stop();

                        if (!resp.IsSuccessStatusCode)
                        {
                            throw new InvalidOperationException(string.Format("HTTP {0}: {1}", (int)resp.StatusCode, body));
                        }

                        var doc = _json.DeserializeObject(body) as Dictionary<string, object>;
                        string appName = (doc != null && doc.ContainsKey("appName")) ? Convert.ToString(doc["appName"]) : fileName;
                        string bundleId = (doc != null && doc.ContainsKey("bundleId")) ? Convert.ToString(doc["bundleId"]) : "";
                        double simMs = (doc != null && doc.ContainsKey("elapsedMs")) ? Convert.ToDouble(doc["elapsedMs"]) : 0;

                        AppendLog(string.Format("Launched {0} ({1}) in {2:F2}s (Mac patch+install: {3:F0}ms)!", appName, bundleId, sw.Elapsed.TotalSeconds, simMs));
                        SetBanner(string.Format("Running: {0} ({1})", appName, bundleId), string.Format("{0} FPS", _currentFps), Color.FromRgb(46, 213, 115));
                    }
                }
            }
            catch (Exception ex)
            {
                AppendLog("IPA install failed: " + ex.Message);
                SetBanner("Install failed: " + ex.Message, "Error", Color.FromRgb(235, 77, 75));
            }
        }

        private async void BtnPullGhIpa_Click(object sender, RoutedEventArgs e)
        {
            BtnPullGhIpa.IsEnabled = false;
            try
            {
                AppendLog("Checking latest completed IPA build on GitHub Actions...");
                using (var cts = new CancellationTokenSource(TimeSpan.FromMinutes(2)))
                {
                    var lsRes = await RunProcessAsync("gh", string.Format("run list --repo {0} --workflow build-bench-ipa.yml --status success --limit 1 --json databaseId", DefaultRepo), cts.Token);
                    if (lsRes.ExitCode != 0 || string.IsNullOrWhiteSpace(lsRes.Output))
                        throw new InvalidOperationException("No successful build-bench-ipa run found.");

                    var arr = _json.DeserializeObject(lsRes.Output) as object[];
                    if (arr == null || arr.Length == 0)
                        throw new InvalidOperationException("No completed IPA build artifact found.");

                    var first = arr[0] as Dictionary<string, object>;
                    long runId = Convert.ToInt64(first["databaseId"]);
                    string dlDir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "ipaviewer_gh_" + runId);
                    if (Directory.Exists(dlDir)) Directory.Delete(dlDir, true);

                    var dlRes = await RunProcessAsync("gh", string.Format("run download {0} --repo {1} --dir \"{2}\"", runId, DefaultRepo, dlDir), cts.Token);
                    if (dlRes.ExitCode != 0) throw new InvalidOperationException(dlRes.Output);

                    string ipa = Directory.GetFiles(dlDir, "*.ipa", SearchOption.AllDirectories).FirstOrDefault();
                    if (ipa == null) throw new FileNotFoundException("Downloaded artifact contained no .ipa file.");

                    string dest = System.IO.Path.Combine(FindWorkspaceRoot(), System.IO.Path.GetFileName(ipa));
                    File.Copy(ipa, dest, overwrite: true);
                    AppendLog(string.Format("Pulled {0} from Run #{1}.", System.IO.Path.GetFileName(dest), runId));
                    SetWatchedIpa(dest, armOnly: false);
                    if (_ws != null && _ws.State == WebSocketState.Open)
                        await UploadAndLaunchIpaAsync(dest);
                }
            }
            catch (Exception ex)
            {
                AppendLog("GitHub pull error: " + ex.Message);
            }
            finally
            {
                BtnPullGhIpa.IsEnabled = true;
            }
        }

        // -------------------------------------------------------------------------
        // 4. Device Hardware Controls & Clean Session Shutdown
        // -------------------------------------------------------------------------
        private async void BtnHome_Click(object sender, RoutedEventArgs e)
        {
            await SendControlJsonAsync(new Dictionary<string, object> { { "type", "button" }, { "name", "home" } });
        }

        private async void BtnRotate_Click(object sender, RoutedEventArgs e)
        {
            string next = _orientation == "PORTRAIT" ? "LANDSCAPE" : "PORTRAIT";
            await SendControlJsonAsync(new Dictionary<string, object> { { "type", "rotate" }, { "orientation", next } });
        }

        private void BtnScreenshot_Click(object sender, RoutedEventArgs e)
        {
            if (_latestFrameBytes == null || _latestFrameBytes.Length == 0)
            {
                AppendLog("No live frame available to save.");
                return;
            }
            string dir = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "IPA Viewer");
            Directory.CreateDirectory(dir);
            string path = System.IO.Path.Combine(dir, string.Format("iphone-{0:yyyyMMdd-HHmmss}.jpg", DateTime.Now));
            File.WriteAllBytes(path, _latestFrameBytes);
            AppendLog("Saved screenshot: " + path);
        }

        private void BtnToggleSidebar_Click(object sender, RoutedEventArgs e)
        {
            _sidebarVisible = !_sidebarVisible;
            if (_sidebarVisible)
            {
                SidebarColumn.Width = new GridLength(285);
                SidebarPanel.Visibility = Visibility.Visible;
                BtnToggleSidebar.Content = "Phone Only";
                Width = Math.Max(Width, 760);
            }
            else
            {
                SidebarColumn.Width = new GridLength(0);
                SidebarPanel.Visibility = Visibility.Collapsed;
                BtnToggleSidebar.Content = "Show Studio";
                Width = 490;
            }
        }

        private async void BtnStopSession_Click(object sender, RoutedEventArgs e)
        {
            BtnStopSession.IsEnabled = false;
            if (_provisionCts != null) _provisionCts.Cancel();
            AppendLog("Stopping remote Apple Silicon Simulator session...");
            await SendControlJsonAsync(new Dictionary<string, object> { { "type", "shutdown" } });
            await DisconnectWebSocketAsync();

            if (_activeRunId.HasValue)
            {
                long rid = _activeRunId.Value;
                _activeRunId = null;
                using (var cts = new CancellationTokenSource(TimeSpan.FromSeconds(15)))
                {
                    await RunProcessAsync("gh", string.Format("run cancel {0} --repo {1}", rid, DefaultRepo), cts.Token);
                }
                AppendLog(string.Format("Cancelled GitHub Actions Run #{0} cleanly.", rid));
            }
            ResetDisconnectedUi();
        }

        private async Task DisconnectWebSocketAsync()
        {
            try
            {
                if (_wsCts != null) _wsCts.Cancel();
                if (_ws != null && _ws.State == WebSocketState.Open)
                {
                    await _ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "Client closing", CancellationToken.None);
                }
            }
            catch { }
            finally
            {
                if (_ws != null) _ws.Dispose();
                _ws = null;
            }
        }

        private void ResetDisconnectedUi()
        {
            BtnStartSession.IsEnabled = true;
            BtnStopSession.IsEnabled = false;
            IdleOverlay.Visibility = Visibility.Visible;
            TxtIdleHint.Text = "Click 'Start Live iPhone' to boot a real 60 FPS Apple Silicon iOS Simulator on GitHub Actions, then drag any .ipa here.";
            SetBanner("Session offline", "Offline", Color.FromRgb(102, 106, 128));
        }

        private async void Window_Closing(object sender, System.ComponentModel.CancelEventArgs e)
        {
            if (_ipaWatcher != null) _ipaWatcher.Dispose();
            if (_provisionCts != null) _provisionCts.Cancel();
            if (_ws != null && _ws.State == WebSocketState.Open && string.IsNullOrEmpty(_startup.ConnectUrl))
            {
                await SendControlJsonAsync(new Dictionary<string, object> { { "type", "shutdown" } });
            }
        }

        private struct ProcResult
        {
            public int ExitCode;
            public string Output;
        }

        private static async Task<ProcResult> RunProcessAsync(string fileName, string arguments, CancellationToken ct)
        {
            var psi = new ProcessStartInfo
            {
                FileName = fileName,
                Arguments = arguments,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };
            using (var proc = new Process { StartInfo = psi })
            {
                proc.Start();
                using (ct.Register(() =>
                {
                    try { if (!proc.HasExited) proc.Kill(); } catch { }
                }))
                {
                    var outTask = proc.StandardOutput.ReadToEndAsync();
                    var errTask = proc.StandardError.ReadToEndAsync();
                    await Task.Run(() => proc.WaitForExit(), ct);
                    string stdout = await outTask;
                    string stderr = await errTask;
                    return new ProcResult
                    {
                        ExitCode = proc.ExitCode,
                        Output = string.IsNullOrWhiteSpace(stdout) ? stderr.Trim() : stdout.Trim()
                    };
                }
            }
        }
    }
}
