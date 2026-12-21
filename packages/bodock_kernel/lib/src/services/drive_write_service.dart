import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../runtime/bodock_domains.dart';

/// Canonical Firebase Hosting authorized domain for Boardest CloudDock OAuth connect.
const String kBoardestCloudConnectUrl = BodockDomains.legacyCloudConnectBaseUrl;

/// Canonical Firebase Hosting authorized domain for Boardest Teacher OAuth login.
const String kBoardestTeacherOAuthUrl = BodockDomains.legacyTeacherOAuthBaseUrl;

/// Canonical Cloudflare Worker endpoint for Google OAuth2 refresh token exchange.
const String kBoardestTokenRefreshWorkerUrl =
    'https://boardest-cloud-token.jiwho.workers.dev/api/auth/token/refresh';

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

/// Result of uploading or updating a `.pen` / `.file.pen` / `.tbp` file to Google Drive.
class BodockDriveUploadResult {
  const BodockDriveUploadResult({
    required this.ok,
    this.fileId,
    this.name,
    this.mimeType,
    this.error,
  });

  final bool ok;
  final String? fileId;
  final String? name;
  final String? mimeType;
  final String? error;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        if (fileId != null) 'id': fileId,
        if (fileId != null) 'fileId': fileId,
        if (name != null) 'name': name,
        if (mimeType != null) 'mimeType': mimeType,
        if (error != null) 'error': error,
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
  });

  final bool ok;
  final String? fileId;
  final String? name;
  final String? mimeType;
  final String? error;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        if (fileId != null) 'id': fileId,
        if (fileId != null) 'fileId': fileId,
        if (name != null) 'name': name,
        if (mimeType != null) 'mimeType': mimeType,
        if (error != null) 'error': error,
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
  });

  final bool ok;
  final List<String> deletedFileIds;
  final List<String> failedFileIds;
  final bool is32HexPointer;
  final String? error;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'deletedFileIds': deletedFileIds,
        'failedFileIds': failedFileIds,
        'is32HexPointer': is32HexPointer,
        if (error != null) 'error': error,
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
  }) : _client = httpClient ?? http.Client();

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
  final String oauthWorkerUrl;
  final String? oauthClientId;
  final String? oauthClientSecret;
  final BodockTokenRefresher? customRefresher;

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
  }) async {
    final token = refreshToken.trim();
    if (token.isEmpty) return null;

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
          final json = jsonDecode(resp.body) as Map<String, dynamic>;
          final newAccess = json['access_token']?.toString().trim() ?? '';
          if (newAccess.isNotEmpty) {
            return BodockTokenRefreshResult(
              accessToken: newAccess,
              expiresInSeconds: (json['expires_in'] as num?)?.toInt() ?? 3600,
              refreshToken: json['refresh_token']?.toString(),
            );
          }
        }
      } catch (_) {}
    }

    if (oauthWorkerUrl.isNotEmpty) {
      try {
        final payload = <String, dynamic>{
          'refreshToken': token,
          if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
          if (teacherId != null && teacherId.trim().isNotEmpty)
            'teacherId': teacherId.trim(),
        };
        final resp = await _client
            .post(
              Uri.parse(oauthWorkerUrl),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final json = jsonDecode(resp.body) as Map<String, dynamic>;
          final newAccess = (json['accessToken'] ?? json['access_token'])
                  ?.toString()
                  .trim() ??
              '';
          if (newAccess.isNotEmpty) {
            return BodockTokenRefreshResult(
              accessToken: newAccess,
              expiresInSeconds:
                  (json['expiresIn'] ?? json['expires_in'] as num?)?.toInt() ??
                      3600,
              refreshToken:
                  (json['refreshToken'] ?? json['refresh_token'])?.toString(),
            );
          }
        }
      } catch (_) {}
    }
    return null;
  }

  /// Executes a Drive HTTP call with automatic 1-time Refresh Token recovery on HTTP 401.
  Future<http.Response> executeWithAutoRefresh({
    required String accessToken,
    String? refreshToken,
    required Future<http.Response> Function(String token) request,
    Future<void> Function(BodockTokenRefreshResult refreshed)? onTokenRefreshed,
  }) async {
    var response = await request(accessToken);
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
    response = await request(refreshed.accessToken);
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
    final escapedName = folderName.replaceAll("'", "\\'");
    final parentClause =
        (parentId != null && parentId.isNotEmpty) ? " and '$parentId' in parents" : '';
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

    if (listResp.statusCode == 200) {
      final decoded = jsonDecode(listResp.body) as Map<String, dynamic>;
      final files = decoded['files'] as List<dynamic>? ?? const [];
      if (files.isNotEmpty) {
        final id = (files.first as Map)['id']?.toString();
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
      final created = jsonDecode(createResp.body) as Map<String, dynamic>;
      return created['id']?.toString();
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
    final meta = <String, dynamic>{
      'name': fileName,
      'mimeType': mimeType,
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
      ..add(utf8.encode('Content-Type: $mimeType\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final payload = bodyBuilder.takeBytes();

    final isUpdate = existingFileId != null && existingFileId.isNotEmpty;
    final uri = isUpdate
        ? Uri.parse(
            '$_driveUploadApi/$existingFileId?uploadType=multipart&fields=id,name,mimeType',
          )
        : Uri.parse(
            '$_driveUploadApi?uploadType=multipart&fields=id,name,mimeType',
          );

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
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      return BodockDriveUploadResult(
        ok: true,
        fileId: decoded['id']?.toString(),
        name: decoded['name']?.toString() ?? fileName,
        mimeType: decoded['mimeType']?.toString() ?? mimeType,
      );
    }

    return BodockDriveUploadResult(
      ok: false,
      name: fileName,
      error: 'Google Drive upload failed (HTTP ${resp.statusCode})',
    );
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
        final decoded =
            jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        return BodockDriveRenameResult(
          ok: true,
          fileId: decoded['id']?.toString() ?? trimmedId,
          name: decoded['name']?.toString() ?? trimmedName,
          mimeType: decoded['mimeType']?.toString(),
        );
      }

      return BodockDriveRenameResult(
        ok: false,
        fileId: trimmedId,
        name: trimmedName,
        error: 'Google Drive rename failed (HTTP ${resp.statusCode})',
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
              Uri.parse('$_driveFilesApi/$trimmed'),
              headers: {'Authorization': 'Bearer $tok'},
            )
            .timeout(const Duration(seconds: 15)),
      );
      return resp.statusCode == 204 ||
          resp.statusCode == 200 ||
          resp.statusCode == 404;
    } catch (_) {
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
    Future<void> handleRefresh(BodockTokenRefreshResult res) async {
      effectiveAccess = res.accessToken;
      if (onTokenRefreshed != null) {
        await onTokenRefreshed(res);
      }
    }

    final isHexPointer =
        (fileName != null && is32HexPointerName(fileName)) ||
            pointerJson != null;
    Map<String, dynamic>? resolvedPointer = pointerJson;

    if (isHexPointer && resolvedPointer == null) {
      try {
        final contentResp = await executeWithAutoRefresh(
          accessToken: effectiveAccess,
          refreshToken: refreshToken,
          onTokenRefreshed: handleRefresh,
          request: (tok) => _client
              .get(
                Uri.parse('$_driveFilesApi/$fileId?alt=media'),
                headers: {'Authorization': 'Bearer $tok'},
              )
              .timeout(const Duration(seconds: 12)),
        );
        if (contentResp.statusCode == 200) {
          final decoded = jsonDecode(contentResp.body);
          if (decoded is Map<String, dynamic>) {
            resolvedPointer = decoded;
          }
        }
      } catch (_) {}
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
    for (final targetId in orderedTargets) {
      final ok = await deleteFile(
        fileId: targetId,
        accessToken: effectiveAccess,
        refreshToken: refreshToken,
        onTokenRefreshed: handleRefresh,
      );
      if (ok) {
        deleted.add(targetId);
      } else {
        failed.add(targetId);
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
