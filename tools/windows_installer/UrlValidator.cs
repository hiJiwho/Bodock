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

    private static readonly Regex AllowedVcRedistCdnPathRegex = new(
        @"\A/download/pr/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{64}/VC_redist\.x64\.exe\z",
        RegexOptions.Compiled | RegexOptions.CultureInvariant | RegexOptions.IgnoreCase);

    private static readonly HashSet<string> AllowedStaticHosts = new(StringComparer.OrdinalIgnoreCase)
    {
        "install.753210.xyz",
        "bodock-install.web.app",
    };

    private static readonly HashSet<string> AllowedRedirectHosts = new(StringComparer.OrdinalIgnoreCase)
    {
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    };

    private static readonly string[] AllowedMicrosoftHostSuffixes =
    [
        ".microsoft.com",
        ".msedge.net",
        ".microsoftedge.com",
    ];

    public static bool IsAllowedOrigin(string? urlOrOrigin)
    {
        if (!TryParseSafeHttpsUri(urlOrOrigin, out _, out var uri))
            return false;

        var origin = $"https://{uri.Host.ToLowerInvariant()}";
        return AllowedOriginRegex.IsMatch(origin);
    }

    public static bool IsAllowedDownloadUrl(string? url, bool isRedirect = false)
    {
        if (!TryParseSafeHttpsUri(url, out var trimmed, out var uri))
            return false;

        if (!HasSafePath(trimmed, uri))
            return false;

        var host = uri.Host.ToLowerInvariant();
        if (host == "github.com")
            return AllowedGitHubPathRegex.IsMatch(uri.AbsolutePath);

        if (AllowedStaticHosts.Contains(host))
            return true;

        return isRedirect && AllowedRedirectHosts.Contains(host);
    }

    public static bool IsAllowedExternalUrl(string? url)
    {
        return IsAllowedOrigin(url) || IsAllowedDownloadUrl(url);
    }

    public static bool IsAllowedWebView2BootstrapperUrl(string? url)
    {
        if (!TryParseSafeHttpsUri(url, out var trimmed, out var uri))
            return false;

        if (!HasSafePath(trimmed, uri))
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

    public static bool IsAllowedVcRedistUrl(string? url)
    {
        if (!TryParseSafeHttpsUri(url, out var trimmed, out var uri))
            return false;

        if (!HasSafePath(trimmed, uri))
            return false;

        var host = uri.Host.ToLowerInvariant();
        if (host == "aka.ms")
        {
            return string.Equals(
                uri.AbsolutePath,
                "/vs/17/release/vc_redist.x64.exe",
                StringComparison.OrdinalIgnoreCase);
        }

        if (host == "download.visualstudio.microsoft.com")
        {
            return AllowedVcRedistCdnPathRegex.IsMatch(uri.AbsolutePath);
        }

        return false;
    }

    private static bool TryParseSafeHttpsUri(string? rawUrl, out string trimmed, out Uri uri)
    {
        trimmed = string.Empty;
        uri = null!;
        if (string.IsNullOrWhiteSpace(rawUrl))
            return false;

        var candidate = rawUrl.Trim();
        if (candidate.Any(char.IsWhiteSpace) || candidate.Contains('\\'))
            return false;

        if (!Uri.TryCreate(candidate, UriKind.Absolute, out var parsed))
            return false;

        if (!string.Equals(parsed.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
            return false;

        if (!parsed.IsDefaultPort || !string.IsNullOrEmpty(parsed.UserInfo))
            return false;

        trimmed = candidate;
        uri = parsed;
        return true;
    }

    private static bool HasSafePath(string trimmedUrl, Uri uri)
    {
        // Inspect the raw URL path before '?' or '#' (prior to System.Uri dot-segment
        // normalization) so encoded traversal (%2e, %2f, %5c) and literal dot segments
        // (.. / .) are always blocked, while signed query params (e.g. GitHub
        // release-assets.githubusercontent.com rsct=application%2Foctet-stream) pass.
        var queryOrFragIdx = trimmedUrl.IndexOfAny(['?', '#']);
        var beforeQuery = queryOrFragIdx >= 0 ? trimmedUrl[..queryOrFragIdx] : trimmedUrl;
        var schemeEnd = beforeQuery.IndexOf("://", StringComparison.Ordinal);
        var pathStart = schemeEnd >= 0 ? beforeQuery.IndexOf('/', schemeEnd + 3) : -1;
        var rawPath = pathStart >= 0 ? beforeQuery[pathStart..] : string.Empty;

        var rawPathLower = rawPath.ToLowerInvariant();
        if (rawPathLower.Contains("%2e") || rawPathLower.Contains("%2f") || rawPathLower.Contains("%5c"))
            return false;

        foreach (var seg in rawPath.Split('/'))
        {
            if (seg == ".." || seg == ".")
                return false;
        }

        foreach (var seg in uri.Segments)
        {
            var clean = seg.TrimEnd('/');
            if (clean == ".." || clean == ".")
                return false;
        }

        return true;
    }
}
