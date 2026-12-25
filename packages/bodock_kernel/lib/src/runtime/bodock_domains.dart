/// Single source of truth for Bo-dock's canonical `*.753210.xyz` domains,
/// endpoints, and legacy `*.web.app` alias / compatibility mappings.
///
/// Policy (Track AG / AH Domain Unification):
/// - All in-app user-facing URLs, QR links, and host labels MUST use the
///   canonical `*.753210.xyz` domains defined in [BodockDomains].
/// - Legacy `*.web.app` hosts are retained ONLY as compatibility alias keys in
///   [legacyExternalAliases] (so older Firebase Hosting links normalize cleanly
///   to `*.753210.xyz` while Firebase default hosting continues serving).
/// - No other Dart source file under `packages/bodock_kernel/lib`,
///   `apps/bodock_class/lib`, `apps/bodock_teacher_web/lib`, or
///   `apps/boteach/lib` should hardcode `753210.xyz` or `*.web.app` literals
///   directly (enforced by `bodock_domains_guard_test.dart`).
abstract final class BodockDomains {
  // ---------------------------------------------------------------------------
  // Canonical Custom Domain (*.753210.xyz) Primary Origins
  // ---------------------------------------------------------------------------

  /// Official Bo-dock portal & standalone HTML web modules host.
  static const String portalBaseUrl = 'https://bodock.753210.xyz';

  /// Official Bo-dock Flutter Web launcher / class shell host.
  static const String webLauncherBaseUrl = 'https://fast.bodock.753210.xyz';

  /// Unified Google OAuth login portal host (Firebase Hosting target `bodock-login`).
  static const String loginPortalBaseUrl = 'https://login.bodock.753210.xyz';

  /// Authorized fallback login portal host when `bodock-login.web.app` returns
  /// `auth/unauthorized-domain` before Firebase Console Authorized domains update.
  /// Also passed explicitly by `apps/bodock_class` desktop OAuth flows while
  /// kernel defaults remain on `*.web.app`.
  static const String loginPortalFallbackUrl = 'https://login.bodock.753210.xyz';

  /// Short CDN & Layer 1A sysmod / kernel version host.
  static const String cdnBaseUrl = 'https://bdo.753210.xyz';

  /// Short CDN hostname for user-facing status labels.
  static const String cdnHost = 'bdo.753210.xyz';

  /// Teacher web console host.
  static const String teacherConsoleBaseUrl = 'https://teach.753210.xyz';

  /// Teacher web console hostname.
  static const String teacherConsoleHost = 'teach.753210.xyz';

  /// Teacher fast-entry alias hostname.
  static const String teacherFastHost = 'teacher.fast.bodock.753210.xyz';

  /// Legacy Firebase Hosting default hostname for the teacher console.
  static const String legacyTeacherConsoleHost = 'bodock-teacher.web.app';

  /// Hostnames whose initial Bo-dock role defaults to `'teacher'`.
  static const Set<String> teacherDefaultRoleHosts = <String>{
    teacherConsoleHost,
    legacyTeacherConsoleHost,
    teacherFastHost,
  };

  /// CloudDock connect web portal URL.
  static const String cloudConnectPortalUrl =
      'https://clouddock.753210.xyz/connect/';

  /// CloudDock connect display host/path for user-facing descriptions.
  static const String cloudConnectPortalDisplay = 'clouddock.753210.xyz/connect';

  /// Legacy Boardest CloudDock QR pairing host (authorized Firebase Hosting domain).
  static const String legacyCloudConnectBaseUrl =
      'https://clouddock.753210.xyz/connect';

  /// Legacy Boardest Teacher OAuth host (authorized Firebase Hosting domain).
  static const String legacyTeacherOAuthBaseUrl =
      'https://login.bodock.753210.xyz';

  /// Codock Studio landing portal host (strictly separated from Bo-dock).
  static const String codockPortalBaseUrl = 'https://codock.753210.xyz';

  /// Codock Studio web editor host.
  static const String codockEditorBaseUrl = 'https://edit.codock.753210.xyz';

  /// Unified installer portal host.
  static const String installerPortalBaseUrl = 'https://install.753210.xyz';

  // ---------------------------------------------------------------------------
  // Derived Canonical Endpoints (*.753210.xyz)
  // ---------------------------------------------------------------------------

  /// Default brand favicon URL.
  static const String brandLogoUrl = '$portalBaseUrl/favicon.png';

  /// Default externalized brand identity JSON URL.
  static const String brandIdentityUrl = '$portalBaseUrl/brand/identity.json';

