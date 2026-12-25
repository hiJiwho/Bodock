import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import '../ui/bodock_tbp_package_io.dart' show resolveTbpPackageInfoImpl;
import '../ui/bodock_tbp_package_stub.dart' show BodockTbpPackageInfo;
import 'bodock_tbp_storage_stub.dart' show BodockTbpCreateResult;

export 'bodock_tbp_storage_stub.dart' show BodockTbpCreateResult;

int _atomicWriteSeq = 0;

void _writeBytesAtomically(File target, List<int> bytes) {
  final seq = ++_atomicWriteSeq;
  final tmp = File('${target.path}.$pid.$seq.tmp');
  try {
    tmp.writeAsBytesSync(bytes, flush: true);
    try {
      tmp.renameSync(target.path);
    } on FileSystemException {
      if (FileSystemEntity.isLinkSync(target.path)) {
        throw FileSystemException(
          'Refusing to overwrite symbolic link',
          target.path,
        );
      }
      tmp.copySync(target.path);
    }
  } finally {
    if (tmp.existsSync()) {
      try {
        tmp.deleteSync();
      } catch (e) {
        debugPrint('[BodockTbpStorage] Failed to delete temp file ${tmp.path}: $e');
      }
    }
  }
}

void _writeStringAtomically(File target, String content) {
  _writeBytesAtomically(target, utf8.encode(content));
}

String _joinPath(String a, String b) {
  final sep = Platform.pathSeparator;
  final cleanA = a.endsWith('/') || a.endsWith('\\')
      ? a.substring(0, a.length - 1)
      : a;
  final cleanB = b.startsWith('/') || b.startsWith('\\') ? b.substring(1) : b;
  return '$cleanA$sep$cleanB';
}

String _basename(String filePath) {
  final normalized = filePath.replaceAll('\\', '/');
  final idx = normalized.lastIndexOf('/');
  if (idx < 0) return filePath;
  return normalized.substring(idx + 1);
}

final RegExp _windowsReservedNameRe = RegExp(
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
  if (_windowsReservedNameRe.hasMatch(cleaned)) {
    return '_$cleaned';
  }
  return cleaned;
}

String _sanitizeKey(String key) {
  final trimmed = key.trim();
  if (trimmed.isEmpty) return 'default';
  if (trimmed.length > 32 && RegExp(r'^[01]+$').hasMatch(trimmed)) {
    final sb = StringBuffer();
    for (var i = 0; i < trimmed.length; i += 4) {
      final end = (i + 4 < trimmed.length) ? i + 4 : trimmed.length;
      final chunk = trimmed.substring(i, end).padRight(4, '0');
      sb.write(int.parse(chunk, radix: 2).toRadixString(16));
    }
    return sb.toString();
  }
  return _sanitizeSegment(trimmed, fallback: 'default');
}

String _sanitizeClassId(String? classId) {
  var raw = (classId ?? '').trim();
  if (raw.startsWith('[') && raw.endsWith(']') && raw.length >= 2) {
    raw = raw.substring(1, raw.length - 1).trim();
  }
  if (raw.isEmpty || raw == '전체' || raw == '기본') {
    return '기본';
  }
  final cleaned = raw
      .replaceAll('..', '_')
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return '기본';
  }
  return cleaned;
}

String _penFileName(String? classId, String dHash) {
  final safeClass = _sanitizeClassId(classId);
  final safeHash = _sanitizeKey(dHash);
  if (safeClass == '기본') {
    return '기본_$safeHash.pen';
  }
  return '[$safeClass]$safeHash.pen';
}

Future<BodockTbpPackageInfo?> loadTbpPackageStorageImpl(String path) =>
    resolveTbpPackageInfoImpl(path);

