import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart' show BodockErrorSanitizer;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fetches and locally caches the GitHub-hosted default Bo-dock wallpaper so
/// every launcher instance automatically picks up `default.jpg` / `default.png`
/// / `default.webp` from `hiJiwho/Bodock-releases/wallpapers/` without
/// blocking boot or failing offline.
class RemoteWallpaperService {
  RemoteWallpaperService._();

  static final RemoteWallpaperService instance = RemoteWallpaperService._();

  static const String kManifestUrl =
      'https://raw.githubusercontent.com/hiJiwho/Bodock-releases/main/wallpapers/manifest.json';

  static const List<String> kDirectFallbackUrls = <String>[
    'https://raw.githubusercontent.com/hiJiwho/Bodock-releases/main/wallpapers/default.jpg',
    'https://raw.githubusercontent.com/hiJiwho/Bodock-releases/main/wallpapers/default.png',
    'https://raw.githubusercontent.com/hiJiwho/Bodock-releases/main/wallpapers/default.webp',
  ];

  static const String _cacheFilePrefix = 'bodock_github_default_wallpaper';
  static const List<String> _supportedExtensions = <String>[
    'jpg',
    'jpeg',
    'png',
    'webp',
  ];
  static const int _minValidImageBytes = 1025;
  static const int _maxWallpaperBytes = 20 * 1024 * 1024;
  static const Set<String> _allowedWallpaperHosts = <String>{
    'raw.githubusercontent.com',
  };

  @visibleForTesting
  static bool isAllowedWallpaperUri(Uri uri) {
    return uri.isScheme('https') &&
        (!uri.hasPort || uri.port == 443) &&
        uri.userInfo.isEmpty &&
        _allowedWallpaperHosts.contains(uri.host.toLowerCase());
  }

  static const String _prefCachedPath =
      'bodock_github_default_wallpaper_path_v1';
  static const String _prefCachedUrl = 'bodock_github_default_wallpaper_url_v1';
  static const String _prefCachedEtag =
      'bodock_github_default_wallpaper_etag_v1';
  static const String _prefCachedLastModified =
      'bodock_github_default_wallpaper_last_modified_v1';

  Future<String?>? _inFlightSync;
  int _tmpSeq = 0;

