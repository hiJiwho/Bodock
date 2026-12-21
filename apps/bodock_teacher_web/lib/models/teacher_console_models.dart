import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Shared endpoints and constants for Bo-dock Teacher Web Console.
abstract final class TeacherConsoleConstants {
  static const String appTitle =
      'Bodock-Teacher.web.app — Bo-dock 교사용 통합 웹 콘솔 (v0.9.7)';
  static const String appVersion = 'v0.9.7';
  static const String teacherOAuthUrl = BodockDomains.loginPortalBaseUrl;
  static const String teacherOAuthFallbackUrl = BodockDomains.loginPortalFallbackUrl;
  static const String cloudConnectUrl = BodockDomains.cloudConnectPortalUrl;
  static const String rtdbBaseUrl = kBodockDefaultRtdbBaseUrl;
  static const double desktopBreakpoint = 800;

  static const List<String> weekdayLabels = ['월', '화', '수', '목', '금'];
}

/// Coordinates single-flight Firebase Auth ID token refreshes and re-login
/// state for [TeacherSession] without breaking `const TeacherSession()`.
class TeacherAuthRefreshCoordinator {
  TeacherAuthRefreshCoordinator({String? initialToken})
      : _activeToken = initialToken;

  String? _activeToken;
  Future<String?>? _inFlightRefresh;

  /// Notifies the shell UI when token refresh fails or a retried request still
  /// returns HTTP 401/403 so the teacher is prompted to re-authenticate.
  final ValueNotifier<bool> needsReauth = ValueNotifier<bool>(false);

  String? get activeToken => _activeToken;

  void updateToken(String? token) {
    final clean = token?.trim();
    if (clean != null && clean.isNotEmpty) {
      _activeToken = clean;
      if (needsReauth.value) needsReauth.value = false;
    }
  }

  void markReauthRequired() {
    if (!needsReauth.value) needsReauth.value = true;
  }

  Future<String?> refreshSingleFlight(
    Future<String?> Function() refresher, {
    Duration timeout = const Duration(seconds: 8),
  }) {
    final existing = _inFlightRefresh;
    if (existing != null) return existing;
    final future = () async {
      try {
        final refreshed = (await refresher().timeout(timeout))?.trim();
        if (refreshed != null && refreshed.isNotEmpty) {
          _activeToken = refreshed;
          if (needsReauth.value) needsReauth.value = false;
          return refreshed;
        }
        markReauthRequired();
        return null;
      } catch (_) {
        markReauthRequired();
        return null;
      } finally {
        _inFlightRefresh = null;
      }
    }();
    _inFlightRefresh = future;
    return future;
  }
}

/// Active teacher session profile shared across all 8 console tabs.
class TeacherSession {
  const TeacherSession({
    this.teacherName = '선생님',
    this.schoolName = '우리학교',
    this.schoolCode = 'bodock_demo',
    this.homeroomGrade = 2,
    this.homeroomClass = 3,
    this.enableRemoteSync = true,
    this.rtdbAuthToken,
    this.onRefreshAuthToken,
    this.authCoordinator,
    this.onAuthExpired,
  });

  static final Expando<TeacherAuthRefreshCoordinator> _fallbackCoordinators =
      Expando<TeacherAuthRefreshCoordinator>('TeacherSessionCoordinator');

  final String teacherName;
  final String schoolName;
  final String schoolCode;
  final int homeroomGrade;
  final int homeroomClass;
  final bool enableRemoteSync;
  final String? rtdbAuthToken;
  final Future<String?> Function()? onRefreshAuthToken;
  final TeacherAuthRefreshCoordinator? authCoordinator;
  final VoidCallback? onAuthExpired;

  TeacherAuthRefreshCoordinator get effectiveAuthCoordinator {
    if (authCoordinator != null) return authCoordinator!;
    return _fallbackCoordinators[this] ??=
        TeacherAuthRefreshCoordinator(initialToken: rtdbAuthToken);
  }

  /// Active RTDB ID token (prefers the latest single-flight refreshed token).
  String? get activeRtdbAuthToken =>
      effectiveAuthCoordinator.activeToken ?? rtdbAuthToken;

  /// Reactive flag indicating the teacher session expired and needs re-login.
  ValueNotifier<bool> get needsReauthListenable =>
      effectiveAuthCoordinator.needsReauth;

  String get normalizedSchoolCode => schoolCode.trim().toLowerCase();

  /// Builds an RTDB REST URI under [TeacherConsoleConstants.rtdbBaseUrl],
  /// attaching `?auth=<idToken>` when a Firebase Auth ID token is present.
  Uri rtdbUri(String relativePath, {String? idTokenOverride}) =>
      buildBodockRtdbUri(
        TeacherConsoleConstants.rtdbBaseUrl,
        relativePath,
        idToken: idTokenOverride ?? activeRtdbAuthToken,
      );

