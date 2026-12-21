import 'dart:io';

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

  static const Map<String, String> _hostToModuleMap = {
    'clock': 'mod-clock',
    'timetable': 'mod-timetable',
    'meal': 'mod-meal',
    'eat': 'mod-meal',
    'mealcall': 'mod-mealcall-teacher',
    'msg': 'mod-msgdock-teacher',
    'message': 'mod-msgdock-teacher',
    'cloud': 'mod-clouddock',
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

  /// Registers `bodock://` and legacy `boardest://` URL protocols under
  /// `HKCU\Software\Classes` on Windows (no admin privileges required).
  static Future<bool> registerWindowsProtocols({String? executablePath}) async {
    if (!Platform.isWindows) return false;
    final exe = (executablePath ?? Platform.resolvedExecutable).trim();
    if (exe.isEmpty) return false;

    var allOk = true;
    for (final scheme in supportedSchemes) {
      final baseKey = r'HKCU\Software\Classes\' + scheme;
      final cmdKey = baseKey + r'\shell\open\command';
      final r1 = await Process.run('reg', [
        'add',
        baseKey,
        '/ve',
        '/d',
        'URL:Bo-dock Protocol ($scheme)',
        '/f',
      ]);
      final r2 = await Process.run('reg', [
        'add',
        baseKey,
        '/v',
        'URL Protocol',
        '/d',
        '',
        '/f',
      ]);
      final r3 = await Process.run('reg', [
        'add',
        cmdKey,
        '/ve',
        '/d',
        '"$exe" "%1"',
        '/f',
      ]);
      if (r1.exitCode != 0 || r2.exitCode != 0 || r3.exitCode != 0) {
        allOk = false;
      }
    }
    return allOk;
  }
}
