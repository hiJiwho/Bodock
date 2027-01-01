import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bodock_domains.dart';
import '../services/bodock_error_sanitizer.dart';

/// Standard desktop browser User-Agent used for Boardest / NEIS / Comcigan / GitHub requests
/// so school firewalls and API gateways do not reject Dart's default `Dart/3.x` header.
const String bodockBrowserUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// Windows-aware [HttpOverrides] that honors system WinINET proxy settings
/// (`HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`)
/// and sets a standard browser User-Agent on all Dart `HttpClient` requests.
class BodockHttpOverrides extends HttpOverrides {
  BodockHttpOverrides({
    this.proxyServer,
    this.allowBadCertificates = false,
  });

  final String? proxyServer;
  final bool allowBadCertificates;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.userAgent = bodockBrowserUserAgent;
    client.connectionTimeout = const Duration(seconds: 15);
    client.idleTimeout = const Duration(seconds: 15);

    final proxy = proxyServer?.trim();
    if (proxy != null && proxy.isNotEmpty) {
      client.findProxy = (uri) => _resolveProxyDirective(uri, proxy);
    }

    if (kDebugMode && allowBadCertificates) {
      client.badCertificateCallback =
          (X509Certificate cert, String host, int port) => true;
    }
    return client;
  }

  static String _resolveProxyDirective(Uri uri, String rawProxy) {
    // Handle protocol-specific Windows format: "http=1.2.3.4:8080;https=1.2.3.4:8443"
    if (rawProxy.contains('=')) {
      final map = <String, String>{};
      for (final entry in rawProxy.split(';')) {
        final idx = entry.indexOf('=');
        if (idx > 0) {
          final key = entry.substring(0, idx).trim().toLowerCase();
          final val = _stripScheme(entry.substring(idx + 1).trim());
          if (val.isNotEmpty) map[key] = val;
        }
      }
      final scheme = uri.scheme.toLowerCase();
      final matched = map[scheme] ?? map['https'] ?? map['http'];
      if (matched != null && matched.isNotEmpty) {
        return 'PROXY $matched; DIRECT';
      }
      return 'DIRECT';
    }

    final cleaned = _stripScheme(rawProxy);
    if (cleaned.isEmpty) return 'DIRECT';
    return 'PROXY $cleaned; DIRECT';
  }

  static final RegExp _safeProxyHostPort = RegExp(
    r'^(?:\[[0-9a-fA-F:]+\]|[a-zA-Z0-9.-]+)(?::\d{1,5})?$',
  );

  static String _stripScheme(String raw) {
    var s = raw.trim();
    if (s.startsWith('http://')) {
      s = s.substring('http://'.length);
    } else if (s.startsWith('https://')) {
      s = s.substring('https://'.length);
    }
    if (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isEmpty || !_safeProxyHostPort.hasMatch(s)) {
      return '';
    }
    return s;
  }
}

bool _bodockHttpOverridesInstalled = false;

/// Installs [BodockHttpOverrides] globally.
/// On Windows, reads `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`
/// (`ProxyEnable` & `ProxyServer`) so school network proxies work seamlessly.
void installBodockHttpOverrides({bool force = false}) {
  if (kIsWeb) return;
  if (_bodockHttpOverridesInstalled && !force) return;

  String? proxyServer;
  if (Platform.isWindows) {
    proxyServer = _readWindowsSystemProxy();
  }
  proxyServer ??= _readEnvProxy();

  HttpOverrides.global = BodockHttpOverrides(proxyServer: proxyServer);
  _bodockHttpOverridesInstalled = true;
}

String? _readEnvProxy() {
  if (kIsWeb) return null;
  final env = Platform.environment;
  final candidate =
      env['HTTPS_PROXY'] ?? env['https_proxy'] ?? env['HTTP_PROXY'] ?? env['http_proxy'];
  if (candidate != null && candidate.trim().isNotEmpty) {
    return candidate.trim();
  }
  return null;
}

String? _readWindowsSystemProxy() {
  const regKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
  try {
    final enableRes = Process.runSync(
      'reg',
      ['query', regKey, '/v', 'ProxyEnable'],
    );
    if (enableRes.exitCode != 0) return null;
    final enableOut = enableRes.stdout?.toString() ?? '';
    final enabledMatch =
        RegExp(r'ProxyEnable\s+REG_DWORD\s+0x([0-9a-fA-F]+)').firstMatch(enableOut);
    if (enabledMatch == null) return null;
    final enabledVal = int.tryParse(enabledMatch.group(1)!, radix: 16) ?? 0;
    if (enabledVal == 0) return null;

    final serverRes = Process.runSync(
      'reg',
      ['query', regKey, '/v', 'ProxyServer'],
    );
    if (serverRes.exitCode != 0) return null;
    final serverOut = serverRes.stdout?.toString() ?? '';
    final serverMatch =
        RegExp(r'ProxyServer\s+REG_SZ\s+(.+)').firstMatch(serverOut);
    final value = serverMatch?.group(1)?.trim();
    if (value != null && value.isNotEmpty) {
      return value;
    }
  } catch (e) {
    debugPrint('[BodockKernelUpdateService] Windows proxy lookup skipped: $e');
  }
  return null;
}

