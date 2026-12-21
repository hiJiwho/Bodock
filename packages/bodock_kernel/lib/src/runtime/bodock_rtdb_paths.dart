/// Shared RTDB path builder and key normalizer for Bo-dock classroom,
/// teacher web, and kernel sync paths.
///
/// Centralizes:
/// - `schoolCode` normalization (trim, lowercase, forbidden RTDB key chars
///   `.#$[]/` and whitespace replaced with `_`, preserving Korean/Unicode)
/// - `classKey` normalization (`{grade}-{classNo}` without zero-padding,
///   supporting `3-2`, `3_2`, `03-02`, `3/2`, `3학년 2반`, `ALL`, `HALL_n`)
/// - Consistent single `Uri.encodeComponent` per path segment so Korean
///   school names and special characters match identically across clients.
class BodockRtdbPaths {
  const BodockRtdbPaths._();

  static final RegExp _forbiddenKeyChars = RegExp(r'[.#$\[\]/\s]+');
  static final RegExp _numericClassRe = RegExp(r'^0*(\d+)\s*[-_/]\s*0*(\d+)$');
  static final RegExp _koreanClassRe = RegExp(r'^0*(\d+)\s*학년\s*0*(\d+)\s*반$');

  /// Normalizes a school identifier for RTDB keys while preserving Unicode/Korean.
  static String normalizeSchoolCode(
    String raw, {
    String fallback = '',
    int maxLength = 48,
  }) {
    var cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(_forbiddenKeyChars, '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (cleaned.length > maxLength) {
      cleaned = cleaned.substring(0, maxLength);
    }
    return cleaned.isNotEmpty ? cleaned : fallback;
  }

  /// Normalizes an arbitrary RTDB key segment (e.g. msgId, participantId).
  static String normalizeKeySegment(String raw, {String fallback = ''}) {
    final cleaned = raw.trim().replaceAll(_forbiddenKeyChars, '_');
    return cleaned.isNotEmpty ? cleaned : fallback;
  }

  /// Normalizes a class identifier to canonical `{grade}-{classNo}` without
  /// leading zeros, or preserves broadcast keys (`ALL`, `HALL_n`).
  static String normalizeClassKey({
    int? grade,
    int? classNo,
    String? raw,
  }) {
    if (grade != null && classNo != null && grade > 0 && classNo > 0) {
      return '$grade-$classNo';
    }
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return '';
    final upper = trimmed.toUpperCase();
    if (upper == 'ALL' || upper.startsWith('HALL_')) {
      return upper.replaceAll(_forbiddenKeyChars, '_');
    }
    final numMatch = _numericClassRe.firstMatch(trimmed);
    if (numMatch != null) {
      final g = int.tryParse(numMatch.group(1)!) ?? 0;
      final c = int.tryParse(numMatch.group(2)!) ?? 0;
      if (g > 0 && c > 0) return '$g-$c';
    }
    final krMatch = _koreanClassRe.firstMatch(trimmed);
    if (krMatch != null) {
      final g = int.tryParse(krMatch.group(1)!) ?? 0;
      final c = int.tryParse(krMatch.group(2)!) ?? 0;
      if (g > 0 && c > 0) return '$g-$c';
    }
    return trimmed.replaceAll(_forbiddenKeyChars, '_');
  }

  /// Parses canonical `(grade, classNo)` from a normalized or raw class key.
  /// Returns `null` for broadcast keys (`ALL`, `HALL_n`) or unparseable values.
  static ({int grade, int classNo})? tryParseGradeClass(String raw) {
    final canonical = normalizeClassKey(raw: raw);
    final m = RegExp(r'^(\d+)-(\d+)$').firstMatch(canonical);
    if (m == null) return null;
    final g = int.tryParse(m.group(1)!) ?? 0;
    final c = int.tryParse(m.group(2)!) ?? 0;
    if (g <= 0 || c <= 0) return null;
    return (grade: g, classNo: c);
  }

  static String _enc(String segment) => Uri.encodeComponent(segment);

