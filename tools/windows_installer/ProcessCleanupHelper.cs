using System.ComponentModel;
using System.Diagnostics;

namespace BodockInstaller;

internal interface IProcessHandle : IDisposable
{
    int Id { get; }
    string ProcessName { get; }
    bool HasExited { get; }
    string? TryGetMainModulePath();
    bool TryCloseMainWindow();
    void KillTree();
    bool WaitForExit(int milliseconds);
}

internal sealed class SystemProcessHandle : IProcessHandle
{
    private readonly Process _process;

    public SystemProcessHandle(Process process)
    {
        _process = process;
    }

    public int Id => _process.Id;

    public string ProcessName
    {
        get
        {
            try
            {
                return _process.ProcessName;
            }
            catch
            {
                return string.Empty;
            }
        }
    }

    public bool HasExited
    {
        get
        {
            try
            {
                return _process.HasExited;
            }
            catch (InvalidOperationException)
            {
                return true;
            }
            catch (Win32Exception)
            {
                return false;
            }
        }
    }

    public string? TryGetMainModulePath()
    {
        try
        {
            return _process.MainModule?.FileName;
        }
        catch
        {
            return null;
        }
    }

    public bool TryCloseMainWindow()
    {
        try
        {
            return _process.CloseMainWindow();
        }
        catch
        {
            return false;
        }
    }

    public void KillTree()
    {
        try
        {
            _process.Kill(entireProcessTree: true);
        }
        catch (InvalidOperationException)
        {
            // Already exited.
        }
        catch (Win32Exception)
        {
            // Best-effort fallback to single-process kill.
            try
            {
                _process.Kill();
            }
            catch
            {
                // Ignore inaccessible/exited process.
            }
        }
    }

    public bool WaitForExit(int milliseconds)
    {
        try
        {
            return _process.WaitForExit(milliseconds);
        }
        catch (InvalidOperationException)
        {
            return true;
        }
        catch (Win32Exception)
        {
            return false;
        }
    }

    public void Dispose()
    {
        _process.Dispose();
    }
}

