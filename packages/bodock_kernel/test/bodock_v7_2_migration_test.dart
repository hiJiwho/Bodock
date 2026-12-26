import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('3.1 BodockDriveWriteService (401 Refresh, Upload, 32-Hex Cascade)', () {
    test('detects 32-hex TBP pointers and extracts referenced Drive IDs', () {
      expect(
        BodockDriveWriteService.is32HexPointerName(
          'a1b2c3d4e5f60718293a4b5c6d7e8f90.tbp',
        ),
        isTrue,
      );
      expect(
        BodockDriveWriteService.is32HexPointerName('normal_lesson.pdf'),
        isFalse,
      );

      final ids = BodockDriveWriteService.extractReferencedDriveIds({
        'driveFileId': '1AbCdEfGhIjKlMnOpQrSt',
        'pdfFileId': '2XyZ1234567890AbCdEf',
        'penFileId': '3PenFileId1234567890',
        'assets': [
          {'fileId': '4AssetId123456789012'},
          {'id': '5AssetId987654321098'},
        ],
      });
      expect(
        ids,
        containsAll([
          '1AbCdEfGhIjKlMnOpQrSt',
          '2XyZ1234567890AbCdEf',
          '3PenFileId1234567890',
          '4AssetId123456789012',
          '5AssetId987654321098',
        ]),
      );
    });

    test('recovers automatically from HTTP 401 via Refresh Token on uploadFile', () async {
      var uploadAttempts = 0;
      String? refreshedAccessToken;

      final mockClient = MockClient((req) async {
        if (req.url.path.contains('/upload/drive/v3/files')) {
          uploadAttempts++;
          if (req.headers['Authorization'] == 'Bearer expired_token') {
            return http.Response('{"error":{"code":401}}', 401);
          }
          if (req.headers['Authorization'] == 'Bearer fresh_token_123') {
            return http.Response(
              jsonEncode({
                'id': 'uploaded_pen_001',
                'name': 'math_ch1.pen',
                'mimeType': 'application/octet-stream',
              }),
              200,
            );
          }
        }
        return http.Response('Not Found', 404);
      });

      final service = BodockDriveWriteService(
        httpClient: mockClient,
        customRefresher: (rt) async {
          expect(rt, 'rt_valid_001');
          return const BodockTokenRefreshResult(
            accessToken: 'fresh_token_123',
            expiresInSeconds: 3600,
          );
        },
      );

      final result = await service.uploadFile(
        fileName: 'math_ch1.pen',
        bytes: utf8.encode('{"strokes":[]}'),
        accessToken: 'expired_token',
        refreshToken: 'rt_valid_001',
        onTokenRefreshed: (res) async {
          refreshedAccessToken = res.accessToken;
        },
      );

      expect(result.ok, isTrue);
      expect(result.fileId, 'uploaded_pen_001');
      expect(uploadAttempts, 2);
      expect(refreshedAccessToken, 'fresh_token_123');
    });

    test('cascades deletion for 32-hex TBP pointer and referenced files', () async {
      final deletedIds = <String>[];

      final mockClient = MockClient((req) async {
        if (req.method == 'GET' &&
            req.url.path.endsWith('/ptr_file_001') &&
            req.url.queryParameters['alt'] == 'media') {
          return http.Response(
            jsonEncode({
              'pdfFileId': 'ref_pdf_1234567890',
              'penFileId': 'ref_pen_1234567890',
            }),
            200,
          );
        }
        if (req.method == 'DELETE') {
          final id = req.url.pathSegments.last;
          deletedIds.add(id);
          return http.Response('', 204);
        }
        return http.Response('Not Found', 404);
      });

      final service = BodockDriveWriteService(httpClient: mockClient);
      final res = await service.deleteWithCascade(
        fileId: 'ptr_file_001',
        fileName: '0123456789abcdef0123456789abcdef.tbp',
        accessToken: 'valid_token',
      );

      expect(res.ok, isTrue);
      expect(res.is32HexPointer, isTrue);
      expect(
        deletedIds,
        containsAll(['ref_pdf_1234567890', 'ref_pen_1234567890', 'ptr_file_001']),
      );
    });
  });

  group('3.2 Comcigan CP949 Decoder & Elective Simultaneous Group Parser', () {
    test('decodes raw CP949 Hangul bytes accurately without mojibake', () {
      // CP949 bytes for "가나다" = [0xB0, 0xA1, 0xB3, 0xAA, 0xB4, 0xD9]
      // CP949 bytes for "물리" = [0xB9, 0xB0, 0xB8, 0xAE]
      expect(
        BodockCp949Decoder.decodeCp949Only([0xB0, 0xA1, 0xB3, 0xAA, 0xB4, 0xD9]),
        '가나다',
      );
      expect(
        BodockCp949Decoder.decode([0xB9, 0xB0, 0xB8, 0xAE]),
        '물리',
      );
      // Latin-1 misdecoded CP949 repair
      final mojibake = String.fromCharCodes([0xB0, 0xA1, 0xB3, 0xAA, 0xB4, 0xD9]);
      expect(BodockCp949Decoder.repairMojibake(mojibake), '가나다');
    });

    test('parses high-school elective simultaneous group prefixes (A_물리, 동시B_화학)', () {
      final a = BodockComciganElectiveParser.parse('A_물리');
      expect(a.isSimultaneousGroup, isTrue);
      expect(a.groupPrefix, 'A');
      expect(a.subjectName, '물리');
      expect(a.displayLabel, '[A] 물리');

      final b = BodockComciganElectiveParser.parse('동시B_화학');
      expect(b.isSimultaneousGroup, isTrue);
      expect(b.groupPrefix, 'B');
      expect(b.subjectName, '화학');
      expect(b.displayLabel, '[B] 화학');

      final plain = BodockComciganElectiveParser.parse('수학');
      expect(plain.isSimultaneousGroup, isFalse);
      expect(plain.subjectName, '수학');
      expect(plain.displayLabel, '수학');
    });
  });

  group('3.3 Document Tools (PDF Annotator, PPT COM, Offline HWP->PDF, Textbook Cover)', () {
    test('round-trips .file.pen sidecar and pdf_completed_<hash> persistence', () async {
      final tmpDir = await Directory.systemTemp.createTemp('bodock_pdf_test_');
      addTearDown(() => tmpDir.delete(recursive: true));

      final pdfPath = '${tmpDir.path}${Platform.pathSeparator}lesson1.pdf';
      await File(pdfPath).writeAsBytes([0x25, 0x50, 0x44, 0x46]);

      final strokes = <int, List<BodockPdfStroke>>{
        1: [
          const BodockPdfStroke(
            points: [
              [0.1, 0.2],
              [0.5, 0.6],
            ],
            colorArgb: 0xFF3B82F6,
            strokeWidth: 4.0,
          ),
        ],
      };

      final savedFile = await BodockPdfAnnotatorService.saveSidecar(
        pdfPath: pdfPath,
        pageStrokes: strokes,
        currentPage: 1,
      );
      expect(await savedFile.exists(), isTrue);
      expect(savedFile.path.endsWith('.file.pen'), isTrue);

      final loaded = await BodockPdfAnnotatorService.loadSidecar(pdfPath);
      expect(loaded[1]?.length, 1);
      expect(loaded[1]!.first.colorArgb, 0xFF3B82F6);
      expect(loaded[1]!.first.points.length, 2);

      expect(await BodockPdfAnnotatorService.isPdfCompleted(pdfPath), isFalse);
      await BodockPdfAnnotatorService.setPdfCompleted(pdfPath, true);
      expect(await BodockPdfAnnotatorService.isPdfCompleted(pdfPath), isTrue);
    });

    test('BodockPowerPointBridge parses COM slide show state and navigates slides', () async {
      final commands = <String>[];
      final bridge = BodockPowerPointBridge(
        isWindowsOverride: true,
        processRunner: (exe, args) async {
          commands.add(args.last);
          if (args.last.contains('ConvertTo-Json')) {
            return ProcessResult(
              0,
              0,
              jsonEncode({
                'isRunning': true,
                'presentationName': '과학_1단원.pptx',
                'currentSlide': 3,
                'totalSlides': 18,
                'animationClickIndex': 2,
                'animationClickCount': 5,
              }),
              '',
            );
          }
          return ProcessResult(0, 0, 'OK\n', '');
        },
      );

      final state = await bridge.getSlideShowState();
      expect(state.isRunning, isTrue);
      expect(state.presentationName, '과학_1단원.pptx');
      expect(state.currentSlide, 3);
      expect(state.totalSlides, 18);
      expect(state.animationClickIndex, 2);

      expect(await bridge.nextSlide(), isTrue);
      expect(await bridge.previousSlide(), isTrue);
      expect(await bridge.gotoSlide(7), isTrue);
      expect(commands.any((c) => c.contains('GotoSlide(7)')), isTrue);
    });

    test('BodockDocumentConverter converts HWP to PDF offline via LibreOffice fallback', () async {
      final tmpDir = await Directory.systemTemp.createTemp('bodock_hwp_test_');
      addTearDown(() => tmpDir.delete(recursive: true));

      final hwpFile = File('${tmpDir.path}${Platform.pathSeparator}notice.hwp');
      await hwpFile.writeAsBytes([1, 2, 3, 4]);
      final expectedPdf = '${tmpDir.path}${Platform.pathSeparator}notice.pdf';

      final converter = BodockDocumentConverter(
        isWindowsOverride: false,
        processRunner: (exe, args) async {
          expect(exe, 'soffice');
          final outIdx = args.indexOf('--outdir');
          final targetDir = outIdx >= 0 && outIdx + 1 < args.length
              ? args[outIdx + 1]
              : tmpDir.path;
          await File('$targetDir${Platform.pathSeparator}notice.pdf').writeAsBytes([0x25, 0x50, 0x44, 0x46]);
          return ProcessResult(0, 0, 'converted', '');
        },
      );

      final outPath = await converter.convertHwpToPdf(
        hwpPath: hwpFile.path,
        outputDir: tmpDir.path,
      );
      expect(outPath, expectedPdf);

      await BodockDocumentConverter.setHwpCompleted(hwpFile.path, true);
      expect(await BodockDocumentConverter.isHwpCompleted(hwpFile.path), isTrue);
    });

    test('BodockTextbookCoverService binds and resolves subject covers (including elective prefix)', () async {
      await BodockTextbookCoverService.bindCover(
        subject: '물리',
        coverPathOrUrl: 'https://cdn.example.com/physics_cover.png',
      );
      final resolved = await BodockTextbookCoverService.resolveCoverForSubject(
        'A_물리',
      );
      expect(resolved, 'https://cdn.example.com/physics_cover.png');
    });
  });

  group('3.5 Legacy Boardest Migration Loader & After-School Sleep Scheduler', () {
    test('BoardestLegacyMigrationLoader migrates auth_* and bst_* once without overwriting', () async {
      SharedPreferences.setMockInitialValues({
        'bst_school_name': '서울보독고등학교',
        'bst_grade': '2',
        'bst_class_no': '5',
        'auth_teacher_email': 'teacher@school.kr',
        'auth_custom_flag': true,
        'bodock_school_name_v1': '기존보독학교', // must NOT be overwritten
      });

      final first = await BoardestLegacyMigrationLoader.runOnce();
      expect(first.executed, isTrue);
      expect(first.migratedKeys, isNotEmpty);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('bodock_school_name_v1'), '기존보독학교');
      expect(prefs.getString('bodock_grade_v1'), '2');
      expect(prefs.getString('bodock_class_no_v1'), '5');
      expect(prefs.getString('bodock_teacher_email_v1'), 'teacher@school.kr');
      expect(prefs.getBool('bodock_migrated_auth_custom_flag'), isTrue);

      final second = await BoardestLegacyMigrationLoader.runOnce();
      expect(second.executed, isFalse);
      expect(second.alreadyCompleted, isTrue);
    });

    test('BodockSleepScheduler computes weekday dismissal + delay and skips weekends', () async {
      BodockSleepAction? triggered;
      final scheduler = BodockSleepScheduler(
        clock: () => DateTime(2026, 12, 7, 17, 0), // Monday
        executor: (action) async {
          triggered = action;
          return true;
        },
      );
      await scheduler.configure(
        enabled: true,
        delayMinutesAfterDismissal: 20,
        lastPeriod: 7,
        action: BodockSleepAction.displayOff,
        timeSettings: const BodockTimeSettings(
          firstPeriodStart: '08:30',
          lessonDuration: 50,
          breakDuration: 10,
          lunchDuration: 60,
          lunchAfterPeriod: 4,
        ),
      );

      final monSleep = scheduler.computeSleepTimeForDate(DateTime(2026, 12, 7));
      expect(monSleep, isNotNull);
      // 7th period ends at 16:20, + 20m = 16:40 -> Monday 17:00 should trigger
      final satSleep = scheduler.computeSleepTimeForDate(DateTime(2026, 12, 5));
      expect(satSleep, isNull);

      final didFire = await scheduler.checkAndTriggerIfDue();
      expect(didFire, isTrue);
      expect(triggered, BodockSleepAction.displayOff);
      scheduler.dispose();
    });
  });

  group('Duplicate PenDock Removal & Floating Window Controller', () {
    test('hides legacy mod-board-tools and normalizes it to mod-pendock', () async {
      final manager = BodockModuleManager();
      expect(
        BodockModuleManager.hiddenLegacyModuleIds.contains('mod-board-tools'),
        isTrue,
      );
      expect(
        BodockModuleLauncher.normalizeModuleId('mod-board-tools'),
        'mod-pendock',
      );
      final found = manager.findModuleById('mod-board-tools');
      expect(found, isNotNull);
      expect(found!.id, 'mod-pendock');
    });

    test('BodockFloatingWindowController opens, moves, resizes, minimizes, and closes windows', () {
      final controller = BodockFloatingWindowController();
      const mod = BodockModuleManifest(
        id: 'mod-clock',
        name: 'ClockDock',
        version: '0.7.2.0',
        layer: BodockLayer.firstmod,
        entry: 'logic.js',
      );

      controller.openFloating(module: mod);
      expect(controller.windows.length, 1);
      final id = controller.windows.first.id;

      controller.moveWindow(id, const Offset(30, 40), const Size(1280, 720));
      expect(controller.windows.first.offset, const Offset(94, 104));

      controller.resizeWindow(id, const Offset(80, 60), const Size(1280, 720));
      expect(controller.windows.first.size, const Size(600, 500));

      controller.toggleMinimize(id);
      expect(controller.windows.first.minimized, isTrue);

      controller.closeWindow(id);
      expect(controller.hasWindows, isFalse);
      controller.dispose();
    });
  });
}
