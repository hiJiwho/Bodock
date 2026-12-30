import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../runtime/bodock_domains.dart';
import '../runtime/bodock_rtdb_config.dart';

/// Prompt interaction modes supported by a no-signup classroom session.
enum BodockClassSessionPromptType {
  ox,
  choice,
  shortAnswer,
  handRaise;

  String get wireValue => switch (this) {
    BodockClassSessionPromptType.ox => 'ox',
    BodockClassSessionPromptType.choice => 'choice',
    BodockClassSessionPromptType.shortAnswer => 'short_answer',
    BodockClassSessionPromptType.handRaise => 'hand_raise',
  };

  String get label => switch (this) {
    BodockClassSessionPromptType.ox => 'O / X 투표',
    BodockClassSessionPromptType.choice => '객관식 퀴즈',
    BodockClassSessionPromptType.shortAnswer => '단답형 응답',
    BodockClassSessionPromptType.handRaise => '손들기 · 확인',
  };

  static BodockClassSessionPromptType fromWire(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'choice':
        return BodockClassSessionPromptType.choice;
      case 'short_answer':
      case 'shortanswer':
        return BodockClassSessionPromptType.shortAnswer;
      case 'hand_raise':
      case 'handraise':
        return BodockClassSessionPromptType.handRaise;
      case 'ox':
      default:
        return BodockClassSessionPromptType.ox;
    }
  }
}

/// Active question / interaction prompt shown to joined students.
class BodockClassSessionPrompt {
  const BodockClassSessionPrompt({
    required this.id,
    required this.type,
    required this.question,
    required this.options,
    required this.updatedAt,
  });

  final String id;
  final BodockClassSessionPromptType type;
  final String question;
  final List<String> options;
  final int updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'type': type.wireValue,
    'question': question,
    'options': options,
    'updatedAt': updatedAt,
  };

  factory BodockClassSessionPrompt.fromJson(Map<String, dynamic> json) {
    final rawOptions = json['options'];
    final options = <String>[];
    if (rawOptions is List) {
      for (final item in rawOptions) {
        if (item == null || item is Map || item is List) continue;
        final text = item.toString().trim();
        if (text.isNotEmpty) options.add(text);
      }
    }
    return BodockClassSessionPrompt(
      id: (json['id'] ?? '').toString().trim(),
      type: BodockClassSessionPromptType.fromWire(json['type']?.toString()),
      question: (json['question'] ?? '').toString().trim(),
      options: List<String>.unmodifiable(options),
      updatedAt: _parseInt(json['updatedAt']),
    );
  }
}

/// Privacy-minimal student participant record (nickname or seat number only).
class BodockClassSessionParticipant {
  const BodockClassSessionParticipant({
    required this.participantId,
    required this.nickname,
    required this.joinedAt,
    this.handRaised = false,
    this.handRaisedAt = 0,
  });

  final String participantId;
  final String nickname;
  final int joinedAt;
  final bool handRaised;
  final int handRaisedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'nickname': nickname,
    'joinedAt': joinedAt,
    'handRaised': handRaised,
    'handRaisedAt': handRaisedAt,
  };

  factory BodockClassSessionParticipant.fromJson(
    String participantId,
    Map<String, dynamic> json,
  ) {
    return BodockClassSessionParticipant(
      participantId: participantId,
      nickname: (json['nickname'] ?? '').toString().trim(),
      joinedAt: _parseInt(json['joinedAt']),
      handRaised: json['handRaised'] == true,
      handRaisedAt: _parseInt(json['handRaisedAt']),
    );
  }
}

/// Student response to the current active prompt.
class BodockClassSessionResponse {
  const BodockClassSessionResponse({
    required this.participantId,
    required this.nickname,
    required this.answer,
    required this.promptId,
    required this.submittedAt,
  });

  final String participantId;
  final String nickname;
  final String answer;
  final String promptId;
  final int submittedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'nickname': nickname,
    'answer': answer,
    'promptId': promptId,
    'submittedAt': submittedAt,
  };

  factory BodockClassSessionResponse.fromJson(
    String participantId,
    Map<String, dynamic> json,
  ) {
    return BodockClassSessionResponse(
      participantId: participantId,
      nickname: (json['nickname'] ?? '').toString().trim(),
      answer: (json['answer'] ?? '').toString().trim(),
      promptId: (json['promptId'] ?? '').toString().trim(),
      submittedAt: _parseInt(json['submittedAt']),
    );
  }
}

