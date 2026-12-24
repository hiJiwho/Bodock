import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockAbSlotStore error recovery & slot integrity', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bodock_ab_recovery_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
        'rolls back in-memory record and cache when final _persistIndex fails during silentAbUpdate',
        () async {
      final store = BodockAbSlotStore(tempDir);
      await store.init();

      final v1 = Uint8List.fromList(utf8.encode('module-v1-good'));
      final v2 = Uint8List.fromList(utf8.encode('module-v2-failed-commit'));

      expect(
        await store.silentAbUpdate(
          moduleId: 'mod_recover',
          tier: 'first',
          version: '1.0.0',
          encryptedBytes: v1,
        ),
        isTrue,
      );

      // Fail on the 2nd persist call of the v2 update (the commit persist after
      // the slot file write; the 1st persist disables the module).
      var persistCalls = 0;
      store.onBeforePersistIndex = (_) async {
        persistCalls++;
        if (persistCalls == 2) {
          throw const FileSystemException('Simulated disk full on index commit');
        }
      };

      await expectLater(
        () => store.silentAbUpdate(
          moduleId: 'mod_recover',
          tier: 'first',
          version: '2.0.0',
          encryptedBytes: v2,
        ),
        throwsA(isA<FileSystemException>()),
      );

      store.onBeforePersistIndex = null;

      // In-memory state must be rolled back to v1 (slot a, enabled).
      final rec = store.getRecord('mod_recover');
      expect(rec, isNotNull);
      expect(rec!.activeSlot, equals('a'));
      expect(rec.activeVersion, equals('1.0.0'));
      expect(rec.enabled, isTrue);
      expect(await store.readActiveBytecode('mod_recover'), equals(v1));

      // Reloaded store from disk must also remain usable on v1.
      final reloaded = BodockAbSlotStore(tempDir);
      await reloaded.init();
      final reloadedRec = reloaded.getRecord('mod_recover');
      expect(reloadedRec, isNotNull);
      expect(reloadedRec!.activeSlot, equals('a'));
      expect(reloadedRec.enabled, isTrue);
      expect(await reloaded.readActiveBytecode('mod_recover'), equals(v1));
    });

    test(
        'auto-rolls back to previous slot when active slot file is corrupted on disk',
        () async {
      final store = BodockAbSlotStore(tempDir);
      await store.init();

      final v1 = Uint8List.fromList(utf8.encode('good-slot-a-payload'));
      final v2 = Uint8List.fromList(utf8.encode('corrupted-slot-b-payload'));

      await store.silentAbUpdate(
        moduleId: 'mod_corrupt',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: v1,
      );
      await store.silentAbUpdate(
        moduleId: 'mod_corrupt',
        tier: 'first',
        version: '2.0.0',
        encryptedBytes: v2,
      );

      // Corrupt slot b on disk after restart (cold cache).
      final slotBFile = File(
        '${tempDir.path}${Platform.pathSeparator}mod_corrupt_slot_b.flutter.BDM',
      );
      expect(await slotBFile.exists(), isTrue);
      await slotBFile.writeAsBytes(utf8.encode('TAMPERED-CORRUPT-BYTES'), flush: true);

      final coldStore = BodockAbSlotStore(tempDir);
      await coldStore.init();
      expect(coldStore.getRecord('mod_corrupt')?.activeSlot, equals('b'));

      // Reading active bytecode detects SHA-256 mismatch and auto-rolls back to slot a.
      final recovered = await coldStore.readActiveBytecode('mod_corrupt');
      expect(recovered, equals(v1));
      expect(coldStore.getRecord('mod_corrupt')?.activeSlot, equals('a'));
      expect(coldStore.getRecord('mod_corrupt')?.activeVersion, equals('1.0.0'));
    });

    test('refuses rollback when previous slot is also corrupted on disk', () async {
      final store = BodockAbSlotStore(tempDir);
      await store.init();

      final v1 = Uint8List.fromList(utf8.encode('slot-a-v1'));
      final v2 = Uint8List.fromList(utf8.encode('slot-b-v2'));

      await store.silentAbUpdate(
        moduleId: 'mod_both_bad',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: v1,
      );
      await store.silentAbUpdate(
        moduleId: 'mod_both_bad',
        tier: 'first',
        version: '2.0.0',
        encryptedBytes: v2,
      );

      // Corrupt both slot a and slot b on disk.
      final slotAFile = File(
        '${tempDir.path}${Platform.pathSeparator}mod_both_bad_slot_a.flutter.BDM',
      );
      final slotBFile = File(
        '${tempDir.path}${Platform.pathSeparator}mod_both_bad_slot_b.flutter.BDM',
      );
      await slotAFile.writeAsBytes(utf8.encode('CORRUPT-A'), flush: true);
      await slotBFile.writeAsBytes(utf8.encode('CORRUPT-B'), flush: true);

      final coldStore = BodockAbSlotStore(tempDir);
      await coldStore.init();

      expect(await coldStore.rollback('mod_both_bad'), isFalse);
      expect(await coldStore.readActiveBytecode('mod_both_bad'), isNull);
    });

    test('removeModule cleans up both current .BDM and legacy .bdec slot files',
        () async {
      final store = BodockAbSlotStore(tempDir);
      await store.init();

      final v1 = Uint8List.fromList(utf8.encode('cleanup-v1'));
      await store.silentAbUpdate(
        moduleId: 'mod_legacy_clean',
        tier: 'first',
        version: '1.0.0',
        encryptedBytes: v1,
      );

      final legacyA = File(
        '${tempDir.path}${Platform.pathSeparator}mod_legacy_clean_slot_a.bdec',
      );
      await legacyA.writeAsBytes(v1, flush: true);
      expect(await legacyA.exists(), isTrue);

      await store.removeModule('mod_legacy_clean');

      expect(store.getRecord('mod_legacy_clean'), isNull);
      expect(await legacyA.exists(), isFalse);
      final bdmA = File(
        '${tempDir.path}${Platform.pathSeparator}mod_legacy_clean_slot_a.flutter.BDM',
      );
      expect(await bdmA.exists(), isFalse);
    });
  });
}
