import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'bodock_error_sanitizer.dart';
import 'document_tools_service.dart';
import '../runtime/bodock_rtdb_config.dart';

/// Robust int parsing for cached/remote JSON values that may be numbers or
/// numeric strings (a plain `as num?` cast would throw on `"3"`).
int _asInt(dynamic raw, int fallback) {
  final parsed = raw is num
      ? raw.toInt()
      : int.tryParse(raw?.toString().trim() ?? '');
  return parsed ?? fallback;
}

/// Converts any JSON-decoded map to a string-keyed map without throwing.
Map<String, dynamic>? _stringKeyedMap(dynamic raw) {
  if (raw is! Map) return null;
  final out = <String, dynamic>{};
  for (final entry in raw.entries) {
    final key = entry.key?.toString() ?? '';
    if (key.isNotEmpty) out[key] = entry.value;
  }
  return out;
}

/// Represents a teacher-authored timetable adjustment (보강 / 교체 / 자습 / 단축)
/// for a specific weekday/period (or date) in `TimetableDock` and `Bodock Teacher`.
class BodockTimetableAdjustment {
  const BodockTimetableAdjustment({
    required this.id,
    required this.grade,
    required this.classNo,
    required this.weekdayIndex,
    required this.period,
    required this.subject,
    this.teacher = '',
    this.adjustmentType = '교체',
    this.note = '',
    this.updatedAtIso = '',
  });

  final String id;
  final int grade;
  final int classNo;

  /// 0 = 월, 1 = 화, 2 = 수, 3 = 목, 4 = 금
  final int weekdayIndex;

  /// 1-indexed period (1..10)
  final int period;
  final String subject;
  final String teacher;

  /// e.g. '교체', '보강', '자습', '단축'
  final String adjustmentType;
  final String note;
  final String updatedAtIso;

  String get slotKey => '${grade}_${classNo}_${weekdayIndex}_$period';

  Map<String, dynamic> toJson() => {
        'id': id,
        'grade': grade,
        'classNo': classNo,
        'weekdayIndex': weekdayIndex,
        'period': period,
        'subject': subject,
        'teacher': teacher,
        'adjustmentType': adjustmentType,
        'note': note,
        'updatedAtIso': updatedAtIso,
      };

  factory BodockTimetableAdjustment.fromJson(Map<String, dynamic> json) {
    return BodockTimetableAdjustment(
      id: json['id']?.toString() ?? '',
      grade: _asInt(json['grade'], 1),
      classNo: _asInt(json['classNo'], 1),
      weekdayIndex: _asInt(json['weekdayIndex'], 0),
      period: _asInt(json['period'], 1),
      subject: json['subject']?.toString() ?? '',
      teacher: json['teacher']?.toString() ?? '',
      adjustmentType: json['adjustmentType']?.toString() ?? '교체',
      note: json['note']?.toString() ?? '',
      updatedAtIso: json['updatedAtIso']?.toString() ?? '',
    );
  }
}

/// Persists and syncs timetable adjustments locally and to Firebase RTDB
/// (`timetable_adjustments/{schoolCode}/{grade}_{classNo}.json`).
class BodockTimetableAdjustmentService {
  BodockTimetableAdjustmentService._();

  static const String _prefKey = 'bodock_timetable_adjustments_v1';
  static const String _prefPendingKey = 'bodock_timetable_adjustments_pending_v1';
  static const String defaultRtdbBase = kBodockDefaultRtdbBaseUrl;

