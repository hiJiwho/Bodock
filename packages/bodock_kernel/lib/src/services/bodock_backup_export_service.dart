import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'bodock_backup_io_stub.dart'
    if (dart.library.io) 'bodock_backup_io_io.dart'
    as backup_io;

/// Result of exporting local Bodock classroom/teacher data to JSON and CSV.
class BodockBackupSnapshot {
  const BodockBackupSnapshot({
    required this.schemaVersion,
    required this.exportedAtIso,
    required this.sections,
    required this.sectionItemCounts,
    required this.jsonText,
    required this.csvText,
  });

  final int schemaVersion;
  final String exportedAtIso;
  final Map<String, dynamic> sections;
  final Map<String, int> sectionItemCounts;
  final String jsonText;
  final String csvText;

  int get totalItems =>
      sectionItemCounts.values.fold<int>(0, (sum, count) => sum + count);
}

/// Cross-platform local data backup exporter (O-4).
///
/// Collects teacher/classroom settings, routine presets, assessments, notices,
/// messages, timetable adjustments, special room reservations, cloud notes,
/// favorites, and workspace layout from [SharedPreferences] into deterministic
/// JSON and RFC-4180 CSV strings.
///
/// Security guarantee: explicitly excludes all OAuth/Firebase auth tokens,
/// session secrets, and ephemeral caches.
class BodockBackupExportService {
  const BodockBackupExportService._();

  static const int schemaVersion = 1;

  /// Explicit allowlist of non-sensitive SharedPreferences keys exported.
  static const List<String> allowedKeys = <String>[
    // Classroom & OOBE profile / settings
    'bodock_oobe_profile_v1',
    'bodock_kv_sys-school_sys_school_profile_v1',
    'bodock_operating_mode_v2',
    'bodock_sleep_scheduler_enabled_v1',
    'bodock_sleep_scheduler_delay_min_v1',
    'bodock_sleep_scheduler_action_v1',
    // Workspace layout & routine presets
    'bodock_workspace_layout_v1',
    'bodock_workspace_layout_v2_landscape',
    'bodock_workspace_layout_v2_portrait',
    'bodock_custom_routine_presets_v1',
    'bodock_item_customizations_v1',
    // Module curation & helper widget states
    'bodock_favorite_modules_v1',
    'bodock_recent_modules_v1',
    'bodock_installed_modules_v1',
    'bodock_clock_timer_state_v1',
    'bodock_randomdock_state_v1',
    'bodock_noise_meter_state_v1',
    'bodock_scoreboard_state_v1',
    // Classroom tasks / assessments / timetable / special rooms / notes
    'bodock_kv_mod-assessment_items',
    'bodock_kv_mod-memo_notes_v1',
    'bodock_timetable_adjustments_v1',
    'bodock_special_room_type_v1',
    'bodock_special_room_name_v1',
    'bodock_special_teacher_abbr_v1',
    'bodock_special_room_reservations_v1',
    'bodock_teacher_cloud_notes_v1',
    'bodock_textbook_covers_v1',
    // Teacher Web console records
    'bodock_teacher_web_assessments_v1',
    'bodock_teacher_web_notices_v1',
    'bodock_teacher_web_messages_v1',
    'bodock_teacher_web_files_archive_v1',
  ];

  /// Prefixes that are ALWAYS blocked from export even if passed manually.
  static const List<String> blockedKeySubstrings = <String>[
    'sys-auth',
    'oauth',
    'token',
    'password',
    'secret',
    'session_v1',
    'drive_token',
    'apikey',
    'api_key',
    'credential',
    'private_key',
    'cookie',
    'bearer',
  ];

  static bool isBlockedKey(String key) {
    final lower = key.toLowerCase();
    for (final blocked in blockedKeySubstrings) {
      if (lower.contains(blocked)) return true;
    }
    return false;
  }

