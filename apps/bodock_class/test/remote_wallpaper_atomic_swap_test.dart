import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_class/services/remote_wallpaper_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemoteWallpaperService atomic cache write hardening', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_wallpaper_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'overwrites existing wallpaper atomically, removes stale extensions, and leaves no .tmp',
        () async {
      final svc = RemoteWallpaperService.instance;
      final firstBytes = Uint8List.fromList(List.filled(2048, 0x11));
      final firstPath = await svc.writeAtomicallyForTest(
        bytes: firstBytes,
        extension: 'jpg',
        cacheDirOverride: tempDir,
      );
      expect(firstPath, isNotNull);
      expect(await File(firstPath!).readAsBytes(), equals(firstBytes));

      final secondBytes = Uint8List.fromList(List.filled(2048, 0x22));
      final secondPath = await svc.writeAtomicallyForTest(
        bytes: secondBytes,
        extension: 'png',
        cacheDirOverride: tempDir,
      );
      expect(secondPath, isNotNull);
      expect(await File(secondPath!).readAsBytes(), equals(secondBytes));
      // Stale .jpg must be removed when switching to .png.
      expect(await File(firstPath).exists(), isFalse);

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('handles concurrent writes with unique .tmp files and zero leftovers',
        () async {
      final svc = RemoteWallpaperService.instance;
      final payloads = List.generate(
        6,
        (i) => Uint8List.fromList(List.filled(1500, i + 10)),
      );
      final paths = await Future.wait(
        payloads.map(
          (bytes) => svc.writeAtomicallyForTest(
            bytes: bytes,
            extension: 'webp',
            cacheDirOverride: tempDir,
          ),
        ),
      );
      expect(paths.every((p) => p != null), isTrue);
      final savedBytes = await File(paths.first!).readAsBytes();
      expect(savedBytes.length, equals(1500));
      expect(savedBytes.every((b) => b == savedBytes.first), isTrue);

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
