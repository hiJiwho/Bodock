import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bodock-login/sso.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();

  group('BDK-R12-02: bodock_native_webview.dart empty catch logging', () {
    final src = File(
      '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart',
    ).readAsStringSync();

    test('logs park, dispose, focus, zoom, reload, and script register errors', () {
      expect(src, contains('[BodockNativeWebView] window_overlay error:'));
      expect(src, contains('[BodockNativeWebView] reload error:'));
      expect(src, contains('[BodockNativeWebView] setZoomFactor error:'));
      expect(src, contains('[BodockNativeWebView] park stop error:'));
      expect(src, contains('[BodockNativeWebView] park loadBlank error:'));
      expect(src, contains('[BodockNativeWebView] park suspend error:'));
      expect(src, contains('[BodockNativeWebView] pendingWindowsDispose wait error:'));
      expect(src, contains('[BodockNativeWebView] focus attempt'));
      expect(src, contains('[BodockNativeWebView] parked setZoomFactor error:'));
      expect(src, contains('[BodockNativeWebView] script register error:'));
      expect(src, contains('[BodockNativeWebView] enqueueWindowsDispose error:'));
      // Verify no Dart `} catch (_) {}` blocks remain (excluding JS inline string).
      final dartOnly = src.replaceAll(
        "'try { if (document.activeElement && document.activeElement.blur) document.activeElement.blur(); } catch (_) {}'",
        '',
      );
      expect(dartOnly, isNot(contains('} catch (_) {}')));
    });
  });

  group('BDK-R12-03: bodock_root_bridge.dart empty catch logging', () {
    final src = File(
      '${repoRoot.path}/packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart',
    ).readAsStringSync();

    test('logs dir stat skip, sigkill timeout cleanup, and osOpenUrl errors', () {
      expect(src, contains('[BodockRootBridge] Skipping unreadable dir entry'));
      expect(src, contains('[BodockRootBridge] Failed to sigkill timed-out process:'));
      expect(src, contains('[BodockRootBridge] osOpenUrl failed:'));
      expect(src, isNot(contains('} catch (_) {}')));
    });
  });
}
