using System.Diagnostics;
using System.Net;
using Microsoft.Web.WebView2.Core;

namespace BodockInstaller;

internal static class WebView2Bootstrapper
{
    public const string OfficialBootstrapperUrl = "https://go.microsoft.com/fwlink/p/?LinkId=2124703";
    private const int MaxRedirects = 5;
    private const long MaxBootstrapperBytes = 50L * 1024 * 1024;

    private static readonly HttpClient SharedHttp = new(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        AutomaticDecompression = DecompressionMethods.None,
    })
    {
        Timeout = TimeSpan.FromMinutes(3),
    };

    static WebView2Bootstrapper()
    {
        SharedHttp.DefaultRequestHeaders.UserAgent.ParseAdd("bodock-install-launcher/1.0.0");
    }

    public static bool IsRuntimeInstalled(out string? version)
    {
        try
        {
            var available = CoreWebView2Environment.GetAvailableBrowserVersionString();
            if (!string.IsNullOrWhiteSpace(available))
            {
                version = available;
                return true;
            }
        }
        catch (WebView2RuntimeNotFoundException)
        {
            // Runtime is not installed.
        }
        catch (Exception ex)
        {
            Trace.TraceWarning($"[BodockInstaller] WebView2 detection error: {ex.Message}");
        }

        version = null;
        return false;
    }

    public static async Task<bool> DownloadAndInstallAsync(
        Action<string> reportStatus,
        CancellationToken ct)
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), $"bodock-wv2-{Guid.NewGuid():N}");
        Directory.CreateDirectory(tempRoot);

        try
        {
            var setupPath = Path.Combine(tempRoot, "MicrosoftEdgeWebview2Setup.exe");
            reportStatus("Microsoft Edge WebView2 런타임을 다운로드하는 중...");
            await DownloadVerifiedBootstrapperAsync(OfficialBootstrapperUrl, setupPath, ct)
                .ConfigureAwait(false);

            reportStatus("Microsoft Edge WebView2 런타임을 설치하는 중입니다...\n설치 창이 완료될 때까지 잠시 기다려 주세요.");
            using var proc = Process.Start(new ProcessStartInfo
            {
                FileName = setupPath,
                UseShellExecute = true,
            }) ?? throw new InvalidOperationException("WebView2 설치 프로그램을 시작하지 못했습니다.");

            await proc.WaitForExitAsync(ct).ConfigureAwait(false);

            if (proc.ExitCode != 0)
            {
                Trace.TraceWarning($"[BodockInstaller] WebView2 bootstrapper exited with code {proc.ExitCode}");
            }

            reportStatus("WebView2 런타임 설치를 확인하는 중...");
            return IsRuntimeInstalled(out _);
        }
        finally
        {
            try
            {
                if (Directory.Exists(tempRoot))
                    Directory.Delete(tempRoot, recursive: true);
            }
            catch
            {
                // Best-effort temp cleanup.
            }
        }
    }

    private static async Task DownloadVerifiedBootstrapperAsync(
        string initialUrl,
        string destinationPath,
        CancellationToken ct)
    {
        var currentUrl = initialUrl;
        for (var hop = 0; hop <= MaxRedirects; hop++)
        {
            if (!UrlValidator.IsAllowedWebView2BootstrapperUrl(currentUrl))
                throw new InvalidOperationException($"허용되지 않은 WebView2 다운로드 URL입니다: {currentUrl}");

            using var req = new HttpRequestMessage(HttpMethod.Get, currentUrl);
            using var resp = await SharedHttp.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct)
                .ConfigureAwait(false);

            var status = (int)resp.StatusCode;
            if (status is 301 or 302 or 303 or 307 or 308)
            {
                var loc = resp.Headers.Location
                    ?? throw new InvalidOperationException("WebView2 다운로드 리다이렉트에 Location 헤더가 없습니다.");
                var nextUri = loc.IsAbsoluteUri ? loc : new Uri(new Uri(currentUrl), loc);
                currentUrl = nextUri.AbsoluteUri;
                continue;
            }

            resp.EnsureSuccessStatusCode();

            await using var input = await resp.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
            await using var output = File.Create(destinationPath);
            var buffer = new byte[65536];
            long total = 0;
            int read;
            while ((read = await input.ReadAsync(buffer, ct).ConfigureAwait(false)) > 0)
            {
                total += read;
                if (total > MaxBootstrapperBytes)
                    throw new InvalidOperationException("WebView2 설치 프로그램 크기가 허용 한도를 초과했습니다.");
                await output.WriteAsync(buffer.AsMemory(0, read), ct).ConfigureAwait(false);
            }
            await output.FlushAsync(ct).ConfigureAwait(false);

            // Verify Windows PE executable header ("MZ").
            var magic = new byte[2];
            using var fs = File.OpenRead(destinationPath);
            if (fs.Read(magic, 0, 2) < 2 || magic[0] != 0x4D || magic[1] != 0x5A)
                throw new InvalidOperationException("다운로드한 파일이 올바른 Windows 실행 파일이 아닙니다.");

            return;
        }

        throw new InvalidOperationException("WebView2 다운로드 리다이렉트 횟수가 한도를 초과했습니다.");
    }
}
