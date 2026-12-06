import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BodockModuleManifest _manifestWithId(
  String id, {
  String? presentation,
  Map<String, dynamic> raw = const {},
}) {
  return BodockModuleManifest(
    id: id,
    name: id,
    version: '2.0.0',
    layer: BodockLayer.firstmod,
    entry: 'logic.js',
    presentation: presentation,
    raw: raw,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BodockModuleManifest.presentationMode', () {
    test('resolves modal modules to BodockPresentationMode.modal', () {
      const modalIds = [
        'mod-randomdock',
        'mod-noisedock',
        'mod-clock',
        'mod-mealcall-teacher',
        'mod-msgdock-teacher',
      ];
      for (final id in modalIds) {
        expect(
          _manifestWithId(id).presentationMode,
          BodockPresentationMode.modal,
          reason: 'Expected $id to default to modal presentation',
        );
      }
    });

    test('resolves full-screen modules to BodockPresentationMode.fullScreen', () {
      const fullScreenIds = [
        'mod-pendock',
        'mod-filesdock',
        'mod-cloud',
        'mod-teacher',
      ];
      for (final id in fullScreenIds) {
        expect(
          _manifestWithId(id).presentationMode,
          BodockPresentationMode.fullScreen,
          reason: 'Expected $id to default to fullScreen presentation',
        );
      }
    });

    test('honors explicit presentation override from field or raw JSON', () {
      expect(
        _manifestWithId('mod-pendock', presentation: 'modal').presentationMode,
        BodockPresentationMode.modal,
      );
      expect(
        _manifestWithId('mod-clock', presentation: 'fullScreen')
            .presentationMode,
        BodockPresentationMode.fullScreen,
      );
      final fromJson = BodockModuleManifest.fromJson({
        'id': 'mod-custom',
        'name': 'Custom',
        'version': '1.0.0',
        'layer': 'firstmod',
        'entry': 'logic.js',
        'presentation': 'modal',
      });
      expect(fromJson.presentationMode, BodockPresentationMode.modal);
    });
  });

  group('TbpResolver', () {
    test('parses 32-hex pointer shell JSON payload cleanly', () {
      const hex32Id = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
      final shellJson = jsonEncode({
        'type': 'TBP',
        'id': hex32Id,
        'title': '중1 수학 스마트 교과서',
        'publisher': '미래엔',
        'subject': '수학',
        'grade': '1학년',
        'totalPages': 142,
        'webUrl':
            'https://docs.google.com/presentation/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit#slide=id.p1',
      });

      final doc = TbpResolver.resolveBytes(
        utf8.encode(shellJson),
        sourcePath: '/tmp/math_pointer.tbp.bst',
      );

      expect(doc.hasError, isFalse);
      expect(doc.isPointerShell, isTrue);
      expect(doc.id, hex32Id);
      expect(doc.id.length, 32);
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(doc.id), isTrue);
      expect(doc.title, '중1 수학 스마트 교과서');
      expect(doc.publisher, '미래엔');
      expect(doc.subject, '수학');
      expect(doc.grade, '1학년');
      expect(doc.totalPages, 142);
      expect(
        doc.webUrl,
        'https://docs.google.com/presentation/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/present#slide=id.p1',
      );
      expect(TbpResolver.isTbpPath('lesson.tbp.bst'), isTrue);
      expect(TbpResolver.isTbpPath('lesson.bsttbp'), isTrue);
      expect(TbpResolver.isTbpPath('lesson.tbp'), isTrue);
      expect(TbpResolver.isTbpPath('lesson.tbs'), isTrue);
      expect(TbpResolver.isTbpPath('lesson.pdf'), isFalse);
    });

    test('resolves direct JSON metadata with hotspots, penPages, and ZIP archive',
        () {
      final directMeta = jsonEncode({
        'id': 'direct_meta_001',
        'title': '과학 실험 노트',
        'publisher': '비상교육',
        'subject': '과학',
        'grade': '2학년',
        'url': 'https://www.canva.com/design/DAF12345678/edit',
        'hotspots': [
          {
            'id': 'hs_1',
            'page': 3,
            'x': 0.25,
            'y': 0.4,
            'type': 'youtube',
            'title': '실험 영상',
            'url': 'https://youtu.be/dQw4w9WgXcQ',
          },
          {
            'id': 'hs_2',
            'page': 5,
            'x': 0.6,
            'y': 0.2,
            'type': 'memo',
            'title': '핵심 정리',
            'content': '질량 보존의 법칙',
          },
        ],
        'penPages': {
          '2': '<svg><path d="M0 0 L10 10"/></svg>',
          '7': '{"strokes":[]}',
        },
      });

      final doc = TbpResolver.resolveBytes(
        utf8.encode(directMeta),
        fallbackTitle: 'Fallback',
      );

      expect(doc.hasError, isFalse);
      expect(doc.isPointerShell, isTrue);
      expect(doc.id, 'direct_meta_001');
      expect(doc.title, '과학 실험 노트');
      expect(doc.webUrl, 'https://www.canva.com/design/DAF12345678/view?embed');
      expect(doc.totalPages, 7);
      expect(doc.hotspots.length, 2);
      expect(doc.hotspots[0].type, 'video');
      expect(doc.hotspots[0].targetUrl, 'https://youtu.be/dQw4w9WgXcQ');
      expect(doc.hotspots[1].type, 'note');
      expect(doc.hotspots[1].content, '질량 보존의 법칙');
      expect(doc.penPages.keys, containsAll([2, 7]));

      // Also verify Store-0 ZIP archive with meta.bstsave
      final encodedMeta = utf8.encode(directMeta);
      final archive = Archive()
        ..addFile(
          ArchiveFile(
            'meta.bstsave',
            encodedMeta.length,
            encodedMeta,
          ),
        );
      final zipBytes = ZipEncoder().encode(archive);
      final zipDoc = TbpResolver.resolveBytes(
        zipBytes,
        sourcePath: '/tmp/science.bsttbp',
      );
      expect(zipDoc.hasError, isFalse);
      expect(zipDoc.isPointerShell, isFalse);
      expect(zipDoc.title, '과학 실험 노트');
      expect(zipDoc.hotspots.length, 2);
    });

    test('normalizes Canva, Google Slides, and MiriCanvas URLs via formatPresentUrl',
        () {
      // Canva edit/view/bare + token URLs
      expect(
        TbpResolver.formatPresentUrl(
          'https://www.canva.com/design/DAFxYz12345/edit',
        ),
        'https://www.canva.com/design/DAFxYz12345/view?embed',
      );
      expect(
        TbpResolver.formatPresentUrl(
          'https://www.canva.com/design/DAFxYz12345/shareToken/edit',
        ),
        'https://www.canva.com/design/DAFxYz12345/shareToken/view?embed',
      );
      expect(
        TbpResolver.formatPresentUrl(
          '<iframe src="https://www.canva.com/design/DAFxYz12345/view"></iframe>',
        ),
        'https://www.canva.com/design/DAFxYz12345/view?embed',
      );

      // Google Slides edit -> present, preserving fragment & leaving /present intact
      expect(
        TbpResolver.formatPresentUrl(
          'https://docs.google.com/presentation/d/1XyZ_deckId-99/edit#slide=id.g123',
        ),
        'https://docs.google.com/presentation/d/1XyZ_deckId-99/present#slide=id.g123',
      );
      expect(
        TbpResolver.formatPresentUrl(
          'https://docs.google.com/presentation/d/1XyZ_deckId-99/present',
        ),
        'https://docs.google.com/presentation/d/1XyZ_deckId-99/present',
      );

      // MiriCanvas design / view / share URLs
      expect(
        TbpResolver.formatPresentUrl(
          'https://www.miricanvas.com/design/12ab34cd',
        ),
        'https://www.miricanvas.com/v/12ab34cd?mode=presentation',
      );
      expect(
        TbpResolver.formatPresentUrl(
          'https://www.miricanvas.com/v/99zz88yy',
        ),
        'https://www.miricanvas.com/v/99zz88yy?mode=presentation',
      );
      expect(
        TbpResolver.formatPresentUrl(
          'https://www.miricanvas.com/s/77aa66bb',
        ),
        'https://www.miricanvas.com/v/77aa66bb?mode=presentation',
      );

      // Arbitrary valid HTTPS URL left intact
      expect(
        TbpResolver.formatPresentUrl('https://bodock.web.app/guide'),
        'https://bodock.web.app/guide',
      );
    });
  });

  group('BodockModuleManager v7 reactive state & localPath guards', () {
    test('selectCloudFolder updates folder state and notifies listeners', () {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      var notifications = 0;
      manager.addListener(() => notifications++);

      expect(manager.cloudSelectedFolder, 'bst-save');

      manager.selectCloudFolder('bst-textbookpro');
      expect(manager.cloudSelectedFolder, 'bst-textbookpro');
      expect(notifications, greaterThanOrEqualTo(1));

      final prevCount = notifications;
      manager.selectCloudFolder('bst-pen');
      expect(manager.cloudSelectedFolder, 'bst-pen');
      expect(notifications, greaterThan(prevCount));
    });

    test('dismissClassroomAlert clears active alert and notifies listeners', () {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      var notifications = 0;
      manager.addListener(() => notifications++);

      expect(manager.activeClassroomAlert, isNull);
      expect(manager.classroomAlertHistory, isEmpty);

      manager.dismissClassroomAlert();
      expect(manager.activeClassroomAlert, isNull);
      expect(notifications, 1);
    });

    test('sys-pdf and sys-hwp localPath guard routes missing paths to second-layer and existing files to native handler',
        () async {
      final openedModules = <(String, Map<String, dynamic>)>[];
      final manager = BodockModuleManager(
        syscalls: BodockSyscalls(
          onOpenModule: (moduleId, params) async {
            openedModules.add((moduleId, Map<String, dynamic>.from(params)));
          },
        ),
      );
      addTearDown(manager.dispose);

      // 1. Non-existent localPath NEVER leaks into second-layer WebView
      final pdfMissing = await manager.syscalls.ipcCall('sys-pdf', 'openPdf', {
        'localPath': '/nonexistent/path/bodock_missing_sample.pdf',
        'title': 'Missing PDF',
      });
      expect(pdfMissing['ok'], isFalse);
      expect(pdfMissing['nativeOpened'], isFalse);
      expect(openedModules, isEmpty);

      final hwpMissing = await manager.syscalls.ipcCall('sys-hwp', 'openHwp', {
        'localPath': '/nonexistent/path/bodock_missing_sample.hwp',
        'title': 'Missing HWP',
      });
      expect(hwpMissing['ok'], isFalse);
      expect(hwpMissing['nativeOpened'], isFalse);
      expect(openedModules, isEmpty);

      // 2. Existing localPath is intercepted by the native localPath guard
      final tempDir = Directory.systemTemp.createTempSync('bodock_v7_guard_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final pdfFile = File('${tempDir.path}${Platform.pathSeparator}sample.pdf')
        ..writeAsBytesSync(utf8.encode('%PDF-1.4\n%%EOF\n'));
      final hwpFile = File('${tempDir.path}${Platform.pathSeparator}sample.hwp')
        ..writeAsBytesSync(const [0xD0, 0xCF, 0x11, 0xE0]);

      final openedCountBeforeNative = openedModules.length;

      final pdfNative = await manager.syscalls.ipcCall('sys-pdf', 'openPdf', {
        'localPath': pdfFile.path,
      });
      expect(pdfNative['ok'], isTrue);
      expect(pdfNative['launchedNative'], isTrue);
      expect(pdfNative['nativeOpened'], isTrue);
      expect(pdfNative['localPath'], pdfFile.path);

      final hwpNative = await manager.syscalls.ipcCall('sys-hwp', 'openHwp', {
        'localPath': hwpFile.path,
      });
      expect(hwpNative['ok'], isTrue);
      expect(hwpNative['launchedNative'], isTrue);
      expect(hwpNative['nativeOpened'], isTrue);
      expect(hwpNative['localPath'], hwpFile.path);

      // Native guard bypassed second-layer webview completely
      expect(openedModules.length, openedCountBeforeNative);
    });
  });

  group('Bo-dock v7 native dock views render cleanly at 800x600', () {
    Future<void> pumpViewAt800x600(
      WidgetTester tester,
      Widget child,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final errors = <FlutterErrorDetails>[];
      final prevHandler = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details);
      addTearDown(() => FlutterError.onError = prevHandler);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: child),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        errors,
        isEmpty,
        reason: 'Unexpected Flutter errors: '
            '${errors.map((e) => e.exceptionAsString()).join("; ")}',
      );
      expect(tester.takeException(), isNull);

      // Cleanly unmount so any periodic timers cancel inside dispose()
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    testWidgets('BodockNoiseView renders cleanly with zero exceptions',
        (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await pumpViewAt800x600(tester, BodockNoiseView(manager: manager));
    });

    testWidgets('BodockRandomView renders cleanly with zero exceptions',
        (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await pumpViewAt800x600(tester, BodockRandomView(manager: manager));
    });

    testWidgets('BodockPenView renders cleanly with zero exceptions',
        (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await pumpViewAt800x600(tester, BodockPenView(manager: manager));
    });

    testWidgets('BodockFilesView renders cleanly with zero exceptions',
        (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);
      await pumpViewAt800x600(tester, BodockFilesView(manager: manager));
    });
  });
}
