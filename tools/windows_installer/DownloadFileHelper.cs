using System.Security.Cryptography;

namespace BodockInstaller;

internal static class DownloadFileHelper
{
    public static async Task WriteAndValidateHeaderAsync(
        Stream input,
        string destinationPath,
        long maxBytes,
        string sizeExceededMessage,
        byte expectedMagic0,
        byte expectedMagic1,
        string invalidHeaderMessage,
        CancellationToken ct,
        string? expectedSha256 = null)
    {
        byte[]? expectedHashBytes = null;
        if (!string.IsNullOrWhiteSpace(expectedSha256))
        {
            var trimmed = expectedSha256.Trim();
            if (trimmed.Length != 64)
                throw new InvalidOperationException("예상 SHA-256 해시 형식이 올바르지 않습니다.");
            try
            {
                expectedHashBytes = Convert.FromHexString(trimmed);
            }
            catch (FormatException)
            {
                throw new InvalidOperationException("예상 SHA-256 해시 형식이 올바르지 않습니다.");
            }
        }

        using var hasher = expectedHashBytes is not null
            ? IncrementalHash.CreateHash(HashAlgorithmName.SHA256)
            : null;

        await using (var output = File.Create(destinationPath))
        {
            var buffer = new byte[65536];
            long total = 0;
            int read;
            while ((read = await input.ReadAsync(buffer, ct).ConfigureAwait(false)) > 0)
            {
                total += read;
                if (total > maxBytes)
                    throw new InvalidOperationException(sizeExceededMessage);
                hasher?.AppendData(buffer, 0, read);
                await output.WriteAsync(buffer.AsMemory(0, read), ct).ConfigureAwait(false);
            }
            await output.FlushAsync(ct).ConfigureAwait(false);
        }

        if (expectedHashBytes is not null && hasher is not null)
        {
            var actualHashBytes = hasher.GetHashAndReset();
            if (!CryptographicOperations.FixedTimeEquals(actualHashBytes, expectedHashBytes))
            {
                try { File.Delete(destinationPath); } catch { }
                throw new InvalidOperationException("다운로드 파일의 SHA-256 무결성 검증에 실패했습니다.");
            }
        }

        // Open for reading only after the File.Create write handle (FileShare.None) is disposed.
        var magic = new byte[2];
        using var fs = File.OpenRead(destinationPath);
        if (fs.Read(magic, 0, 2) < 2 || magic[0] != expectedMagic0 || magic[1] != expectedMagic1)
            throw new InvalidOperationException(invalidHeaderMessage);
    }
}
