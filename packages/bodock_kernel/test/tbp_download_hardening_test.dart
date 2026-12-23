import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/src/ui/bodock_tbp_package_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('TBP download hardening (timeout, dedupe, atomic write, empty guard)', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('bodock_tbp_dl_test_');
    });

    tearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('times out stalled HTTP download cleanly without leaving .tmp files', () async {
      final stalled = Completer<http.Response>();
      final client = MockClient((_) => stalled.future);

      final result = await handleTbpDownloadRequestImpl(
        tbpFolderPath: tmpDir.path,
        currentDhash: 'page_1',
        downloadUrl: 'https://example.com/worksheet.pdf',
        filename: 'worksheet.pdf',
        client: client,
        timeout: const Duration(milliseconds: 50),
      );

      expect(result.status, BodockTbpDownloadStatus.failed);
      expect(result.error, contains('시간 초과'));

      final downloadsDir = Directory('${tmpDir.path}/Downloads/page_1');
      if (await downloadsDir.exists()) {
        expect(downloadsDir.listSync(), isEmpty);
      }
    });

    test('deduplicates concurrent downloads for the same target path and writes atomically', () async {
      var requestCount = 0;
      final gate = Completer<void>();
      final client = MockClient((_) async {
        requestCount++;
        await gate.future;
        return http.Response.bytes(<int>[0x25, 0x50, 0x44, 0x46, 0x2D], 200);
      });

      final f1 = handleTbpDownloadRequestImpl(
        tbpFolderPath: tmpDir.path,
        currentDhash: 'page_2',
        downloadUrl: 'https://example.com/lesson.pdf',
        filename: 'lesson.pdf',
        client: client,
      );
      final f2 = handleTbpDownloadRequestImpl(
        tbpFolderPath: tmpDir.path,
        currentDhash: 'page_2',
        downloadUrl: 'https://example.com/lesson.pdf',
        filename: 'lesson.pdf',
        client: client,
      );

      gate.complete();
      final results = await Future.wait(<Future<BodockTbpDownloadResult>>[f1, f2]);

      expect(requestCount, 1);
      expect(results[0].status, BodockTbpDownloadStatus.downloaded);
      expect(results[1].status, BodockTbpDownloadStatus.downloaded);
      expect(results[0].filePath, results[1].filePath);

      final savedDir = Directory('${tmpDir.path}/Downloads/page_2');
      final files = savedDir.listSync().whereType<File>().toList();
      expect(files.length, 1);
      expect(files.single.path.endsWith('lesson.pdf'), isTrue);
      expect(files.single.readAsBytesSync(), <int>[0x25, 0x50, 0x44, 0x46, 0x2D]);
    });

    test('rejects empty 0-byte response and ignores empty corrupt cached file', () async {
      final dlDir = Directory('${tmpDir.path}/Downloads/page_3');
      await dlDir.create(recursive: true);
      final corruptFile = File('${dlDir.path}/empty.pdf');
      await corruptFile.writeAsBytes(const <int>[]);

      // 1. Empty response fails instead of caching 0 bytes.
      final emptyClient = MockClient((_) async => http.Response.bytes(const <int>[], 200));
      final emptyRes = await handleTbpDownloadRequestImpl(
        tbpFolderPath: tmpDir.path,
        currentDhash: 'page_3',
        downloadUrl: 'https://example.com/empty.pdf',
        filename: 'empty.pdf',
        client: emptyClient,
      );
      expect(emptyRes.status, BodockTbpDownloadStatus.failed);

      // 2. Subsequent valid download overwrites the 0-byte corrupt file.
      final okClient = MockClient((_) async => http.Response.bytes(<int>[1, 2, 3], 200));
      final okRes = await handleTbpDownloadRequestImpl(
        tbpFolderPath: tmpDir.path,
        currentDhash: 'page_3',
        downloadUrl: 'https://example.com/empty.pdf',
        filename: 'empty.pdf',
        client: okClient,
      );
      expect(okRes.status, BodockTbpDownloadStatus.downloaded);
      expect(corruptFile.readAsBytesSync(), <int>[1, 2, 3]);
    });
  });
}
