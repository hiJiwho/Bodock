import 'deep_link_platform_stub.dart'
    if (dart.library.io) 'deep_link_platform_io.dart' as deep_link_platform;

/// Parsed deep-link route for `bodock://` and legacy `boardest://` URIs.
class BodockDeepLinkRoute {
  const BodockDeepLinkRoute({
    required this.rawUri,
    required this.scheme,
    required this.action,
    required this.moduleId,
    required this.queryParameters,
  });

  final String rawUri;
  final String scheme;
  final String action;
  final String? moduleId;
  final Map<String, String> queryParameters;
}

/// Short-window deduplicator preventing duplicate delivery of identical
/// deep-link URIs across cold-start CLI args and warm-start platform streams.
class BodockDeepLinkDeduplicator {
  BodockDeepLinkDeduplicator({
    this.window = const Duration(seconds: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration window;
  final DateTime Function() _clock;
  String? _lastUri;
  DateTime? _lastAt;

  /// Returns `true` if [rawUri] should be processed, or `false` if it is a
  /// duplicate received within [window].
  bool shouldAccept(String rawUri) {
    final normalized = rawUri.trim();
    if (normalized.isEmpty) return false;
    final now = _clock();
    if (_lastUri == normalized && _lastAt != null) {
      final diff = now.difference(_lastAt!);
      if (!diff.isNegative && diff < window) {
        return false;
      }
    }
    _lastUri = normalized;
    _lastAt = now;
    return true;
  }

  void reset() {
    _lastUri = null;
    _lastAt = null;
  }
}

/// Unified deep-link parser and Windows URL protocol registration helper
/// for the unified single Bo-dock app.
class BodockDeepLinkService {
  BodockDeepLinkService._();

  static const Set<String> supportedSchemes = {'bodock', 'boardest'};

  static const Set<String> _authHosts = {'auth', 'oauth', 'connect'};

  static const Set<String> _teacherOnlyModules = {
    'mod-teacher',
    'mod-mealcall-teacher',
    'mod-assessment-teacher',
    'mod-msgdock-teacher',
  };

  static const Map<String, String> _hostToModuleMap = {
    'clock': 'mod-clock',
    'timetable': 'mod-timetable',
    'meal': 'mod-meal',
    'eat': 'mod-meal',
    'mealcall': 'mod-mealcall-teacher',
    'msg': 'mod-msgdock-teacher',
    'message': 'mod-msgdock-teacher',
    'cloud': 'mod-clouddock',
    'auth': 'mod-clouddock',
    'oauth': 'mod-clouddock',
    'connect': 'mod-clouddock',
    'assessment': 'mod-assessment-teacher',
    'task': 'mod-assessment-teacher',
    'pen': 'mod-pendock',
    'pendock': 'mod-pendock',
    'files': 'mod-files',
    'teacher': 'mod-teacher',
    'store': 'mod-store',
  };

  /// Returns true if [raw] starts with a supported scheme (case-insensitive).
  static bool hasSupportedScheme(String raw) {
    final trimmed = raw.trim().toLowerCase();
    return trimmed.startsWith('bodock://') || trimmed.startsWith('boardest://');
  }

  /// Extracts the first `bodock://` or `boardest://` URI from CLI launch args.
  static String? extractInitialDeepLinkArg(List<String> args) {
    for (final raw in args) {
      final parsed = parse(raw);
      if (parsed != null) return parsed.rawUri;
    }
    return null;
  }

  /// Decodes raw query string preserving literal `+` characters in OAuth
  /// `code`/`token`/`state` parameters and guarding malformed percent sequences.
  static Map<String, String>? _safeParseQueryParameters(Uri uri) {
    final rawQuery = uri.query;
    if (rawQuery.isEmpty) return const <String, String>{};
    final out = <String, String>{};
    try {
      for (final pair in rawQuery.split('&')) {
        if (pair.isEmpty) continue;
        final eqIdx = pair.indexOf('=');
        final rawKey = eqIdx >= 0 ? pair.substring(0, eqIdx) : pair;
        final rawVal = eqIdx >= 0 ? pair.substring(eqIdx + 1) : '';
        final key = Uri.decodeComponent(rawKey);
        final val = Uri.decodeComponent(rawVal);
        if (key.isNotEmpty) {
          out[key] = val;
        }
      }
      return out;
    } on FormatException {
      return null;
    }
  }

  /// Parses a raw `bodock://` or `boardest://` URI string.
  /// Returns `null` if the URI is empty, uses an unsupported scheme, or contains
  /// malformed percent-encoded UTF-8 sequences.
  static BodockDeepLinkRoute? parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !supportedSchemes.contains(uri.scheme.toLowerCase())) {
      return null;
    }

    final host = uri.host.trim().toLowerCase();
    final List<String> pathSegments;
    try {
      pathSegments = uri.pathSegments
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } on FormatException {
      return null;
    }

    final queryParameters = _safeParseQueryParameters(uri);
    if (queryParameters == null) return null;

    final action = host.isNotEmpty
        ? host
        : (pathSegments.isNotEmpty ? pathSegments.first.toLowerCase() : 'open');

    final effectiveSegments =
        (host.isEmpty && pathSegments.isNotEmpty && action == 'open')
            ? pathSegments.skip(1).toList()
            : pathSegments;

    String? moduleId;
    if (_authHosts.contains(host)) {
      // Auth/OAuth/Connect routes always target CloudDock and cannot be hijacked by ?module=.
      moduleId = 'mod-clouddock';
    } else if (queryParameters['module']?.trim().isNotEmpty == true) {
      final rawModule = queryParameters['module']!.trim();
      moduleId = _hostToModuleMap[rawModule.toLowerCase()] ?? rawModule;
    } else if (action == 'open' && effectiveSegments.isNotEmpty) {
      final candidate = effectiveSegments.first.toLowerCase();
      moduleId = _hostToModuleMap[candidate] ?? effectiveSegments.first;
    } else if (_hostToModuleMap.containsKey(action)) {
      moduleId = _hostToModuleMap[action];
    }

    return BodockDeepLinkRoute(
      rawUri: trimmed,
      scheme: uri.scheme.toLowerCase(),
      action: action,
      moduleId: moduleId,
      queryParameters: Map<String, String>.unmodifiable(queryParameters),
    );
  }

  /// Resolves the target module for [route] while enforcing role boundaries.
  /// Returns `null` if the target module is teacher-only while [userRole] is not `'teacher'`.
  static String? resolveTargetModule(
    BodockDeepLinkRoute route, {
    required String userRole,
  }) {
    final target = route.moduleId?.trim();
    if (target == null || target.isEmpty) return null;
    final normalizedTarget = target.toLowerCase();
    final canonicalTarget =
        _hostToModuleMap[normalizedTarget] ?? normalizedTarget;
    if (userRole != 'teacher' &&
        _teacherOnlyModules.contains(canonicalTarget)) {
      return null;
    }
    return target;
  }

  /// Registers `bodock://` and legacy `boardest://` URL protocols under
  /// `HKCU\Software\Classes` on Windows (no admin privileges required).
  /// Web-safe no-op on non-Windows targets.
  static Future<bool> registerWindowsProtocols({String? executablePath}) {
    return deep_link_platform.registerWindowsUrlProtocols(
      schemes: supportedSchemes,
      executablePath: executablePath,
    );
  }
}
