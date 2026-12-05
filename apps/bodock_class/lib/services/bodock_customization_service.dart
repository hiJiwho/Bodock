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

/// Persists custom labels and custom photo/image paths for any app, module, or photo widget.
class BodockCustomizationService extends ChangeNotifier {
  static const String _prefKey = 'bodock_item_customizations_v1';
  static const String _photoWidgetsKey = 'bodock_photo_widgets_v1';

  final Map<String, BodockItemCustomization> _items = {};
  final List<String> _photoWidgetPaths = [];

  List<String> get photoWidgetPaths => List.unmodifiable(_photoWidgetPaths);

  BodockItemCustomization? getFor(String targetId) => _items[targetId];

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          if (v is Map<String, dynamic>) {
            _items[k] = BodockItemCustomization.fromJson(v);
          }
        });
      } catch (_) {}
    }
    final rawPhotos = prefs.getStringList(_photoWidgetsKey);
    if (rawPhotos != null) {
      _photoWidgetPaths
        ..clear()
        ..addAll(rawPhotos);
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
      path != null && path.isNotEmpty && File(path).existsSync();
}
