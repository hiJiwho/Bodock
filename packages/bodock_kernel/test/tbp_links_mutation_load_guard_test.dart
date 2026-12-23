import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('D-B1: TBP link mutations guard _ensureTbpLinksLoaded failure', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_saved_tbp_links_v1': jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'tbp_existing_1',
            'title': '기존 교과서',
            'url': 'https://example.com/existing',
            'createdAtMs': 1700000000000,
          },
        ]),
      });
    });

    test('retries once on transient load error and preserves existing links on save', () async {
      var attempts = 0;
      final manager = BodockModuleManager()
        ..tbpPrefsLoaderOverride = () async {
          attempts++;
          if (attempts == 1) {
            throw StateError('transient prefs error');
          }
          return SharedPreferences.getInstance();
        };
      addTearDown(manager.dispose);

      final res = await manager.syscalls.ipcCall(
        'sys-drive',
        'saveTbpLink',
        <String, dynamic>{
          'title': '새 교과서',
          'url': 'https://example.com/new',
        },
      );
      expect(res is Map && res['ok'] == true, isTrue);
      expect(attempts, greaterThanOrEqualTo(2));

      final prefs = await SharedPreferences.getInstance();
      final stored = BodockTbpLink.decodeList(
        prefs.getString('bodock_saved_tbp_links_v1') ?? '',
      );
      expect(stored.length, 2);
      expect(stored.any((e) => e.id == 'tbp_existing_1'), isTrue);
      expect(stored.any((e) => e.url == 'https://example.com/new'), isTrue);
    });

    test('aborts save/update/delete with ok:false when load fails persistently without clobbering stored links', () async {
      final manager = BodockModuleManager()
        ..tbpPrefsLoaderOverride = () async {
          throw StateError('persistent prefs failure');
        };
      addTearDown(manager.dispose);

      final saveRes = await manager.syscalls.ipcCall(
        'sys-drive',
        'saveTbpLink',
        <String, dynamic>{
          'title': '새 교과서',
          'url': 'https://example.com/new',
        },
      ) as Map;
      expect(saveRes['ok'], isFalse);
      expect(saveRes['error'].toString(), contains('persistent prefs failure'));

      final updateRes = await manager.syscalls.ipcCall(
        'sys-drive',
        'updateTbpLink',
        <String, dynamic>{
          'id': 'tbp_existing_1',
          'title': '수정 교과서',
          'url': 'https://example.com/updated',
        },
      ) as Map;
      expect(updateRes['ok'], isFalse);

      final deleteRes = await manager.syscalls.ipcCall(
        'sys-drive',
        'deleteTbpLink',
        <String, dynamic>{'id': 'tbp_existing_1'},
      ) as Map;
      expect(deleteRes['ok'], isFalse);

      // Existing SharedPreferences entry must remain intact.
      final prefs = await SharedPreferences.getInstance();
      final stored = BodockTbpLink.decodeList(
        prefs.getString('bodock_saved_tbp_links_v1') ?? '',
      );
      expect(stored.length, 1);
      expect(stored.single.id, 'tbp_existing_1');
    });
  });
}
