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

    private static readonly string[] AllowedMicrosoftHostSuffixes =
    [
        ".microsoft.com",
        ".msedge.net",
        ".microsoftedge.com",
    ];

    public static bool IsAllowedOrigin(string? urlOrOrigin)
    {
        if (!TryParseSafeHttpsUri(urlOrOrigin, out var uri))
            return false;

        var origin = $"https://{uri.Host.ToLowerInvariant()}";
        return AllowedOriginRegex.IsMatch(origin);
    }

    public static bool IsAllowedDownloadUrl(string? url)
    {
        if (!TryParseSafeHttpsUri(url, out var uri))
            return false;

        if (!HasSafePath(uri))
            return false;

        var host = uri.Host.ToLowerInvariant();
        if (host == "github.com")
            return AllowedGitHubPathRegex.IsMatch(uri.AbsolutePath);

        return AllowedStaticHosts.Contains(host);
    }

    public static bool IsAllowedExternalUrl(string? url)
    {
        return IsAllowedOrigin(url) || IsAllowedDownloadUrl(url);
    }

    public static bool IsAllowedWebView2BootstrapperUrl(string? url)
    {
        if (!TryParseSafeHttpsUri(url, out var uri))
            return false;

        if (!HasSafePath(uri))
            return false;

        var host = uri.Host.ToLowerInvariant();
        if (host is "microsoft.com" or "msedge.net" or "microsoftedge.com")
            return true;

        foreach (var suffix in AllowedMicrosoftHostSuffixes)
        {
            if (host.EndsWith(suffix, StringComparison.Ordinal))
                return true;
        }

        return false;
    }

    private static bool TryParseSafeHttpsUri(string? rawUrl, out Uri uri)
    {
        uri = null!;
        if (string.IsNullOrWhiteSpace(rawUrl))
            return false;

        var trimmed = rawUrl.Trim();
        if (trimmed.Any(char.IsWhiteSpace) || trimmed.Contains('\\'))
            return false;

        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var parsed))
            return false;

        if (!string.Equals(parsed.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
            return false;

        if (!parsed.IsDefaultPort || !string.IsNullOrEmpty(parsed.UserInfo))
            return false;

        uri = parsed;
        return true;
    }

    private static bool HasSafePath(Uri uri)
    {
        // Only inspect the path component for encoded traversal so signed query
        // strings (e.g. GitHub release-assets.githubusercontent.com SAS tokens
        // with rsct=application%2Foctet-stream or base64 %2F in sig) remain valid.
        var pathLower = uri.AbsolutePath.ToLowerInvariant();
        if (pathLower.Contains("%2e") || pathLower.Contains("%2f") || pathLower.Contains("%5c"))
            return false;

        foreach (var seg in uri.Segments)
        {
            var clean = seg.TrimEnd('/');
            if (clean == ".." || clean == ".")
                return false;
        }

        return true;
    }
}