  /// Sends an authenticated RTDB REST request and retries once after a
  /// single-flight token refresh via [onRefreshAuthToken] on HTTP 401/403.
  Future<http.Response> rtdbRequestWithRetry(
    http.Client client, {
    required String method,
    required String relativePath,
    Map<String, String>? headers,
    Object? body,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    Future<http.Response> dispatch(String? tokenOverride) {
      final uri = rtdbUri(relativePath, idTokenOverride: tokenOverride);
      switch (method.toUpperCase()) {
        case 'GET':
          return client.get(uri, headers: headers).timeout(timeout);
        case 'POST':
          return client
              .post(uri, headers: headers, body: body)
              .timeout(timeout);
        case 'PATCH':
          return client
              .patch(uri, headers: headers, body: body)
              .timeout(timeout);
        case 'DELETE':
          return client.delete(uri, headers: headers).timeout(timeout);
        case 'PUT':
        default:
          return client.put(uri, headers: headers, body: body).timeout(timeout);
      }
    }

    final coordinator = effectiveAuthCoordinator;
    var resp = await dispatch(null);
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      if (onRefreshAuthToken != null) {
        final refreshed = await coordinator.refreshSingleFlight(
          onRefreshAuthToken!,
          timeout: timeout,
        );
        if (refreshed != null && refreshed.isNotEmpty) {
          resp = await dispatch(refreshed);
          if (resp.statusCode == 401 || resp.statusCode == 403) {
            coordinator.markReauthRequired();
            onAuthExpired?.call();
          }
        } else {
          onAuthExpired?.call();
        }
      } else {
        coordinator.markReauthRequired();
        onAuthExpired?.call();
      }
    } else if (resp.statusCode >= 200 && resp.statusCode < 300) {
      if (coordinator.needsReauth.value) {
        coordinator.needsReauth.value = false;
      }
    }
    return resp;
  }

  TeacherSession copyWith({
    String? teacherName,
    String? schoolName,
    String? schoolCode,
    int? homeroomGrade,
    int? homeroomClass,
    bool? enableRemoteSync,
    String? rtdbAuthToken,
    Future<String?> Function()? onRefreshAuthToken,
    TeacherAuthRefreshCoordinator? authCoordinator,
    VoidCallback? onAuthExpired,
  }) {
    return TeacherSession(
      teacherName: teacherName ?? this.teacherName,
      schoolName: schoolName ?? this.schoolName,
      schoolCode: schoolCode ?? this.schoolCode,
      homeroomGrade: homeroomGrade ?? this.homeroomGrade,
      homeroomClass: homeroomClass ?? this.homeroomClass,
      enableRemoteSync: enableRemoteSync ?? this.enableRemoteSync,
      rtdbAuthToken: rtdbAuthToken ?? this.rtdbAuthToken,
      onRefreshAuthToken: onRefreshAuthToken ?? this.onRefreshAuthToken,
      authCoordinator: authCoordinator ?? this.authCoordinator,
      onAuthExpired: onAuthExpired ?? this.onAuthExpired,
    );
  }
}

/// Navigation metadata for each of the 8 non-modular teacher console tabs.
class TeacherNavTab {
  const TeacherNavTab({
    required this.index,
    required this.label,
    required this.shortLabel,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
  });

  final int index;
  final String label;
  final String shortLabel;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
}

/// Single period slot in the teacher's daily schedule summary.
class TeacherScheduleSlot {
  const TeacherScheduleSlot({
    required this.period,
    required this.timeRange,
    required this.classLabel,
    required this.subject,
    required this.room,
    this.isHighlight = false,
  });

  final int period;
  final String timeRange;
  final String classLabel;
  final String subject;
  final String room;
  final bool isHighlight;
}

/// Persisted classroom message record for Tab 2 (쪽지).
class TeacherMessageRecord {
  const TeacherMessageRecord({
    required this.id,
    required this.targetLabel,
    required this.targetKey,
    required this.title,
    required this.body,
    required this.priority,
    required this.sender,
    required this.timeLabel,
    this.synced = false,
  });

  final String id;
  final String targetLabel;
  final String targetKey;
  final String title;
  final String body;
  final String priority; // 'normal' | 'urgent'
  final String sender;
  final String timeLabel;
  final bool synced;

  bool get isUrgent => priority == 'urgent';

  Map<String, dynamic> toJson() => {
        'id': id,
        'targetLabel': targetLabel,
        'targetKey': targetKey,
        'title': title,
        'body': body,
        'priority': priority,
        'sender': sender,
        'timeLabel': timeLabel,
        'synced': synced,
      };

