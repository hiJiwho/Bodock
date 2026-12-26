import 'dart:convert';
import 'bodock_error_sanitizer.dart';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../runtime/bodock_domains.dart';

/// Canonical Firebase Hosting authorized domain for Boardest CloudDock OAuth connect.
const String kBoardestCloudConnectUrl = BodockDomains.legacyCloudConnectBaseUrl;

/// Canonical Firebase Hosting authorized domain for Boardest Teacher OAuth login.
const String kBoardestTeacherOAuthUrl = BodockDomains.legacyTeacherOAuthBaseUrl;

/// Canonical Cloudflare Worker endpoint for Google OAuth2 refresh token exchange.
const String kBoardestTokenRefreshWorkerUrl =
    '${BodockDomains.cloudAuthApiBaseUrl}/api/auth/token/refresh';

/// Top-level helper delegating to [BodockDriveWriteService.isTokenNearExpiry].
bool isTokenNearExpiry(
  int expiresAtMs, {
  int bufferMs = 5 * 60 * 1000,
  int? nowMs,
}) =>
    BodockDriveWriteService.isTokenNearExpiry(
      expiresAtMs,
      bufferMs: bufferMs,
      nowMs: nowMs,
    );

/// Callback used to refresh an expired Google OAuth2 access token using a refresh token.
typedef BodockTokenRefresher = Future<BodockTokenRefreshResult?> Function(
  String refreshToken,
);

/// Result of exchanging a refresh token for a fresh Google OAuth2 access token.
class BodockTokenRefreshResult {
  const BodockTokenRefreshResult({
    required this.accessToken,
    this.expiresInSeconds = 3600,
    this.refreshToken,
  });

  final String accessToken;
  final int expiresInSeconds;
  final String? refreshToken;
}

/// Structured error parsed from `bdm_cloud_worker` (`{ ok: false, error: {...} }`)
/// or direct Google Drive v3 API error responses.
class BodockDriveError {
  const BodockDriveError({
    required this.code,
    required this.message,
    required this.statusCode,
    this.retryAfterSeconds,
    this.upstreamReason,
  });

  final String code;
  final String message;
  final int statusCode;
  final int? retryAfterSeconds;
  final String? upstreamReason;

  bool get isAuthExpired => statusCode == 401 || code == 'UNAUTHORIZED';
  bool get isForbidden => statusCode == 403 || code == 'FORBIDDEN';
  bool get isQuotaExceeded => code == 'QUOTA_EXCEEDED';
  bool get isNotFound => statusCode == 404 || code == 'NOT_FOUND';
  bool get isRateLimited => statusCode == 429 || code == 'RATE_LIMITED';
  bool get isRetryable =>
      statusCode == 429 ||
      (statusCode >= 500 && statusCode <= 599) ||
      code == 'RATE_LIMITED' ||
      code == 'SERVICE_UNAVAILABLE' ||
      code == 'GATEWAY_TIMEOUT';

  /// User-facing Korean recovery hint for CloudDock / Teacher Console UI.
  String get userMessage {
    if (isAuthExpired) {
      return '구글 드라이브 인증이 만료되었습니다. 다시 연결해 주세요.';
    }
    if (isQuotaExceeded) {
      return '구글 드라이브 저장 용량이 부족합니다. 용량을 확보한 뒤 다시 시도해 주세요.';
    }
    if (isForbidden) {
      return '구글 드라이브 접근 권한이 부족합니다. 권한을 다시 허용해 주세요.';
    }
    if (isNotFound) {
      return '요청한 클라우드 파일을 찾을 수 없습니다.';
    }
    if (isRateLimited) {
      final sec = retryAfterSeconds;
      return sec != null
          ? '요청이 일시적으로 많습니다. 약 $sec초 후 다시 시도해 주세요.'
          : '요청이 일시적으로 많습니다. 잠시 후 다시 시도해 주세요.';
    }
    if (statusCode == 504 || code == 'GATEWAY_TIMEOUT') {
      return '클라우드 응답 시간이 초과되었습니다. 네트워크 상태를 확인 후 다시 시도해 주세요.';
    }
    if (statusCode >= 500) {
      return '구글 드라이브 서버가 일시적으로 불안정합니다. 잠시 후 다시 시도해 주세요.';
    }
    return message.isNotEmpty
        ? message
        : '클라우드 요청 처리 중 오류가 발생했습니다 (HTTP $statusCode).';
  }
}

/// Result of uploading or updating a `.pen` / `.file.pen` / `.tbp` file to Google Drive.
class BodockDriveUploadResult {
  const BodockDriveUploadResult({
    required this.ok,
    this.fileId,
    this.name,
    this.mimeType,
    this.error,
    this.errorCode,
    this.statusCode,
    this.retryAfterSeconds,
  });

