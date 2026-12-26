import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../evc/bodock_bdm_spec.dart';
import '../models/bodock_module.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import 'bodock_bdm_package_reader.dart';
import 'bodock_standalone_file_stub.dart'
    if (dart.library.io) 'bodock_standalone_file_io.dart';
import 'bodock_standalone_policy.dart';

/// Maximum allowed size (32 MiB) for a remote `?bdm=` `.BDM` package fetch.
const int kBodockMaxRemoteBdmBytes = 32 * 1024 * 1024;

/// Maximum number of HTTP redirects followed when fetching a remote `.BDM`.
const int kBodockMaxRemoteBdmRedirects = 5;

/// Default timeout for a single remote `.BDM` HTTP request and body read.
const Duration kBodockRemoteBdmFetchTimeout = Duration(seconds: 30);

/// Maximum bytes drained from an HTTP redirect response body before aborting.
const int kBodockMaxRedirectDrainBytes = 64 * 1024;

/// Describes a `.BDM` module package to mount into [BodockStandaloneHost] or
/// [BodockStandaloneApp] from memory bytes, a local file, a Flutter asset, or
/// a remote HTTPS (or localhost dev HTTP) URL.
class BodockStandaloneBdmSource {
  const BodockStandaloneBdmSource._({
    this.bytes,
    this.filePath,
    this.assetPath,
    this.url,
    this.manifest,
    this.moduleId,
    this.fileName,
    this.masterKey,
    this.encrypted = true,
    this.httpClient,
    this.urlLoader,
    this.maxRemoteBytes = kBodockMaxRemoteBdmBytes,
    this.scrubQueryAfterFetch = true,
    this.requestTimeout = kBodockRemoteBdmFetchTimeout,
  });

  /// Loads a `.BDM` package directly from raw bytes in memory.
  const BodockStandaloneBdmSource.bytes(
    Uint8List bytes, {
    BodockModuleManifest? manifest,
    String? moduleId,
    String? fileName,
    String? masterKey,
    bool encrypted = true,
  }) : this._(
          bytes: bytes,
          manifest: manifest,
          moduleId: moduleId,
          fileName: fileName,
          masterKey: masterKey,
          encrypted: encrypted,
        );

  /// Loads a `.BDM` package from a local filesystem path (desktop/mobile).
  const BodockStandaloneBdmSource.file(
    String filePath, {
    BodockModuleManifest? manifest,
    String? moduleId,
    String? masterKey,
    bool encrypted = true,
  }) : this._(
          filePath: filePath,
          manifest: manifest,
          moduleId: moduleId,
          fileName: filePath,
          masterKey: masterKey,
          encrypted: encrypted,
        );

  /// Loads a `.BDM` package bundled as a Flutter asset (e.g. `assets/tbp-viewer.flutter.BDM`).
  const BodockStandaloneBdmSource.asset(
    String assetPath, {
    BodockModuleManifest? manifest,
    String? moduleId,
    String? masterKey,
    bool encrypted = true,
  }) : this._(
          assetPath: assetPath,
          manifest: manifest,
          moduleId: moduleId,
          fileName: assetPath,
          masterKey: masterKey,
          encrypted: encrypted,
        );

  /// Loads a `.BDM` package from an HTTPS (or localhost dev HTTP) URL
  /// (e.g. `?bdm=https://example.com/demo.web.BDM` on Web or desktop).
  const BodockStandaloneBdmSource.url(
    String url, {
    BodockModuleManifest? manifest,
    String? moduleId,
    String? fileName,
    String? masterKey,
    bool encrypted = true,
    http.Client? httpClient,
    Future<Uint8List> Function(Uri uri)? urlLoader,
    int maxRemoteBytes = kBodockMaxRemoteBdmBytes,
    bool scrubQueryAfterFetch = true,
    Duration requestTimeout = kBodockRemoteBdmFetchTimeout,
  }) : this._(
          url: url,
          manifest: manifest,
          moduleId: moduleId,
          fileName: fileName ?? url,
          masterKey: masterKey,
          encrypted: encrypted,
          httpClient: httpClient,
          urlLoader: urlLoader,
          maxRemoteBytes: maxRemoteBytes,
          scrubQueryAfterFetch: scrubQueryAfterFetch,
          requestTimeout: requestTimeout,
        );

  final Uint8List? bytes;
  final String? filePath;
  final String? assetPath;
  final String? url;
  final BodockModuleManifest? manifest;
  final String? moduleId;
  final String? fileName;
  final String? masterKey;
  final bool encrypted;
  final http.Client? httpClient;
  final Future<Uint8List> Function(Uri uri)? urlLoader;
  final int maxRemoteBytes;
  final bool scrubQueryAfterFetch;
  final Duration requestTimeout;

