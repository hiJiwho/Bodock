import 'dart:convert';
import 'dart:io';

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

  List<String> get photoWidgetPaths => List.unmodifiable(_photoWidgetPaths);
  String? get customWallpaperPath => _customWallpaperPath;

  BodockItemCustomization? getFor(String targetId) => _items[targetId];

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            decoded.forEach((k, v) {
              if (v is Map) {
                try {
                  _items[k.toString()] = BodockItemCustomization.fromJson(
                    Map<String, dynamic>.from(v),
                  );
                } catch (_) {}
              }
            });
          }
        } catch (_) {}
      }
      final rawPhotos = prefs.getStringList(_photoWidgetsKey);
      if (rawPhotos != null) {
        _photoWidgetPaths
          ..clear()
          ..addAll(rawPhotos);
      }
      final savedWallpaper = prefs.getString(_customWallpaperKey);
      _customWallpaperPath =
          (savedWallpaper != null && savedWallpaper.trim().isNotEmpty)
              ? savedWallpaper.trim()
              : null;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setCustomWallpaperPath(String? imagePath) async {
    final trimmed = imagePath?.trim();
    final prefs = await SharedPreferences.getInstance();
    if (trimmed == null || trimmed.isEmpty) {
      _customWallpaperPath = null;
      await prefs.remove(_customWallpaperKey);
    } else {
      _customWallpaperPath = trimmed;
      await prefs.setString(_customWallpaperKey, trimmed);
    }
    notifyListeners();
  }

  Future<void> saveCustomization(BodockItemCustomization item) async {
    _items[item.targetId] = item;
    final prefs = await SharedPreferences.getInstance();
    final encoded = <String, dynamic>{};
    _items.forEach((k, v) => encoded[k] = v.toJson());
    await prefs.setString(_prefKey, jsonEncode(encoded));
    notifyListeners();
  }

  Future<void> addPhotoWidget(String imagePath) async {
    if (imagePath.trim().isEmpty) return;
    _photoWidgetPaths.add(imagePath.trim());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_photoWidgetsKey, _photoWidgetPaths);
    notifyListeners();
  }

  Future<void> removePhotoWidget(int index) async {
    if (index < 0 || index >= _photoWidgetPaths.length) return;
    _photoWidgetPaths.removeAt(index);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_photoWidgetsKey, _photoWidgetPaths);
    notifyListeners();
  }

  bool fileExists(String? path) =>
      !kIsWeb && path != null && path.isNotEmpty && File(path).existsSync();
}
