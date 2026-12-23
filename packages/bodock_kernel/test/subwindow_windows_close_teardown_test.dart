import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression tests for the Windows WebView2 close crash
/// (0xC0000005 -> 0xC000041D in flutter_windows.dll) on both sub-windows and
/// the Main Home window when parked WebView2 instances exist (PR #180 / #221 / B-4).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String readRepoFile(String relativePath) {
    final cwd = Directory.current.path;
    final repoRoot = cwd.endsWith('packages/bodock_kernel')
        ? Directory.current.parent.parent.path
        : cwd;
    return File('$repoRoot/$relativePath').readAsStringSync();
  }

  test('flutter_window.cpp intercepts WM_CLOSE and WM_QUERYENDSESSION for sub-windows and WebView2 processes', () {
    final cpp = readRepoFile('apps/bodock_class/windows/runner/flutter_window.cpp');

    expect(cpp, contains('g_native_webview_created'));
    expect(cpp, contains('call.method_name() == "markNativeWebViewUsed"'));

    final wmCloseIdx = cpp.indexOf(
      'if ((message == WM_CLOSE || message == WM_QUERYENDSESSION) &&',
    );
    final handleTopLevelIdx =
        cpp.indexOf('flutter_controller_->HandleTopLevelWindowProc(');
    expect(wmCloseIdx, greaterThanOrEqualTo(0));
    expect(handleTopLevelIdx, greaterThan(wmCloseIdx));

    final wmCloseBlock = cpp.substring(wmCloseIdx, handleTopLevelIdx);
    expect(wmCloseBlock, contains('is_sub_window_ || g_native_webview_created.load()'));
    expect(wmCloseBlock, contains('::ShowWindow(hwnd, SW_HIDE);'));
    expect(wmCloseBlock, contains('flutter_controller_.release();'));
    expect(wmCloseBlock, contains('::TerminateProcess(::GetCurrentProcess(), 0);'));
  });

  test('flutter_window.cpp OnDestroy releases controller and terminates for sub-windows or WebView2 processes', () {
    final cpp = readRepoFile('apps/bodock_class/windows/runner/flutter_window.cpp');

    final onDestroyIdx = cpp.indexOf('void FlutterWindow::OnDestroy()');
    expect(onDestroyIdx, greaterThanOrEqualTo(0));
    final onDestroyBlock = cpp.substring(onDestroyIdx, onDestroyIdx + 950);
    expect(onDestroyBlock, contains('is_sub_window_ || g_native_webview_created.load()'));
    expect(onDestroyBlock, contains('flutter_controller_.release();'));
    expect(onDestroyBlock, contains('::TerminateProcess(::GetCurrentProcess(), 0);'));
    expect(onDestroyBlock, contains('flutter_controller_ = nullptr;'));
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

  test('bodock_native_webview.dart never invokes native WebView2 dispose() and marks usage', () {
    final dart = readRepoFile(
      'packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart',
    );
    final codeLines = dart
        .split('\n')
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');
    expect(
      RegExp(r'\b(wc|parked\.controller|_windowsController|slot\.controller)[?!]?\.dispose\(')
          .hasMatch(codeLines),
      isFalse,
    );
    expect(codeLines, contains('markNativeWebViewUsedOnce()'));
  });

  test('markNativeWebViewUsedOnce invokes com.bodock/window_overlay channel exactly once', () async {
    const channel = MethodChannel('com.bodock/window_overlay');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      BodockNativeWebViewController.resetNativeWebViewUsedFlagForTest();
    });

    BodockNativeWebViewController.resetNativeWebViewUsedFlagForTest();
    await BodockNativeWebViewController.markNativeWebViewUsedOnce();
    await BodockNativeWebViewController.markNativeWebViewUsedOnce();
    await BodockNativeWebViewController.markNativeWebViewUsedOnce();

    expect(calls, ['markNativeWebViewUsed']);
  });
}
