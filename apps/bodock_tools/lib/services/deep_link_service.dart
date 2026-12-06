import 'dart:io';

import 'package:flutter/foundation.dart';

/// Parsed `boardest://` or `bodock://` deep link command.
class BodockDeepLinkRoute {
  const BodockDeepLinkRoute({
    required this.scheme,
    required this.targetModuleId,
    required this.action,
    required this.params,
  });

  final String scheme;
  final String targetModuleId;
  final String action;
  final Map<String, String> params;
}

/// Parses legacy `boardest://` and native `bodock://` deep links and registers
/// Windows HKCU URL protocol handlers so web portals (`clouddock.web.app`, `bodock.web.app`)
/// can launch `bodock_tools` directly.
class BodockDeepLinkService {
  BodockDeepLinkService._();

  static const Map<String, String> _hostToModuleMap = {
    'clock': 'mod-clock',
    'timetable': 'mod-timetable',
    'meal': 'mod-meal',
    'eat': 'mod-meal',
    'mealcall': 'mod-mealcall-teacher',
    'msg': 'mod-msgdock-teacher',
    'message': 'mod-msgdock-teacher',
    'cloud': 'mod-cloud',
    'oauth': 'mod-cloud',
    'connect': 'mod-cloud',
    'assessment': 'mod-assessment-teacher',
    'task': 'mod-assessment-teacher',
    'pen': 'mod-pendock',
    'pendock': 'mod-pendock',
    'files': 'mod-filesdock',
    'teacher': 'mod-teacher',
    'store': 'sys-store',
  };

  /// Parses a raw URI string like:
  /// - `boardest://oauth?accessToken=...&refreshToken=...`
  /// - `boardest://mealcall?grade=2&classNo=3`
  /// - `bodock://mod-clock`
  static BodockDeepLinkRoute? parse(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'boardest' && scheme != 'bodock') return null;

    final host = uri.host.trim().toLowerCase();
    final path = uri.pathSegments.isNotEmpty
        ? uri.pathSegments.first.trim().toLowerCase()
        : '';
    final key = host.isNotEmpty ? host : path;
    final targetModule = key.startsWith('mod-') || key.startsWith('sys-')
        ? key
        : (_hostToModuleMap[key] ?? 'mod-teacher');
    final action = uri.pathSegments.length > 1
        ? uri.pathSegments[1]
        : (host == 'oauth' || host == 'connect' ? 'oauth' : 'open');

    return BodockDeepLinkRoute(
      scheme: scheme,
      targetModuleId: targetModule,
      action: action,
      params: Map<String, String>.from(uri.queryParameters),
    );
  }

  /// Registers `boardest://` and `bodock://` URL protocols in Windows HKCU registry.
  static Future<bool> registerWindowsProtocols({String? executablePath}) async {
    if (kIsWeb || !Platform.isWindows) return false;
    final exe = (executablePath ?? Platform.resolvedExecutable).trim();
    if (exe.isEmpty) return false;

    var allOk = true;
    for (final scheme in const ['boardest', 'bodock']) {
      try {
        final baseKey = r'HKCU\Software\Classes\' + scheme;
        final r1 = await Process.run('reg', [
          'add',
          baseKey,
          '/ve',
          '/d',
          'URL:$scheme Protocol',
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
          '$baseKey\\shell\\open\\command',
          '/ve',
          '/d',
          '"$exe" "%1"',
          '/f',
        ]);
        if (r1.exitCode != 0 || r2.exitCode != 0 || r3.exitCode != 0) {
          allOk = false;
        }
      } catch (_) {
        allOk = false;
      }
    }
    return allOk;
  }
}
