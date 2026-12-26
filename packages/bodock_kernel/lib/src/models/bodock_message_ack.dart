import 'package:flutter/foundation.dart' show debugPrint;

/// Shared per-classroom message acknowledgement model & RTDB parser used by
/// both Bo-dock kernel MsgDock (`apps/bodock_class` / `teach.753210.xyz`) and
/// Teacher Web Console (`apps/bodock_teacher_web`).
class BodockMessageAck {
  /// Upper bound for parsed grade and class numbers to reject oversized inputs.
  static const int maxGradeOrClass = 99;

  static (int, int)? _parseGradeAndClass(String? rawGrade, String? rawClass) {
    final grade = int.tryParse(rawGrade ?? '');
    final cls = int.tryParse(rawClass ?? '');
    if (grade == null ||
        cls == null ||
        grade < 1 ||
        grade > maxGradeOrClass ||
        cls < 1 ||
        cls > maxGradeOrClass) {
      debugPrint(
        '[BodockMessageAck] Ignoring out-of-range grade/class key',
      );
      return null;
    }
    return (grade, cls);
  }

  const BodockMessageAck({
    required this.classKey,
    required this.classLabel,
    required this.response,
    required this.responseText,
    required this.respondedAtMs,
    required this.schoolCode,
    this.responderName = '',
  });

  final String classKey;
  final String classLabel;
  final String response;
  final String responseText;
  final int respondedAtMs;
  final String schoolCode;
  final String responderName;

  /// Human-readable Korean classroom label (e.g. `2-3` -> `2학년 3반`).
  String get displayLabel {
    final trimmed = classLabel.trim();
    final match = RegExp(r'^0*(\d+)[-_]0*(\d+)$').firstMatch(trimmed);
    if (match != null) {
      final parsed = _parseGradeAndClass(match.group(1), match.group(2));
      if (parsed != null) {
        return '${parsed.$1}학년 ${parsed.$2}반';
      }
    }
    return trimmed.isNotEmpty ? trimmed : classKey;
  }

  /// Maximum valid epoch milliseconds supported by Dart `DateTime`.
  static const int maxValidEpochMs = 8640000000000000;