  factory TeacherMessageRecord.fromJson(Map<String, dynamic> json) {
    return TeacherMessageRecord(
      id: json['id']?.toString() ?? '',
      targetLabel: json['targetLabel']?.toString() ?? '전체 학급',
      targetKey: json['targetKey']?.toString() ?? 'ALL',
      title: json['title']?.toString() ?? '교실 안내 쪽지',
      body: json['body']?.toString() ?? '',
      priority: json['priority']?.toString() ?? 'normal',
      sender: json['sender']?.toString() ?? '교사',
      timeLabel: json['timeLabel']?.toString() ?? '',
      synced: json['synced'] == true,
    );
  }
}

/// Persisted performance assessment item for Tab 4 (수행평가 · 공지).
class AssessmentItem {
  const AssessmentItem({
    required this.id,
    required this.subject,
    required this.title,
    required this.targetClass,
    required this.dueDate,
    this.note = '',
  });

  final String id;
  final String subject;
  final String title;
  final String targetClass;
  final String dueDate; // YYYY-MM-DD
  final String note;

  /// Computes D-Day label relative to [referenceDate] (defaults to today).
  String dDayLabel([DateTime? referenceDate]) {
    final parsed = DateTime.tryParse(dueDate);
    if (parsed == null) return '일정 미정';
    final now = referenceDate ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(parsed.year, parsed.month, parsed.day);
    final diff = due.difference(today).inDays;
    if (diff == 0) return 'D-Day';
    if (diff > 0) return 'D-$diff';
    return 'D+${diff.abs()}';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'subject': subject,
        'title': title,
        'targetClass': targetClass,
        'dueDate': dueDate,
        'note': note,
      };

  factory AssessmentItem.fromJson(Map<String, dynamic> json) {
    return AssessmentItem(
      id: json['id']?.toString() ?? '',
      subject: json['subject']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      targetClass: json['targetClass']?.toString() ?? '전체',
      dueDate: json['dueDate']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
    );
  }
}

/// Persisted school announcement / event card for Tab 4 (수행평가 · 공지).
/// Supports 48-hour automatic expiry tracking and pruning.
class SchoolNoticeItem {
  const SchoolNoticeItem({
    required this.id,
    required this.category,
    required this.title,
    required this.content,
    required this.dateLabel,
    this.createdAtIso,
    this.expiresAtIso,
  });

  static const Duration defaultTtl = Duration(hours: 48);

  final String id;
  final String category; // '공지' | '행사' | '긴급'
  final String title;
  final String content;
  final String dateLabel;
  final String? createdAtIso;
  final String? expiresAtIso;

  /// Resolves the expiry timestamp (defaults to createdAt + 48 hours).
  DateTime? resolvedExpiresAt() {
    if (expiresAtIso != null && expiresAtIso!.isNotEmpty) {
      final parsed = DateTime.tryParse(expiresAtIso!);
      if (parsed != null) return parsed;
    }
    if (createdAtIso != null && createdAtIso!.isNotEmpty) {
      final created = DateTime.tryParse(createdAtIso!);
      if (created != null) return created.add(defaultTtl);
    }
    return null;
  }

  /// Returns true if this notice has exceeded its 48-hour expiry window.
  bool isExpired([DateTime? referenceTime]) {
    final expires = resolvedExpiresAt();
    if (expires == null) return false;
    final now = referenceTime ?? DateTime.now();
    return !expires.isAfter(now);
  }

  /// Remaining duration before 48-hour expiry (clamped to zero when expired).
  Duration remainingUntilExpiry([DateTime? referenceTime]) {
    final expires = resolvedExpiresAt();
    if (expires == null) return defaultTtl;
    final now = referenceTime ?? DateTime.now();
    final diff = expires.difference(now);
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Human-readable Korean badge text for the 48-hour expiry indicator.
  String expiryBadgeLabel([DateTime? referenceTime]) {
    if (isExpired(referenceTime)) {
      return '48시간 만료됨';
    }
    final remaining = remainingUntilExpiry(referenceTime);
    final hours = remaining.inHours;
    final minutes = remaining.inMinutes % 60;
    if (hours <= 0) {
      return '만료 임박 ($minutes분 남음)';
    }
    if (hours <= 6) {
      return '만료 임박 ($hours시간 남음)';
    }
    return '48h 만료 · $hours시간 남음';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category,
        'title': title,
        'content': content,
        'dateLabel': dateLabel,
        if (createdAtIso != null) 'createdAtIso': createdAtIso,
        if (expiresAtIso != null) 'expiresAtIso': expiresAtIso,
      };

  factory SchoolNoticeItem.fromJson(Map<String, dynamic> json) {
    return SchoolNoticeItem(
      id: json['id']?.toString() ?? '',
      category: json['category']?.toString() ?? '공지',
      title: json['title']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      dateLabel: json['dateLabel']?.toString() ?? '',
      createdAtIso: json['createdAtIso']?.toString(),
      expiresAtIso: json['expiresAtIso']?.toString(),
    );
  }
}

/// Drive file / whiteboard archive record for Tab 8 (파일 · 판서함).
class DriveArchiveItem {
  const DriveArchiveItem({
    required this.id,
    required this.title,
    required this.fileName,
    required this.fileType,
    required this.sizeLabel,
    required this.updatedAtLabel,
    this.folderName = 'Bo-dock Drive',
    this.pointerJson,
  });