  static Future<List<Map<String, dynamic>>> _loadPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefPendingKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final ops = <Map<String, dynamic>>[];
        for (final e in decoded) {
          final map = _stringKeyedMap(e);
          if (map != null) ops.add(map);
        }
        return ops;
      }
    } catch (e) {
      debugPrint('[TeacherParity] Failed to read pending ops: $e');
    }
    return const [];
  }

  static Future<void> _savePending(List<Map<String, dynamic>> ops) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ops.isEmpty) {
        await prefs.remove(_prefPendingKey);
      } else {
        await prefs.setString(_prefPendingKey, jsonEncode(ops));
      }
    } catch (e) {
      debugPrint('[TeacherParity] Failed to save pending adjustment ops: $e');
    }
  }

  static Future<void> _enqueuePending(Map<String, dynamic> op) async {
    final ops = List<Map<String, dynamic>>.from(await _loadPending());
    final opKey = op['slotKey']?.toString() ?? '';
    ops.removeWhere((e) => e['slotKey']?.toString() == opKey);
    ops.add(op);
    if (ops.length > 50) {
      ops.removeRange(0, ops.length - 50);
    }
    await _savePending(ops);
  }

  static Future<int> pendingCount() async => (await _loadPending()).length;

  /// Flushes any locally queued offline timetable adjustments to RTDB.
  static Future<int> flushPendingRemote({
    required String schoolCode,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final code = schoolCode.trim();
    if (code.isEmpty) return 0;
    final ops = List<Map<String, dynamic>>.from(await _loadPending());
    if (ops.isEmpty) return 0;
    final remaining = <Map<String, dynamic>>[];
    int flushed = 0;
    final client = httpClient ?? http.Client();
    try {
      for (final op in ops) {
        final type = op['op']?.toString() ?? '';
        final slotKey = op['slotKey']?.toString() ?? '';
        final grade = _asInt(op['grade'], 1);
        final classNo = _asInt(op['classNo'], 1);
        bool ok = false;
        try {
          final uri = buildBodockRtdbUri(
            rtdbBase,
            'timetable_adjustments/$code/${grade}_$classNo/$slotKey.json',
            idToken: idToken,
          );
          if (type == 'upsert' && op['payload'] is Map) {
            final resp = await client
                .put(
                  uri,
                  headers: const {'Content-Type': 'application/json'},
                  body: jsonEncode(op['payload']),
                )
                .timeout(const Duration(seconds: 6));
            ok = resp.statusCode >= 200 && resp.statusCode < 300;
          } else if (type == 'delete') {
            final resp = await client
                .delete(uri)
                .timeout(const Duration(seconds: 6));
            ok = resp.statusCode >= 200 && resp.statusCode < 300;
          } else {
            ok = true;
          }
        } catch (e) {
          debugPrint('[TeacherParity] Pending adjustment flush failed: $e');
          ok = false;
        }
        if (ok) {
          flushed++;
        } else {
          remaining.add(op);
        }
      }
    } finally {
      if (httpClient == null) client.close();
    }
    await _savePending(remaining);
    return flushed;
  }

  static Future<List<BodockTimetableAdjustment>> loadLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final items = <BodockTimetableAdjustment>[];
        for (final m in decoded) {
          final map = _stringKeyedMap(m);
          if (map == null) continue;
          try {
            items.add(BodockTimetableAdjustment.fromJson(map));
          } catch (e) {
            // Skip a single malformed cached entry instead of discarding the whole list.
            debugPrint('[TeacherParity] Skipping malformed adjustment cache entry: $e');
          }
        }
        return items;
      }
    } catch (e) {
      debugPrint('[TeacherParity] Failed to load local cached items: $e');
    }
    return const [];
  }

  static Future<void> saveLocal(List<BodockTimetableAdjustment> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefKey,
        jsonEncode(items.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('[TeacherParity] Failed to save local adjustments: $e');
    }
  }

  static Future<List<BodockTimetableAdjustment>> upsertAdjustment(
    BodockTimetableAdjustment item, {
    String? schoolCode,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final current = List<BodockTimetableAdjustment>.from(await loadLocal());
    current.removeWhere((e) => e.slotKey == item.slotKey || e.id == item.id);
    final enriched = BodockTimetableAdjustment(
      id: item.id.isEmpty ? item.slotKey : item.id,
      grade: item.grade,
      classNo: item.classNo,
      weekdayIndex: item.weekdayIndex,
      period: item.period,
      subject: item.subject.trim(),
      teacher: item.teacher.trim(),
      adjustmentType: item.adjustmentType.trim().isEmpty
          ? '교체'
          : item.adjustmentType.trim(),
      note: item.note.trim(),
      updatedAtIso: DateTime.now().toIso8601String(),
    );
    current.add(enriched);
    await saveLocal(current);

    final code = schoolCode?.trim() ?? '';
    if (code.isNotEmpty) {
      final client = httpClient ?? http.Client();
      bool synced = false;
      try {
        final resp = await client
            .put(
              buildBodockRtdbUri(
                rtdbBase,
                'timetable_adjustments/$code/${enriched.grade}_${enriched.classNo}/${enriched.slotKey}.json',
                idToken: idToken,
              ),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(enriched.toJson()),
            )
            .timeout(const Duration(seconds: 6));
        synced = resp.statusCode >= 200 && resp.statusCode < 300;
      } catch (e) {
        debugPrint('[TeacherParity] Adjustment RTDB upsert failed: $e');
        synced = false;
      } finally {
        if (httpClient == null) client.close();
      }
      if (!synced) {
        await _enqueuePending({
          'op': 'upsert',
          'slotKey': enriched.slotKey,
          'grade': enriched.grade,
          'classNo': enriched.classNo,
          'payload': enriched.toJson(),
        });
      }
    }
    return current;
  }

  static Future<List<BodockTimetableAdjustment>> removeAdjustment(
    String slotKey, {
    String? schoolCode,
    int? grade,
    int? classNo,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final current = List<BodockTimetableAdjustment>.from(await loadLocal());
    current.removeWhere((e) => e.slotKey == slotKey || e.id == slotKey);
    await saveLocal(current);

    final code = schoolCode?.trim() ?? '';
    if (code.isNotEmpty && grade != null && classNo != null) {
      final client = httpClient ?? http.Client();
      bool synced = false;
      try {
        final resp = await client
            .delete(
              buildBodockRtdbUri(
                rtdbBase,
                'timetable_adjustments/$code/${grade}_$classNo/$slotKey.json',
                idToken: idToken,
              ),
            )
            .timeout(const Duration(seconds: 6));
        synced = resp.statusCode >= 200 && resp.statusCode < 300;
      } catch (e) {
        debugPrint('[TeacherParity] Adjustment RTDB delete failed: $e');
        synced = false;
      } finally {
        if (httpClient == null) client.close();
      }
      if (!synced) {
        await _enqueuePending({
          'op': 'delete',
          'slotKey': slotKey,
          'grade': grade,
          'classNo': classNo,
        });
      }
    }
    return current;
  }

  static Future<List<BodockTimetableAdjustment>> fetchRemote({
    required String schoolCode,
    required int grade,
    required int classNo,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final code = schoolCode.trim();
    if (code.isEmpty) return loadLocal();
    await flushPendingRemote(
      schoolCode: code,
      idToken: idToken,
      httpClient: httpClient,
      rtdbBase: rtdbBase,
    );
    final pendingOps = await _loadPending();
    final client = httpClient ?? http.Client();
    try {
      final resp = await client
          .get(
            buildBodockRtdbUri(
              rtdbBase,
              'timetable_adjustments/$code/${grade}_$classNo.json',
              idToken: idToken,
            ),
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final trimmed = resp.body.trim();
        final remote = <BodockTimetableAdjustment>[];
        if (trimmed.isNotEmpty && trimmed != 'null') {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map) {
            for (final m in decoded.values) {
              final map = _stringKeyedMap(m);
              if (map == null) continue;
              try {
                remote.add(BodockTimetableAdjustment.fromJson(map));
              } catch (e) {
                debugPrint('[TeacherParity] Skipping malformed remote adjustment: $e');
              }
            }
          }
        }
        // Preserve any still-unflushed local offline mutations on top of remote.
        final merged = List<BodockTimetableAdjustment>.from(remote);
        for (final op in pendingOps) {
          final slotKey = op['slotKey']?.toString() ?? '';
          if (slotKey.isEmpty) continue;
          merged.removeWhere((e) => e.slotKey == slotKey || e.id == slotKey);
          final payload = _stringKeyedMap(op['payload']);
          if (op['op'] == 'upsert' && payload != null) {
            merged.add(BodockTimetableAdjustment.fromJson(payload));
          }
        }
        await saveLocal(merged);
        return merged;
      }
    } catch (e) {
      debugPrint('[TeacherParity] Adjustment RTDB sync failed: $e');
    } finally {
      if (httpClient == null) client.close();
    }
    return loadLocal();
  }
}

/// Special classroom operation modes matching Boardest's `specialClassroomType` (0..3).
enum BodockSpecialRoomType {
  regularClassroom(0, '일반 교실'),
  dedicatedTeacherRoom(1, '전용교사실 · 교수학습실'),
  fixedTeacherSpecialRoom(2, '교사 1인 고정 특별실'),
  reservableSpecialRoom(3, '예약식 특별실');

  const BodockSpecialRoomType(this.code, this.label);
  final int code;
  final String label;

  static BodockSpecialRoomType fromCode(int code) {
    return BodockSpecialRoomType.values.firstWhere(
      (e) => e.code == code,
      orElse: () => BodockSpecialRoomType.regularClassroom,
    );
  }
}

/// A reservation slot for a reservable special classroom (특별실 예약).
class BodockSpecialRoomReservation {
  const BodockSpecialRoomReservation({
    required this.id,
    required this.roomId,
    required this.roomName,
    required this.date,
    required this.period,
    required this.grade,
    required this.classNo,
    required this.subject,
    required this.teacherName,
  });

  final String id;
  final String roomId;
  final String roomName;
  final String date; // YYYY-MM-DD
  final int period;
  final int grade;
  final int classNo;
  final String subject;
  final String teacherName;

  String get classLabel => '$grade학년 $classNo반';

  Map<String, dynamic> toJson() => {
        'id': id,
        'roomId': roomId,
        'roomName': roomName,
        'date': date,
        'period': period,
        'grade': grade,
        'classNo': classNo,
        'subject': subject,
        'teacherName': teacherName,
      };

  factory BodockSpecialRoomReservation.fromJson(Map<String, dynamic> json) {
    return BodockSpecialRoomReservation(
      id: json['id']?.toString() ?? '',
      roomId: json['roomId']?.toString() ?? 'room_sci',
      roomName: json['roomName']?.toString() ?? '과학실',
      date: json['date']?.toString() ?? '',
      period: _asInt(json['period'], 1),
      grade: _asInt(json['grade'], 1),
      classNo: _asInt(json['classNo'], 1),
      subject: json['subject']?.toString() ?? '',
      teacherName: json['teacherName']?.toString() ?? '',
    );
  }
}

/// Manages Special Classroom (특별실) configuration, room tags, and reservations.
class BodockSpecialRoomService {
  BodockSpecialRoomService._();

  static const String _prefType = 'bodock_special_room_type_v1';
  static const String _prefRoomName = 'bodock_special_room_name_v1';
  static const String _prefTeacherAbbr = 'bodock_special_teacher_abbr_v1';
  static const String _prefReservations = 'bodock_special_room_reservations_v1';
  static const String _prefPendingReservations =
      'bodock_special_room_reservations_pending_v1';
  static const String defaultRtdbBase = kBodockDefaultRtdbBaseUrl;

  static Future<List<Map<String, dynamic>>> _loadPendingReservations() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefPendingReservations);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final ops = <Map<String, dynamic>>[];
        for (final e in decoded) {
          final map = _stringKeyedMap(e);
          if (map != null) ops.add(map);
        }
        return ops;
      }
    } catch (e) {
      debugPrint('[TeacherParity] Failed to read pending ops: $e');
    }
    return const [];
  }

  static Future<void> _savePendingReservations(
    List<Map<String, dynamic>> ops,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (ops.isEmpty) {
        await prefs.remove(_prefPendingReservations);
      } else {
        await prefs.setString(_prefPendingReservations, jsonEncode(ops));
      }
    } catch (e) {
      debugPrint('[TeacherParity] Failed to save pending reservation ops: $e');
    }
  }

  static Future<void> _enqueuePendingReservation(
    Map<String, dynamic> op,
  ) async {
    final ops = List<Map<String, dynamic>>.from(
      await _loadPendingReservations(),
    );
    final opId = op['id']?.toString() ?? '';
    ops.removeWhere((e) => e['id']?.toString() == opId);
    ops.add(op);
    if (ops.length > 50) {
      ops.removeRange(0, ops.length - 50);
    }
    await _savePendingReservations(ops);
  }

  static Future<int> pendingReservationCount() async =>
      (await _loadPendingReservations()).length;

  /// Flushes queued offline special-room reservation mutations to RTDB.
  static Future<int> flushPendingReservationsRemote({
    required String schoolCode,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final code = schoolCode.trim();
    if (code.isEmpty) return 0;
    final ops = List<Map<String, dynamic>>.from(
      await _loadPendingReservations(),
    );
    if (ops.isEmpty) return 0;
    final remaining = <Map<String, dynamic>>[];
    int flushed = 0;
    final client = httpClient ?? http.Client();
    try {
      for (final op in ops) {
        final type = op['op']?.toString() ?? '';
        final id = op['id']?.toString() ?? '';
        final roomId = op['roomId']?.toString() ?? '';
        if (id.isEmpty || roomId.isEmpty) continue;
        bool ok = false;
        try {
          final uri = buildBodockRtdbUri(
            rtdbBase,
            'special_rooms/$code/$roomId/reservations/$id.json',
            idToken: idToken,
          );
          if (type == 'add' && op['payload'] is Map) {
            final resp = await client
                .put(
                  uri,
                  headers: const {'Content-Type': 'application/json'},
                  body: jsonEncode(op['payload']),
                )
                .timeout(const Duration(seconds: 6));
            ok = resp.statusCode >= 200 && resp.statusCode < 300;
          } else if (type == 'delete') {
            final resp = await client
                .delete(uri)
                .timeout(const Duration(seconds: 6));
            ok = resp.statusCode >= 200 && resp.statusCode < 300;
          } else {
            ok = true;
          }
        } catch (e) {
          debugPrint('[TeacherParity] Pending reservation flush failed: $e');
          ok = false;
        }
        if (ok) {
          flushed++;
        } else {
          remaining.add(op);
        }
      }
    } finally {
      if (httpClient == null) client.close();
    }
    await _savePendingReservations(remaining);
    return flushed;
  }

  static Future<({BodockSpecialRoomType type, String roomName, String teacherAbbr})>
      loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final code = prefs.getInt(_prefType) ?? 0;
      final roomName = prefs.getString(_prefRoomName) ?? '';
      final abbr = prefs.getString(_prefTeacherAbbr) ?? '';
      return (
        type: BodockSpecialRoomType.fromCode(code),
        roomName: roomName,
        teacherAbbr: abbr,
      );
    } catch (e) {
      debugPrint(
        '[TeacherParity] Failed to load teacher profile prefs: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return (
        type: BodockSpecialRoomType.regularClassroom,
        roomName: '',
        teacherAbbr: '',
      );
    }
  }

  static Future<void> saveSettings({
    required BodockSpecialRoomType type,
    required String roomName,
    String teacherAbbr = '',
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefType, type.code);
      await prefs.setString(_prefRoomName, roomName.trim());
      await prefs.setString(_prefTeacherAbbr, teacherAbbr.trim());
    } catch (e) {
      debugPrint('[TeacherParity] Failed to save teacher profile prefs: $e');
    }
  }

  static Future<List<BodockSpecialRoomReservation>> loadReservations() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefReservations);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final items = <BodockSpecialRoomReservation>[];
        for (final m in decoded) {
          final map = _stringKeyedMap(m);
          if (map == null) continue;
          try {
            items.add(BodockSpecialRoomReservation.fromJson(map));
          } catch (e) {
            // Skip a single malformed cached reservation instead of dropping the list.
            debugPrint('[TeacherParity] Skipping malformed reservation cache entry: $e');
          }
        }
        return items;
      }
    } catch (e) {
      debugPrint('[TeacherParity] Failed to load local cached items: $e');
    }
    return const [];
  }

  static Future<List<BodockSpecialRoomReservation>> addReservation(
    BodockSpecialRoomReservation res, {
    String? schoolCode,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final list = List<BodockSpecialRoomReservation>.from(
      await loadReservations(),
    );
    list.removeWhere(
      (r) =>
          r.roomId == res.roomId &&
          r.date == res.date &&
          r.period == res.period,
    );
    list.add(res);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefReservations,
        jsonEncode(list.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('[TeacherParity] Failed to persist reservations: $e');
    }

    final code = schoolCode?.trim() ?? '';
    if (code.isNotEmpty) {
      final client = httpClient ?? http.Client();
      bool synced = false;
      try {
        final resp = await client
            .put(
              buildBodockRtdbUri(
                rtdbBase,
                'special_rooms/$code/${res.roomId}/reservations/${res.id}.json',
                idToken: idToken,
              ),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(res.toJson()),
            )
            .timeout(const Duration(seconds: 6));
        synced = resp.statusCode >= 200 && resp.statusCode < 300;
      } catch (e) {
        debugPrint('[TeacherParity] Reservation RTDB add failed: $e');
        synced = false;
      } finally {
        if (httpClient == null) client.close();
      }
      if (!synced) {
        await _enqueuePendingReservation({
          'op': 'add',
          'id': res.id,
          'roomId': res.roomId,
          'payload': res.toJson(),
        });
      }
    }
    return list;
  }

  static Future<List<BodockSpecialRoomReservation>> removeReservation(
    String id, {
    String? schoolCode,
    String? roomId,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final list = List<BodockSpecialRoomReservation>.from(
      await loadReservations(),
    );
    list.removeWhere((r) => r.id == id);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefReservations,
        jsonEncode(list.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('[TeacherParity] Failed to persist reservations: $e');
    }

    final code = schoolCode?.trim() ?? '';
    if (code.isNotEmpty && roomId != null && roomId.isNotEmpty) {
      final client = httpClient ?? http.Client();
      bool synced = false;
      try {
        final resp = await client
            .delete(
              buildBodockRtdbUri(
                rtdbBase,
                'special_rooms/$code/$roomId/reservations/$id.json',
                idToken: idToken,
              ),
            )
            .timeout(const Duration(seconds: 6));
        synced = resp.statusCode >= 200 && resp.statusCode < 300;
      } catch (e) {
        debugPrint('[TeacherParity] Reservation RTDB delete failed: $e');
        synced = false;
      } finally {
        if (httpClient == null) client.close();
      }
      if (!synced) {
        await _enqueuePendingReservation({
          'op': 'delete',
          'id': id,
          'roomId': roomId,
        });
      }
    }
    return list;
  }

  /// Fetches remote special-room reservations from RTDB and updates local cache.
  static Future<List<BodockSpecialRoomReservation>> fetchReservationsRemote({
    required String schoolCode,
    required String roomId,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final code = schoolCode.trim();
    final cleanRoom = roomId.trim();
    if (code.isEmpty || cleanRoom.isEmpty) return loadReservations();
    await flushPendingReservationsRemote(
      schoolCode: code,
      idToken: idToken,
      httpClient: httpClient,
      rtdbBase: rtdbBase,
    );
    final pendingOps = await _loadPendingReservations();
    final client = httpClient ?? http.Client();
    try {
      final resp = await client
          .get(
            buildBodockRtdbUri(
              rtdbBase,
              'special_rooms/$code/$cleanRoom/reservations.json',
              idToken: idToken,
            ),
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final trimmed = resp.body.trim();
        final remote = <BodockSpecialRoomReservation>[];
        if (trimmed.isNotEmpty && trimmed != 'null') {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map) {
            for (final v in decoded.values) {
              final map = _stringKeyedMap(v);
              if (map == null) continue;
              try {
                remote.add(BodockSpecialRoomReservation.fromJson(map));
              } catch (e) {
                debugPrint('[TeacherParity] Skipping malformed remote reservation: $e');
              }
            }
          }
        }
        final merged = List<BodockSpecialRoomReservation>.from(remote);
        for (final op in pendingOps) {
          if (op['roomId']?.toString() != cleanRoom) continue;
          final id = op['id']?.toString() ?? '';
          if (id.isEmpty) continue;
          merged.removeWhere((r) => r.id == id);
          final payload = _stringKeyedMap(op['payload']);
          if (op['op'] == 'add' && payload != null) {
            merged.add(BodockSpecialRoomReservation.fromJson(payload));
          }
        }
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            _prefReservations,
            jsonEncode(merged.map((e) => e.toJson()).toList()),
          );
        } catch (e) {
          debugPrint('[TeacherParity] Failed to cache merged reservations: $e');
        }
        return merged;
      }
    } catch (e) {
      debugPrint('[TeacherParity] Reservation RTDB sync failed: $e');
    } finally {
      if (httpClient == null) client.close();
    }
    return loadReservations();
  }
}