  static bool _isLocalhostDevHost(String host) {
    final normalized = host.trim().toLowerCase();
    return normalized == 'localhost' ||
        normalized == '127.0.0.1' ||
        normalized == '::1' ||
        normalized == '[::1]';
  }

  /// Resolves and validates [rawUrl] to an `https:` URI, or `http:` strictly
  /// for local development (`localhost`, `127.0.0.1`, `::1`).
  /// Relative URLs are resolved against [baseUri] (defaults to [Uri.base]).
  static Uri resolveBdmUri(String rawUrl, {Uri? baseUri}) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || trimmed.contains('\u0000')) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidUrl,
        message: 'BDM URL이 비어 있거나 허용되지 않은 문자를 포함하고 있습니다.',
      );
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidUrl,
        message: '유효하지 않은 BDM URL입니다: $trimmed',
      );
    }

    final Uri resolved;
    if (parsed.hasScheme) {
      resolved = parsed;
    } else {
      final effectiveBase = baseUri ?? Uri.base;
      final baseScheme = effectiveBase.scheme.toLowerCase();
      if (baseScheme != 'https' &&
          !(baseScheme == 'http' && _isLocalhostDevHost(effectiveBase.host))) {
        throw BodockBdmPackageException(
          code: BodockBdmPackageErrorCodes.invalidUrl,
          message: '상대 BDM URL은 HTTPS(또는 개발용 localhost) 환경에서만 로드할 수 있습니다: $trimmed',
        );
      }
      resolved = effectiveBase.resolveUri(parsed);
    }

    if (resolved.userInfo.isNotEmpty) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidUrl,
        message: '보안을 위해 사용자 정보(user:pass@)가 포함된 BDM URL은 허용되지 않습니다.',
      );
    }

    final scheme = resolved.scheme.toLowerCase();
    final host = resolved.host;
    final allowed = host.isNotEmpty &&
        (scheme == 'https' ||
            (scheme == 'http' && _isLocalhostDevHost(host)));
    if (!allowed) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidUrl,
        message: 'HTTPS(또는 개발용 localhost HTTP) BDM URL만 허용합니다: $trimmed',
      );
    }
    return resolved;
  }

  /// Validates that [contentType] (when present) is not an active web document
  /// or script MIME type (such as `text/html`, `image/svg+xml`, or JS).
  static void validateRemoteMimeType(String? contentType) {
    if (contentType == null || contentType.trim().isEmpty) return;
    final mime = contentType.split(';').first.trim().toLowerCase();
    if (mime.isEmpty) return;
    const allowedExact = <String>{
      'application/octet-stream',
      'application/zip',
      'application/x-zip-compressed',
      'application/x-zip',
      'multipart/x-zip',
      'application/vnd.bodock.bdm',
      'application/x-bodock-bdm',
      'binary/octet-stream',
    };
    if (allowedExact.contains(mime)) return;
    throw BodockBdmPackageException(
      code: BodockBdmPackageErrorCodes.invalidMime,
      message: '허용되지 않는 BDM 응답 Content-Type입니다: $mime',
    );
  }

  /// Validates that remote fetched bytes are non-empty, within [maxBytes], and
  /// start with a valid ZIP (`PK\x03\x04`) or encrypted `BDEC` header.
  static void validateRemotePayloadBytes(
    Uint8List payload, {
    int maxBytes = kBodockMaxRemoteBdmBytes,
  }) {
    if (payload.isEmpty) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.emptyPayload,
        message: '원격 BDM 패키지 응답이 비어 있습니다.',
      );
    }
    if (payload.length > maxBytes) {
      throw BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.payloadTooLarge,
        message:
            '원격 BDM 패키지 크기가 허용 상한(${maxBytes ~/ (1024 * 1024)}MB)을 초과했습니다.',
      );
    }
    if (!BodockBdmPackageReader.looksLikeZip(payload) &&
        !BodockBdmPackageReader.looksLikeBdec(payload)) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.invalidZip,
        message: '원격 BDM 응답이 유효한 ZIP 또는 BDEC 시그니처가 아닙니다.',
      );
    }
  }

  /// Resolves the raw `.BDM` bytes from memory, local filesystem, asset bundle,
  /// or remote HTTPS (or localhost dev HTTP) URL.
  Future<Uint8List> loadBytes({
    AssetBundle? bundle,
    Uri? baseUri,
  }) async {
    if (bytes != null) return bytes!;
    if (url != null && url!.trim().isNotEmpty) {
      final resolved = resolveBdmUri(url!, baseUri: baseUri);
      try {
        if (urlLoader != null) {
          final loaded = await urlLoader!(resolved);
          validateRemotePayloadBytes(loaded, maxBytes: maxRemoteBytes);
          return loaded;
        }
        final ownsClient = httpClient == null;
        final client = httpClient ?? http.Client();
        try {
          var currentUri = resolved;
          final seenUris = <String>{currentUri.toString()};
          late http.StreamedResponse streamed;
          var redirects = 0;
          while (true) {
            final request = http.Request('GET', currentUri)
              ..followRedirects = false
              ..maxRedirects = 0
              ..headers['Accept-Encoding'] = 'identity';
            streamed = await client.send(request).timeout(requestTimeout);

            // Re-validate final request URI in case an underlying platform
            // client (such as browser Fetch) followed a redirect internally.
            final finalReqUri = streamed.request?.url;
            if (finalReqUri != null) {
              resolveBdmUri(finalReqUri.toString(), baseUri: currentUri);
            }

            final status = streamed.statusCode;
            final isRedirect = status == 301 ||
                status == 302 ||
                status == 303 ||
                status == 307 ||
                status == 308;
            if (isRedirect) {
              final location = streamed.headers['location']?.trim() ?? '';
              await _drainRedirectBodyBounded(
                streamed.stream,
                timeout: requestTimeout,
              );
              if (location.isEmpty) {
                throw BodockBdmPackageException(
                  code: BodockBdmPackageErrorCodes.fetchFailed,
                  message: 'BDM 리다이렉트 응답에 Location 헤더가 없습니다: $currentUri',
                );
              }
              redirects++;
              if (redirects > kBodockMaxRemoteBdmRedirects) {
                throw BodockBdmPackageException(
                  code: BodockBdmPackageErrorCodes.fetchFailed,
                  message: 'BDM URL 리다이렉트 횟수가 허용 상한을 초과했습니다: $currentUri',
                );
              }
              final nextRaw = currentUri.resolve(location).toString();
              final nextUri = resolveBdmUri(nextRaw, baseUri: currentUri);
              if (!seenUris.add(nextUri.toString())) {
                throw BodockBdmPackageException(
                  code: BodockBdmPackageErrorCodes.fetchFailed,
                  message: 'BDM URL 리다이렉트 순환이 감지되었습니다: $nextUri',
                );
              }
              currentUri = nextUri;
              continue;
            }
            break;
          }

          if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
            throw BodockBdmPackageException(
              code: BodockBdmPackageErrorCodes.fetchFailed,
              message:
                  'BDM URL 로드 실패 (HTTP ${streamed.statusCode}): $currentUri',
            );
          }

          final rawContentLength = streamed.contentLength ??
              int.tryParse(streamed.headers['content-length'] ?? '');
          if (rawContentLength != null && rawContentLength > maxRemoteBytes) {
            throw BodockBdmPackageException(
              code: BodockBdmPackageErrorCodes.payloadTooLarge,
              message:
                  '원격 BDM Content-Length가 허용 상한(${maxRemoteBytes ~/ (1024 * 1024)}MB)을 초과했습니다.',
            );
          }

          validateRemoteMimeType(streamed.headers['content-type']);

          final builder = BytesBuilder(copy: false);
          var totalRead = 0;
          await for (final chunk in streamed.stream.timeout(requestTimeout)) {
            totalRead += chunk.length;
            if (totalRead > maxRemoteBytes) {
              throw BodockBdmPackageException(
                code: BodockBdmPackageErrorCodes.payloadTooLarge,
                message:
                    '원격 BDM 패키지 크기가 허용 상한(${maxRemoteBytes ~/ (1024 * 1024)}MB)을 초과했습니다.',
              );
            }
            builder.add(chunk);
          }

          final loaded = builder.takeBytes();
          validateRemotePayloadBytes(loaded, maxBytes: maxRemoteBytes);
          return loaded;
        } on BodockBdmPackageException {
          rethrow;
        } on TimeoutException {
          throw BodockBdmPackageException(
            code: BodockBdmPackageErrorCodes.fetchFailed,
            message:
                'BDM URL 응답 대기 시간이 초과되었습니다(${requestTimeout.inSeconds}초): $resolved',
          );
        } catch (e) {
          throw BodockBdmPackageException(
            code: BodockBdmPackageErrorCodes.fetchFailed,
            message: 'BDM URL 네트워크 오류: $e',
          );
        } finally {
          if (ownsClient) {
            client.close();
          }
        }
      } finally {
        if (scrubQueryAfterFetch) {
          bodockWebScrubQueryParams(const <String>['bdm']);
        }
      }
    }
    if (filePath != null && filePath!.trim().isNotEmpty) {
      return bodockReadLocalBdmFileBytes(filePath!.trim());
    }
    if (assetPath != null && assetPath!.trim().isNotEmpty) {
      final data = await (bundle ?? rootBundle).load(assetPath!.trim());
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    throw StateError(
      'BodockStandaloneBdmSource has no bytes, url, filePath, or assetPath.',
    );
  }

  /// Resolves or infers a [BodockModuleManifest] from explicit metadata or the
  /// `.BDM` filename (e.g. `tbp-viewer.flutter.BDM` -> id `tbp-viewer`, tier `first`).
  BodockModuleManifest resolveManifest() {
    if (manifest != null) return manifest!;
    final effectiveFileName = _basename(
      fileName ?? filePath ?? assetPath ?? url ?? '',
    );
    final parsedKind = effectiveFileName.isNotEmpty
        ? BodockModKind.parseFileName(effectiveFileName)
        : null;
    final inferredId = (moduleId != null && moduleId!.trim().isNotEmpty)
        ? moduleId!.trim()
        : _inferModuleIdFromFileName(effectiveFileName);
    final canonicalId = BodockStandalonePolicy.normalizeId(inferredId);
    final kind = parsedKind ??
        (BodockStandalonePolicy.isHostDependentSystemModule(canonicalId)
            ? BodockModKind.sys
            : BodockModKind.flutter);

    final BodockTier tier;
    final BodockLayer layer;
    switch (kind) {
      case BodockModKind.sys:
        tier = BodockTier.system;
        layer = BodockLayer.sysmod;
        break;
      case BodockModKind.web:
        tier = BodockTier.third;
        layer = BodockLayer.thirdmod;
        break;
      case BodockModKind.flutter:
        tier = BodockTier.first;
        layer = BodockLayer.firstmod;
        break;
    }

    final pkgName = canonicalId.replaceAll('-', '_');
    return BodockModuleManifest(
      id: canonicalId.isEmpty ? 'standalone-module' : canonicalId,
      name: _defaultDisplayName(canonicalId),
      version: '1.0.0',
      layer: layer,
      tier: tier,
      format: kind.extension.substring(1),
      entry: kind == BodockModKind.web
          ? 'index.html'
          : 'package:$pkgName/main.dart',
      entryLibrary: kind == BodockModKind.web
          ? null
          : 'package:$pkgName/main.dart',
      localPath: filePath,
      url: url,
    );
  }

  static String _basename(String path) {
    var normalized = path.trim();
    if (normalized.isEmpty) return '';
    final uri = Uri.tryParse(normalized);
    if (uri != null && uri.hasScheme && uri.pathSegments.isNotEmpty) {
      return uri.pathSegments.last;
    }
    normalized = normalized.split('#').first.split('?').first;
    normalized = normalized.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  static String _inferModuleIdFromFileName(String fileName) {
    final trimmed = fileName.trim();
    if (trimmed.isEmpty) return 'standalone-module';
    final lower = trimmed.toLowerCase();
    for (final suffix in const [
      '.sys.bdm',
      '.flutter.bdm',
      '.web.bdm',
      '.bdec',
      '.bdm',
      '.evc',
    ]) {
      if (lower.endsWith(suffix)) {
        return trimmed.substring(0, trimmed.length - suffix.length);
      }
    }
    final dot = trimmed.indexOf('.');
    return dot > 0 ? trimmed.substring(0, dot) : trimmed;
  }

  static String _defaultDisplayName(String canonicalId) {
    switch (canonicalId) {
      case 'tbp-viewer':
        return 'TextBook Pro 뷰어';
      case 'pdf-viewer':
        return 'PDF 뷰어';
      default:
        return canonicalId.isEmpty ? 'Bodock Standalone' : canonicalId;
    }
  }

  static Future<void> _drainRedirectBodyBounded(
    Stream<List<int>> stream, {
    required Duration timeout,
  }) async {
    var drained = 0;
    final sub = stream.listen(null);
    try {
      final done = Completer<void>();
      sub.onData((chunk) {
        drained += chunk.length;
        if (drained >= kBodockMaxRedirectDrainBytes && !done.isCompleted) {
          done.complete();
        }
      });
      sub.onError((Object _, StackTrace __) {
        if (!done.isCompleted) done.complete();
      });
      sub.onDone(() {
        if (!done.isCompleted) done.complete();
      });
      await done.future.timeout(timeout, onTimeout: () {});
    } finally {
      await sub.cancel();
    }
  }
}
