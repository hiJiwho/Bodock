import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _FakeStreamClient extends http.BaseClient {
  _FakeStreamClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
      _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}

BodockKernelUpdateInfo _makeInfo({String? assetName}) {
  return BodockKernelUpdateInfo(
    latestVersion: '0.9.7',
    buildNumber: 1,
    releaseNotes: 'test',
    downloadUrl: 'https://example.com/releases/bodock-windows.zip',
    assetName: assetName,
  );
}

void main() {
  group('BodockKernelUpdateService download hardening', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_upd_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('writes atomically and leaves no leftover .tmp files on success',
        () async {
      final payload = List<int>.generate(256, (i) => i % 251);
      final client = _FakeStreamClient((req) async {
        return http.StreamedResponse(
          Stream<List<int>>.fromIterable([
            payload.sublist(0, 100),
            payload.sublist(100),
          ]),
          200,
          contentLength: payload.length,
        );
      });

      final progressEvents = <double>[];
      final file = await BodockKernelUpdateService.downloadAssetToTempForTest(
        _makeInfo(assetName: 'bodock-windows.zip'),
        Uri.parse('https://example.com/releases/bodock-windows.zip'),
        client: client,
        tempDirOverride: tempDir,
        onProgress: progressEvents.add,
      );

      expect(await file.exists(), isTrue);
      expect(await file.readAsBytes(), equals(payload));
      expect(progressEvents, isNotEmpty);

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test(
        'times out stalled body stream and cleans up .tmp without corrupting target',
        () async {
      final existing =
          File('${tempDir.path}${Platform.pathSeparator}bodock-windows.zip');
      await existing.writeAsBytes([1, 2, 3, 4]);

      final controller = StreamController<List<int>>();
      controller.add([9, 9, 9]);

      final client = _FakeStreamClient((req) async {
        return http.StreamedResponse(
          controller.stream,
          200,
          contentLength: 1024,
        );
      });

      await expectLater(
        BodockKernelUpdateService.downloadAssetToTempForTest(
          _makeInfo(assetName: 'bodock-windows.zip'),
          Uri.parse('https://example.com/releases/bodock-windows.zip'),
          client: client,
          tempDirOverride: tempDir,
          chunkTimeout: const Duration(milliseconds: 80),
        ),
        throwsA(isA<TimeoutException>()),
      );

      await controller.close();

      expect(await existing.readAsBytes(), equals([1, 2, 3, 4]));
      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('rejects 0-byte empty download body and cleans up .tmp', () async {
      final client = _FakeStreamClient((req) async {
        return http.StreamedResponse(
          const Stream<List<int>>.empty(),
          200,
          contentLength: 0,
        );
      });

      await expectLater(
        BodockKernelUpdateService.downloadAssetToTempForTest(
          _makeInfo(assetName: 'empty.zip'),
          Uri.parse('https://example.com/releases/empty.zip'),
          client: client,
          tempDirOverride: tempDir,
        ),
        throwsA(isA<HttpException>()),
      );

      final target = File('${tempDir.path}${Platform.pathSeparator}empty.zip');
      expect(await target.exists(), isFalse);
      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('sanitizes path traversal and illegal characters in assetName',
        () async {
      final client = _FakeStreamClient((req) async {
        return http.StreamedResponse(
          Stream<List<int>>.value([42, 43, 44]),
          200,
          contentLength: 3,
        );
      });

      final file = await BodockKernelUpdateService.downloadAssetToTempForTest(
        _makeInfo(assetName: '../../evil:name*?.zip'),
        Uri.parse('https://example.com/releases/bodock.zip'),
        client: client,
        tempDirOverride: tempDir,
      );

      expect(file.parent.path, equals(tempDir.path));
      expect(file.path.contains('..'), isFalse);
      expect(await file.readAsBytes(), equals([42, 43, 44]));
    });
  });
}