/// Resolved timetable slot for a special classroom (특별실) showing which
/// visiting class (`X학년 Y반`) is scheduled or reserved for a weekday and period.
class BodockSpecialRoomSlot {
  const BodockSpecialRoomSlot({
    required this.weekdayIndex,
    required this.period,
    required this.grade,
    required this.classNo,
    required this.subject,
    required this.teacher,
    this.isReservation = false,
    this.reservationId,
    this.roomName = '',
  });

  /// 0 = 월, 1 = 화, 2 = 수, 3 = 목, 4 = 금
  final int weekdayIndex;

  /// 1-indexed period (1..10)
  final int period;
  final int grade;
  final int classNo;
  final String subject;
  final String teacher;
  final bool isReservation;
  final String? reservationId;
  final String roomName;

  /// Visiting class label formatted as `X학년 Y반`.
  String get classLabel => '$grade학년 $classNo반';

  Map<String, dynamic> toJson() => {
        'weekdayIndex': weekdayIndex,
        'period': period,
        'grade': grade,
        'classNo': classNo,
        'classLabel': classLabel,
        'subject': subject,
        'teacher': teacher,
        'isReservation': isReservation,
        if (reservationId != null) 'reservationId': reservationId,
        if (roomName.isNotEmpty) 'roomName': roomName,
      };
}

