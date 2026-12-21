using System.Text.RegularExpressions;

namespace BodockInstaller;

internal static class UrlValidator
{
    private static readonly Regex AllowedOriginRegex = new(
        @"\Ahttps://(([a-z0-9-]+\.)*install\.753210\.xyz|bodock-install\.web\.app)\z",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    private static readonly Regex AllowedGitHubPathRegex = new(
        @"\A/hiJiwho/(Bodock-releases|Bodock|Codock)/",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    private static readonly HashSet<string> AllowedStaticHosts = new(StringComparer.OrdinalIgnoreCase)
    {
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "install.753210.xyz",
        "bodock-install.web.app",
    };

    public static bool IsAllowedOrigin(string? urlOrOrigin)
    {
        if (string.IsNullOrWhiteSpace(urlOrOrigin))
            return false;

        if (!Uri.TryCreate(urlOrOrigin.Trim(), UriKind.Absolute, out var uri))
            return false;

        if (!string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
            return false;

        if (!uri.IsDefaultPort || !string.IsNullOrEmpty(uri.UserInfo))
            return false;

        var origin = $"https://{uri.Host.ToLowerInvariant()}";
        return AllowedOriginRegex.IsMatch(origin);
    }

    public static bool IsAllowedDownloadUrl(string? url)
    {
        if (string.IsNullOrWhiteSpace(url))
            return false;

        var trimmed = url.Trim();
        if (trimmed.Any(char.IsWhiteSpace) || trimmed.Contains('\\'))
            return false;

        var lower = trimmed.ToLowerInvariant();
        if (lower.Contains("%2e") || lower.Contains("%2f") || lower.Contains("%5c"))
            return false;

        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri))
            return false;

        if (!string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
            return false;

        if (!uri.IsDefaultPort || !string.IsNullOrEmpty(uri.UserInfo))
            return false;

        foreach (var seg in uri.Segments)
        {
            var clean = seg.TrimEnd('/');
            if (clean == ".." || clean == ".")
                return false;
        }

        var host = uri.Host.ToLowerInvariant();
        if (host == "github.com")
            return AllowedGitHubPathRegex.IsMatch(uri.AbsolutePath);

        return AllowedStaticHosts.Contains(host);
    }
}