  /// Local `HH:mm` timestamp string, or empty when timestamp is missing/out-of-range.
  String get formattedTime {
    if (respondedAtMs <= 0 || respondedAtMs > maxValidEpochMs) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(respondedAtMs);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  /// Sanitizes Firebase RTDB forbidden key characters (`. # $ [ ] /`).
  static String sanitizeResponseKey(String rawMsgId) {
    return rawMsgId.trim().replaceAll(RegExp(r'[.#$\[\]/]'), '_');
  }

  /// RTDB REST relative path (`message_responses/<encodedKey>.json`).
  static String responsePathForMessageId(String rawMsgId) {
    final safe = sanitizeResponseKey(rawMsgId);
    return 'message_responses/${Uri.encodeComponent(safe)}.json';
  }

  /// RTDB node path without `.json` suffix for `sys-rtdb` IPC (`get`/`set`).
  static String responseNodePathForMessageId(String rawMsgId) {
    final safe = sanitizeResponseKey(rawMsgId);
    return 'message_responses/${Uri.encodeComponent(safe)}';
  }

  /// Canonicalizes class keys (`1_1`, `01-01`, `1-1`, `1학년 1반` -> `1-1`).
  static String canonicalClassKey(String rawKey) {
    final trimmed = rawKey.trim();
    final dashMatch = RegExp(r'^0*(\d+)\s*[-_/]\s*0*(\d+)$').firstMatch(trimmed);
    if (dashMatch != null) {
      final parsed = _parseGradeAndClass(dashMatch.group(1), dashMatch.group(2));
      if (parsed != null) {
        return '${parsed.$1}-${parsed.$2}';
      }
      return trimmed;
    }
    final korMatch = RegExp(r'^0*(\d+)\s*학년\s*0*(\d+)\s*반$').firstMatch(trimmed);
    if (korMatch != null) {
      final parsed = _parseGradeAndClass(korMatch.group(1), korMatch.group(2));
      if (parsed != null) {
        return '${parsed.$1}-${parsed.$2}';
      }
      return trimmed;
    }
    return trimmed;
  }

  /// Parses both multi-classroom `byClass/{grade-class}` maps and legacy flat
  /// payloads (`respondedAt` / `acknowledgedAt` / `timestamp`, `classLabel` /
  /// `classKey`) while filtering by [expectedSchoolCode] and preventing hybrid
  /// fallback leaks when `byClass` exists.
  static List<BodockMessageAck> parseFromRtdb(
    Object? raw, {
    required String expectedSchoolCode,
  }) {
    if (raw is! Map) return const <BodockMessageAck>[];
    final normalizedExpected = expectedSchoolCode.trim().toLowerCase();
    final byKey = <String, BodockMessageAck>{};

    int parseCandidateTs(Object? v) {
      if (v is int) {
        return (v > 0 && v <= maxValidEpochMs) ? v : 0;
      }
      if (v is num) {
        if (v.isNaN || v.isInfinite) return 0;
        final asInt = v.toInt();
        return (asInt > 0 && asInt <= maxValidEpochMs) ? asInt : 0;
      }
      if (v is String) {
        final parsed = num.tryParse(v.trim());
        if (parsed == null || parsed.isNaN || parsed.isInfinite) return 0;
        final asInt = parsed.toInt();
        return (asInt > 0 && asInt <= maxValidEpochMs) ? asInt : 0;
      }
      return 0;
    }

    int parseTimestamp(Map<dynamic, dynamic> data) {
      for (final key in const ['respondedAt', 'acknowledgedAt', 'timestamp']) {
        final ts = parseCandidateTs(data[key]);
        if (ts > 0) return ts;
      }
      return 0;
    }

    void addEntry(String fallbackKey, Map<dynamic, dynamic> data) {
      final ts = parseTimestamp(data);
      if (ts <= 0) return;
      final school = (data['schoolCode'] ?? '').toString().trim().toLowerCase();
      if (normalizedExpected.isNotEmpty && school != normalizedExpected) {
        return;
      }
      final rawLabel = (data['classLabel'] ?? data['classKey'] ?? fallbackKey)
          .toString()
          .trim();
      final keySource = rawLabel.isNotEmpty ? rawLabel : fallbackKey;
      final key = canonicalClassKey(keySource);
      final entry = BodockMessageAck(
        classKey: key,
        classLabel: rawLabel.isNotEmpty ? rawLabel : key,
        response: (data['response'] ?? 'confirmed').toString().trim(),
        responseText: (data['responseText'] ?? '').toString().trim(),
        respondedAtMs: ts,
        schoolCode: school,
        responderName: (data['responderName'] ?? '').toString().trim(),
      );
      final prev = byKey[key];
      if (prev == null ||
          entry.respondedAtMs > prev.respondedAtMs ||
          (entry.respondedAtMs == prev.respondedAtMs &&
              (entry.responseText.length > prev.responseText.length ||
                  (entry.responseText.length == prev.responseText.length &&
                      entry.responderName.compareTo(prev.responderName) > 0)))) {
        byKey[key] = entry;
      }
    }

    final nested = raw['byClass'];
    final hasNestedEntries = nested is Map && nested.isNotEmpty;
    if (hasNestedEntries) {
      nested.forEach((k, v) {
        if (v is Map) {
          addEntry(k.toString(), v);
        }
      });
    }

    if (!hasNestedEntries && parseTimestamp(raw) > 0) {
      addEntry(
        (raw['classLabel'] ?? raw['classKey'] ?? '교실').toString(),
        raw,
      );
    }

    final list = byKey.values.toList()
      ..sort((a, b) => b.respondedAtMs.compareTo(a.respondedAtMs));
    return list;
  }

  /// Field-by-field equality check used by polling loops to skip redundant
  /// `setState()` rebuilds.
  static bool listEquals(
    List<BodockMessageAck>? a,
    List<BodockMessageAck> b,
  ) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < b.length; i++) {
      if (a[i].classKey != b[i].classKey ||
          a[i].respondedAtMs != b[i].respondedAtMs ||
          a[i].response != b[i].response ||
          a[i].responseText != b[i].responseText ||
          a[i].responderName != b[i].responderName ||
          a[i].schoolCode != b[i].schoolCode) {
        return false;
      }
    }
    return true;
  }
}