  /// Secondary Firebase Hosting mirror of the public Store registry.
  static const String storeRegistryMirrorUrl =
      '$portalBaseUrl/store/registry.json';

  /// Standalone HTML Meal / MealCall module URL.
  static const String standaloneMealModuleUrl =
      '$portalBaseUrl/web-modules/meal/';

  /// Standalone HTML MsgDock module URL.
  static const String standaloneMsgDockModuleUrl =
      '$portalBaseUrl/web-modules/msgdock/';

  /// Default module CDN base URL.
  static const String modulesCdnBaseUrl = '$cdnBaseUrl/modules';

  /// Layer 1A system module registry URL.
  static const String sysmodRegistryUrl = '$cdnBaseUrl/sysmod/registry.json';

  /// L0 Kernel self-update version manifest URL.
  static const String kernelVersionUrl = '$cdnBaseUrl/kernel/version.json';

  /// Second-layer web viewers served under [cdnBaseUrl].
  static const String pdfPenViewerUrl = '$cdnBaseUrl/pdf-pen/';
  static const String textbookProViewerUrl = '$cdnBaseUrl/textbookpro/';
  static const String hwpViewerUrl = '$cdnBaseUrl/hwp-viewer/';

  /// Preview QR URL used in disconnected CloudDock widget cards.
  static const String cloudConnectPreviewQrUrl =
      '$legacyCloudConnectBaseUrl/?key=preview';

  // ---------------------------------------------------------------------------
  // External Alias / Compatibility / Worker Proxy (*.753210.xyz)
  // ---------------------------------------------------------------------------

  /// Root domain for external custom-domain aliases.
  static const String legacyAliasRootDomain = '753210.xyz';

  /// Retired system-module web/iframe host suffix (HTTP 410 Gone tombstone).
  static const String deprecatedSystemModuleHostSuffix =
      '.sys.mod.bodock.753210.xyz';

  /// Cloudflare Worker JSON API proxy for Comcigan timetables.
  /// (Hosted on Cloudflare Workers Custom Domain, not Firebase Hosting.)
  static const String comciganProxyBaseUrl = portalBaseUrl;

  /// Cloudflare Worker public REST API for BDM Cloud (teacher Google Drive
  /// `appDataFolder`, TBP links, `.BDM` metadata, and class-shared files).
  /// (Hosted on Cloudflare Workers Custom Domain, not Firebase Hosting.)
  static const String bdmCloudApiBaseUrl = portalBaseUrl;

  /// Firebase Functions OAuth token exchange / refresh API base URL.
  static const String cloudAuthApiBaseUrl = portalBaseUrl;

  /// Map of legacy `*.web.app` alias hosts to their canonical `*.753210.xyz`
  /// primary origins for backward-compatible link normalization / fallback.
  static const Map<String, String> legacyExternalAliases = <String, String>{
    'bodock.web.app': portalBaseUrl,
    'bodock-class-753210.web.app': webLauncherBaseUrl,
    'bodock-teacher.web.app': teacherConsoleBaseUrl,
    'bodock-login.web.app': loginPortalBaseUrl,
    'bdo.web.app': cdnBaseUrl,
    'bdm.web.app': 'https://bdm.753210.xyz',
    'clouddock.web.app': 'https://clouddock.753210.xyz',
    'codock-by-jiwho.web.app': codockPortalBaseUrl,
  };

  // ---------------------------------------------------------------------------
  // URL Builders & Compatibility Helpers
  // ---------------------------------------------------------------------------

  /// Standalone student no-signup participation web page base URL.
  static const String studentJoinBaseUrl = '$portalBaseUrl/join/';

  /// Builds the canonical student no-signup participation URL for a 6-digit
  /// [joinCode] (e.g. `https://bodock.web.app/join/?code=123456`).
  static String studentJoinUrl(String joinCode) {
    final digits = joinCode.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return studentJoinBaseUrl;
    return '$studentJoinBaseUrl?code=$digits';
  }

  /// Builds the canonical `*.web.app` Flutter Web launcher URL for [moduleId].
  static String moduleWebUrl(String moduleId, {String role = 'class'}) {
    final encodedId = Uri.encodeComponent(moduleId.trim().toLowerCase());
    return role == 'teacher'
        ? '$webLauncherBaseUrl/?role=teacher&module=$encodedId'
        : '$webLauncherBaseUrl/?module=$encodedId';
  }