  /// Returns an existing locally cached GitHub default wallpaper file path if
  /// available and non-corrupt, enabling instant boot without network I/O.
  Future<String?> getCachedDefaultWallpaperPath() async {
    if (kIsWeb) return null;

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPath = prefs.getString(_prefCachedPath)?.trim();
      if (savedPath != null && savedPath.isNotEmpty) {
        final cacheDir = await _resolveCacheDirectory(create: false);
        if (cacheDir != null && await cacheDir.exists()) {
          final savedFile = File(savedPath);
          if (!FileSystemEntity.isLinkSync(savedFile.path) &&
              await savedFile.exists()) {
            final canonicalRoot =
                cacheDir.resolveSymbolicLinksSync().replaceAll('\\', '/');
            final prefix =
                canonicalRoot.endsWith('/') ? canonicalRoot : '$canonicalRoot/';
            final canonicalSaved =
                savedFile.resolveSymbolicLinksSync().replaceAll('\\', '/');
            if (canonicalSaved.startsWith(prefix) &&
                await _isValidCachedFile(savedFile)) {
              return canonicalSaved;
            }
          }
        }
      }
    } catch (e) {
      // Fall back to direct cache directory scan.
      debugPrint(
        '[RemoteWallpaperService] cached path check failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }

    try {
      final dir = await _resolveCacheDirectory(create: false);
      if (dir == null || !await dir.exists()) return null;

      for (final ext in _supportedExtensions) {
        final candidate = File(
          '${dir.path}${Platform.pathSeparator}$_cacheFilePrefix.$ext',
        );
        if (!FileSystemEntity.isLinkSync(candidate.path) && await _isValidCachedFile(candidate)) {
          return candidate.path;
        }
      }
    } catch (e) {
      // Never crash on filesystem errors.
      debugPrint(
        '[RemoteWallpaperService] cache directory scan failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }

    return null;
  }

  /// Syncs the default wallpaper from GitHub (`manifest.json` -> direct
  /// fallback URLs), caching it atomically on disk and using HTTP conditional
  /// headers (`If-None-Match` / `If-Modified-Since`) to skip redundant
  /// downloads on repeat boots.
  ///
  /// Gracefully returns the existing cached path or `null` when offline or when
  /// no remote wallpaper has been uploaded yet (HTTP 404).
  Future<String?> syncDefaultWallpaper({
    Duration timeout = const Duration(seconds: 6),
  }) {
    if (kIsWeb) return Future<String?>.value(null);
    return _inFlightSync ??= _syncDefaultWallpaperInternal(
      timeout: timeout,
    ).whenComplete(() {
      _inFlightSync = null;
    });
  }

  Future<String?> _syncDefaultWallpaperInternal({
    required Duration timeout,
  }) async {
    final existingCachedPath = await getCachedDefaultWallpaperPath();
    final client = HttpClient()..connectionTimeout = timeout;

    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedUrl = prefs.getString(_prefCachedUrl)?.trim();
      final cachedEtag = prefs.getString(_prefCachedEtag)?.trim();
      final cachedLastModified =
          prefs.getString(_prefCachedLastModified)?.trim();

      final candidateUrls = await _resolveCandidateUrls(
        client: client,
        timeout: timeout,
      );

      for (final url in candidateUrls) {
        final uri = Uri.tryParse(url);
        if (uri == null || !isAllowedWallpaperUri(uri)) {
          continue;
        }

        try {
          var currentUri = uri;
          final seenUris = <String>{currentUri.toString()};
          HttpClientResponse? response;
          for (var hop = 0; hop <= 5; hop++) {
            if (!isAllowedWallpaperUri(currentUri)) {
              response = null;
              break;
            }
            final request = await client.getUrl(currentUri).timeout(timeout);
            request.followRedirects = false;
            request.headers.set(HttpHeaders.acceptHeader, 'image/*,*/*;q=0.8');
            request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');

            if (hop == 0 && existingCachedPath != null && cachedUrl == url) {
              if (cachedEtag != null && cachedEtag.isNotEmpty) {
                request.headers.set(HttpHeaders.ifNoneMatchHeader, cachedEtag);
              }
              if (cachedLastModified != null && cachedLastModified.isNotEmpty) {
                request.headers.set(
                  HttpHeaders.ifModifiedSinceHeader,
                  cachedLastModified,
                );
              }
            }

            final resp = await request.close().timeout(timeout);
            if (resp.statusCode >= 300 && resp.statusCode < 400) {
              final loc = resp.headers.value(HttpHeaders.locationHeader);
              await resp.drain<void>().timeout(timeout);
              if (loc == null || loc.trim().isEmpty || hop == 5) {
                response = null;
                break;
              }
              final nextUri = currentUri.resolve(loc.trim());
              if (!seenUris.add(nextUri.toString())) {
                debugPrint('[RemoteWallpaperService] redirect cycle detected: $nextUri');
                response = null;
                break;
              }
              currentUri = nextUri;
              continue;
            }
            response = resp;
            break;
          }
          if (response == null) continue;

          if (response.statusCode == HttpStatus.notModified &&
              existingCachedPath != null) {
            await response.drain<void>().timeout(timeout);
            return existingCachedPath;
          }

          if (response.statusCode != HttpStatus.ok) {
            await response.drain<void>().timeout(timeout);
            continue;
          }

          if (response.contentLength > _maxWallpaperBytes) {
            await response.drain<void>().timeout(timeout);
            continue;
          }
          final bytes = await _readBoundedResponseBytes(
            response,
            maxBytes: _maxWallpaperBytes,
            timeout: timeout,
          );
          if (bytes == null ||
              bytes.length < _minValidImageBytes ||
              bytes.length > _maxWallpaperBytes) {
            continue;
          }

          final ext = _inferExtension(
            url: url,
            contentType: response.headers.contentType?.mimeType,
          );
          final savedPath = await _writeAtomically(
            bytes: bytes,
            extension: ext,
          );
          if (savedPath == null) {
            return existingCachedPath;
          }

          final etag = response.headers.value(HttpHeaders.etagHeader)?.trim();
          final lastModified =
              response.headers.value(HttpHeaders.lastModifiedHeader)?.trim();

          await prefs.setString(_prefCachedPath, savedPath);
          await prefs.setString(_prefCachedUrl, url);
          if (etag != null && etag.isNotEmpty) {
            await prefs.setString(_prefCachedEtag, etag);
          } else {
            await prefs.remove(_prefCachedEtag);
          }
          if (lastModified != null && lastModified.isNotEmpty) {
            await prefs.setString(_prefCachedLastModified, lastModified);
          } else {
            await prefs.remove(_prefCachedLastModified);
          }

          await _evictImageCache(savedPath);
          return savedPath;
        } catch (e) {
          debugPrint('[RemoteWallpaperService] candidate fetch failed ($url): $e');
        }
      }

      return existingCachedPath;
    } catch (e) {
      debugPrint('[RemoteWallpaperService] syncDefaultWallpaper failed: $e');
      return existingCachedPath;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<String>> _resolveCandidateUrls({
    required HttpClient client,
    required Duration timeout,
  }) async {
    final ordered = <String>[];
    final seen = <String>{};

    void addUrl(String? raw, Uri baseUri) {
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) return;
      final resolved = baseUri.resolve(trimmed).toString();
      if (seen.add(resolved)) {
        ordered.add(resolved);
      }
    }

    final manifestUri = Uri.parse(kManifestUrl);
    try {
      final request = await client.getUrl(manifestUri).timeout(timeout);
      request.followRedirects = false;
      request.maxRedirects = 0;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      if (response.statusCode == HttpStatus.ok) {
        final rawBytes = await _readBoundedResponseBytes(
          response,
          maxBytes: 64 * 1024,
          timeout: timeout,
        );
        if (rawBytes == null) {
          throw const FormatException('Manifest response exceeds 64 KiB limit');
        }
        final body = utf8.decode(rawBytes, allowMalformed: true);
        final decoded = jsonDecode(body);
        if (decoded is Map) {
          final defaultWallpaper = decoded['defaultWallpaper'];
          if (defaultWallpaper is String) {
            addUrl(defaultWallpaper, manifestUri);
          }
          final fallbackUrls = decoded['fallbackUrls'];
          if (fallbackUrls is List) {
            for (final item in fallbackUrls) {
              if (item is String) {
                addUrl(item, manifestUri);
              }
            }
          }
        }
      } else {
        await response.drain<void>().timeout(timeout);
      }
    } catch (e) {
      // Manifest fetch failed or 404ed; fall back to direct URLs below.
      debugPrint(
        '[RemoteWallpaperService] manifest fetch skipped: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }

    for (final fallback in kDirectFallbackUrls) {
      addUrl(fallback, manifestUri);
    }
    return ordered;
  }

  @visibleForTesting
  Future<String?> writeAtomicallyForTest({
    required Uint8List bytes,
    required String extension,
    required Directory cacheDirOverride,
  }) {
    return _writeAtomically(
      bytes: bytes,
      extension: extension,
      cacheDirOverride: cacheDirOverride,
    );
  }

  Future<String?> _writeAtomically({
    required Uint8List bytes,
    required String extension,
    Directory? cacheDirOverride,
  }) async {
    final dir = cacheDirOverride ?? await _resolveCacheDirectory(create: true);
    if (dir == null) return null;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final sep = Platform.pathSeparator;
    final targetPath = '${dir.path}$sep$_cacheFilePrefix.$extension';
    final tempPath =
        '${dir.path}$sep$_cacheFilePrefix.$extension.$pid.${++_tmpSeq}.tmp';
    final tempFile = File(tempPath);

    try {
      await tempFile.writeAsBytes(bytes, flush: true);

      if (FileSystemEntity.isLinkSync(targetPath)) {
        throw const FileSystemException('Refusing to overwrite symlink target');
      }
      try {
        await tempFile.rename(targetPath);
      } on FileSystemException {
        // Windows rename can fail if target exists or is briefly locked;
        // overwrite via copy without deleting the existing valid wallpaper first.
        if (FileSystemEntity.isLinkSync(targetPath)) {
          throw const FileSystemException('Refusing to overwrite symlink target');
        }
        await tempFile.copy(targetPath);
      }

      // Clean up stale cached files with other extensions.
      for (final otherExt in _supportedExtensions) {
        if (otherExt == extension) continue;
        final stale = File('${dir.path}$sep$_cacheFilePrefix.$otherExt');
        if (!FileSystemEntity.isLinkSync(stale.path) && await stale.exists()) {
          try {
            await stale.delete();
          } catch (e) {
        debugPrint('[RemoteWallpaperService] cleanup error: $e');
      }
        }
      }

      return targetPath;
    } catch (e) {
      debugPrint(
        '[RemoteWallpaperService] atomic wallpaper write failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return null;
    } finally {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (e) {
        debugPrint('[RemoteWallpaperService] cleanup error: $e');
      }
    }
  }

  Future<Directory?> _resolveCacheDirectory({required bool create}) async {
    final candidates = <Directory>[];
    final sep = Platform.pathSeparator;

    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA']?.trim();
      if (localAppData != null && localAppData.isNotEmpty) {
        candidates.add(Directory('$localAppData${sep}Bodock${sep}wallpapers'));
      }
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME']?.trim();
      if (home != null && home.isNotEmpty) {
        candidates.add(
          Directory(
            '$home${sep}Library${sep}Application Support${sep}Bodock${sep}wallpapers',
          ),
        );
      }
    } else if (Platform.isLinux) {
      final xdgCache = Platform.environment['XDG_CACHE_HOME']?.trim();
      final home = Platform.environment['HOME']?.trim();
      if (xdgCache != null && xdgCache.isNotEmpty) {
        candidates.add(Directory('$xdgCache${sep}bodock${sep}wallpapers'));
      } else if (home != null && home.isNotEmpty) {
        candidates.add(
          Directory('$home$sep.cache${sep}bodock${sep}wallpapers'),
        );
      }
    }

    candidates.add(
      Directory('${Directory.systemTemp.path}${sep}bodock_wallpapers'),
    );

    for (final dir in candidates) {
      try {
        if (await dir.exists()) {
          return dir;
        }
        if (create) {
          await dir.create(recursive: true);
          return dir;
        }
      } catch (e) {
        // Try next fallback directory.
        debugPrint(
          '[RemoteWallpaperService] cache dir candidate unusable (${dir.path}): ${BodockErrorSanitizer.sanitize(e)}',
        );
      }
    }
    return null;
  }

  Future<bool> _isValidCachedFile(File file) async {
    try {
      if (!await file.exists()) return false;
      final length = await file.length();
      return length >= _minValidImageBytes;
    } catch (e) {
      debugPrint(
        '[RemoteWallpaperService] cached file validation failed (${file.path}): ${BodockErrorSanitizer.sanitize(e)}',
      );
      return false;
    }
  }

  String _inferExtension({required String url, String? contentType}) {
    final mime = contentType?.toLowerCase() ?? '';
    if (mime.contains('png')) return 'png';
    if (mime.contains('webp')) return 'webp';
    if (mime.contains('jpeg') || mime.contains('jpg')) return 'jpg';

    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    if (path.endsWith('.png')) return 'png';
    if (path.endsWith('.webp')) return 'webp';
    if (path.endsWith('.jpeg')) return 'jpeg';
    return 'jpg';
  }

  Future<void> _evictImageCache(String path) async {
    try {
      await FileImage(File(path)).evict();
    } catch (e) {
      // Ignore if image cache / PaintingBinding is unavailable.
      debugPrint(
        '[RemoteWallpaperService] image cache evict skipped: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  static Future<Uint8List?> _readBoundedResponseBytes(
    HttpClientResponse response, {
    required int maxBytes,
    required Duration timeout,
  }) {
    final completer = Completer<Uint8List?>();
    final builder = BytesBuilder(copy: false);
    var total = 0;
    StreamSubscription<List<int>>? sub;
    Timer? timer;

    void finish(Uint8List? value) {
      if (completer.isCompleted) return;
      timer?.cancel();
      timer = null;
      final activeSub = sub;
      sub = null;
      if (activeSub != null) {
        unawaited(activeSub.cancel().catchError((_) {}));
      }
      completer.complete(value);
    }

    timer = Timer(timeout, () => finish(null));
    sub = response.listen(
      (chunk) {
        total += chunk.length;
        if (total > maxBytes) {
          finish(null);
          return;
        }
        builder.add(chunk);
      },
      onError: (_) => finish(null),
      onDone: () {
        if (completer.isCompleted) return;
        timer?.cancel();
        completer.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );
    return completer.future;
  }
}
