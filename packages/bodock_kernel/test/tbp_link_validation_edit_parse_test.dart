import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('B-5: BodockTbpLink URL validation', () {
    test('rejects double-pasted and malformed URLs', () {
      const invalidUrls = <String>[
        '',
        '   ',
        'http://127.0.hhttp://127.0.0.1:8123/a.html0.1:8123/a.html',
        'https://example.com/a b.html',
        'https://example.com/\nfoo',
        'http://127.0.0.999:8123/a.html',
        'http://127.0.1:8123/a.html',
        'http://example.com:/a.html',
        'http://example.com:99999/a.html',
        'http://singlelabel/a.html',
        'http://user:pass@example.com/a.html',
        'javascript:alert(1)',
        'file:///C:/textbook/index.html',
      ];
      for (final url in invalidUrls) {
        expect(
          BodockTbpLink.isValidTbpUrl(url),
          isFalse,
          reason: 'Expected invalid URL to be rejected: $url',
        );
      }
    });

    test('accepts valid http(s) DNS, localhost, IPv4, and IPv6 URLs', () {
      const validUrls = <String>[
        'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
        'http://127.0.0.1:8123/a.html',
        'http://localhost:8080/textbook/index.html',
        'http://[::1]:8123/index.html',
        'https://example.com/viewer?redirect=https://other.example.com/p',
      ];
      for (final url in validUrls) {
        expect(
          BodockTbpLink.isValidTbpUrl(url),
          isTrue,
          reason: 'Expected valid URL to be accepted: $url',
        );
      }
    });
  });

  group('B-5: BodockTbpLink copyWith & updateTbpLink nullable clearing', () {
    test('copyWith clears localPath and pageTurnMode when flags are true', () {
      const original = BodockTbpLink(
        id: 'tbp_1',
        title: '국어',
        url: 'https://example.com/a.html',
        createdAtMs: 1000,
        localPath: 'C:/books/a.tbp',
        pageTurnMode: 'double',
      );

      final preserved = original.copyWith(title: '국어 2');
      expect(preserved.localPath, 'C:/books/a.tbp');
      expect(preserved.pageTurnMode, 'double');

      final cleared = original.copyWith(
        clearLocalPath: true,
        clearPageTurnMode: true,
      );
      expect(cleared.localPath, isNull);
      expect(cleared.pageTurnMode, isNull);
    });

    test('updateTbpLink IPC clears localPath & pageTurnMode when sent empty',
        () async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      final saveRes = await manager.syscalls.ipcCall(
        'sys-cloud',
        'saveTbpLink',
        <String, dynamic>{
          'title': '수학',
          'url': 'https://example.com/math.html',
          'localPath': '/tmp/math.tbp',
          'pageTurnMode': 'single',
        },
      );
      expect((saveRes as Map)['ok'], isTrue);
      final savedFile = saveRes['file'] as Map;
      final savedId = savedFile['id'] as String;
      expect(savedFile['localPath'], '/tmp/math.tbp');
      expect(savedFile['pageTurnMode'], 'single');

      // Omitting keys preserves existing values.
      final preserveRes = await manager.syscalls.ipcCall(
        'sys-cloud',
        'updateTbpLink',
        <String, dynamic>{
          'id': savedId,
          'title': '수학 수정',
          'url': 'https://example.com/math2.html',
        },
      );
      expect((preserveRes as Map)['ok'], isTrue);
      expect((preserveRes['file'] as Map)['localPath'], '/tmp/math.tbp');
      expect((preserveRes['file'] as Map)['pageTurnMode'], 'single');

      // Explicitly passing empty strings clears them to null.
      final clearRes = await manager.syscalls.ipcCall(
        'sys-cloud',
        'updateTbpLink',
        <String, dynamic>{
          'id': savedId,
          'title': '수학 초기화',
          'url': 'https://example.com/math2.html',
          'localPath': '',
          'pageTurnMode': '',
        },
      );
      expect((clearRes as Map)['ok'], isTrue);
      final clearedFile = clearRes['file'] as Map;
      expect(clearedFile.containsKey('localPath'), isFalse);
      expect(clearedFile.containsKey('pageTurnMode'), isFalse);
    });
  });

  group('B-5: BodockTbpLink.fromJson missing id fallback', () {
    test('generates distinct deterministic IDs when id and createdAt are absent',
        () {
      final rawJson = jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{
          'title': '교과서 A',
          'url': 'https://example.com/a.html',
        },
        <String, dynamic>{
          'title': '교과서 B',
          'url': 'https://example.com/b.html',
        },
      ]);

      final firstPass = BodockTbpLink.decodeList(rawJson);
      final secondPass = BodockTbpLink.decodeList(rawJson);

      expect(firstPass, hasLength(2));
      expect(firstPass[0].id, isNot('tbp_0'));
      expect(firstPass[1].id, isNot('tbp_0'));
      expect(firstPass[0].id, isNot(firstPass[1].id));
      expect(firstPass[0].id, secondPass[0].id);
      expect(firstPass[1].id, secondPass[1].id);
    });
  });

  group('B-5: CloudDock TBP dialog pre-save URL validation', () {
    testWidgets('shows error SnackBar and does not save malformed URL',
        (tester) async {
      final manager = BodockModuleManager();
      addTearDown(manager.dispose);

      const cloudMod = BodockModuleManifest(
        id: 'mod-cloud',
        name: 'CloudDock',
        version: '2.0.0',
        layer: BodockLayer.firstmod,
        entry: 'cloud.flutter.BDM',
      );

      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockModuleView(
              manager: manager,
              module: cloudMod,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final addBtn = find.byKey(const Key('bodock_cloud_add_tbp_button'));
      expect(addBtn, findsOneWidget);
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('bodock_add_tbp_dialog')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('bodock_tbp_title_input')),
        '잘못된 링크',
      );
      await tester.enterText(
        find.byKey(const Key('bodock_tbp_url_input')),
        'http://127.0.hhttp://127.0.0.1:8123/a.html0.1:8123/a.html',
      );
      await tester.tap(find.byKey(const Key('bodock_tbp_save_button')));
      await tester.pumpAndSettle();

      expect(find.text('유효한 http(s) TBP 링크를 입력해 주세요.'), findsOneWidget);

      final listRes = await manager.syscalls.ipcCall(
        'sys-cloud',
        'listFiles',
        <String, dynamic>{'folder': 'bst-textbookpro'},
      );
      final files = ((listRes as Map)['files'] as List)
          .cast<Map<String, dynamic>>();
      expect(files.any((f) => (f['name'] ?? '').toString().contains('잘못된 링크')), isFalse);
    });
  });
}
