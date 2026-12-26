import 'dart:async';
import '../services/bodock_error_sanitizer.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import 'bodock_tbp_package_stub.dart'
    show BodockTbpDownloadResult, BodockTbpDownloadStatus, BodockTbpPackageInfo;

export 'bodock_tbp_package_stub.dart'
    show BodockTbpDownloadResult, BodockTbpDownloadStatus, BodockTbpPackageInfo;

/// Upper bounds for `.bsttbp` / `.tbp` ZIP archives to prevent OOM and disk
/// exhaustion from crafted ZIP bombs.
const int kBodockTbpMaxArchiveBytes = 128 * 1024 * 1024; // 128 MB
const int kBodockTbpMaxEntryCount = 4096;
const int kBodockTbpMaxSingleEntryBytes = 64 * 1024 * 1024; // 64 MB
const int kBodockTbpMaxTotalUncompressedBytes = 256 * 1024 * 1024; // 256 MB

const List<String> _kPackageMetaNames = <String>[
  'meta.bstsave',
  'manifest.json',
  'info.json',
];

const Set<String> _kSupportedDownloadExts = <String>{
  '.pdf',
  '.ppt',
  '.pptx',
  '.hwp',
  '.mp4',
  '.avi',
  '.png',
  '.jpg',
  '.jpeg',
};

String _joinPath(String a, String b) {
  final sep = Platform.pathSeparator;
  final cleanA = a.endsWith('/') || a.endsWith('\\')
      ? a.substring(0, a.length - 1)
      : a;
  final cleanB = b.startsWith('/') || b.startsWith('\\') ? b.substring(1) : b;
  return '$cleanA$sep$cleanB';
}

String _dirname(String filePath) {
  final normalized = filePath.replaceAll('\\', '/');
  final idx = normalized.lastIndexOf('/');
  if (idx <= 0) return '.';
  return filePath.substring(0, idx);
}

String _basename(String filePath) {
  final normalized = filePath.replaceAll('\\', '/');
  final idx = normalized.lastIndexOf('/');
  if (idx < 0) return filePath;
  return normalized.substring(idx + 1);
}

String _extensionLower(String fileName) {
  final base = _basename(fileName);
  final dot = base.lastIndexOf('.');
  if (dot < 0 || dot == base.length - 1) return '';
  return base.substring(dot).toLowerCase();
}

final RegExp _tbpWindowsReservedNameRe = RegExp(
  r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
  caseSensitive: false,
);

String _sanitizeSegment(String raw, {String fallback = 'default'}) {
  final cleaned = _basename(raw.trim())
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return fallback;
  }
  if (_tbpWindowsReservedNameRe.hasMatch(cleaned)) {
    return '_$cleaned';
  }
  return cleaned;
}

String _stableDigest(String input) {
  var hash = 0x811c9dc5;
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

String _extractWebUrl(Map<String, dynamic> json) {
  for (final key in const <String>['webUrl', 'targetUrl', 'url', 'embedUrl']) {
    final value = json[key]?.toString().trim() ?? '';
    if (value.isEmpty) continue;
    final uri = Uri.tryParse(value);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return value;
    }
  }
  return '';
}

Future<Map<String, dynamic>?> _readMetaJsonFromDir(Directory dir) async {
  for (final name in _kPackageMetaNames) {
    final file = File(_joinPath(dir.path, name));
    if (file.existsSync()) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (err) {
        debugPrint('[BodockTbpPackage] suppressed error: $err');
      }
    }
  }
  return null;
}

