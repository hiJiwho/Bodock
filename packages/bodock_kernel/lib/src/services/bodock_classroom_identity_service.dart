import 'bodock_error_sanitizer.dart';
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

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

  /// Deterministic high-entropy hidden password for automatic classroom sign-in.
  String get hiddenPassword {
    final digest = sha256
        .convert(utf8.encode('bodock-classroom-v1:$hiddenEmail:$classKey'))
        .toString();
    return 'Bd#${digest.substring(0, 24)}!9';
  }

  /// RTDB path where Web/Mobile/macOS classroom clients register their FCM token.
  String get fcmTokenRtdbPath =>
      'fcm_tokens/${Uri.encodeComponent(schoolId.trim().toLowerCase())}/$classKey';

  /// RTDB path monitored by Windows SSE background listener & classroom polling.
  String get mealCallRtdbPath =>
      'eat_calls/${Uri.encodeComponent('${schoolId.trim().toLowerCase()}_${grade}_$classNum')}.json';

  /// RTDB path for classroom announcements (MsgDock).
  String get classMessageRtdbPath =>
      'messages/${Uri.encodeComponent(schoolId.trim().toLowerCase())}/$classKey/latest.json';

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

/// Firebase Auth REST session returned for a hidden classroom account.
class BodockClassroomAuthSession {
  const BodockClassroomAuthSession({
    required this.uid,
    required this.idToken,
    required this.refreshToken,
    required this.email,
    required this.expiresAtMs,
  });

  final String uid;
  final String idToken;
  final String refreshToken;
  final String email;
  final int expiresAtMs;

  /// Returns true when the ID token is expired or within [bufferMs] of expiry.
  bool isExpiringSoon({int bufferMs = 5 * 60 * 1000, int? nowMs}) {
    final effectiveNow = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return expiresAtMs <= 0 || effectiveNow + bufferMs >= expiresAtMs;
  }
}

/// Parsed Firebase RTDB Server-Sent Events (`text/event-stream`) frame.
class BodockRtdbSseEvent {
  const BodockRtdbSseEvent({
    required this.event,
    required this.path,
    required this.data,
  });

  final String event;
  final String path;
  final Object? data;
}

