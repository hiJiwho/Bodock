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

/// Unified deep-link parser and Windows URL protocol registration helper
/// for the unified single Bo-dock app.
class BodockDeepLinkService {
  BodockDeepLinkService._();

  static const Set<String> supportedSchemes = {'bodock', 'boardest'};

  static const Set<String> _teacherOnlyModules = {
    'mod-teacher',
    'mod-mealcall-teacher',
    'mod-assessment-teacher',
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

  /// Extracts the first `bodock://` or `boardest://` URI from CLI launch args.
  static String? extractInitialDeepLinkArg(List<String> args) {
    for (final raw in args) {
      final parsed = parse(raw);
      if (parsed != null) return parsed.rawUri;
    }
    return null;
  }

  /// Parses a raw `bodock://` or `boardest://` URI string.
  /// Returns `null` if the URI is empty or uses an unsupported scheme.
  static BodockDeepLinkRoute? parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !supportedSchemes.contains(uri.scheme.toLowerCase())) {
      return null;
    }

    final host = uri.host.trim().toLowerCase();
    final pathSegments = uri.pathSegments
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final action = host.isNotEmpty
        ? host
        : (pathSegments.isNotEmpty ? pathSegments.first.toLowerCase() : 'open');

    String? moduleId;
    if (uri.queryParameters['module']?.trim().isNotEmpty == true) {
      moduleId = uri.queryParameters['module']!.trim();
    } else if (action == 'open' && pathSegments.isNotEmpty) {
      final candidate = pathSegments.first.toLowerCase();
      moduleId = _hostToModuleMap[candidate] ?? pathSegments.first;
    } else if (_hostToModuleMap.containsKey(action)) {
      moduleId = _hostToModuleMap[action];
    }

    return BodockDeepLinkRoute(
      rawUri: trimmed,
      scheme: uri.scheme.toLowerCase(),
      action: action,
      moduleId: moduleId,
      queryParameters: Map<String, String>.unmodifiable(uri.queryParameters),
    );
  }

  /// Resolves the target module for [route] while enforcing role boundaries.
  /// Returns `null` if the target module is teacher-only while [userRole] is not `'teacher'`.
  static String? resolveTargetModule(
    BodockDeepLinkRoute route, {
    required String userRole,
  }) {
    final target = route.moduleId;
    if (target == null || target.isEmpty) return null;
    if (userRole != 'teacher' && _teacherOnlyModules.contains(target)) {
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
