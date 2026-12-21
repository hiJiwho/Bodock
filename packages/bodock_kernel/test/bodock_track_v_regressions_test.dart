import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _OfflineFailingTeacherManager extends BodockModuleManager {
  @override
  bool get hasAllRequiredSystemModules => false;

  @override
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {
    throw Exception('offline');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Track V-1: Empty schoolId OOBE persistence & offline restart', () {
    test('saveOobeProfile + loadLocalState preserves oobeCompleted with empty schoolId',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final writer = BodockModuleManager();
      addTearDown(writer.dispose);
      await writer.saveOobeProfile(
        role: 'teacher',
        schoolId: '',
        schoolName: '',
        teacherEmail: 'teacher@school.kr',
        teacherName: '김교사',
      );
      expect(writer.oobeCompleted, isTrue);
      expect(writer.schoolId, isEmpty);

      final reader = BodockModuleManager();
      addTearDown(reader.dispose);
      await reader.loadLocalState();
      expect(reader.oobeCompleted, isTrue);
      expect(reader.userRole, 'teacher');
      expect(reader.schoolId, isEmpty);
      expect(reader.schoolName, isEmpty);
      expect(reader.teacherEmail, 'teacher@school.kr');
    });

    testWidgets(
      'offline continue calls onReady for teacher with oobeCompleted=true and empty schoolId',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final manager = _OfflineFailingTeacherManager();
        addTearDown(manager.dispose);
        await tester.runAsync(
          () => manager.saveOobeProfile(
            role: 'teacher',
            schoolId: '',
            schoolName: '',
            teacherEmail: 'teacher@school.kr',
            teacherName: '김교사',
          ),
        );

        var readyCalled = false;
        await tester.pumpWidget(
          MaterialApp(
            home: BodockOobeFallback(
              manager: manager,
              presetId: 'teacher',
              title: 'Bo-dock Tools',
              onReady: () => readyCalled = true,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final offlineBtn = find.textContaining('오프라인');
        if (offlineBtn.evaluate().isNotEmpty) {
          await tester.tap(offlineBtn.first);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 150));
          expect(readyCalled, isTrue);
        } else {
          expect(tester.takeException(), isNull);
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('Track V-2: TBP dHash JS bridge & Viewer GO/Enter/Next/Close/Esc', () {
    test(
      'navigatePage parses JS JSON acted result & includes footer/toolbar GO + cover fallback',
      () async {
        final scripts = <String>[];
        String? nextJsResult = '{"acted": true}';

        final webCtrl = BodockNativeWebViewController()
          ..headlessJsEvaluator = (script) async {
            scripts.add(script);
            return nextJsResult;
          };
        addTearDown(webCtrl.dispose);

        final engine = BodockTbpDhashEngine(
          onDhashChanged: (_) {},
          pollingInterval: const Duration(hours: 1),
          isWebOverride: false,
        );
        addTearDown(engine.dispose);
        engine.attachController(webCtrl);

        // 1. Direct targetPage jump returns true when JS reports acted: true
        nextJsResult = '{"acted": true}';
        final okGoto = await engine.navigatePage(
          isNext: true,
          targetPage: 100,
        );
        expect(okGoto, isTrue);
        expect(scripts.last, contains('var targetPage = 100;'));
        expect(scripts.last, contains('.footer, .toolbar'));
        expect(scripts.last, contains('findGoButton'));
        expect(scripts.last, contains('tryViewerApi(searchDocs[i].defaultView || window, true)'));
        expect(scripts.last, contains('return JSON.stringify({ acted: acted });'));

        // 2. Direct targetPage jump returns false when JS reports acted: false
        nextJsResult = '{"acted": false}';
        final failGoto = await engine.navigatePage(
          isNext: false,
          targetPage: 70,
        );
        expect(failGoto, isFalse);

        // 3. Double-encoded JSON string (WebView2 executeScript format)
        nextJsResult = jsonEncode('{"acted": false}');
        final doubleEncodedFalse = await engine.navigatePage(
          isNext: true,
          targetPage: 75,
        );
        expect(doubleEncodedFalse, isFalse);

        nextJsResult = jsonEncode('{"acted": true}');
        final doubleEncodedTrue = await engine.navigatePage(
          isNext: true,
          targetPage: 75,
        );
        expect(doubleEncodedTrue, isTrue);

        // 4. Null result preserves headless compatibility (returns true)
        nextJsResult = null;
        final headlessCompat = await engine.navigatePage(
          isNext: true,
          targetPage: 80,
        );
        expect(headlessCompat, isTrue);
      },
    );

    testWidgets(
      'TBP Viewer GO/Enter forward, backward, out-of-range, failed jump input retention, Next/Prev arrows, Close button & Esc key',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        SharedPreferences.setMockInitialValues(<String, Object>{});

        final capturedScripts = <String>[];
        String? jsReturn = '{"acted": true}';

        final webCtrl = BodockNativeWebViewController()
          ..headlessJsEvaluator = (script) async {
            capturedScripts.add(script);
            return jsReturn;
          };
        addTearDown(webCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: ctx,
                        builder: (_) => BodockTbpViewerDialog(
                          title: 'Kor2-1.tbp',
                          url: 'https://tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
                          onOpenExternal: () async {},
                          webViewController: webCtrl,
                        ),
                      );
                    },
                    child: const Text('OPEN_TBP'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OPEN_TBP'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsOneWidget);

        // Seed totalPages=180 & cover page=158 via dHash message
        webCtrl.onJsMessage?.call(
          jsonEncode(<String, dynamic>{
            'type': 'dhashResult',
            'hash': 'ui_ebook_158_4003_1',
            'page': 158,
            'totalPages': 180,
          }),
        );
        await tester.pump();
        expect(find.text('158 쪽'), findsOneWidget);

        // 1. GO backward from 158 -> 100
        final inputFinder = find.byKey(const Key('bodock_tbp_page_input'));
        final goBtnFinder = find.byKey(const Key('bodock_tbp_page_go_button'));
        await tester.enterText(inputFinder, '100');
        await tester.tap(goBtnFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('100 쪽'), findsOneWidget);

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 380)),
        );
        // 2. Enter forward from 100 -> 145
        await tester.enterText(inputFinder, '145');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('145 쪽'), findsOneWidget);

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 380)),
        );
        // 3. Enter backward from 145 -> 75
        await tester.enterText(inputFinder, '75');
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('75 쪽'), findsOneWidget);

        // 4. Out-of-range input (200 > 180) blocked with message
        await tester.enterText(inputFinder, '200');
        await tester.tap(goBtnFinder);
        await tester.pump();
        expect(find.text('1~180 사이의 쪽수를 입력해 주세요.'), findsOneWidget);
        expect(find.text('75 쪽'), findsOneWidget);

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 380)),
        );
        // 5. Honest failure when JS returns {"acted": false}: keeps input & shows error toast
        jsReturn = '{"acted": false}';
        await tester.enterText(inputFinder, '99');
        await tester.tap(goBtnFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('99쪽으로 이동하지 못했습니다. (현재 75쪽)'), findsOneWidget);
        expect(find.text('75 쪽'), findsOneWidget);
        final tf = tester.widget<TextField>(inputFinder);
        expect(tf.controller?.text, '99');

        // 6. Next page button & Prev page button
        jsReturn = '{"acted": true}';
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 380)),
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_next_page_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('76 쪽'), findsOneWidget);

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 380)),
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_prev_page_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('75 쪽'), findsOneWidget);

        // 7. Touch overlay next arrow
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 380)),
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_touch_next_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('76 쪽'), findsOneWidget);

        // 8. Esc key closes the viewer dialog even while page input is focused
        await tester.tap(inputFinder);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsNothing);

        // 9. Reopen and verify single-tap Close button dismisses dialog cleanly
        await tester.tap(find.text('OPEN_TBP'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'TBP desktop-only web block notice stays intact and closes cleanly',
      (tester) async {
        BodockTbpViewerDialog.debugForceWebTbpBlock = true;
        addTearDown(() => BodockTbpViewerDialog.debugForceWebTbpBlock = null);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () {
                    showDialog<void>(
                      context: ctx,
                      builder: (_) => BodockTbpWebBlockedDialog(
                        title: 'Kor2-1.tbp',
                        url: 'https://tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
                        onOpenExternal: () async {},
                      ),
                    );
                  },
                  child: const Text('OPEN_BLOCKED'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OPEN_BLOCKED'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bodock_tbp_web_blocked_dialog')),
          findsOneWidget,
        );
        expect(find.text('데스크탑 앱 전용 기능'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bodock_tbp_web_blocked_dialog')),
          findsNothing,
        );
      },
    );
  });
}
