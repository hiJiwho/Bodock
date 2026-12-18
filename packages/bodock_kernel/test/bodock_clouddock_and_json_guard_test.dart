import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Raw JSON display guard helpers', () {
    test('bodockLooksLikeRawJson detects raw JSON payloads and embedded IPC envelopes', () {
      const rtdbLeak =
          '{"ok":true,"data":{"ok":true,"service":"sys-rtdb","method":"getState"}}';
      expect(bodockLooksLikeRawJson(rtdbLeak), isTrue);
      expect(bodockLooksLikeRawJson('  $rtdbLeak  '), isTrue);
      expect(bodockLooksLikeRawJson('{"error":"unauthorized"}'), isTrue);
      expect(bodockLooksLikeRawJson('{"data":{"items":[]}}'), isTrue);
      expect(bodockLooksLikeRawJson('{"foo":"bar","count":3}'), isTrue);
      expect(bodockLooksLikeRawJson('[{"id":1,"name":"test"}]'), isTrue);
      expect(
        bodockLooksLikeRawJson('Drive 동기화 대기 중: {"ok":false,"error":"401"}'),
        isTrue,
      );
      expect(
        bodockLooksLikeRawJson('{"ok":true,"data":{"truncated":'),
        isTrue,
      );
    });

    test('bodockLooksLikeRawJson allows normal Korean/English UI text', () {
      expect(bodockLooksLikeRawJson(null), isFalse);
      expect(bodockLooksLikeRawJson(''), isFalse);
      expect(bodockLooksLikeRawJson('   '), isFalse);
      expect(bodockLooksLikeRawJson('연동이 완료되었습니다.'), isFalse);
      expect(bodockLooksLikeRawJson('쇠고기미역국 (5.6.16)'), isFalse);
      expect(bodockLooksLikeRawJson('[공지] 내일 체육복 지참'), isFalse);
      expect(
        bodockLooksLikeRawJson('Google Drive appDataFolder · 3개 파일 동기화됨'),
        isFalse,
      );
    });

    test('bodockSanitizeDisplayText replaces raw JSON with clean Korean guidance', () {
      const rtdbLeak =
          '{"ok":true,"data":{"ok":true,"service":"sys-rtdb","method":"getState"}}';
      expect(
        bodockSanitizeDisplayText(rtdbLeak),
        kBodockDefaultSanitizedFallback,
      );
      expect(
        bodockSanitizeDisplayText(rtdbLeak),
        contains('연동 정보를 불러오지 못했습니다'),
      );
      expect(
        bodockSanitizeDisplayText(null),
        kBodockDefaultSanitizedFallback,
      );
      expect(
        bodockSanitizeDisplayText('   ', fallback: '기본 안내'),
        '기본 안내',
      );
      expect(
        bodockSanitizeDisplayText('정상 상태 메시지'),
        '정상 상태 메시지',
      );
    });

    test('BodockModuleIds canonicalizes CloudDock and FilesDock aliases', () {
      expect(BodockModuleIds.canonicalize('clouddock'), 'cloud');
      expect(BodockModuleIds.canonicalize('mod-clouddock'), 'cloud');
      expect(BodockModuleIds.canonicalize('drive-manager'), 'cloud');
      expect(BodockModuleIds.canonicalize('mod-drive-manager'), 'cloud');
      expect(BodockModuleIds.canonicalize('filesdock'), 'files');
      expect(BodockModuleIds.canonicalize('mod-filesdock'), 'files');
    });
  });

  group('CloudDock native routing & raw JSON guard (Web & Windows with EVC runtime)', () {
    late Directory tmpDir;
    late BodockEvcRuntime evcRuntime;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('bodock_clouddock_test_');
      final store = BodockAbSlotStore(tmpDir);
      await store.init();
      evcRuntime = BodockEvcRuntime(
        abStore: store,
        bridge: BodockRootBridge(),
      );
    });

    tearDown(() async {
      await evcRuntime.bridge.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    for (final moduleId in const <String>[
      'cloud',
      'files',
      'drive-manager',
      'filesdock',
      'mod-cloud',
      'mod-filesdock',
    ]) {
      testWidgets(
        'routes "$moduleId" natively via BodockModuleView even when evcRuntime is active and renders _buildCloudBody()',
        (tester) async {
          final manager = BodockModuleManager();
          addTearDown(manager.dispose);

          final manifest = BodockModuleManifest(
            id: moduleId,
            name: 'CloudDock',
            version: '1.0.0',
            layer: BodockLayer.firstmod,
            entry: 'main.dart',
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 960,
                  height: 700,
                  child: BodockModuleView(
                    manager: manager,
                    module: manifest,
                    evcRuntime: evcRuntime,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.text('Google Drive (appDataFolder) 연결 상태'),
            findsOneWidget,
          );
          expect(
            find.text('내 드라이브 · appDataFolder 파일'),
            findsOneWidget,
          );
          expect(find.text('Google 계정 로그인'), findsOneWidget);
          expect(find.textContaining('.BDM 패키지가 설치되어 있지 않습니다'), findsNothing);
          expect(find.textContaining('모듈이 설치되지 않았습니다'), findsNothing);
          expect(find.textContaining('{"ok":'), findsNothing);
        },
      );
    }

    testWidgets(
      'CloudDock catches raw JSON IPC failure, shows Korean guidance + retry button, and recovers on retry',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        await manager.saveOobeProfile(
          role: 'teacher',
          schoolId: 'test-school',
          schoolName: '테스트고등학교',
          teacherEmail: 'teacher@school.kr',
          teacherDriveToken: 'mock-token',
        );

        var attempts = 0;
        manager.syscalls.registerService('sys-drive', (method, params) async {
          attempts++;
          if (attempts == 1) {
            return '{"ok":true,"data":{"ok":true,"service":"sys-rtdb","method":"getState"}}';
          }
          return <String, dynamic>{
            'ok': true,
            'files': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': '수업자료.pdf',
                'mimeType': 'application/pdf',
              },
            ],
          };
        });

        const manifest = BodockModuleManifest(
          id: 'cloud',
          name: 'CloudDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 960,
                height: 700,
                child: BodockModuleView(
                  manager: manager,
                  module: manifest,
                  evcRuntime: evcRuntime,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(attempts, 1);
        expect(find.textContaining('{"ok":'), findsNothing);
        expect(find.textContaining('sys-rtdb'), findsNothing);
        expect(
          find.byKey(const Key('bodock_sanitized_info_fallback')),
          findsOneWidget,
        );
        expect(
          find.text(kBodockDefaultSanitizedFallback),
          findsOneWidget,
        );
        expect(find.text('다시 시도'), findsOneWidget);

        // Tap retry button -> IPC succeeds and displays synced file
        await tester.tap(find.byKey(const Key('bodock_sanitized_retry_button')));
        await tester.pumpAndSettle();

        expect(attempts, 2);
        expect(
          find.byKey(const Key('bodock_sanitized_info_fallback')),
          findsNothing,
        );
        expect(find.text('수업자료.pdf'), findsOneWidget);
        expect(find.textContaining('{"ok":'), findsNothing);
      },
    );

    testWidgets(
      'EatDock suppresses raw JSON dish/error payloads and shows sanitized fallback + retry UI',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'bodock_cache_today_meal_v1': jsonEncode(<String, dynamic>{
            'schoolName': '테스트고등학교',
            'error':
                '{"ok":true,"data":{"ok":true,"service":"sys-rtdb","method":"getState"}}',
            'dishes': <String>[
              '{"ok":true,"data":{"ok":true,"service":"sys-rtdb","method":"getState"}}',
            ],
          }),
        });
        final manager = BodockModuleManager()..attachEvcRuntime(evcRuntime);
        addTearDown(manager.dispose);
        await manager.initialize();

        const mealManifest = BodockModuleManifest(
          id: 'mod-meal',
          name: 'EatDock',
          version: '1.0.0',
          layer: BodockLayer.firstmod,
          entry: 'main.dart',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 960,
                height: 700,
                child: BodockModuleView(
                  manager: manager,
                  module: mealManifest,
                  evcRuntime: evcRuntime,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('{"ok":'), findsNothing);
        expect(find.textContaining('sys-rtdb'), findsNothing);
        expect(
          find.byKey(const Key('bodock_sanitized_info_fallback')),
          findsOneWidget,
        );
        expect(find.text(kBodockDefaultSanitizedFallback), findsOneWidget);
        expect(find.text('다시 시도'), findsOneWidget);
      },
    );
  });
}