internal static class ProcessCleanupHelper
{
    public static IReadOnlyList<string> GetTargetProcessNames(AppDescriptor descriptor)
    {
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var candidate in descriptor.ExeCandidates)
        {
            if (string.IsNullOrWhiteSpace(candidate)) continue;
            var stem = Path.GetFileNameWithoutExtension(candidate.Trim());
            if (!string.IsNullOrWhiteSpace(stem))
            {
                names.Add(stem);
            }
        }
        return names.ToList();
    }

    /// <summary>
    /// Returns true only when <paramref name="filePath"/> resides inside
    /// <paramref name="installDir"/> (respecting directory boundaries so sibling
    /// prefixes like <c>Bo-dock-Installer</c> never match <c>Bo-dock</c>).
    /// </summary>
    public static bool IsPathUnderInstallDir(string? filePath, string installDir)
    {
        if (string.IsNullOrWhiteSpace(filePath) || string.IsNullOrWhiteSpace(installDir))
            return false;

        try
        {
            var normalizedRoot = NormalizeDirWithTrailingSeparator(installDir);
            var normalizedFile = NormalizePath(filePath);
            return normalizedFile.StartsWith(normalizedRoot, StringComparison.OrdinalIgnoreCase);
        }
        catch
        {
            return false;
        }
    }

    private static string NormalizePath(string path)
    {
        var trimmed = path.Trim().Replace('/', '\\');
        if (trimmed.Length >= 2 && trimmed[1] == ':' && Path.DirectorySeparatorChar != '\\')
        {
            // Keep Windows drive-letter paths intact when unit-tested on Linux.
            return trimmed;
        }
        return Path.GetFullPath(trimmed).Replace('/', '\\');
    }

    private static string NormalizeDirWithTrailingSeparator(string dir)
    {
        var normalized = NormalizePath(dir).TrimEnd('\\');
        return normalized + "\\";
    }

    public static Task<int> StopAppProcessesAsync(
        string installDir,
        AppDescriptor descriptor,
        Action<string>? reportProgress = null,
        CancellationToken ct = default)
    {
        var names = GetTargetProcessNames(descriptor);
        return StopProcessesAsync(
            installDir: installDir,
            targetProcessNames: names,
            currentPid: Environment.ProcessId,
            enumerateProcesses: static () => Process.GetProcesses()
                .Select(p => (IProcessHandle)new SystemProcessHandle(p))
                .ToList(),
            delayAsync: static (ms, token) => Task.Delay(ms, token),
            reportProgress: reportProgress,
            ct: ct);
    }

    public static async Task<int> StopProcessesAsync(
        string installDir,
        IEnumerable<string> targetProcessNames,
        int currentPid,
        Func<IReadOnlyList<IProcessHandle>> enumerateProcesses,
        Func<int, CancellationToken, Task> delayAsync,
        Action<string>? reportProgress = null,
        int gracefulTimeoutMs = 2000,
        int killTimeoutMs = 3000,
        int settleDelayMs = 300,
        CancellationToken ct = default)
    {
        var nameSet = new HashSet<string>(
            targetProcessNames.Where(n => !string.IsNullOrWhiteSpace(n)),
            StringComparer.OrdinalIgnoreCase);

        var all = enumerateProcesses();
        var targets = new List<IProcessHandle>();
        try
        {
            foreach (var proc in all)
            {
                if (proc.Id == currentPid || proc.HasExited)
                {
                    proc.Dispose();
                    continue;
                }

                var modulePath = proc.TryGetMainModulePath();
                var inInstallDir = IsPathUnderInstallDir(modulePath, installDir);
                var nameMatch = !string.IsNullOrWhiteSpace(proc.ProcessName) &&
                                nameSet.Contains(proc.ProcessName);

                if (inInstallDir || (string.IsNullOrWhiteSpace(modulePath) && nameMatch))
                {
                    targets.Add(proc);
                }
                else
                {
                    proc.Dispose();
                }
            }

            if (targets.Count == 0)
            {
                return 0;
            }

            reportProgress?.Invoke($"실행 중인 앱 프로세스 {targets.Count}개 종료 중...");

            // 1. Request graceful close first.
            foreach (var proc in targets)
            {
                ct.ThrowIfCancellationRequested();
                if (!proc.HasExited)
                {
                    proc.TryCloseMainWindow();
                }
            }

            // 2. Wait briefly for graceful exit.
            var remaining = targets.Where(p => !p.HasExited).ToList();
            if (remaining.Count > 0 && gracefulTimeoutMs > 0)
            {
                var perProcWait = Math.Max(100, gracefulTimeoutMs / remaining.Count);
                foreach (var proc in remaining)
                {
                    ct.ThrowIfCancellationRequested();
                    if (!proc.HasExited)
                    {
                        proc.WaitForExit(perProcWait);
                    }
                }
            }

            // 3. Force-kill any stubborn process (including sub-window children)
            //    so file handles like icudtl.dat are released before extraction.
            var stubborn = targets.Where(p => !p.HasExited).ToList();
            foreach (var proc in stubborn)
            {
                ct.ThrowIfCancellationRequested();
                proc.KillTree();
            }

            if (stubborn.Count > 0 && killTimeoutMs > 0)
            {
                var perProcKillWait = Math.Max(200, killTimeoutMs / stubborn.Count);
                foreach (var proc in stubborn)
                {
                    ct.ThrowIfCancellationRequested();
                    if (!proc.HasExited)
                    {
                        proc.WaitForExit(perProcKillWait);
                    }
                }
            }

            // 4. Brief settle delay for Windows memory-mapped handle release.
            if (settleDelayMs > 0)
            {
                await delayAsync(settleDelayMs, ct).ConfigureAwait(false);
            }

            return targets.Count;
        }
        finally
        {
            foreach (var proc in targets)
            {
                proc.Dispose();
            }
        }
    }

    /// <summary>
    /// Executes a file extraction action with bounded retries on transient
    /// <see cref="IOException"/> or <see cref="UnauthorizedAccessException"/>
    /// (e.g., OS releasing <c>icudtl.dat</c> handle right after process exit).
    /// </summary>
    public static void ExtractEntryWithRetry(
        Action extractAction,
        string entryName,
        int maxAttempts = 5,
        int baseDelayMs = 250,
        Action<int>? sleep = null)
    {
        if (maxAttempts < 1) maxAttempts = 1;
        var wait = sleep ?? Thread.Sleep;
        Exception? lastError = null;

        for (var attempt = 1; attempt <= maxAttempts; attempt++)
        {
            try
            {
                extractAction();
                return;
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
            {
                lastError = ex;
                if (attempt == maxAttempts)
                {
                    break;
                }
                if (baseDelayMs > 0)
                {
                    wait(baseDelayMs * attempt);
                }
            }
        }

        throw new IOException(
            $"파일 '{entryName}'이(가) 다른 프로세스에서 사용 중이어서 덮어쓸 수 없습니다. 실행 중인 앱을 종료한 뒤 다시 시도해 주세요. ({lastError?.Message})",
            lastError);
    }
}
