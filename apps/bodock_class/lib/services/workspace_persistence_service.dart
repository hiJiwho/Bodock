import 'package:bodock_kernel/bodock_kernel.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/classroom_routine_preset.dart';
import '../models/launcher_item.dart';

/// Persists and restores the Bo-dock home workspace layout (items, positions, spans,
/// pages, hotseat, folders, and grid dimensions) to SharedPreferences so all user UI
/// edits survive restarts and orientation rotations (`15×9` ↔ `9×15`).
class WorkspacePersistenceService {
  static const String _layoutKey = 'bodock_workspace_layout_v1';
  static const String _landscapeLayoutKey =
      'bodock_workspace_layout_v2_landscape';
  static const String _portraitLayoutKey =
      'bodock_workspace_layout_v2_portrait';

  static String _keyForOrientation({required bool isLandscape}) =>
      isLandscape ? _landscapeLayoutKey : _portraitLayoutKey;

  static Map<String, dynamic> encodeState(EngineWorkspaceState state) => _encodeState(state);

  static Map<String, dynamic> _encodeState(EngineWorkspaceState state) => {
        'countX': state.countX,
        'countY': state.countY,
        'hasVerticalHotseat': state.hasVerticalHotseat,
        'hotseatCount': state.hotseatCount,
        'screenOrder': state.screenOrder,
        'items': state.items.map(_encodeItem).toList(),
        'hotseat': state.hotseatItems.map(_encodeItem).toList(),
      };

  /// Saves [state] to both the legacy key (for backwards compatibility) and the
  /// matching orientation-specific key inferred from `state.countX > state.countY`.
  static Future<void> saveState(EngineWorkspaceState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_encodeState(state));
      final isLandscape = state.countX > state.countY;
      await prefs.setString(_layoutKey, encoded);
      await prefs.setString(
        _keyForOrientation(isLandscape: isLandscape),
        encoded,
      );
    } catch (e) {
      debugPrint('[WorkspacePersistence] saveState failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  /// Saves [state] specifically for the requested orientation (`15×9` landscape or
  /// `9×15` portrait) without overwriting the opposite orientation's saved coordinates.
  static Future<void> saveStateForOrientation(
    EngineWorkspaceState state, {
    required bool isLandscape,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_encodeState(state));
      await prefs.setString(
        _keyForOrientation(isLandscape: isLandscape),
        encoded,
      );
      await prefs.setString(_layoutKey, encoded);
    } catch (e) {
      debugPrint('[WorkspacePersistence] saveStateForOrientation failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  /// Loads the saved raw layout map for the requested orientation (`isLandscape`),
  /// returning `null` if no layout has been saved for that orientation yet.
  static Future<Map<String, dynamic>?> loadStateForOrientation({
    required bool isLandscape,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_keyForOrientation(isLandscape: isLandscape));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (e) {
      debugPrint('[WorkspacePersistence] loadStateForOrientation failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
    return null;
  }

  /// Backwards-compatible alias for [loadRawLayout].
  static Future<Map<String, dynamic>?> loadState() => loadRawLayout();

  static Future<Map<String, dynamic>?> loadRawLayout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_layoutKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (e) {
      debugPrint('[WorkspacePersistence] loadRawLayout failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
    return null;
  }

  static Future<void> clearLayout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_layoutKey);
      await prefs.remove(_landscapeLayoutKey);
      await prefs.remove(_portraitLayoutKey);
    } catch (e) {
      debugPrint('[WorkspacePersistence] clearLayout failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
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

  static const String _undoBackupLandscapeKey =
      'bodock_workspace_undo_backup_v1_landscape';
  static const String _undoBackupPortraitKey =
      'bodock_workspace_undo_backup_v1_portrait';
  static const String _customPresetsKey = 'bodock_custom_routine_presets_v1';

  static String _undoKeyForOrientation({required bool isLandscape}) =>
      isLandscape ? _undoBackupLandscapeKey : _undoBackupPortraitKey;

  /// Saves a pre-preset-apply snapshot so the user can one-tap "되돌리기".
  static Future<void> saveUndoBackup(
    EngineWorkspaceState state, {
    required bool isLandscape,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _undoKeyForOrientation(isLandscape: isLandscape),
        jsonEncode(_encodeState(state)),
      );
    } catch (e) {
      debugPrint('[WorkspacePersistence] saveUndoBackup failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  /// Loads the latest pre-preset-apply backup snapshot for [isLandscape].
  static Future<Map<String, dynamic>?> loadUndoBackup({
    required bool isLandscape,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_undoKeyForOrientation(isLandscape: isLandscape));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (e) {
      debugPrint('[WorkspacePersistence] loadUndoBackup failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
    return null;
  }

  /// Clears the stored undo backup for [isLandscape].
  static Future<void> clearUndoBackup({required bool isLandscape}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_undoKeyForOrientation(isLandscape: isLandscape));
    } catch (e) {
      debugPrint('[WorkspacePersistence] clearUndoBackup failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  /// Loads user-saved classroom routine presets from SharedPreferences.
  static Future<List<ClassroomRoutinePreset>> loadCustomPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_customPresetsKey);
      if (raw == null || raw.isEmpty) return const <ClassroomRoutinePreset>[];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final presets = <ClassroomRoutinePreset>[];
        for (final entry in decoded.whereType<Map>()) {
          try {
            final preset = ClassroomRoutinePreset.fromJson(
              Map<String, dynamic>.from(entry),
            );
            if (!preset.isBuiltIn && preset.id.isNotEmpty) {
              presets.add(preset);
            }
          } catch (e) {
            debugPrint('[WorkspacePersistence] Skipping corrupt custom preset: ${BodockErrorSanitizer.sanitize(e)}');
          }
        }
        return presets;
      }
    } catch (e) {
      debugPrint('[WorkspacePersistence] loadCustomPresets failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
    return const <ClassroomRoutinePreset>[];
  }

  static Future<void> _writeCustomPresets(
    List<ClassroomRoutinePreset> presets,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _customPresetsKey,
        jsonEncode(presets.map((p) => p.toJson()).toList(growable: false)),
      );
    } catch (e) {
      debugPrint('[WorkspacePersistence] _writeCustomPresets failed: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  static Future<void> saveCustomPreset(ClassroomRoutinePreset preset) async {
    final list = (await loadCustomPresets()).toList();
    final idx = list.indexWhere((p) => p.id == preset.id);
    if (idx >= 0) {
      list[idx] = preset;
    } else {
      list.add(preset);
    }
    await _writeCustomPresets(list);
  }

  static Future<void> renameCustomPreset(String presetId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final list = (await loadCustomPresets()).toList();
    final idx = list.indexWhere((p) => p.id == presetId);
    if (idx < 0) return;
    list[idx] = list[idx].copyWith(name: trimmed);
    await _writeCustomPresets(list);
  }

  static Future<void> deleteCustomPreset(String presetId) async {
    final list = (await loadCustomPresets())
        .where((p) => p.id != presetId)
        .toList(growable: false);
    await _writeCustomPresets(list);
  }
}