/// Resolves special classroom weekly timetables by reverse-looking up visiting
/// classes (`X학년 Y반`) from a school-wide Comcigan timetable map and merging
/// [BodockSpecialRoomReservation] overrides for reservable special rooms.
class BodockSpecialRoomTimetableResolver {
  BodockSpecialRoomTimetableResolver._();

  /// Reverse-lookups the visiting class (`X학년 Y반`) for [teacherAbbr] at
  /// [weekdayIndex] (0..4, Mon..Fri) and 1-indexed [period] (1..10), matching
  /// Boardest's `findClassByTeacherAndPeriod`.
  ///
  /// [schoolTimetables] is keyed by `"grade-classNo"` -> weekday `0..4` ->
  /// period `0..9` -> `{subject, teacher}`.
  static BodockSpecialRoomSlot? findVisitingClass(
    Map<String, List<List<Map<String, dynamic>>>> schoolTimetables,
    String teacherAbbr,
    int weekdayIndex,
    int period,
  ) {
    final target = teacherAbbr.replaceAll('*', '').trim();
    if (target.isEmpty || weekdayIndex < 0 || weekdayIndex > 4 || period < 1) {
      return null;
    }
    final periodIndex = period - 1;

    for (final entry in schoolTimetables.entries) {
      final parsed = _parseClassKey(entry.key);
      if (parsed == null) continue;

      final days = entry.value;
      if (weekdayIndex >= days.length) continue;
      final periods = days[weekdayIndex];
      if (periodIndex >= periods.length) continue;

      final cell = periods[periodIndex];
      final cellTeacher = (cell['teacher'] ?? '').toString().trim();
      if (!_matchesTeacher(cellTeacher, target)) continue;

      final cellSubject = (cell['subject'] ?? '').toString().trim();
      return BodockSpecialRoomSlot(
        weekdayIndex: weekdayIndex,
        period: period,
        grade: parsed.grade,
        classNo: parsed.classNo,
        subject: cellSubject,
        teacher: cellTeacher,
      );
    }
    return null;
  }

