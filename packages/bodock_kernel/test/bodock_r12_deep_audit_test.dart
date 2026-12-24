import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bdo/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R11-01: residual empty catch logging hardening', () {
    test('bodock_local_html_host_io.dart logs server/tempDir/response failures', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_local_html_host_io.dart',
      ).readAsStringSync();
      expect(src, contains('[BodockLocalHtmlHost] Failed to close loopback server:'));
      expect(src, contains('[BodockLocalHtmlHost] Failed to delete tempDir:'));
      expect(src, contains('[BodockLocalHtmlHost] Request handler error:'));
      expect(src, contains('[BodockLocalHtmlHost] Failed to clean up tempDir on error:'));
    });

    test('workspace_persistence_service.dart logs SharedPreferences/JSON failures', () {
      final src = File(
        '${repoRoot.path}/apps/bodock_class/lib/services/workspace_persistence_service.dart',
      ).readAsStringSync();
      expect(src, contains('[WorkspacePersistence] saveState failed:'));
      expect(src, contains('[WorkspacePersistence] loadRawLayout failed:'));
      expect(src, contains('[WorkspacePersistence] Skipping corrupt custom preset:'));
      expect(src, isNot(contains('} catch (_) {}')));
    });

    test('bodock_root_bridge.dart logs mode, clipboard, and param decode errors', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart',
      ).readAsStringSync();
      expect(src, contains('[BodockRootBridge] Failed to load operating mode:'));
      expect(src, contains('[BodockRootBridge] Failed to persist operating mode:'));
      expect(src, contains('[BodockRootBridge] osClipboardSet failed:'));
      expect(src, contains('[BodockRootBridge] Failed to decode bridge params JSON:'));
    });

    test('standalone_settings_store.dart logs load/save errors', () {
      final src = File(
        '${repoRoot.path}/apps/bodock_standalone/lib/src/standalone_settings_store.dart',
      ).readAsStringSync();
      expect(src, contains('[StandaloneSettingsStore] Failed to load settings:'));
      expect(src, contains('[StandaloneSettingsStore] Failed to save settings:'));
    });
  });

  group('BDK-R11-02: hosting/bdo session TTL expiry', () {
    final html =
        File('${repoRoot.path}/hosting/bdo/index.html').readAsStringSync();

    test('persists expiresAt and clears expired or legacy unbounded sessions', () {
      expect(html, contains('const SESSION_TTL_MS = 12 * 60 * 60 * 1000;'));
      expect(html, contains('expiresAt: now + SESSION_TTL_MS'));
      expect(html, contains('if (!Number.isFinite(expiresAt) || Date.now() >= expiresAt)'));
      expect(html, contains('clearSession();'));
    });

    test('re-checks session validity inside launchModule before navigating', () {
      expect(html, contains('const activeSession = loadSession() || null;'));
      expect(html, contains('세션이 만료되었습니다. 다시 로그인하거나 학급을 선택해 주세요.'));
      expect(html, contains('render();'));
    });
  });
}
