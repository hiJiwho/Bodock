import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/launcher_item.dart';

/// Persists and restores the Bo-dock home workspace layout (items, positions, spans,
/// pages, hotseat, folders, and grid dimensions) to SharedPreferences so all user UI
/// edits survive restarts.
class WorkspacePersistenceService {
  static const String _layoutKey = 'bodock_workspace_layout_v1';

  static Future<void> saveState(EngineWorkspaceState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = {
        'countX': state.countX,
        'countY': state.countY,
        'hasVerticalHotseat': state.hasVerticalHotseat,
        'hotseatCount': state.hotseatCount,
        'screenOrder': state.screenOrder,
        'items': state.items.map(_encodeItem).toList(),
        'hotseat': state.hotseatItems.map(_encodeItem).toList(),
      };
      await prefs.setString(_layoutKey, jsonEncode(payload));
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> loadRawLayout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_layoutKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  static Future<void> clearLayout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_layoutKey);
  }

  static Map<String, dynamic> _encodeItem(LauncherItem item) => {
        'id': item.id,
        'title': item.title,
        'itemType': item.itemType,
        'container': item.container,
        'screenId': item.screenId,
        'cellX': item.cellX,
        'cellY': item.cellY,
        'spanX': item.spanX,
        'spanY': item.spanY,
        'minSpanX': item.minSpanX,
        'minSpanY': item.minSpanY,
        'rank': item.rank,
        if (item.packageName != null) 'packageName': item.packageName,
        if (item.url != null) 'url': item.url,
        if (item.iconBase64 != null) 'iconBase64': item.iconBase64,
        'colorValue': item.colorValue,
        if (item.folderItems.isNotEmpty)
          'folderItems': item.folderItems.map(_encodeItem).toList(),
      };
}
