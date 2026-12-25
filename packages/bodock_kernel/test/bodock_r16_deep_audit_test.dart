import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/hosting/bodock-login').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R15-01/03: hosting fetchWithTimeout and error logging', () {
    test('hosting/bodock-login/index.html uses fetchWithTimeout, checks res.ok, and has 0 catch (_) {}', () {
      final src = File('${repoRoot.path}/hosting/bodock-login/index.html')
          .readAsStringSync();

      expect(src, contains('async function fetchWithTimeout('));
      expect(src, contains('new AbortController()'));
      expect(
        src,
        contains(
          r'fetchWithTimeout(`https://open.neis.go.kr/hub/schoolInfo?Type=json&SCHUL_NM=${encodeURIComponent(q)}`)',
        ),
      );
      expect(src, contains('if (!putRes.ok)'));
      expect(src, contains('if (!profRes.ok)'));
      expect(src, contains('[bodock-login] Signup profile write failed:'));
      expect(src, contains('[bodock-login] Profile fetch failed:'));
      expect(src, contains('[bodock-login] Failed to get Firebase ID token:'));
      expect(
        RegExp(r'catch\s*\(_\)\s*\{\s*\}').hasMatch(src),
        isFalse,
        reason: 'hosting/bodock-login/index.html must not contain empty catch (_) {} blocks',
      );
    });

    test('hosting/clouddock/connect/index.html wraps RTDB calls in fetchWithTimeout and has 0 catch (_) {}', () {
      final src = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
          .readAsStringSync();

      expect(src, contains('async function fetchWithTimeout('));
      expect(src, contains('fetchWithTimeout(await buildRtdbSessionUrl(sessionKey)'));
      expect(src, contains('fetchWithTimeout(await buildRtdbSessionUrl(targetKey)'));
      expect(src, contains('[clouddock-connect] Failed to get ID token for RTDB URL:'));
      expect(
        RegExp(r'catch\s*\(_\)\s*\{\s*\}').hasMatch(src),
        isFalse,
        reason: 'hosting/clouddock/connect/index.html must not contain empty catch (_) {} blocks',
      );
    });

    test('hosting/bodock/web-modules msgdock and meal use AbortController timeout', () {
      final msgdock = File(
        '${repoRoot.path}/hosting/bodock/web-modules/msgdock/index.html',
      ).readAsStringSync();
      final meal = File(
        '${repoRoot.path}/hosting/bodock/web-modules/meal/index.html',
      ).readAsStringSync();

      expect(msgdock, contains('new AbortController()'));
      expect(meal, contains('new AbortController()'));
      expect(meal, contains('fetchWithTimeout(url,'));
    });
  });

  group('BDK-R15-02: focused bodock_module_manager.dart catch logging', () {
    test('key IPC, cache-clear, and lowSpecMode catches emit debugPrint diagnostics', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
      ).readAsStringSync();

      expect(src, contains('[BodockModuleManager] _handleEvcFallbackIpc payload decode error'));
      expect(src, contains('[BodockModuleManager] _clearTimetableDiskCache error:'));
      expect(src, contains('[BodockModuleManager] Failed to persist lowSpecMode:'));
    });
  });
}
