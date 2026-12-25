/// Shared URL scheme security policy for Bo-dock web/desktop bridges,
/// external browser launches, and `bodock://` / `boardest://` deep links.
///
/// Aligned with Codock Track CB (`os.openUrl` / `os.openDeepLink` whitelist).
class BodockUrlPolicy {
  BodockUrlPolicy._();

  /// Allowed URL schemes for external launch and deep-link relay.
  static const Set<String> allowedSchemes = <String>{
    'https',
    'http',
    'mailto',
    'bodock',
    'boardest',
  };

  /// Schemes representing internal Bo-dock / Boardest deep links.
  static const Set<String> deepLinkSchemes = <String>{
    'bodock',
    'boardest',
  };

  /// Explicitly blocked dangerous or non-portable schemes.
  static const Set<String> blockedSchemes = <String>{
    'javascript',
    'file',
    'intent',
    'data',
    'vbscript',
    'about',
    'blob',
    'chrome',
    'edge',
  };

  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');
  static final RegExp _schemePrefix = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):');

  /// Extracts the lower-cased scheme prefix if present (e.g. `'https'`), else `null`.
  static String? extractScheme(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final match = _schemePrefix.firstMatch(trimmed);
    return match?.group(1)?.toLowerCase();
  }

  /// Returns `true` when [rawUrl] starts with a known dangerous/disallowed scheme.
  static bool hasBlockedScheme(String rawUrl) {
    final scheme = extractScheme(rawUrl);
    if (scheme == null) return false;
    return blockedSchemes.contains(scheme) || !allowedSchemes.contains(scheme);
  }

  /// Returns `true` if [rawUrl] is syntactically valid and uses an allowed scheme.
  static bool isAllowedUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || _controlChars.hasMatch(trimmed)) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (blockedSchemes.contains(scheme) || !allowedSchemes.contains(scheme)) {
      return false;
    }
    if (scheme == 'http' || scheme == 'https') {
      return uri.host.trim().isNotEmpty && uri.userInfo.isEmpty;
    }
    if (scheme == 'mailto') {
      return uri.path.trim().isNotEmpty;
    }
    if (deepLinkSchemes.contains(scheme)) {
      return uri.host.trim().isNotEmpty || uri.path.trim().isNotEmpty;
    }
    return false;
  }

  /// Returns the trimmed URL if it passes [isAllowedUrl], otherwise `null`.
  static String? sanitizeExternalUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    return isAllowedUrl(trimmed) ? trimmed : null;
  }

  /// Returns `true` if [rawUrl] is an allowed `bodock://` or `boardest://` deep link.
  static bool isDeepLinkUrl(String rawUrl) {
    if (!isAllowedUrl(rawUrl)) return false;
    final scheme = extractScheme(rawUrl);
    return scheme != null && deepLinkSchemes.contains(scheme);
  }

  /// Resolves a deep link or external URL with an optional [fallbackUrl].
  /// Returns `null` if neither passes [isAllowedUrl].
  static String? resolveDeepLinkUrl(String rawUrl, {String? fallbackUrl}) {
    final primary = sanitizeExternalUrl(rawUrl);
    if (primary != null) return primary;
    if (fallbackUrl != null) {
      return sanitizeExternalUrl(fallbackUrl);
    }
    return null;
  }
}