  final String id;
  final String title;
  final String fileName;
  final String fileType; // 'PDF' | 'PPT' | 'HWP' | 'TBP 교과서' | '판서'
  final String sizeLabel;
  final String updatedAtLabel;
  final String folderName;
  final Map<String, dynamic>? pointerJson;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'fileName': fileName,
        'fileType': fileType,
        'sizeLabel': sizeLabel,
        'updatedAtLabel': updatedAtLabel,
        'folderName': folderName,
        if (pointerJson != null) 'pointerJson': pointerJson,
      };

  factory DriveArchiveItem.fromJson(Map<String, dynamic> json) {
    final rawPointer = json['pointerJson'];
    return DriveArchiveItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? '',
      fileType: json['fileType']?.toString() ?? 'PDF',
      sizeLabel: json['sizeLabel']?.toString() ?? '1.2 MB',
      updatedAtLabel: json['updatedAtLabel']?.toString() ?? '',
      folderName: json['folderName']?.toString() ?? 'Bo-dock Drive',
      pointerJson:
          rawPointer is Map ? Map<String, dynamic>.from(rawPointer) : null,
    );
  }
}


/// Per-classroom acknowledgement record parsed from RTDB
/// `message_responses/{msgId}` (supports both legacy flat payloads and
/// multi-classroom `byClass/{grade-class}` maps).
class MessageAckEntry {
  const MessageAckEntry({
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

  String get displayLabel {
    final trimmed = classLabel.trim();
    final match = RegExp(r'^(\d+)[-_](\d+)$').firstMatch(trimmed);
    if (match != null) {
      return '${match.group(1)}학년 ${match.group(2)}반';
    }
    return trimmed.isNotEmpty ? trimmed : classKey;
  }

  String get formattedTime {
    if (respondedAtMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(respondedAtMs);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  static List<MessageAckEntry> parseFromRtdb(
    Object? raw, {
    required String expectedSchoolCode,
  }) {
    if (raw is! Map) return const <MessageAckEntry>[];
    final normalizedExpected = expectedSchoolCode.trim().toLowerCase();
    final byKey = <String, MessageAckEntry>{};

    String canonicalClassKey(String rawKey) {
      final trimmed = rawKey.trim();
      final dashMatch = RegExp(r'^(\d+)[-_](\d+)$').firstMatch(trimmed);
      if (dashMatch != null) {
        return '${dashMatch.group(1)}-${dashMatch.group(2)}';
      }
      final korMatch = RegExp(r'^(\d+)\s*학년\s*(\d+)\s*반$').firstMatch(trimmed);
      if (korMatch != null) {
        return '${korMatch.group(1)}-${korMatch.group(2)}';
      }
      return trimmed;
    }

    int parseTimestamp(Map<dynamic, dynamic> data) {
      final tsRaw = data['respondedAt'] ?? data['acknowledgedAt'] ?? data['timestamp'];
      return tsRaw is int ? tsRaw : (tsRaw is num ? tsRaw.toInt() : 0);
    }

    void addEntry(String fallbackKey, Map<dynamic, dynamic> data) {
      final ts = parseTimestamp(data);
      if (ts <= 0) return;
      final school = (data['schoolCode'] ?? '').toString().trim().toLowerCase();
      if (normalizedExpected.isNotEmpty &&
          school.isNotEmpty &&
          school != normalizedExpected) {
        return;
      }
      final rawLabel = (data['classLabel'] ?? data['classKey'] ?? fallbackKey)
          .toString()
          .trim();
      final keySource = rawLabel.isNotEmpty ? rawLabel : fallbackKey;
      final key = canonicalClassKey(keySource);
      final entry = MessageAckEntry(
        classKey: key,
        classLabel: rawLabel.isNotEmpty ? rawLabel : key,
        response: (data['response'] ?? 'confirmed').toString().trim(),
        responseText: (data['responseText'] ?? '').toString().trim(),
        respondedAtMs: ts,
        schoolCode: school,
        responderName: (data['responderName'] ?? '').toString().trim(),
      );
      final prev = byKey[key];
      if (prev == null || entry.respondedAtMs >= prev.respondedAtMs) {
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
}
