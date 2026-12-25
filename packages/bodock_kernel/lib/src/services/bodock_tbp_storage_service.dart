import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;

import '../ui/bodock_tbp_package_stub.dart' show BodockTbpPackageInfo;
import 'bodock_tbp_storage_stub.dart'
    if (dart.library.io) 'bodock_tbp_storage_io.dart';

export 'bodock_tbp_storage_stub.dart' show BodockTbpCreateResult;

/// Auto-selection and normalization helper for TBP page-turning keyboard mode
/// (`'arrow'` for presentation/slide tools like Canva, `'pageUpDown'` for
/// digital textbooks / e-books).
class BodockTbpPageTurnMode {
  static const String arrow = 'arrow';
  static const String pageUpDown = 'pageUpDown';

  static const List<String> _arrowHosts = <String>[
    'canva.com',
    'slides.google.com',
    'figma.com',
    'slides.com',
    'prezi.com',
    'pitch.com',
    'miro.com',
    'genially.com',
    'genial.ly',
  ];

  static const List<String> _pageUpDownKeywords = <String>[
    'tsol.jihak.co.kr',
    'jihak.co.kr',
    'mirae-n.com',
    'm-teacher.co.kr',
    'visang.com',
    'vivasam.com',
    'chunjae.co.kr',
    'tsherpa.co.kr',
    'ybmcloud.com',
    'ybm.co.kr',
    'dongapublishing.com',
    'douclass.com',
    'kumsung.co.kr',
    'icecream.co.kr',
    'i-scream.co.kr',
    'edunet.net',
    'ebs.co.kr',
    'neungyule.com',
    'nebooks.co.kr',
    'ebook',
    'textbook',
    '/tsol/',
  ];

  /// Normalizes a raw mode value to `'arrow'` or `'pageUpDown'`, or returns
  /// `null` if invalid/unset.
  static String? normalize(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (lower == 'arrow' || lower == 'arrows' || lower == 'leftright') {
      return arrow;
    }
    if (lower == 'pageupdown' || lower == 'pgupdn' || lower == 'pagedown') {
      return pageUpDown;
    }
    return null;
  }

  /// Auto-detects the recommended `pageTurnMode` from a textbook/slide URL.
  static String detectForUrl(String? rawUrl) {
    final trimmed = (rawUrl ?? '').trim();
    if (trimmed.isEmpty) return arrow;
    final lower = trimmed.toLowerCase();
    final uri = Uri.tryParse(trimmed);
    final host = (uri?.host ?? '').toLowerCase();
    final path = (uri?.path ?? '').toLowerCase();

    // Presentation / slide tools -> ArrowLeft / ArrowRight
    if (host == 'docs.google.com' && path.contains('/presentation')) {
      return arrow;
    }
    for (final h in _arrowHosts) {
      if (host == h || host.endsWith('.$h') || lower.contains(h)) {
        return arrow;
      }
    }

    // Digital textbooks / Korean publisher e-books -> PageUp / PageDown
    for (final kw in _pageUpDownKeywords) {
      if (host.contains(kw) || lower.contains(kw)) {
        return pageUpDown;
      }
    }

    return arrow;
  }

  /// Resolves the effective `pageTurnMode` by precedence:
  /// 1. [explicitMode] (manual user override / explicit parameter)
  /// 2. [metadata]`['pageTurnMode']` (from `info.json`/`meta.bstsave`/`manifest.json`)
  /// 3. Auto-detection from [url] via [detectForUrl]
  static String resolve({
    String? explicitMode,
    Map<String, dynamic>? metadata,
    String? url,
  }) {
    final normalizedExplicit = normalize(explicitMode);
    if (normalizedExplicit != null) return normalizedExplicit;

    final metaRaw = metadata?['pageTurnMode']?.toString();
    final normalizedMeta = normalize(metaRaw);
    if (normalizedMeta != null) return normalizedMeta;

    return detectForUrl(url);
  }

  static String shortLabel(String mode) =>
      normalize(mode) == pageUpDown ? 'PgUp/Dn' : '←/→';

  static String description(String mode) => normalize(mode) == pageUpDown
      ? 'PgUp/PgDn (전자저작물·교과서)'
      : '화살표 ←/→ (Canva·슬라이드)';
}

/// Desktop TBP (TextBook Plus) package storage and I/O service (port of
/// Boardest `TbpStorageService`, with safe Web stubs).
///
/// Supports:
/// - `.tbp` package folders (`manifest.json`, `meta.bstsave`, `info.json`)
/// - Store Level 0 (uncompressed) `.bsttbp` ZIP creation and loading
/// - 32-hex ID generation & pointer shell parsing
/// - Per-class `PEN/[classId]dhash.pen` and `HOTspot/<dHash>/hotspot.bstsave`
///   persistence inside local `.tbp` folders
/// - Download cache check (`Downloads/<dHash>/<filename>`) & temp extract cleanup
class BodockTbpStorageService {
  BodockTbpStorageService._internal();

