import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import 'bodock_tbp_package_stub.dart'
    show BodockTbpDownloadResult, BodockTbpDownloadStatus, BodockTbpPackageInfo;

export 'bodock_tbp_package_stub.dart'
    show BodockTbpDownloadResult, BodockTbpDownloadStatus, BodockTbpPackageInfo;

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

String _sanitizeSegment(String raw, {String fallback = 'default'}) {
  final cleaned = _basename(raw.trim())
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return fallback;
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
    if (value.isNotEmpty) return value;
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
      } catch (_) {}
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

/// Resolves a local `.tbp` folder, `.bsttbp`/`.tbp` ZIP archive, or legacy JSON
/// descriptor into a [BodockTbpPackageInfo] using `meta.bstsave` /
/// `manifest.json` / `info.json` (`webUrl`).
final Map<String, Future<BodockTbpPackageInfo?>> _inFlightTbpResolutions =
    <String, Future<BodockTbpPackageInfo?>>{};

Future<BodockTbpPackageInfo?> resolveTbpPackageInfoImpl(
  String pathOrDescriptor,
) async {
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
        } catch (_) {}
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
        final archive = ZipDecoder().decodeBytes(bytes);
        if (!extractDir.existsSync()) {
          extractDir.createSync(recursive: true);
        }
        if (stampFile.existsSync()) {
          try {
            stampFile.deleteSync();
          } catch (_) {}
        }

        for (final entry in archive) {
          if (!entry.isFile) continue;
          final safeRelative = entry.name.replaceAll('\\', '/');
          if (safeRelative.startsWith('/') || safeRelative.contains('..')) {
            continue;
          }
          final outPath = _joinPath(extractDir.path, safeRelative);
          if (!_isPathInside(extractDir.path, outPath)) continue;
          final outFile = File(outPath);
          outFile.parent.createSync(recursive: true);
          outFile.writeAsBytesSync(entry.content as List<int>, flush: true);
        }
        try {
          stampFile.writeAsStringSync(stampValue, flush: true);
        } catch (_) {}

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

    final folderId = meta['folderId']?.toString().trim() ?? '';
    if (folderId.isNotEmpty) {
      final siblingDir = Directory(_joinPath(folderPath, 'TBP-$folderId'));
      if (siblingDir.existsSync()) {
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
  if (targetFile.existsSync() && targetFile.lengthSync() > 0) {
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
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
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
      final response = await httpClient.get(uri).timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return BodockTbpDownloadResult(
          status: BodockTbpDownloadStatus.failed,
          filename: safeFilename,
          url: downloadUrl,
          error: 'HTTP ${response.statusCode}',
        );
      }
      if (response.bodyBytes.isEmpty) {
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
      tmpFile.writeAsBytesSync(response.bodyBytes, flush: true);
      try {
        tmpFile.renameSync(targetFile.path);
      } on FileSystemException {
        // Fallback if target is transiently locked on Windows.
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
        error: e.toString(),
      );
    } finally {
      if (tmpFile != null && tmpFile.existsSync()) {
        try {
          tmpFile.deleteSync();
        } catch (_) {}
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
