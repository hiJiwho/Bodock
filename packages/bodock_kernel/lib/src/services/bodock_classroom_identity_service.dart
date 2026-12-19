/// Boardest-style hidden classroom identity & FCM/SSE alarm endpoint helpers.
///
/// Classroom PCs/tablets do not require a student Google login. Instead,
/// Bo-dock derives a deterministic hidden classroom identity per
/// `(schoolId, grade, classNum)` for Firebase Auth / RTDB token scoping,
/// registers FCM tokens on Web/Android/iOS/macOS, and falls back to RTDB
/// Server-Sent Events (SSE) + tray notification on Windows.
class BodockClassroomIdentity {
  const BodockClassroomIdentity({
    required this.schoolId,
    required this.grade,
    required this.classNum,
  });

  final String schoolId;
  final int grade;
  final int classNum;

  /// Canonical classroom key (`{grade}-{classNum}`), e.g. `3-2`.
  String get classKey => '$grade-$classNum';

  /// Hidden classroom account email (`{grade}{classNum:02d}@{schoolId}.bodock.local`),
  /// mirroring Boardest's `{grade}{classNum:02d}@{schoolId}.boardest.local` scheme.
  String get hiddenEmail {
    final normalizedSchool = schoolId
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]'), '');
    final paddedClass = classNum.toString().padLeft(2, '0');
    return '$grade$paddedClass@${normalizedSchool.isEmpty ? 'unknown' : normalizedSchool}.bodock.local';
  }

  /// RTDB path where Web/Mobile/macOS classroom clients register their FCM token.
  String get fcmTokenRtdbPath =>
      'fcm_tokens/${Uri.encodeComponent(schoolId.trim())}/$classKey';

  /// RTDB path monitored by Windows SSE background listener & classroom polling.
  String get mealCallRtdbPath =>
      'eat_calls/${Uri.encodeComponent('${schoolId.trim()}_${grade}_$classNum')}.json';

  /// RTDB path for classroom announcements (MsgDock).
  String get classMessageRtdbPath =>
      'messages/${Uri.encodeComponent(schoolId.trim())}/$classKey/latest.json';

  /// Returns true on platforms that support native Firebase Cloud Messaging.
  /// Windows desktop uses RTDB SSE + local tray notification instead.
  static bool supportsNativeFcm({
    required bool isWeb,
    required bool isWindows,
  }) {
    if (isWindows) return false;
    return isWeb || !isWindows;
  }
}