  /// Reads allowlisted local data from [SharedPreferences] and builds both
  /// JSON and CSV backup payloads.
  static Future<BodockBackupSnapshot> buildSnapshot({
    SharedPreferences? prefs,
    DateTime? now,
    String appLabel = 'Bodock',
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final timestamp = (now ?? DateTime.now()).toUtc().toIso8601String();

    final collected = <String, dynamic>{};
    final allKeys = sp.getKeys();
    final candidateKeys = <String>{
      ...allowedKeys.where(allKeys.contains),
      ...allKeys.where((k) => k.startsWith('bodock_meal_votes_v1_')),
    }.toList()..sort();

    for (final key in candidateKeys) {
      if (isBlockedKey(key)) continue;
      final raw = sp.get(key);
      if (raw == null) continue;
      collected[key] = _decodeIfJsonString(raw);
    }

    final sections = _groupIntoSections(collected);
    final counts = <String, int>{};
    sections.forEach((sectionName, value) {
      counts[sectionName] = _countSectionEntries(value);
    });

    final envelope = <String, dynamic>{
      'schemaVersion': schemaVersion,
      'app': appLabel,
      'exportedAt': timestamp,
      'sectionCounts': counts,
      'sections': sections,
    };

    final jsonText = const JsonEncoder.withIndent('  ').convert(envelope);
    final csvText = buildCsvFromSections(sections);

    return BodockBackupSnapshot(
      schemaVersion: schemaVersion,
      exportedAtIso: timestamp,
      sections: sections,
      sectionItemCounts: counts,
      jsonText: jsonText,
      csvText: csvText,
    );
  }

  /// Whether direct local file saving is supported on the current platform.
  static bool get supportsDirectFileSave => backup_io.supportsDirectFileSave;

  /// Saves [content] to a local backup file on desktop/mobile platforms.
  /// Returns the saved file path or `null` when unavailable (e.g. Web).
  static Future<String?> saveToLocalFile({
    required String filename,
    required String content,
  }) {
    return backup_io.saveBackupFile(filename: filename, content: content);
  }

  /// Builds a timestamped backup filename (e.g. `bodock_backup_20261221_120000.json`).
  static String buildFilename({required String extension, DateTime? now}) {
    final dt = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${dt.year}${two(dt.month)}${two(dt.day)}_${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
    final cleanExt = extension
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    final safeExt = cleanExt.isEmpty ? 'json' : cleanExt;
    return 'bodock_backup_$stamp.$safeExt';
  }

  /// Converts grouped backup [sections] to a deterministic UTF-8 BOM RFC-4180 CSV.
  static String buildCsvFromSections(Map<String, dynamic> sections) {
    final buffer = StringBuffer('\uFEFF');
    buffer.writeln('section,key,id,title,date_or_slot,detail,updated_at');

    final orderedSectionNames = sections.keys.toList()..sort();
    for (final sectionName in orderedSectionNames) {
      final sectionData = sections[sectionName];
      if (sectionData is! Map) continue;
      final sortedKeys = sectionData.keys.map((e) => e.toString()).toList()
        ..sort();
      for (final key in sortedKeys) {
        final value = sectionData[key];
        if (value is List) {
          for (var i = 0; i < value.length; i++) {
            final item = value[i];
            if (item is Map) {
              _writeCsvRow(buffer, <String>[
                sectionName,
                key,
                _firstString(item, const ['id', 'key', 'code']) ?? '${i + 1}',
                _firstString(
                      item,
                      const ['title', 'subject', 'name', 'label', 'roomName'],
                    ) ??
                    '',
                _firstString(
                      item,
                      const ['dueDate', 'date', 'dateKey', 'period', 'target'],
                    ) ??
                    '',
                _firstString(
                      item,
                      const ['body', 'content', 'detail', 'memo', 'note'],
                    ) ??
                    jsonEncode(item),
                _firstString(
                      item,
                      const ['updatedAt', 'sentAt', 'createdAt'],
                    ) ??
                    '',
              ]);
            } else {
              _writeCsvRow(buffer, <String>[
                sectionName,
                key,
                '${i + 1}',
                item.toString(),
                '',
                '',
                '',
              ]);
            }
          }
        } else if (value is Map) {
          _writeCsvRow(buffer, <String>[
            sectionName,
            key,
            '',
            _firstString(value, const ['schoolName', 'title', 'name']) ?? '',
            '',
            jsonEncode(value),
            _firstString(value, const ['updatedAt']) ?? '',
          ]);
        } else {
          _writeCsvRow(buffer, <String>[
            sectionName,
            key,
            '',
            '',
            '',
            value.toString(),
            '',
          ]);
        }
      }
    }
    return buffer.toString();
  }

  static dynamic _decodeIfJsonString(Object raw) {
    if (raw is! String) return raw;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return raw;
    if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
        (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
      try {
        return jsonDecode(trimmed);
      } catch (_) {
        return raw;
      }
    }
    return raw;
  }

  static Map<String, dynamic> _groupIntoSections(
    Map<String, dynamic> collected,
  ) {
    final sections = <String, Map<String, dynamic>>{
      'settings': <String, dynamic>{},
      'routine_presets': <String, dynamic>{},
      'assessments_and_notices': <String, dynamic>{},
      'messages_and_notes': <String, dynamic>{},
      'timetable_and_rooms': <String, dynamic>{},
      'widgets_and_curation': <String, dynamic>{},
    };

    collected.forEach((key, value) {
      if (key.contains('routine_presets') || key.contains('workspace_layout')) {
        sections['routine_presets']![key] = value;
      } else if (key.contains('assessment') || key.contains('notices')) {
        sections['assessments_and_notices']![key] = value;
      } else if (key.contains('messages') ||
          key.contains('cloud_notes') ||
          key.contains('mod-memo') ||
          key.contains('files_archive')) {
        sections['messages_and_notes']![key] = value;
      } else if (key.contains('timetable') ||
          key.contains('special_room') ||
          key.contains('meal_votes')) {
        sections['timetable_and_rooms']![key] = value;
      } else if (key.contains('favorite_modules') ||
          key.contains('recent_modules') ||
          key.contains('clock_timer') ||
          key.contains('randomdock') ||
          key.contains('noise_meter') ||
          key.contains('scoreboard')) {
        sections['widgets_and_curation']![key] = value;
      } else {
        sections['settings']![key] = value;
      }
    });

    final nonEmpty = <String, dynamic>{};
    sections.forEach((name, map) {
      if (map.isNotEmpty) {
        nonEmpty[name] = map;
      }
    });
    return nonEmpty;
  }

  static int _countSectionEntries(dynamic sectionValue) {
    if (sectionValue is! Map) return 0;
    var count = 0;
    sectionValue.forEach((_, value) {
      if (value is List) {
        count += value.length;
      } else {
        count += 1;
      }
    });
    return count;
  }

  static String? _firstString(Map<dynamic, dynamic> map, List<String> keys) {
    for (final k in keys) {
      final v = map[k];
      if (v != null && v.toString().trim().isNotEmpty) {
        return v.toString().trim();
      }
    }
    return null;
  }

  static void _writeCsvRow(StringBuffer buffer, List<String> fields) {
    buffer.writeln(fields.map(_escapeCsv).join(','));
  }

  static final RegExp _formulaTrigger = RegExp(r'^\s*[=+\-@\t\r]');

  static String _neutralizeCsvFormula(String value) {
    if (value.isEmpty || !_formulaTrigger.hasMatch(value)) return value;
    final trimmed = value.trimLeft();
    final first = trimmed.isNotEmpty ? trimmed[0] : '';
    if ((first == '-' || first == '+') && num.tryParse(value.trim()) != null) {
      return value;
    }
    return "'$value";
  }

  static String _escapeCsv(String value) {
    final safe = _neutralizeCsvFormula(value);
    final needsQuote =
        safe.contains(',') ||
        safe.contains('"') ||
        safe.contains('\n') ||
        safe.contains('\r');
    if (!needsQuote) return safe;
    final escaped = safe.replaceAll('"', '""');
    return '"$escaped"';
  }
}
