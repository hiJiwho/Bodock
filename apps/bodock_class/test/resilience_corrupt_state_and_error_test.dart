import 'dart:convert';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/services/bodock_customization_service.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/services/workspace_persistence_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('N-4 bodock_class corrupt JSON & state recovery', () {
    test('LauncherItem.fromJson tolerates non-map folderItems and bad previewIds',
        () {
      final item = LauncherItem.fromJson({
        'id': 7,
        'title': '폴더',
        'itemType': 2,
        'folderItems': [
          'corrupt',
          42,
          {'id': 8, 'title': '앱'},
        ],
        'previewItemIds': [8, 'bad', null],
      });
      expect(item.folderItems.length, 1);
      expect(item.folderItems.first.id, 8);
      expect(item.previewItemIds, [8]);
    });

    test('EngineWorkspaceState.fromJson recovers from malformed screenOrder/items',
        () {
      final state = EngineWorkspaceState.fromJson(
        {
          'screenOrder': ['bad', null],
          'items': ['not-a-map', {'id': 1, 'title': '시계'}],
          'hotseatItems': [123],
        },
        EngineBackend.standaloneFallback,
      );
      expect(state.screenOrder, [0]);
      expect(state.items.length, 1);
      expect(state.hotseatItems, isEmpty);
    });

    test('LauncherEngineClient.restoreSavedLayout catches malformed fallback data',
        () async {
      final client = LauncherEngineClient();
      await client.connect();
      await client.initGrid(countX: 4, countY: 5, cellWidth: 96, cellHeight: 110);
      final restored = await client.restoreSavedLayout({
        'countX': 4,
        'countY': 5,
        'screenOrder': ['invalid', 0],
        'items': ['corrupt', {'id': 2, 'title': '타이머'}],
      });
      expect(restored, isNotNull);
      expect(restored!.screenOrder, [0]);
    });

    test('WorkspacePersistenceService.loadCustomPresets skips corrupt items',
        () async {
      SharedPreferences.setMockInitialValues({
        'bodock_custom_routine_presets_v1': jsonEncode([
          'not-a-map',
          {'id': '', 'name': 'empty-id'},
        ]),
      });
      final presets = await WorkspacePersistenceService.loadCustomPresets();
      expect(presets, isEmpty);
    });

    test('BodockCustomizationService.load survives corrupt prefs JSON',
        () async {
      SharedPreferences.setMockInitialValues({
        'bodock_item_customization_v1': '{broken-json',
      });
      final service = BodockCustomizationService();
      await service.load();
      expect(service.getFor('mod-clock'), isNull);
    });
  });
}
