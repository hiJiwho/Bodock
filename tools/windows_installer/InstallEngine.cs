using System.Diagnostics;
using System.IO.Compression;
using System.Net;

namespace BodockInstaller;

internal sealed class InstallEngine
{
    private const int MaxRedirects = 5;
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
        CancellationToken ct)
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
            await DownloadVerifiedAsync(downloadUrl, zipPath, ct).ConfigureAwait(false);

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
                reportProgress(descriptor.Id, $"{descriptor.DisplayName} 실행 중...");
                Process.Start(new ProcessStartInfo
                {
                    FileName = exePath,
                    WorkingDirectory = workDir,
                    UseShellExecute = true,
                });
                launched = true;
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

    private static async Task DownloadVerifiedAsync(string initialUrl, string destinationPath, CancellationToken ct)
    {
        var currentUrl = initialUrl;
        for (var hop = 0; hop <= MaxRedirects; hop++)
        {
            if (!UrlValidator.IsAllowedDownloadUrl(currentUrl))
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
            await using var output = File.Create(destinationPath);
            var buffer = new byte[65536];
            long total = 0;
            int read;
            while ((read = await input.ReadAsync(buffer, ct).ConfigureAwait(false)) > 0)
            {
                total += read;
                if (total > MaxDownloadBytes)
                    throw new InvalidOperationException("다운로드 파일 크기가 허용 한도를 초과했습니다.");
                await output.WriteAsync(buffer.AsMemory(0, read), ct).ConfigureAwait(false);
            }
            await output.FlushAsync(ct).ConfigureAwait(false);

            var magic = new byte[2];
            using var fs = File.OpenRead(destinationPath);
            if (fs.Read(magic, 0, 2) < 2 || magic[0] != 0x50 || magic[1] != 0x4B)
                throw new InvalidOperationException("다운로드한 파일이 올바른 ZIP 아카이브가 아닙니다.");

            return;
        }

        throw new InvalidOperationException("다운로드 리다이렉트 횟수가 한도를 초과했습니다.");
    }

    private static void ExtractZipSafely(string zipPath, string targetDir)
    {
        Directory.CreateDirectory(targetDir);
        var rootFull = Path.GetFullPath(targetDir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;

        using var archive = ZipFile.OpenRead(zipPath);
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

            entry.ExtractToFile(destFull, overwrite: true);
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