  static final BodockTbpStorageService instance =
      BodockTbpStorageService._internal();

  /// Generates a 32-char lowercase hex identifier (mirrors Boardest).
  static String generate32DigitId() {
    final rand = Random.secure();
    return List<String>.generate(
      32,
      (_) => rand.nextInt(16).toRadixString(16),
    ).join();
  }

  /// Parses a Boardest-style pointer shell JSON (`.tbp.bst`) and returns the
  /// decoded map when it contains a 32-char `id` and non-null `type`.
  static Map<String, dynamic>? parsePointerShell(String content) {
    try {
      final decoded = jsonDecode(content);
      if (decoded is Map && decoded['id'] != null && decoded['type'] != null) {
        final id = decoded['id'].toString().trim();
        if (id.length == 32) {
          return Map<String, dynamic>.from(decoded);
        }
      }
    } catch (e) {
      debugPrint('[BodockTbpStorage] Failed to decode metadata JSON: $e');
    }
    return null;
  }

  /// Compresses long binary dHash bitstrings (>32 bits of 0/1) to hex and
  /// sanitizes filesystem path separators and traversal segments.
  static String sanitizeKey(String key) {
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
    final normalized = trimmed.replaceAll('\\', '/');
    final slashIdx = normalized.lastIndexOf('/');
    final base = slashIdx < 0 ? trimmed : normalized.substring(slashIdx + 1);
    final cleaned = base
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'default';
    }
    return cleaned;
  }

  static String _sanitizeClassId(String? classId) {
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

  /// Formats the Boardest per-class pen filename (`기본_<hash>.pen` or
  /// `[1반]<hash>.pen`), sanitizing path separators and traversal tokens.
  static String getPenFileName(String? classId, String dHash) {
    final safeClass = _sanitizeClassId(classId);
    final safeHash = sanitizeKey(dHash);
    if (safeClass == '기본') {
      return '기본_$safeHash.pen';
    }
    return '[$safeClass]$safeHash.pen';
  }

  Future<BodockTbpPackageInfo?> loadTbpPackage(String path) =>
      loadTbpPackageStorageImpl(path);

  Future<BodockTbpCreateResult?> createTbpPackage({
    required String title,
    required String webUrl,
    required String targetDir,
    String? pageTurnMode,
    int? grade,
    bool packageAsBstTbp = false,
  }) {
    final resolvedMode = BodockTbpPageTurnMode.resolve(
      explicitMode: pageTurnMode,
      url: webUrl,
    );
    return createTbpPackageStorageImpl(
      id: generate32DigitId(),
      title: title,
      webUrl: webUrl,
      targetDir: targetDir,
      pageTurnMode: resolvedMode,
      grade: grade,
      packageAsBstTbp: packageAsBstTbp,
    );
  }

  Future<bool> packageBstTbp({
    required String sourceFolderPath,
    required String outputBstTbpPath,
  }) =>
      packageBstTbpStorageImpl(
        sourceFolderPath: sourceFolderPath,
        outputBstTbpPath: outputBstTbpPath,
      );

  Future<String?> loadStrokeJson({
    required String tbpFolderPath,
    required String dHash,
    String? classId,
  }) =>
      loadTbpStrokeJsonStorageImpl(
        tbpFolderPath: tbpFolderPath,
        dHash: dHash,
        classId: classId,
      );

  Future<void> saveStrokeJson({
    required String tbpFolderPath,
    required String dHash,
    String? classId,
    required String strokeJson,
  }) =>
      saveTbpStrokeJsonStorageImpl(
        tbpFolderPath: tbpFolderPath,
        dHash: dHash,
        classId: classId,
        strokeJson: strokeJson,
      );

  Future<List<Map<String, dynamic>>> loadHotspotsJson({
    required String tbpFolderPath,
    required String dHash,
  }) =>
      loadTbpHotspotsJsonStorageImpl(
        tbpFolderPath: tbpFolderPath,
        dHash: dHash,
      );

  Future<void> saveHotspotsJson({
    required String tbpFolderPath,
    required String dHash,
    required List<Map<String, dynamic>> hotspots,
  }) =>
      saveTbpHotspotsJsonStorageImpl(
        tbpFolderPath: tbpFolderPath,
        dHash: dHash,
        hotspots: hotspots,
      );

  Future<bool> checkExistingDownload({
    required String tbpFolderPath,
    required String dHash,
    required String filename,
  }) =>
      checkExistingTbpDownloadStorageImpl(
        tbpFolderPath: tbpFolderPath,
        dHash: dHash,
        filename: filename,
      );

  Future<int> cleanupOldExtractCache({
    Duration maxAge = const Duration(days: 1),
  }) =>
      cleanupOldTbpExtractCacheStorageImpl(maxAge: maxAge);

  Future<String?> resolveDefaultTargetDir() => resolveDefaultTbpTargetDirImpl();
}