  /// Builds a 5-day (Mon..Fri) x [maxPeriods] special-room timetable grid.
  ///
  /// Base slots are reverse-looked up from [schoolTimetables] using
  /// [teacherAbbr]. When [type] is [BodockSpecialRoomType.reservableSpecialRoom],
  /// matching [reservations] take priority and override Comcigan slots.
  static List<List<BodockSpecialRoomSlot?>> buildWeeklyGrid({
    required Map<String, List<List<Map<String, dynamic>>>> schoolTimetables,
    required String teacherAbbr,
    BodockSpecialRoomType type = BodockSpecialRoomType.fixedTeacherSpecialRoom,
    List<BodockSpecialRoomReservation> reservations = const [],
    String? roomId,
    DateTime? weekStartMonday,
    int maxPeriods = 8,
  }) {
    final periodCount = maxPeriods.clamp(1, 10);
    final grid = List<List<BodockSpecialRoomSlot?>>.generate(
      5,
      (dayIdx) => List<BodockSpecialRoomSlot?>.generate(
        periodCount,
        (pIdx) => findVisitingClass(
          schoolTimetables,
          teacherAbbr,
          dayIdx,
          pIdx + 1,
        ),
      ),
    );

    if (type != BodockSpecialRoomType.reservableSpecialRoom ||
        reservations.isEmpty) {
      return grid;
    }

    final normalizedRoomId = roomId?.trim() ?? '';
    final weekStart = weekStartMonday != null
        ? DateTime(
            weekStartMonday.year,
            weekStartMonday.month,
            weekStartMonday.day,
          )
        : null;
    final weekEnd = weekStart?.add(const Duration(days: 4));

    for (final res in reservations) {
      if (normalizedRoomId.isNotEmpty && res.roomId.trim() != normalizedRoomId) {
        continue;
      }
      final parsedDate = DateTime.tryParse(res.date.trim());
      if (parsedDate == null) continue;
      final resDay = DateTime(parsedDate.year, parsedDate.month, parsedDate.day);

      if (weekStart != null && weekEnd != null) {
        if (resDay.isBefore(weekStart) || resDay.isAfter(weekEnd)) {
          continue;
        }
      }

      final dayIdx = resDay.weekday - 1;
      if (dayIdx < 0 || dayIdx >= 5) continue;
      final periodIdx = res.period - 1;
      if (periodIdx < 0 || periodIdx >= periodCount) continue;

      grid[dayIdx][periodIdx] = BodockSpecialRoomSlot(
        weekdayIndex: dayIdx,
        period: res.period,
        grade: res.grade,
        classNo: res.classNo,
        subject: res.subject,
        teacher: res.teacherName,
        isReservation: true,
        reservationId: res.id,
        roomName: res.roomName,
      );
    }

    return grid;
  }

