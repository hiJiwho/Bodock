import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Regression tests for the Windows CloudDock sub-window close crash
/// (0xC0000005 -> 0xC000041D in flutter_windows.dll) observed on Sp.
///
/// Sub-windows run as isolated OS processes that may hold parked WebView2
/// instances from the PR #180 pool (never calling native `wc.dispose()`).
/// Normal Flutter engine/plugin teardown invokes
/// `~WebviewWindowsPlugin() -> ~WebviewBridge() -> UnregisterTexture`,
/// which faults inside `flutter_windows.dll`.
void main() {
  String readRepoFile(String relativePath) {
    final cwd = Directory.current.path;
    final repoRoot = cwd.endsWith('packages/bodock_kernel')
        ? Directory.current.parent.parent.path
        : cwd;
    return File('$repoRoot/$relativePath').readAsStringSync();
  }

  test('flutter_window.cpp intercepts WM_CLOSE for sub-windows before teardown', () {
    final cpp = readRepoFile('apps/bodock_class/windows/runner/flutter_window.cpp');

    final wmCloseIdx = cpp.indexOf('if (message == WM_CLOSE && is_sub_window_)');
    final handleTopLevelIdx =
        cpp.indexOf('flutter_controller_->HandleTopLevelWindowProc(');
    expect(wmCloseIdx, greaterThanOrEqualTo(0));
    expect(handleTopLevelIdx, greaterThan(wmCloseIdx));

    final wmCloseBlock = cpp.substring(wmCloseIdx, handleTopLevelIdx);
    expect(wmCloseBlock, contains('::ShowWindow(hwnd, SW_HIDE);'));
    expect(wmCloseBlock, contains('::TerminateProcess(::GetCurrentProcess(), 0);'));
    expect(wmCloseBlock, contains('return 0;'));
  });

  test('flutter_window.cpp guards OnDestroy controller teardown for sub-windows only', () {
    final cpp = readRepoFile('apps/bodock_class/windows/runner/flutter_window.cpp');

    final onDestroyIdx = cpp.indexOf('void FlutterWindow::OnDestroy()');
    expect(onDestroyIdx, greaterThanOrEqualTo(0));
    final onDestroyBlock = cpp.substring(onDestroyIdx, onDestroyIdx + 800);
    expect(onDestroyBlock, contains('if (flutter_controller_ && !is_sub_window_)'));
    expect(onDestroyBlock, isNot(contains('if (flutter_controller_) {')));
  });

  test('sub-window _handleClose persists geometry before calling closeNativeWindow', () {
    final dart = readRepoFile(
      'packages/bodock_kernel/lib/src/ui/bodock_module_sub_window_app.dart',
    );
    final handleCloseIdx = dart.indexOf('Future<void> _handleClose(');
    expect(handleCloseIdx, greaterThanOrEqualTo(0));
    final handleCloseBlock = dart.substring(handleCloseIdx, handleCloseIdx + 900);

    final persistIdx = handleCloseBlock.indexOf('await _persistCurrentWindowSize()');
    final closeIdx = handleCloseBlock.indexOf('closeNativeWindow()');
    expect(persistIdx, greaterThanOrEqualTo(0));
    expect(closeIdx, greaterThan(persistIdx));
  });

  test('bodock_native_webview.dart never invokes native WebView2 dispose()', () {
    final dart = readRepoFile(
      'packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart',
    );
    // Filter out comment lines so docstrings mentioning wc.dispose() are ignored.
    final codeLines = dart
        .split('\n')
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');
    expect(
      RegExp(r'\b(wc|parked\.controller|_windowsController|slot\.controller)[?!]?\.dispose\(')
          .hasMatch(codeLines),
      isFalse,
    );
  });
}
