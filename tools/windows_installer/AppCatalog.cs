namespace BodockInstaller;

internal sealed record AppDescriptor(
    string Id,
    string DisplayName,
    string InstallSubDir,
    string[] ExeCandidates);

internal static class AppCatalog
{
    private static readonly Dictionary<string, AppDescriptor> Allowed = new(StringComparer.Ordinal)
    {
        ["bodock"] = new AppDescriptor(
            Id: "bodock",
            DisplayName: "Bo-dock",
            InstallSubDir: "Bo-dock",
            ExeCandidates: ["launcher3_app.exe", "Bo-dock.exe", "bodock.exe"]),
        ["codock"] = new AppDescriptor(
            Id: "codock",
            DisplayName: "Codock Studio",
            InstallSubDir: "Codock Studio",
            ExeCandidates: ["Codock Studio.exe", "Codock.exe", "codock.exe"]),
    };

    public static bool TryGet(string? rawId, out AppDescriptor descriptor)
    {
        if (string.IsNullOrWhiteSpace(rawId))
        {
            descriptor = null!;
            return false;
        }
        var normalized = rawId.Trim().ToLowerInvariant();
        return Allowed.TryGetValue(normalized, out descriptor!);
    }
}
