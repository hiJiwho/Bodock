import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BodockItemCustomization {
  const BodockItemCustomization({
    required this.targetId,
    this.customLabel,
    this.photoPath,
  });

  final String targetId;
  final String? customLabel;
  final String? photoPath;

  Map<String, dynamic> toJson() => {
        'targetId': targetId,
        if (customLabel != null) 'customLabel': customLabel,
        if (photoPath != null) 'photoPath': photoPath,
      };

  factory BodockItemCustomization.fromJson(Map<String, dynamic> json) {
    return BodockItemCustomization(
      targetId: json['targetId'] as String? ?? '',
      customLabel: json['customLabel'] as String?,
      photoPath: json['photoPath'] as String?,
    );
  }
}

/// Persists custom labels, custom photo/image paths, and custom wallpaper path.
class BodockCustomizationService extends ChangeNotifier {
  static const String _prefKey = 'bodock_item_customizations_v1';
  static const String _photoWidgetsKey = 'bodock_photo_widgets_v1';
  static const String _customWallpaperKey = 'bodock_custom_wallpaper_path';

  final Map<String, BodockItemCustomization> _items = {};
  final List<String> _photoWidgetPaths = [];
  String? _customWallpaperPath;
  bool _disposed = false;
  int _mutationGen = 0;

  List<String> get photoWidgetPaths => List.unmodifiable(_photoWidgetPaths);
  String? get customWallpaperPath => _customWallpaperPath;

  BodockItemCustomization? getFor(String targetId) => _items[targetId];

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadGen = _mutationGen;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || loadGen != _mutationGen) return;

      final loadedItems = <String, BodockItemCustomization>{};
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            decoded.forEach((k, v) {
              if (v is Map) {
                try {
                  loadedItems[k.toString()] = BodockItemCustomization.fromJson(
                    Map<String, dynamic>.from(v),
                  );
                } catch (e) {
                  debugPrint('[Class] skip corrupt customization item: ${BodockErrorSanitizer.sanitize(e)}');
                }
              }
            });
          }
        } catch (e) {
          debugPrint('[Class] decode customization payload failed: ${BodockErrorSanitizer.sanitize(e)}');
        }
      }

      _items
        ..clear()
        ..addAll(loadedItems);

      final rawPhotos = prefs.getStringList(_photoWidgetsKey);
      _photoWidgetPaths.clear();
      if (rawPhotos != null) {
        _photoWidgetPaths.addAll(rawPhotos);
      }

      final savedWallpaper = prefs.getString(_customWallpaperKey);
      _customWallpaperPath =
          (savedWallpaper != null && savedWallpaper.trim().isNotEmpty)
              ? savedWallpaper.trim()
              : null;
    } catch (e) {
      debugPrint('[Class] load customization preferences failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
    if (_disposed || loadGen != _mutationGen) return;
    _safeNotify();
  }

  Future<void> setCustomWallpaperPath(String? imagePath) async {
    final trimmed = imagePath?.trim();
    _mutationGen++;
    if (trimmed == null || trimmed.isEmpty) {
      _customWallpaperPath = null;
    } else {
      _customWallpaperPath = trimmed;
    }
    final prefs = await SharedPreferences.getInstance();
    if (trimmed == null || trimmed.isEmpty) {
      await prefs.remove(_customWallpaperKey);
    } else {
      await prefs.setString(_customWallpaperKey, trimmed);
    }
    _safeNotify();
  }

  Future<void> saveCustomization(BodockItemCustomization item) async {
    _mutationGen++;
    _items[item.targetId] = item;
    final prefs = await SharedPreferences.getInstance();
    final encoded = <String, dynamic>{};
    _items.forEach((k, v) => encoded[k] = v.toJson());
    await prefs.setString(_prefKey, jsonEncode(encoded));
    _safeNotify();
  }

  Future<void> addPhotoWidget(String imagePath) async {
    if (imagePath.trim().isEmpty) return;
    _mutationGen++;
    _photoWidgetPaths.add(imagePath.trim());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_photoWidgetsKey, _photoWidgetPaths);
    _safeNotify();
  }

  Future<void> removePhotoWidget(int index) async {
    if (index < 0 || index >= _photoWidgetPaths.length) return;
    _mutationGen++;
    _photoWidgetPaths.removeAt(index);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_photoWidgetsKey, _photoWidgetPaths);
    _safeNotify();
  }

  bool fileExists(String? path) =>
      !kIsWeb && path != null && path.isNotEmpty && File(path).existsSync();
}