/// Aggregated tally for teacher console display.
class BodockClassSessionSummary {
  const BodockClassSessionSummary({
    required this.participantCount,
    required this.responseCount,
    required this.handRaisedCount,
    required this.optionCounts,
    required this.shortAnswers,
  });

  final int participantCount;
  final int responseCount;
  final int handRaisedCount;
  final Map<String, int> optionCounts;
  final List<BodockClassSessionResponse> shortAnswers;
}

/// Snapshot of a classroom no-signup participation session.
class BodockClassSessionSnapshot {
  const BodockClassSessionSnapshot({
    required this.schoolCode,
    required this.classKey,
    required this.sessionId,
    required this.joinCode,
    required this.title,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.expiresAt = 0,
    required this.prompt,
    required this.participants,
    required this.responses,
  });

  final String schoolCode;
  final String classKey;
  final String sessionId;
  final String joinCode;
  final String title;
  final String status;
  final int createdAt;
  final int updatedAt;
  final int expiresAt;
  final BodockClassSessionPrompt prompt;
  final List<BodockClassSessionParticipant> participants;
  final List<BodockClassSessionResponse> responses;

  bool get isActive => status == 'active';
  bool isExpiredAt([int? nowMs]) {
    if (expiresAt <= 0) return false;
    final current = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return current >= expiresAt;
  }

  String get joinUrl => BodockDomains.studentJoinUrl(joinCode);

  BodockClassSessionSnapshot copyWith({
    String? joinCode,
    String? title,
    String? status,
    int? updatedAt,
    int? expiresAt,
    BodockClassSessionPrompt? prompt,
    List<BodockClassSessionParticipant>? participants,
    List<BodockClassSessionResponse>? responses,
  }) {
    return BodockClassSessionSnapshot(
      schoolCode: schoolCode,
      classKey: classKey,
      sessionId: sessionId,
      joinCode: joinCode ?? this.joinCode,
      title: title ?? this.title,
      status: status ?? this.status,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      expiresAt: expiresAt ?? this.expiresAt,
      prompt: prompt ?? this.prompt,
      participants: participants ?? this.participants,
      responses: responses ?? this.responses,
    );
  }
}

