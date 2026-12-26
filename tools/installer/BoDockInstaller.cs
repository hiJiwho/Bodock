using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

[assembly: AssemblyTitle("Bodock Online Installer")]
[assembly: AssemblyDescription("Bodock 온라인 설치 및 관리 마법사")]
[assembly: AssemblyCompany("Bodock / Boardest Team")]
[assembly: AssemblyProduct("Bodock Online Installer")]
[assembly: AssemblyCopyright("Copyright © 2026 Bodock. All rights reserved.")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

namespace BoDockInstaller
{
    public class InstallerForm : Form
    {
        // =========================================================================
        // Security Policy: Only https://boardest-windows-installer.web.app is allowed
        // =========================================================================
        private const string TrustedHost = "boardest-windows-installer.web.app";
        private const string TrustedInstallerUrl = "https://boardest-windows-installer.web.app/bodock";
        private const string CustomUserAgentTag = "bodock-win-install";
        private const string ProductVersion = "1.0.0";
        private const string CanonicalLauncherPackageUrl = "https://github.com/hiJiwho/Bodock-releases/releases/latest/download/bodock-launcher-windows.zip";
        private const string LegacyShortcutName = "Bo-dock (Legacy).lnk";
        private const string RunRegPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string RunRegValueName = "BoDockClass";
        private const string LegacyRunRegValueName = "BoDock";
        private const string UninstallRegPath = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\BoDock";

        private WebView2 _webView;
        private string _installDir;
        private string _defaultVariant = "launcher";
        private string _installedExePath = "";
        private string _tempWorkDir = "";
        private bool _isUninstall = false;
        private bool _isBusy = false;
        private bool _scheduleSelfDestructOnExit = false;

        public InstallerForm()
        {
            // Enable TLS 1.2 (and TLS 1.3 when available on .NET 4.8+)
            try
            {
                ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072 | (SecurityProtocolType)12288;
            }
            catch
            {
                ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            }

            DetectModeAndVariant();

            _installDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Programs",
                "BoDock"
            );

            _tempWorkDir = Path.Combine(Path.GetTempPath(), "BoDockOnlineInstaller_" + Process.GetCurrentProcess().Id);

            this.Text = _isUninstall
                ? "Bodock 제거 마법사"
                : "Bodock 온라인 설치 마법사";

            this.ClientSize = new Size(760, 585);
            this.FormBorderStyle = FormBorderStyle.FixedSingle;
            this.MaximizeBox = false;
            this.MinimizeBox = true;
            this.ControlBox = true;
            this.StartPosition = FormStartPosition.CenterScreen;
            this.BackColor = Color.FromArgb(11, 12, 16);

            try
            {
                this.Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            }
            catch { }

            _webView = new WebView2();
            _webView.Dock = DockStyle.Fill;
            _webView.DefaultBackgroundColor = Color.FromArgb(11, 12, 16);
            this.Controls.Add(_webView);

            this.Load += async (s, e) =>
            {
                await InitializeWebViewAsync();
            };
        }

        private void DetectModeAndVariant()
        {
            string exeName = "";
            try
            {
                exeName = Path.GetFileNameWithoutExtension(Application.ExecutablePath).ToLowerInvariant();
            }
            catch { }

            if (exeName.Contains("uninstall") || exeName.Contains("uninst"))
            {
                _isUninstall = true;
            }
            if (exeName.Contains("tools"))
            {
                _defaultVariant = "tools";
            }

            string[] args = Environment.GetCommandLineArgs();
            for (int i = 1; i < args.Length; i++)
            {
                string arg = (args[i] ?? "").Trim().ToLowerInvariant();
                if (arg == "--uninstall" || arg == "-uninstall" || arg == "/uninstall")
                {
                    _isUninstall = true;
                }
                else if (arg == "--tools" || arg == "/tools")
                {
                    _defaultVariant = "tools";
                }
                else if (arg == "--launcher" || arg == "/launcher")
                {
                    _defaultVariant = "launcher";
                }
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (_isBusy && e.CloseReason == CloseReason.UserClosing)
            {
                var res = MessageBox.Show(
                    "Bodock 설치(또는 제거)가 진행 중입니다.\r\n작업을 중단하고 창을 닫으시겠습니까?",
                    "작업 취소 확인",
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Question
                );
                if (res != DialogResult.Yes)
                {
                    e.Cancel = true;
                    return;
                }
            }
            base.OnFormClosing(e);
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            CleanupTempDir();
            if (_scheduleSelfDestructOnExit)
            {
                ScheduleSelfDestruct();
            }
            base.OnFormClosed(e);
        }

        private bool IsTrustedOrigin(string urlString)
        {
            if (string.IsNullOrEmpty(urlString)) return false;
            Uri uri;
            if (!Uri.TryCreate(urlString, UriKind.Absolute, out uri)) return false;
            return string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)
                && string.Equals(uri.Host, TrustedHost, StringComparison.OrdinalIgnoreCase);
        }

        private static string NormalizeDownloadUrl(string urlString)
        {
            if (string.IsNullOrEmpty(urlString)) return urlString;
            Uri uri;
            if (!Uri.TryCreate(urlString, UriKind.Absolute, out uri)) return urlString;
            if (!string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)) return urlString;
            if (!string.Equals(uri.Host, "github.com", StringComparison.OrdinalIgnoreCase)) return urlString;
            string path = uri.AbsolutePath ?? "";
            if (path.StartsWith("/hiJiwho/Bodock-store/", StringComparison.OrdinalIgnoreCase)
                && path.IndexOf("bodock-latest", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                return CanonicalLauncherPackageUrl;
            }
            return urlString;
        }

        private bool IsAllowedDownloadUrl(string urlString)
        {
            return IsAllowedDownloadUrl(urlString, false);
        }

        private bool IsAllowedDownloadUrl(string urlString, bool isRedirect)
        {
            if (string.IsNullOrEmpty(urlString)) return false;
            Uri uri;
            if (!Uri.TryCreate(urlString, UriKind.Absolute, out uri)) return false;
            if (!string.Equals(uri.Scheme, "https", StringComparison.OrdinalIgnoreCase)) return false;
            if (!string.IsNullOrEmpty(uri.UserInfo)) return false;
            string host = uri.Host.ToLowerInvariant();
            if (host == "github.com" && (
                    uri.AbsolutePath.StartsWith("/hiJiwho/Bodock/", StringComparison.OrdinalIgnoreCase)
                    || uri.AbsolutePath.StartsWith("/hiJiwho/Bodock-releases/", StringComparison.OrdinalIgnoreCase)
                    || uri.AbsolutePath.StartsWith("/hiJiwho/Bodock-store/", StringComparison.OrdinalIgnoreCase)))
                return true;
            if (host == TrustedHost) return true;
            if (isRedirect && (host == "objects.githubusercontent.com" || host == "release-assets.githubusercontent.com"))
                return true;
            return false;
        }

        private async Task InitializeWebViewAsync()
        {
            try
            {
                string userDataFolder = Path.Combine(Path.GetTempPath(), "BoDockInstaller_WebView2");
                var env = await CoreWebView2Environment.CreateAsync(null, userDataFolder);
                await _webView.EnsureCoreWebView2Async(env);

                _webView.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
                _webView.CoreWebView2.Settings.AreDevToolsEnabled = false;
                _webView.CoreWebView2.Settings.IsStatusBarEnabled = false;
                _webView.CoreWebView2.Settings.IsZoomControlEnabled = false;

                try
                {
                    string defaultUa = _webView.CoreWebView2.Settings.UserAgent;
                    if (!string.IsNullOrEmpty(defaultUa) && !defaultUa.Contains(CustomUserAgentTag))
                    {
                        _webView.CoreWebView2.Settings.UserAgent = defaultUa + " " + CustomUserAgentTag;
                    }
                    else if (string.IsNullOrEmpty(defaultUa))
                    {
                        _webView.CoreWebView2.Settings.UserAgent = CustomUserAgentTag;
                    }
                }
                catch { }

                _webView.CoreWebView2.NavigationStarting += (s, args) =>
                {
                    if (args.Uri.StartsWith("about:blank", StringComparison.OrdinalIgnoreCase)
                        || args.Uri.StartsWith("data:", StringComparison.OrdinalIgnoreCase))
                    {
                        return;
                    }
                    if (!IsTrustedOrigin(args.Uri))
                    {
                        args.Cancel = true;
                    }
                };

                _webView.CoreWebView2.NavigationCompleted += (s, args) =>
                {
                    if (!args.IsSuccess)
                    {
                        ShowOfflineErrorPage(null);
                    }
                };

                _webView.CoreWebView2.NewWindowRequested += (s, args) =>
                {
                    args.Handled = true;
                };

                _webView.CoreWebView2.WebMessageReceived += OnWebMessageReceived;

                NavigateToOnlineSite();
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    this,
                    "WebView2 런타임을 찾지 못했거나 초기화하지 못했습니다.\n" +
                    "Microsoft Edge WebView2 런타임을 설치한 뒤 다시 실행해 주세요.\n\n" +
                    ex.Message,
                    "Bodock 인스톨러",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                Application.Exit();
            }
        }

        private void NavigateToOnlineSite()
        {
            string modeParam = _isUninstall ? "uninstall" : "install";
            string url = string.Format(
                "{0}?mode={1}&variant={2}&ver={3}&t={4}",
                TrustedInstallerUrl,
                modeParam,
                Uri.EscapeDataString(_defaultVariant),
                Uri.EscapeDataString(ProductVersion),
                DateTime.UtcNow.Ticks
            );
            _webView.CoreWebView2.Navigate(url);
        }

        private void ShowOfflineErrorPage(string customMessage)
        {
            if (this.IsDisposed || _webView == null || _webView.CoreWebView2 == null) return;
            string desc = string.IsNullOrEmpty(customMessage)
                ? "인터넷에 연결할 수 없습니다. 네트워크 상태를 확인한 후 [다시 시도]를 눌러주세요."
                : customMessage;

            string html = @"<!DOCTYPE html>
<html lang=""ko"">
<head>
  <meta charset=""UTF-8"">
  <title>네트워크 연결 필요 - Bodock</title>
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; user-select: none; font-family: -apple-system, BlinkMacSystemFont, 'Pretendard', 'Segoe UI', sans-serif; }
    body { background: #0B0C10; color: #FFFFFE; width: 100vw; height: 100vh; display: flex; align-items: center; justify-content: center; }
    .card { background: #16161A; border: 1.5px solid rgba(239, 69, 101, 0.4); border-radius: 16px; padding: 32px 28px; width: 520px; max-width: 90vw; text-align: center; box-shadow: 0 12px 40px rgba(0, 0, 0, 0.6); }
    .icon { font-size: 44px; margin-bottom: 12px; }
    h2 { font-size: 19px; font-weight: 800; color: #fff; margin-bottom: 10px; }
    p { font-size: 12.5px; color: rgba(255, 255, 255, 0.72); line-height: 1.55; margin-bottom: 24px; }
    .btn-row { display: flex; justify-content: center; gap: 10px; }
    .btn { padding: 10px 20px; border-radius: 9px; font-size: 13px; font-weight: 700; border: none; cursor: pointer; }
    .btn-primary { background: linear-gradient(135deg, #00F5D4, #00C9AD); color: #0B0C10; }
    .btn-secondary { background: rgba(255, 255, 255, 0.08); color: #fff; border: 1px solid rgba(255, 255, 255, 0.14); }
  </style>
</head>
<body>
  <div class=""card"">
    <div class=""icon"">📡</div>
    <h2>인터넷 연결이 필요합니다</h2>
    <p>" + WebUtility.HtmlEncode(desc) + @"</p>
    <div class=""btn-row"">
      <button class=""btn btn-secondary"" onclick=""window.chrome.webview.postMessage(JSON.stringify({action:'close'}))"">닫기</button>
      <button class=""btn btn-primary"" onclick=""window.chrome.webview.postMessage(JSON.stringify({action:'retry'}))"">다시 시도 ↻</button>
    </div>
  </div>
</body>
</html>";
            _webView.CoreWebView2.NavigateToString(html);
        }

        private void PostJsonToWeb(string json)
        {
            if (this.IsDisposed) return;
            Action postOnUiThread = () =>
            {
                try
                {
                    if (!this.IsDisposed && _webView != null && _webView.CoreWebView2 != null)
                    {
                        _webView.CoreWebView2.PostWebMessageAsString(json);
                    }
                }
                catch { }
            };
            try
            {
                if (this.InvokeRequired)
                {
                    this.BeginInvoke(postOnUiThread);
                }
                else
                {
                    postOnUiThread();
                }
            }
            catch { }
        }

        private void OnWebMessageReceived(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            try
            {
                string senderUrl = e.Source ?? "";
                string currentUrl = (_webView != null && _webView.CoreWebView2 != null) ? (_webView.CoreWebView2.Source ?? "") : "";

                bool senderIsTrustedOrigin = IsTrustedOrigin(senderUrl);
                bool viewIsTrustedOrigin = IsTrustedOrigin(currentUrl);
                bool isOfflinePage = senderUrl.StartsWith("about:blank", StringComparison.OrdinalIgnoreCase)
                    && currentUrl.StartsWith("about:blank", StringComparison.OrdinalIgnoreCase);

                if (!(senderIsTrustedOrigin && viewIsTrustedOrigin) && !isOfflinePage) return;

                string json = e.TryGetWebMessageAsString();
                if (string.IsNullOrEmpty(json)) return;

                string action = ExtractJsonString(json, "action");
                string reqId = ExtractJsonString(json, "reqId");
                if (isOfflinePage && action != "retry" && action != "close") return;

                if (action == "uiReady")
                {
                    SendInitPayload();
                }
                else if (action == "retry")
                {
                    NavigateToOnlineSite();
                }
                else if (action == "minimize")
                {
                    this.WindowState = FormWindowState.Minimized;
                }
                else if (action == "close")
                {
                    if (!_isBusy)
                    {
                        Application.Exit();
                    }
                }
                else if (action == "killProcesses")
                {
                    _isBusy = true;
                    Task.Run(() => HandleKillProcesses(reqId));
                }
                else if (action == "downloadPackage")
                {
                    _isBusy = true;
                    string url = ExtractJsonString(json, "url");
                    string fileName = ExtractJsonString(json, "fileName");
                    Task.Run(() => HandleDownloadPackage(reqId, url, fileName));
                }
                else if (action == "extractAndCopyApp")
                {
                    _isBusy = true;
                    string zipPath = ExtractJsonString(json, "zipPath");
                    string variant = ExtractJsonString(json, "variant");
                    Task.Run(() => HandleExtractAndCopyApp(reqId, zipPath, variant));
                }
                else if (action == "createShortcutsAndAutostart")
                {
                    string exePath = ExtractJsonString(json, "exePath");
                    string variant = ExtractJsonString(json, "variant");
                    bool autostart = ExtractJsonBool(json, "autostart", true);
                    bool createDesktop = ExtractJsonBool(json, "createDesktop", true);
                    bool createStartMenu = ExtractJsonBool(json, "createStartMenu", true);
                    Task.Run(() => HandleCreateShortcutsAndAutostart(reqId, exePath, variant, autostart, createDesktop, createStartMenu));
                }
                else if (action == "launchApp")
                {
                    string exePath = ExtractJsonString(json, "exePath");
                    LaunchInstalledApp(exePath);
                    _isBusy = false;
                    Application.Exit();
                }
                else if (action == "uninstallApp")
                {
                    _isBusy = true;
                    Task.Run(() => HandleUninstallApp(reqId));
                }
            }
            catch { }
        }

        private void SendInitPayload()
        {
            string payload = string.Format(
                "{{\"type\":\"init\",\"platform\":\"windows\",\"mode\":\"{0}\",\"variant\":\"{1}\",\"installDir\":\"{2}\",\"appVersion\":\"{3}\"}}",
                _isUninstall ? "uninstall" : "install",
                EscapeJson(_defaultVariant),
                EscapeJson(_installDir),
                EscapeJson(ProductVersion)
            );
            PostJsonToWeb(payload);
        }

        private void SendOk(string reqId, string extraFieldsJson)
        {
            string extra = string.IsNullOrEmpty(extraFieldsJson) ? "" : ("," + extraFieldsJson);
            PostJsonToWeb(string.Format("{{\"reqId\":\"{0}\",\"ok\":true{1}}}", EscapeJson(reqId), extra));
        }

        private void SendError(string reqId, string message)
        {
            _isBusy = false;
            PostJsonToWeb(string.Format("{{\"reqId\":\"{0}\",\"ok\":false,\"error\":\"{1}\"}}", EscapeJson(reqId), EscapeJson(message ?? "Unknown error")));
        }

        // =========================================================================
        // Stage 1: Kill running Bo-dock processes
        // =========================================================================
        private void HandleKillProcesses(string reqId)
        {
            try
            {
                KillBoDockProcesses();
                SendOk(reqId, null);
            }
            catch (Exception ex)
            {
                SendError(reqId, "프로세스 종료 실패: " + ex.Message);
            }
        }

        private void KillBoDockProcesses()
        {
            string[] names = new string[] { "launcher3_app", "bodock_class", "bodock", "Bo-dock" };
            int currentPid = Process.GetCurrentProcess().Id;

            foreach (string name in names)
            {
                try
                {
                    Process[] procs = Process.GetProcessesByName(name);
                    foreach (Process p in procs)
                    {
                        if (p.Id == currentPid) continue;
                        try
                        {
                            if (p.CloseMainWindow())
                            {
                                p.WaitForExit(2000);
                            }
                            if (!p.HasExited)
                            {
                                p.Kill();
                                p.WaitForExit(3000);
                            }
                        }
                        catch (Exception ex)
                        {
                            Trace.WriteLine("[BoDockInstaller] Process stop skipped: " + ex.Message);
                        }
                    }
                }
                catch (Exception ex)
                {
                    Trace.WriteLine("[BoDockInstaller] Process enumeration skipped: " + ex.Message);
                }
            }

            // Also terminate any process whose executable resides inside _installDir
            try
            {
                foreach (Process p in Process.GetProcesses())
                {
                    using (p)
                    {
                        if (p.Id == currentPid) continue;
                        try
                        {
                            string path = p.MainModule != null ? p.MainModule.FileName : "";
                            if (!string.IsNullOrEmpty(path) && IsPathInsideDirectory(path, _installDir))
                            {
                                if (p.CloseMainWindow())
                                {
                                    p.WaitForExit(2000);
                                }
                                if (!p.HasExited)
                                {
                                    p.Kill();
                                    p.WaitForExit(3000);
                                }
                            }
                        }
                        catch (Exception ex)
                        {
                            Trace.WriteLine("[BoDockInstaller] Dir process stop skipped: " + ex.Message);
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                Trace.WriteLine("[BoDockInstaller] Dir process enumeration skipped: " + ex.Message);
            }

            Thread.Sleep(350);
        }

        // =========================================================================
        // Stage 2: Download ZIP package with streaming progress
        // =========================================================================
        private void HandleDownloadPackage(string reqId, string url, string fileName)
        {
            try
            {
                string resolvedUrl = NormalizeDownloadUrl(url);
                if (!string.Equals(resolvedUrl, url, StringComparison.Ordinal))
                {
                    Trace.WriteLine("[BoDockInstaller] Normalized legacy download URL: " + url + " -> " + resolvedUrl);
                }

                if (!IsAllowedDownloadUrl(resolvedUrl))
                {
                    SendError(reqId, "허용되지 않은 다운로드 주소입니다: " + resolvedUrl);
                    return;
                }

                Directory.CreateDirectory(_tempWorkDir);
                string safeName = string.IsNullOrEmpty(fileName) ? "bodock-windows.zip" : Path.GetFileName(fileName);
                string zipPath = Path.Combine(_tempWorkDir, safeName);
                if (File.Exists(zipPath)) File.Delete(zipPath);

                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(resolvedUrl);
                req.Method = "GET";
                req.AllowAutoRedirect = true;
                req.MaximumAutomaticRedirections = 10;
                req.UserAgent = "BoDockOnlineInstaller/" + ProductVersion;
                req.Timeout = 30000;
                req.ReadWriteTimeout = 60000;

                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    long totalBytes = resp.ContentLength;
                    long downloaded = 0;
                    int lastPercent = -1;
                    DateTime lastReport = DateTime.MinValue;

                    using (Stream respStream = resp.GetResponseStream())
                    using (FileStream fs = new FileStream(zipPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
                    {
                        byte[] buffer = new byte[65536];
                        int bytesRead;
                        while ((bytesRead = respStream.Read(buffer, 0, buffer.Length)) > 0)
                        {
                            fs.Write(buffer, 0, bytesRead);
                            downloaded += bytesRead;

                            int percent = (totalBytes > 0)
                                ? (int)Math.Min(100, (downloaded * 100L) / totalBytes)
                                : 0;

                            if (percent != lastPercent || (DateTime.UtcNow - lastReport).TotalMilliseconds >= 180)
                            {
                                lastPercent = percent;
                                lastReport = DateTime.UtcNow;
                                string progJson = string.Format(
                                    "{{\"type\":\"downloadProgress\",\"reqId\":\"{0}\",\"percent\":{1},\"downloadedBytes\":{2},\"totalBytes\":{3}}}",
                                    EscapeJson(reqId),
                                    percent,
                                    downloaded,
                                    totalBytes > 0 ? totalBytes : 0
                                );
                                PostJsonToWeb(progJson);
                            }
                        }
                    }
                }

                PostJsonToWeb(string.Format("{{\"type\":\"downloadProgress\",\"reqId\":\"{0}\",\"percent\":100}}", EscapeJson(reqId)));
                SendOk(reqId, string.Format("\"zipPath\":\"{0}\"", EscapeJson(zipPath)));
            }
            catch (Exception ex)
            {
                SendError(reqId, "패키지 다운로드 실패: " + ex.Message);
            }
        }

        // =========================================================================
        // Stage 3: Extract ZIP and copy to %LOCALAPPDATA%\Programs\BoDock
        // =========================================================================
        private void HandleExtractAndCopyApp(string reqId, string zipPath, string variant)
        {
            try
            {
                if (string.IsNullOrEmpty(zipPath) || !File.Exists(zipPath))
                {
                    SendError(reqId, "다운로드된 ZIP 파일을 찾을 수 없습니다.");
                    return;
                }

                if (!IsPathInsideDirectory(zipPath, _tempWorkDir))
                {
                    SendError(reqId, "허용되지 않은 ZIP 경로입니다.");
                    return;
                }
                string stagingDir = Path.Combine(_tempWorkDir, "extracted");
                if (Directory.Exists(stagingDir)) Directory.Delete(stagingDir, true);
                Directory.CreateDirectory(stagingDir);

                string rootFull = Path.GetFullPath(stagingDir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
                const int maxZipEntries = 25000;
                const long maxUnzippedBytes = 2L * 1024 * 1024 * 1024;
                long totalExtracted = 0;
                byte[] copyBuf = new byte[81920];
                using (ZipArchive archive = ZipFile.OpenRead(zipPath))
                {
                    if (archive.Entries.Count > maxZipEntries)
                        throw new InvalidOperationException("ZIP 항목 수가 허용 한도를 초과했습니다.");
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        string entryName = entry.FullName;
                        if (string.IsNullOrWhiteSpace(entryName)) continue;
                        if (Path.IsPathRooted(entryName) || (entryName.Length >= 2 && char.IsLetter(entryName[0]) && entryName[1] == ':'))
                            throw new InvalidOperationException("안전하지 않은 ZIP 경로가 거부되었습니다.");
                        int unixMode = (entry.ExternalAttributes >> 16) & 0xF000;
                        if (unixMode == 0xA000)
                            throw new InvalidOperationException("심볼릭 링크 ZIP 항목이 거부되었습니다.");
                        string destFull = Path.GetFullPath(Path.Combine(rootFull, entryName));
                        if (!destFull.StartsWith(rootFull, StringComparison.OrdinalIgnoreCase))
                            throw new InvalidOperationException("Zip-slip 경로 이탈이 차단되었습니다.");
                        if (entryName.EndsWith("/") || entryName.EndsWith("\\") || string.IsNullOrEmpty(entry.Name))
                        {
                            Directory.CreateDirectory(destFull);
                            continue;
                        }
                        string parent = Path.GetDirectoryName(destFull);
                        if (!string.IsNullOrEmpty(parent)) Directory.CreateDirectory(parent);
                        using (Stream srcStream = entry.Open())
                        using (FileStream dstStream = new FileStream(destFull, FileMode.Create, FileAccess.Write, FileShare.None))
                        {
                            int n;
                            while ((n = srcStream.Read(copyBuf, 0, copyBuf.Length)) > 0)
                            {
                                totalExtracted += n;
                                if (totalExtracted > maxUnzippedBytes)
                                    throw new InvalidOperationException("ZIP 압축 해제 크기가 허용 한도를 초과했습니다.");
                                dstStream.Write(copyBuf, 0, n);
                            }
                        }
                    }
                }

                // Handle case where ZIP wraps all files in a single top-level directory
                string sourceRoot = stagingDir;
                string[] topFiles = Directory.GetFiles(stagingDir);
                string[] topDirs = Directory.GetDirectories(stagingDir);
                if (topFiles.Length == 0 && topDirs.Length == 1)
                {
                    sourceRoot = topDirs[0];
                }

                string installParent = Path.GetDirectoryName(_installDir);
                if (!string.IsNullOrEmpty(installParent))
                {
                    Directory.CreateDirectory(installParent);
                }
                string swapNonce = Guid.NewGuid().ToString("N");
                string swapStageDir = _installDir + ".staging." + swapNonce;
                string swapBackupDir = _installDir + ".bak." + swapNonce;
                bool hadExistingInstall = Directory.Exists(_installDir);
                try
                {
                    Directory.CreateDirectory(swapStageDir);
                    CopyDirectoryRecursive(sourceRoot, swapStageDir);
                    string stagedMainExe = ResolveMainExecutable(swapStageDir, variant);
                    if (string.IsNullOrEmpty(stagedMainExe))
                    {
                        SendError(reqId, "설치 패키지에서 Bodock 실행 파일(.exe)을 찾을 수 없습니다.");
                        return;
                    }
                    if (hadExistingInstall)
                    {
                        Directory.Move(_installDir, swapBackupDir);
                    }
                    Directory.Move(swapStageDir, _installDir);
                    if (hadExistingInstall && Directory.Exists(swapBackupDir))
                    {
                        try { Directory.Delete(swapBackupDir, true); }
                        catch (Exception delEx) { Trace.WriteLine("[BoDockInstaller] Backup cleanup skipped: " + delEx.Message); }
                    }
                }
                catch
                {
                    if (!Directory.Exists(_installDir) && hadExistingInstall && Directory.Exists(swapBackupDir))
                    {
                        try { Directory.Move(swapBackupDir, _installDir); }
                        catch (Exception rbEx) { Trace.WriteLine("[BoDockInstaller] Rollback restore failed: " + rbEx.Message); }
                    }
                    throw;
                }
                finally
                {
                    if (Directory.Exists(swapStageDir))
                    {
                        try { Directory.Delete(swapStageDir, true); }
                        catch (Exception stEx) { Trace.WriteLine("[BoDockInstaller] Stage dir cleanup skipped: " + stEx.Message); }
                    }
                }

                // Copy installer executable as uninstaller inside installDir
                string uninstallerPath = Path.Combine(_installDir, "BoDockUninstall.exe");
                try
                {
                    string selfPath = Application.ExecutablePath;
                    if (!string.Equals(selfPath, uninstallerPath, StringComparison.OrdinalIgnoreCase))
                    {
                        File.Copy(selfPath, uninstallerPath, true);
                    }
                }
                catch { }

                string mainExe = ResolveMainExecutable(_installDir, variant);
                if (string.IsNullOrEmpty(mainExe))
                {
                    SendError(reqId, "설치된 폴더에서 Bodock 실행 파일(.exe)을 찾을 수 없습니다.");
                    return;
                }

                _installedExePath = mainExe;
                RegisterUninstallEntry(mainExe, uninstallerPath, variant);

                SendOk(reqId, string.Format(
                    "\"installDir\":\"{0}\",\"exePath\":\"{1}\"",
                    EscapeJson(_installDir),
                    EscapeJson(mainExe)
                ));
            }
            catch (Exception ex)
            {
                SendError(reqId, "압축 해제 및 복사 실패: " + ex.Message);
            }
        }

        private string ResolveMainExecutable(string dir, string variant)
        {
            string[] preferred = new string[] { "launcher3_app.exe", "Bo-dock.exe", "bodock_class.exe", "bodock.exe" };

            foreach (string name in preferred)
            {
                string candidate = Path.Combine(dir, name);
                if (File.Exists(candidate)) return candidate;
            }

            // Fallback: first non-uninstaller .exe in root
            string[] exes = Directory.GetFiles(dir, "*.exe", SearchOption.TopDirectoryOnly);
            foreach (string exe in exes)
            {
                string fn = Path.GetFileName(exe).ToLowerInvariant();
                if (!fn.Contains("uninstall") && !fn.Contains("installer"))
                {
                    return exe;
                }
            }
            return exes.Length > 0 ? exes[0] : "";
        }

        // =========================================================================
        // Stage 4: Create Desktop/Start Menu .lnk & HKCU Run Autostart
        // =========================================================================
        private void HandleCreateShortcutsAndAutostart(string reqId, string exePath, string variant, bool autostart, bool createDesktop, bool createStartMenu)
        {
            try
            {
                string targetExe = !string.IsNullOrEmpty(exePath) ? exePath : _installedExePath;
                if (string.IsNullOrEmpty(targetExe) || !File.Exists(targetExe))
                {
                    targetExe = ResolveMainExecutable(_installDir, variant);
                }

                string displayName = "Bo-dock";

                if (createDesktop && !string.IsNullOrEmpty(targetExe))
                {
                    string desktopDir = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                    string primaryDesktopLnk = Path.Combine(desktopDir, "Bo-dock.lnk");
                    string fallbackDesktopLnk = Path.Combine(desktopDir, LegacyShortcutName);
                    string desktopLnk = ResolveNonConflictingShortcutPath(primaryDesktopLnk, fallbackDesktopLnk, targetExe);
                    string shortcutDesc = string.Equals(desktopLnk, fallbackDesktopLnk, StringComparison.OrdinalIgnoreCase)
                        ? "Bo-dock (Legacy)"
                        : displayName;
                    CreateShortcut(desktopLnk, targetExe, _installDir, shortcutDesc);
                }

                if (createStartMenu && !string.IsNullOrEmpty(targetExe))
                {
                    string startMenuFolder = Path.Combine(
                        Environment.GetFolderPath(Environment.SpecialFolder.Programs),
                        "Bo-dock"
                    );
                    Directory.CreateDirectory(startMenuFolder);
                    string primaryStartLnk = Path.Combine(startMenuFolder, "Bo-dock.lnk");
                    string fallbackStartLnk = Path.Combine(startMenuFolder, LegacyShortcutName);
                    string startLnk = ResolveNonConflictingShortcutPath(primaryStartLnk, fallbackStartLnk, targetExe);
                    string startDesc = string.Equals(startLnk, fallbackStartLnk, StringComparison.OrdinalIgnoreCase)
                        ? "Bo-dock (Legacy)"
                        : displayName;
                    CreateShortcut(startLnk, targetExe, _installDir, startDesc);

                    string uninstExe = Path.Combine(_installDir, "BoDockUninstall.exe");
                    if (File.Exists(uninstExe))
                    {
                        CreateShortcut(Path.Combine(startMenuFolder, "Bo-dock 제거.lnk"), uninstExe, _installDir, "Bo-dock 제거", "--uninstall");
                    }
                }

                // HKCU\Software\Microsoft\Windows\CurrentVersion\Run\BoDockClass (canonical)
                // Always remove legacy "BoDock" entry to avoid duplicate boot auto-start.
                using (RegistryKey runKey = Registry.CurrentUser.CreateSubKey(RunRegPath))
                {
                    if (runKey != null)
                    {
                        if (runKey.GetValue(LegacyRunRegValueName) != null)
                        {
                            runKey.DeleteValue(LegacyRunRegValueName, false);
                        }

                        string existingCanonicalRaw = runKey.GetValue(RunRegValueName) as string;
                        string existingCanonicalExe = ExtractRunCommandExePath(existingCanonicalRaw);
                        bool hasOtherValidCanonicalInstall = !string.IsNullOrEmpty(existingCanonicalExe)
                            && File.Exists(existingCanonicalExe)
                            && !PathsEqualNormalized(existingCanonicalExe, targetExe);

                        if (autostart && !string.IsNullOrEmpty(targetExe))
                        {
                            if (hasOtherValidCanonicalInstall)
                            {
                                Trace.WriteLine("[BoDockInstaller] Preserving existing canonical Run\\BoDockClass pointing to: " + existingCanonicalExe);
                            }
                            else
                            {
                                runKey.SetValue(RunRegValueName, "\"" + targetExe + "\" --desktop-takeover");
                            }
                        }
                        else if (!hasOtherValidCanonicalInstall)
                        {
                            if (runKey.GetValue(RunRegValueName) != null)
                            {
                                runKey.DeleteValue(RunRegValueName, false);
                            }
                        }
                    }
                }

                _isBusy = false;
                SendOk(reqId, null);
            }
            catch (Exception ex)
            {
                SendError(reqId, "바로가기/자동 실행 설정 실패: " + ex.Message);
            }
        }

        private static bool PathsEqualNormalized(string pathA, string pathB)
        {
            if (string.IsNullOrEmpty(pathA) || string.IsNullOrEmpty(pathB)) return false;
            try
            {
                return string.Equals(
                    Path.GetFullPath(pathA.Trim()),
                    Path.GetFullPath(pathB.Trim()),
                    StringComparison.OrdinalIgnoreCase
                );
            }
            catch
            {
                return string.Equals(pathA.Trim(), pathB.Trim(), StringComparison.OrdinalIgnoreCase);
            }
        }

        private static bool IsPathInsideDirectory(string path, string directory)
        {
            if (string.IsNullOrEmpty(path) || string.IsNullOrEmpty(directory)) return false;
            try
            {
                string fullPath = Path.GetFullPath(path.Trim());
                string fullDir = Path.GetFullPath(directory.Trim()).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                    + Path.DirectorySeparatorChar;
                return fullPath.StartsWith(fullDir, StringComparison.OrdinalIgnoreCase);
            }
            catch
            {
                return false;
            }
        }

        private static string ExtractRunCommandExePath(string command)
        {
            if (string.IsNullOrWhiteSpace(command)) return "";
            string trimmed = command.Trim();
            if (trimmed.StartsWith("\""))
            {
                int closingQuote = trimmed.IndexOf('"', 1);
                if (closingQuote > 1)
                {
                    return trimmed.Substring(1, closingQuote - 1).Trim();
                }
            }
            int firstSpace = trimmed.IndexOf(' ');
            return firstSpace > 0 ? trimmed.Substring(0, firstSpace).Trim() : trimmed;
        }

        private string GetShortcutTargetPath(string shortcutPath)
        {
            if (string.IsNullOrEmpty(shortcutPath) || !File.Exists(shortcutPath)) return "";
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null) return "";
            object shell = null;
            object shortcut = null;
            try
            {
                shell = Activator.CreateInstance(shellType);
                shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { shortcutPath });
                if (shortcut == null) return "";
                object target = shortcut.GetType().InvokeMember("TargetPath", BindingFlags.GetProperty, null, shortcut, null);
                return (target as string ?? "").Trim();
            }
            catch
            {
                return "";
            }
            finally
            {
                if (shortcut != null)
                {
                    try { Marshal.FinalReleaseComObject(shortcut); } catch { }
                }
                if (shell != null)
                {
                    try { Marshal.FinalReleaseComObject(shell); } catch { }
                }
            }
        }

        private string ResolveNonConflictingShortcutPath(string primaryPath, string fallbackPath, string targetExe)
        {
            if (File.Exists(primaryPath))
            {
                string existingTarget = GetShortcutTargetPath(primaryPath);
                if (!string.IsNullOrEmpty(existingTarget)
                    && File.Exists(existingTarget)
                    && !PathsEqualNormalized(existingTarget, targetExe))
                {
                    Trace.WriteLine("[BoDockInstaller] Preserving existing shortcut " + primaryPath + " -> " + existingTarget + "; using " + fallbackPath);
                    return fallbackPath;
                }
            }
            return primaryPath;
        }

        private void DeleteShortcutIfOwnedOrBroken(string shortcutPath)
        {
            if (!File.Exists(shortcutPath)) return;
            string existingTarget = GetShortcutTargetPath(shortcutPath);
            if (string.IsNullOrEmpty(existingTarget)
                || !File.Exists(existingTarget)
                || IsPathInsideDirectory(existingTarget, _installDir))
            {
                File.Delete(shortcutPath);
            }
        }

        private void CreateShortcut(string shortcutPath, string targetPath, string workingDir, string description, string arguments = "")
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null) return;
            object shell = Activator.CreateInstance(shellType);
            try
            {
                object shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { shortcutPath });
                Type scType = shortcut.GetType();
                scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { targetPath });
                scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { workingDir });
                scType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { description });
                scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { targetPath + ",0" });
                if (!string.IsNullOrEmpty(arguments))
                {
                    scType.InvokeMember("Arguments", BindingFlags.SetProperty, null, shortcut, new object[] { arguments });
                }
                scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
                Marshal.FinalReleaseComObject(shortcut);
            }
            finally
            {
                Marshal.FinalReleaseComObject(shell);
            }
        }

        private void RegisterUninstallEntry(string mainExePath, string uninstallerPath, string variant)
        {
            try
            {
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(UninstallRegPath))
                {
                    if (key != null)
                    {
                        key.SetValue("DisplayName", "Bodock");
                        key.SetValue("DisplayVersion", ProductVersion);
                        key.SetValue("Publisher", "Bodock Team");
                        key.SetValue("DisplayIcon", mainExePath);
                        key.SetValue("InstallLocation", _installDir);
                        key.SetValue("UninstallString", "\"" + uninstallerPath + "\" --uninstall");
                        key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                        key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                    }
                }
            }
            catch { }
        }

        // =========================================================================
        // Stage 5: Launch App
        // =========================================================================
        private void LaunchInstalledApp(string exePath)
        {
            try
            {
                string target = !string.IsNullOrEmpty(exePath) ? exePath : _installedExePath;
                if (string.IsNullOrEmpty(target) || !File.Exists(target))
                {
                    target = ResolveMainExecutable(_installDir, _defaultVariant);
                }
                if (!string.IsNullOrEmpty(target) && File.Exists(target))
                {
                    Process.Start(new ProcessStartInfo
                    {
                        FileName = target,
                        WorkingDirectory = Path.GetDirectoryName(target),
                        UseShellExecute = true
                    });
                }
            }
            catch { }
        }

        // =========================================================================
        // Uninstall Flow (--uninstall)
        // =========================================================================
        private void HandleUninstallApp(string reqId)
        {
            try
            {
                KillBoDockProcesses();

                // Remove HKCU Run autostart (canonical + legacy)
                try
                {
                    using (RegistryKey runKey = Registry.CurrentUser.OpenSubKey(RunRegPath, true))
                    {
                        if (runKey != null)
                        {
                            string existingCanonicalRaw = runKey.GetValue(RunRegValueName) as string;
                            string existingCanonicalExe = ExtractRunCommandExePath(existingCanonicalRaw);
                            bool canonicalBelongsToOtherValidInstall = !string.IsNullOrEmpty(existingCanonicalExe)
                                && File.Exists(existingCanonicalExe)
                                && !IsPathInsideDirectory(existingCanonicalExe, _installDir);
                            if (runKey.GetValue(RunRegValueName) != null && !canonicalBelongsToOtherValidInstall)
                            {
                                runKey.DeleteValue(RunRegValueName, false);
                            }
                            if (runKey.GetValue(LegacyRunRegValueName) != null)
                            {
                                runKey.DeleteValue(LegacyRunRegValueName, false);
                            }
                        }
                    }
                }
                catch { }

                // Remove Uninstall registry entry
                try
                {
                    Registry.CurrentUser.DeleteSubKeyTree(UninstallRegPath, false);
                }
                catch { }

                // Remove Desktop & Start Menu shortcuts
                try
                {
                    string desktopDir = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                    DeleteShortcutIfOwnedOrBroken(Path.Combine(desktopDir, "Bo-dock.lnk"));
                    DeleteShortcutIfOwnedOrBroken(Path.Combine(desktopDir, LegacyShortcutName));

                    string startMenuFolder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Bo-dock");
                    if (Directory.Exists(startMenuFolder))
                    {
                        DeleteShortcutIfOwnedOrBroken(Path.Combine(startMenuFolder, "Bo-dock.lnk"));
                        DeleteShortcutIfOwnedOrBroken(Path.Combine(startMenuFolder, LegacyShortcutName));
                        DeleteShortcutIfOwnedOrBroken(Path.Combine(startMenuFolder, "Bo-dock 제거.lnk"));
                        if (Directory.GetFiles(startMenuFolder).Length == 0 && Directory.GetDirectories(startMenuFolder).Length == 0)
                        {
                            Directory.Delete(startMenuFolder, false);
                        }
                    }
                }
                catch { }

                // Remove install directory (schedule self-destruct if running from inside _installDir)
                string selfPath = Application.ExecutablePath ?? "";
                bool runningInsideInstallDir = IsPathInsideDirectory(selfPath, _installDir);

                if (Directory.Exists(_installDir))
                {
                    if (runningInsideInstallDir)
                    {
                        ClearDirectorySafe(_installDir, selfPath);
                        _scheduleSelfDestructOnExit = true;
                    }
                    else
                    {
                        Directory.Delete(_installDir, true);
                    }
                }

                _isBusy = false;
                SendOk(reqId, null);
            }
            catch (Exception ex)
            {
                SendError(reqId, "제거 중 오류 발생: " + ex.Message);
            }
        }

        private void ScheduleSelfDestruct()
        {
            try
            {
                string cmdArgs = string.Format(
                    "/c ping 127.0.0.1 -n 3 > nul & rmdir /s /q \"{0}\"",
                    _installDir
                );
                Process.Start(new ProcessStartInfo
                {
                    FileName = "cmd.exe",
                    Arguments = cmdArgs,
                    WindowStyle = ProcessWindowStyle.Hidden,
                    CreateNoWindow = true,
                    UseShellExecute = false
                });
            }
            catch { }
        }

        // =========================================================================
        // File & JSON Utilities
        // =========================================================================
        private void ClearDirectorySafe(string dir, string skipFilePath = null)
        {
            if (!Directory.Exists(dir)) return;
            foreach (string file in Directory.GetFiles(dir))
            {
                if (!string.IsNullOrEmpty(skipFilePath) && string.Equals(file, skipFilePath, StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }
                try { File.Delete(file); } catch { }
            }
            foreach (string subDir in Directory.GetDirectories(dir))
            {
                try { Directory.Delete(subDir, true); } catch { }
            }
        }

        private void CopyDirectoryRecursive(string sourceDir, string targetDir)
        {
            Directory.CreateDirectory(targetDir);
            foreach (string file in Directory.GetFiles(sourceDir))
            {
                string destFile = Path.Combine(targetDir, Path.GetFileName(file));
                File.Copy(file, destFile, true);
            }
            foreach (string subDir in Directory.GetDirectories(sourceDir))
            {
                string destSub = Path.Combine(targetDir, Path.GetFileName(subDir));
                CopyDirectoryRecursive(subDir, destSub);
            }
        }

        private void CleanupTempDir()
        {
            try
            {
                if (!string.IsNullOrEmpty(_tempWorkDir) && Directory.Exists(_tempWorkDir))
                {
                    Directory.Delete(_tempWorkDir, true);
                }
            }
            catch { }
        }

        private static string ExtractJsonString(string json, string key)
        {
            if (string.IsNullOrEmpty(json) || string.IsNullOrEmpty(key)) return "";
            Match m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"");
            if (!m.Success) return "";
            return Regex.Unescape(m.Groups[1].Value);
        }

        private static bool ExtractJsonBool(string json, string key, bool defaultVal)
        {
            if (string.IsNullOrEmpty(json) || string.IsNullOrEmpty(key)) return defaultVal;
            Match m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*(true|false)", RegexOptions.IgnoreCase);
            if (!m.Success) return defaultVal;
            return string.Equals(m.Groups[1].Value, "true", StringComparison.OrdinalIgnoreCase);
        }

        private static string EscapeJson(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            return s.Replace("\\", "\\\\")
                    .Replace("\"", "\\\"")
                    .Replace("\r", "\\r")
                    .Replace("\n", "\\n");
        }
    }

    static class Program
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        private static extern bool SetDllDirectory(string lpPathName);

        [STAThread]
        static void Main(string[] args)
        {
            bool isNew;
            using (var mutex = new Mutex(true, "BoDock_Online_Installer_Mutex", out isNew))
            {
                if (!isNew)
                {
                    MessageBox.Show("이미 Bodock 온라인 설치 마법사가 실행 중입니다.", "Bodock 설치 안내", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return;
                }

                string sessionDllDir = Path.Combine(Path.GetTempPath(), "BoDockInstaller_Libs_" + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(sessionDllDir);

                // Resolve embedded WebView2 managed DLLs
                AppDomain.CurrentDomain.AssemblyResolve += (sender, resolveArgs) =>
                {
                    string dllName = new AssemblyName(resolveArgs.Name).Name + ".dll";
                    string dllPath = Path.Combine(sessionDllDir, dllName);

                    Assembly asm = Assembly.GetExecutingAssembly();
                    using (Stream stream = asm.GetManifestResourceStream(dllName))
                    {
                        if (stream != null)
                        {
                            try
                            {
                                using (FileStream fs = new FileStream(dllPath, FileMode.Create, FileAccess.Write, FileShare.None))
                                {
                                    stream.CopyTo(fs);
                                }
                                return Assembly.LoadFrom(dllPath);
                            }
                            catch { }
                        }
                    }
                    return null;
                };

                ExtractNativeLoader(sessionDllDir);

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new InstallerForm());
            }
        }

        private static void ExtractNativeLoader(string sessionDllDir)
        {
            try
            {
                Directory.CreateDirectory(sessionDllDir);
                string loaderPath = Path.Combine(sessionDllDir, "WebView2Loader.dll");
                Assembly asm = Assembly.GetExecutingAssembly();
                using (Stream stream = asm.GetManifestResourceStream("WebView2Loader.dll"))
                {
                    if (stream != null)
                    {
                        using (FileStream fs = new FileStream(loaderPath, FileMode.Create, FileAccess.Write, FileShare.None))
                        {
                            stream.CopyTo(fs);
                        }
                    }
                }
                SetDllDirectory(sessionDllDir);
            }
            catch { }
        }
    }
}
