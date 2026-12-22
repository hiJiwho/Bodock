using System.Net;
using BodockInstaller;
using Xunit;

namespace BodockInstallerTests;

public sealed class VcRedistBootstrapperTests
{
    private const string ValidCdnUrl =
        "https://download.visualstudio.microsoft.com/download/pr/ced55bd0-7b56-4221-832d-ba87f2f40e8c/CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B/VC_redist.x64.exe";

    [Fact]
    public void OfficialInstallerUrlIsPinnedAndAllowed()
    {
        Assert.Equal("https://aka.ms/vs/17/release/vc_redist.x64.exe", VcRedistBootstrapper.OfficialInstallerUrl);
        Assert.True(UrlValidator.IsAllowedVcRedistUrl(VcRedistBootstrapper.OfficialInstallerUrl));
    }

    [Fact]
    public void EvaluateReturnsTrueOnlyWhenRegistryAndAllThreeDllsPresent()
    {
        var okProbe = new VcRedistProbeResult(
            RegistryInstalled: true,
            RegistryVersion: "v14.40.33810.00",
            HasVcRuntime140: true,
            HasVcRuntime140_1: true,
            HasMsvcp140: true);

        Assert.True(VcRedistBootstrapper.Evaluate(okProbe, out var version));
        Assert.Equal("v14.40.33810.00", version);

        VcRedistProbeResult[] missingCases =
        [
            okProbe with { RegistryInstalled = false },
            okProbe with { HasVcRuntime140 = false },
            okProbe with { HasVcRuntime140_1 = false },
            okProbe with { HasMsvcp140 = false },
        ];

        foreach (var probe in missingCases)
        {
            Assert.False(VcRedistBootstrapper.Evaluate(probe, out var v));
            Assert.Null(v);
        }
    }

    [Fact]
    public void ProbeDirectoryChecksAllThreeRequiredDlls()
    {
        var dir = Path.Combine(Path.GetTempPath(), $"bodock-vcredist-test-{Guid.NewGuid():N}");
        Directory.CreateDirectory(dir);
        try
        {
            File.WriteAllBytes(Path.Combine(dir, "vcruntime140.dll"), [0x4D, 0x5A]);
            File.WriteAllBytes(Path.Combine(dir, "msvcp140.dll"), [0x4D, 0x5A]);

            var partial = VcRedistBootstrapper.ProbeDirectory(dir, registryInstalled: true, registryVersion: "v14.40.0.0");
            Assert.True(partial.HasVcRuntime140);
            Assert.False(partial.HasVcRuntime140_1);
            Assert.True(partial.HasMsvcp140);
            Assert.False(VcRedistBootstrapper.Evaluate(partial, out _));

            File.WriteAllBytes(Path.Combine(dir, "vcruntime140_1.dll"), [0x4D, 0x5A]);
            var complete = VcRedistBootstrapper.ProbeDirectory(dir, registryInstalled: true, registryVersion: "v14.40.0.0");
            Assert.True(VcRedistBootstrapper.Evaluate(complete, out var ver));
            Assert.Equal("v14.40.0.0", ver);
        }
        finally
        {
            if (Directory.Exists(dir))
                Directory.Delete(dir, recursive: true);
        }
    }

    [Theory]
    [InlineData(0, true)]
    [InlineData(3010, true)]
    [InlineData(1638, true)]
    [InlineData(1223, false)]
    [InlineData(1602, false)]
    [InlineData(1603, false)]
    [InlineData(1, false)]
    [InlineData(-1, false)]
    public void IsSuccessExitCodeAcceptsOnly0_3010_1638(int exitCode, bool expected)
    {
        Assert.Equal(expected, VcRedistBootstrapper.IsSuccessExitCode(exitCode));
    }

    [Fact]
    public void IsInstalledFlagSetHandlesNumericAndStringValues()
    {
        Assert.True(VcRedistBootstrapper.IsInstalledFlagSet(1));
        Assert.True(VcRedistBootstrapper.IsInstalledFlagSet(1L));
        Assert.True(VcRedistBootstrapper.IsInstalledFlagSet("1"));
        Assert.False(VcRedistBootstrapper.IsInstalledFlagSet(0));
        Assert.False(VcRedistBootstrapper.IsInstalledFlagSet(null));
        Assert.False(VcRedistBootstrapper.IsInstalledFlagSet("0"));
    }

    [Fact]
    public async Task DownloadVerifiedInstallerFollowsAllowedRedirectAndValidatesMzHeader()
    {
        var handler = new StubHttpHandler(req =>
        {
            var url = req.RequestUri!.AbsoluteUri;
            if (url == VcRedistBootstrapper.OfficialInstallerUrl)
            {
                var redir = new HttpResponseMessage(HttpStatusCode.MovedPermanently);
                redir.Headers.Location = new Uri(ValidCdnUrl);
                return redir;
            }
            if (url == ValidCdnUrl)
            {
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new ByteArrayContent([0x4D, 0x5A, 0x90, 0x00]),
                };
            }
            return new HttpResponseMessage(HttpStatusCode.NotFound);
        });

        using var client = new HttpClient(handler);
        var tempFile = Path.Combine(Path.GetTempPath(), $"bodock-vc-dl-{Guid.NewGuid():N}.exe");
        try
        {
            await VcRedistBootstrapper.DownloadVerifiedInstallerAsync(
                client,
                VcRedistBootstrapper.OfficialInstallerUrl,
                tempFile,
                CancellationToken.None);

            var bytes = await File.ReadAllBytesAsync(tempFile);
            Assert.Equal([0x4D, 0x5A, 0x90, 0x00], bytes);
        }
        finally
        {
            if (File.Exists(tempFile))
                File.Delete(tempFile);
        }
    }

    [Fact]
    public async Task DownloadVerifiedInstallerRejectsDisallowedRedirectHop()
    {
        var handler = new StubHttpHandler(_ =>
        {
            var redir = new HttpResponseMessage(HttpStatusCode.Found);
            redir.Headers.Location = new Uri("https://evil.example.com/vc_redist.x64.exe");
            return redir;
        });

        using var client = new HttpClient(handler);
        var tempFile = Path.Combine(Path.GetTempPath(), $"bodock-vc-bad-{Guid.NewGuid():N}.exe");
        try
        {
            await Assert.ThrowsAsync<InvalidOperationException>(() =>
                VcRedistBootstrapper.DownloadVerifiedInstallerAsync(
                    client,
                    VcRedistBootstrapper.OfficialInstallerUrl,
                    tempFile,
                    CancellationToken.None));
        }
        finally
        {
            if (File.Exists(tempFile))
                File.Delete(tempFile);
        }
    }

    [Fact]
    public async Task DownloadVerifiedInstallerRejectsNonMzPayload()
    {
        var handler = new StubHttpHandler(_ => new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new ByteArrayContent([0x50, 0x4B, 0x03, 0x04]),
        });

        using var client = new HttpClient(handler);
        var tempFile = Path.Combine(Path.GetTempPath(), $"bodock-vc-nomz-{Guid.NewGuid():N}.exe");
        try
        {
            await Assert.ThrowsAsync<InvalidOperationException>(() =>
                VcRedistBootstrapper.DownloadVerifiedInstallerAsync(
                    client,
                    ValidCdnUrl,
                    tempFile,
                    CancellationToken.None));
        }
        finally
        {
            if (File.Exists(tempFile))
                File.Delete(tempFile);
        }
    }

    private sealed class StubHttpHandler(Func<HttpRequestMessage, HttpResponseMessage> responder) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            return Task.FromResult(responder(request));
        }
    }
}