  final bool ok;
  final String? fileId;
  final String? name;
  final String? mimeType;
  final String? error;
  final String? errorCode;
  final int? statusCode;
  final int? retryAfterSeconds;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        if (fileId != null) 'id': fileId,
        if (fileId != null) 'fileId': fileId,
        if (name != null) 'name': name,
        if (mimeType != null) 'mimeType': mimeType,
        if (error != null) 'error': error,
        if (errorCode != null) 'errorCode': errorCode,
        if (statusCode != null) 'statusCode': statusCode,
        if (retryAfterSeconds != null) 'retryAfterSeconds': retryAfterSeconds,
      };
}

/// Result of renaming a Google Drive file via `files.update(name)`.
class BodockDriveRenameResult {
  const BodockDriveRenameResult({
    required this.ok,
    this.fileId,
    this.name,
    this.mimeType,
    this.error,
    this.errorCode,
    this.statusCode,
    this.retryAfterSeconds,
  });

  final bool ok;
  final String? fileId;
  final String? name;
  final String? mimeType;
  final String? error;
  final String? errorCode;
  final int? statusCode;
  final int? retryAfterSeconds;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        if (fileId != null) 'id': fileId,
        if (fileId != null) 'fileId': fileId,
        if (name != null) 'name': name,
        if (mimeType != null) 'mimeType': mimeType,
        if (error != null) 'error': error,
        if (errorCode != null) 'errorCode': errorCode,
        if (statusCode != null) 'statusCode': statusCode,
        if (retryAfterSeconds != null) 'retryAfterSeconds': retryAfterSeconds,
      };
}

/// Result of deleting a Drive file or cascading deletion of a 32-hex TBP pointer bundle.
class BodockDriveCascadeDeleteResult {
  const BodockDriveCascadeDeleteResult({
    required this.ok,
    required this.deletedFileIds,
    this.failedFileIds = const [],
    this.is32HexPointer = false,
    this.error,
    this.errorCode,
    this.statusCode,
  });

  final bool ok;
  final List<String> deletedFileIds;
  final List<String> failedFileIds;
  final bool is32HexPointer;
  final String? error;
  final String? errorCode;
  final int? statusCode;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'deletedFileIds': deletedFileIds,
        'failedFileIds': failedFileIds,
        'is32HexPointer': is32HexPointer,
        if (error != null) 'error': error,
        if (errorCode != null) 'errorCode': errorCode,
        if (statusCode != null) 'statusCode': statusCode,
      };
}

/// Google Drive write, Refresh Token auto-renewal (401 recovery), `.pen`/TBP upload,
/// and 32-hex TBP cascading delete service.
class BodockDriveWriteService {
  BodockDriveWriteService({
    http.Client? httpClient,
    this.oauthWorkerUrl = kBoardestTokenRefreshWorkerUrl,
    this.oauthClientId,
    this.oauthClientSecret,
    this.customRefresher,
    Future<void> Function(Duration)? retryDelay,
  })  : _client = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _retryDelay = retryDelay ?? Future<void>.delayed;

  final Future<void> Function(Duration) _retryDelay;

  /// Parses an HTTP `Retry-After` header (integer seconds) clamped to 1..15s.
  static int? parseRetryAfterSeconds(String? rawHeader, {int maxSeconds = 15}) {
    if (rawHeader == null) return null;
    final trimmed = rawHeader.trim();
    if (trimmed.isEmpty) return null;
    final parsed = int.tryParse(trimmed);
    if (parsed != null) {
      return parsed.clamp(1, maxSeconds);
    }
    return null;
  }

