using System.Diagnostics;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace BodockInstaller;

internal sealed class MainForm : Form
{
#if INSTALLER_CODOCK
    private const string StartUrl = "https://windows.codock.install.753210.xyz/";
    private const string WindowTitle = "Codock Studio 인스톨러";
    private const string LockedAppId = "codock";
#else
    private const string StartUrl = "https://windows.bodock.install.753210.xyz/";
    private const string WindowTitle = "Bo-dock 인스톨러";
    private const string LockedAppId = "bodock";
#endif
    private const string LauncherUaToken = " bodock-inst";
    private const int MaxWebMessageBytes = 65536;

    private readonly WebView2 _webView;
    private readonly Label _statusLabel;
    private readonly InstallEngine _engine = new();
    private readonly SemaphoreSlim _installGate = new(1, 1);

    public MainForm()
    {
        Text = WindowTitle;
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96f, 96f);
        Size = new Size(720, 520);
        MinimumSize = new Size(720, 520);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(7, 11, 20);

        _statusLabel = new Label
        {
            Dock = DockStyle.Fill,
            ForeColor = Color.FromArgb(226, 232, 240),
            BackColor = Color.FromArgb(7, 11, 20),
            TextAlign = ContentAlignment.MiddleCenter,
            Font = new Font("Segoe UI", 11f, FontStyle.Regular),
            Text = "인스톨러를 준비하는 중...",
            Visible = true,
        };

        _webView = new WebView2
        {
            Dock = DockStyle.Fill,
            DefaultBackgroundColor = Color.FromArgb(7, 11, 20),
            Visible = false,
        };

        Controls.Add(_webView);
        Controls.Add(_statusLabel);