Future<BodockTbpCreateResult?> createTbpPackageStorageImpl({
  required String id,
  required String title,
  required String webUrl,
  required String targetDir,
  required String pageTurnMode,
  int? grade,
  bool packageAsBstTbp = false,
}) async {
  final cleanTitle = title.trim();
  final cleanUrl = webUrl.trim();
  final cleanTarget = targetDir.trim();
  if (cleanTitle.isEmpty || cleanUrl.isEmpty || cleanTarget.isEmpty) {
    return null;
  }

  final parentDir = Directory(cleanTarget);
  if (!parentDir.existsSync()) {
    parentDir.createSync(recursive: true);
  }

  final safeTitle = _sanitizeSegment(cleanTitle, fallback: 'textbook');
  final baseName = safeTitle.toLowerCase().endsWith('.tbp')
      ? safeTitle.substring(0, safeTitle.length - 4)
      : safeTitle;
  final folderName = '$baseName.tbp';
  final outputDir = Directory(_joinPath(parentDir.path, folderName));
  if (!outputDir.existsSync()) {
    outputDir.createSync(recursive: true);
  }

  final nowIso = DateTime.now().toIso8601String();
  final metaData = <String, dynamic>{
    'version': '1.0.0',
    'id': id,
    'folderId': id,
    'type': 'TBP',
    'title': cleanTitle,
    'webUrl': cleanUrl,
    'pageTurnMode': pageTurnMode,
    'grade': ?grade,
    'createdAt': nowIso,
  };
  final manifestData = <String, dynamic>{
    ...metaData,
    'format': 'bst-tbp-folder',
    'hotspots': const <String>[],
    'pens': const <String>[],
    'updatedAt': nowIso,
  };

  final metaJson = jsonEncode(metaData);
  final manifestJson = jsonEncode(manifestData);

  _writeStringAtomically(
    File(_joinPath(outputDir.path, 'manifest.json')),
    manifestJson,
  );
  _writeStringAtomically(
    File(_joinPath(outputDir.path, 'meta.bstsave')),
    metaJson,
  );
  _writeStringAtomically(
    File(_joinPath(outputDir.path, 'info.json')),
    metaJson,
  );

  String? archivePath;
  if (packageAsBstTbp) {
    final outZipPath = _joinPath(parentDir.path, '$baseName.bsttbp');
    final ok = await packageBstTbpStorageImpl(
      sourceFolderPath: outputDir.path,
      outputBstTbpPath: outZipPath,
    );
    if (ok) {
      archivePath = outZipPath;
    }
  }

  return BodockTbpCreateResult(
    id: id,
    title: cleanTitle,
    webUrl: cleanUrl,
    pageTurnMode: pageTurnMode,
    folderPath: outputDir.path,
    archivePath: archivePath,
    grade: grade,
  );
}

Future<bool> packageBstTbpStorageImpl({
  required String sourceFolderPath,
  required String outputBstTbpPath,
}) async {
  try {
    final sourceDir = Directory(sourceFolderPath);
    if (!sourceDir.existsSync()) return false;

    final rootNorm = sourceDir.absolute.path.replaceAll('\\', '/');
    final prefix = rootNorm.endsWith('/') ? rootNorm : '$rootNorm/';
    final outFile = File(outputBstTbpPath);
    final outNorm = outFile.absolute.path.replaceAll('\\', '/');
    final archive = Archive();

    for (final entity in sourceDir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final fullNorm = entity.absolute.path.replaceAll('\\', '/');
      if (fullNorm == outNorm || fullNorm.endsWith('.tmp')) continue;
      if (!fullNorm.startsWith(prefix)) continue;
      final relative = fullNorm.substring(prefix.length);
      if (relative.isEmpty || relative.contains('..')) continue;
      final bytes = entity.readAsBytesSync();
      // Store Level 0 (uncompressed) ZIP mirroring Boardest TbpStorageService
      archive.addFile(ArchiveFile.noCompress(relative, bytes.length, bytes));
    }

    final encoded = ZipEncoder().encode(archive);
    if (!outFile.parent.existsSync()) {
      outFile.parent.createSync(recursive: true);
    }
    _writeBytesAtomically(outFile, encoded);
    return true;
  } catch (_) {
    return false;
  }
}

Future<String?> loadTbpStrokeJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  String? classId,
}) async {
  if (tbpFolderPath.trim().isEmpty || dHash.trim().isEmpty) return null;
  try {
    final root = tbpFolderPath.trim();
    final safeHash = _sanitizeKey(dHash);
    final penName = _penFileName(classId, safeHash);
    final safeClass = _sanitizeClassId(classId);

    final candidates = <String>[
      _joinPath(_joinPath(root, 'PEN'), penName),
      _joinPath(root, penName),
      _joinPath(_joinPath(root, 'PEN'), '${safeClass}_$safeHash.pen'),
      _joinPath(_joinPath(root, 'PEN'), '${safeClass}_$safeHash.bstpen'),
      if (safeClass == '기본') _joinPath(_joinPath(root, 'PEN'), '$safeHash.pen'),
      if (safeClass == '기본') _joinPath(_joinPath(root, 'PEN'), '$safeHash.bstpen'),
      if (safeClass == '기본') _joinPath(_joinPath(root, 'PEN'), '$safeHash.iwb'),
    ];

    for (final path in candidates) {
      final f = File(path);
      if (f.existsSync()) {
        final content = f.readAsStringSync();
        if (content.trim().isNotEmpty) return content;
      }
    }
    return null;
  } catch (_) {
    return null;
  }
}