  static ({int grade, int classNo})? _parseClassKey(String key) {
    final parts = key.trim().split('-');
    if (parts.length != 2) return null;
    final grade = int.tryParse(parts[0].trim());
    final classNo = int.tryParse(parts[1].trim());
    if (grade == null || classNo == null || grade <= 0 || classNo <= 0) {
      return null;
    }
    return (grade: grade, classNo: classNo);
  }

  static bool _matchesTeacher(String cellTeacher, String targetAbbr) {
    final cell = cellTeacher.replaceAll('*', '').trim();
    if (cell.isEmpty || targetAbbr.isEmpty) return false;
    if (cell == targetAbbr) return true;
    if (targetAbbr.length >= 2 && cell.contains(targetAbbr)) return true;
    if (cell.length >= 2 && targetAbbr.contains(cell)) return true;
    return false;
  }
}

/// Curated Korean textbook metadata entry for Textbook Photo Lookup & Cover Binding.
class BodockTextbookCatalogEntry {
  const BodockTextbookCatalogEntry({
    required this.id,
    required this.subject,
    required this.title,
    required this.publisher,
    required this.schoolLevel,
    required this.accentColorArgb,
    this.imageUrl = '',
  });

  final String id;
  final String subject;
  final String title;
  final String publisher;
  final String schoolLevel; // '초등', '중등', '고등'
  final int accentColorArgb;
  final String imageUrl;
}

