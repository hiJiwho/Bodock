import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/firebase.json').existsSync() &&
        Directory('${dir.path}/hosting/bodock-login').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final root = _findRepoRoot();

  group('BDK-R27-01 & BDK-R27-02: SSO bridge hardening', () {
    test('sso-client.js enforces event.source checks for session and logout messages', () {
      final src = File('${root.path}/hosting/bodock-login/sso-client.js').readAsStringSync();
      expect(src, contains('if (!iframe.contentWindow || event.source !== iframe.contentWindow) return;'));
      expect(src, contains('if (!iframeEl || !iframeEl.contentWindow || event.source !== iframeEl.contentWindow) return;'));
      expect(src, isNot(contains('catch (_)')));
    });

    test('sso.html removes expired session from localStorage without setting logout marker', () {
      final src = File('${root.path}/hosting/bodock-login/sso.html').readAsStringSync();
      expect(src, contains("window.localStorage.removeItem(STORAGE_KEY)"));
      expect(src, contains('[bodock-sso] Failed to remove expired session:'));
      expect(src, isNot(contains('catch (_)')));
    });
  });

  group('BDK-R27-03: firebase.json bodock-admin no-store header', () {
    test('bodock-admin sets Cache-Control: no-cache, no-store, must-revalidate', () {
      final cfg = jsonDecode(File('${root.path}/firebase.json').readAsStringSync())
          as Map<String, dynamic>;
      final hosting = (cfg['hosting'] as List).cast<Map<String, dynamic>>();
      final admin = hosting.firstWhere((e) => e['target'] == 'bodock-admin');
      final headers = (admin['headers'] as List).cast<Map<String, dynamic>>();
      final wildcard = headers.firstWhere((r) => r['source'] == '**');
      final kv = (wildcard['headers'] as List).cast<Map<String, dynamic>>();
      expect(
        kv.any((h) => h['key'] == 'Cache-Control' && h['value'] == 'no-cache, no-store, must-revalidate'),
        isTrue,
      );
    });
  });

  group('BDK-R27-04: database.rules.json cloud_notes classroom write guard', () {
    test('cloud_notes blocks .bodock.local writes while keeping auth != null read', () {
      final decoded = jsonDecode(File('${root.path}/database.rules.json').readAsStringSync())
          as Map<String, dynamic>;
      final room = (((decoded['rules'] as Map)['cloud_notes'] as Map)[r'$room_key'] as Map);
      expect(room['.read'], 'auth != null');
      expect(room['.write'].toString(), contains('.bodock.local'));
    });
  });
}
