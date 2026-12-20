import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Windows Win32 runner first-click & singleton focus contract', () {
    late String flutterWindowCpp;
    late String flutterWindowH;
    late String win32WindowCpp;
    late String runnerCmake;

    setUpAll(() {
      flutterWindowCpp =
          File('windows/runner/flutter_window.cpp').readAsStringSync();
      flutterWindowH =
          File('windows/runner/flutter_window.h').readAsStringSync();
      win32WindowCpp =
          File('windows/runner/win32_window.cpp').readAsStringSync();
      runnerCmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
    });

    test('links comctl32.lib and subclasses child FLUTTERVIEW HWND safely', () {
      expect(runnerCmake, contains('comctl32.lib'));
      expect(flutterWindowCpp, contains('#include <commctrl.h>'));
      expect(flutterWindowH, contains('FlutterViewSubclassProc'));
      expect(flutterWindowH, contains('subclassed_child_hwnd_'));
      expect(flutterWindowCpp, contains('SetWindowSubclass('));
      expect(flutterWindowCpp, contains('DefSubclassProc('));
      expect(flutterWindowCpp, contains('RemoveWindowSubclass('));
    });

    test('never returns MA_ACTIVATEANDEAT or MA_NOACTIVATEANDEAT on activation',
        () {
      // Subclass and top-level handler must normalize any *ANDEAT result to
      // MA_ACTIVATE so inactive-window first clicks pass straight to Flutter.
      expect(flutterWindowCpp, contains('case WM_MOUSEACTIVATE:'));
      expect(flutterWindowCpp, contains('case WM_POINTERACTIVATE:'));
      expect(flutterWindowCpp, contains('return MA_ACTIVATE;'));
      expect(
        RegExp(r'return\s+MA_ACTIVATEANDEAT').hasMatch(flutterWindowCpp),
        isFalse,
      );
      expect(
        RegExp(r'return\s+MA_NOACTIVATEANDEAT').hasMatch(flutterWindowCpp),
        isFalse,
      );
    });

    test('delegates WM_ACTIVATE to DefWindowProc instead of returning 0 early',
        () {
      // Win32Window::MessageHandler must invoke DefWindowProc on WM_ACTIVATE
      // before setting focus to child_content_, and FlutterWindow must fall
      // through via break rather than short-circuiting with return 0.
      expect(
        win32WindowCpp,
        contains(
          'LRESULT result = DefWindowProc(window_handle_, message, wparam, lparam);',
        ),
      );
      final activateIdx = flutterWindowCpp.indexOf('case WM_ACTIVATE:');
      expect(activateIdx, greaterThan(-1));
      final sizeIdx = flutterWindowCpp.indexOf('case WM_SIZE:', activateIdx);
      final activateBlock = flutterWindowCpp.substring(activateIdx, sizeIdx);
      expect(activateBlock, contains('break;'));
      expect(activateBlock, isNot(contains('return 0;')));
    });

    test('exposes focusProcessWindow Win32 handler for module singleton focus',
        () {
      expect(flutterWindowCpp, contains('FocusProcessWindowWin32'));
      expect(flutterWindowCpp, contains('call.method_name() == "focusProcessWindow"'));
      expect(flutterWindowCpp, contains('AllowSetForegroundWindow'));
      expect(flutterWindowCpp, contains('SetForegroundWindow(target)'));
    });

    test(
      'guards restoreHomeFocus against stealing foreground from external apps and releases capture on deactivation',
      () {
        expect(flutterWindowCpp, contains('IsSafeToRestoreHomeForeground('));
        expect(flutterWindowCpp, contains('if (IsSafeToRestoreHomeForeground(hwnd))'));
        expect(flutterWindowCpp, contains('WM_ACTIVATEAPP'));
        expect(flutterWindowCpp, contains('case WM_KILLFOCUS:'));
        // Borderless module sub-windows must include WS_MINIMIZEBOX | WS_SYSMENU
        // so Windows taskbar thumbnail switching and z-order handoff work cleanly.
        expect(win32WindowCpp, contains('WS_MINIMIZEBOX | WS_SYSMENU'));
        // Pre-activation cleanup must run before HandleTopLevelWindowProc.
        final preIdx = flutterWindowCpp.indexOf(
          'Pre-handle activation/deactivation capture & enablement',
        );
        final topLevelIdx = flutterWindowCpp.indexOf(
          'flutter_controller_->HandleTopLevelWindowProc',
        );
        expect(preIdx, greaterThan(-1));
        expect(topLevelIdx, greaterThan(preIdx));
      },
    );
  });
}
