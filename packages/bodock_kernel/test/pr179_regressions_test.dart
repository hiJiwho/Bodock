import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_windows/webview_windows.dart' as ww;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PR #179 [1] Cross-process CloudDock session signal', () {
    late Directory tmpDir;
    late String signalPath;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpDir = await Directory.systemTemp.createTemp('bodock_pr179_signal_');
      signalPath = '${tmpDir.path}${Platform.pathSeparator}cloud_session_signal.json';
      BodockCloudSessionSignal.isEnabledOverride = true;
      BodockCloudSessionSignal.signalFilePathOverride = signalPath;
    });

    tearDown(() async {
      BodockCloudSessionSignal.resetForTest();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('writes non-secret metadata atomically and syncs manager connect/disconnect', () async {
      final homeManager = BodockModuleManager();
      addTearDown(homeManager.dispose);

      expect(homeManager.cloudConnected, isFalse);

      // Simulate another OS process (mod-cloud sub-window) approving OTP/QR.
      final tsConnect = DateTime.now().millisecondsSinceEpoch;
      await BodockCloudSessionSignal.write(
        connected: true,
        senderId: 'other_process_peer',
        cloudId: '42',
        teacherEmail: 'teacher@school.kr',
        teacherName: '김교사',
        ts: tsConnect,
      );

      // Verify zero-persistence / no secret tokens stored on disk.
      final rawText = await File(signalPath).readAsString();
      final decoded = jsonDecode(rawText) as Map<String, dynamic>;
      expect(decoded['connected'], isTrue);
      expect(decoded['cloudId'], '42');
      expect(decoded['teacherEmail'], 'teacher@school.kr');
      expect(decoded.containsKey('accessToken'), isFalse);
      expect(decoded.containsKey('refreshToken'), isFalse);

      // Home manager polls and reflects connected state immediately.
      await homeManager.pollCloudSessionSignalNowForTest();
      expect(homeManager.cloudConnected, isTrue);
      expect(homeManager.cloudId, '42');
      expect(homeManager.cloudTeacherEmail, 'teacher@school.kr');
      expect(homeManager.cloudQrStatusText, 'Google Drive 연결됨');

      // Simulate disconnect from the other process.
      await BodockCloudSessionSignal.write(
        connected: false,
        senderId: 'other_process_peer',
        ts: tsConnect + 1000,
      );
      await homeManager.pollCloudSessionSignalNowForTest();
      expect(homeManager.cloudConnected, isFalse);
      expect(homeManager.cloudId, isNull);
    });

    test('serializes rapid concurrent writes in order and leaves no orphan .tmp files', () async {
      final firstStarted = Completer<void>();
      final allowFirstRename = Completer<void>();
      var renameCalls = 0;

      BodockCloudSessionSignal.renameOverride = (tmp, dst) async {
        renameCalls++;
        if (renameCalls == 1) {
          firstStarted.complete();
          await allowFirstRename.future;
        }
        await File(tmp).rename(dst);
      };

      final tsBase = DateTime.now().millisecondsSinceEpoch;
      final w1 = BodockCloudSessionSignal.write(
        connected: true,
        senderId: 'peer_a',
        cloudId: '99',
        ts: tsBase,
      );
      final w2 = BodockCloudSessionSignal.write(
        connected: false,
        senderId: 'peer_a',
        ts: tsBase + 10,
      );

      await firstStarted.future;
      allowFirstRename.complete();
      await Future.wait([w1, w2]);

      final decoded = await BodockCloudSessionSignal.read();
      expect(decoded, isNotNull);
      expect(decoded!['connected'], isFalse);
      expect(decoded['ts'], tsBase + 10);

      final leftovers = tmpDir
          .listSync()
          .where((e) => e.path.contains('.tmp.'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('retries rename on lock, falls back to copy, and cleans up .tmp even if copy fails', () async {
      var renameAttempts = 0;
      var copyAttempts = 0;
      BodockCloudSessionSignal.renameOverride = (tmp, dst) async {
        renameAttempts++;
        throw const FileSystemException('simulated sharing violation');
      };
      BodockCloudSessionSignal.copyOverride = (tmp, dst) async {
        copyAttempts++;
        throw const FileSystemException('simulated copy lock');
      };

      await BodockCloudSessionSignal.write(
        connected: true,
        senderId: 'peer_b',
        ts: DateTime.now().millisecondsSinceEpoch,
      );

      expect(renameAttempts, 3);
      expect(copyAttempts, 1);
      final leftovers = tmpDir
          .listSync()
          .where((e) => e.path.contains('.tmp.'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });

  group('PR #179 [2] TBP close guard & diagnostic file log', () {
    late Directory tmpDir;
    late String logPath;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('bodock_pr179_diag_');
      logPath = '${tmpDir.path}${Platform.pathSeparator}tbp_close_diag.log';
      BodockTbpCloseDiag.logFilePathOverride = logPath;
      BodockModalOverlayRegistry.instance.resetForTest();
    });

    tearDown(() async {
      BodockModalOverlayRegistry.clockNow = DateTime.now;
      BodockModalOverlayRegistry.instance.resetForTest();
      BodockNativeWebViewController.resetWindowsPoolForTest();
      BodockTbpCloseDiag.resetForTest();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('markTbpClosed records tbpClosedAt epoch and blocks Escape for 2s', () {
      var now = DateTime(2026, 12, 23, 15, 0, 0);
      BodockModalOverlayRegistry.clockNow = () => now;
      final reg = BodockModalOverlayRegistry.instance;

      expect(reg.tbpClosedAtEpochMs, isNull);
      expect(reg.isWithinTbpCloseGuard(), isFalse);
      expect(reg.isEscapeBlocked, isFalse);

      reg.markTbpClosed();
      expect(reg.tbpClosedAtEpochMs, now.millisecondsSinceEpoch);
      expect(reg.isWithinTbpCloseGuard(), isTrue);
      expect(reg.isEscapeBlocked, isTrue);

      // Still blocked at +1900ms
      now = now.add(const Duration(milliseconds: 1900));
      expect(reg.isWithinTbpCloseGuard(), isTrue);
      expect(reg.isEscapeBlocked, isTrue);

      // Guard expires at +2100ms
      now = now.add(const Duration(milliseconds: 200));
      expect(reg.isWithinTbpCloseGuard(), isFalse);
      expect(reg.isEscapeBlocked, isFalse);
    });

    test('BodockTbpCloseDiag appends timestamp, pid, event, and details to log file', () async {
      BodockTbpCloseDiag.log(
        'SubWindow._handleEscapeClose',
        'ignored=true blocked=true reason=escape',
      );
      final content = await File(logPath).readAsString();
      expect(content, contains('pid=$pid'));
      expect(content, contains('SubWindow._handleEscapeClose'));
      expect(content, contains('ignored=true blocked=true reason=escape'));
    });

    testWidgets('SubWindow logs blocked Escape to tbp_close_diag.log while TBP close guard is active', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      var closeCount = 0;
      await tester.pumpWidget(
        BodockModuleSubWindowApp(
          args: const BodockSubWindowArgs(moduleId: 'mod-cloud', bare: true),
          manager: manager,
          onCloseOverride: () => closeCount++,
        ),
      );
      await tester.pump();

      BodockModalOverlayRegistry.instance.markTbpClosed();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(closeCount, 0);
      final content = File(logPath).readAsStringSync();
      expect(content, contains('SubWindow.onKeyEvent.blocked'));
      expect(content, contains('tbpGuard=true'));
    });

    test('Windows detach parks WebView (stop -> about:blank -> suspend) without native dispose', () async {
      final ops = <String>[];
      BodockNativeWebViewController.windowsParkOpOverride = (op, wc) async {
        ops.add(op);
      };

      final controller = BodockNativeWebViewController();
      addTearDown(controller.dispose);
      final fakeWinWc = ww.WebviewController();
      controller.attachWindowsForTest(fakeWinWc);

      expect(BodockNativeWebViewController.parkedWindowsCountForTest, 0);
      await controller.detachWindowsForBackgroundDispose();
      await BodockNativeWebViewController.awaitPendingWindowsDispose();

      expect(ops, <String>['stop', 'loadBlank', 'suspend']);
      expect(BodockNativeWebViewController.parkedWindowsCountForTest, 1);

      final content = await File(logPath).readAsString();
      expect(content, contains('NativeWebView.detachWindowsForBackgroundDispose'));
      expect(content, contains('NativeWebView.park.start'));
      expect(content, contains('NativeWebView.park.done'));
    });

    test('Windows pool evicts >2nd controller from tracking map without native dispose and cleans up on release', () async {
      final ops = <String>[];
      BodockNativeWebViewController.windowsParkOpOverride = (op, wc) async {
        ops.add(op);
      };

      final c1 = BodockNativeWebViewController();
      final c2 = BodockNativeWebViewController();
      final c3 = BodockNativeWebViewController();
      addTearDown(() {
        c1.dispose();
        c2.dispose();
        c3.dispose();
      });

      final w1 = ww.WebviewController();
      final w2 = ww.WebviewController();
      final w3 = ww.WebviewController();
      c1.attachWindowsForTest(w1);
      c2.attachWindowsForTest(w2);
      c3.attachWindowsForTest(w3);

      expect(BodockNativeWebViewController.trackedWindowsSlotCountForTest, 3);

      await c1.detachWindowsForBackgroundDispose();
      await c2.detachWindowsForBackgroundDispose();
      await c3.detachWindowsForBackgroundDispose();
      await BodockNativeWebViewController.awaitPendingWindowsDispose();

      // Pool caps at 2, and the 3rd overflow slot is removed from tracking map.
      expect(BodockNativeWebViewController.parkedWindowsCountForTest, 2);
      expect(BodockNativeWebViewController.trackedWindowsSlotCountForTest, 2);
      expect(ops.where((o) => o == 'dispose'), isEmpty);

      // Simulating dead-on-resume cleanup removes slot and cancels webMessage sub.
      final took = BodockNativeWebViewController
          .takeParkedWindowsControllerForTest(const <String>[]);
      expect(took, isNotNull);
      final subDisposed =
          BodockNativeWebViewController.releaseUnparkedWindowsSlotForTest(took!);
      expect(subDisposed, isTrue);
      expect(BodockNativeWebViewController.parkedWindowsCountForTest, 1);
      expect(BodockNativeWebViewController.trackedWindowsSlotCountForTest, 1);
    });

    test('Windows pool partitions parked slots by initialDocumentScripts signature (TBP vs home widget)', () async {
      BodockNativeWebViewController.windowsParkOpOverride = (op, wc) async {};

      const tbpScripts = <String>['/* tbp-esc */', '/* tbp-dhash */'];
      const homeScripts = <String>['/* home-ipc */'];

      final tbpCtrl = BodockNativeWebViewController();
      final homeCtrl = BodockNativeWebViewController();
      addTearDown(() {
        tbpCtrl.dispose();
        homeCtrl.dispose();
      });

      final tbpWc = ww.WebviewController();
      final homeWc = ww.WebviewController();
      tbpCtrl.attachWindowsForTest(tbpWc, initialDocumentScripts: tbpScripts);
      homeCtrl.attachWindowsForTest(homeWc, initialDocumentScripts: homeScripts);

      await tbpCtrl.detachWindowsForBackgroundDispose();
      await homeCtrl.detachWindowsForBackgroundDispose();
      await BodockNativeWebViewController.awaitPendingWindowsDispose();

      expect(BodockNativeWebViewController.parkedWindowsCountForTest, 2);
      expect(
        BodockNativeWebViewController.parkedWindowsCountForScriptsForTest(tbpScripts),
        1,
      );
      expect(
        BodockNativeWebViewController.parkedWindowsCountForScriptsForTest(homeScripts),
        1,
      );

      // Unrelated script signature never receives TBP or home widget slot.
      expect(
        BodockNativeWebViewController.takeParkedWindowsControllerForTest(
          const <String>['/* other */'],
        ),
        isNull,
      );

      // Home widget gets only homeWc, never tbpWc.
      expect(
        BodockNativeWebViewController.takeParkedWindowsControllerForTest(homeScripts),
        same(homeWc),
      );

      // TBP signature is order-insensitive and returns tbpWc.
      expect(
        BodockNativeWebViewController.takeParkedWindowsControllerForTest(
          const <String>[' /* tbp-dhash */ ', '/* tbp-esc */'],
        ),
        same(tbpWc),
      );
      expect(BodockNativeWebViewController.parkedWindowsCountForTest, 0);
    });
  });
}
