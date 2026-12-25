import 'package:shared_preferences/shared_preferences.dart';

/// Summary of legacy Boardest `SharedPreferences` keys migrated into Bo-dock.
class BoardestMigrationReport {
  const BoardestMigrationReport({
    required this.executed,
    required this.migratedKeys,
    this.alreadyCompleted = false,
  });

  final bool executed;
  final List<String> migratedKeys;
  final bool alreadyCompleted;
}

/// One-time automatic migration loader for existing Boardest installations.
/// On first run, scans legacy SharedPreferences (`auth_*`, `bst_*`, `time_settings`,
/// `school_*`, `allergies*`) and copies missing values into Bo-dock keys without
/// overwriting user-configured Bo-dock settings.
class BoardestLegacyMigrationLoader {
  BoardestLegacyMigrationLoader._();

  static const String doneFlagKey = 'bodock_legacy_migration_v1_done';

  static const Map<String, String> _directStringMappings = {
    'bst_school_id': 'bodock_school_id_v1',
    'auth_school_id': 'bodock_school_id_v1',
    'bst_school_name': 'bodock_school_name_v1',
    'bst_school_code': 'bodock_school_code_v1',
    'bst_office_code': 'bodock_office_code_v1',
    'bst_atpt_code': 'bodock_office_code_v1',
    'bst_sd_schul_code': 'bodock_school_code_v1',
    'bst_grade': 'bodock_grade_v1',
    'bst_class_no': 'bodock_class_no_v1',
    'bst_class_num': 'bodock_class_no_v1',
    'bst_room_id': 'bodock_room_id_v1',
    'bst_dedicated_room': 'bodock_room_id_v1',
    'bst_cafeteria_num': 'bodock_cafeteria_num_v1',
    'bst_time_settings': 'bodock_time_settings_v1',
    'time_settings_json': 'bodock_time_settings_v1',
    'bst_allergies': 'bodock_meal_allergies_v1',
    'auth_teacher_email': 'bodock_teacher_email_v1',
    'auth_teacher_name': 'bodock_teacher_name_v1',
    'auth_teacher_id': 'bodock_teacher_id_v1',
    'auth_refresh_token': 'bodock_cloud_refresh_token_v1',
    'bst_comcigan_school_code': 'bodock_comcigan_code_v1',
  };

  /// Runs one-time migration if not yet completed (or when [force] is true).
  static Future<BoardestMigrationReport> runOnce({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (!force && (prefs.getBool(doneFlagKey) ?? false)) {
      return const BoardestMigrationReport(
        executed: false,
        migratedKeys: [],
        alreadyCompleted: true,
      );
    }

    final migrated = <String>[];
    final allKeys = prefs.getKeys();

    // 1. Direct known Boardest -> Bo-dock mappings.
    for (final entry in _directStringMappings.entries) {
      final legacyKey = entry.key;
      final targetKey = entry.value;
      if (!allKeys.contains(legacyKey)) continue;
      if (prefs.containsKey(targetKey)) {
        if (legacyKey == 'auth_refresh_token') {
          await prefs.remove(legacyKey);
        }
        continue;
      }

      final raw = prefs.get(legacyKey);
      if (raw is String && raw.trim().isNotEmpty) {
        await prefs.setString(targetKey, raw);
        migrated.add('$legacyKey->$targetKey');
        if (legacyKey == 'auth_refresh_token') {
          await prefs.remove(legacyKey);
        }
      } else if (raw is int) {
        await prefs.setString(targetKey, '$raw');
        migrated.add('$legacyKey->$targetKey');
      } else if (raw is List<String>) {
        await prefs.setStringList(targetKey, raw);
        migrated.add('$legacyKey->$targetKey');
      }
    }

    // 2. Preserve any additional `auth_*` and `bst_*` keys under `bodock_migrated_*`
    //    so modules can inspect legacy flags without losing data, while purging
    //    stale legacy plaintext auth secrets.
    final sensitiveKeyPattern = RegExp(
      r'(?:token|password|passwd|secret|oauth|credential|session|cookie|private_?key|api_?key|passkey|totp|otp|pin|refresh|jwt|auth_?code|bearer|pair)',
      caseSensitive: false,
    );
    for (final key in allKeys) {
      if (!key.startsWith('auth_') && !key.startsWith('bst_')) continue;
      if (_directStringMappings.containsKey(key)) continue;
      if (sensitiveKeyPattern.hasMatch(key)) {
        await prefs.remove(key);
        continue;
      }
      final target = 'bodock_migrated_$key';
      if (prefs.containsKey(target)) continue;

      final val = prefs.get(key);
      if (val is String) {
        await prefs.setString(target, val);
        migrated.add('$key->$target');
      } else if (val is bool) {
        await prefs.setBool(target, val);
        migrated.add('$key->$target');
      } else if (val is int) {
        await prefs.setInt(target, val);
        migrated.add('$key->$target');
      } else if (val is double) {
        await prefs.setDouble(target, val);
        migrated.add('$key->$target');
      } else if (val is List<String>) {
        await prefs.setStringList(target, val);
        migrated.add('$key->$target');
      }
    }

    await prefs.setBool(doneFlagKey, true);
    return BoardestMigrationReport(
      executed: true,
      migratedKeys: migrated,
    );
  }
}