  /// Parses an error payload from either `bdm_cloud_worker` or Google Drive v3 API.
  static BodockDriveError parseCloudError(
    int statusCode,
    String body, {
    Map<String, String>? headers,
  }) {
    String? code;
    String? message;
    String? reason;
    int? retryAfter = parseRetryAfterSeconds(
      headers?['retry-after'] ?? headers?['Retry-After'],
    );

    if (body.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          final err = decoded['error'];
          if (err is Map<String, dynamic>) {
            if (err['code'] is String && (err['code'] as String).trim().isNotEmpty) {
              code = (err['code'] as String).trim();
            }
            if (err['message'] is String &&
                (err['message'] as String).trim().isNotEmpty) {
              message = (err['message'] as String).trim();
            }
            final rawRetry = err['retryAfter'] ??
                (err['details'] is Map ? (err['details'] as Map)['retryAfter'] : null);
            if (rawRetry is num && rawRetry > 0) {
              retryAfter ??= rawRetry.toInt().clamp(1, 15);
            }
            final errors = err['errors'];
            if (errors is List && errors.isNotEmpty && errors.first is Map) {
              reason = (errors.first as Map)['reason']?.toString();
            }
            final details = err['details'];
            if (reason == null && details is Map && details['upstreamReason'] != null) {
              reason = details['upstreamReason'].toString();
            }
          }
        }
      } catch (e) {
        debugPrint('[BodockDriveWriteService] Failed to parse cloud error JSON: $e');
      }
    }

    if (code == null) {
      if (statusCode == 401) {
        code = 'UNAUTHORIZED';
      } else if (statusCode == 403) {
        if (reason == 'storageQuotaExceeded' || reason == 'quotaExceeded') {
          code = 'QUOTA_EXCEEDED';
        } else if (reason == 'rateLimitExceeded' ||
            reason == 'userRateLimitExceeded' ||
            reason == 'dailyLimitExceeded') {
          code = 'RATE_LIMITED';
        } else {
          code = 'FORBIDDEN';
        }
      } else if (statusCode == 404) {
        final trimmedLower = body.trimLeft().toLowerCase();
        final ctLower =
            (headers?['content-type'] ?? headers?['Content-Type'] ?? '').toLowerCase();
        final isHtmlFallback = ctLower.contains('text/html') ||
            trimmedLower.startsWith('<!doctype') ||
            trimmedLower.startsWith('<html');
        if (isHtmlFallback) {
          code = 'SERVICE_UNAVAILABLE';
          message ??= '클라우드 저장소 API가 현재 배포 중이거나 일시적으로 이용할 수 없습니다. 잠시 후 다시 시도해 주세요.';
        } else {
          code = 'NOT_FOUND';
        }
      } else if (statusCode == 429) {
        code = 'RATE_LIMITED';
      } else if (statusCode == 503) {
        code = 'SERVICE_UNAVAILABLE';
      } else if (statusCode == 504) {
        code = 'GATEWAY_TIMEOUT';
      } else if (statusCode >= 500) {
        code = 'UPSTREAM_ERROR';
      } else {
        code = 'BAD_REQUEST';
      }
    }

    return BodockDriveError(
      code: code,
      message: message ?? 'Google Drive request failed (HTTP $statusCode)',
      statusCode: statusCode,
      retryAfterSeconds: retryAfter,
      upstreamReason: reason,
    );
  }

  /// Deterministic duplicate resolution for Drive file lists:
  /// keeps the entry with the latest `modifiedTime` per normalized filename,
  /// tie-breaking by `id` ascending.
  static List<Map<String, dynamic>> deduplicateByLatestModified(
    List<Map<String, dynamic>> files,
  ) {
    final byName = <String, Map<String, dynamic>>{};
    for (final file in files) {
      final rawName = (file['name'] ?? file['title'] ?? file['id'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      if (rawName.isEmpty) continue;
      final existing = byName[rawName];
      if (existing == null) {
        byName[rawName] = file;
        continue;
      }
      final existingMs = _parseModifiedMs(existing['modifiedTime'] ?? existing['updatedAt']);
      final candidateMs = _parseModifiedMs(file['modifiedTime'] ?? file['updatedAt']);
      final existingId = (existing['id'] ?? '').toString();
      final candidateId = (file['id'] ?? '').toString();
      if (candidateMs > existingMs ||
          (candidateMs == existingMs && candidateId.compareTo(existingId) < 0)) {
        byName[rawName] = file;
      }
    }
    final result = byName.values.toList();
    result.sort((a, b) {
      final aMs = _parseModifiedMs(a['modifiedTime'] ?? a['updatedAt']);
      final bMs = _parseModifiedMs(b['modifiedTime'] ?? b['updatedAt']);
      if (bMs != aMs) return bMs.compareTo(aMs);
      final nameCmp =
          (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString());
      if (nameCmp != 0) return nameCmp;
      return (a['id'] ?? '').toString().compareTo((b['id'] ?? '').toString());
    });
    return result;
  }

  static int _parseModifiedMs(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String && raw.trim().isNotEmpty) {
      final asInt = int.tryParse(raw.trim());
      if (asInt != null) return asInt;
      final dt = DateTime.tryParse(raw.trim());
      if (dt != null) return dt.millisecondsSinceEpoch;
    }
    return 0;
  }

  static int _parseExpiresIn(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim()) ?? 3600;
    return 3600;
  }

  static const String cloudConnectUrl = kBoardestCloudConnectUrl;
  static const String teacherOAuthUrl = kBoardestTeacherOAuthUrl;
  static const String tokenRefreshWorkerUrl = kBoardestTokenRefreshWorkerUrl;

  /// Returns true when a Google OAuth2 access token expiring at [expiresAtMs]
  /// (epoch milliseconds) is already expired or within [bufferMs] (default 5 min)
  /// of expiring.
  static bool isTokenNearExpiry(
    int expiresAtMs, {
    int bufferMs = 5 * 60 * 1000,
    int? nowMs,
  }) {
    if (expiresAtMs <= 0) return true;
    final currentMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return (expiresAtMs - currentMs) <= bufferMs;
  }

  static const String _driveFilesApi =
      'https://www.googleapis.com/drive/v3/files';
  static const String _driveUploadApi =
      'https://www.googleapis.com/upload/drive/v3/files';
  static const String _googleTokenEndpoint =
      'https://oauth2.googleapis.com/token';

  static final RegExp hex32Pattern = RegExp(r'^[0-9a-fA-F]{32}(?:\.[^/\\]+)?$');

  final http.Client _client;
  final bool _ownsClient;
  bool _closed = false;
  final Map<String, Future<BodockTokenRefreshResult?>> _inFlightRefreshes =
      <String, Future<BodockTokenRefreshResult?>>{};
  final String oauthWorkerUrl;
  final String? oauthClientId;
  final String? oauthClientSecret;
  final BodockTokenRefresher? customRefresher;

  /// Whether [close] / [dispose] has been called on this service.
  bool get isClosed => _closed;

  /// Closes the internally allocated [http.Client] (if not caller-injected).
  /// Safe to call multiple times; never closes an externally provided client.
  void close() {
    if (_closed) return;
    _closed = true;
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Alias for [close] to match Flutter service lifecycle conventions.
  void dispose() => close();

  /// Returns true if [nameOrPointer] is a 32-hex Boardest TBP pointer filename.
  static bool is32HexPointerName(String nameOrPointer) {
    final trimmed = nameOrPointer.trim();
    if (trimmed.isEmpty) return false;
    return hex32Pattern.hasMatch(trimmed);
  }

  /// Extracts all referenced Drive file IDs from a 32-hex TBP pointer JSON shell.
  static List<String> extractReferencedDriveIds(Map<String, dynamic> pointerJson) {
    final ids = <String>{};
    void addIfValid(dynamic raw) {
      final s = raw?.toString().trim() ?? '';
      if (s.length >= 10 && !s.contains(' ') && !s.startsWith('http')) {
        ids.add(s);
      }
    }

    addIfValid(pointerJson['driveFileId']);
    addIfValid(pointerJson['targetFileId']);
    addIfValid(pointerJson['pdfFileId']);
    addIfValid(pointerJson['tbpFileId']);
    addIfValid(pointerJson['penFileId']);
    addIfValid(pointerJson['coverFileId']);
    addIfValid(pointerJson['thumbnailFileId']);
    addIfValid(pointerJson['archiveFileId']);

    final nestedLists = [
      pointerJson['referencedFileIds'],
      pointerJson['attachments'],
      pointerJson['penFiles'],
      pointerJson['assets'],
    ];
    for (final list in nestedLists) {
      if (list is List) {
        for (final item in list) {
          if (item is String) {
            addIfValid(item);
          } else if (item is Map) {
            addIfValid(item['driveFileId']);
            addIfValid(item['fileId']);
            addIfValid(item['id']);
          }
        }
      }
    }
    return ids.toList();
  }

  /// Exchanges [refreshToken] for a fresh access token.
  /// Tries [customRefresher] first, then Google's OAuth2 token endpoint (when client credentials
  /// are configured), and finally the CloudDock refresh proxy worker.
  Future<BodockTokenRefreshResult?> refreshAccessToken(
    String refreshToken, {
    String? email,
    String? teacherId,
  }) {
    final token = refreshToken.trim();
    if (token.isEmpty) return Future<BodockTokenRefreshResult?>.value(null);

    final inFlight = _inFlightRefreshes[token];
    if (inFlight != null) return inFlight;

    final future = _refreshAccessTokenImpl(
      token,
      email: email,
      teacherId: teacherId,
    );
    _inFlightRefreshes[token] = future;
    return future.whenComplete(() {
      if (identical(_inFlightRefreshes[token], future)) {
        _inFlightRefreshes.remove(token);
      }
    });
  }

  Future<BodockTokenRefreshResult?> _refreshAccessTokenImpl(
    String token, {
    String? email,
    String? teacherId,
  }) async {
    if (customRefresher != null) {
      return customRefresher!(token);
    }

    if (oauthClientId != null &&
        oauthClientId!.isNotEmpty &&
        oauthClientSecret != null &&
        oauthClientSecret!.isNotEmpty) {
      try {
        final resp = await _client
            .post(
              Uri.parse(_googleTokenEndpoint),
              headers: {'Content-Type': 'application/x-www-form-urlencoded'},
              body: {
                'client_id': oauthClientId!,
                'client_secret': oauthClientSecret!,
                'refresh_token': token,
                'grant_type': 'refresh_token',
              },
            )
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(resp.body);
          final json = decoded is Map ? decoded : const <String, dynamic>{};
          final newAccess = json['access_token']?.toString().trim() ?? '';
          if (newAccess.isNotEmpty) {
            return BodockTokenRefreshResult(
              accessToken: newAccess,
              expiresInSeconds: _parseExpiresIn(json['expires_in']),
              refreshToken: json['refresh_token']?.toString(),
            );
          }
        }
      } catch (e) {
        debugPrint('[BodockDriveWriteService] Direct Google token refresh failed: ${BodockErrorSanitizer.sanitize(e)}');
      }
    }

    if (oauthWorkerUrl.isNotEmpty) {
      final workerUri = Uri.tryParse(oauthWorkerUrl);
      final isLocalDev = workerUri != null &&
          workerUri.scheme == 'http' &&
          (workerUri.host == 'localhost' ||
              workerUri.host == '127.0.0.1' ||
              workerUri.host == '::1');
      final isSafeWorkerUri = workerUri != null &&
          workerUri.host.isNotEmpty &&
          workerUri.userInfo.isEmpty &&
          (workerUri.scheme == 'https' || isLocalDev);
      if (!isSafeWorkerUri) {
        return null;
      }
      try {
        final payload = <String, dynamic>{
          'refreshToken': token,
          if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
          if (teacherId != null && teacherId.trim().isNotEmpty)
            'teacherId': teacherId.trim(),
        };
        final resp = await _client
            .post(
              workerUri,
              headers: {
                'Content-Type': 'application/json',
                'Origin': BodockDomains.portalBaseUrl,
              },
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(resp.body);
          final json = decoded is Map ? decoded : const <String, dynamic>{};
          final newAccess = (json['accessToken'] ?? json['access_token'])
                  ?.toString()
                  .trim() ??
              '';
          if (newAccess.isNotEmpty) {
            return BodockTokenRefreshResult(
              accessToken: newAccess,
              expiresInSeconds:
                  _parseExpiresIn(json['expiresIn'] ?? json['expires_in']),
              refreshToken:
                  (json['refreshToken'] ?? json['refresh_token'])?.toString(),
            );
          }
        }
      } catch (e) {
        debugPrint('[BodockDriveWriteService] OAuth worker token refresh failed: ${BodockErrorSanitizer.sanitize(e)}');
      }
    }
    return null;
  }

  /// Retries an HTTP call with exponential backoff strictly on HTTP 429 or 5xx.
  /// Never retries 400, 401, 403, or 404. Honors `Retry-After` headers.
  Future<http.Response> executeWithRetry({
    required Future<http.Response> Function() request,
    int maxRetries = 2,
    Duration initialBackoff = const Duration(milliseconds: 300),
    Duration maxRetryDelay = const Duration(seconds: 15),
  }) async {
    var attempt = 0;
    while (true) {
      final response = await request();
      final status = response.statusCode;
      final isRetryable = status == 429 || (status >= 500 && status <= 599);
      if (!isRetryable || attempt >= maxRetries) {
        return response;
      }
      final retryAfterSec = parseRetryAfterSeconds(
        response.headers['retry-after'] ?? response.headers['Retry-After'],
      );
      var waitDuration = retryAfterSec != null
          ? Duration(seconds: retryAfterSec)
          : Duration(milliseconds: initialBackoff.inMilliseconds * (1 << attempt));
      if (waitDuration > maxRetryDelay) {
        waitDuration = maxRetryDelay;
      }
      attempt++;
      await _retryDelay(waitDuration);
    }
  }

  /// Executes a Drive HTTP call with automatic 429/5xx exponential backoff AND
  /// 1-time Refresh Token recovery on HTTP 401.
  Future<http.Response> executeWithAutoRefresh({
    required String accessToken,
    String? refreshToken,
    required Future<http.Response> Function(String token) request,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
    int maxRetries = 2,
  }) async {
    var response = await executeWithRetry(
      request: () => request(accessToken),
      maxRetries: maxRetries,
    );
    if (response.statusCode != 401) return response;

    final rt = refreshToken?.trim() ?? '';
    if (rt.isEmpty) return response;

    final refreshed = await refreshAccessToken(rt);
    if (refreshed == null || refreshed.accessToken.isEmpty) {
      return response;
    }
    if (onTokenRefreshed != null) {
      await onTokenRefreshed(refreshed);
    }
    response = await executeWithRetry(
      request: () => request(refreshed.accessToken),
      maxRetries: maxRetries,
    );
    return response;
  }

  /// Ensures a folder named [folderName] exists in Drive and returns its Drive folder ID.
  Future<String?> ensureFolder({
    required String folderName,
    required String accessToken,
    String? refreshToken,
    String? parentId,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
  }) async {
    final escapedName =
        folderName.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    final escapedParentId =
        parentId?.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    final parentClause = (escapedParentId != null && escapedParentId.isNotEmpty)
        ? " and '$escapedParentId' in parents"
        : '';
    final q = Uri.encodeComponent(
      "name='$escapedName' and mimeType='application/vnd.google-apps.folder' and trashed=false$parentClause",
    );
    final listResp = await executeWithAutoRefresh(
      accessToken: accessToken,
      refreshToken: refreshToken,
      onTokenRefreshed: onTokenRefreshed,
      request: (tok) => _client
          .get(
            Uri.parse('$_driveFilesApi?q=$q&fields=files(id,name)'),
            headers: {'Authorization': 'Bearer $tok'},
          )
          .timeout(const Duration(seconds: 15)),
    );

    if (listResp.statusCode != 200) {
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(listResp.body);
    } on FormatException {
      return null;
    }
    if (decoded is Map) {
      final rawFiles = decoded['files'];
      if (rawFiles is List && rawFiles.isNotEmpty && rawFiles.first is Map) {
        final id = (rawFiles.first as Map)['id']?.toString();
        if (id != null && id.isNotEmpty) return id;
      }
    }

    final metadata = <String, dynamic>{
      'name': folderName,
      'mimeType': 'application/vnd.google-apps.folder',
      if (parentId != null && parentId.isNotEmpty) 'parents': [parentId],
    };
    final createResp = await executeWithAutoRefresh(
      accessToken: accessToken,
      refreshToken: refreshToken,
      onTokenRefreshed: onTokenRefreshed,
      request: (tok) => _client
          .post(
            Uri.parse('$_driveFilesApi?fields=id,name'),
            headers: {
              'Authorization': 'Bearer $tok',
              'Content-Type': 'application/json; charset=UTF-8',
            },
            body: jsonEncode(metadata),
          )
          .timeout(const Duration(seconds: 15)),
    );
    if (createResp.statusCode >= 200 && createResp.statusCode < 300) {
      try {
        final created = jsonDecode(createResp.body);
        if (created is Map) {
          return created['id']?.toString();
        }
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  /// Uploads or updates a `.pen`, `.file.pen`, `.bstpen`, or `.tbp` file via Drive multipart upload.
  Future<BodockDriveUploadResult> uploadFile({
    required String fileName,
    required Uint8List bytes,
    required String accessToken,
    String? refreshToken,
    String mimeType = 'application/octet-stream',
    String? folderName,
    String? parentFolderId,
    String? existingFileId,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
  }) async {
    var effectiveAccess = accessToken;
    Future<void> handleRefresh(BodockTokenRefreshResult res) async {
      effectiveAccess = res.accessToken;
      if (onTokenRefreshed != null) {
        await onTokenRefreshed(res);
      }
    }

    var targetParentId = parentFolderId;
    if ((targetParentId == null || targetParentId.isEmpty) &&
        folderName != null &&
        folderName.isNotEmpty &&
        (existingFileId == null || existingFileId.isEmpty)) {
      targetParentId = await ensureFolder(
        folderName: folderName,
        accessToken: effectiveAccess,
        refreshToken: refreshToken,
        onTokenRefreshed: handleRefresh,
      );
    }

    final boundary = 'bodock_multipart_${DateTime.now().microsecondsSinceEpoch}';
    final safeMimeType = RegExp(r'^[a-zA-Z0-9.+\-]+/[a-zA-Z0-9.+\-]+$')
            .hasMatch(mimeType.trim())
        ? mimeType.trim()
        : 'application/octet-stream';
    final meta = <String, dynamic>{
      'name': fileName,
      'mimeType': safeMimeType,
      if ((existingFileId == null || existingFileId.isEmpty) &&
          targetParentId != null &&
          targetParentId.isNotEmpty)
        'parents': [targetParentId],
    };

    final bodyBuilder = BytesBuilder(copy: false)
      ..add(utf8.encode('--$boundary\r\n'))
      ..add(utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'))
      ..add(utf8.encode(jsonEncode(meta)))
      ..add(utf8.encode('\r\n--$boundary\r\n'))
      ..add(utf8.encode('Content-Type: $safeMimeType\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final payload = bodyBuilder.takeBytes();

    final isUpdate = existingFileId != null && existingFileId.isNotEmpty;
    final uri = isUpdate
        ? Uri.parse(
            '$_driveUploadApi/${Uri.encodeComponent(existingFileId)}?uploadType=multipart&fields=id,name,mimeType',
          )
        : Uri.parse(
            '$_driveUploadApi?uploadType=multipart&fields=id,name,mimeType',
          );

    try {
      final resp = await executeWithAutoRefresh(
        accessToken: effectiveAccess,
        refreshToken: refreshToken,
        onTokenRefreshed: handleRefresh,
        request: (tok) {
          final headers = {
            'Authorization': 'Bearer $tok',
            'Content-Type': 'multipart/related; boundary=$boundary',
          };
          return isUpdate
              ? _client
                  .patch(uri, headers: headers, body: payload)
                  .timeout(const Duration(seconds: 30))
              : _client
                  .post(uri, headers: headers, body: payload)
                  .timeout(const Duration(seconds: 30));
        },
      );

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        Map<dynamic, dynamic> map = const <String, dynamic>{};
        try {
          final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
          if (decoded is Map) map = decoded;
        } on FormatException catch (e) {
          debugPrint(
            '[BodockDriveWriteService] Upload response was not valid UTF-8 JSON: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
        return BodockDriveUploadResult(
          ok: true,
          fileId: map['id']?.toString(),
          name: map['name']?.toString() ?? fileName,
          mimeType: map['mimeType']?.toString() ?? mimeType,
          statusCode: resp.statusCode,
        );
      }

      final parsedErr = parseCloudError(
        resp.statusCode,
        resp.body,
        headers: resp.headers,
      );
      return BodockDriveUploadResult(
        ok: false,
        name: fileName,
        error: parsedErr.userMessage,
        errorCode: parsedErr.code,
        statusCode: parsedErr.statusCode,
        retryAfterSeconds: parsedErr.retryAfterSeconds,
      );
    } catch (e) {
      return BodockDriveUploadResult(
        ok: false,
        name: fileName,
        error: 'Google Drive upload error: ${e.runtimeType}',
        errorCode: 'NETWORK_ERROR',
      );
    }
  }

  /// Renames a Google Drive file via `PATCH /drive/v3/files/{fileId}`.
  Future<BodockDriveRenameResult> renameFile({
    required String fileId,
    required String newName,
    required String accessToken,
    String? refreshToken,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
  }) async {
    final trimmedId = fileId.trim();
    final trimmedName = newName.trim();
    if (trimmedId.isEmpty) {
      return const BodockDriveRenameResult(
        ok: false,
        error: 'fileId is required',
      );
    }
    if (trimmedName.isEmpty) {
      return BodockDriveRenameResult(
        ok: false,
        fileId: trimmedId,
        error: 'newName is required',
      );
    }

    final uri = Uri.parse(
      '$_driveFilesApi/${Uri.encodeComponent(trimmedId)}?fields=id,name,mimeType',
    );
    final payload = jsonEncode({'name': trimmedName});

    try {
      final resp = await executeWithAutoRefresh(
        accessToken: accessToken,
        refreshToken: refreshToken,
        onTokenRefreshed: onTokenRefreshed,
        request: (tok) => _client
            .patch(
              uri,
              headers: {
                'Authorization': 'Bearer $tok',
                'Content-Type': 'application/json; charset=UTF-8',
              },
              body: payload,
            )
            .timeout(const Duration(seconds: 15)),
      );

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        Map<dynamic, dynamic> decoded = const <String, dynamic>{};
        try {
          final parsed = jsonDecode(utf8.decode(resp.bodyBytes));
          if (parsed is Map) decoded = parsed;
        } on FormatException catch (e) {
          debugPrint(
            '[BodockDriveWriteService] Rename response was not valid UTF-8 JSON: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
        return BodockDriveRenameResult(
          ok: true,
          fileId: decoded['id']?.toString() ?? trimmedId,
          name: decoded['name']?.toString() ?? trimmedName,
          mimeType: decoded['mimeType']?.toString(),
        );
      }

      final parsedErr = parseCloudError(
        resp.statusCode,
        resp.body,
        headers: resp.headers,
      );
      return BodockDriveRenameResult(
        ok: false,
        fileId: trimmedId,
        name: trimmedName,
        error: parsedErr.userMessage,
        errorCode: parsedErr.code,
        statusCode: parsedErr.statusCode,
        retryAfterSeconds: parsedErr.retryAfterSeconds,
      );
    } catch (e) {
      return BodockDriveRenameResult(
        ok: false,
        fileId: trimmedId,
        name: trimmedName,
        error: 'Google Drive rename error: ${e.runtimeType}',
      );
    }
  }

  /// Deletes a single file by [fileId] from Google Drive.
  Future<bool> deleteFile({
    required String fileId,
    required String accessToken,
    String? refreshToken,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
  }) async {
    final trimmed = fileId.trim();
    if (trimmed.isEmpty) return false;
    try {
      final resp = await executeWithAutoRefresh(
        accessToken: accessToken,
        refreshToken: refreshToken,
        onTokenRefreshed: onTokenRefreshed,
        request: (tok) => _client
            .delete(
              Uri.parse('$_driveFilesApi/${Uri.encodeComponent(trimmed)}'),
              headers: {'Authorization': 'Bearer $tok'},
            )
            .timeout(const Duration(seconds: 15)),
      );
      return resp.statusCode == 204 ||
          resp.statusCode == 200 ||
          resp.statusCode == 404;
    } catch (e) {
      debugPrint(
        '[BodockDriveWriteService] deleteFile failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return false;
    }
  }

  /// Deletes [fileId], and if [fileName] is a 32-hex TBP pointer (or [pointerJson]
  /// is provided), cascades deletion to all referenced Drive files (PDF, `.pen`, cover, etc.)
  /// before deleting the pointer file itself.
  Future<BodockDriveCascadeDeleteResult> deleteWithCascade({
    required String fileId,
    required String accessToken,
    String? fileName,
    String? refreshToken,
    Map<String, dynamic>? pointerJson,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
  }) async {
    var effectiveAccess = accessToken;
    var effectiveRefresh = refreshToken;
    Future<void> handleRefresh(BodockTokenRefreshResult res) async {
      effectiveAccess = res.accessToken;
      if (res.refreshToken != null && res.refreshToken!.trim().isNotEmpty) {
        effectiveRefresh = res.refreshToken!.trim();
      }
      if (onTokenRefreshed != null) {
        await onTokenRefreshed(res);
      }
    }

    final isHexPointer =
        (fileName != null && is32HexPointerName(fileName)) ||
            pointerJson != null;
    Map<String, dynamic>? resolvedPointer = pointerJson;
    var pointerFetchFailed = false;

    if (isHexPointer && resolvedPointer == null) {
      try {
        final contentResp = await executeWithAutoRefresh(
          accessToken: effectiveAccess,
          refreshToken: effectiveRefresh,
          onTokenRefreshed: handleRefresh,
          request: (tok) => _client
              .get(
                Uri.parse('$_driveFilesApi/${Uri.encodeComponent(fileId)}?alt=media'),
                headers: {'Authorization': 'Bearer $tok'},
              )
              .timeout(const Duration(seconds: 12)),
        );
        if (contentResp.statusCode == 200) {
          final decoded = jsonDecode(utf8.decode(contentResp.bodyBytes));
          if (decoded is Map<String, dynamic>) {
            resolvedPointer = decoded;
          } else {
            pointerFetchFailed = true;
          }
        } else if (contentResp.statusCode != 404) {
          pointerFetchFailed = true;
        }
      } catch (e) {
        pointerFetchFailed = true;
        debugPrint(
          '[BodockDriveWriteService] Failed to resolve Drive pointer JSON: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }

    if (isHexPointer && pointerFetchFailed) {
      return BodockDriveCascadeDeleteResult(
        ok: false,
        deletedFileIds: const [],
        failedFileIds: [fileId],
        is32HexPointer: true,
        error: 'Failed to resolve 32-hex pointer JSON; aborted delete to avoid orphaning child files.',
      );
    }

    final targets = <String>[
      if (resolvedPointer != null) ...extractReferencedDriveIds(resolvedPointer),
      fileId,
    ];
    final seen = <String>{};
    final orderedTargets = <String>[];
    for (final id in targets) {
      if (seen.add(id)) orderedTargets.add(id);
    }

    final deleted = <String>[];
    final failed = <String>[];
    final childTargets =
        orderedTargets.where((id) => id != fileId).toList(growable: false);
    for (final targetId in childTargets) {
      final ok = await deleteFile(
        fileId: targetId,
        accessToken: effectiveAccess,
        refreshToken: effectiveRefresh,
        onTokenRefreshed: handleRefresh,
      );
      if (ok) {
        deleted.add(targetId);
      } else {
        failed.add(targetId);
      }
    }
    // Only delete the pointer file itself if all referenced child assets were
    // cleanly deleted (prevents orphaning child Drive files on partial failure).
    if (failed.isEmpty) {
      final pointerOk = await deleteFile(
        fileId: fileId,
        accessToken: effectiveAccess,
        refreshToken: effectiveRefresh,
        onTokenRefreshed: handleRefresh,
      );
      if (pointerOk) {
        deleted.add(fileId);
      } else {
        failed.add(fileId);
      }
    }

    return BodockDriveCascadeDeleteResult(
      ok: failed.isEmpty,
      deletedFileIds: deleted,
      failedFileIds: failed,
      is32HexPointer: isHexPointer,
      error: failed.isEmpty ? null : '일부 파일 삭제 실패: ${failed.join(', ')}',
    );
  }
}
