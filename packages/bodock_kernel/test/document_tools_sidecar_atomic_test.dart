import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saveSidecar writes atomically, creates parent dirs, and leaves no orphan .tmp files', () async {
    final tmpDir = await Directory.systemTemp.createTemp('bodock_sidecar_atomic_');
    try {
      final pdfPath =
          '${tmpDir.path}${Platform.pathSeparator}nested${Platform.pathSeparator}lesson.pdf';
      const stroke = BodockPdfStroke(
        colorArgb: 0xFFFF0000,
        strokeWidth: 3.0,
        points: [
          [0.1, 0.2],
          [0.4, 0.6],
        ],
      );

      final saved = await BodockPdfAnnotatorService.saveSidecar(
        pdfPath: pdfPath,
        pageStrokes: const {
          1: [stroke],
        },
        currentPage: 1,
      );

      expect(await saved.exists(), isTrue);
      final loaded = await BodockPdfAnnotatorService.loadSidecar(pdfPath);
      expect(loaded[1]?.length, 1);
      expect(loaded[1]!.first.points.length, 2);

      // Concurrent saves must not corrupt the sidecar or leave .tmp files.
      await Future.wait([
        for (var i = 0; i < 6; i++)
          BodockPdfAnnotatorService.saveSidecar(
            pdfPath: pdfPath,
            pageStrokes: {
              1: [
                BodockPdfStroke(
                  colorArgb: 0xFF000000 + i,
                  strokeWidth: 2.0 + i,
                  points: const [
                    [0.2, 0.3],
                  ],
                ),
              ],
            },
            currentPage: 1,
          ),
      ]);

      final afterConcurrent = await BodockPdfAnnotatorService.loadSidecar(pdfPath);
      expect(afterConcurrent[1]?.length, 1);

      final leftovers = saved.parent
          .listSync()
          .where((e) => e.path.contains('.tmp.'))
          .toList();
      expect(leftovers, isEmpty);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });
}