bool _hasZipMagic(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4B &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

bool _isPathInside(String rootPath, String candidatePath) {
  final root = Directory(rootPath).absolute.path.replaceAll('\\', '/');
  final cand = File(candidatePath).absolute.path.replaceAll('\\', '/');
  final prefix = root.endsWith('/') ? root : '$root/';
  return cand.startsWith(prefix);
}

/// Inspects ZIP End-of-Central-Directory (EOCD) and Central Directory headers
/// before calling [ZipDecoder.decodeBytes] so crafted ZIP bombs declaring huge
/// uncompressed sizes or excessive entry counts are rejected without inflating.
bool preflightTbpZipCentralDirectory(
  Uint8List bytes, {
  int maxEntryCount = kBodockTbpMaxEntryCount,
  int maxSingleEntryBytes = kBodockTbpMaxSingleEntryBytes,
  int maxTotalUncompressedBytes = kBodockTbpMaxTotalUncompressedBytes,
}) {
  if (bytes.length < 22) return false;
  final data = ByteData.sublistView(bytes);
  final minSearch = bytes.length > (65535 + 22) ? bytes.length - (65535 + 22) : 0;
  var eocdOffset = -1;
  for (var i = bytes.length - 22; i >= minSearch; i--) {
    if (bytes[i] == 0x50 &&
        bytes[i + 1] == 0x4B &&
        bytes[i + 2] == 0x05 &&
        bytes[i + 3] == 0x06) {
      final commentLen = data.getUint16(i + 20, Endian.little);
      if (i + 22 + commentLen == bytes.length) {
        eocdOffset = i;
        break;
      }
    }
  }
  if (eocdOffset < 0) return false;

  final totalEntries = data.getUint16(eocdOffset + 10, Endian.little);
  final cdSize = data.getUint32(eocdOffset + 12, Endian.little);
  final cdOffset = data.getUint32(eocdOffset + 16, Endian.little);
  if (totalEntries == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
    // Reject ZIP64 archives exceeding 32-bit bounds for TBP packages.
    return false;
  }
  if (totalEntries > maxEntryCount) return false;
  if (cdOffset + cdSize > eocdOffset) return false;

  var pos = cdOffset;
  final cdEnd = cdOffset + cdSize;
  var totalUncompressed = 0;
  var parsedEntries = 0;
  while (pos + 46 <= cdEnd) {
    if (bytes[pos] != 0x50 ||
        bytes[pos + 1] != 0x4B ||
        bytes[pos + 2] != 0x01 ||
        bytes[pos + 3] != 0x02) {
      return false;
    }
    final uncompressedSize = data.getUint32(pos + 24, Endian.little);
    final nameLen = data.getUint16(pos + 28, Endian.little);
    final extraLen = data.getUint16(pos + 30, Endian.little);
    final commentLen = data.getUint16(pos + 32, Endian.little);
    final extAttr = data.getUint32(pos + 38, Endian.little);
    if (((extAttr >> 16) & 0xF000) == 0xA000) {
      return false;
    }
    if (uncompressedSize == 0xFFFFFFFF || uncompressedSize > maxSingleEntryBytes) {
      return false;
    }
    totalUncompressed += uncompressedSize;
    if (totalUncompressed > maxTotalUncompressedBytes) {
      return false;
    }
    if (pos + 46 + nameLen + extraLen + commentLen > cdEnd) {
      return false;
    }
    parsedEntries++;
    if (parsedEntries > maxEntryCount) {
      return false;
    }
    pos += 46 + nameLen + extraLen + commentLen;
  }
  return parsedEntries == totalEntries;
}

/// Resolves a local `.tbp` folder, `.bsttbp`/`.tbp` ZIP archive, or legacy JSON
/// descriptor into a [BodockTbpPackageInfo] using `meta.bstsave` /
/// `manifest.json` / `info.json` (`webUrl`).
final Map<String, Future<BodockTbpPackageInfo?>> _inFlightTbpResolutions =
    <String, Future<BodockTbpPackageInfo?>>{};

Future<BodockTbpPackageInfo?> resolveTbpPackageInfoImpl(
  String pathOrDescriptor, {
  int maxArchiveBytes = kBodockTbpMaxArchiveBytes,
  int maxEntryCount = kBodockTbpMaxEntryCount,
  int maxSingleEntryBytes = kBodockTbpMaxSingleEntryBytes,
  int maxTotalUncompressedBytes = kBodockTbpMaxTotalUncompressedBytes,
}) async {
  final raw = pathOrDescriptor.trim();
  if (raw.isEmpty) return null;

  try {
    // 1. Directory-based TBP package
    final dir = Directory(raw);
    if (dir.existsSync()) {
      final meta = await _readMetaJsonFromDir(dir);
      if (meta == null) return null;
      final webUrl = _extractWebUrl(meta);
      if (webUrl.isEmpty) return null;
      final title = meta['title']?.toString().trim();
      return BodockTbpPackageInfo(
        webUrl: webUrl,
        folderPath: dir.path,
        title: (title != null && title.isNotEmpty) ? title : null,
        metadata: meta,
      );
    }

    // 2. File-based TBP package (ZIP or legacy JSON)
    final file = File(raw);
    if (!file.existsSync()) return null;

    final cacheKey = file.absolute.path;
    final inFlight = _inFlightTbpResolutions[cacheKey];
    if (inFlight != null) {
      return await inFlight;
    }
    final work = () async {
      final stat = file.statSync();
      if (stat.size <= 0 || stat.size > maxArchiveBytes) {
        return null;
      }
      final stampValue = '${stat.modified.millisecondsSinceEpoch}:${stat.size}';
      final extractDir = Directory(
        _joinPath(
          Directory.systemTemp.path,
          'bodock_tbp_${_stableDigest(cacheKey)}',
        ),
      );
      final stampFile = File(_joinPath(extractDir.path, '.extract_stamp'));

      Future<BodockTbpPackageInfo?> tryReadCached() async {
        if (!extractDir.existsSync() || !stampFile.existsSync()) return null;
        try {
          if (stampFile.readAsStringSync().trim() != stampValue) return null;
          final cachedMeta = await _readMetaJsonFromDir(extractDir);
          final cachedUrl =
              cachedMeta != null ? _extractWebUrl(cachedMeta) : '';
          if (cachedMeta != null && cachedUrl.isNotEmpty) {
            final cachedTitle = cachedMeta['title']?.toString().trim();
            return BodockTbpPackageInfo(
              webUrl: cachedUrl,
              folderPath: extractDir.path,
              title: (cachedTitle != null && cachedTitle.isNotEmpty)
                  ? cachedTitle
                  : null,
              metadata: cachedMeta,
            );
          }
        } catch (err) {
          debugPrint('[BodockTbpPackage] suppressed error: $err');
        }
        return null;
      }

      if (raw.toLowerCase().endsWith('.bsttbp') ||
          raw.toLowerCase().endsWith('.tbp')) {
        final hit = await tryReadCached();
        if (hit != null) return hit;
      }

      final bytes = file.readAsBytesSync();
      final isZip =
          raw.toLowerCase().endsWith('.bsttbp') || _hasZipMagic(bytes);
      if (isZip) {
        final hit = await tryReadCached();
        if (hit != null) return hit;
        if (!preflightTbpZipCentralDirectory(
          bytes,
          maxEntryCount: maxEntryCount,
          maxSingleEntryBytes: maxSingleEntryBytes,
          maxTotalUncompressedBytes: maxTotalUncompressedBytes,
        )) {
          return null;
        }
        final archive = ZipDecoder().decodeBytes(bytes);
        if (archive.length > maxEntryCount) {
          return null;
        }
        if (!extractDir.existsSync()) {
          extractDir.createSync(recursive: true);
        }
        if (stampFile.existsSync()) {
          try {
            stampFile.deleteSync();
          } catch (err) {
            debugPrint('[BodockTbpPackage] suppressed error: $err');
          }
        }

        var extractedTotal = 0;
        for (final entry in archive) {
          if (!entry.isFile) continue;
          final rawName = entry.name;
          if (rawName.contains('\u0000') ||
              rawName.startsWith('/') ||
              rawName.startsWith(r'\') ||
              RegExp(r'^[A-Za-z]:').hasMatch(rawName)) {
            continue;
          }
          final safeRelative = rawName.replaceAll('\\', '/');
          final relSegments = safeRelative.split('/');
          if (safeRelative.startsWith('/') ||
              relSegments.any((seg) => seg == '..' || seg.contains(':')) ||
              relSegments.any((seg) {
                final trimmed = seg.replaceFirst(RegExp(r'[. ]+$'), '');
                return trimmed.isNotEmpty &&
                    _tbpWindowsReservedNameRe.hasMatch(trimmed);
              })) {
            continue;
          }
          final outPath = _joinPath(extractDir.path, safeRelative);
          if (!_isPathInside(extractDir.path, outPath)) continue;
          final content = entry.content as List<int>;
          if (content.length > maxSingleEntryBytes) {
            return null;
          }
          extractedTotal += content.length;
          if (extractedTotal > maxTotalUncompressedBytes) {
            return null;
          }
          final outFile = File(outPath);
          if (FileSystemEntity.isLinkSync(outFile.path)) continue;
          outFile.parent.createSync(recursive: true);
          outFile.writeAsBytesSync(content, flush: true);
        }
        try {
          stampFile.writeAsStringSync(stampValue, flush: true);
        } catch (err) {
          debugPrint('[BodockTbpPackage] suppressed error: $err');
        }

      final meta = await _readMetaJsonFromDir(extractDir);
      if (meta == null) return null;
      final webUrl = _extractWebUrl(meta);
      if (webUrl.isEmpty) return null;
      final title = meta['title']?.toString().trim();
      return BodockTbpPackageInfo(
        webUrl: webUrl,
        folderPath: extractDir.path,
        title: (title != null && title.isNotEmpty) ? title : null,
        metadata: meta,
      );
    }

    // 3. Legacy JSON `.tbp` / `.json` descriptor
    final text = utf8.decode(bytes, allowMalformed: true);
    final decoded = jsonDecode(text);
    if (decoded is! Map) return null;
    final meta = Map<String, dynamic>.from(decoded);
    var webUrl = _extractWebUrl(meta);
    var folderPath = _dirname(file.path);

    final rawFolderId = meta['folderId']?.toString().trim() ?? '';
    final folderId = rawFolderId.isNotEmpty
        ? _sanitizeSegment(rawFolderId, fallback: '')
        : '';
    if (folderId.isNotEmpty) {
      final siblingDir = Directory(_joinPath(folderPath, 'TBP-$folderId'));
      final baseNorm = Platform.isWindows
          ? Directory(folderPath).absolute.path.replaceAll('\\', '/').toLowerCase()
          : Directory(folderPath).absolute.path.replaceAll('\\', '/');
      final sibNorm = Platform.isWindows
          ? siblingDir.absolute.path.replaceAll('\\', '/').toLowerCase()
          : siblingDir.absolute.path.replaceAll('\\', '/');
      if ((sibNorm == baseNorm || sibNorm.startsWith('$baseNorm/')) &&
          siblingDir.existsSync()) {
        folderPath = siblingDir.path;
        final siblingMeta = await _readMetaJsonFromDir(siblingDir);
        if (siblingMeta != null) {
          if (webUrl.isEmpty) {
            webUrl = _extractWebUrl(siblingMeta);
          }
          meta.addAll(siblingMeta);
        }
      }
    }

    if (webUrl.isEmpty) return null;
    final title = meta['title']?.toString().trim();
    return BodockTbpPackageInfo(
      webUrl: webUrl,
      folderPath: folderPath,
      title: (title != null && title.isNotEmpty) ? title : null,
      metadata: meta,
    );
    }();
    _inFlightTbpResolutions[cacheKey] = work;
    try {
      return await work;
    } finally {
      if (identical(_inFlightTbpResolutions[cacheKey], work)) {
        _inFlightTbpResolutions.remove(cacheKey);
      }
    }
  } catch (_) {
    return null;
  }
}

/// Intercepts a WebView `downloadRequest` and caches supported files under
/// `<tbpFolderPath>/Downloads/<dHash>/<filename>` so existing annotations are
/// preserved across opens (mirrors Boardest `TbpDownloadInterceptor`).
final Map<String, Future<BodockTbpDownloadResult>> _inFlightTbpDownloads =
    <String, Future<BodockTbpDownloadResult>>{};
int _tbpDownloadTempSeq = 0;

Future<BodockTbpDownloadResult> handleTbpDownloadRequestImpl({
  required String tbpFolderPath,
  required String currentDhash,
  required String downloadUrl,
  required String filename,
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final safeFilename = _sanitizeSegment(filename, fallback: 'resource');
  final safeHash = _sanitizeSegment(currentDhash, fallback: 'default');
  final ext = _extensionLower(safeFilename);
  final isSupported = _kSupportedDownloadExts.contains(ext);

  final baseFolder = tbpFolderPath.trim().isNotEmpty
      ? tbpFolderPath.trim()
      : _joinPath(Directory.systemTemp.path, 'bodock_tbp_downloads');
  final saveDir = Directory(_joinPath(_joinPath(baseFolder, 'Downloads'), safeHash));
  final targetFile = File(_joinPath(saveDir.path, safeFilename));

  // Existing non-empty cached file -> reuse without re-downloading to preserve annotations.
  if (!FileSystemEntity.isLinkSync(targetFile.path) &&
      targetFile.existsSync() &&
      targetFile.lengthSync() > 0) {
    return BodockTbpDownloadResult(
      status: BodockTbpDownloadStatus.cached,
      filename: safeFilename,
      url: downloadUrl,
      filePath: targetFile.path,
    );
  }

  if (!isSupported) {
    return BodockTbpDownloadResult(
      status: BodockTbpDownloadStatus.external,
      filename: safeFilename,
      url: downloadUrl,
    );
  }

  final uri = Uri.tryParse(downloadUrl.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.trim().isEmpty ||
      uri.userInfo.isNotEmpty) {
    return BodockTbpDownloadResult(
      status: BodockTbpDownloadStatus.failed,
      filename: safeFilename,
      url: downloadUrl,
      error: '유효하지 않은 다운로드 URL',
    );
  }

  final dedupeKey = targetFile.absolute.path;
  final existing = _inFlightTbpDownloads[dedupeKey];
  if (existing != null) {
    return await existing;
  }

  final work = () async {
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    File? tmpFile;
    try {
      const maxDownloadBytes = 100 * 1024 * 1024;
      const maxRedirects = 5;
      final deadline = DateTime.now().add(timeout);
      var currentUri = uri;
      final seenUris = <String>{currentUri.toString()};
      http.StreamedResponse? streamed;
      for (var hop = 0; hop <= maxRedirects; hop++) {
        final hopRemaining = deadline.difference(DateTime.now());
        if (hopRemaining <= Duration.zero) {
          throw TimeoutException('Download timed out');
        }
        final req = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers['Accept-Encoding'] = 'identity';
        final candidate = await httpClient.send(req).timeout(hopRemaining);
        if (candidate.statusCode >= 300 &&
            candidate.statusCode < 400 &&
            candidate.headers['location'] != null) {
          final loc = candidate.headers['location']!.trim();
          await candidate.stream.drain<void>().catchError((_) {});
          final nextUri = currentUri.resolve(loc);
          if ((nextUri.scheme != 'https' && nextUri.scheme != 'http') ||
              (currentUri.scheme == 'https' && nextUri.scheme != 'https') ||
              nextUri.host.isEmpty ||
              nextUri.userInfo.isNotEmpty) {
            return BodockTbpDownloadResult(
              status: BodockTbpDownloadStatus.failed,
              filename: safeFilename,
              url: downloadUrl,
              error: '허용되지 않은 리다이렉트 대상입니다',
            );
          }
          if (!seenUris.add(nextUri.toString())) {
            return BodockTbpDownloadResult(
              status: BodockTbpDownloadStatus.failed,
              filename: safeFilename,
              url: downloadUrl,
              error: '리다이렉트 순환이 감지되었습니다',
            );
          }
          currentUri = nextUri;
          if (hop == maxRedirects) {
            return BodockTbpDownloadResult(
              status: BodockTbpDownloadStatus.failed,
              filename: safeFilename,
              url: downloadUrl,
              error: '리다이렉트 횟수 상한을 초과했습니다',
            );
          }
          continue;
        }
        streamed = candidate;
        break;
      }
      if (streamed == null || streamed.statusCode < 200 || streamed.statusCode >= 300) {
        if (streamed != null) {
          await streamed.stream.drain<void>().catchError((_) {});
        }
        return BodockTbpDownloadResult(
          status: BodockTbpDownloadStatus.failed,
          filename: safeFilename,
          url: downloadUrl,
          error: 'HTTP ${streamed?.statusCode ?? 0}',
        );
      }
      final declaredLength = streamed.contentLength;
      if (declaredLength != null && declaredLength > maxDownloadBytes) {
        await streamed.stream.drain<void>().catchError((_) {});
        return BodockTbpDownloadResult(
          status: BodockTbpDownloadStatus.failed,
          filename: safeFilename,
          url: downloadUrl,
          error: '다운로드 파일 크기 상한을 초과했습니다',
        );
      }
      final Uint8List bodyBytes;
      try {
        final bodyRemaining = deadline.difference(DateTime.now());
        if (bodyRemaining <= Duration.zero) {
          throw TimeoutException('Download timed out');
        }
        bodyBytes = await _readBoundedTbpStream(
          streamed.stream,
          maxBytes: maxDownloadBytes,
          timeout: bodyRemaining,
        );
      } on _TbpDownloadSizeExceededException {
        return BodockTbpDownloadResult(
          status: BodockTbpDownloadStatus.failed,
          filename: safeFilename,
          url: downloadUrl,
          error: '다운로드 파일 크기 상한을 초과했습니다',
        );
      }
      if (bodyBytes.isEmpty) {
        return BodockTbpDownloadResult(
          status: BodockTbpDownloadStatus.failed,
          filename: safeFilename,
          url: downloadUrl,
          error: '다운로드 응답이 비어 있습니다',
        );
      }
      if (!saveDir.existsSync()) {
        saveDir.createSync(recursive: true);
      }
      final seq = ++_tbpDownloadTempSeq;
      tmpFile = File('${targetFile.path}.$pid.$seq.tmp');
      tmpFile.writeAsBytesSync(bodyBytes, flush: true);
      try {
        tmpFile.renameSync(targetFile.path);
      } on FileSystemException {
        // Fallback if target is transiently locked on Windows (never follow symlinks).
        if (FileSystemEntity.isLinkSync(targetFile.path)) {
          throw const FileSystemException('Refusing to overwrite symlink target');
        }
        tmpFile.copySync(targetFile.path);
      }
      return BodockTbpDownloadResult(
        status: BodockTbpDownloadStatus.downloaded,
        filename: safeFilename,
        url: downloadUrl,
        filePath: targetFile.path,
      );
    } on TimeoutException {
      return BodockTbpDownloadResult(
        status: BodockTbpDownloadStatus.failed,
        filename: safeFilename,
        url: downloadUrl,
        error: '다운로드 시간 초과 (${timeout.inSeconds}s)',
      );
    } catch (e) {
      return BodockTbpDownloadResult(
        status: BodockTbpDownloadStatus.failed,
        filename: safeFilename,
        url: downloadUrl,
        error: BodockErrorSanitizer.sanitize(e),
      );
    } finally {
      if (tmpFile != null && tmpFile.existsSync()) {
        try {
          tmpFile.deleteSync();
        } catch (err) {
          debugPrint('[BodockTbpPackage] suppressed error: $err');
        }
      }
      if (ownsClient) {
        httpClient.close();
      }
    }
  }();

  _inFlightTbpDownloads[dedupeKey] = work;
  try {
    return await work;
  } finally {
    if (identical(_inFlightTbpDownloads[dedupeKey], work)) {
      _inFlightTbpDownloads.remove(dedupeKey);
    }
  }
}

/// Reads bytes from a local cached file for inline image preview.
Future<List<int>?> readLocalTbpFileBytesImpl(String filePath) async {
  try {
    final f = File(filePath);
    if (!f.existsSync()) return null;
    return f.readAsBytesSync();
  } catch (_) {
    return null;
  }
}

class _TbpDownloadSizeExceededException implements Exception {
  const _TbpDownloadSizeExceededException();
}

Future<Uint8List> _readBoundedTbpStream(
  Stream<List<int>> stream, {
  required int maxBytes,
  required Duration timeout,
}) {
  final completer = Completer<Uint8List>();
  final builder = BytesBuilder(copy: false);
  var totalRead = 0;
  late StreamSubscription<List<int>> sub;
  sub = stream.listen(
    (chunk) {
      totalRead += chunk.length;
      if (totalRead > maxBytes) {
        unawaited(sub.cancel());
        if (!completer.isCompleted) {
          completer.completeError(const _TbpDownloadSizeExceededException());
        }
        return;
      }
      builder.add(chunk);
    },
    onDone: () {
      if (!completer.isCompleted) {
        completer.complete(builder.takeBytes());
      }
    },
    onError: (Object err, StackTrace st) {
      if (!completer.isCompleted) {
        completer.completeError(err, st);
      }
    },
    cancelOnError: true,
  );
  return completer.future.timeout(
    timeout,
    onTimeout: () {
      unawaited(sub.cancel());
      throw TimeoutException('Download timed out', timeout);
    },
  );
}
