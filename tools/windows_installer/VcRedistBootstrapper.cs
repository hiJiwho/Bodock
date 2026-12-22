using System.ComponentModel;
using System.Diagnostics;
using System.Net;
using System.Runtime.Versioning;
using Microsoft.Win32;

namespace BodockInstaller;

internal sealed record VcRedistProbeResult(
    bool RegistryInstalled,
    string? RegistryVersion,
    bool HasVcRuntime140,
    bool HasVcRuntime140_1,
    bool HasMsvcp140);

internal static class VcRedistBootstrapper
{
    public const string OfficialInstallerUrl = "https://aka.ms/vs/17/release/vc_redist.x64.exe";
    private const int MaxRedirects = 5;
    internal const long MaxInstallerBytes = 60L * 1024 * 1024;
    internal const int UacCancelledErrorCode = 1223;

    private static readonly string[] RegistrySubKeys =
    [
        @"SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64",
        @"SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x64",
    ];

    private static readonly HttpClient SharedHttp = new(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        AutomaticDecompression = DecompressionMethods.None,
    })
    {
        Timeout = TimeSpan.FromMinutes(3),
    };

    static VcRedistBootstrapper()
    {
        SharedHttp.DefaultRequestHeaders.UserAgent.ParseAdd("bodock-install-launcher/1.0.0");
    }

    public static VcRedistProbeResult Probe()
    {
        if (!OperatingSystem.IsWindows())
            return new VcRedistProbeResult(false, null, false, false, false);

        var (regInstalled, regVersion) = ReadRegistryState();
        var systemDir = Environment.GetFolderPath(Environment.SpecialFolder.System);
        if (string.IsNullOrWhiteSpace(systemDir))
            systemDir = Environment.SystemDirectory;

        return ProbeDirectory(systemDir, regInstalled, regVersion);
    }

    internal static VcRedistProbeResult ProbeDirectory(
        string? systemDirectory,
        bool registryInstalled,
        string? registryVersion)
    {
        if (string.IsNullOrWhiteSpace(systemDirectory))
            return new VcRedistProbeResult(registryInstalled, registryVersion, false, false, false);

        return new VcRedistProbeResult(
            RegistryInstalled: registryInstalled,
            RegistryVersion: registryVersion,
            HasVcRuntime140: File.Exists(Path.Combine(systemDirectory, "vcruntime140.dll")),
            HasVcRuntime140_1: File.Exists(Path.Combine(systemDirectory, "vcruntime140_1.dll")),
            HasMsvcp140: File.Exists(Path.Combine(systemDirectory, "msvcp140.dll")));
    }

    public static bool Evaluate(VcRedistProbeResult probe, out string? version)
    {
        if (probe.RegistryInstalled &&
            probe.HasVcRuntime140 &&
            probe.HasVcRuntime140_1 &&
            probe.HasMsvcp140)
        {
            version = probe.RegistryVersion;
            return true;
        }

        version = null;
        return false;
    }

    public static bool IsRuntimeInstalled(out string? version)
    {
        try
        {
            return Evaluate(Probe(), out version);
        }
        catch (Exception ex)
        {
            Trace.TraceWarning($"[BodockInstaller] VC++ Redistributable detection error: {ex.Message}");
            version = null;
            return false;
        }
    }

    internal static bool IsSuccessExitCode(int exitCode)
    {
        return exitCode is 0 or 3010 or 1638;
    }

    public static async Task<bool> DownloadAndInstallAsync(
        Action<string> reportStatus,
        CancellationToken ct)
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), $"bodock-vcredist-{Guid.NewGuid():N}");
        Directory.CreateDirectory(tempRoot);

        try
        {
            var installerPath = Path.Combine(tempRoot, "vc_redist.x64.exe");
            reportStatus("Microsoft Visual C++ 런타임을 다운로드하는 중...");
            await DownloadVerifiedInstallerAsync(SharedHttp, OfficialInstallerUrl, installerPath, ct)
                .ConfigureAwait(false);

            reportStatus("Microsoft Visual C++ 런타임을 설치하는 중입니다...\n관리자 권한(UAC) 승인 후 설치가 완료될 때까지 잠시 기다려 주세요.");

            Process? proc;
            try
            {
                proc = Process.Start(new ProcessStartInfo
                {
                    FileName = installerPath,
                    Arguments = "/install /quiet /norestart",
                    UseShellExecute = true,
                    Verb = "runas",
                });
            }
            catch (Win32Exception ex) when (ex.NativeErrorCode == UacCancelledErrorCode)
            {
                Trace.TraceInformation("[BodockInstaller] VC++ Redistributable installation cancelled by user (UAC 1223).");
                return false;
            }

            if (proc is null)
                throw new InvalidOperationException("Visual C++ 런타임 설치 프로그램을 시작하지 못했습니다.");

            using (proc)
            {
                await proc.WaitForExitAsync(ct).ConfigureAwait(false);

                if (!IsSuccessExitCode(proc.ExitCode))
                {
                    Trace.TraceWarning($"[BodockInstaller] VC++ Redistributable installer exited with code {proc.ExitCode}");
                    return false;
                }
            }

            reportStatus("Visual C++ 런타임 설치가 완료되었습니다.");
            return true;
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

    internal static async Task DownloadVerifiedInstallerAsync(
        HttpClient httpClient,
        string initialUrl,
        string destinationPath,
        CancellationToken ct)
    {
        var currentUrl = initialUrl;
        for (var hop = 0; hop <= MaxRedirects; hop++)
        {
            if (!UrlValidator.IsAllowedVcRedistUrl(currentUrl))
                throw new InvalidOperationException($"허용되지 않은 Visual C++ 런타임 다운로드 URL입니다: {currentUrl}");

            using var req = new HttpRequestMessage(HttpMethod.Get, currentUrl);
            using var resp = await httpClient.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct)
                .ConfigureAwait(false);

            var status = (int)resp.StatusCode;
            if (status is 301 or 302 or 303 or 307 or 308)
            {
                var loc = resp.Headers.Location
                    ?? throw new InvalidOperationException("Visual C++ 런타임 다운로드 리다이렉트에 Location 헤더가 없습니다.");
                var nextUri = loc.IsAbsoluteUri ? loc : new Uri(new Uri(currentUrl), loc);
                currentUrl = nextUri.AbsoluteUri;
                continue;
            }

            resp.EnsureSuccessStatusCode();

            await using var input = await resp.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
            await DownloadFileHelper.WriteAndValidateHeaderAsync(
                input,
                destinationPath,
                MaxInstallerBytes,
                "Visual C++ 런타임 설치 프로그램 크기가 허용 한도(60MB)를 초과했습니다.",
                0x4D,
                0x5A,
                "다운로드한 파일이 올바른 Windows 실행 파일이 아닙니다.",
                ct).ConfigureAwait(false);

            return;
        }

        throw new InvalidOperationException("Visual C++ 런타임 다운로드 리다이렉트 횟수가 한도를 초과했습니다.");
    }

    [SupportedOSPlatform("windows")]
    private static (bool Installed, string? Version) ReadRegistryState()
    {
        try
        {
            using var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64);
            foreach (var subKeyPath in RegistrySubKeys)
            {
                using var key = hklm.OpenSubKey(subKeyPath, writable: false);
                if (key is null)
                    continue;

                var installedVal = key.GetValue("Installed");
                if (IsInstalledFlagSet(installedVal))
                {
                    var version = key.GetValue("Version")?.ToString();
                    return (true, string.IsNullOrWhiteSpace(version) ? null : version);
                }
            }
        }
        catch (Exception ex)
        {
            Trace.TraceWarning($"[BodockInstaller] Failed to read VC++ registry state: {ex.Message}");
        }

        return (false, null);
    }

    internal static bool IsInstalledFlagSet(object? value)
    {
        return value switch
        {
            int i => i == 1,
            uint u => u == 1,
            long l => l == 1,
            string s => int.TryParse(s, out var parsed) && parsed == 1,
            _ => false,
        };
    }
}