/// Performs an HTTP GET with a standard browser `User-Agent` header and
/// retries automatically on transient network errors ([TimeoutException],
/// [SocketException], [HandshakeException], [TlsException], [http.ClientException]).
Future<Uint8List> _readHttpStreamWithTimeout(
  Stream<List<int>> stream, {
  required Duration timeout,
  int? maxBytes,
}) {
  if (timeout <= Duration.zero) {
    return Future<Uint8List>.error(
      TimeoutException('HTTP response stream timed out'),
    );
  }
  final completer = Completer<Uint8List>();
  final builder = BytesBuilder(copy: false);
  var received = 0;
  late StreamSubscription<List<int>> sub;
  Timer? timer;

  void fail(Object error, StackTrace st) {
    timer?.cancel();
    if (!completer.isCompleted) {
      completer.completeError(error, st);
    }
    unawaited(sub.cancel().catchError((Object e) {
      debugPrint('[BodockHttpGet] stream cancel error: $e');
    }));
  }

  timer = Timer(timeout, () {
    fail(
      TimeoutException('HTTP response stream timed out', timeout),
      StackTrace.current,
    );
  });

  sub = stream.listen(
    (chunk) {
      received += chunk.length;
      if (maxBytes != null && received > maxBytes) {
        fail(
          FormatException(
            '다운로드 파일 크기가 허용 한도($maxBytes바이트)를 초과했습니다.',
          ),
          StackTrace.current,
        );
        return;
      }
      builder.add(chunk);
    },
    onError: (Object error, StackTrace st) {
      fail(error, st);
    },
    onDone: () {
      timer?.cancel();
      if (!completer.isCompleted) {
        completer.complete(builder.takeBytes());
      }
    },
    cancelOnError: true,
  );

  return completer.future;
}

