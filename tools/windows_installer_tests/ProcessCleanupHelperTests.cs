using BodockInstaller;
using Xunit;

namespace BodockInstallerTests;

public sealed class ProcessCleanupHelperTests
{
    private sealed class FakeProcessHandle : IProcessHandle
    {
        public int Id { get; init; }
        public string ProcessName { get; init; } = string.Empty;
        public string? MainModulePath { get; init; }
        public bool HasExited { get; set; }
        public bool ExitOnGracefulClose { get; init; }
        public bool ExitOnKill { get; init; } = true;
        public int CloseCalls { get; private set; }
        public int KillCalls { get; private set; }
        public int WaitCalls { get; private set; }
        public bool Disposed { get; private set; }

        public string? TryGetMainModulePath() => MainModulePath;

        public bool TryCloseMainWindow()
        {
            CloseCalls++;
            if (ExitOnGracefulClose)
            {
                HasExited = true;
                return true;
            }
            return false;
        }

        public void KillTree()
        {
            KillCalls++;
            if (ExitOnKill)
            {
                HasExited = true;
            }
        }

        public bool WaitForExit(int milliseconds)
        {
            WaitCalls++;
            return HasExited;
        }

        public void Dispose()
        {
            Disposed = true;
        }
    }

    [Fact]
    public void IsPathUnderInstallDir_MatchesCaseInsensitiveAndRejectsSiblingPrefix()
    {
        const string installDir = @"C:\Users\teacher\AppData\Local\Programs\Bo-dock";

        Assert.True(ProcessCleanupHelper.IsPathUnderInstallDir(
            @"c:\users\teacher\appdata\local\programs\bo-dock\launcher3_app.exe",
            installDir));
        Assert.True(ProcessCleanupHelper.IsPathUnderInstallDir(
            @"C:\Users\teacher\AppData\Local\Programs\Bo-dock\sub\icudtl.dat",
            installDir));
        Assert.False(ProcessCleanupHelper.IsPathUnderInstallDir(
            @"C:\Users\teacher\AppData\Local\Programs\Bo-dock-Installer\BodockInstaller.exe",
            installDir));
        Assert.False(ProcessCleanupHelper.IsPathUnderInstallDir(null, installDir));
    }

    [Fact]
    public async Task StopProcessesAsync_SkipsCurrentPidAndClosesGracefullyWithoutKill()
    {
        var self = new FakeProcessHandle
        {
            Id = 100,
            ProcessName = "launcher3_app",
            MainModulePath = @"C:\Users\teacher\AppData\Local\Programs\Bo-dock\launcher3_app.exe",
        };
        var app = new FakeProcessHandle
        {
            Id = 200,
            ProcessName = "launcher3_app",
            MainModulePath = @"C:\Users\teacher\AppData\Local\Programs\Bo-dock\launcher3_app.exe",
            ExitOnGracefulClose = true,
        };
        var unrelated = new FakeProcessHandle
        {
            Id = 300,
            ProcessName = "notepad",
            MainModulePath = @"C:\Windows\System32\notepad.exe",
        };

        var settled = false;
        var stopped = await ProcessCleanupHelper.StopProcessesAsync(
            installDir: @"C:\Users\teacher\AppData\Local\Programs\Bo-dock",
            targetProcessNames: new[] { "launcher3_app" },
            currentPid: 100,
            enumerateProcesses: () => new IProcessHandle[] { self, app, unrelated },
            delayAsync: (ms, _) =>
            {
                settled = ms > 0;
                return Task.CompletedTask;
            });

        Assert.Equal(1, stopped);
        Assert.Equal(0, self.CloseCalls);
        Assert.Equal(0, self.KillCalls);
        Assert.Equal(1, app.CloseCalls);
        Assert.Equal(0, app.KillCalls);
        Assert.Equal(0, unrelated.CloseCalls);
        Assert.True(settled);
        Assert.True(app.Disposed);
    }

    [Fact]
    public async Task StopProcessesAsync_ForceKillsStubbornProcessAndSubWindowInInstallDir()
    {
        var mainProc = new FakeProcessHandle
        {
            Id = 201,
            ProcessName = "launcher3_app",
            MainModulePath = @"C:\Users\teacher\AppData\Local\Programs\Bo-dock\launcher3_app.exe",
            ExitOnGracefulClose = false,
            ExitOnKill = true,
        };
        var helperInDir = new FakeProcessHandle
        {
            Id = 202,
            ProcessName = "msedgewebview2",
            MainModulePath = @"C:\Users\teacher\AppData\Local\Programs\Bo-dock\webview\msedgewebview2.exe",
            ExitOnGracefulClose = false,
            ExitOnKill = true,
        };

        var stopped = await ProcessCleanupHelper.StopProcessesAsync(
            installDir: @"C:\Users\teacher\AppData\Local\Programs\Bo-dock",
            targetProcessNames: new[] { "launcher3_app" },
            currentPid: 100,
            enumerateProcesses: () => new IProcessHandle[] { mainProc, helperInDir },
            delayAsync: (_, _) => Task.CompletedTask);

        Assert.Equal(2, stopped);
        Assert.Equal(1, mainProc.CloseCalls);
        Assert.Equal(1, mainProc.KillCalls);
        Assert.True(mainProc.HasExited);
        Assert.Equal(1, helperInDir.KillCalls);
        Assert.True(helperInDir.HasExited);
    }

    [Fact]
    public void ExtractEntryWithRetry_RecoversFromTransientLockAndFailsAfterMaxAttempts()
    {
        var attempts = 0;
        var delays = new List<int>();
        ProcessCleanupHelper.ExtractEntryWithRetry(
            extractAction: () =>
            {
                attempts++;
                if (attempts < 3)
                    throw new IOException("The process cannot access the file 'icudtl.dat'");
            },
            entryName: "icudtl.dat",
            maxAttempts: 4,
            baseDelayMs: 50,
            sleep: ms => delays.Add(ms));

        Assert.Equal(3, attempts);
        Assert.Equal(new[] { 50, 100 }, delays);

        var ex = Assert.Throws<IOException>(() =>
            ProcessCleanupHelper.ExtractEntryWithRetry(
                extractAction: () => throw new IOException("locked"),
                entryName: "icudtl.dat",
                maxAttempts: 2,
                baseDelayMs: 10,
                sleep: _ => { }));
        Assert.Contains("icudtl.dat", ex.Message);
    }
}