        Load += OnFormLoadAsync;
    }

    private async void OnFormLoadAsync(object? sender, EventArgs e)
    {
        try
        {
            SetStatusText("Microsoft Edge WebView2 런타임을 확인하는 중...");
            if (!WebView2Bootstrapper.IsRuntimeInstalled(out _))
            {
                var installChoice = MessageBox.Show(
                    this,
                    "이 인스톨러를 실행하려면 Microsoft Edge WebView2 런타임이 필요합니다.\n\n" +
                    "지금 Microsoft 공식 WebView2 런타임을 다운로드해 설치할까요?\n" +
                    "('아니오'를 선택하면 웹 브라우저에서 직접 설치할 수 있습니다.)",
                    WindowTitle,
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Information);

                if (installChoice != DialogResult.Yes)
                {
                    OfferBrowserFallbackAndExit(
                        $"WebView2 런타임 설치가 취소되었습니다.\n\n웹 브라우저에서 {StartUrl} 에 접속해 직접 설치할까요?");
                    return;
                }

                var installed = await WebView2Bootstrapper.DownloadAndInstallAsync(
                    SetStatusText,
                    CancellationToken.None);

                if (!installed)
                {
                    OfferBrowserFallbackAndExit(
                        $"WebView2 런타임 설치가 완료되지 않았습니다.\n\n웹 브라우저에서 {StartUrl} 에 접속해 직접 설치할까요?");
                    return;
                }
            }

            SetStatusText("Microsoft Visual C++ 런타임을 확인하는 중...");
            if (!VcRedistBootstrapper.IsRuntimeInstalled(out _))
            {
                var vcChoice = MessageBox.Show(
                    this,
                    "앱 실행에 필요한 Microsoft Visual C++ 2015-2022 재배포 가능 패키지(x64)가 설치되어 있지 않습니다.\n\n" +
                    "지금 Microsoft 공식 패키지를 다운로드해 설치할까요?\n" +
                    "('아니오'를 선택하면 설치를 건너뛰고 계속 진행합니다.)",
                    WindowTitle,
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Information);

                if (vcChoice == DialogResult.Yes)
                {
                    try
                    {
                        var vcInstalled = await VcRedistBootstrapper.DownloadAndInstallAsync(
                            SetStatusText,
                            CancellationToken.None);

                        if (!vcInstalled)
                        {
                            MessageBox.Show(
                                this,
                                "Visual C++ 런타임 설치가 완료되지 않았습니다.\n앱 실행 시 런타임이 필요할 수 있습니다. 인스톨러는 계속 진행합니다.",
                                WindowTitle,
                                MessageBoxButtons.OK,
                                MessageBoxIcon.Warning);
                        }
                    }
                    catch (Exception vcEx)
                    {
                        Trace.TraceWarning($"[BodockInstaller] VC++ Redistributable install failed: {vcEx}");
                        MessageBox.Show(
                            this,
                            $"Visual C++ 런타임 설치 중 오류가 발생했습니다.\n{vcEx.Message}\n\n인스톨러는 계속 진행합니다.",
                            WindowTitle,
                            MessageBoxButtons.OK,
                            MessageBoxIcon.Warning);
                    }
                }
            }

            SetStatusText("인스톨러 화면을 불러오는 중...");

            var userDataFolder = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Bo-dock-Installer",
                "WebView2");

            var env = await CoreWebView2Environment.CreateAsync(userDataFolder: userDataFolder);
            await _webView.EnsureCoreWebView2Async(env);

            var core = _webView.CoreWebView2;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.UserAgent = core.Settings.UserAgent + LauncherUaToken;

            core.NavigationStarting += OnNavigationStarting;
            core.NewWindowRequested += OnNewWindowRequested;
            core.WebMessageReceived += OnWebMessageReceivedAsync;

            _statusLabel.Visible = false;
            _webView.Visible = true;

            // Zero silent install on startup: only load the installer web UI.
            core.Navigate(StartUrl);
        }
        catch (Exception ex)
        {
            Trace.TraceError($"[BodockInstaller] WebView2 initialization failed: {ex}");
            MessageBox.Show(
                this,
                $"WebView2 런타임을 초기화하지 못했습니다.\n{ex.Message}\n\n웹 브라우저에서 {StartUrl} 에 직접 접속해 설치할 수 있습니다.",
                WindowTitle,
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            ExitGracefully();
        }
    }

    private void OfferBrowserFallbackAndExit(string message)
    {
        var openBrowser = MessageBox.Show(
            this,
            message,
            WindowTitle,
            MessageBoxButtons.YesNo,
            MessageBoxIcon.Information);

        if (openBrowser == DialogResult.Yes)
        {
            TryOpenExternalUrl(StartUrl, out _);
        }

        ExitGracefully();
    }

    private void ExitGracefully()
    {
        if (IsDisposed)
        {
            Application.Exit();
            return;
        }

        if (IsHandleCreated)
        {
            BeginInvoke(() =>
            {
                try
                {
                    if (!IsDisposed)
                        Close();
                }
                finally
                {
                    Application.Exit();
                }
            });
        }
        else
        {
            Close();
            Application.Exit();
        }
    }

    private void SetStatusText(string text)
    {
        if (IsDisposed)
            return;

        if (InvokeRequired)
        {
            BeginInvoke(() =>
            {
                if (!IsDisposed)
                    _statusLabel.Text = text;
            });
        }
        else
        {
            _statusLabel.Text = text;
        }
    }

    private void OnNavigationStarting(object? sender, CoreWebView2NavigationStartingEventArgs e)
    {
        if (UrlValidator.IsAllowedOrigin(e.Uri))
        {
            return;
        }

        e.Cancel = true;

        if (UrlValidator.IsAllowedExternalUrl(e.Uri))
        {
            HandleExternalOpen(e.Uri);
        }
        else
        {
            Trace.TraceWarning($"[BodockInstaller] Blocked navigation to untrusted URL: {e.Uri}");
        }
    }

    private void OnNewWindowRequested(object? sender, CoreWebView2NewWindowRequestedEventArgs e)
    {
        e.Handled = true;

        if (UrlValidator.IsAllowedExternalUrl(e.Uri))
        {
            HandleExternalOpen(e.Uri);
        }
        else
        {
            Trace.TraceWarning($"[BodockInstaller] Blocked popup to untrusted URL: {e.Uri}");
        }
    }

    private void HandleExternalOpen(string url)
    {
        if (!TryOpenExternalUrl(url, out var error))
        {
            PostMessage(new { type = "error", message = $"외부 브라우저를 열지 못했습니다: {error}" });
        }
    }

    private static bool TryOpenExternalUrl(string url, out string? error)
    {
        if (!UrlValidator.IsAllowedExternalUrl(url))
        {
            error = $"허용되지 않은 URL입니다: {url}";
            Trace.TraceWarning($"[BodockInstaller] Rejected external URL open: {url}");
            return false;
        }

        try
        {
            Process.Start(new ProcessStartInfo(url)
            {
                UseShellExecute = true,
            });
            error = null;
            return true;
        }
        catch (Exception ex)
        {
            error = ex.Message;
            Trace.TraceError($"[BodockInstaller] Failed to open external URL '{url}': {ex}");
            return false;
        }
    }

    private async void OnWebMessageReceivedAsync(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        var core = _webView.CoreWebView2;
        if (core is null || !UrlValidator.IsAllowedOrigin(core.Source) || !UrlValidator.IsAllowedOrigin(e.Source))
        {
            return;
        }

        string raw;
        try
        {
            raw = e.WebMessageAsJson;
        }
        catch
        {
            return;
        }

        if (string.IsNullOrWhiteSpace(raw) || raw.Length > MaxWebMessageBytes)
        {
            PostMessage(new { type = "error", message = "요청 메시지가 올바르지 않습니다." });
            return;
        }

        WebInstallRequest? request;
        try
        {
            request = JsonSerializer.Deserialize<WebInstallRequest>(raw);
        }
        catch
        {
            PostMessage(new { type = "error", message = "요청 JSON을 해석하지 못했습니다." });
            return;
        }

        if (request is null)
        {
            return;
        }

        if (string.Equals(request.Action, "openExternal", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(request.Action, "openUrl", StringComparison.OrdinalIgnoreCase))
        {
            if (string.IsNullOrWhiteSpace(request.Url) || !UrlValidator.IsAllowedExternalUrl(request.Url))
            {
                PostMessage(new { type = "error", message = $"허용되지 않은 외부 URL입니다: {request.Url}" });
                return;
            }
            HandleExternalOpen(request.Url);
            return;
        }

        if (!string.Equals(request.Action, "install", StringComparison.OrdinalIgnoreCase))
        {
            return;
        }

        if (!await _installGate.WaitAsync(0))
        {
            PostMessage(new { type = "error", message = "이미 설치가 진행 중입니다." });
            return;
        }

        try
        {
            if (request.Apps is null || request.Apps.Count == 0)
            {
                PostMessage(new { type = "error", message = "설치할 앱이 선택되지 않았습니다." });
                return;
            }

            var options = request.Options ?? new WebInstallOptions();
            var results = new List<WebInstallResultItem>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var item in request.Apps)
            {
                if (!AppCatalog.TryGet(item.Id, out var descriptor))
                {
                    PostMessage(new { type = "error", message = $"허용되지 않은 앱 ID입니다: {item.Id}" });
                    return;
                }
                if (!string.IsNullOrEmpty(LockedAppId) &&
                    !string.Equals(descriptor.Id, LockedAppId, StringComparison.OrdinalIgnoreCase))
                {
                    PostMessage(new { type = "error", message = $"이 인스톨러는 {LockedAppId} 전용입니다: {descriptor.Id}" });
                    return;
                }
                if (!seen.Add(descriptor.Id))
                {
                    continue;
                }
                if (!UrlValidator.IsAllowedDownloadUrl(item.DownloadUrl))
                {
                    PostMessage(new { type = "error", message = $"허용되지 않은 다운로드 URL입니다: {item.DownloadUrl}" });
                    return;
                }

                var result = await _engine.InstallSingleAsync(
                    descriptor,
                    item.DownloadUrl!,
                    options,
                    (appId, msg) => PostMessage(new { type = "progress", app = appId, message = msg }),
                    CancellationToken.None,
                    item.Sha256);

                results.Add(result);
            }

            PostMessage(new { type = "complete", results });
        }
        catch (Exception ex)
        {
            PostMessage(new { type = "error", message = ex.Message });
        }
        finally
        {
            _installGate.Release();
        }
    }

    private void PostMessage(object payload)
    {
        if (IsDisposed)
            return;

        var json = JsonSerializer.Serialize(payload);
        PostJsonToWeb(json);
    }

    internal void PostJsonToWeb(string json)
    {
        UiThreadDispatcher.Dispatch(
            isDisposed: IsDisposed,
            invokeRequired: InvokeRequired,
            beginInvoke: action => BeginInvoke(action),
            action: () =>
            {
                if (!IsDisposed)
                    _webView.CoreWebView2?.PostWebMessageAsJson(json);
            });
    }
}