Future<http.Response> bodockHttpGet(
  Uri uri, {
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 15),
  int retries = 1,
  Duration retryDelay = const Duration(milliseconds: 300),
  http.Client? client,
  int? maxBytes,
}) async {
  final mergedHeaders = <String, String>{
    'User-Agent': bodockBrowserUserAgent,
    'Accept': 'application/json, */*',
    ...?headers,
  };

  final initialScheme = uri.scheme.toLowerCase();
  if (initialScheme != 'http' && initialScheme != 'https') {
    throw FormatException('허용되지 않은 요청 스킴입니다: $initialScheme');
  }
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    throw FormatException('허용되지 않은 요청 호스트/자격증명 URL입니다: $uri');
  }

  var attempt = 0;
  while (true) {
    try {
      final ownsClient = client == null;
      final activeClient = client ?? http.Client();
      final deadline = DateTime.now().add(timeout);
      try {
        var currentUri = uri;
        var currentHeaders = Map<String, String>.from(mergedHeaders);
        final seenUris = <String>{currentUri.toString()};
        late http.StreamedResponse streamed;
        const maxRedirects = 5;
        for (var hop = 0; hop <= maxRedirects; hop++) {
          final hopRemaining = deadline.difference(DateTime.now());
          if (hopRemaining <= Duration.zero) {
            throw TimeoutException('HTTP request timed out', timeout);
          }
          final request = http.Request('GET', currentUri)
            ..followRedirects = false
            ..headers.addAll(currentHeaders);
          streamed = await activeClient.send(request).timeout(hopRemaining);
          final isRedirect = streamed.statusCode == 301 ||
              streamed.statusCode == 302 ||
              streamed.statusCode == 303 ||
              streamed.statusCode == 307 ||
              streamed.statusCode == 308;
          if (!isRedirect) break;
          await streamed.stream
              .drain<void>()
              .timeout(const Duration(seconds: 2))
              .catchError((Object drainErr) {
            debugPrint('[BodockHttpGet] redirect drain error: $drainErr');
          });
          if (hop == maxRedirects) {
            throw const FormatException('리다이렉트 횟수가 허용 한도(5회)를 초과했습니다.');
          }
          final location = streamed.headers['location']?.trim() ?? '';
          if (location.isEmpty || RegExp(r'[\x00-\x1F\x7F]').hasMatch(location)) {
            throw const FormatException('리다이렉트 Location 헤더가 비어 있거나 제어 문자를 포함합니다.');
          }
          final nextUri = currentUri.resolve(location);
          final nextScheme = nextUri.scheme.toLowerCase();
          if (nextScheme != 'http' && nextScheme != 'https') {
            throw FormatException(
              '허용되지 않은 리다이렉트 스킴입니다: $nextScheme',
            );
          }
          if (nextUri.host.isEmpty || nextUri.userInfo.isNotEmpty) {
            throw FormatException(
              '허용되지 않은 리다이렉트 호스트/자격증명 URL입니다: $nextUri',
            );
          }
          if (currentUri.scheme.toLowerCase() == 'https' &&
              nextScheme != 'https') {
            throw const FormatException(
              'HTTPS에서 비암호화 HTTP로의 리다이렉트는 허용되지 않습니다.',
            );
          }
          if (!seenUris.add(nextUri.toString())) {
            throw FormatException(
              '순환 리다이렉트가 감지되었습니다: $nextUri',
            );
          }
          final sameOrigin =
              nextUri.scheme.toLowerCase() == currentUri.scheme.toLowerCase() &&
                  nextUri.host.toLowerCase() == currentUri.host.toLowerCase() &&
                  nextUri.port == currentUri.port;
          if (!sameOrigin) {
            currentHeaders = Map<String, String>.fromEntries(
              currentHeaders.entries.where((e) {
                final k = e.key.toLowerCase();
                return k != 'authorization' &&
                    k != 'cookie' &&
                    k != 'proxy-authorization' &&
                    k != 'host';
              }),
            );
          }
          currentUri = nextUri;
        }
        final declaredLength = streamed.contentLength;
        if (maxBytes != null &&
            declaredLength != null &&
            declaredLength > maxBytes) {
          await streamed.stream
              .drain<void>()
              .timeout(const Duration(seconds: 2))
              .catchError((Object drainErr) {
            debugPrint('[BodockHttpGet] oversize drain error: $drainErr');
          });
          throw FormatException(
            '다운로드 파일 크기($declaredLength바이트)가 허용 한도($maxBytes바이트)를 초과했습니다.',
          );
        }
        final bodyRemaining = deadline.difference(DateTime.now());
        if (bodyRemaining <= Duration.zero) {
          unawaited(
            streamed.stream.listen((_) {}).cancel().catchError((Object e) {
              debugPrint('[BodockHttp] expired body stream cancel error: $e');
            }),
          );
          throw TimeoutException('HTTP 요청 시간 초과', timeout);
        }
        final bytes = await _readHttpStreamWithTimeout(
          streamed.stream,
          timeout: bodyRemaining,
          maxBytes: maxBytes,
        );
        return http.Response.bytes(
          bytes,
          streamed.statusCode,
          request: streamed.request,
          headers: streamed.headers,
          isRedirect: streamed.isRedirect,
          persistentConnection: streamed.persistentConnection,
          reasonPhrase: streamed.reasonPhrase,
        );
      } finally {
        if (ownsClient) activeClient.close();
      }
    } on TimeoutException catch (e) {
      debugPrint(
        '[BodockHttpGet] attempt ${attempt + 1} timed out '
        '(${BodockErrorSanitizer.sanitize(uri)}): ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (attempt >= retries) rethrow;
    } on SocketException catch (e) {
      debugPrint(
        '[BodockHttpGet] attempt ${attempt + 1} socket error '
        '(${BodockErrorSanitizer.sanitize(uri)}): ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (attempt >= retries) rethrow;
    } on HandshakeException catch (e) {
      debugPrint(
        '[BodockHttpGet] attempt ${attempt + 1} handshake error '
        '(${BodockErrorSanitizer.sanitize(uri)}): ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (attempt >= retries) rethrow;
    } on TlsException catch (e) {
      debugPrint(
        '[BodockHttpGet] attempt ${attempt + 1} TLS error '
        '(${BodockErrorSanitizer.sanitize(uri)}): ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (attempt >= retries) rethrow;
    } on http.ClientException catch (e) {
      debugPrint(
        '[BodockHttpGet] attempt ${attempt + 1} client error '
        '(${BodockErrorSanitizer.sanitize(uri)}): ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (attempt >= retries) rethrow;
    }
    attempt++;
    await Future<void>.delayed(retryDelay);
  }
}

class _SingleDigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;

  @override
  void add(crypto.Digest data) {
    value = data;
  }

  @override
  void close() {}
}

class BodockKernelUpdateInfo {
  const BodockKernelUpdateInfo({
    required this.latestVersion,
    required this.buildNumber,
    required this.releaseNotes,
    required this.downloadUrl,
    this.publishedAt,
    this.assetName,
    this.sha256,
    this.source = 'bdo',
  });

  final String latestVersion;
  final int buildNumber;
  final String releaseNotes;
  final String downloadUrl;
  final String? publishedAt;
  final String? assetName;
  final String? sha256;
  final String source;
}

/// Boardest-style L0 Kernel Self-Update Checker & Installer.
/// Checks both `https://bdo.web.app/kernel/version.json` and
/// `https://api.github.com/repos/hiJiwho/Bodock-releases/releases/latest`
/// (with fallback to `/releases/tags/latest`), downloads the platform asset,
/// and launches the OS-specific updater.
/// Global Bodock pre-beta application & microkernel display version.
const String kBodockAppVersion = '0.9.8';

class BodockKernelUpdateService {
  static const String kBodockAppVersion = '0.9.8';
  static const String kernelVersion = '0.9.8';
  static const String currentVersion = kBodockAppVersion;
  static const int currentBuildNumber = 0;
  static const String defaultVersionUrl = BodockDomains.kernelVersionUrl;
  static const String githubLatestReleaseUrl =
      'https://api.github.com/repos/hiJiwho/Bodock-releases/releases/latest';
  static const String githubLatestTagReleaseUrl =
      'https://api.github.com/repos/hiJiwho/Bodock-releases/releases/tags/latest';
  static const String _lastPublishedAtPrefKey =
      'bodock_kernel_installed_published_at_v1';

  static const Set<String> _allowedUpdateExtensions = <String>{
    '.zip',
    '.exe',
    '.dmg',
    '.apk',
  };

  static final Set<String> _allowedUpdateInitialHosts = <String>{
    Uri.parse(BodockDomains.kernelVersionUrl).host.toLowerCase(),
    Uri.parse(BodockDomains.portalBaseUrl).host.toLowerCase(),
    'github.com',
    'api.github.com',
  };

  static final Set<String> _allowedUpdateRedirectHosts = <String>{
    ..._allowedUpdateInitialHosts,
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  /// Validates that an update download URI uses HTTPS, has no userinfo, and
  /// targets an explicitly allowed Bodock / GitHub Releases host.
  static final RegExp _sha256HexRe = RegExp(r'^[0-9a-fA-F]{64}$');

  /// Normalizes a SHA-256 digest string (optionally prefixed with `sha256:`),
  /// returning a lowercase 64-char hex string or `null` if invalid.
  static String? normalizeSha256Digest(String? raw) {
    if (raw == null) return null;
    var trimmed = raw.trim();
    if (trimmed.toLowerCase().startsWith('sha256:')) {
      trimmed = trimmed.substring('sha256:'.length).trim();
    }
    if (!_sha256HexRe.hasMatch(trimmed)) return null;
    return trimmed.toLowerCase();
  }

  static bool isValidSha256(String? raw) => normalizeSha256Digest(raw) != null;

  static bool _constantTimeHexEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Parses standard `sha256sum` output lines (`<64-hex>  <filename>`) into a
  /// filename -> lowercase SHA-256 digest map.
  static Map<String, String> parseSha256Sums(String body) {
    final result = <String, String>{};
    for (final rawLine in body.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line);
      if (match == null) continue;
      final digest = match.group(1)!.toLowerCase();
      final name = match.group(2)!.trim();
      if (name.isNotEmpty) {
        result[name] = digest;
        final base = name.split(RegExp(r'[/\\]')).last;
        result.putIfAbsent(base, () => digest);
      }
    }
    return result;
  }

  static bool isAllowedUpdateUri(Uri uri, {bool isRedirect = false}) {
    if (uri.scheme.toLowerCase() != 'https' ||
        uri.host.trim().isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    final host = uri.host.toLowerCase();
    final allowed =
        isRedirect ? _allowedUpdateRedirectHosts : _allowedUpdateInitialHosts;
    return allowed.contains(host);
  }

  static Future<BodockKernelUpdateInfo?> checkForUpdate({
    required String edition, // 'launcher'
    String versionUrl = defaultVersionUrl,
    http.Client? client,
    String? currentVersionOverride,
  }) async {
    final installedVersion = currentVersionOverride ?? currentVersion;
    final fromBdo = await _checkVersionJson(
      edition: edition,
      versionUrl: versionUrl,
      client: client,
      installedVersion: installedVersion,
    );
    if (fromBdo != null && normalizeSha256Digest(fromBdo.sha256) != null) {
      return fromBdo;
    }

    // When version.json returns null (e.g. stale version or unreachable) OR
    // lacks a valid SHA-256 digest (which downloadAndInstall refuses fail-closed),
    // also consult GitHub Releases so verified digests and newer releases are used.
    final fromGithub = await _checkGithubLatestRelease(
      edition: edition,
      client: client,
      installedVersion: installedVersion,
    );
    if (fromBdo == null) return fromGithub;
    if (fromGithub == null) return fromBdo;

    final githubHasSha = normalizeSha256Digest(fromGithub.sha256) != null;
    final bdoIsStrictlyNewer = _isNewer(
      fromBdo.latestVersion,
      fromBdo.buildNumber,
      installedVersion: fromGithub.latestVersion,
    );
    if (githubHasSha && !bdoIsStrictlyNewer) {
      return fromGithub;
    }
    if (_isNewer(
      fromGithub.latestVersion,
      fromGithub.buildNumber,
      installedVersion: fromBdo.latestVersion,
    )) {
      return fromGithub;
    }
    return fromBdo;
  }

  /// Returns [raw] as a string-keyed map when it is a JSON object, else `{}`.
  static Map<String, dynamic> _mapAt(dynamic raw) {
    if (raw is! Map) return const <String, dynamic>{};
    final out = <String, dynamic>{};
    for (final entry in raw.entries) {
      final key = entry.key?.toString() ?? '';
      if (key.isNotEmpty) out[key] = entry.value;
    }
    return out;
  }

  static int _intAt(dynamic raw, int fallback) {
    final parsed = raw is num
        ? raw.toInt()
        : int.tryParse(raw?.toString().trim() ?? '');
    return parsed ?? fallback;
  }

  static Future<BodockKernelUpdateInfo?> _checkVersionJson({
    required String edition,
    required String versionUrl,
    http.Client? client,
    String installedVersion = currentVersion,
  }) async {
    try {
      final resp = await bodockHttpGet(
        Uri.parse(versionUrl),
        timeout: const Duration(seconds: 10),
        client: client,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decodedBody = jsonDecode(resp.body);
      if (decodedBody is! Map) return null;
      final data = _mapAt(decodedBody);
      final latestVersion =
          (data['latestVersion'] ?? installedVersion).toString();
      final latestBuild = _intAt(data['buildNumber'], currentBuildNumber);

      if (!_isNewer(
        latestVersion,
        latestBuild,
        installedVersion: installedVersion,
      )) {
        return null;
      }

      final osKey = _currentOsKey();
      final downloads = _mapAt(data['downloads']);
      final editionMap = _mapAt(downloads[edition]);
      final rawUrl =
          (editionMap[osKey] ?? BodockDomains.portalBaseUrl).toString();
      final parsedUrl = Uri.tryParse(rawUrl);
      if (parsedUrl == null || !isAllowedUpdateUri(parsedUrl)) {
        return null;
      }
      final url = rawUrl;
      final sha256Root = _mapAt(data['sha256']);
      final sha256Edition = _mapAt(sha256Root[edition]);
      final resolvedSha256 = normalizeSha256Digest(
        sha256Edition[osKey]?.toString(),
      );

      return BodockKernelUpdateInfo(
        latestVersion: latestVersion,
        buildNumber: latestBuild,
        releaseNotes:
            (data['releaseNotes'] ?? '새 Bodock 커널 업데이트가 있습니다.').toString(),
        downloadUrl: url,
        publishedAt: data['publishedAt']?.toString(),
        sha256: resolvedSha256,
        source: 'bdo',
      );
    } catch (e) {
      debugPrint(
        '[BodockKernelUpdateService] _checkVersionJson failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _fetchGithubReleaseJson(
    String url, {
    http.Client? client,
  }) async {
    try {
      final resp = await bodockHttpGet(
        Uri.parse(url),
        headers: const {'Accept': 'application/vnd.github+json'},
        timeout: const Duration(seconds: 12),
        client: client,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) return _mapAt(decoded);
      return null;
    } catch (e) {
      debugPrint(
        '[BodockKernelUpdateService] _fetchGithubReleaseJson failed '
        '(${BodockErrorSanitizer.sanitize(url)}): ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
  }

  static Future<BodockKernelUpdateInfo?> _checkGithubLatestRelease({
    required String edition,
    http.Client? client,
    String installedVersion = currentVersion,
  }) async {
    try {
      final data = await _fetchGithubReleaseJson(
            githubLatestReleaseUrl,
            client: client,
          ) ??
          await _fetchGithubReleaseJson(
            githubLatestTagReleaseUrl,
            client: client,
          );
      if (data == null) return null;

      final tagName = (data['tag_name'] ?? '').toString();
      final releaseName = (data['name'] ?? tagName).toString();
      final publishedAt = (data['published_at'] ?? '').toString();
      final body = (data['body'] ?? '새 Bodock 커널 릴리즈가 있습니다.').toString();

      final extractedVersion =
          _extractSemver(tagName) ?? _extractSemver(releaseName);
      var isUpdateAvailable = false;

      if (extractedVersion != null) {
        isUpdateAvailable = _isNewer(
          extractedVersion,
          currentBuildNumber,
          installedVersion: installedVersion,
        );
      } else if (publishedAt.isNotEmpty) {
        final remoteDt = DateTime.tryParse(publishedAt);
        if (remoteDt != null) {
          final prefs = await SharedPreferences.getInstance();
          final installedIso = prefs.getString(_lastPublishedAtPrefKey);
          if (installedIso != null && installedIso.isNotEmpty) {
            final installedDt = DateTime.tryParse(installedIso);
            if (installedDt != null && remoteDt.isAfter(installedDt)) {
              isUpdateAvailable = true;
            }
          } else {
            // Compare against current kernel build baseline date when no prior install marker exists.
            final baseline = DateTime.utc(2026, 12, 6);
            if (remoteDt.isAfter(baseline)) {
              isUpdateAvailable = true;
            }
          }
        }
      }

      if (!isUpdateAvailable) return null;

      final rawAssets = data['assets'];
      final assets = <Map<String, dynamic>>[];
      if (rawAssets is List) {
        for (final item in rawAssets) {
          if (item is Map) assets.add(_mapAt(item));
        }
      }
      final selectedAsset = _pickAssetForCurrentOs(assets, edition);
      final downloadUrl = selectedAsset?['browser_download_url']?.toString();
      if (downloadUrl == null || downloadUrl.trim().isEmpty) {
        return null;
      }
      final parsedDownload = Uri.tryParse(downloadUrl);
      if (parsedDownload == null || !isAllowedUpdateUri(parsedDownload)) {
        return null;
      }
      final assetName = selectedAsset?['name']?.toString();
      var resolvedSha256 = normalizeSha256Digest(
        selectedAsset?['digest']?.toString(),
      );
      if (resolvedSha256 == null && assetName != null && assetName.isNotEmpty) {
        for (final a in assets) {
          final n = (a['name'] ?? '').toString().trim().toLowerCase();
          if (n == 'sha256sums.txt') {
            final sumsUrl = a['browser_download_url']?.toString();
            final sumsUri = sumsUrl != null ? Uri.tryParse(sumsUrl) : null;
            if (sumsUri != null && isAllowedUpdateUri(sumsUri)) {
              try {
                final sumsResp = await bodockHttpGet(
                  sumsUri,
                  timeout: const Duration(seconds: 10),
                  client: client,
                );
                if (sumsResp.statusCode >= 200 && sumsResp.statusCode < 300) {
                  final map = parseSha256Sums(sumsResp.body);
                  resolvedSha256 = normalizeSha256Digest(map[assetName]);
                }
              } catch (e) {
                debugPrint('[BodockKernelUpdateService] SHA256SUMS fetch failed: $e');
              }
            }
            break;
          }
        }
      }

      return BodockKernelUpdateInfo(
        latestVersion: extractedVersion ??
            (publishedAt.length >= 10
                ? 'latest (${publishedAt.substring(0, 10)})'
                : 'latest'),
        buildNumber: currentBuildNumber + 1,
        releaseNotes: body.trim().isNotEmpty ? body.trim() : '새 Bodock 커널 업데이트가 있습니다.',
        downloadUrl: downloadUrl,
        publishedAt: publishedAt.isNotEmpty ? publishedAt : null,
        assetName: assetName,
        sha256: resolvedSha256,
        source: 'github',
      );
    } catch (e) {
      debugPrint(
        '[BodockKernelUpdateService] _checkGithubLatestRelease failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    }
  }

  static Map<String, dynamic>? _pickAssetForCurrentOs(
    List<Map<String, dynamic>> assets,
    String edition,
  ) {
    if (assets.isEmpty) return null;
    final osKey = _currentOsKey();
    final editionLower = edition.toLowerCase();

    bool matchesOs(String nameLower) {
      switch (osKey) {
        case 'android':
          return nameLower.endsWith('.apk');
        case 'macos':
          return (nameLower.contains('mac') || nameLower.contains('darwin')) &&
              (nameLower.endsWith('.zip') || nameLower.endsWith('.dmg'));
        case 'windows':
        default:
          // Never pick a macOS or Linux package as a Windows update (a plain
          // `*linux*.zip` name has neither 'win' nor 'mac' in it).
          final isMacOrLinux = nameLower.contains('mac') ||
              nameLower.contains('darwin') ||
              nameLower.contains('linux');
          return (nameLower.contains('win') || !isMacOrLinux) &&
              (nameLower.endsWith('.zip') || nameLower.endsWith('.exe'));
      }
    }

    // Prefer exact edition + OS match first.
    for (final a in assets) {
      final name = (a['name'] ?? '').toString().toLowerCase();
      if (name.contains(editionLower) && matchesOs(name)) {
        return a;
      }
    }
    // Fallback to any OS-matching asset.
    for (final a in assets) {
      final name = (a['name'] ?? '').toString().toLowerCase();
      if (matchesOs(name)) {
        return a;
      }
    }
    return null;
  }

  /// Downloads the OS update package (`.zip` on Windows/macOS, `.apk` on Android)
  /// to the temporary directory and launches the platform updater.
  static Future<bool> downloadAndInstall(
    BodockKernelUpdateInfo info, {
    void Function(double progress)? onProgress,
    @visibleForTesting http.Client? client,
    @visibleForTesting Directory? tempDirOverride,
    @visibleForTesting bool forceAndroid = false,
  }) async {
    if (kIsWeb) return false;
    final uri = Uri.tryParse(info.downloadUrl);
    if (uri == null || !isAllowedUpdateUri(uri)) {
      debugPrint(
        '[BodockKernelUpdateService] Refusing untrusted update URL: ${info.downloadUrl}',
      );
      return false;
    }
    final expectedSha256 = normalizeSha256Digest(info.sha256);
    if (expectedSha256 == null) {
      debugPrint(
        '[BodockKernelUpdateService] Refusing update without valid SHA-256 digest.',
      );
      return false;
    }

    onProgress?.call(0.0);

    // Download to temp directory with streaming progress and 1 SocketException retry.
    File downloadedFile;
    try {
      downloadedFile = await _downloadAssetToTemp(
        info,
        uri,
        onProgress,
        client: client,
        tempDirOverride: tempDirOverride,
        enforceHostAllowlist: true,
        enforceSha256: true,
      );
    } on Object catch (e) {
      final isTransient = e is SocketException ||
          e is TimeoutException ||
          e is http.ClientException;
      if (!isTransient) {
        debugPrint('[BodockKernelUpdateService] download failed: $e');
        return false;
      }
      debugPrint(
        '[BodockKernelUpdateService] transient download error, retrying once: $e',
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      try {
        downloadedFile = await _downloadAssetToTemp(
          info,
          uri,
          onProgress,
          client: client,
          tempDirOverride: tempDirOverride,
          enforceHostAllowlist: true,
          enforceSha256: true,
        );
      } catch (retryErr) {
        debugPrint(
          '[BodockKernelUpdateService] download retry failed: $retryErr',
        );
        return false;
      }
    }

    onProgress?.call(1.0);

    final isAndroidTarget = Platform.isAndroid || forceAndroid;
    final prevForceAndroid = _debugForceAndroid;
    _debugForceAndroid = forceAndroid;
    try {
      final launched = await _launchPlatformInstaller(downloadedFile, info);
      // On Android, launching the system package installer Activity does NOT mean
      // installation completed (the user can cancel or the package install can
      // fail). Never persist `_lastPublishedAtPrefKey` on Android launch so a
      // cancelled dialog cannot permanently suppress future update checks/retries.
      if (launched && info.publishedAt != null && info.publishedAt!.isNotEmpty) {
        if (!isAndroidTarget) {
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_lastPublishedAtPrefKey, info.publishedAt!);
          } catch (e) {
            debugPrint(
              '[BodockKernelUpdateService] Failed to persist installed publishedAt: $e',
            );
          }
        }
      }

      return launched;
    } finally {
      _debugForceAndroid = prevForceAndroid;
    }
  }

  static int _tmpDownloadSeq = 0;
  static const Duration _defaultDownloadConnectTimeout = Duration(minutes: 5);
  static const Duration _defaultDownloadChunkTimeout = Duration(seconds: 30);

  @visibleForTesting
  static Future<File> downloadAssetToTempForTest(
    BodockKernelUpdateInfo info,
    Uri uri, {
    void Function(double progress)? onProgress,
    http.Client? client,
    Directory? tempDirOverride,
    Duration connectTimeout = _defaultDownloadConnectTimeout,
    Duration chunkTimeout = _defaultDownloadChunkTimeout,
    bool enforceHostAllowlist = false,
    bool enforceSha256 = false,
  }) {
    return _downloadAssetToTemp(
      info,
      uri,
      onProgress,
      client: client,
      tempDirOverride: tempDirOverride,
      connectTimeout: connectTimeout,
      chunkTimeout: chunkTimeout,
      enforceHostAllowlist: enforceHostAllowlist,
      enforceSha256: enforceSha256,
    );
  }

  static Future<File> _downloadAssetToTemp(
    BodockKernelUpdateInfo info,
    Uri uri,
    void Function(double progress)? onProgress, {
    http.Client? client,
    Directory? tempDirOverride,
    Duration connectTimeout = _defaultDownloadConnectTimeout,
    Duration chunkTimeout = _defaultDownloadChunkTimeout,
    bool enforceHostAllowlist = false,
    bool enforceSha256 = false,
  }) async {
    final expectedSha256 = normalizeSha256Digest(info.sha256);
    if (enforceSha256 && expectedSha256 == null) {
      throw StateError('Update SHA-256 digest is required');
    }
    if (info.sha256 != null &&
        info.sha256!.trim().isNotEmpty &&
        expectedSha256 == null) {
      throw const FormatException('Invalid update SHA-256 digest format');
    }
    Directory tempDir;
    if (tempDirOverride != null) {
      tempDir = tempDirOverride;
    } else {
      try {
        tempDir = await getTemporaryDirectory();
      } catch (e) {
        debugPrint(
          '[BodockKernelUpdateService] getTemporaryDirectory fallback to systemTemp: $e',
        );
        tempDir = Directory.systemTemp;
      }
    }

    final fileName = _resolveDownloadFileName(info, uri);
    final outFile = File('${tempDir.path}${Platform.pathSeparator}$fileName');
    final tmpFile = File(
      '${outFile.path}.$pid.${++_tmpDownloadSeq}.tmp',
    );

    final effectiveClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      const maxUpdateBytes = 512 * 1024 * 1024;
      var currentUri = uri;
      final seenUris = <String>{currentUri.toString()};
      http.StreamedResponse? streamed;
      for (var hop = 0; hop <= 5; hop++) {
        if (enforceHostAllowlist &&
            !isAllowedUpdateUri(currentUri, isRedirect: hop > 0)) {
          throw HttpException(
            'Refusing untrusted update redirect host: ${currentUri.host}',
            uri: currentUri,
          );
        }
        final req = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers['User-Agent'] = bodockBrowserUserAgent
          ..headers['Accept'] = 'application/octet-stream, */*'
          ..headers['Accept-Encoding'] = 'identity';
        final resp = await effectiveClient.send(req).timeout(connectTimeout);
        final isRedirect = resp.statusCode == 301 ||
            resp.statusCode == 302 ||
            resp.statusCode == 303 ||
            resp.statusCode == 307 ||
            resp.statusCode == 308;
        if (isRedirect) {
          final location = resp.headers['location'];
          await resp.stream
              .drain<void>()
              .timeout(chunkTimeout)
              .catchError((Object drainErr) {
            debugPrint('[BodockKernelUpdateService] redirect drain error: $drainErr');
          });
          if (location == null ||
              location.trim().isEmpty ||
              hop == 5 ||
              RegExp(r'[\x00-\x1F\x7F]').hasMatch(location)) {
            throw HttpException(
              'Invalid or excessive redirect during update download',
              uri: currentUri,
            );
          }
          final nextUri = currentUri.resolve(location.trim());
          final nextScheme = nextUri.scheme.toLowerCase();
          if ((nextScheme != 'https' && nextScheme != 'http') ||
              nextUri.host.isEmpty ||
              nextUri.userInfo.isNotEmpty ||
              (currentUri.scheme.toLowerCase() == 'https' && nextScheme != 'https')) {
            throw HttpException(
              'Blocked unsafe redirect target during update download',
              uri: nextUri,
            );
          }
          if (!seenUris.add(nextUri.toString())) {
            throw HttpException(
              'Redirect loop detected during update download: $nextUri',
              uri: nextUri,
            );
          }
          currentUri = nextUri;
          continue;
        }
        streamed = resp;
        break;
      }
      if (streamed == null ||
          streamed.statusCode < 200 ||
          streamed.statusCode >= 300) {
        if (streamed != null) {
          await streamed.stream
              .drain<void>()
              .timeout(const Duration(seconds: 2))
              .catchError((Object drainErr) {
            debugPrint('[BodockKernelUpdateService] non-2xx drain error: $drainErr');
          });
        }
        throw HttpException(
          'Update download failed (${streamed?.statusCode ?? 0})',
          uri: currentUri,
        );
      }

      final totalBytes = streamed.contentLength ?? 0;
      if (totalBytes > maxUpdateBytes) {
        await streamed.stream
            .drain<void>()
            .timeout(const Duration(seconds: 2))
            .catchError((Object e) {
          debugPrint('[BodockKernelUpdateService] oversize drain error: $e');
        });
        throw HttpException(
          'Update payload exceeds max allowed size ($totalBytes > $maxUpdateBytes)',
          uri: currentUri,
        );
      }
      var receivedBytes = 0;
      final digestSink = _SingleDigestSink();
      final hashInput = crypto.sha256.startChunkedConversion(digestSink);
      final sink = tmpFile.openWrite();
      var streamCompleted = false;
      try {
        await for (final chunk in streamed.stream.timeout(chunkTimeout)) {
          receivedBytes += chunk.length;
          if (receivedBytes > maxUpdateBytes) {
            throw HttpException(
              'Update payload exceeded max allowed size ($maxUpdateBytes bytes)',
              uri: currentUri,
            );
          }
          sink.add(chunk);
          hashInput.add(chunk);
          if (totalBytes > 0) {
            onProgress?.call((receivedBytes / totalBytes).clamp(0.0, 0.99));
          }
        }
        hashInput.close();
        await sink.flush();
        streamCompleted = true;
      } finally {
        if (streamCompleted) {
          await sink.close();
        } else {
          try {
            await sink.close();
          } catch (e) {
            debugPrint(
              '[BodockKernelUpdateService] Failed to close partial download sink: $e',
            );
          }
        }
      }

      if (receivedBytes == 0) {
        throw HttpException(
          'Update download returned empty body',
          uri: uri,
        );
      }

      if (expectedSha256 != null) {
        final actualSha256 = (digestSink.value?.toString() ?? '').toLowerCase();
        if (!_constantTimeHexEquals(actualSha256, expectedSha256)) {
          throw StateError(
            'Update SHA-256 mismatch (expected $expectedSha256, actual $actualSha256)',
          );
        }
      }

      try {
        await tmpFile.rename(outFile.path);
      } on FileSystemException {
        if (FileSystemEntity.isLinkSync(outFile.path)) {
          throw const FileSystemException('Refusing to overwrite symlink target');
        }
        await tmpFile.copy(outFile.path);
      }
      return outFile;
    } finally {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (e) {
        debugPrint(
          '[BodockKernelUpdateService] Failed to remove temp download ${tmpFile.path}: $e',
        );
      }
      if (ownsClient) {
        effectiveClient.close();
      }
    }
  }

  static String _sanitizeDownloadFileName(String raw) {
    final segments = raw
        .trim()
        .split(RegExp(r'[/\\]+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final base = segments.isEmpty ? '' : segments.last;
    final cleaned = base
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'[. ]+$'), '')
        .trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return '';
    }
    return cleaned;
  }

  static String _resolveDownloadFileName(BodockKernelUpdateInfo info, Uri uri) {
    bool hasAllowedExt(String name) {
      final lower = name.toLowerCase();
      return _allowedUpdateExtensions.any(lower.endsWith);
    }

    if (info.assetName != null && info.assetName!.trim().isNotEmpty) {
      final safe = _sanitizeDownloadFileName(info.assetName!);
      if (safe.isNotEmpty && hasAllowedExt(safe)) return safe;
    }
    if (uri.pathSegments.isNotEmpty && uri.pathSegments.last.contains('.')) {
      final safe = _sanitizeDownloadFileName(uri.pathSegments.last);
      if (safe.isNotEmpty && hasAllowedExt(safe)) return safe;
    }
    if (Platform.isAndroid) return 'bodock_update.apk';
    return 'bodock_update.zip';
  }

  static const MethodChannel _androidBridgeChannel =
      MethodChannel('com.launcher3.flutter/bridge');

  static bool _debugForceAndroid = false;

  @visibleForTesting
  static Future<bool> Function(
    File downloadedFile,
    BodockKernelUpdateInfo info,
  )? androidInstallerOverride;

  @visibleForTesting
  static Future<bool> launchPlatformInstallerForTest(
    File downloadedFile,
    BodockKernelUpdateInfo info, {
    bool forceAndroid = false,
  }) {
    return _launchPlatformInstaller(
      downloadedFile,
      info,
      forceAndroid: forceAndroid,
    );
  }

  static Future<bool> _launchPlatformInstaller(
    File downloadedFile,
    BodockKernelUpdateInfo info, {
    bool forceAndroid = false,
  }) async {
    try {
      if (Platform.isWindows) {
        final exePath = Platform.resolvedExecutable;
        final appDir = File(exePath).parent.path;
        final tempDir = downloadedFile.parent.path;
        final scriptFile = File('$tempDir\\bodock_self_update_$pid.ps1');
        final lowerPath = downloadedFile.path.toLowerCase();

        if (lowerPath.endsWith('.zip')) {
          final expectedSha = normalizeSha256Digest(info.sha256);
          if (expectedSha == null) return false;
          final zipB64 = base64Encode(utf8.encode(downloadedFile.path));
          final appDirB64 = base64Encode(utf8.encode(appDir));
          final exeB64 = base64Encode(utf8.encode(exePath));
          final script = '''
Start-Sleep -Seconds 2
try {
  Stop-Process -Id $pid -Force -ErrorAction SilentlyContinue
} catch {
  Write-Verbose ("Stop-Process skipped: " + \$_.Exception.Message)
}
Start-Sleep -Milliseconds 600
Add-Type -AssemblyName System.IO.Compression.FileSystem
\$zipPath = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('$zipB64'))
\$destRoot = [System.IO.Path]::GetFullPath([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('$appDirB64'))).TrimEnd('\') + '\'
\$exePath = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('$exeB64'))
\$expectedSha256 = '$expectedSha'
\$actualSha256 = (Get-FileHash -LiteralPath \$zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
if (\$actualSha256 -ne \$expectedSha256) {
  throw "Update archive SHA-256 verification failed before extraction"
}
\$maxEntries = 4096
\$maxTotalBytes = 536870912
\$entryCount = 0
\$totalBytes = [int64]0
\$archive = [System.IO.Compression.ZipFile]::OpenRead(\$zipPath)
try {
  foreach (\$entry in \$archive.Entries) {
    \$entryCount++
    if (\$entryCount -gt \$maxEntries) {
      throw "ZIP entry count exceeds limit"
    }
    \$rel = \$entry.FullName.Replace('/', '\').TrimStart('\')
    if ([string]::IsNullOrWhiteSpace(\$rel) -or \$rel -eq '.') { continue }
    if (\$rel.Contains(':')) {
      throw "Unsafe ZIP entry ADS/drive path: " + \$entry.FullName
    }
    \$totalBytes += [int64]\$entry.Length
    if (\$totalBytes -gt \$maxTotalBytes) {
      throw "ZIP uncompressed size exceeds limit"
    }
    \$target = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine(\$destRoot, \$rel))
    if (-not \$target.StartsWith(\$destRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
      throw "Unsafe ZIP entry path: " + \$entry.FullName
    }
    if (\$entry.FullName.EndsWith('/') -or \$entry.FullName.EndsWith('\')) {
      New-Item -ItemType Directory -Path \$target -Force | Out-Null
    } else {
      \$parent = [System.IO.Path]::GetDirectoryName(\$target)
      if (\$parent) { New-Item -ItemType Directory -Path \$parent -Force | Out-Null }
      [System.IO.Compression.ZipFileExtensions]::ExtractToFile(\$entry, \$target, \$true)
    }
  }
} finally {
  \$archive.Dispose()
}
Start-Process -FilePath \$exePath
''';
          await scriptFile.writeAsString(script, flush: true);
          await Process.start(
            'powershell',
            [
              '-NoProfile',
              '-ExecutionPolicy',
              'Bypass',
              '-WindowStyle',
              'Hidden',
              '-File',
              scriptFile.path,
            ],
            mode: ProcessStartMode.detached,
          );
          return true;
        }

        // Direct installer (.exe / other)
        await Process.start(
          downloadedFile.path,
          const [],
          mode: ProcessStartMode.detached,
        );
        return true;
      }

      if (Platform.isMacOS) {
        await Process.start(
          'open',
          [downloadedFile.path],
          mode: ProcessStartMode.detached,
        );
        return true;
      }

      if (Platform.isAndroid || forceAndroid || _debugForceAndroid) {
        if (androidInstallerOverride != null) {
          return await androidInstallerOverride!(downloadedFile, info);
        }
        try {
          final launched = await _androidBridgeChannel.invokeMethod<bool>(
            'installApk',
            <String, dynamic>{'filePath': downloadedFile.path},
          );
          if (launched == true) {
            return true;
          }
          debugPrint(
            '[BodockKernelUpdateService] Android native APK installer declined or returned false.',
          );
          return false;
        } catch (e) {
          debugPrint(
            '[BodockKernelUpdateService] Android native APK installer failed: $e',
          );
          return false;
        }
      }

      await Process.start(
        'xdg-open',
        [downloadedFile.path],
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (e) {
      debugPrint(
        '[BodockKernelUpdateService] Failed to launch platform installer: $e',
      );
      return false;
    }
  }

  static String? _extractSemver(String raw) {
    final m = RegExp(r'v?(\d+\.\d+\.\d+(?:\.\d+)?)').firstMatch(raw);
    return m?.group(1);
  }

  static bool _isNewer(
    String remoteVersion,
    int remoteBuild, {
    String installedVersion = currentVersion,
  }) {
    final curParts =
        installedVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final remParts =
        remoteVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final maxLen =
        curParts.length > remParts.length ? curParts.length : remParts.length;
    for (var i = 0; i < maxLen; i++) {
      final c = i < curParts.length ? curParts[i] : 0;
      final r = i < remParts.length ? remParts[i] : 0;
      if (r > c) return true;
      if (r < c) return false;
    }
    return remoteBuild > currentBuildNumber;
  }

  static String _currentOsKey() {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    return 'windows';
  }
}