Future<void> saveTbpStrokeJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  String? classId,
  required String strokeJson,
}) async {
  if (tbpFolderPath.trim().isEmpty || dHash.trim().isEmpty) return;
  try {
    final root = tbpFolderPath.trim();
    final penDir = Directory(_joinPath(root, 'PEN'));
    if (!penDir.existsSync()) {
      penDir.createSync(recursive: true);
    }
    final safeHash = _sanitizeKey(dHash);
    final penName = _penFileName(classId, safeHash);
    final penFile = File(_joinPath(penDir.path, penName));
    _writeStringAtomically(penFile, strokeJson);

    final rawClass = (classId ?? '').trim();
    if (rawClass.isEmpty || rawClass == '전체' || rawClass == '기본') {
      final bstPenFile = File(_joinPath(penDir.path, '$safeHash.bstpen'));
      _writeStringAtomically(bstPenFile, strokeJson);
    }
  } catch (e) {
    debugPrint('[BodockTbpStorage] saveTbpStrokeJson failed: $e');
  }
}

Future<List<Map<String, dynamic>>> loadTbpHotspotsJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
}) async {
  if (tbpFolderPath.trim().isEmpty || dHash.trim().isEmpty) {
    return const <Map<String, dynamic>>[];
  }
  try {
    final root = tbpFolderPath.trim();
    final key = _sanitizeKey(dHash);
    final candidates = <String>[
      _joinPath(_joinPath(_joinPath(root, 'HOTspot'), key), 'hotspot.bstsave'),
      _joinPath(_joinPath(_joinPath(root, 'HOTspot'), key), 'hotspot.json'),
    ];
    for (final path in candidates) {
      final f = File(path);
      if (f.existsSync()) {
        final decoded = jsonDecode(f.readAsStringSync());
        if (decoded is List) {
          return decoded
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false);
        }
      }
    }
    return const <Map<String, dynamic>>[];
  } catch (_) {
    return const <Map<String, dynamic>>[];
  }
}

Future<void> saveTbpHotspotsJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  required List<Map<String, dynamic>> hotspots,
}) async {
  if (tbpFolderPath.trim().isEmpty || dHash.trim().isEmpty) return;
  try {
    final root = tbpFolderPath.trim();
    final key = _sanitizeKey(dHash);
    final dir = Directory(_joinPath(_joinPath(root, 'HOTspot'), key));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final file = File(_joinPath(dir.path, 'hotspot.bstsave'));
    _writeStringAtomically(file, jsonEncode(hotspots));
  } catch (e) {
    debugPrint('[BodockTbpStorage] saveTbpHotspotsJson failed: $e');
  }
}

Future<bool> checkExistingTbpDownloadStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  required String filename,
}) async {
  if (tbpFolderPath.trim().isEmpty || filename.trim().isEmpty) return false;
  try {
    final safeHash = _sanitizeSegment(dHash, fallback: 'default');
    final safeFilename = _sanitizeSegment(filename, fallback: 'resource');
    final file = File(
      _joinPath(
        _joinPath(_joinPath(tbpFolderPath.trim(), 'Downloads'), safeHash),
        safeFilename,
      ),
    );
    return file.existsSync() && file.lengthSync() > 0;
  } catch (_) {
    return false;
  }
}

Future<int> cleanupOldTbpExtractCacheStorageImpl({
  Duration maxAge = const Duration(days: 1),
}) async {
  var removed = 0;
  try {
    final tmpDir = Directory.systemTemp;
    if (!tmpDir.existsSync()) return 0;
    final now = DateTime.now();
    for (final entity in tmpDir.listSync(followLinks: false)) {
      if (entity is Link || FileSystemEntity.isLinkSync(entity.path)) continue;
      if (entity is! Directory) continue;
      final name = _basename(entity.path);
      if (!name.startsWith('bodock_tbp_') && !name.startsWith('bstTBP_')) {
        continue;
      }
      try {
        final stat = entity.statSync();
        if (now.difference(stat.modified) > maxAge) {
          entity.deleteSync(recursive: true);
          removed++;
        }
      } catch (e) {
        debugPrint('[BodockTbpStorage] Failed to clean cache entry ${entity.path}: $e');
      }
    }
  } catch (e) {
    debugPrint('[BodockTbpStorage] cleanupOldTbpExtractCache failed: $e');
  }
  return removed;
}

Future<String?> resolveDefaultTbpTargetDirImpl() async {
  try {
    final docDir = await getApplicationDocumentsDirectory();
    final targetDir =
        Directory(_joinPath(_joinPath(docDir.path, 'Bodock'), 'TBP'));
    if (!targetDir.existsSync()) {
      targetDir.createSync(recursive: true);
    }
    return targetDir.path;
  } catch (_) {
    try {
      final fallback =
          Directory(_joinPath(Directory.systemTemp.path, 'Bodock_TBP'));
      if (!fallback.existsSync()) {
        fallback.createSync(recursive: true);
      }
      return fallback.path;
    } catch (_) {
      return null;
    }
  }
}
