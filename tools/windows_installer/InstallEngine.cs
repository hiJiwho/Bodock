using System.Diagnostics;
using System.IO.Compression;
using System.Net;

namespace BodockInstaller;

internal sealed class InstallEngine
{
    private const int MaxRedirects = 5;
    private const int MaxZipEntries = 25_000;
    private const long MaxUnzippedBytes = 2L * 1024 * 1024 * 1024;
    private const long MaxDownloadBytes = 500L * 1024 * 1024;

    private static readonly HttpClient SharedHttp = new(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        AutomaticDecompression = DecompressionMethods.None,
    })
    {
        Timeout = TimeSpan.FromMinutes(5),
    };

    static InstallEngine()
    {
        SharedHttp.DefaultRequestHeaders.UserAgent.ParseAdd("bodock-install-launcher/1.0.0");
    }

    public async Task<WebInstallResultItem> InstallSingleAsync(
        AppDescriptor descriptor,
        string downloadUrl,
        WebInstallOptions options,
        Action<string, string> reportProgress,
        CancellationToken ct,
        string? expectedSha256 = null)
    {
        if (!UrlValidator.IsAllowedDownloadUrl(downloadUrl))
        {
            throw new InvalidOperationException($"허용되지 않은 다운로드 URL입니다: {downloadUrl}");
        }

        var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var installDir = Path.Combine(localAppData, "Programs", descriptor.InstallSubDir);
        var tempRoot = Path.Combine(Path.GetTempPath(), $"bodock-install-{Guid.NewGuid():N}");
        Directory.CreateDirectory(tempRoot);

        try
        {
            var zipPath = Path.Combine(tempRoot, $"{descriptor.Id}.zip");
            reportProgress(descriptor.Id, $"{descriptor.DisplayName} 다운로드 중...");
            await DownloadVerifiedAsync(downloadUrl, zipPath, ct, expectedSha256).ConfigureAwait(false);

            reportProgress(descriptor.Id, $"실행 중인 {descriptor.DisplayName} 종료 확인 중...");
            await ProcessCleanupHelper.StopAppProcessesAsync(
                installDir,
                descriptor,
                msg => reportProgress(descriptor.Id, msg),
                ct).ConfigureAwait(false);

            reportProgress(descriptor.Id, $"{descriptor.DisplayName} 압축 해제 중...");
            ExtractZipSafely(zipPath, installDir);

            var exePath = FindExecutable(installDir, descriptor.ExeCandidates);
            var workDir = Path.GetDirectoryName(exePath) ?? installDir;

            if (options.CreateDesktopShortcut)
            {
                var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                var lnk = Path.Combine(desktop, $"{descriptor.DisplayName}.lnk");
                ShortcutHelper.CreateShortcut(lnk, exePath, workDir, descriptor.DisplayName);
                reportProgress(descriptor.Id, "바탕화면 바로가기 생성 완료");
            }

            if (options.CreateStartMenuShortcut)
            {
                var startPrograms = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.StartMenu),
                    "Programs");
                var lnk = Path.Combine(startPrograms, $"{descriptor.DisplayName}.lnk");
                ShortcutHelper.CreateShortcut(lnk, exePath, workDir, descriptor.DisplayName);
                reportProgress(descriptor.Id, "시작 메뉴 바로가기 생성 완료");
            }

            var launched = false;
            if (options.LaunchAfterInstall)
            {
                var vcReady = VcRedistBootstrapper.IsRuntimeInstalled(out _);
                if (!vcReady)
                {
                    reportProgress(descriptor.Id, "Visual C++ 런타임이 설치되어 있지 않아 설치를 시도합니다...");
                    try
                    {
                        vcReady = await VcRedistBootstrapper.DownloadAndInstallAsync(
                            msg => reportProgress(descriptor.Id, msg),
                            ct).ConfigureAwait(false);
                    }
                    catch (Exception ex)
                    {
                        Trace.TraceWarning($"[BodockInstaller] Pre-launch VC++ Redistributable install failed: {ex}");
                        reportProgress(descriptor.Id, $"Visual C++ 런타임 설치 실패: {ex.Message}");
                    }

                    if (!vcReady)
                    {
                        vcReady = VcRedistBootstrapper.IsRuntimeInstalled(out _);
                    }
                }

                if (vcReady)
                {
                    reportProgress(descriptor.Id, $"{descriptor.DisplayName} 실행 중...");
                    Process.Start(new ProcessStartInfo
                    {
                        FileName = exePath,
                        WorkingDirectory = workDir,
                        UseShellExecute = true,
                    });
                    launched = true;
                }
                else
                {
                    reportProgress(
                        descriptor.Id,
                        "Visual C++ 런타임이 설치되지 않아 자동 실행을 건너뜁니다. Microsoft Visual C++ 2015-2022(x64) 설치 후 앱을 실행해 주세요.");
                }
            }

            return new WebInstallResultItem
            {
                Id = descriptor.Id,
                Status = "installed",
                InstallPath = installDir,
                ExecutablePath = exePath,
                Launched = launched,
            };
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

    private static async Task DownloadVerifiedAsync(string initialUrl, string destinationPath, CancellationToken ct, string? expectedSha256 = null)
    {
        var currentUrl = initialUrl;
        for (var hop = 0; hop <= MaxRedirects; hop++)
        {
            if (!UrlValidator.IsAllowedDownloadUrl(currentUrl, isRedirect: hop > 0))
                throw new InvalidOperationException($"차단된 다운로드 URL입니다: {currentUrl}");

            using var req = new HttpRequestMessage(HttpMethod.Get, currentUrl);
            using var resp = await SharedHttp.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);

            var status = (int)resp.StatusCode;
            if (status is 301 or 302 or 303 or 307 or 308)
            {
                var loc = resp.Headers.Location
                    ?? throw new InvalidOperationException("리다이렉트 응답에 Location 헤더가 없습니다.");
                var nextUri = loc.IsAbsoluteUri ? loc : new Uri(new Uri(currentUrl), loc);
                currentUrl = nextUri.AbsoluteUri;
                continue;
            }

            resp.EnsureSuccessStatusCode();

            await using var input = await resp.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
            await DownloadFileHelper.WriteAndValidateHeaderAsync(
                input,
                destinationPath,
                MaxDownloadBytes,
                "다운로드 파일 크기가 허용 한도를 초과했습니다.",
                0x50,
                0x4B,
                "다운로드한 파일이 올바른 ZIP 아카이브가 아닙니다.",
                ct,
                expectedSha256).ConfigureAwait(false);

            return;
        }

        throw new InvalidOperationException("다운로드 리다이렉트 횟수가 한도를 초과했습니다.");
    }

    private static void ExtractZipSafely(string zipPath, string targetDir)
    {
        Directory.CreateDirectory(targetDir);
        var rootFull = Path.GetFullPath(targetDir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;

        using var archive = ZipFile.OpenRead(zipPath);
        if (archive.Entries.Count > MaxZipEntries)
            throw new InvalidOperationException("ZIP 항목 수가 허용 한도를 초과했습니다.");

        long totalUncompressed = 0;
        var buffer = new byte[81920];
        foreach (var entry in archive.Entries)
        {
            var name = entry.FullName;
            if (string.IsNullOrWhiteSpace(name))
                continue;

            if (Path.IsPathRooted(name) || (name.Length >= 2 && char.IsLetter(name[0]) && name[1] == ':'))
                throw new InvalidOperationException($"안전하지 않은 ZIP 경로가 거부되었습니다: {name}");

            var unixMode = (entry.ExternalAttributes >> 16) & 0xF000;
            if (unixMode == 0xA000)
                throw new InvalidOperationException($"심볼릭 링크 ZIP 항목이 거부되었습니다: {name}");

            var destFull = Path.GetFullPath(Path.Combine(rootFull, name));
            if (!destFull.StartsWith(rootFull, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException($"Zip-slip 경로 이탈이 차단되었습니다: {name}");

            if (name.EndsWith('/') || name.EndsWith('\\') || string.IsNullOrEmpty(entry.Name))
            {
                Directory.CreateDirectory(destFull);
                continue;
            }

            var parent = Path.GetDirectoryName(destFull);
            if (!string.IsNullOrEmpty(parent))
                Directory.CreateDirectory(parent);

            ProcessCleanupHelper.ExtractEntryWithRetry(
                () =>
                {
                    using var srcStream = entry.Open();
                    using var dstStream = new FileStream(destFull, FileMode.Create, FileAccess.Write, FileShare.None);
                    int read;
                    while ((read = srcStream.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        totalUncompressed += read;
                        if (totalUncompressed > MaxUnzippedBytes)
                            throw new InvalidOperationException("ZIP 압축 해제 크기가 허용 한도를 초과했습니다.");
                        dstStream.Write(buffer, 0, read);
                    }
                },
                name);
        }
    }

    private static string FindExecutable(string installDir, string[] candidates)
    {
        foreach (var name in candidates)
        {
            var direct = Path.Combine(installDir, name);
            if (File.Exists(direct))
                return direct;
        }

        var exes = Directory.GetFiles(installDir, "*.exe", SearchOption.AllDirectories);
        foreach (var name in candidates)
        {
            var match = exes.FirstOrDefault(p =>
                string.Equals(Path.GetFileName(p), name, StringComparison.OrdinalIgnoreCase));
            if (match is not null)
                return match;
        }

        if (exes.Length > 0)
            return exes[0];

        throw new FileNotFoundException($"설치 폴더에서 실행 파일(.exe)을 찾을 수 없습니다: {installDir}");
    }
}
