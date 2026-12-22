using System.Text;
using BodockInstaller;
using Xunit;

namespace BodockInstallerTests;

public sealed class DownloadFileHelperTests : IDisposable
{
    private readonly string _tempDir;

    public DownloadFileHelperTests()
    {
        _tempDir = Path.Combine(Path.GetTempPath(), $"bodock-dl-test-{Guid.NewGuid():N}");
        Directory.CreateDirectory(_tempDir);
    }

    public void Dispose()
    {
        try
        {
            if (Directory.Exists(_tempDir))
                Directory.Delete(_tempDir, recursive: true);
        }
        catch
        {
            // Best-effort cleanup.
        }
    }

    [Fact]
    public async Task WriteAndValidateHeaderAsync_ClosesWriteHandleBeforePeHeaderValidation()
    {
        var destPath = Path.Combine(_tempDir, "MicrosoftEdgeWebview2Setup.exe");
        var payload = new byte[] { 0x4D, 0x5A, 0x90, 0x00, 0x03, 0x00, 0x00, 0x00 };
        await using var input = new MemoryStream(payload);

        await DownloadFileHelper.WriteAndValidateHeaderAsync(
            input,
            destPath,
            maxBytes: 1024,
            sizeExceededMessage: "too large",
            expectedMagic0: 0x4D,
            expectedMagic1: 0x5A,
            invalidHeaderMessage: "not PE",
            CancellationToken.None);

        Assert.True(File.Exists(destPath));
        Assert.Equal(payload, await File.ReadAllBytesAsync(destPath));
    }

    [Fact]
    public async Task WriteAndValidateHeaderAsync_ClosesWriteHandleBeforeZipHeaderValidation()
    {
        var destPath = Path.Combine(_tempDir, "payload.zip");
        var payload = new byte[] { 0x50, 0x4B, 0x03, 0x04, 0x14, 0x00 };
        await using var input = new MemoryStream(payload);

        await DownloadFileHelper.WriteAndValidateHeaderAsync(
            input,
            destPath,
            maxBytes: 1024,
            sizeExceededMessage: "too large",
            expectedMagic0: 0x50,
            expectedMagic1: 0x4B,
            invalidHeaderMessage: "not ZIP",
            CancellationToken.None);

        Assert.True(File.Exists(destPath));
        Assert.Equal(payload, await File.ReadAllBytesAsync(destPath));
    }

    [Theory]
    [InlineData("<!DOCTYPE html><html>error</html>")]
    [InlineData("M")]
    [InlineData("")]
    public async Task WriteAndValidateHeaderAsync_RejectsInvalidPeHeader(string content)
    {
        var destPath = Path.Combine(_tempDir, "invalid.exe");
        await using var input = new MemoryStream(Encoding.UTF8.GetBytes(content));

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            DownloadFileHelper.WriteAndValidateHeaderAsync(
                input,
                destPath,
                maxBytes: 1024,
                sizeExceededMessage: "too large",
                expectedMagic0: 0x4D,
                expectedMagic1: 0x5A,
                invalidHeaderMessage: "invalid PE header",
                CancellationToken.None));

        Assert.Equal("invalid PE header", ex.Message);
    }

    [Fact]
    public async Task WriteAndValidateHeaderAsync_RejectsPayloadExceedingMaxBytes()
    {
        var destPath = Path.Combine(_tempDir, "oversized.exe");
        var payload = new byte[128];
        payload[0] = 0x4D;
        payload[1] = 0x5A;
        await using var input = new MemoryStream(payload);

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            DownloadFileHelper.WriteAndValidateHeaderAsync(
                input,
                destPath,
                maxBytes: 64,
                sizeExceededMessage: "size limit exceeded",
                expectedMagic0: 0x4D,
                expectedMagic1: 0x5A,
                invalidHeaderMessage: "not PE",
                CancellationToken.None));

        Assert.Equal("size limit exceeded", ex.Message);
    }
}
