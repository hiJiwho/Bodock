@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const String _kSampleTbpUrl =
    'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html';

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this.handler);

  final Future<http.Response> Function(http.BaseRequest request) handler;
  int requestCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestCount++;
    final res = await handler(request);
    return http.StreamedResponse(
      Stream<List<int>>.value(res.bodyBytes),
      res.statusCode,
      headers: res.headers,
    );
  }
}

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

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

  group('1) 3-mode input (pen/touch/smart) & long-press DOM click injection', () {
    test('buildDomClickScript injects document.elementFromPoint click event',
        () {
      final script = BodockTbpDhashEngine.buildDomClickScript(123.7, 456.2);
      expect(script, contains('document.elementFromPoint(124, 456)'));
      expect(script, contains("new MouseEvent('click'"));
      expect(script, contains('el.dispatchEvent(evt)'));
      expect(script, contains('el.click()'));
    });

    testWidgets(
      'pen/touch/smart modes toggle passThrough and 500ms hold in smart mode injects DOM click',
      (tester) async {
        final penCtrl = BodockPenController();
        addTearDown(penCtrl.dispose);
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

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '3모드 입력 테스트',
                url: _kSampleTbpUrl,
                penController: penCtrl,
                webViewController: webCtrl,
                onOpenExternal: () async {},
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        // Default: touch mode (passThrough = true)
        expect(penCtrl.passThrough, isTrue);

        // Switch to pen mode
        await tester.tap(find.byKey(const Key('bodock_tbp_input_mode_pen')));
        await _pumpBounded(tester);
        expect(penCtrl.passThrough, isFalse);

        // Switch to smart mode (draws by default)
        await tester.tap(find.byKey(const Key('bodock_tbp_input_mode_smart')));
        await _pumpBounded(tester);
        expect(penCtrl.passThrough, isFalse);

        final surface = find.byKey(const Key('bodock_tbp_viewer_surface'));
        final center = tester.getCenter(surface);

        // Short tap (<500ms) does not trigger DOM click injection
        evaluatedScripts.clear();
        final shortGesture = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 200));
        await shortGesture.up();
        await tester.pump();
        expect(
          evaluatedScripts.any((s) => s.contains('document.elementFromPoint')),
          isFalse,
        );

        // Dragging >12px cancels the 500ms long-press timer
        evaluatedScripts.clear();
        final dragGesture = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 100));
        await dragGesture.moveBy(const Offset(40, 0));
        await tester.pump(const Duration(milliseconds: 500));
        await dragGesture.up();
        await tester.pump();
        expect(
          evaluatedScripts.any((s) => s.contains('document.elementFromPoint')),
          isFalse,
        );

        // Holding >=500ms in smart mode enables passThrough and injects DOM click
        evaluatedScripts.clear();
        final holdGesture = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 520));
        expect(penCtrl.passThrough, isTrue);
        expect(
          evaluatedScripts.any((s) => s.contains('document.elementFromPoint')),
          isTrue,
        );
        expect(find.byKey(const Key('bodock_tbp_toast_feedback')), findsOneWidget);

        // Releasing restores smart drawing mode
        await holdGesture.up();
        await tester.pump();
        expect(penCtrl.passThrough, isFalse);

        // Flush toast timer
        await tester.pump(const Duration(milliseconds: 1500));
      },
    );
  });

  group('2) Laser pointer PenMode.laser (hotkey L, fade glow)', () {
    test('BodockPenController supports PenMode.laser and blocks ink strokes',
        () {
      final ctrl = BodockPenController();
      addTearDown(ctrl.dispose);

      ctrl.setPenMode(PenMode.laser);
      expect(ctrl.laserMode, isTrue);
      expect(ctrl.penMode, PenMode.laser);
      expect(ctrl.passThrough, isTrue);

      ctrl.beginStroke(const Offset(10, 10));
      ctrl.appendPoint(const Offset(50, 50));
      ctrl.endStroke();
      expect(ctrl.strokes, isEmpty);

      ctrl.setPenMode(PenMode.pen);
      expect(ctrl.laserMode, isFalse);
      expect(ctrl.penMode, PenMode.pen);
      expect(ctrl.passThrough, isFalse);
    });

    testWidgets(
      'L hotkey toggles PenMode.laser and renders fade-glow spotlight overlay',
      (tester) async {
        final penCtrl = BodockPenController();
        addTearDown(penCtrl.dispose);

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '레이저 테스트',
                url: _kSampleTbpUrl,
                penController: penCtrl,
                onOpenExternal: () async {},
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump();
        expect(penCtrl.laserMode, isTrue);
        expect(penCtrl.penMode, PenMode.laser);
        expect(find.text('🔴 레이저 포인터 활성화 (L)'), findsOneWidget);

        // Move pointer inside viewer surface -> glowing spotlight visible
        final surface = find.byKey(const Key('bodock_tbp_viewer_surface'));
        final center = tester.getCenter(surface);
        final g = await tester.startGesture(center);
        await g.moveBy(const Offset(25, 15));
        await tester.pump();

        final laserOpacityWidget = tester.widget<AnimatedOpacity>(
          find.byKey(const Key('bodock_tbp_laser_pointer')),
        );
        expect(laserOpacityWidget.opacity, 1.0);

        // Release & wait for fade-out timer (300ms)
        await g.up();
        await tester.pump(const Duration(milliseconds: 350));
        final fadedWidget = tester.widget<AnimatedOpacity>(
          find.byKey(const Key('bodock_tbp_laser_pointer')),
        );
        expect(fadedWidget.opacity, 0.0);

        // Press L again -> back to normal pen
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump();
        expect(penCtrl.laserMode, isFalse);
        expect(penCtrl.penMode, PenMode.pen);
        await tester.pump(const Duration(milliseconds: 1500));
      },
    );
  });

  group('3) Per-class annotation cache (classId::dHash) & class selector', () {
    test('BodockTbpViewerStateData round-trips classHashStrokes and penFileName',
        () {
      expect(BodockTbpViewerStateData.classCacheKey('1반', 'dhash_9'), '1반::dhash_9');
      expect(BodockTbpViewerStateData.penFileName('기본', 'abc'), '기본_abc.pen');
      expect(BodockTbpViewerStateData.penFileName('1반', 'abc'), '[1반]abc.pen');
      expect(BodockTbpViewerStateData.penFileName('[2반]', 'abc'), '[2반]abc.pen');

      final data = BodockTbpViewerStateData(
        selectedClass: '1반',
        availableClasses: const ['기본', '1반', '2반', '특별반'],
        classHashStrokesJson: const {
          '기본::dhash_1': '[{"c":4278190080,"w":4.0,"p":[[1,1],[2,2]]}]',
          '1반::dhash_1': '[{"c":4294901760,"w":4.0,"p":[[5,5],[9,9]]}]',
        },
      );
      final decoded = BodockTbpViewerStateData.fromJson(data.toJson());
      expect(decoded.selectedClass, '1반');
      expect(decoded.availableClasses, contains('특별반'));
      expect(decoded.classHashStrokesJson['기본::dhash_1'], isNotEmpty);
      expect(decoded.classHashStrokesJson['1반::dhash_1'], isNotEmpty);
    });

    testWidgets(
      '_buildClassSelector isolates strokes per classId::dHash while keeping hotspots',
      (tester) async {
        final penCtrl = BodockPenController();
        addTearDown(penCtrl.dispose);
        final webCtrl = BodockNativeWebViewController();
        addTearDown(webCtrl.dispose);

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '학급별 판서 테스트',
                url: _kSampleTbpUrl,
                penController: penCtrl,
                webViewController: webCtrl,
                onOpenExternal: () async {},
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        webCtrl.dispatchJsMessage(
          jsonEncode({'type': 'dhashResult', 'hash': 'dhash_class_1'}),
        );
        await _pumpBounded(tester);

        // Add a shared hotspot pin on dhash_class_1
        webCtrl.dispatchJsMessage(
          jsonEncode({'type': 'hotspotContext', 'rx': 0.3, 'ry': 0.4}),
        );
        await _pumpBounded(tester);
        await tester.tap(find.byKey(const Key('bodock_tbp_ctx_add_hotspot')));
        await _pumpBounded(tester);
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_pin_title_input')),
          '공유 핀',
        );
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_pin_url_input')),
          'https://example.com/shared',
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_pin_save_button')));
        await _pumpBounded(tester);

        // Draw 1 stroke in '기본'
        await tester.tap(find.byKey(const Key('bodock_tbp_input_mode_pen')));
        await _pumpBounded(tester);
        final center =
            tester.getCenter(find.byKey(const Key('bodock_tbp_pen_overlay')));
        await tester.dragFrom(center, const Offset(60, 40));
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 1);

        // Switch class to '1반' -> strokes cleared, hotspot preserved!
        await tester.tap(find.byKey(const Key('bodock_tbp_class_selector')));
        await _pumpBounded(tester);
        await tester.tap(find.text('🏫 1반').last);
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 0);
        expect(find.text('공유 핀'), findsWidgets);

        // Draw 2 strokes in '1반'
        await tester.dragFrom(center, const Offset(40, 20));
        await tester.pump();
        await tester.dragFrom(center + const Offset(20, 0), const Offset(0, 50));
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 2);

        // Switch back to '기본' -> 1 stroke restored instantaneously!
        await tester.tap(find.byKey(const Key('bodock_tbp_class_selector')));
        await _pumpBounded(tester);
        await tester.tap(find.text('🏫 기본').last);
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 1);

        // Add a new class '4반'
        await tester.tap(find.byKey(const Key('bodock_tbp_class_selector')));
        await _pumpBounded(tester);
        await tester.tap(find.text('➕ 새 학급 추가...').last);
        await _pumpBounded(tester);
        await tester.enterText(
          find.byKey(const Key('bodock_tbp_new_class_input')),
          '4반',
        );
        await tester.tap(find.byKey(const Key('bodock_tbp_new_class_confirm')));
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 0);
        expect(find.text('🏫 4반'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 1500));
      },
    );
  });

  group('4) .tbp package loading (info.json webUrl) & downloadRequest interception',
      () {
    test('loadPackageInfo reads info.json webUrl from folder and .bsttbp ZIP',
        () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_tbp_pkg_test_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      // Directory package with info.json
      final pkgDir = Directory('${tmp.path}${Platform.pathSeparator}sample.tbp');
      await pkgDir.create(recursive: true);
      await File('${pkgDir.path}${Platform.pathSeparator}info.json')
          .writeAsString(
        jsonEncode({
          'title': '샘플 교과서',
          'webUrl': 'https://example.com/textbook/index.html',
        }),
      );

      final dirInfo = await BodockTbpDownloadInterceptor.loadPackageInfo(pkgDir.path);
      expect(dirInfo, isNotNull);
      expect(dirInfo!.webUrl, 'https://example.com/textbook/index.html');
      expect(dirInfo.title, '샘플 교과서');

      // ZIP (.bsttbp) package including a malicious zip-slip entry (must be ignored)
      final archive = Archive()
        ..addFile(
          ArchiveFile.noCompress(
            'info.json',
            utf8.encode(
              jsonEncode({
                'title': 'ZIP 교과서',
                'webUrl': 'https://example.com/zip-book',
              }),
            ).length,
            utf8.encode(
              jsonEncode({
                'title': 'ZIP 교과서',
                'webUrl': 'https://example.com/zip-book',
              }),
            ),
          ),
        )
        ..addFile(
          ArchiveFile.noCompress('../evil.txt', 4, utf8.encode('nope')),
        );
      final zipFile = File('${tmp.path}${Platform.pathSeparator}book.bsttbp');
      await zipFile.writeAsBytes(ZipEncoder().encode(archive));

      final zipInfo = await BodockTbpDownloadInterceptor.loadPackageInfo(zipFile.path);
      expect(zipInfo, isNotNull);
      expect(zipInfo!.webUrl, 'https://example.com/zip-book');
      expect(zipInfo.title, 'ZIP 교과서');
    });

    test('interceptDownload caches supported files by dHash and bypasses unsupported',
        () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_tbp_dl_test_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      final fakeHttp = _FakeHttpClient((_) async {
        return http.Response.bytes(Uint8List.fromList([1, 2, 3, 4]), 200);
      });
      addTearDown(fakeHttp.close);

      // First download -> downloads & saves under Downloads/<dHash>/<filename>
      final r1 = await BodockTbpDownloadInterceptor.interceptDownload(
        tbpFolderPath: tmp.path,
        currentDhash: 'dhash_page2',
        downloadUrl: 'https://example.com/files/sheet.pdf',
        filename: 'sheet.pdf',
        client: fakeHttp,
      );
      expect(r1.status, BodockTbpDownloadStatus.downloaded);
      expect(r1.opensInternally, isTrue);
      expect(File(r1.filePath!).existsSync(), isTrue);
      expect(fakeHttp.requestCount, 1);

      // Second download -> served from cache without network request
      final r2 = await BodockTbpDownloadInterceptor.interceptDownload(
        tbpFolderPath: tmp.path,
        currentDhash: 'dhash_page2',
        downloadUrl: 'https://example.com/files/sheet.pdf',
        filename: 'sheet.pdf',
        client: fakeHttp,
      );
      expect(r2.status, BodockTbpDownloadStatus.cached);
      expect(r2.filePath, r1.filePath);
      expect(fakeHttp.requestCount, 1);

      // Unsupported extension -> external handoff
      final r3 = await BodockTbpDownloadInterceptor.interceptDownload(
        tbpFolderPath: tmp.path,
        currentDhash: 'dhash_page2',
        downloadUrl: 'https://example.com/files/installer.exe',
        filename: 'installer.exe',
        client: fakeHttp,
      );
      expect(r3.status, BodockTbpDownloadStatus.external);
      expect(r3.opensInternally, isFalse);
    });

    test('BodockTbpDhashEngine dispatches downloadRequest messages and JS contains interceptor',
        () {
      final downloads = <(String, String)>[];
      final engine = BodockTbpDhashEngine(
        onDhashChanged: (_) {},
        onDownloadRequested: (url, name) => downloads.add((url, name)),
        isWebOverride: false,
      );
      addTearDown(engine.dispose);

      engine.onDhashMessage(
        jsonEncode({
          'type': 'downloadRequest',
          'url': 'https://example.com/assets/guide.pdf',
        }),
      );
      expect(downloads, [('https://example.com/assets/guide.pdf', 'guide.pdf')]);
      expect(BodockTbpDhashEngine.buildHashJsScript(), contains('downloadRequest'));
    });

    testWidgets(
      'BodockTbpViewerDialog resolves info.json webUrl and opens downloaded file internally',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('bodock_tbp_dlg_test_');
        File('${tmp.path}${Platform.pathSeparator}info.json').writeAsStringSync(
          jsonEncode({
            'title': '패키지 교과서',
            'webUrl': _kSampleTbpUrl,
          }),
        );
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });

        final fakeHttp = _FakeHttpClient((_) async {
          return http.Response.bytes(Uint8List.fromList([37, 80, 68, 70]), 200);
        });
        addTearDown(fakeHttp.close);

        final webCtrl = BodockNativeWebViewController();
        addTearDown(webCtrl.dispose);
        final openedFiles = <(String, String)>[];

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '',
                url: tmp.path,
                webViewController: webCtrl,
                httpClient: fakeHttp,
                onOpenExternal: () async {},
                onOpenDownloadedFile: (path, name) async {
                  openedFiles.add((path, name));
                },
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        expect(find.text('패키지 교과서'), findsOneWidget);
        expect(find.text(_kSampleTbpUrl), findsOneWidget);

        // Trigger downloadRequest from WebView JS channel
        webCtrl.dispatchJsMessage(
          jsonEncode({
            'type': 'downloadRequest',
            'url': 'https://example.com/worksheet.pdf',
            'filename': 'worksheet.pdf',
          }),
        );
        await _pumpBounded(tester);

        expect(openedFiles.length, 1);
        expect(openedFiles.first.$2, 'worksheet.pdf');
        expect(File(openedFiles.first.$1).existsSync(), isTrue);

        await tester.pump(const Duration(milliseconds: 1500));
      },
    );
  });

  group('5) 44x74 touch nav buttons, shortcuts (P/H/L/E/Ctrl+Z/Ctrl+S), toast feedback',
      () {
    testWidgets(
      'left/right 44x74 touch buttons turn pages and shortcuts P/H/L/E/Ctrl+Z/Ctrl+S show toasts',
      (tester) async {
        final penCtrl = BodockPenController();
        addTearDown(penCtrl.dispose);

        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpViewerDialog(
                title: '단축키 & 터치 버튼 테스트',
                url: _kSampleTbpUrl,
                penController: penCtrl,
                onOpenExternal: () async {},
              ),
            ),
          ),
        );
        await _pumpBounded(tester);

        // Check 44x74 dimensions
        final prevSize =
            tester.getSize(find.byKey(const Key('bodock_tbp_touch_prev_button')));
        final nextSize =
            tester.getSize(find.byKey(const Key('bodock_tbp_touch_next_button')));
        expect(prevSize, const Size(44, 74));
        expect(nextSize, const Size(44, 74));

        // Turn page using right & left 44x74 touch buttons
        await tester.tap(find.byKey(const Key('bodock_tbp_touch_next_button')));
        await _pumpBounded(tester);
        expect(find.text('2 쪽'), findsOneWidget);
        expect(find.text('다음 슬라이드 ▶'), findsOneWidget);

        await tester.tap(find.byKey(const Key('bodock_tbp_touch_prev_button')));
        await _pumpBounded(tester);
        expect(find.text('1 쪽'), findsOneWidget);
        expect(find.text('◀ 이전 슬라이드'), findsOneWidget);

        // P -> Pen
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.pump();
        expect(penCtrl.penMode, PenMode.pen);
        expect(find.text('✏️ 일반 펜 (P)'), findsOneWidget);

        // Draw a stroke for Ctrl+Z test
        final overlay = find.byKey(const Key('bodock_tbp_pen_overlay'));
        await tester.dragFrom(tester.getCenter(overlay), const Offset(50, 30));
        await _pumpBounded(tester);
        expect(penCtrl.strokes.length, 1);

        // H -> Highlighter
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.pump();
        expect(penCtrl.penMode, PenMode.highlighter);
        expect(find.text('🖍️ 형광펜 (H)'), findsOneWidget);

        // L -> Laser
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump();
        expect(penCtrl.penMode, PenMode.laser);
        expect(find.text('🔴 레이저 포인터 활성화 (L)'), findsOneWidget);

        // E -> Eraser
        await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
        await tester.pump();
        expect(penCtrl.penMode, PenMode.eraser);
        expect(find.text('🧹 지우개 (E)'), findsOneWidget);

        // Ctrl+Z -> Undo
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(penCtrl.strokes.length, 0);
        expect(find.text('↩️ 실행 취소'), findsOneWidget);

        // Ctrl+S -> Save
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await _pumpBounded(tester);
        expect(find.text('💾 판서가 저장되었습니다'), findsOneWidget);

        // Toast auto-dismisses after 1.4s
        await tester.pump(const Duration(milliseconds: 1500));
        expect(find.byKey(const Key('bodock_tbp_toast_feedback')), findsNothing);
      },
    );
  });
}
