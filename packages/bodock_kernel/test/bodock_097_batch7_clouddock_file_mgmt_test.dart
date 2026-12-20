import 'dart:convert';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestCloudManager extends BodockModuleManager {
  _TestCloudManager({
    super.driveWriteService,
    this.connected = true,
  });

  final bool connected;
  final List<String> openedNativePaths = <String>[];
  final List<String> openedExternalUrls = <String>[];

  @override
  bool get cloudConnected => connected;

  @override
  String get teacherEmail => connected ? 'teacher@school.kr' : '';

  @override
  String get teacherDriveToken => connected ? 'tok_test_drive' : '';

  @override
  Future<bool> openNativeFile(String localPath) async {
    openedNativePaths.add(localPath);
    return true;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    openedExternalUrls.add(url);
    return true;
  }
}

const BodockModuleManifest _kCloudMod = BodockModuleManifest(
  id: 'mod-cloud',
  name: 'CloudDock',
  version: '2.0.0',
  layer: BodockLayer.firstmod,
  entry: 'cloud.flutter.BDM',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockIntegratedModuleView.debugForceWebCloudFileOps = null;
  });

  tearDown(() {
    BodockIntegratedModuleView.debugForceWebCloudFileOps = null;
  });

  group('BodockDriveWriteService.renameFile & sys-drive renameFile IPC', () {
    test('renameFile sends Drive PATCH files.update(name) and recovers on 401',
        () async {
      var patchAttempts = 0;
      Uri? lastUri;
      Map<String, dynamic>? lastBody;
      final authHeaders = <String>[];

      final client = MockClient((request) async {
        if (request.method == 'PATCH') {
          patchAttempts++;
          lastUri = request.url;
          lastBody = jsonDecode(request.body) as Map<String, dynamic>;
          authHeaders.add(request.headers['Authorization'] ?? '');
          if (patchAttempts == 1) {
            return http.Response('{"error":"unauthorized"}', 401);
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'id': 'drv_42',
                'name': '새이름_자료.pdf',
                'mimeType': 'application/pdf',
              }),
            ),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });

      final service = BodockDriveWriteService(
        httpClient: client,
        customRefresher: (rt) async => const BodockTokenRefreshResult(
          accessToken: 'fresh_token_99',
        ),
      );

      String? refreshedTo;
      final res = await service.renameFile(
        fileId: 'drv_42',
        newName: '새이름_자료.pdf',
        accessToken: 'expired_token_1',
        refreshToken: 'refresh_tok',
        onTokenRefreshed: (r) async => refreshedTo = r.accessToken,
      );

      expect(res.ok, isTrue);
      expect(res.fileId, 'drv_42');
      expect(res.name, '새이름_자료.pdf');
      expect(res.mimeType, 'application/pdf');
      expect(patchAttempts, 2);
      expect(authHeaders, ['Bearer expired_token_1', 'Bearer fresh_token_99']);
      expect(refreshedTo, 'fresh_token_99');
      expect(lastUri?.path, '/drive/v3/files/drv_42');
      expect(lastUri?.queryParameters['fields'], 'id,name,mimeType');
      expect(lastBody, {'name': '새이름_자료.pdf'});
    });

    test('sys-drive renameFile IPC validates token/params and delegates to Drive API',
        () async {
      final client = MockClient((request) async {
        expect(request.method, 'PATCH');
        expect(request.url.path, '/drive/v3/files/file_abc');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'id': 'file_abc',
              'name': body['name'],
              'mimeType': 'application/pdf',
            }),
          ),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final disconnected = BodockModuleManager(
        driveWriteService: BodockDriveWriteService(httpClient: client),
      );
      addTearDown(disconnected.dispose);
      final noTok = await disconnected.syscalls.ipcCall(
        'sys-drive',
        'renameFile',
        {'fileId': 'file_abc', 'newName': 'renamed.pdf'},
      ) as Map;
      expect(noTok['ok'], isFalse);

      final connected = _TestCloudManager(
        driveWriteService: BodockDriveWriteService(httpClient: client),
      );
      addTearDown(connected.dispose);

      final missingName = await connected.syscalls.ipcCall(
        'sys-drive',
        'renameFile',
        {
          'accessToken': 'tok_test_drive',
          'fileId': 'file_abc',
          'newName': '   ',
        },
      ) as Map;
      expect(missingName['ok'], isFalse);

      final okRes = await connected.syscalls.ipcCall(
        'sys-drive',
        'renameFile',
        {
          'accessToken': 'tok_test_drive',
          'fileId': 'file_abc',
          'newName': '수업자료_최종.pdf',
        },
      ) as Map;
      expect(okRes['ok'], isTrue);
      expect(okRes['fileId'], 'file_abc');
      expect(okRes['name'], '수업자료_최종.pdf');
    });
  });

  group('CloudDock non-TBP Drive file management UI', () {
    testWidgets(
      'Desktop: download, upload, rename, and delete non-TBP files while preserving TBP row actions',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manager = _TestCloudManager();
        addTearDown(manager.dispose);

        await manager.syscalls.ipcCall(
          'sys-cloud',
          'saveTbpLink',
          const <String, dynamic>{
            'title': '국어 교과서',
            'url': 'https://s3.ap-northeast-2.amazonaws.com/example/kor.html',
          },
        );
        final savedTbpRes = await manager.syscalls.ipcCall(
          'sys-cloud',
          'listSavedTbpLinks',
          const <String, dynamic>{},
        ) as Map;
        final tbpId =
            ((savedTbpRes['files'] as List).first as Map)['id'] as String;

        final remoteFiles = <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'drv_pdf_1',
            'name': '1단원_수업자료.pdf',
            'mimeType': 'application/pdf',
            'webViewLink': 'https://drive.google.com/file/d/drv_pdf_1/view',
          },
        ];

        final ipcCalls = <(String, Map<String, dynamic>)>[];
        manager.syscalls.registerService('sys-drive', (method, params) async {
          ipcCalls.add((method, Map<String, dynamic>.from(params)));
          switch (method) {
            case 'listFiles':
              return <String, dynamic>{
                'ok': true,
                'origin': 'drive',
                'files': remoteFiles
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList(),
              };
            case 'downloadFile':
              return <String, dynamic>{
                'ok': true,
                'localPath': '/tmp/bodock_cache/drv_pdf_1_1단원_수업자료.pdf',
              };
            case 'uploadFile':
              final name = params['name']?.toString() ?? 'uploaded.bin';
              remoteFiles.add(<String, dynamic>{
                'id': 'drv_up_2',
                'name': name,
                'mimeType':
                    params['mimeType']?.toString() ?? 'application/octet-stream',
              });
              return <String, dynamic>{
                'ok': true,
                'id': 'drv_up_2',
                'fileId': 'drv_up_2',
                'name': name,
              };
            case 'renameFile':
              final id = params['fileId']?.toString() ?? '';
              final nextName = params['newName']?.toString() ?? '';
              for (final f in remoteFiles) {
                if (f['id'] == id) f['name'] = nextName;
              }
              return <String, dynamic>{
                'ok': true,
                'id': id,
                'fileId': id,
                'name': nextName,
              };
            case 'deleteFile':
              final id = params['fileId']?.toString() ?? '';
              remoteFiles.removeWhere((f) => f['id'] == id);
              return <String, dynamic>{
                'ok': true,
                'deletedFileIds': [id],
              };
            default:
              return <String, dynamic>{'ok': true};
          }
        });

        manager.debugPickLocalFile = () async => BodockPickedFile(
              name: '새_활동지.pdf',
              bytes: Uint8List.fromList(utf8.encode('%PDF-1.4 sample')),
            );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockModuleView(manager: manager, module: _kCloudMod),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // TBP row preserves its own edit/delete buttons and has no Drive row buttons.
        expect(find.byKey(Key('bodock_tbp_edit_button_$tbpId')), findsOneWidget);
        expect(
          find.byKey(Key('bodock_tbp_delete_button_$tbpId')),
          findsOneWidget,
        );
        expect(
          find.byKey(Key('bodock_cloud_file_download_button_$tbpId')),
          findsNothing,
        );

        // Non-TBP Drive row exposes download, rename, and delete buttons (no TBP buttons).
        expect(
          find.byKey(const Key('bodock_cloud_file_download_button_drv_pdf_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('bodock_cloud_file_rename_button_drv_pdf_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('bodock_cloud_file_delete_button_drv_pdf_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('bodock_tbp_edit_button_drv_pdf_1')),
          findsNothing,
        );

        // 1) Download
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_download_button_drv_pdf_1')),
        );
        await tester.pumpAndSettle();
        expect(
          ipcCalls.any(
            (c) => c.$1 == 'downloadFile' && c.$2['fileId'] == 'drv_pdf_1',
          ),
          isTrue,
        );
        expect(
          manager.openedNativePaths,
          ['/tmp/bodock_cache/drv_pdf_1_1단원_수업자료.pdf'],
        );

        // 2) Upload
        await tester.tap(find.byKey(const Key('bodock_cloud_upload_button')));
        await tester.pumpAndSettle();
        final uploadCall = ipcCalls.firstWhere((c) => c.$1 == 'uploadFile');
        expect(uploadCall.$2['name'], '새_활동지.pdf');
        expect(uploadCall.$2['folder'], 'bst-save');
        expect(uploadCall.$2['mimeType'], 'application/pdf');
        expect(find.text('새_활동지.pdf'), findsOneWidget);

        // 3) Rename
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_rename_button_drv_pdf_1')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bodock_rename_drive_file_dialog')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('bodock_drive_file_rename_input')),
          '1단원_수정본.pdf',
        );
        await tester.tap(
          find.byKey(const Key('bodock_drive_file_rename_save_button')),
        );
        await tester.pumpAndSettle();
        expect(
          ipcCalls.any(
            (c) =>
                c.$1 == 'renameFile' &&
                c.$2['fileId'] == 'drv_pdf_1' &&
                c.$2['newName'] == '1단원_수정본.pdf',
          ),
          isTrue,
        );
        expect(find.text('1단원_수정본.pdf'), findsOneWidget);

        // 4) Delete
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_delete_button_drv_pdf_1')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('bodock_delete_drive_file_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('bodock_drive_file_confirm_delete_button')),
        );
        await tester.pumpAndSettle();
        expect(
          ipcCalls.any(
            (c) => c.$1 == 'deleteFile' && c.$2['fileId'] == 'drv_pdf_1',
          ),
          isTrue,
        );
        expect(find.text('1단원_수정본.pdf'), findsNothing);
        // TBP row remains untouched.
        expect(find.text('국어 교과서.tbp'), findsOneWidget);
      },
    );

    testWidgets(
      'Web & disconnected guards: upload shows notice; web download opens webViewLink or shows notice',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // A) Disconnected desktop: upload button shows connection notice.
        final disconnected = _TestCloudManager(connected: false);
        addTearDown(disconnected.dispose);
        var uploadCalls = 0;
        disconnected.syscalls.registerService('sys-drive', (method, _) async {
          if (method == 'uploadFile') uploadCalls++;
          return <String, dynamic>{'ok': true};
        });

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('disconnected_cloud_app'),
            home: Scaffold(
              body: BodockModuleView(
                key: const ValueKey('disconnected_cloud_view'),
                manager: disconnected,
                module: _kCloudMod,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bodock_cloud_upload_button')));
        await tester.pumpAndSettle();
        expect(uploadCalls, 0);
        expect(
          find.text('Google Drive 연결 후 파일을 업로드할 수 있습니다.'),
          findsOneWidget,
        );

        // B) Web connected: upload blocked; download opens webViewLink when available.
        BodockIntegratedModuleView.debugForceWebCloudFileOps = true;
        final webManager = _TestCloudManager(connected: true);
        addTearDown(webManager.dispose);

        var downloadCalls = 0;
        webManager.syscalls.registerService('sys-drive', (method, _) async {
          if (method == 'listFiles') {
            return <String, dynamic>{
              'ok': true,
              'origin': 'drive',
              'files': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'web_f1',
                  'name': '공유문서.pdf',
                  'mimeType': 'application/pdf',
                  'webViewLink': 'https://drive.google.com/file/d/web_f1/view',
                },
                <String, dynamic>{
                  'id': 'web_f2',
                  'name': '로컬전용.bin',
                  'mimeType': 'application/octet-stream',
                },
              ],
            };
          }
          if (method == 'downloadFile') downloadCalls++;
          if (method == 'uploadFile') uploadCalls++;
          return <String, dynamic>{'ok': true};
        });

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('web_cloud_app'),
            home: Scaffold(
              body: BodockModuleView(
                key: const ValueKey('web_cloud_view'),
                manager: webManager,
                module: _kCloudMod,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Web upload guidance
        await tester.tap(find.byKey(const Key('bodock_cloud_upload_button')));
        await tester.pumpAndSettle();
        expect(uploadCalls, 0);
        expect(
          find.textContaining('웹 환경에서는 로컬 파일 업로드를 지원하지 않습니다'),
          findsOneWidget,
        );

        // Web download with webViewLink -> opens external URL + guidance
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_download_button_web_f1')),
        );
        await tester.pumpAndSettle();
        expect(downloadCalls, 0);
        expect(
          webManager.openedExternalUrls,
          ['https://drive.google.com/file/d/web_f1/view'],
        );

        // Web download without webViewLink -> desktop-only guidance
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_download_button_web_f2')),
        );
        await tester.pumpAndSettle();
        expect(downloadCalls, 0);
        expect(
          find.textContaining('웹 환경에서는 직접 다운로드를 지원하지 않습니다'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Web guard SnackBar renders with 4s duration even without an ancestor flutter/material ScaffoldMessenger (material_ui host)',
      (tester) async {
        BodockIntegratedModuleView.debugForceWebCloudFileOps = true;
        final webManager = _TestCloudManager(connected: true);
        addTearDown(webManager.dispose);

        var uploadCalls = 0;
        var downloadCalls = 0;
        webManager.syscalls.registerService('sys-drive', (method, _) async {
          if (method == 'listFiles') {
            return <String, dynamic>{
              'ok': true,
              'origin': 'drive',
              'files': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'web_no_ms_f1',
                  'name': '공유자료.pdf',
                  'mimeType': 'application/pdf',
                  'webViewLink': 'https://drive.google.com/file/d/web_no_ms_f1/view',
                },
                <String, dynamic>{
                  'id': 'web_no_ms_f2',
                  'name': '로컬전용.bin',
                  'mimeType': 'application/octet-stream',
                },
              ],
            };
          }
          if (method == 'uploadFile') uploadCalls++;
          if (method == 'downloadFile') downloadCalls++;
          return <String, dynamic>{'ok': true};
        });

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // Host inside WidgetsApp (no flutter/material ScaffoldMessenger ancestor),
        // matching apps/bodock_class which uses package:material_ui's MaterialApp.
        await tester.pumpWidget(
          WidgetsApp(
            key: const ValueKey('no_material_messenger_app'),
            color: const Color(0xFF000000),
            pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
                PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, _, __) => builder(context),
            ),
            home: BodockModuleView(
              key: const ValueKey('web_cloud_no_messenger_view'),
              manager: webManager,
              module: _kCloudMod,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Upload button -> web guard SnackBar (4s duration)
        await tester.tap(find.byKey(const Key('bodock_cloud_upload_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(uploadCalls, 0);
        expect(
          find.text('웹 환경에서는 로컬 파일 업로드를 지원하지 않습니다. 데스크탑 앱을 이용해 주세요.'),
          findsOneWidget,
        );
        final uploadSnack = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(uploadSnack.duration, const Duration(seconds: 4));

        // Still visible at ~2.3s, dismissed after >4.5s
        await tester.pump(const Duration(seconds: 2));
        expect(
          find.text('웹 환경에서는 로컬 파일 업로드를 지원하지 않습니다. 데스크탑 앱을 이용해 주세요.'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);

        // 2) Download button with webViewLink -> opens external URL + SnackBar
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_download_button_web_no_ms_f1')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(downloadCalls, 0);
        expect(
          webManager.openedExternalUrls,
          ['https://drive.google.com/file/d/web_no_ms_f1/view'],
        );
        expect(
          find.text('웹 환경에서는 외부 링크로 열기를 안내합니다.'),
          findsOneWidget,
        );
        final linkSnack = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(linkSnack.duration, const Duration(seconds: 4));

        // 3) Download button without webViewLink -> desktop-only SnackBar
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_download_button_web_no_ms_f2')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(downloadCalls, 0);
        expect(
          find.text('웹 환경에서는 직접 다운로드를 지원하지 않습니다. 데스크탑 앱을 이용해 주세요.'),
          findsOneWidget,
        );

        // 4) Non-TBP row tap without webViewLink -> desktop-only SnackBar
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('bodock_cloud_file_row_web_no_ms_f2')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.text('웹 환경에서는 직접 다운로드를 지원하지 않습니다. 데스크탑 앱을 이용해 주세요.'),
          findsOneWidget,
        );
      },
    );
  });
}
