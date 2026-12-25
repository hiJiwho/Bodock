import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String findRepoRoot() {
    var dir = Directory.current;
    for (var i = 0; i < 6; i++) {
      if (File('${dir.path}/database.rules.json').existsSync()) {
        return dir.path;
      }
      dir = dir.parent;
    }
    return Directory.current.path;
  }

  group('Track Q-1: Win32 taskbar return input recovery contract', () {
    test('flutter_window.cpp recovers input on WM_ACTIVATEAPP/WM_ACTIVATE/WM_SETFOCUS and cancels mode on deactivation', () {
      final root = findRepoRoot();
      final cpp = File('$root/apps/bodock_class/windows/runner/flutter_window.cpp')
          .readAsStringSync();

      expect(cpp, contains('void EnsureWindowInputReady('));
      expect(cpp, contains('message == WM_ACTIVATEAPP && wparam == TRUE'));
      expect(cpp, contains('message == WM_SETFOCUS'));
      expect(cpp, contains('WM_CANCELMODE'));
      // Synchronous SetFocus inside WM_MOUSEACTIVATE / WM_POINTERACTIVATE was removed.
      final mouseActivateIdx = cpp.indexOf('case WM_MOUSEACTIVATE:');
      final pointerActivateIdx = cpp.indexOf('case WM_POINTERACTIVATE:');
      expect(mouseActivateIdx, greaterThan(0));
      expect(pointerActivateIdx, greaterThan(mouseActivateIdx));
      final mouseBlock = cpp.substring(mouseActivateIdx, pointerActivateIdx);
      expect(mouseBlock, isNot(contains('::SetFocus(')));
    });

    test('bodock_class_shell.dart invokes restoreHomeFocus on Windows resume', () {
      final root = findRepoRoot();
      final shell = File('$root/apps/bodock_class/lib/screens/bodock_class_shell.dart')
          .readAsStringSync();
      expect(shell, contains('BodockNativeWindowLauncher.restoreHomeFocus()'));
    });
  });

  group('Track Q-2: TBP viewer buttons, page jump input, and close button', () {
    test('dHash engine navigation script excludes TOC/sidebar controls and prioritizes viewer API', () {
      final root = findRepoRoot();
      final eng = File('$root/packages/bodock_kernel/lib/src/ui/bodock_tbp_dhash_engine.dart')
          .readAsStringSync();
      expect(eng, contains('TOC_EXCLUDE_SEL'));
      expect(eng, contains('isInsideTocOrSidebar'));
      final apiIdx = eng.indexOf('tryViewerApi(searchDocs[i].defaultView || window);');
      final exactIdx = eng.indexOf("tryClickBtn(searchDocs[i], '\$exactSel');");
      expect(apiIdx, greaterThan(0));
      expect(exactIdx, greaterThan(apiIdx));
    });

    testWidgets('TBP viewer page input + GO jumps pages and close button closes immediately', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => BodockTbpViewerDialog(
                      title: '국어 2-1',
                      url: 'https://example.com/kor2-1',
                      onOpenExternal: () async {},
                    ),
                  );
                },
                child: const Text('Open TBP'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open TBP'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_tbp_page_label')), findsOneWidget);
      expect(find.text('1 쪽'), findsOneWidget);

      // Type 71 into page jump input and tap GO
      final pageInput = find.byKey(const Key('bodock_tbp_page_input'));
      expect(pageInput, findsOneWidget);
      await tester.enterText(pageInput, '71');
      await tester.pump();
      await tester.tap(find.byKey(const Key('bodock_tbp_page_go_button')));
      await tester.pumpAndSettle();
      expect(find.text('71 쪽'), findsOneWidget);

      // Tap 다음 쪽 -> advances to 72
      await tester.tap(find.byKey(const Key('bodock_tbp_next_page_button')));
      await tester.pumpAndSettle();
      expect(find.text('72 쪽'), findsOneWidget);

      // Tap 닫기 -> closes on single tap
      await tester.tap(find.byKey(const Key('bodock_tbp_close_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bodock_tbp_close_button')), findsNothing);
    });
  });

  group('Track Q-3: MemoDock home widget native fallback & alias mapping', () {
    test('BodockModuleIds canonicalizes memodock and mod-memo to memo', () {
      expect(BodockModuleIds.canonicalize('memodock'), 'memo');
      expect(BodockModuleIds.canonicalize('mod-memo'), 'memo');
      expect(BodockModuleIds.canonicalize('memo'), 'memo');
    });

    testWidgets('BodockModuleView(isWidgetMode: true) for memo renders native MemoDock home widget without buildWidget error', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final manager = BodockModuleManager();
      await manager.syscalls.kvSet('mod-memo', 'notes_v1', <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'n1',
          'title': '수업 준비물',
          'body': '색연필과 자 챙기기',
          'pinned': true,
          'colorKey': 'amber',
          'updatedAt': '2026-12-21T10:00:00Z',
        },
      ]);

      final memoModule = BodockModuleManifest.fromJson(<String, dynamic>{
        'id': 'memo',
        'name': 'MemoDock · 교실 대형 알림 메모보드',
        'version': '2.0.0',
        'tier': 'first',
        'format': 'flutter.BDM',
        'hasUi': true,
        'hasWidget': true,
        'entryLibrary': 'package:memo/main.dart',
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 220,
              child: BodockModuleView(
                manager: manager,
                module: memoModule,
                isWidgetMode: true,
                hideHeader: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_memo_home_widget')), findsOneWidget);
      expect(find.textContaining('수업 준비물'), findsOneWidget);
      expect(find.textContaining('No exported function'), findsNothing);
      expect(find.textContaining('실행 오류'), findsNothing);
    });
  });

  group('Track Q-4 & Q-5: RTDB rules byClass + login domain fallback', () {
    test('database.rules.json includes minimal-privilege byClass rule under message_responses', () {
      final root = findRepoRoot();
      final decoded = jsonDecode(
        File('$root/database.rules.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final rules = decoded['rules'] as Map<String, dynamic>;
      final msgResp = rules['message_responses'] as Map<String, dynamic>;
      final respKey = msgResp[r'$resp_key'] as Map<String, dynamic>;
      final byClass = respKey['byClass'] as Map<String, dynamic>;
      final classKey = byClass[r'$class_key'] as Map<String, dynamic>;

      expect(classKey['.read'], equals('auth != null'));
      expect(classKey['.write'], equals('auth != null'));
      expect(classKey['.validate'].toString(), contains('respondedAt'));
      expect(classKey['.validate'].toString(), contains('classLabel'));
    });

    test('hosting/bodock-login/index.html provides domain fallback preserving query params and hides popup fallback on auth/unauthorized-domain', () {
      final root = findRepoRoot();
      final html = File('$root/hosting/bodock-login/index.html').readAsStringSync();

      expect(html, contains("const CANONICAL_LOGIN_ORIGIN = 'https://login.bodock.753210.xyz'"));
      expect(html, contains('UNAUTHORIZED_REDIRECT_HOSTS'));
      expect(html, contains('buildCanonicalLoginUrl'));
      expect(html, contains('domainFallbackBox'));
      expect(html, contains("nextParams.set('fb_redirect', '1')"));
      expect(html, contains("code === 'auth/unauthorized-domain'"));
      expect(html, isNot(contains('signInWithRedirect(')));
      expect(BodockDomains.loginPortalFallbackUrl, 'https://login.bodock.753210.xyz');
    });
  });
}
