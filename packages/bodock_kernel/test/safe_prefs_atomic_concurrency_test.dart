import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/src/services/bodock_safe_prefs_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockSafePrefsGuard atomic write concurrency hardening', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_safe_prefs_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'serializes concurrent writeJsonAtomic calls to same path without .tmp race or corruption',
        () async {
      final targetPath =
          '${tempDir.path}${Platform.pathSeparator}shared_preferences.json';
      final futures = <Future<void>>[];
      for (var i = 0; i < 12; i++) {
        futures.add(
          BodockSafePrefsGuard.writeJsonAtomic(
            targetPath,
            jsonEncode({'seq': i, 'label': 'write-$i'}),
          ),
        );
      }

      await Future.wait(futures);

      final raw = await File(targetPath).readAsString();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['seq'], equals(11));
      expect(decoded['label'], equals('write-11'));

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('writeJsonAtomicSync cleans up unique .tmp and rejects invalid JSON',
        () {
      final targetPath =
          '${tempDir.path}${Platform.pathSeparator}sync_prefs.json';
      BodockSafePrefsGuard.writeJsonAtomicSync(targetPath, '{"a":1}');
      expect(File(targetPath).readAsStringSync(), equals('{"a":1}'));

      expect(
        () => BodockSafePrefsGuard.writeJsonAtomicSync(targetPath, '[]'),
        throwsA(isA<FormatException>()),
      );
      expect(File(targetPath).readAsStringSync(), equals('{"a":1}'));

      final leftovers = tempDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
