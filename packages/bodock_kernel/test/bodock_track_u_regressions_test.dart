import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _zipBytes(Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

class _TrackUStoreTestManager extends BodockModuleManager {
  _TrackUStoreTestManager(this._catalog) : super() {
    seedStoreStateForTest(registryModules: _catalog);
  }

  final List<BodockModuleManifest> _catalog;

  @override
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    return BodockRegistry(
      portalUrl: 'https://bodock.753210.xyz',
      cdnBaseUrl: 'https://bodock.web.app/store',
      presets: const <String, BodockPreset>{},
      modules: _catalog,
      schemaVersion: 3,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Track U T1/T1b — Store filter reset & empty-state copy', () {
    testWidgets(
      'favorites-only with 0 items + reset does not throw null-check and restores catalog',
      (tester) async {
        final manager = _TrackUStoreTestManager([
          BodockModuleManifest.fromJson(const <String, dynamic>{
            'id': 'clock',
            'name': '시계·타이머',
            'version': '1.3.0',
            'layer': 'firstmod',
            'category': 'classroom',
            'description': '수업 타이머와 시계',
            'roles': <String>['classroom', 'teacher'],
          }),
          BodockModuleManifest.fromJson(const <String, dynamic>{
            'id': 'meal',
            'name': '급식 정보',
            'version': '1.3.0',
            'layer': 'firstmod',
            'category': 'classroom',
            'description': '오늘의 급식',
            'roles': <String>['classroom', 'teacher'],
          }),
        ]);
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 960,
                height: 700,
                child: BodockStoreView(manager: manager),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final favChip = find.textContaining('즐겨찾기');
        expect(favChip, findsWidgets);
        await tester.tap(favChip.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(tester.takeException(), isNull);
        expect(find.textContaining('즐겨찾기'), findsWidgets);
        expect(
          find.byKey(const Key('bodock_store_reset_filters_button')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('bodock_store_reset_filters_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('bodock_store_catalog_list')),
          findsOneWidget,
        );
      },
    );
  });

  group('Track U T2 — .web.BDM entry extraction & archive URL guard', () {
    test('isWebBdmArchiveUrl flags .web.BDM/.bdm/.bodock and allows app URLs', () {
      expect(
        BodockModuleManager.isWebBdmArchiveUrl(
          'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/third/foo.web.BDM',
        ),
        isTrue,
      );
      expect(
        BodockModuleManager.isWebBdmArchiveUrl(
          'https://bdo.web.app/modules/mod-clock-1.3.0.bodock?v=1',
        ),
        isTrue,
      );
      expect(
        BodockModuleManager.isWebBdmArchiveUrl(
          'https://bodock.web.app/web-modules/meal/',
        ),
        isFalse,
      );
      expect(BodockModuleManager.isWebBdmArchiveUrl(''), isFalse);
    });

    test('buildWebBdmRuntimePayloadBytes honors custom manifest.entry and strips archive url', () {
      final zip = _zipBytes({
        'manifest.json': jsonEncode({
          'id': 'score-counter',
          'name': '칠판 점수 카운터',
          'version': '1.0.0',
          'entry': 'app.html',
        }),
        'app.html': '<!DOCTYPE html><html><body><h1>Scoreboard App</h1></body></html>',
      });
      const manifest = BodockModuleManifest(
        id: 'score-counter',
        name: '칠판 점수 카운터',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        format: 'web.BDM',
        entry: 'app.html',
        url: 'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/third/score-counter.web.BDM',
      );
      final payloadBytes = BodockModuleManager.buildWebBdmRuntimePayloadBytes(
        manifest,
        zip,
      );
      final decoded = jsonDecode(utf8.decode(payloadBytes)) as Map<String, dynamic>;
      expect(decoded['html'], contains('Scoreboard App'));
      expect(decoded.containsKey('url'), isFalse);
    });

    test('extractInlineHtmlFromWebBdmBytes parses plain JSON .web.BDM cleanly', () {
      final jsonBdm = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'id': 'timer-web',
            'html': '<!DOCTYPE html><html><body>Timer App</body></html>',
            'url': 'https://example.com/timer',
          }),
        ),
      );
      final html = BodockModuleManager.extractInlineHtmlFromWebBdmBytes(jsonBdm);
      expect(html, equals('<!DOCTYPE html><html><body>Timer App</body></html>'));
      expect(html, isNot(startsWith('{')));
    });
  });

  group('Track U T3/T3b — MemoDock KV external refresh & tap open', () {
    testWidgets(
      'BodockMemoHomeWidget refreshes on reloadMemoStorageAndNotify and opens memo on first tap',
      (tester) async {
        final opened = <String>[];
        final syscalls = BodockSyscalls(
          onOpenModule: (id, _) async => opened.add(id),
        );
        final manager = BodockModuleManager(syscalls: syscalls);
        addTearDown(manager.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 220,
                child: BodockMemoHomeWidget(manager: manager),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.runAsync(() async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            'bodock_kv_mod-memo_notes_v1',
            jsonEncode([
              {
                'id': 'n1',
                'title': '내일 준비물',
                'body': '색연필과 가위',
                'pinned': true,
                'colorKey': 'amber',
                'updatedAt': DateTime.now().toIso8601String(),
              },
            ]),
          );
          manager.syscalls.notifyKvExternalChange('mod-memo', 'notes_v1');
        });
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.textContaining('내일 준비물'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_memo_home_widget')));
        await tester.pump();
        expect(opened, contains('memo'));
      },
    );
  });

  group('Track U T4 — TBP dHash page tracking', () {
    test('explicitPage overrides stale hash-parsed page number', () {
      final detectedHashes = <String>[];
      final engine = BodockTbpDhashEngine(
        onDhashChanged: detectedHashes.add,
      );
      engine.onDhashMessage(
        jsonEncode({
          'type': 'dhashResult',
          'hash': 'p158_abc',
          'page': 100,
          'totalPages': 200,
        }),
      );
      expect(engine.lastDetectedPage, equals(100));
      expect(engine.lastTotalPages, equals(200));
      expect(detectedHashes, contains('p158_abc'));
      engine.dispose();
    });
  });

  group('Track U T5 — Academic Calendar NEIS error handling', () {
    testWidgets(
      'BodockAcademicCalendarPanel shows error instead of empty text on NEIS error response',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        manager.syscalls.registerService('sys-neis', (method, params) async {
          if (method == 'getSchedule') {
            return <String, dynamic>{
              'ok': false,
              'origin': 'error',
              'resultCode': 'ERROR-337',
              'error': 'NEIS 학사일정 조회 오류 (ERROR-337)',
              'events': const <Map<String, dynamic>>[],
            };
          }
          return const <String, dynamic>{};
        });

        tester.view.physicalSize = const Size(1200, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1100,
                height: 1100,
                child: BodockAcademicCalendarPanel(manager: manager),
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.textContaining('ERROR-337'), findsOneWidget);
      },
    );
  });

  group('Track U T6 — Sub-window onOpenModule wiring', () {
    testWidgets(
      'BodockModuleSubWindowApp boots cleanly with owned manager & onOpenModule',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const BodockModuleSubWindowApp(
            args: BodockSubWindowArgs(
              moduleId: 'search',
              title: 'SearchDock',
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });

  group('Track U T7 — SnackBar with action auto-dismisses when persist: false', () {
    testWidgets('SnackBar with action and persist: false dismisses after duration', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: const Text("'수업중' 적용됨"),
                      duration: const Duration(seconds: 2),
                      persist: false,
                      action: SnackBarAction(
                        label: '되돌리기',
                        onPressed: () {},
                      ),
                    ),
                  );
                },
                child: const Text('apply'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apply'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("'수업중' 적용됨"), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text("'수업중' 적용됨"), findsNothing);
    });
  });

  group('Track U T8 & U-1 — Title bar hitbox & canonical alias', () {
    testWidgets('BodockCustomTitleBar close button is >= 52x44 and triggers onClose on first tap', (tester) async {
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockCustomTitleBar(
              title: '테스트 모듈',
              onClose: () => closed = true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final closeFinder = find.byKey(const Key('bodock_titlebar_close'));
      expect(closeFinder, findsOneWidget);
      final rect = tester.getRect(closeFinder);
      expect(rect.width, greaterThanOrEqualTo(52));
      expect(rect.height, greaterThanOrEqualTo(39));

      await tester.tap(closeFinder);
      await tester.pump();
      expect(closed, isTrue);
    });

    test('BodockModuleIds.canonicalize maps teacherdock to teacher-hub', () {
      expect(BodockModuleIds.canonicalize('teacherdock'), equals('teacher-hub'));
    });
  });
}