  /// `class_tasks/{schoolCode}/{grade}-{classNo}` (URL-encoded per segment).
  static String classTasksPath(
    String school, {
    int? grade,
    int? classNo,
    String? classKey,
    bool withJsonSuffix = false,
  }) {
    final s = normalizeSchoolCode(school);
    final ck = normalizeClassKey(grade: grade, classNo: classNo, raw: classKey);
    final base = 'class_tasks/${_enc(s)}/${_enc(ck)}';
    return withJsonSuffix ? '$base.json' : base;
  }

  /// Raw (unencoded) RTDB doc ID for `eat_calls`: `{school}_{grade}_{classNo}`
  /// or `{school}_ALL` / `{school}_HALL_1`.
  static String eatCallDocId(
    String school, {
    int? grade,
    int? classNo,
    String? targetKey,
  }) {
    final s = normalizeSchoolCode(school);
    final ck = normalizeClassKey(grade: grade, classNo: classNo, raw: targetKey);
    final suffix = (ck == 'ALL' || ck.startsWith('HALL_'))
        ? ck
        : ck.replaceAll('-', '_');
    return '${s}_$suffix';
  }

  /// `eat_calls/{encodedDocId}` (URL-encoded).
  static String eatCallPath(
    String school, {
    int? grade,
    int? classNo,
    String? targetKey,
    bool withJsonSuffix = false,
  }) {
    final docId = eatCallDocId(
      school,
      grade: grade,
      classNo: classNo,
      targetKey: targetKey,
    );
    final base = 'eat_calls/${_enc(docId)}';
    return withJsonSuffix ? '$base.json' : base;
  }

  /// `meal_calls/{encodedSchool}/latest`.
  static String mealCallLatestPath(
    String school, {
    bool withJsonSuffix = false,
  }) {
    final s = normalizeSchoolCode(school);
    final base = 'meal_calls/${_enc(s)}/latest';
    return withJsonSuffix ? '$base.json' : base;
  }

  /// `message_responses/{encodedMsgId}`.
  static String messageResponsePath(
    String msgId, {
    bool withJsonSuffix = false,
  }) {
    final safe = normalizeKeySegment(msgId);
    final base = 'message_responses/${_enc(safe)}';
    return withJsonSuffix ? '$base.json' : base;
  }

  /// `messages/{encodedSchool}/{encodedClassKey}/latest`.
  static String messageLatestPath(
    String school, {
    int? grade,
    int? classNo,
    String? classKey,
    bool withJsonSuffix = false,
  }) {
    final s = normalizeSchoolCode(school);
    final ck = normalizeClassKey(
      grade: grade,
      classNo: classNo,
      raw: classKey ?? 'ALL',
    );
    final base = 'messages/${_enc(s)}/${_enc(ck.isEmpty ? 'ALL' : ck)}/latest';
    return withJsonSuffix ? '$base.json' : base;
  }

  /// `class_sessions/{encodedSchool}/{encodedClassKey}`.
  static String classSessionPath(
    String school, {
    int? grade,
    int? classNo,
    String? classKey,
    String? subPath,
    bool withJsonSuffix = false,
  }) {
    final s = normalizeSchoolCode(school, fallback: 'school');
    final ck = normalizeClassKey(grade: grade, classNo: classNo, raw: classKey);
    final safeClass = ck.isNotEmpty ? ck : '1-1';
    final base = subPath != null && subPath.trim().isNotEmpty
        ? 'class_sessions/${_enc(s)}/${_enc(safeClass)}/${subPath.trim()}'
        : 'class_sessions/${_enc(s)}/${_enc(safeClass)}';
    return withJsonSuffix ? '$base.json' : base;
  }

  /// `fcm_tokens/{encodedSchool}/{encodedClassKey}`.
  static String fcmTokenPath(
    String school, {
    int? grade,
    int? classNo,
    String? classKey,
    bool withJsonSuffix = false,
  }) {
    final s = normalizeSchoolCode(school);
    final ck = normalizeClassKey(grade: grade, classNo: classNo, raw: classKey);
    final base = 'fcm_tokens/${_enc(s)}/${_enc(ck)}';
    return withJsonSuffix ? '$base.json' : base;
  }
}