/// Runtime client for hidden classroom Firebase Auth sign-in/sign-up,
/// FCM token registration, and pure-Dart RTDB SSE frame parsing.
class BodockClassroomIdentityService {
  BodockClassroomIdentityService({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;

  static const String _identityBase =
      'https://identitytoolkit.googleapis.com/v1';
  static const String _secureTokenBase =
      'https://securetoken.googleapis.com/v1';
  static const Duration _authTimeout = Duration(seconds: 8);

  String? _lastAuthErrorCode;
  int? _lastAuthStatusCode;

  /// Last Firebase Auth REST error code (e.g. `USER_DISABLED`, `TOKEN_EXPIRED`,
  /// `INVALID_REFRESH_TOKEN`, `TOO_MANY_ATTEMPTS_TRY_LATER`) from the most
  /// recent auth/refresh attempt, or `null` when succeeded.
  String? get lastAuthErrorCode => _lastAuthErrorCode;

  /// Last HTTP status code from the most recent auth/refresh attempt.
  int? get lastAuthStatusCode => _lastAuthStatusCode;

  /// True when the last auth error should NOT trigger blind sign-in fallback
  /// (disabled account, rate-limited, or server failure). Refresh-token errors
  /// such as `INVALID_REFRESH_TOKEN` are intentionally NOT included here: the
  /// caller falls back to hidden classroom sign-in to recover transparently.
  bool get isNonRetryableAuthFailure {
    final code = _lastAuthErrorCode ?? '';
    final st = _lastAuthStatusCode ?? 0;
    if (st == 429 || st >= 500) return true;
    return code == 'USER_DISABLED' ||
        code == 'TOO_MANY_ATTEMPTS_TRY_LATER' ||
        code == 'OPERATION_NOT_ALLOWED';
  }

  /// Masks API keys, passwords, and tokens embedded in auth/RTDB URLs before
  /// they are logged or displayed (e.g. `?key=`, `?auth=`, `refresh_token=`).
  static String redactAuthUrl(String rawUrl) =>
      BodockErrorSanitizer.sanitize(rawUrl);

  static int _normalizedExpiresInSeconds(Object? raw) {
    final parsed = raw is num
        ? raw.toInt()
        : int.tryParse((raw ?? '').toString().trim());
    if (parsed == null || parsed <= 0) return 3600;
    if (parsed < 60) return 60;
    if (parsed > 86400) return 86400;
    return parsed;
  }

  static String? parseFirebaseErrorCode(String rawBody) {
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['message'] != null) {
          return err['message'].toString().trim().split(':').first.trim();
        }
        if (err is String && err.trim().isNotEmpty) {
          return err.trim();
        }
      }
    } catch (e) {
      debugPrint(
        '[BodockClassroomIdentity] Failed to parse Firebase error JSON: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
    return null;
  }

  /// Signs in with the deterministic hidden classroom account, creating it via
  /// `accounts:signUp` automatically if it does not exist yet.
  Future<BodockClassroomAuthSession?> signInOrSignUp(
    BodockClassroomIdentity identity, {
    required String firebaseApiKey,
  }) async {
    _lastAuthErrorCode = null;
    _lastAuthStatusCode = null;
    final key = firebaseApiKey.trim();
    if (key.isEmpty) return null;

    final body = jsonEncode({
      'email': identity.hiddenEmail,
      'password': identity.hiddenPassword,
      'returnSecureToken': true,
    });
    const headers = {'Content-Type': 'application/json'};

    http.Response signInResp;
    try {
      signInResp = await _client
          .post(
            Uri.parse('$_identityBase/accounts:signInWithPassword?key=${Uri.encodeQueryComponent(key)}'),
            headers: headers,
            body: body,
          )
          .timeout(_authTimeout);
    } catch (e) {
      _lastAuthErrorCode = 'NETWORK_ERROR';
      debugPrint(
        '[BodockClassroomIdentity] sign-in request failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
    _lastAuthStatusCode = signInResp.statusCode;
    if (signInResp.statusCode >= 200 && signInResp.statusCode < 300) {
      _lastAuthErrorCode = null;
      return _parseAuthResponse(signInResp.body, identity.hiddenEmail);
    }

    final signInErr = parseFirebaseErrorCode(signInResp.body);
    _lastAuthErrorCode = signInErr ?? 'HTTP_${signInResp.statusCode}';

    // Do not blindly attempt sign-up on transient server/rate-limit or disabled-account failures.
    if (signInResp.statusCode == 429 ||
        signInResp.statusCode >= 500 ||
        signInErr == 'USER_DISABLED' ||
        signInErr == 'TOO_MANY_ATTEMPTS_TRY_LATER' ||
        signInErr == 'OPERATION_NOT_ALLOWED') {
      return null;
    }

    http.Response signUpResp;
    try {
      signUpResp = await _client
          .post(
            Uri.parse('$_identityBase/accounts:signUp?key=${Uri.encodeQueryComponent(key)}'),
            headers: headers,
            body: body,
          )
          .timeout(_authTimeout);
    } catch (e) {
      _lastAuthErrorCode = 'NETWORK_ERROR';
      debugPrint(
        '[BodockClassroomIdentity] sign-up request failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
    _lastAuthStatusCode = signUpResp.statusCode;
    if (signUpResp.statusCode >= 200 && signUpResp.statusCode < 300) {
      _lastAuthErrorCode = null;
      return _parseAuthResponse(signUpResp.body, identity.hiddenEmail);
    }
    _lastAuthErrorCode =
        parseFirebaseErrorCode(signUpResp.body) ?? 'HTTP_${signUpResp.statusCode}';
    return null;
  }

  /// Exchanges a Firebase Auth [refreshToken] for a fresh ID token via
  /// `securetoken.googleapis.com/v1/token`.
  Future<BodockClassroomAuthSession?> refreshAuthToken({
    required String refreshToken,
    required String firebaseApiKey,
    String fallbackEmail = '',
    String fallbackUid = '',
  }) async {
    _lastAuthErrorCode = null;
    _lastAuthStatusCode = null;
    final key = firebaseApiKey.trim();
    final rt = refreshToken.trim();
    if (key.isEmpty || rt.isEmpty) return null;

    http.Response resp;
    try {
      resp = await _client
          .post(
            Uri.parse('$_secureTokenBase/token?key=${Uri.encodeQueryComponent(key)}'),
            headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
            body:
                'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(rt)}',
          )
          .timeout(_authTimeout);
    } catch (e) {
      _lastAuthErrorCode = 'NETWORK_ERROR';
      debugPrint(
        '[BodockClassroomIdentity] token refresh request failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
    _lastAuthStatusCode = resp.statusCode;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _lastAuthErrorCode =
          parseFirebaseErrorCode(resp.body) ?? 'HTTP_${resp.statusCode}';
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(resp.body);
    } on FormatException {
      _lastAuthErrorCode = 'INVALID_JSON';
      return null;
    }
    if (decoded is! Map) {
      _lastAuthErrorCode = 'INVALID_RESPONSE';
      return null;
    }
    final idToken =
        (decoded['id_token'] ?? decoded['idToken'])?.toString().trim() ?? '';
    final uid =
        (decoded['user_id'] ?? decoded['localId'] ?? fallbackUid)
            .toString()
            .trim();
    if (idToken.isEmpty || uid.isEmpty) {
      _lastAuthErrorCode = 'INVALID_RESPONSE';
      return null;
    }
    final nextRefresh =
        (decoded['refresh_token'] ?? decoded['refreshToken'] ?? rt)
            .toString()
            .trim();
    final expiresSec = _normalizedExpiresInSeconds(
      decoded['expires_in'] ?? decoded['expiresIn'],
    );
    return BodockClassroomAuthSession(
      uid: uid,
      idToken: idToken,
      refreshToken: nextRefresh.isNotEmpty ? nextRefresh : rt,
      email: fallbackEmail,
      expiresAtMs:
          DateTime.now().millisecondsSinceEpoch + (expiresSec * 1000),
    );
  }

  BodockClassroomAuthSession? _parseAuthResponse(
    String rawBody,
    String fallbackEmail,
  ) {
    Object? decoded;
    try {
      decoded = jsonDecode(rawBody);
    } on FormatException {
      _lastAuthErrorCode = 'INVALID_JSON';
      return null;
    }
    if (decoded is! Map) {
      _lastAuthErrorCode = 'INVALID_RESPONSE';
      return null;
    }
    final idToken = decoded['idToken']?.toString() ?? '';
    final uid = decoded['localId']?.toString() ?? '';
    if (idToken.isEmpty || uid.isEmpty) {
      _lastAuthErrorCode = 'INVALID_RESPONSE';
      return null;
    }
    final expiresSec = _normalizedExpiresInSeconds(decoded['expiresIn']);
    return BodockClassroomAuthSession(
      uid: uid,
      idToken: idToken,
      refreshToken: decoded['refreshToken']?.toString() ?? '',
      email: decoded['email']?.toString() ?? fallbackEmail,
      expiresAtMs:
          DateTime.now().millisecondsSinceEpoch + (expiresSec * 1000),
    );
  }

  /// Registers or updates the classroom device's FCM token in RTDB
  /// (`fcm_tokens/{schoolId}/{grade}-{classNum}`).
  Future<bool> registerFcmToken(
    BodockClassroomIdentity identity, {
    required String rtdbBaseUrl,
    required String fcmToken,
    required String platform,
    String? idToken,
  }) async {
    final cleanToken = fcmToken.trim();
    final cleanBase = rtdbBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanToken.isEmpty || cleanBase.isEmpty) return false;
    final baseUri = Uri.tryParse(cleanBase);
    if (baseUri == null ||
        !baseUri.isScheme('https') ||
        baseUri.host.isEmpty ||
        baseUri.userInfo.isNotEmpty) {
      return false;
    }
    final authQuery = (idToken != null && idToken.trim().isNotEmpty)
        ? '?auth=${Uri.encodeQueryComponent(idToken.trim())}'
        : '';
    // Never log [uri] directly: it carries the Firebase ID token in `?auth=`.
    final uri = Uri.parse(
      '$cleanBase/${identity.fcmTokenRtdbPath}.json$authQuery',
    );
    try {
      final resp = await _client
          .put(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'token': cleanToken,
              'platform':
                  platform.trim().isNotEmpty ? platform.trim() : 'unknown',
              'classKey': identity.classKey,
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
            }),
          )
          .timeout(_authTimeout);
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (e) {
      debugPrint(
        '[BodockClassroomIdentity] FCM token registration failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return false;
    }
  }

  /// Parses Firebase RTDB `text/event-stream` lines into structured SSE events
  /// (`put` / `patch`), ignoring `keep-alive` frames.
  static Stream<BodockRtdbSseEvent> parseRtdbSseStream(
    Stream<String> lines,
  ) async* {
    const maxSseFrameChars = 1024 * 1024;
    String currentEvent = 'put';
    final dataBuffer = StringBuffer();
    var frameOverflow = false;

    BodockRtdbSseEvent? flush() {
      if (frameOverflow) {
        dataBuffer.clear();
        frameOverflow = false;
        return null;
      }
      final rawData = dataBuffer.toString().trim();
      dataBuffer.clear();
      if (rawData.isEmpty || currentEvent == 'keep-alive') return null;
      try {
        final decoded = jsonDecode(rawData);
        if (decoded is Map) {
          return BodockRtdbSseEvent(
            event: currentEvent,
            path: decoded['path']?.toString() ?? '/',
            data: decoded['data'],
          );
        }
      } catch (e) {
        debugPrint('[BodockClassroomIdentity] Failed to parse RTDB SSE event JSON: ${BodockErrorSanitizer.sanitize(e)}');
      }
      return null;
    }

    await for (final rawLine in lines) {
      final line = rawLine.replaceAll('\r', '');
      if (line.isEmpty) {
        final evt = flush();
        if (evt != null) yield evt;
        currentEvent = 'put';
        continue;
      }
      if (line.startsWith('event:')) {
        currentEvent = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        if (frameOverflow) continue;
        final payload = line.substring(5).trim();
        if (dataBuffer.length + payload.length + 1 > maxSseFrameChars) {
          dataBuffer.clear();
          frameOverflow = true;
          continue;
        }
        if (dataBuffer.isNotEmpty) dataBuffer.write('\n');
        dataBuffer.write(payload);
      }
    }
    final trailing = flush();
    if (trailing != null) yield trailing;
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}
