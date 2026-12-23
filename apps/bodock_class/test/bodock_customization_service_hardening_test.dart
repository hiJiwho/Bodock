import 'dart:convert';

import 'package:bodock_class/services/bodock_customization_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('load clears stale in-memory items and photo widgets on reload', () async {
    SharedPreferences.setMockInitialValues({
      'bodock_item_customizations_v1': jsonEncode({
        'a': {'targetId': 'a', 'customLabel': 'Alpha'},
      }),
      'bodock_photo_widgets_v1': ['/tmp/a.png'],
      'bodock_custom_wallpaper_path': '/tmp/wall1.png',
    });

    final service = BodockCustomizationService();
    await service.load();
    expect(service.getFor('a')?.customLabel, 'Alpha');
    expect(service.photoWidgetPaths, ['/tmp/a.png']);
    expect(service.customWallpaperPath, '/tmp/wall1.png');

    // Simulate preferences being cleared externally and reloading.
    SharedPreferences.setMockInitialValues({});
    await service.load();
    expect(service.getFor('a'), isNull);
    expect(service.photoWidgetPaths, isEmpty);
    expect(service.customWallpaperPath, isNull);
    service.dispose();
  });

  test('in-flight load does not overwrite newer mutation', () async {
    SharedPreferences.setMockInitialValues({
      'bodock_item_customizations_v1': jsonEncode({
        'k1': {'targetId': 'k1', 'customLabel': 'Old'},
      }),
      'bodock_custom_wallpaper_path': '/tmp/old_wall.png',
    });

    final service = BodockCustomizationService();
    final loadFuture = service.load();
    final saveFuture = service.saveCustomization(
      const BodockItemCustomization(targetId: 'k1', customLabel: 'New'),
    );
    final wallFuture = service.setCustomWallpaperPath('/tmp/new_wall.png');

    await Future.wait([loadFuture, saveFuture, wallFuture]);
    expect(service.getFor('k1')?.customLabel, 'New');
    expect(service.customWallpaperPath, '/tmp/new_wall.png');
    service.dispose();
  });

  test('async operations do not throw when service is disposed mid-flight', () async {
    final service = BodockCustomizationService();
    final f1 = service.load();
    final f2 = service.setCustomWallpaperPath('/tmp/bg.png');
    final f3 = service.saveCustomization(
      const BodockItemCustomization(targetId: 't1', customLabel: 'Label'),
    );
    final f4 = service.addPhotoWidget('/tmp/photo.png');
    service.dispose();

    await expectLater(Future.wait([f1, f2, f3, f4]), completes);
  });
}
