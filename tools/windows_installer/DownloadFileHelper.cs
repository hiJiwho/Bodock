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
        CancellationToken ct)
    {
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
                await output.WriteAsync(buffer.AsMemory(0, read), ct).ConfigureAwait(false);
            }
            await output.FlushAsync(ct).ConfigureAwait(false);
        }

        // Open for reading only after the File.Create write handle (FileShare.None) is disposed.
        var magic = new byte[2];
        using var fs = File.OpenRead(destinationPath);
        if (fs.Read(magic, 0, 2) < 2 || magic[0] != expectedMagic0 || magic[1] != expectedMagic1)
            throw new InvalidOperationException(invalidHeaderMessage);
    }
}
