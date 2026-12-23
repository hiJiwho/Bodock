import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockAbSlotStore concurrency & atomic persistence hardening', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_ab_race_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'handles concurrent silentAbUpdate calls across multiple modules without .tmp race or index corruption',
        () async {
      final store = BodockAbSlotStore(tempDir);
      await store.init();

      final futures = <Future<bool>>[];
      for (var i = 0; i < 8; i++) {
        final moduleId = 'mod_parallel_$i';
        final payload = Uint8List.fromList(utf8.encode('payload-$i-v1'));
        futures.add(
          store.silentAbUpdate(
            moduleId: moduleId,
            tier: 't3',
            version: '1.0.$i',
            encryptedBytes: payload,
          ),
        );
      }

      final results = await Future.wait(futures);
      expect(results.every((r) => r), isTrue);

      // Reload from disk to verify ab_index.json is valid JSON containing all 8 modules.
      final reloaded = BodockAbSlotStore(tempDir);
      await reloaded.init();
      for (var i = 0; i < 8; i++) {
        final rec = reloaded.getRecord('mod_parallel_$i');
        expect(rec, isNotNull);
        expect(rec!.enabled, isTrue);
        expect(rec.activeVersion, equals('1.0.$i'));
      }

      // No leftover .tmp files anywhere under tempDir.
      final leftovers = tempDir
          .listSync(recursive: true)
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test(
        'serializes concurrent silentAbUpdate calls for the same module so A/B slots alternate cleanly',
        () async {
      final store = BodockAbSlotStore(tempDir);
      await store.init();

      final v1 = Uint8List.fromList(utf8.encode('same-mod-v1'));
      final v2 = Uint8List.fromList(utf8.encode('same-mod-v2'));
      final v3 = Uint8List.fromList(utf8.encode('same-mod-v3'));

      final results = await Future.wait([
        store.silentAbUpdate(
          moduleId: 'same_mod',
          tier: 't3',
          version: '1.0.0',
          encryptedBytes: v1,
        ),
        store.silentAbUpdate(
          moduleId: 'same_mod',
          tier: 't3',
          version: '2.0.0',
          encryptedBytes: v2,
        ),
        store.silentAbUpdate(
          moduleId: 'same_mod',
          tier: 't3',
          version: '3.0.0',
          encryptedBytes: v3,
        ),
      ]);

      expect(results, equals([true, true, true]));

      final rec = store.getRecord('same_mod');
      expect(rec, isNotNull);
      expect(rec!.enabled, isTrue);
      // v1 -> slot a, v2 -> slot b, v3 -> slot a
      expect(rec.activeSlot, equals('a'));
      expect(rec.slotAVersion, equals('3.0.0'));
      expect(rec.slotBVersion, equals('2.0.0'));

      final activeBytes = await store.readActiveBytecode('same_mod');
      expect(activeBytes, equals(v3));

      // Verify rollback to v2 works cleanly.
      final rolledBack = await store.rollback('same_mod');
      expect(rolledBack, isTrue);
      expect(await store.readActiveBytecode('same_mod'), equals(v2));

      final leftovers = tempDir
          .listSync(recursive: true)
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