/// RTDB-backed no-signup classroom participation service (O-1).
///
/// Uses dedicated paths:
/// - `class_sessions/{schoolCode}/{classKey}/meta`
/// - `class_sessions/{schoolCode}/{classKey}/active_question`
/// - `class_sessions/{schoolCode}/{classKey}/participants/{participantId}`
/// - `class_sessions/{schoolCode}/{classKey}/responses/{participantId}`
/// - `class_session_codes/{joinCode}` (6-digit lookup index)
///
/// Privacy-by-design: never collects real names, emails, or phone numbers;
/// students join with only a short nickname or seat number (max 24 chars).
class BodockClassSessionService {
  BodockClassSessionService({
    http.Client? client,
    Random? random,
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _random = random ?? Random.secure(),
       _clock = clock ?? DateTime.now;

  final http.Client _client;
  final bool _ownsClient;
  final Random _random;
  final DateTime Function() _clock;

  static const int maxNicknameLength = 24;
  static const int maxAnswerLength = 200;
  static const int maxQuestionLength = 240;
  // R63 (BDK-R63-G3): keep every written string inside the
  // `database.rules.json` validate bounds so a valid call never fails 403.
  static const int maxTitleLength = 120;
  static const int maxOptionLength = 60;
  static const int maxPromptIdLength = 64;
  static const int maxPromptOptions = 6;
  static const int maxJoinCodeAttempts = 5;

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Generates a numeric join code (default 6 digits; supports 6–8 digits for G7 hardening).
  String generateJoinCode({int length = 6}) {
    final digits = length.clamp(6, 8);
    var minVal = 1;
    for (var i = 1; i < digits; i++) {
      minVal *= 10;
    }
    final range = minVal * 9;
    final code = minVal + _random.nextInt(range);
    return code.toString();
  }

  /// Sanitizes a school code or class key into a safe RTDB path segment.
  /// Normalizes to lowercase and preserves Korean/Unicode characters while
  /// stripping Firebase RTDB forbidden characters (`. # $ [ ] /` and whitespace).
  static String sanitizePathSegment(String raw, {required String fallback}) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[.#$\[\]/\s]+'), '-')
        .replaceAll(RegExp(r'-{2,}'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (cleaned.isEmpty) return fallback;
    return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
  }

  /// Builds a canonical `{grade}-{classNum}` class key.
  static String buildClassKey(int grade, int classNum) {
    final g = grade.clamp(1, 12);
    final c = classNum.clamp(1, 30);
    return '$g-$c';
  }

  /// Sanitizes a student nickname / seat number (no PII, <= 24 chars).
  static String sanitizeNickname(String raw) {
    final collapsed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (collapsed.isEmpty) return '';
    return collapsed.length > maxNicknameLength
        ? collapsed.substring(0, maxNicknameLength)
        : collapsed;
  }

  /// Sanitizes a 6-to-8 digit join code (matches RTDB `/^[0-9]{6,8}$/`).
  static String sanitizeJoinCode(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    return (digits.length >= 6 && digits.length <= 8) ? digits : '';
  }

  /// Default options for a given prompt type.
  static List<String> defaultOptionsFor(BodockClassSessionPromptType type) {
    switch (type) {
      case BodockClassSessionPromptType.ox:
        return const <String>['O', 'X'];
      case BodockClassSessionPromptType.choice:
        return const <String>['1번', '2번', '3번', '4번'];
      case BodockClassSessionPromptType.shortAnswer:
        return const <String>[];
      case BodockClassSessionPromptType.handRaise:
        return const <String>['확인했어요'];
    }
  }

  /// Starts a new active classroom participation session and registers its
  /// 6-digit code index in `class_session_codes/{joinCode}`.
  /// Default TTL for student participation sessions (4 hours).
  static const Duration defaultSessionTtl = Duration(hours: 4);

  Future<BodockClassSessionSnapshot> createSession({
    required String schoolCode,
    required String classKey,
    String title = '실시간 학급 참여',
    BodockClassSessionPromptType promptType = BodockClassSessionPromptType.ox,
    String question = '준비가 되었으면 O를 눌러 주세요!',
    List<String>? options,
    String? authToken,
    String? preferredJoinCode,
    String? teacherUid,
  }) async {
    final safeSchool = sanitizePathSegment(schoolCode, fallback: 'school');
    final safeClass = sanitizePathSegment(classKey, fallback: '1-1');
    final nowMs = _clock().millisecondsSinceEpoch;
    final expiresAtMs = nowMs + defaultSessionTtl.inMilliseconds;
    final cleanTeacherUid = _clip(teacherUid ?? '', 128);
    final explicitCode = preferredJoinCode == null
        ? ''
        : sanitizeJoinCode(preferredJoinCode);
    final sessionId = 'sess_${safeSchool}_${safeClass}_$nowMs';

    // Clean up any previous join code for this classroom to avoid orphaned codes.
    try {
      final prevJoinCode = await _getJson(
        'class_sessions/$safeSchool/$safeClass/meta/joinCode',
        authToken: authToken,
      );
      final oldCode = prevJoinCode is String ? sanitizeJoinCode(prevJoinCode) : '';
      if (oldCode.isNotEmpty && oldCode != explicitCode) {
        await _delete('class_session_codes/$oldCode', authToken: authToken);
      }
    } catch (e) {
      debugPrint('[BodockClassSession] Failed to delete old joinCode: $e');
    }
    // R63 (BDK-R63-G3): random codes are probed against
    // `class_session_codes/{code}` and retried (up to 5 attempts) so an
    // occupied code fails before the session node is written. An explicit
    // teacher-chosen `preferredJoinCode` is honoured as-is (existing contract).
    final joinCode = explicitCode.isNotEmpty
        ? explicitCode
        : await _pickUniqueJoinCode();
    final clippedTitle = _clip(title, maxTitleLength);
    final cleanTitle = clippedTitle.isEmpty ? '실시간 학급 참여' : clippedTitle;
    final cleanQuestion = _clip(question, maxQuestionLength);
    final resolvedOptions = _normalizeOptions(promptType, options);

    final prompt = BodockClassSessionPrompt(
      id: 'q_$nowMs',
      type: promptType,
      question: cleanQuestion,
      options: resolvedOptions,
      updatedAt: nowMs,
    );

    final sessionPayload = <String, dynamic>{
      'meta': <String, dynamic>{
        'sessionId': sessionId,
        'schoolCode': safeSchool,
        'classKey': safeClass,
        'joinCode': joinCode,
        'title': cleanTitle,
        'status': 'active',
        'createdAt': nowMs,
        'updatedAt': nowMs,
        'expiresAt': expiresAtMs,
        if (cleanTeacherUid.isNotEmpty) 'teacherUid': cleanTeacherUid,
      },
      'active_question': prompt.toJson(),
    };

    await _putJson(
      'class_sessions/$safeSchool/$safeClass',
      sessionPayload,
      authToken: authToken,
    );

    try {
      await _putJson(
        'class_session_codes/$joinCode',
        <String, dynamic>{
          'schoolCode': safeSchool,
          'classKey': safeClass,
          'sessionId': sessionId,
          'status': 'active',
          'updatedAt': nowMs,
          'expiresAt': expiresAtMs,
          if (cleanTeacherUid.isNotEmpty) 'teacherUid': cleanTeacherUid,
        },
        authToken: authToken,
      );
    } catch (e) {
      // R63 (BDK-R63-G3): the code index failed after the session node was
      // written — roll back the orphaned `class_sessions` node, then propagate
      // the original error.
      try {
        await _delete(
          'class_sessions/$safeSchool/$safeClass',
          authToken: authToken,
        );
      } catch (rollbackError) {
        debugPrint(
          '[BodockClassSession] Failed to roll back orphaned session: $rollbackError',
        );
      }
      rethrow;
    }

    return BodockClassSessionSnapshot(
      schoolCode: safeSchool,
      classKey: safeClass,
      sessionId: sessionId,
      joinCode: joinCode,
      title: cleanTitle,
      status: 'active',
      createdAt: nowMs,
      updatedAt: nowMs,
      expiresAt: expiresAtMs,
      prompt: prompt,
      participants: const <BodockClassSessionParticipant>[],
      responses: const <BodockClassSessionResponse>[],
    );
  }

  /// Replaces the 6-digit join code for an existing session.
  Future<BodockClassSessionSnapshot> regenerateCode({
    required BodockClassSessionSnapshot session,
    String? authToken,
    String? nextJoinCode,
    String? teacherUid,
  }) async {
    // R63 (BDK-R63-G3): an ended session must never issue a fresh join code.
    if (session.status == 'ended') {
      throw StateError('invalid_state: 종료된 세션은 입장 코드를 재발급할 수 없습니다.');
    }
    final nowMs = _clock().millisecondsSinceEpoch;
    final expiresAtMs = nowMs + defaultSessionTtl.inMilliseconds;
    final cleanTeacherUid = _clip(teacherUid ?? '', 128);
    final oldCode = sanitizeJoinCode(session.joinCode);
    final explicitCode = nextJoinCode == null
        ? ''
        : sanitizeJoinCode(nextJoinCode);
    String newCode;
    if (explicitCode.isNotEmpty) {
      newCode = explicitCode;
      if (newCode == session.joinCode) {
        final numeric = int.tryParse(newCode) ?? 100000;
        newCode = (100000 + ((numeric - 100000 + 137) % 900000)).toString();
      }
    } else {
      // R63 (BDK-R63-G3): probe random codes for collisions and retry.
      newCode = await _pickUniqueJoinCode(avoidCode: oldCode);
    }

    final safeSchool = sanitizePathSegment(session.schoolCode, fallback: 'school');
    final safeClass = sanitizePathSegment(session.classKey, fallback: '1-1');
    final encodedSchool = Uri.encodeComponent(safeSchool);
    final encodedClass = Uri.encodeComponent(safeClass);

    await _putJson(
      'class_session_codes/$newCode',
      <String, dynamic>{
        'schoolCode': safeSchool,
        'classKey': safeClass,
        'sessionId': session.sessionId,
        'status': session.status,
        'updatedAt': nowMs,
        'expiresAt': expiresAtMs,
        if (cleanTeacherUid.isNotEmpty) 'teacherUid': cleanTeacherUid,
      },
      authToken: authToken,
    );

    try {
      await _patchJson(
        'class_sessions/$encodedSchool/$encodedClass/meta',
        <String, dynamic>{
          'joinCode': newCode,
          'updatedAt': nowMs,
          'expiresAt': expiresAtMs,
        },
        authToken: authToken,
      );
    } catch (e) {
      // R63 (BDK-R63-G3): meta PATCH failed after the new code was registered —
      // delete the orphaned code entry (the old code is still live) and rethrow.
      try {
        await _delete('class_session_codes/$newCode', authToken: authToken);
      } catch (rollbackError) {
        debugPrint(
          '[BodockClassSession] Failed to roll back new joinCode: $rollbackError',
        );
      }
      rethrow;
    }

    if (oldCode.isNotEmpty && oldCode != newCode) {
      try {
        await _delete(
          'class_session_codes/$oldCode',
          authToken: authToken,
        );
      } catch (e) {
        debugPrint('[BodockClassSession] Failed to cleanup expired joinCode: $e');
      }
    }

    return session.copyWith(
      joinCode: newCode,
      updatedAt: nowMs,
      expiresAt: expiresAtMs,
    );
  }

  /// Updates the active question/poll prompt (and optionally clears prior responses).
  Future<BodockClassSessionSnapshot> updatePrompt({
    required BodockClassSessionSnapshot session,
    required BodockClassSessionPromptType type,
    required String question,
    List<String>? options,
    bool clearResponses = true,
    String? authToken,
  }) async {
    // R63 (BDK-R63-G3): an ended session must not accept new prompts.
    if (session.status == 'ended') {
      throw StateError('invalid_state: 종료된 세션에는 질문을 보낼 수 없습니다.');
    }
    final nowMs = _clock().millisecondsSinceEpoch;
    final resolvedOptions = _normalizeOptions(type, options);

    final nextPrompt = BodockClassSessionPrompt(
      id: 'q_$nowMs',
      type: type,
      question: _clip(question, maxQuestionLength),
      options: resolvedOptions,
      updatedAt: nowMs,
    );

    await _putJson(
      'class_sessions/${session.schoolCode}/${session.classKey}/active_question',
      nextPrompt.toJson(),
      authToken: authToken,
    );

    await _patchJson(
      'class_sessions/${session.schoolCode}/${session.classKey}/meta',
      <String, dynamic>{'updatedAt': nowMs},
      authToken: authToken,
    );

    if (clearResponses) {
      await _delete(
        'class_sessions/${session.schoolCode}/${session.classKey}/responses',
        authToken: authToken,
      );
    }

    return session.copyWith(
      prompt: nextPrompt,
      updatedAt: nowMs,
      responses: clearResponses ? const <BodockClassSessionResponse>[] : null,
    );
  }

  /// Resolves a 6-digit join code and fetches the active session snapshot.
  Future<BodockClassSessionSnapshot?> fetchSessionByCode(
    String rawJoinCode, {
    String? authToken,
  }) async {
    final code = sanitizeJoinCode(rawJoinCode);
    if (code.isEmpty) return null;
    final codeEntry = await _getJson(
      'class_session_codes/$code',
      authToken: authToken,
    );
    if (codeEntry is! Map) return null;
    final status = (codeEntry['status'] ?? '').toString().trim();
    if (status != 'active') return null;
    final expiresAtMs = _parseInt(codeEntry['expiresAt']);
    if (expiresAtMs > 0 && expiresAtMs < _clock().millisecondsSinceEpoch) {
      return null;
    }
    final schoolCode = (codeEntry['schoolCode'] ?? '').toString().trim();
    final classKey = (codeEntry['classKey'] ?? '').toString().trim();
    if (schoolCode.isEmpty || classKey.isEmpty) return null;
    if (authToken == null || authToken.trim().isEmpty) {
      return _fetchPublicSession(schoolCode, classKey);
    }
    final snapshot = await fetchSession(
      schoolCode,
      classKey,
      authToken: authToken,
    );
    if (snapshot == null || !snapshot.isActive) return null;
    return snapshot;
  }

  /// Reads only the public nodes (`meta` and `active_question`) without any
  /// auth token (R62 classroom `ClassSessionBanner` live code/QR display).
  /// Returns `null` when the session is missing, ended, or expired.
  Future<BodockClassSessionSnapshot?> fetchPublicSession(
    String schoolCode,
    String classKey,
  ) =>
      _fetchPublicSession(schoolCode, classKey);

  /// Reads only the public nodes (`meta` and `active_question`) allowed by
  /// `database.rules.json` for unauthenticated student clients.
  Future<BodockClassSessionSnapshot?> _fetchPublicSession(
    String schoolCode,
    String classKey,
  ) async {
    final safeSchool = sanitizePathSegment(schoolCode, fallback: 'school');
    final safeClass = sanitizePathSegment(classKey, fallback: '1-1');
    final metaRaw = await _getJson('class_sessions/$safeSchool/$safeClass/meta');
    if (metaRaw is! Map) return null;
    final meta = Map<String, dynamic>.from(metaRaw);
    final status = (meta['status'] ?? 'ended').toString().trim();
    if (status != 'active') return null;
    final expiresAtMs = _parseInt(meta['expiresAt']);
    if (expiresAtMs > 0 && expiresAtMs < _clock().millisecondsSinceEpoch) {
      return null;
    }
    final promptRaw = await _getJson(
      'class_sessions/$safeSchool/$safeClass/active_question',
    );
    final prompt = promptRaw is Map
        ? BodockClassSessionPrompt.fromJson(
            Map<String, dynamic>.from(promptRaw),
          )
        : const BodockClassSessionPrompt(
            id: '',
            type: BodockClassSessionPromptType.ox,
            question: '',
            options: <String>['O', 'X'],
            updatedAt: 0,
          );
    return BodockClassSessionSnapshot(
      schoolCode: (meta['schoolCode'] ?? safeSchool).toString(),
      classKey: (meta['classKey'] ?? safeClass).toString(),
      sessionId: (meta['sessionId'] ?? '').toString(),
      joinCode: sanitizeJoinCode((meta['joinCode'] ?? '').toString()),
      title: (meta['title'] ?? '실시간 학급 참여').toString(),
      status: status,
      // BDK-R56-03: remote RTDB meta timestamps may be numeric strings; parse
      // defensively like fetchSession (avoid throwing the whole session fetch).
      createdAt: _parseInt(meta['createdAt']),
      updatedAt: _parseInt(meta['updatedAt']),
      expiresAt: _parseInt(meta['expiresAt']),
      prompt: prompt,
      participants: const <BodockClassSessionParticipant>[],
      responses: const <BodockClassSessionResponse>[],
    );
  }

  /// Fetches the full session snapshot for a classroom.
  Future<BodockClassSessionSnapshot?> fetchSession(
    String schoolCode,
    String classKey, {
    String? authToken,
  }) async {
    final safeSchool = sanitizePathSegment(schoolCode, fallback: 'school');
    final safeClass = sanitizePathSegment(classKey, fallback: '1-1');
    final data = await _getJson(
      'class_sessions/$safeSchool/$safeClass',
      authToken: authToken,
    );
    if (data is! Map) return null;
    final metaRaw = data['meta'];
    if (metaRaw is! Map) return null;
    final meta = Map<String, dynamic>.from(metaRaw);

    final promptRaw = data['active_question'];
    final prompt = promptRaw is Map
        ? BodockClassSessionPrompt.fromJson(Map<String, dynamic>.from(promptRaw))
        : const BodockClassSessionPrompt(
            id: '',
            type: BodockClassSessionPromptType.ox,
            question: '',
            options: <String>['O', 'X'],
            updatedAt: 0,
          );

    final participants = <BodockClassSessionParticipant>[];
    final participantsRaw = data['participants'];
    if (participantsRaw is Map) {
      participantsRaw.forEach((key, value) {
        if (value is Map) {
          participants.add(
            BodockClassSessionParticipant.fromJson(
              key.toString(),
              Map<String, dynamic>.from(value),
            ),
          );
        }
      });
      participants.sort((a, b) => a.joinedAt.compareTo(b.joinedAt));
    }

    final responses = <BodockClassSessionResponse>[];
    final responsesRaw = data['responses'];
    if (responsesRaw is Map) {
      responsesRaw.forEach((key, value) {
        if (value is Map) {
          responses.add(
            BodockClassSessionResponse.fromJson(
              key.toString(),
              Map<String, dynamic>.from(value),
            ),
          );
        }
      });
      responses.sort((a, b) => b.submittedAt.compareTo(a.submittedAt));
    }

    return BodockClassSessionSnapshot(
      schoolCode: (meta['schoolCode'] ?? safeSchool).toString(),
      classKey: (meta['classKey'] ?? safeClass).toString(),
      sessionId: (meta['sessionId'] ?? '').toString(),
      joinCode: (meta['joinCode'] ?? '').toString(),
      title: (meta['title'] ?? '실시간 학급 참여').toString(),
      status: (meta['status'] ?? 'ended').toString(),
      createdAt: _parseInt(meta['createdAt']),
      updatedAt: _parseInt(meta['updatedAt']),
      expiresAt: _parseInt(meta['expiresAt']),
      prompt: prompt,
      participants: List<BodockClassSessionParticipant>.unmodifiable(
        participants,
      ),
      responses: List<BodockClassSessionResponse>.unmodifiable(responses),
    );
  }

  /// Registers a student into an active session using only a nickname/seat number.
  Future<BodockClassSessionParticipant> submitStudentJoin({
    required String schoolCode,
    required String classKey,
    required String nickname,
    String? participantId,
    bool handRaised = false,
  }) async {
    final safeSchool = sanitizePathSegment(schoolCode, fallback: 'school');
    final safeClass = sanitizePathSegment(classKey, fallback: '1-1');
    final cleanNick = sanitizeNickname(nickname);
    if (cleanNick.isEmpty) {
      throw ArgumentError('닉네임 또는 번호를 입력해 주세요.');
    }
    final nowMs = _clock().millisecondsSinceEpoch;
    final pid = sanitizePathSegment(
      participantId ?? 'st_${nowMs}_${_random.nextInt(9000) + 1000}',
      fallback: 'st_$nowMs',
    );
    final participant = BodockClassSessionParticipant(
      participantId: pid,
      nickname: cleanNick,
      joinedAt: nowMs,
      handRaised: handRaised,
      handRaisedAt: handRaised ? nowMs : 0,
    );
    await _putJson(
      'class_sessions/$safeSchool/$safeClass/participants/$pid',
      participant.toJson(),
    );
    return participant;
  }

  /// Submits a student's response (and optionally updates hand-raise status).
  Future<BodockClassSessionResponse> submitStudentResponse({
    required String schoolCode,
    required String classKey,
    required String participantId,
    required String nickname,
    required String promptId,
    required String answer,
    bool? handRaised,
  }) async {
    final safeSchool = sanitizePathSegment(schoolCode, fallback: 'school');
    final safeClass = sanitizePathSegment(classKey, fallback: '1-1');
    final safePid = sanitizePathSegment(participantId, fallback: 'student');
    final cleanNick = sanitizeNickname(nickname);
    final cleanAnswer = _clip(answer, maxAnswerLength);
    if (cleanNick.isEmpty || cleanAnswer.isEmpty) {
      throw ArgumentError('닉네임과 응답 내용을 입력해 주세요.');
    }
    final nowMs = _clock().millisecondsSinceEpoch;
    final response = BodockClassSessionResponse(
      participantId: safePid,
      nickname: cleanNick,
      answer: cleanAnswer,
      promptId: _clip(promptId, maxPromptIdLength),
      submittedAt: nowMs,
    );
    await _putJson(
      'class_sessions/$safeSchool/$safeClass/responses/$safePid',
      response.toJson(),
    );
    if (handRaised != null) {
      await _patchJson(
        'class_sessions/$safeSchool/$safeClass/participants/$safePid',
        <String, dynamic>{
          'handRaised': handRaised,
          'handRaisedAt': handRaised ? nowMs : 0,
        },
      );
    }
    return response;
  }

  /// Clears all student responses (and optionally lowers raised hands).
  Future<void> resetResponses({
    required String schoolCode,
    required String classKey,
    List<BodockClassSessionParticipant> participants =
        const <BodockClassSessionParticipant>[],
    String? authToken,
  }) async {
    final safeSchool = sanitizePathSegment(schoolCode, fallback: 'school');
    final safeClass = sanitizePathSegment(classKey, fallback: '1-1');
    await _delete(
      'class_sessions/$safeSchool/$safeClass/responses',
      authToken: authToken,
    );
    for (final p in participants.where((item) => item.handRaised)) {
      final safePid = sanitizePathSegment(p.participantId, fallback: 'student');
      await _patchJson(
        'class_sessions/$safeSchool/$safeClass/participants/$safePid',
        const <String, dynamic>{'handRaised': false, 'handRaisedAt': 0},
        authToken: authToken,
      );
    }
  }

  /// Ends the session and deletes its 6-digit code lookup entry.
  Future<BodockClassSessionSnapshot> endSession({
    required BodockClassSessionSnapshot session,
    String? authToken,
  }) async {
    final nowMs = _clock().millisecondsSinceEpoch;
    await _patchJson(
      'class_sessions/${session.schoolCode}/${session.classKey}/meta',
      <String, dynamic>{'status': 'ended', 'updatedAt': nowMs},
      authToken: authToken,
    );
    if (session.joinCode.isNotEmpty) {
      await _delete(
        'class_session_codes/${session.joinCode}',
        authToken: authToken,
      );
    }
    return session.copyWith(status: 'ended', updatedAt: nowMs);
  }

  /// Aggregates live responses and hand-raise counts for display.
  static BodockClassSessionSummary aggregateResponses(
    BodockClassSessionSnapshot session,
  ) {
    final optionCounts = <String, int>{
      for (final opt in session.prompt.options) opt: 0,
    };
    final matchingResponses = session.responses.where((r) {
      if (session.prompt.id.isEmpty) return true;
      return r.promptId.isEmpty || r.promptId == session.prompt.id;
    }).toList(growable: false);

    final shortAnswers = <BodockClassSessionResponse>[];
    for (final r in matchingResponses) {
      if (session.prompt.type == BodockClassSessionPromptType.shortAnswer) {
        shortAnswers.add(r);
      } else {
        optionCounts[r.answer] = (optionCounts[r.answer] ?? 0) + 1;
      }
    }

    final handRaisedCount = session.participants
        .where((p) => p.handRaised)
        .length;

    return BodockClassSessionSummary(
      participantCount: session.participants.length,
      responseCount: matchingResponses.length,
      handRaisedCount: handRaisedCount,
      optionCounts: Map<String, int>.unmodifiable(optionCounts),
      shortAnswers: List<BodockClassSessionResponse>.unmodifiable(shortAnswers),
    );
  }

  static String _encodeRtdbPathSegments(String path) {
    return path
        .split('/')
        .where((s) => s.isNotEmpty)
        .map((s) {
          try {
            return Uri.encodeComponent(Uri.decodeComponent(s));
          } catch (_) {
            return Uri.encodeComponent(s);
          }
        })
        .join('/');
  }

  Future<dynamic> _getJson(String path, {String? authToken}) async {
    final uri = buildBodockRtdbUri(kBodockDefaultRtdbBaseUrl, _encodeRtdbPathSegments(path), idToken: authToken);
    final res = await _client.get(uri).timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('RTDB GET failed (${res.statusCode})');
    }
    if (res.body.trim().isEmpty || res.body.trim() == 'null') return null;
    return jsonDecode(res.body);
  }

  Future<void> _putJson(
    String path,
    Map<String, dynamic> body, {
    String? authToken,
  }) async {
    final uri = buildBodockRtdbUri(kBodockDefaultRtdbBaseUrl, _encodeRtdbPathSegments(path), idToken: authToken);
    final res = await _client
        .put(
          uri,
          headers: const <String, String>{
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('RTDB PUT failed (${res.statusCode})');
    }
  }

  Future<void> _patchJson(
    String path,
    Map<String, dynamic> body, {
    String? authToken,
  }) async {
    final uri = buildBodockRtdbUri(kBodockDefaultRtdbBaseUrl, _encodeRtdbPathSegments(path), idToken: authToken);
    final res = await _client
        .patch(
          uri,
          headers: const <String, String>{
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('RTDB PATCH failed (${res.statusCode})');
    }
  }

  Future<void> _delete(String path, {String? authToken}) async {
    final uri = buildBodockRtdbUri(kBodockDefaultRtdbBaseUrl, _encodeRtdbPathSegments(path), idToken: authToken);
    final res = await _client.delete(uri).timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('RTDB DELETE failed (${res.statusCode})');
    }
  }

  /// R63 (BDK-R63-G3): picks an unoccupied random 6-digit join code. Any
  /// existing `class_session_codes/{code}` node (active or leftover) counts as
  /// a collision because the rules only let the same owner overwrite it. The
  /// probe is unauthenticated because the node is `.read: true` and a stale
  /// teacher token must not turn the probe into a 401.
  Future<String> _pickUniqueJoinCode({String? avoidCode}) async {
    for (var attempt = 1; attempt <= maxJoinCodeAttempts; attempt++) {
      final candidate = generateJoinCode();
      if (avoidCode != null && candidate == avoidCode) continue;
      final existing = await _getJson('class_session_codes/$candidate');
      if (existing == null) return candidate;
      debugPrint(
        '[BodockClassSession] Join code collision '
        '(attempt $attempt/$maxJoinCodeAttempts): $candidate',
      );
    }
    throw StateError(
      'join_code_unavailable: 사용 가능한 6자리 참여 코드를 찾지 못했습니다 '
      '($maxJoinCodeAttempts회 시도)',
    );
  }

  /// R63 (BDK-R63-G3): normalizes prompt options to the
  /// `database.rules.json` contract — drops null/blank/non-scalar entries,
  /// clips each option to 60 chars, removes duplicates while preserving order,
  /// caps at 6 entries, and falls back to the prompt type defaults when
  /// nothing usable remains.
  static List<String> _normalizeOptions(
    BodockClassSessionPromptType type,
    List<Object?>? options,
  ) {
    if (options == null || options.isEmpty) {
      return defaultOptionsFor(type);
    }
    final resolved = <String>[];
    for (final Object? raw in options) {
      if (raw == null || raw is Map || raw is List) continue;
      final cleaned = _clip(raw.toString(), maxOptionLength);
      if (cleaned.isEmpty) continue;
      if (resolved.contains(cleaned)) continue;
      resolved.add(cleaned);
      if (resolved.length >= maxPromptOptions) break;
    }
    if (resolved.isEmpty) return defaultOptionsFor(type);
    return List<String>.unmodifiable(resolved);
  }

  static String _clip(String raw, int maxLen) {
    final trimmed = raw.trim();
    if (trimmed.length <= maxLen) return trimmed;
    return trimmed.substring(0, maxLen);
  }
}

int _parseInt(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw?.toString() ?? '') ?? 0;
}
