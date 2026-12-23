import 'dart:io';

import 'package:bodock_kernel/src/services/bodock_tbp_link_service.dart';
import 'package:bodock_kernel/src/services/bodock_tbp_link_store_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BodockTbpLinkStore corrupt JSON recovery', () {
    test('loadLinks returns empty list on truncated JSON and upsertLink recovers cleanly', () async {
      final tmpDir = await Directory.systemTemp.createTemp('tbp_link_corrupt_');
      addTearDown(() async {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final storePath = '${tmpDir.path}${Platform.pathSeparator}tbp_links.json';
      await File(storePath).writeAsString('{"version":1,"links":[{"id":', flush: true);

      final store = BodockTbpLinkStore(filePathOverride: storePath);

      // Must not throw FormatException on corrupted file.
      final initial = await store.loadLinks();
      expect(initial, isEmpty);

      // Upserting a new link overwrites corrupted JSON atomically and persists cleanly.
      const link = BodockTbpLink(
        id: 'tbp_recover_1',
        title: '국어 3-1',
        url: 'https://textbook.example.com/ko',
        createdAtMs: 1700000000000,
      );
      final afterUpsert = await store.upsertLink(link);
      expect(afterUpsert.length, 1);
      expect(afterUpsert.first.id, 'tbp_recover_1');

      final reloaded = await store.loadLinks();
      expect(reloaded.length, 1);
      expect(reloaded.first.url, 'https://textbook.example.com/ko');
    });

    test('loadLinks returns empty list on invalid UTF-8 bytes and deleteLink recovers', () async {
      final tmpDir = await Directory.systemTemp.createTemp('tbp_link_utf8_');
      addTearDown(() async {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final storePath = '${tmpDir.path}${Platform.pathSeparator}tbp_links.json';
      await File(storePath).writeAsBytes(<int>[0xFF, 0xFE, 0x00, 0x80], flush: true);

      final store = BodockTbpLinkStore(filePathOverride: storePath);
      expect(await store.loadLinks(), isEmpty);
      expect(await store.deleteLink('missing_id'), isEmpty);
      expect(await store.loadLinks(), isEmpty);
    });
  });
}
