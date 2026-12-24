import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _compileEncryptedFlutterBdm({
  required String moduleId,
  required String dartMainSource,
  String? masterKey,
}) {
  final pkgName = moduleId.replaceAll('-', '_');
  final compiler = Compiler()
    ..addPlugin(flutterEvalPlugin)
    ..addPlugin(const BodockEvalPlugin.compileOnly());
  final program = compiler.compile({
    pkgName: {'main.dart': dartMainSource},
  });
  final rawEvc = program.write().buffer.asUint8List();
  return BodockModuleCrypto.encrypt(
    plaintext: rawEvc,
    moduleId: moduleId,
    masterKey: masterKey,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BodockStandalonePolicy', () {
    test('rejects host-dependent system modules and legacy aliases', () {
      for (final id in const [
        'store',
        'sys-store',
        'auth',
        'sys-auth',
        'school',
        'sys-school',
        'neis',
        'sys-neis',
        'cloud-core',
        'sys-drive',
        'sys-rtdb',
        'class-messaging',
        'files-core',
        'scheduler',
        'pen-tools',
        'webview',
        'office-overlay',
        'oobe',
      ]) {
        final result = BodockStandalonePolicy.evaluateId(
          id,
          tier: BodockTier.system,
        );
        expect(
          result.eligible,
          isFalse,
          reason: '$id must be blocked from standalone execution',
        );
        expect(result.hostDependent, isTrue);
        expect(result.reason, isNotEmpty);
      }
    });

    test('allows detachable viewer modules (tbp-viewer, pdf-viewer) and non-system BDM modules', () {
      for (final id in const [
        'tbp-viewer',
        'sys-tbp',
        'pdf-viewer',
        'sys-pdf',
      ]) {
        final result = BodockStandalonePolicy.evaluateId(
          id,
          tier: BodockTier.system,
        );
        expect(result.eligible, isTrue, reason: '$id must be standalone-eligible');
        expect(result.detachableViewer, isTrue);
        expect(result.hostDependent, isFalse);
      }

      for (final entry in const [
        ('clock', BodockTier.first),
        ('memo', BodockTier.first),
        ('community-calc', BodockTier.second),
        ('custom-web-tool', BodockTier.third),
      ]) {
        final result = BodockStandalonePolicy.evaluateId(
          entry.$1,
          tier: entry.$2,
        );
        expect(result.eligible, isTrue);
        expect(result.hostDependent, isFalse);
      }
    });

    test('respects explicit manifest standalone=false override', () {
      const manifest = BodockModuleManifest(
        id: 'clock',
        name: 'Clock',
        version: '1.0.0',
        layer: BodockLayer.firstmod,
        entry: 'package:clock/main.dart',
        raw: {'standalone': false},
      );
      final result = BodockStandalonePolicy.evaluate(manifest);
      expect(result.eligible, isFalse);
      expect(result.reason, contains('standalone=false'));
    });
  });

  group('Common BodockHostApi (Bo-dock Host vs Standalone Host)', () {
    test('BodockStandaloneHostApi serves school, timetable, cloud, TBP, and PDF fallbacks', () async {
      final openedTextbooks = <Map<String, dynamic>>[];
      final openedPdfs = <Map<String, dynamic>>[];

      final api = BodockStandaloneHostApi(
        config: BodockStandaloneHostConfig(
          useInMemoryStorage: true,
          schoolProfile: const {
            'schoolId': 'seoul-high',
            'schoolName': '서울고등학교',
            'grade': 2,
            'classNo': 5,
          },
          timetable: const {
            'days': ['월', '화', '수', '목', '금'],
            'periods': [
              {'period': 1, 'subject': '수학'},
              {'period': 2, 'subject': '영어'},
            ],
          },
          cloudFiles: const [
            {'id': 'f1', 'name': 'math_unit1.pdf', 'folder': 'bst-save'},
          ],
          textbooks: const [
            {
              'id': 'tbp_math_1',
              'name': '공통수학1.tbp',
              'url': 'https://example.edu/tbp/math1',
            },
          ],
          onOpenTextbook: (params) {
            openedTextbooks.add(params);
            return {'ok': true, 'opened': params['id']};
          },
          onOpenPdf: (params) {
            openedPdfs.add(params);
            return {'ok': true, 'openedPath': params['path']};
          },
        ),
      );

      expect(api.hostMode, BodockHostMode.standalone);

      // School
      final profile = await api.school.getProfile();
      expect(profile['schoolName'], '서울고등학교');
      expect(profile['origin'], 'standalone');

      final updatedProfile = await api.school.setProfile({
        'schoolName': '보독고등학교',
        'grade': 3,
      });
      expect(updatedProfile['ok'], isTrue);
      expect((await api.school.getProfile())['schoolName'], '보독고등학교');

      final lookup = await api.school.lookupSchool('seoul-high');
      expect(lookup['found'], isTrue);

      final bell = await api.school.getBellSchedule();
      expect(bell['ok'], isTrue);
      expect(bell['origin'], 'standalone');

      final meal = await api.school.getMeal();
      expect(meal['ok'], isTrue);
      expect(meal['origin'], 'standalone');

      // Timetable
      final tt = await api.timetable.getTimetable();
      expect(tt['ok'], isTrue);
      expect(tt['origin'], 'standalone');
      expect(tt['grade'], 3);
      expect((tt['periods'] as List).length, 2);

      final slot = await api.timetable.getCurrentSlot();
      expect(slot['ok'], isTrue);
      expect(slot['origin'], 'standalone');

      // Cloud (files + TBP link CRUD + RTDB fallback)
      final files = await api.cloud.listFiles();
      expect(files.length, 1);
      expect(files.first['name'], 'math_unit1.pdf');

      final savedLink = await api.cloud.saveTbpLink({
        'id': 'tbp_link_1',
        'title': '물리학1',
        'url': 'https://textbook.example.edu/phy1',
      });
      expect(savedLink['ok'], isTrue);
      expect((await api.cloud.listTbpLinks()).length, 1);

      final updatedLink = await api.cloud.updateTbpLink({
        'id': 'tbp_link_1',
        'title': '물리학1 개정판',
      });
      expect(updatedLink['ok'], isTrue);
      expect(updatedLink['file']['name'], '물리학1 개정판.tbp');

      final deletedLink = await api.cloud.deleteTbpLink({'id': 'tbp_link_1'});
      expect(deletedLink['ok'], isTrue);
      expect(deletedLink['removed'], isTrue);

      await api.cloud.rtdbSet('rooms/class1/note', {'text': 'hello'});
      expect(await api.cloud.rtdbGet('rooms/class1/note'), {'text': 'hello'});

      // TBP
      final textbooks = await api.tbp.listTextbooks();
      expect(textbooks.length, 1);
      final openTbpRes = await api.tbp.openTextbook({'id': 'tbp_math_1'});
      expect(openTbpRes['ok'], isTrue);
      expect(openedTextbooks.length, 1);

      // PDF
      final openPdfRes = await api.pdf.openPdf({'path': '/tmp/sample.pdf'});
      expect(openPdfRes['ok'], isTrue);
      expect(openedPdfs.length, 1);

      final saveAnn = await api.pdf.saveAnnotations(
        '/tmp/sample.pdf',
        {
          '1': [
            {
              'points': [
                [0.1, 0.2],
                [0.3, 0.4],
              ],
              'color': 0xFFEF4444,
              'width': 3.5,
            },
          ],
        },
        currentPage: 1,
      );
      expect(saveAnn['ok'], isTrue);
      final loadedAnn = await api.pdf.loadAnnotations('/tmp/sample.pdf');
      expect((loadedAnn['pages'] as Map)['1'], isA<List>());
    });

    test('BodockKernelHostApi and BodockStandaloneHostApi share identical dispatcher contract', () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      expect(manager.hostApi.hostMode, BodockHostMode.bodockHost);

      final kernelDispatcher = BodockHostApiDispatcher(manager.hostApi);
      final standaloneDispatcher = BodockHostApiDispatcher(
        BodockStandaloneHostApi(
          config: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        ),
      );

      final kernelHostInfo = jsonDecode(
        (await kernelDispatcher.handleBridgeIpc('host.getMode', '{}'))!,
      ) as Map<String, dynamic>;
      final standaloneHostInfo = jsonDecode(
        (await standaloneDispatcher.handleBridgeIpc('host.getMode', '{}'))!,
      ) as Map<String, dynamic>;

      expect(kernelHostInfo['hostMode'], 'bodock');
      expect(kernelHostInfo['standalone'], isFalse);
      expect(standaloneHostInfo['hostMode'], 'standalone');
      expect(standaloneHostInfo['standalone'], isTrue);

      final kernelSchool = jsonDecode(
        (await kernelDispatcher.handleBridgeIpc('school.getProfile', '{}'))!,
      ) as Map<String, dynamic>;
      final standaloneSchool = jsonDecode(
        (await standaloneDispatcher.handleBridgeIpc('school.getProfile', '{}'))!,
      ) as Map<String, dynamic>;

      expect(kernelSchool['ok'], isTrue);
      expect(standaloneSchool['ok'], isTrue);
      expect(kernelSchool['data'], isA<Map>());
      expect(standaloneSchool['data'], isA<Map>());

      final kernelPdf = jsonDecode(
        (await kernelDispatcher.handleBridgeIpc('pdf-viewer.status', '{}'))!,
      ) as Map<String, dynamic>;
      final standalonePdf = jsonDecode(
        (await standaloneDispatcher.handleBridgeIpc('pdf-viewer.status', '{}'))!,
      ) as Map<String, dynamic>;

      expect(kernelPdf['ok'], isTrue);
      expect(standalonePdf['ok'], isTrue);
    });
  });

  group('Standalone BDM + bodock_kernel Execution', () {
    testWidgets('runs detached tbp-viewer.flutter.BDM with standalone host APIs', (
      tester,
    ) async {
      final openedTbp = <Map<String, dynamic>>[];
      final bdmBytes = _compileEncryptedFlutterBdm(
        moduleId: 'tbp-viewer',
        dartMainSource: '''
import 'package:flutter/material.dart';
import 'package:bodock_root/bridge.dart';

Future<String> fetchHostSummary() async {
  final hostMode = await bodockCall('ipc.call', '{"channel":"host.getMode","payload":"{}"}');
  final school = await bodockCall('ipc.call', '{"channel":"school.getProfile","payload":"{}"}');
  final tt = await bodockCall('ipc.call', '{"channel":"timetable.getTimetable","payload":"{}"}');
  final tbp = await bodockCall('ipc.call', '{"channel":"tbp-viewer.openTextbook","payload":{"id":"tbp_01","title":"수학1"}}');
  return hostMode + '|' + school + '|' + tt + '|' + tbp;
}

Widget buildRoot() {
  return const Center(child: Text('TBP_VIEWER_STANDALONE_RENDERED'));
}
''',
      );

      late BodockStandaloneMountResult mountedResult;
      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            bdmBytes,
            fileName: 'tbp-viewer.flutter.BDM',
          ),
          hostConfig: BodockStandaloneHostConfig(
            useInMemoryStorage: true,
            schoolProfile: const {'schoolName': '단독실행중학교'},
            timetable: const {
              'days': ['월'],
              'periods': [
                {'period': 1, 'subject': '국어'},
              ],
            },
            onOpenTextbook: (params) {
              openedTbp.add(params);
              return {'ok': true, 'openedId': params['id']};
            },
          ),
          onMounted: (m) => mountedResult = m,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('TBP_VIEWER_STANDALONE_RENDERED'), findsOneWidget);
      expect(mountedResult.moduleId, 'tbp-viewer');
      expect(mountedResult.eligibility.detachableViewer, isTrue);

      final execRes = await mountedResult.evcRuntime.executeFunction(
        moduleId: 'tbp-viewer',
        libraryUri: 'package:tbp_viewer/main.dart',
        functionName: 'fetchHostSummary',
      );
      expect(execRes.ok, isTrue, reason: execRes.error);
      final summary = await (execRes.value as Future<dynamic>);
      expect(summary.toString(), contains('"standalone":true'));
      expect(summary.toString(), contains('단독실행중학교'));
      expect(summary.toString(), contains('국어'));
      expect(summary.toString(), contains('tbp_01'));
      expect(openedTbp.length, 1);
    });

    testWidgets('runs detached pdf-viewer.flutter.BDM directly from a local .BDM file', (
      tester,
    ) async {
      final tempDir = Directory.systemTemp.createTempSync('bodock_standalone_pdf_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final bdmBytes = _compileEncryptedFlutterBdm(
        moduleId: 'pdf-viewer',
        dartMainSource: '''
import 'package:flutter/material.dart';

Widget buildRoot() {
  return const Center(child: Text('PDF_VIEWER_FROM_FILE_OK'));
}
''',
      );

      final bdmFile = File(
        '${tempDir.path}${Platform.pathSeparator}pdf-viewer.flutter.BDM',
      );
      bdmFile.writeAsBytesSync(bdmBytes, flush: true);

      final loadedBytes = await tester.runAsync(
        () => BodockStandaloneBdmSource.file(bdmFile.path).loadBytes(),
      );
      expect(loadedBytes, equals(bdmBytes));

      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            loadedBytes!,
            fileName: bdmFile.path,
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PDF_VIEWER_FROM_FILE_OK'), findsOneWidget);
      expect(find.text('PDF 뷰어'), findsOneWidget);
    });

    testWidgets('mounts .web.BDM ZIP archive in BodockStandaloneApp via onOpenWebView', (
      tester,
    ) async {
      final archive = Archive()
        ..addFile(
          ArchiveFile(
            'index.html',
            utf8.encode('<html><body>Web Standalone OK</body></html>').length,
            utf8.encode('<html><body>Web Standalone OK</body></html>'),
          ),
        );
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

      String? capturedHtml;
      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            zipBytes,
            fileName: 'sample-tool.web.BDM',
            encrypted: false,
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onOpenWebView: (html, url, moduleId) {
            capturedHtml = html;
            return Center(child: Text('WEB_VIEW:$moduleId'));
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('WEB_VIEW:sample-tool'), findsOneWidget);
      expect(capturedHtml, contains('Web Standalone OK'));
    });

    testWidgets('blocks host-dependent auth.sys.BDM cleanly in BodockStandaloneApp', (
      tester,
    ) async {
      await tester.pumpWidget(
        BodockStandaloneApp(
          source: BodockStandaloneBdmSource.bytes(
            Uint8List.fromList(const [1, 2, 3, 4]),
            fileName: 'auth.sys.BDM',
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('호스트 의존 시스템 모듈(auth)'), findsOneWidget);
    });
  });
}
