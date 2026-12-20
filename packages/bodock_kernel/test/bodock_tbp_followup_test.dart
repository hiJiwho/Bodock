import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kJihakUrl =
    'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html';
const String _kCanvaUrl = 'https://www.canva.com/design/DAF12345/view';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
    BodockTbpDownloadInterceptor.customViewerOpener = null;
  });

  tearDown(() {
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
    BodockTbpDownloadInterceptor.customViewerOpener = null;
  });

  group('1) BodockTbpStorageService (.tbp folder, .bsttbp Store-0 ZIP, PEN/HOTspot I/O)',
      () {
    test('generate32DigitId, parsePointerShell, sanitizeKey, and getPenFileName',
        () {
      final id1 = BodockTbpStorageService.generate32DigitId();
      final id2 = BodockTbpStorageService.generate32DigitId();
      expect(id1, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(id2, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(id1, isNot(id2));

      final validShell = BodockTbpStorageService.parsePointerShell(
        jsonEncode({'id': id1, 'type': 'TBP', 'webUrl': _kJihakUrl}),
      );
      expect(validShell, isNotNull);
      expect(validShell!['id'], id1);

      expect(
        BodockTbpStorageService.parsePointerShell(
          jsonEncode({'id': 'short', 'type': 'TBP'}),
        ),
        isNull,
      );

      final binary64 = '1' * 64;
      expect(BodockTbpStorageService.sanitizeKey(binary64), 'ffffffffffffffff');
      expect(
        BodockTbpStorageService.getPenFileName('기본', 'dhash_1'),
        '기본_dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('1반', 'dhash_1'),
        '[1반]dhash_1.pen',
      );
      expect(
        BodockTbpStorageService.getPenFileName('[2반]', 'dhash_1'),
        '[2반]dhash_1.pen',
      );
    });

    test(
        'createTbpPackage creates .tbp folder and .bsttbp ZIP and round-trips PEN/HOTspot/Downloads',
        () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_tbp_storage_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      final svc = BodockTbpStorageService.instance;
      final created = await svc.createTbpPackage(
        title: '중2 국어 2-1',
        webUrl: _kJihakUrl,
        targetDir: tmp.path,
        grade: 2,
        packageAsBstTbp: true,
      );
      expect(created, isNotNull);
      expect(created!.pageTurnMode, BodockTbpPageTurnMode.pageUpDown);
      expect(Directory(created.folderPath).existsSync(), isTrue);
      expect(created.archivePath, isNotNull);
      expect(File(created.archivePath!).existsSync(), isTrue);

      for (final metaName in const ['manifest.json', 'meta.bstsave', 'info.json']) {
        final f = File('${created.folderPath}${Platform.pathSeparator}$metaName');
        expect(f.existsSync(), isTrue, reason: '$metaName must exist');
        final decoded = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        expect(decoded['webUrl'], _kJihakUrl);
        expect(decoded['pageTurnMode'], BodockTbpPageTurnMode.pageUpDown);
        expect(decoded['grade'], 2);
      }

      // Load back from both folder and .bsttbp ZIP
      final fromFolder = await svc.loadTbpPackage(created.folderPath);
      expect(fromFolder, isNotNull);
      expect(fromFolder!.webUrl, _kJihakUrl);
      expect(fromFolder.metadata['pageTurnMode'], BodockTbpPageTurnMode.pageUpDown);

      final fromZip = await svc.loadTbpPackage(created.archivePath!);
      expect(fromZip, isNotNull);
      expect(fromZip!.webUrl, _kJihakUrl);

      // Per-class PEN strokes persistence
      const sampleStroke = '[{"c":4278190080,"w":4.0,"p":[[10,10],[30,30]]}]';
      await svc.saveStrokeJson(
        tbpFolderPath: created.folderPath,
        dHash: 'dhash_p5',
        classId: '1반',
        strokeJson: sampleStroke,
      );
      final loadedStroke = await svc.loadStrokeJson(
        tbpFolderPath: created.folderPath,
        dHash: 'dhash_p5',
        classId: '1반',
      );
      expect(loadedStroke, sampleStroke);
      expect(
        await svc.loadStrokeJson(
          tbpFolderPath: created.folderPath,
          dHash: 'dhash_p5',
          classId: '2반',
        ),
        isNull,
      );

      // HOTspot persistence
      await svc.saveHotspotsJson(
        tbpFolderPath: created.folderPath,
        dHash: 'dhash_p5',
        hotspots: const [
          {
            'id': 'hs_disk_1',
            'page': 5,
            'title': '활동지',
            'url': 'https://example.com/sheet.pdf',
          },
        ],
      );
      final loadedSpots = await svc.loadHotspotsJson(
        tbpFolderPath: created.folderPath,
        dHash: 'dhash_p5',
      );
      expect(loadedSpots.length, 1);
      expect(loadedSpots.first['title'], '활동지');

      // checkExistingDownload
      expect(
        await svc.checkExistingDownload(
          tbpFolderPath: created.folderPath,
          dHash: 'dhash_p5',
          filename: 'sheet.pdf',
        ),
        isFalse,
      );
      final dlFile = File(
        '${created.folderPath}${Platform.pathSeparator}Downloads'
        '${Platform.pathSeparator}dhash_p5${Platform.pathSeparator}sheet.pdf',
      );
      dlFile.parent.createSync(recursive: true);
      dlFile.writeAsBytesSync([1, 2, 3]);
      expect(
        await svc.checkExistingDownload(
          tbpFolderPath: created.folderPath,
          dHash: 'dhash_p5',
          filename: 'sheet.pdf',
        ),
        isTrue,
      );
    });
  });

  group('2) BodockTbpCreatorDialog (desktop package creation & Web blocking)', () {
    testWidgets(
      'auto-selects pageTurnMode from URL, allows manual override, and creates .tbp + .bsttbp',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('bodock_tbp_creator_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });

        BodockTbpCreateResult? createdResult;

        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const Key('open_creator'),
                    onPressed: () async {
                      createdResult = await showDialog<BodockTbpCreateResult>(
                        context: context,
                        builder: (_) => BodockTbpCreatorDialog(
                          initialTargetDir: tmp.path,
                        ),
                      );
                    },
                    child: const Text('열기'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_creator')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('bodock_tbp_creator_dialog')), findsOneWidget);
        expect(find.text('URL 자동 선택'), findsOneWidget);

        // Entering a Korean textbook URL auto-switches to pageUpDown
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_creator_title_input')),
          '과학 실험 교과서',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_creator_url_input')),
          _kJihakUrl,
        );
        await tester.pump();

        var pgChip = tester.widget<ChoiceChip>(
          find.byKey(const Key('bodock_tbp_creator_mode_pageupdown')),
        );
        expect(pgChip.selected, isTrue);

        // Switching URL to Canva auto-switches back to arrow
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_creator_url_input')),
          _kCanvaUrl,
        );
        await tester.pump();
        var arrowChip = tester.widget<ChoiceChip>(
          find.byKey(const Key('bodock_tbp_creator_mode_arrow')),
        );
        expect(arrowChip.selected, isTrue);

        // Manual tap locks override
        await tester.tap(
          find.byKey(const Key('bodock_tbp_creator_mode_pageupdown')),
        );
        await tester.pump();
        expect(find.text('수동 지정'), findsOneWidget);

        // Enable .bsttbp ZIP packaging
        await tester.tap(find.byKey(const Key('bodock_tbp_creator_zip_switch')));
        await tester.pump();

        // Submit
        await tester.tap(
          find.byKey(const Key('bodock_tbp_creator_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(createdResult, isNotNull);
        expect(createdResult!.title, '과학 실험 교과서');
        expect(createdResult!.webUrl, _kCanvaUrl);
        expect(createdResult!.pageTurnMode, BodockTbpPageTurnMode.pageUpDown);
        expect(Directory(createdResult!.folderPath).existsSync(), isTrue);
        expect(createdResult!.archivePath, isNotNull);
        expect(File(createdResult!.archivePath!).existsSync(), isTrue);
      },
    );

    testWidgets(
      'Web mode blocks BodockTbpCreatorDialog and hides package creation button in CloudDock',
      (tester) async {
        BodockTbpViewerDialog.debugForceWebTbpBlock = true;

        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: BodockTbpCreatorDialog()),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bodock_tbp_creator_web_blocked_dialog')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('bodock_tbp_creator_dialog')), findsNothing);

        // Verify CloudDock also hides desktop package creator button on Web
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);
        const cloudMod = BodockModuleManifest(
          id: 'mod-cloud',
          name: 'CloudDock',
          version: '2.0.0',
          layer: BodockLayer.firstmod,
          entry: 'cloud.flutter.BDM',
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(manager: manager, module: cloudMod),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bodock_cloud_create_tbp_package_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('bodock_cloud_add_tbp_button')),
          findsOneWidget,
        );
      },
    );
  });

  group('3) pageTurnMode auto-selection & BodockTbpViewerDialog wiring', () {
    test('BodockTbpPageTurnMode detects publisher vs slide URLs and respects precedence',
        () {
      expect(
        BodockTbpPageTurnMode.detectForUrl(_kCanvaUrl),
        BodockTbpPageTurnMode.arrow,
      );
      expect(
        BodockTbpPageTurnMode.detectForUrl(
          'https://docs.google.com/presentation/d/abc/present',
        ),
        BodockTbpPageTurnMode.arrow,
      );
      expect(
        BodockTbpPageTurnMode.detectForUrl(_kJihakUrl),
        BodockTbpPageTurnMode.pageUpDown,
      );
      expect(
        BodockTbpPageTurnMode.detectForUrl('https://www.vivasam.com/viewer/123'),
        BodockTbpPageTurnMode.pageUpDown,
      );
      expect(
        BodockTbpPageTurnMode.detectForUrl('https://m-teacher.co.kr/ebook/math'),
        BodockTbpPageTurnMode.pageUpDown,
      );
      expect(
        BodockTbpPageTurnMode.detectForUrl('https://example.com/plain'),
        BodockTbpPageTurnMode.arrow,
      );

      // Precedence: explicitMode > metadata > url
      expect(
        BodockTbpPageTurnMode.resolve(
          explicitMode: 'arrow',
          metadata: const {'pageTurnMode': 'pageUpDown'},
          url: _kJihakUrl,
        ),
        BodockTbpPageTurnMode.arrow,
      );
      expect(
        BodockTbpPageTurnMode.resolve(
          metadata: const {'pageTurnMode': 'pageUpDown'},
          url: _kCanvaUrl,
        ),
        BodockTbpPageTurnMode.pageUpDown,
      );
    });

    testWidgets(
      'BodockTbpViewerDialog auto-selects pageUpDown for digital textbook URL and arrow for Canva, and passes mode to navigatePage',
      (tester) async {
        final evaluatedScripts = <String>[];
        final webCtrl = BodockNativeWebViewController()
          ..headlessJsEvaluator = (script) async {
            evaluatedScripts.add(script);
            return null;
          };
        addTearDown(webCtrl.dispose);

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 1. Digital textbook URL -> auto-selects PgUp/Dn
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '지학사 국어',
                url: _kJihakUrl,
                webViewController: webCtrl,
                onOpenExternal: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('bodock_tbp_page_turn_mode_button')),
          findsOneWidget,
        );
        expect(find.text('PgUp/Dn'), findsOneWidget);

        evaluatedScripts.clear();
        await tester.tap(find.byKey(const Key('bodock_tbp_touch_next_button')));
        await tester.pumpAndSettle();
        expect(
          evaluatedScripts.any((s) => s.contains("key: 'PageDown'")),
          isTrue,
        );

        // Toggle to arrow mode via header button
        await tester.tap(
          find.byKey(const Key('bodock_tbp_page_turn_mode_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('←/→'), findsOneWidget);

        // Wait past 350ms real-time navigatePage cooldown
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 380)));
        evaluatedScripts.clear();
        await tester.tap(find.byKey(const Key('bodock_tbp_touch_next_button')));
        await tester.pumpAndSettle();
        expect(
          evaluatedScripts.any((s) => s.contains("key: 'ArrowRight'")),
          isTrue,
        );

        // Flush toast timers
        await tester.pump(const Duration(milliseconds: 1500));
      },
    );

    testWidgets(
      'BodockTbpViewerDialog applies pageTurnMode from .tbp info.json and persists strokes into PEN/',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('bodock_tbp_meta_mode_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });

        final created = await BodockTbpStorageService.instance.createTbpPackage(
          title: '메타 모드 교과서',
          webUrl: 'https://example.com/custom-viewer',
          targetDir: tmp.path,
          pageTurnMode: BodockTbpPageTurnMode.pageUpDown,
        );
        expect(created, isNotNull);

        final penCtrl = BodockPenController();
        addTearDown(penCtrl.dispose);

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '',
                url: created!.folderPath,
                penController: penCtrl,
                onOpenExternal: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Metadata pageTurnMode overrides default 'arrow' for example.com
        expect(find.text('PgUp/Dn'), findsOneWidget);

        // Draw a stroke and verify it saves into <tbpFolderPath>/PEN/
        await tester.tap(find.byKey(const Key('bodock_tbp_input_mode_pen')));
        await tester.pumpAndSettle();
        final center = tester.getCenter(
          find.byKey(const Key('bodock_tbp_pen_overlay')),
        );
        await tester.dragFrom(center, const Offset(50, 30));
        await tester.pumpAndSettle();

        final diskPen = await BodockTbpStorageService.instance.loadStrokeJson(
          tbpFolderPath: created.folderPath,
          dHash: 'page_1',
          classId: '기본',
        );
        expect(diskPen, isNotNull);
        expect(diskPen, contains('"p":'));

        await tester.pump(const Duration(milliseconds: 1500));
      },
    );
  });
}
