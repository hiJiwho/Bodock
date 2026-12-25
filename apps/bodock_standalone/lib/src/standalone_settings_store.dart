import 'package:bodock_kernel/bodock_kernel.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User preferences for `apps/bodock_standalone`.
class StandaloneSettings {
  const StandaloneSettings({
    this.themeMode = ThemeMode.dark,
    this.autoReopenLastBdm = false,
  });

  final ThemeMode themeMode;
  final bool autoReopenLastBdm;

  StandaloneSettings copyWith({
    ThemeMode? themeMode,
    bool? autoReopenLastBdm,
  }) {
    return StandaloneSettings(
      themeMode: themeMode ?? this.themeMode,
      autoReopenLastBdm: autoReopenLastBdm ?? this.autoReopenLastBdm,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'themeMode': themeMode.name,
        'autoReopenLastBdm': autoReopenLastBdm,
      };

  static StandaloneSettings fromJson(Object? raw) {
    if (raw is! Map) return const StandaloneSettings();
    final modeStr = (raw['themeMode'] ?? 'dark').toString().trim().toLowerCase();
    final themeMode = switch (modeStr) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
    final autoReopen = raw['autoReopenLastBdm'] == true;
    return StandaloneSettings(
      themeMode: themeMode,
      autoReopenLastBdm: autoReopen,
    );
  }
}

/// Persistent store for [StandaloneSettings] backed by `SharedPreferences`.
class StandaloneSettingsStore {
  const StandaloneSettingsStore({
    this.prefsKey = defaultPrefsKey,
  });

  static const String defaultPrefsKey = 'bodock_standalone_settings_v1';

  final String prefsKey;

  Future<StandaloneSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.trim().isEmpty) {
        return const StandaloneSettings();
      }
      return StandaloneSettings.fromJson(jsonDecode(raw));
    } catch (e) {
      debugPrint('[StandaloneSettingsStore] Failed to load settings: ${BodockErrorSanitizer.sanitize(e)}');
      return const StandaloneSettings();
    }
  }

  Future<void> save(StandaloneSettings settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(settings.toJson()));
    } catch (e) {
      debugPrint('[StandaloneSettingsStore] Failed to save settings: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }
}