  /// Builds the classroom/dedicated-room preview link shown during OOBE.
  static String classroomLinkPreview({
    required String schoolId,
    required bool dedicatedRoom,
    String roomId = '',
    String classCode = '',
  }) {
    final cleanSchool = schoolId.trim().toLowerCase();
    if (cleanSchool.isEmpty) {
      return '학교를 선택하면 연동 주소가 생성됩니다 ($webLauncherBaseUrl)';
    }
    if (dedicatedRoom) {
      final cleanRoom = roomId.trim().toLowerCase();
      return '$webLauncherBaseUrl/$cleanSchool/${cleanRoom.isNotEmpty ? cleanRoom : '전용실-미입력'}';
    }
    return '$webLauncherBaseUrl/$cleanSchool/$classCode';
  }

  /// Builds the CloudDock QR pairing URL for an active RTDB passkey session.
  static String cloudConnectPairUrl({
    required String sessionId,
    required String challenge,
    required String schoolName,
    required String deviceLabel,
    required String schoolId,
    required int timestampMs,
  }) {
    return '$legacyCloudConnectBaseUrl/?key=$sessionId&c=$challenge'
        '&school=${Uri.encodeComponent(schoolName)}'
        '&device=${Uri.encodeComponent(deviceLabel)}'
        '&schoolId=${Uri.encodeComponent(schoolId)}'
        '&t=$timestampMs';
  }

  /// Returns `true` if [url] points to a retired `*.sys.mod.bodock.753210.xyz`
  /// system-module host.
  static bool isDeprecatedSystemModuleUrl(String url) {
    return url.toLowerCase().contains(deprecatedSystemModuleHostSuffix);
  }

  /// Returns `true` if [host] is a known `.753210.xyz` external alias host.
  static bool isLegacyAliasHost(String host) {
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return legacyExternalAliases.containsKey(lower);
  }

  /// Normalizes a legacy `.753210.xyz` external alias URL to its canonical
  /// `*.web.app` primary origin while preserving path, query, and fragment.
  ///
  /// Local development origins (`localhost`, `127.0.0.1`, `127.0.0.2`),
  /// `*.web.app` URLs, Worker API URLs (`comcigan.753210.xyz`), and unrelated
  /// external URLs are returned unchanged.
  static String canonicalizeLegacyAliasUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
      return trimmed;
    }
    final canonicalOrigin = legacyExternalAliases[parsed.host.toLowerCase()];
    if (canonicalOrigin == null) return trimmed;
    final targetBase = Uri.parse(canonicalOrigin);
    final updated = parsed.replace(
      scheme: targetBase.scheme,
      host: targetBase.host,
      port: targetBase.hasPort ? targetBase.port : null,
    );
    return updated.toString();
  }

  /// Explicit allowlist of trusted Bo-dock OAuth popup/SSO sender hosts.
  static const Set<String> trustedLoginHosts = <String>{
    'login.bodock.753210.xyz',
    'bodock-login.web.app',
    'bodock-login-os.web.app',
  };

  /// Returns `true` if [origin] is a trusted Bo-dock OAuth popup/SSO sender
  /// origin (`login.bodock.753210.xyz`, legacy `bodock-login*.web.app`
  /// aliases, or local dev `localhost`/`127.0.0.1`).
  static bool isTrustedLoginOrigin(String origin) {
    if (origin.isEmpty) return false;
    final uri = Uri.tryParse(origin);
    if (uri == null || uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    if (uri.scheme == 'http' && (host == 'localhost' || host == '127.0.0.1')) {
      return true;
    }
    if (uri.scheme != 'https') return false;
    return trustedLoginHosts.contains(host);
  }

  /// Returns `true` if [host] is a teacher-default entry host
  /// (`teach.753210.xyz`, `bodock-teacher.web.app`, or
  /// `teacher.fast.bodock.753210.xyz`).
  static bool isTeacherDefaultHost(String host) {
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return teacherDefaultRoleHosts.contains(lower);
  }

  /// Resolves the default initial Bo-dock role for [uri] (e.g. `Uri.base` on web).
  ///
  /// Precedence:
  /// 1. Explicit valid `?role=` query parameter (`teacher` or `class`).
  /// 2. Known teacher-default entry hosts ([teacherDefaultRoleHosts]) -> `'teacher'`.
  /// 3. [fallback] (defaults to `'class'`).
  static String resolveDefaultRoleForUri(
    Uri? uri, {
    String fallback = 'class',
  }) {
    if (uri != null) {
      final queryRole = uri.queryParameters['role']?.trim().toLowerCase();
      if (queryRole != null && (queryRole == 'teacher' || queryRole == 'class')) {
        return queryRole;
      }
      if (isTeacherDefaultHost(uri.host)) {
        return 'teacher';
      }
    }
    return fallback;
  }
}
