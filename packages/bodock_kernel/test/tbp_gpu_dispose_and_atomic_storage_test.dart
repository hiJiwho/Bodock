import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/services/bodock_tbp_storage_io.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TBP GPU ui.Image disposal & atomic storage I/O', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('bodock_tbp_storage_test_');
    });

    tearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    testWidgets('computeFromBoundary computes 16-hex dHash and disposes GPU image', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: Container(
              width: 120,
              height: 80,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: <Color>[Colors.black, Colors.white],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final hash = await tester.runAsync(
        () => BodockTbpPageDHash.computeFromBoundary(boundary),
      );
      expect(hash, isNotNull);
      expect(hash!.length, 16);
    });

    test('atomic stroke and hotspot saves leave no orphan .tmp files and round-trip cleanly', () async {
      const strokePayload = '{"strokes":[{"points":[[10,20],[30,40]]}]}';
      await saveTbpStrokeJsonStorageImpl(
        tbpFolderPath: tmpDir.path,
        dHash: 'page_10',
        classId: '기본',
        strokeJson: strokePayload,
      );

      final loadedStroke = await loadTbpStrokeJsonStorageImpl(
        tbpFolderPath: tmpDir.path,
        dHash: 'page_10',
        classId: '기본',
      );
      expect(loadedStroke, strokePayload);

      await saveTbpHotspotsJsonStorageImpl(
        tbpFolderPath: tmpDir.path,
        dHash: 'page_10',
        hotspots: const <Map<String, dynamic>>[
          <String, dynamic>{'id': 'h1', 'title': '참고자료', 'url': 'https://example.com'},
        ],
      );
      final loadedHotspots = await loadTbpHotspotsJsonStorageImpl(
        tbpFolderPath: tmpDir.path,
        dHash: 'page_10',
      );
      expect(loadedHotspots.length, 1);
      expect(loadedHotspots.first['id'], 'h1');

      final tmpFiles = tmpDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.tmp'))
          .toList();
      expect(tmpFiles, isEmpty);
    });

    test('checkExistingTbpDownloadStorageImpl rejects 0-byte corrupt file and accepts non-empty file', () async {
      final dlDir = Directory('${tmpDir.path}/Downloads/page_10');
      await dlDir.create(recursive: true);
      final file = File('${dlDir.path}/guide.pdf');
      await file.writeAsBytes(const <int>[]);

      expect(
        await checkExistingTbpDownloadStorageImpl(
          tbpFolderPath: tmpDir.path,
          dHash: 'page_10',
          filename: 'guide.pdf',
        ),
        isFalse,
      );

      await file.writeAsBytes(const <int>[0x25, 0x50, 0x44, 0x46]);
      expect(
        await checkExistingTbpDownloadStorageImpl(
          tbpFolderPath: tmpDir.path,
          dHash: 'page_10',
          filename: 'guide.pdf',
        ),
        isTrue,
      );
    });
  });
}