/// Textbook Photo Lookup service (`교과서 사진 검색`) allowing teachers to search
/// Korean textbooks by subject/publisher, inspect or customize cover URLs, and bind
/// them into [BodockTextbookCoverService] for the `bodock_current_class` widget.
class BodockTextbookLookupService {
  BodockTextbookLookupService._();

  static const List<BodockTextbookCatalogEntry> builtInCatalog = [
    BodockTextbookCatalogEntry(
      id: 'tb_kor_m',
      subject: '국어',
      title: '중학교 국어 1-1',
      publisher: '비상교육',
      schoolLevel: '중등',
      accentColorArgb: 0xFFEF4444,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_kor_h',
      subject: '국어',
      title: '공통국어 1',
      publisher: '미래엔',
      schoolLevel: '고등',
      accentColorArgb: 0xFFF97316,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_math_m',
      subject: '수학',
      title: '중학교 수학 2',
      publisher: '천재교육',
      schoolLevel: '중등',
      accentColorArgb: 0xFF3B82F6,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_math_h',
      subject: '수학',
      title: '공통수학 1',
      publisher: '좋은책신사고',
      schoolLevel: '고등',
      accentColorArgb: 0xFF2563EB,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_eng_m',
      subject: '영어',
      title: '중학교 영어 2',
      publisher: '동아출판',
      schoolLevel: '중등',
      accentColorArgb: 0xFF8B5CF6,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_eng_h',
      subject: '영어',
      title: '공통영어 1',
      publisher: '능률(NE)',
      schoolLevel: '고등',
      accentColorArgb: 0xFF7C3AED,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_sci_h',
      subject: '통합과학',
      title: '통합과학 1',
      publisher: '비상교육',
      schoolLevel: '고등',
      accentColorArgb: 0xFF06B6D4,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_phy_h',
      subject: '물리',
      title: '물리학 I',
      publisher: '천재교육',
      schoolLevel: '고등',
      accentColorArgb: 0xFF0EA5E9,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_chem_h',
      subject: '화학',
      title: '화학 I',
      publisher: '미래엔',
      schoolLevel: '고등',
      accentColorArgb: 0xFF14B8A6,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_soc_h',
      subject: '통합사회',
      title: '통합사회 1',
      publisher: '천재교육',
      schoolLevel: '고등',
      accentColorArgb: 0xFF10B981,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_hist_h',
      subject: '한국사',
      title: '한국사 1',
      publisher: '지학사',
      schoolLevel: '고등',
      accentColorArgb: 0xFFD97706,
    ),
    BodockTextbookCatalogEntry(
      id: 'tb_info_h',
      subject: '정보',
      title: '정보',
      publisher: '씨마스',
      schoolLevel: '고등',
      accentColorArgb: 0xFF22D3EE,
    ),
  ];

