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
    private readonly InstallEngine _engine = new();
    private readonly SemaphoreSlim _installGate = new(1, 1);

    public MainForm()
    {
        Text = WindowTitle;
        Width = 920;
        Height = 720;
        MinimumSize = new Size(640, 520);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(7, 11, 20);

        _webView = new WebView2
        {
            Dock = DockStyle.Fill,
            DefaultBackgroundColor = Color.FromArgb(7, 11, 20),
        };
        Controls.Add(_webView);

        Load += OnFormLoadAsync;
    }

    private async void OnFormLoadAsync(object? sender, EventArgs e)
    {
        try
        {
            var userDataFolder = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Bo-dock-Installer",
                "WebView2");

            var env = await CoreWebView2Environment.CreateAsync(userDataFolder: userDataFolder);
            await _webView.EnsureCoreWebView2Async(env);

            var core = _webView.CoreWebView2;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.UserAgent = core.Settings.UserAgent + LauncherUaToken;

            core.NavigationStarting += OnNavigationStarting;
            core.WebMessageReceived += OnWebMessageReceivedAsync;

            // Zero silent install on startup: only load the installer web UI.
            core.Navigate(StartUrl);
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                this,
                $"WebView2 런타임을 초기화하지 못했습니다.\n{ex.Message}\n\n웹 브라우저에서 {StartUrl} 에 직접 접속해 설치할 수 있습니다.",
                WindowTitle,
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }
    }

    private void OnNavigationStarting(object? sender, CoreWebView2NavigationStartingEventArgs e)
    {
        if (!UrlValidator.IsAllowedOrigin(e.Uri))
        {
            e.Cancel = true;
        }
    }

    private async void OnWebMessageReceivedAsync(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        var core = _webView.CoreWebView2;
        if (core is null || !UrlValidator.IsAllowedOrigin(core.Source))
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

        if (request is null || !string.Equals(request.Action, "install", StringComparison.OrdinalIgnoreCase))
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
                    CancellationToken.None);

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
        if (IsDisposed || _webView.CoreWebView2 is null)
            return;

        var json = JsonSerializer.Serialize(payload);
        if (InvokeRequired)
        {
            BeginInvoke(() => _webView.CoreWebView2?.PostWebMessageAsJson(json));
        }
        else
        {
            _webView.CoreWebView2.PostWebMessageAsJson(json);
        }
    }
}
