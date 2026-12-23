import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockTbpCreatorDialog URL scheme normalization & picker error guard', () {
    testWidgets(
      'accepts uppercase HTTPS:// URL without double-prepending https://',
      (tester) async {
        final tmpDir = Directory.systemTemp.createTempSync('tbp_creator_upper_');
        addTearDown(() {
          if (tmpDir.existsSync()) {
            tmpDir.deleteSync(recursive: true);
          }
        });

        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        BodockTbpCreateResult? created;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    created = await showDialog<BodockTbpCreateResult>(
                      context: context,
                      builder: (_) => BodockTbpCreatorDialog(
                        initialTitle: '수학 3학년',
                        initialUrl: 'HTTPS://textbook.example.com/view',
                        initialTargetDir: tmpDir.path,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await tester.tap(find.byKey(const Key('bodock_tbp_creator_submit_button')));
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        await tester.pumpAndSettle();

        expect(created, isNotNull);
        expect(created!.webUrl, 'https://textbook.example.com/view');
      },
    );

    testWidgets(
      'rejects non-http scheme like javascript: instead of prefixing https://',
      (tester) async {
        final tmpDir = Directory.systemTemp.createTempSync('tbp_creator_badscheme_');
        addTearDown(() {
          if (tmpDir.existsSync()) {
            tmpDir.deleteSync(recursive: true);
          }
        });

        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpCreatorDialog(
                initialTitle: '잘못된 스킴',
                initialUrl: 'javascript:alert(1)',
                initialTargetDir: tmpDir.path,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bodock_tbp_creator_submit_button')));
        await tester.pumpAndSettle();

        expect(find.textContaining('유효한 http(s)'), findsOneWidget);
      },
    );

    testWidgets(
      'catches directory picker exceptions cleanly and displays error message',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockTbpCreatorDialog(
                initialTitle: '테스트',
                initialUrl: 'https://example.com',
                initialTargetDir: '/tmp',
                onPickDirectory: () async => throw StateError('picker unavailable'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bodock_tbp_creator_pick_dir_button')));
        await tester.pumpAndSettle();

        expect(find.textContaining('저장 폴더 선택 중 오류 발생'), findsOneWidget);
      },
    );
  });
}