  static List<BodockTextbookCatalogEntry> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return builtInCatalog;
    return builtInCatalog.where((entry) {
      return entry.subject.toLowerCase().contains(q) ||
          entry.title.toLowerCase().contains(q) ||
          entry.publisher.toLowerCase().contains(q) ||
          entry.schoolLevel.toLowerCase().contains(q);
    }).toList();
  }

  /// Generates a styled SVG data URI textbook cover when no external image URL is supplied,
  /// or binds an explicit photo URL/local path into [BodockTextbookCoverService].
  static String _escapeXml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  static String buildGeneratedCoverDataUri(BodockTextbookCatalogEntry entry) {
    final hex = (entry.accentColorArgb & 0xFFFFFF)
        .toRadixString(16)
        .padLeft(6, '0');
    final safeLevel = _escapeXml(entry.schoolLevel);
    final safePublisher = _escapeXml(entry.publisher);
    final safeSubject = _escapeXml(entry.subject);
    final safeTitle = _escapeXml(entry.title);
    final svg = '<svg xmlns="http://www.w3.org/2000/svg" width="240" height="320" viewBox="0 0 240 320">'
        '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">'
        '<stop offset="0%" stop-color="#0A0D14"/><stop offset="100%" stop-color="#$hex"/>'
        '</linearGradient></defs>'
        '<rect width="240" height="320" rx="18" fill="url(#g)"/>'
        '<rect x="18" y="20" width="204" height="280" rx="12" fill="none" stroke="rgba(255,255,255,0.28)" stroke-width="2"/>'
        '<text x="30" y="64" fill="#22D3EE" font-family="sans-serif" font-size="14" font-weight="bold">$safeLevel · $safePublisher</text>'
        '<text x="30" y="132" fill="#FFFFFF" font-family="sans-serif" font-size="28" font-weight="bold">$safeSubject</text>'
        '<text x="30" y="172" fill="#E2E8F0" font-family="sans-serif" font-size="16">$safeTitle</text>'
        '<text x="30" y="276" fill="rgba(255,255,255,0.7)" font-family="sans-serif" font-size="12">Bodock Textbook Cover</text>'
        '</svg>';
    return 'data:image/svg+xml;base64,${base64Encode(utf8.encode(svg))}';
  }

  static Future<String> bindCatalogEntry(
    BodockTextbookCatalogEntry entry, {
    String? customImageUrlOrPath,
  }) async {
    final resolved = (customImageUrlOrPath != null &&
            customImageUrlOrPath.trim().isNotEmpty)
        ? customImageUrlOrPath.trim()
        : (entry.imageUrl.isNotEmpty
            ? entry.imageUrl
            : buildGeneratedCoverDataUri(entry));
    await BodockTextbookCoverService.bindCover(
      subject: entry.subject,
      coverPathOrUrl: resolved,
    );
    return resolved;
  }
}

/// Meal dish voting service (`급식 메뉴 투표`) synced locally & to RTDB `meal_votes/`.
class BodockMealVoteService {
  BodockMealVoteService._();

  static const String _prefKey = 'bodock_meal_votes_v1';
  static const String defaultRtdbBase = kBodockDefaultRtdbBaseUrl;

  static Future<Map<String, int>> loadVotesForDate(String dateKey) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('${_prefKey}_$dateKey');
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), _asInt(v, 0)),
        );
      }
    } catch (e) {
      debugPrint('[TeacherParity] Failed to load meal votes: $e');
    }
    return {};
  }

  static Future<Map<String, int>> voteDish({
    required String dateKey,
    required String dishName,
    String? schoolCode,
    String? idToken,
    http.Client? httpClient,
    String rtdbBase = defaultRtdbBase,
  }) async {
    final votes = Map<String, int>.from(await loadVotesForDate(dateKey));
    final cleanDish = dishName.trim();
    if (cleanDish.isEmpty) return votes;
    final nextCount = (votes[cleanDish] ?? 0) + 1;
    votes[cleanDish] = nextCount;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('${_prefKey}_$dateKey', jsonEncode(votes));
    } catch (e) {
      debugPrint('[TeacherParity] Failed to save meal votes: $e');
    }

    final code = schoolCode?.trim() ?? '';
    if (code.isNotEmpty) {
      final safeDish = cleanDish.replaceAll(RegExp(r'[.#$\[\]/]'), '_');
      // `dateKey` comes from UI callers; scrub RTDB-illegal path characters too.
      final safeDate = dateKey.trim().replaceAll(RegExp(r'[.#$\[\]/]'), '_');
      final client = httpClient ?? http.Client();
      try {
        await client
            .put(
              buildBodockRtdbUri(
                rtdbBase,
                'meal_votes/$code/$safeDate/$safeDish.json',
                idToken: idToken,
              ),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(nextCount),
            )
            .timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('[TeacherParity] Meal vote RTDB update failed: $e');
      } finally {
        if (httpClient == null) client.close();
      }
    }
    return votes;
  }
}
