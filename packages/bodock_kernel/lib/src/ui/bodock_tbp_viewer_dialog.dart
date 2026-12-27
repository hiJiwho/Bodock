import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../evc/bodock_native_pen_engine.dart';
import '../evc/bodock_native_webview.dart';
import '../services/bodock_error_sanitizer.dart';
import '../services/bodock_tbp_link_service.dart';
import '../services/bodock_tbp_storage_service.dart';
import 'bodock_tbp_capture_stub.dart'
    if (dart.library.io) 'bodock_tbp_capture_io.dart';
import 'bodock_modal_overlay_registry.dart';
import 'bodock_tbp_close_diag_stub.dart'
    if (dart.library.io) 'bodock_tbp_close_diag_io.dart';
import 'bodock_tbp_dhash_engine.dart';
import 'bodock_tbp_package_stub.dart'
    if (dart.library.io) 'bodock_tbp_package_io.dart';

export 'bodock_tbp_package_stub.dart'
    show BodockTbpDownloadResult, BodockTbpDownloadStatus, BodockTbpPackageInfo;

/// 3-mode TBP input system (mirrors Boardest `TbpInputMode`).
enum BodockTbpInputMode { pen, touch, smart }

/// Package loader & download interceptor for desktop `.tbp` / `.bsttbp`
/// textbook packages (mirrors Boardest `TbpDownloadInterceptor` &
/// `TbpStorageService` package resolution).
class BodockTbpDownloadInterceptor {
  static const Set<String> supportedExtensions = <String>{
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

  /// Optional custom embedded viewer hook (e.g. PDF/PPT/HWP viewer route).
  static void Function(
    BuildContext context,
    String filePath,
    String filename,
  )? customViewerOpener;

  static bool isSupportedExtension(String filename) {
    final trimmed = filename.trim().toLowerCase();
    final dot = trimmed.lastIndexOf('.');
    if (dot < 0 || dot == trimmed.length - 1) return false;
    return supportedExtensions.contains(trimmed.substring(dot));
  }

  static bool isPackagePath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return false;
    }
    return lower.endsWith('.tbp') ||
        lower.endsWith('.bsttbp') ||
        lower.endsWith('.json') ||
        !trimmed.contains('://');
  }

  static Future<BodockTbpPackageInfo?> loadPackageInfo(String path) =>
      resolveTbpPackageInfoImpl(path);

  static Future<BodockTbpDownloadResult> interceptDownload({
    required String tbpFolderPath,
    required String currentDhash,
    required String downloadUrl,
    required String filename,
    http.Client? client,
  }) =>
      handleTbpDownloadRequestImpl(
        tbpFolderPath: tbpFolderPath,
        currentDhash: currentDhash,
        downloadUrl: downloadUrl,
        filename: filename,
        client: client,
      );

  static Future<List<int>?> readLocalFileBytes(String filePath) =>
      readLocalTbpFileBytesImpl(filePath);
}

/// Pure-Dart 64-bit difference hash (dHash) utility for BoardBook BBplus-style
/// textbook page recognition and hotspot matching.
///
/// Retained for backward compatibility; live WebView page tracking uses
/// [BodockTbpDhashEngine] (ported from Boardest).
class BodockTbpPageDHash {
  /// Computes a 64-bit dHash (16-char lowercase hex) from an RGBA buffer.
  static String computeFromRgba(Uint8List rgba, int width, int height) {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return '0000000000000000';
    }
    const cols = 9;
    const rows = 8;
    final lum = List<double>.filled(cols * rows, 0.0);
    for (var y = 0; y < rows; y++) {
      final sy = ((y + 0.5) * height / rows).floor().clamp(0, height - 1);
      for (var x = 0; x < cols; x++) {
        final sx = ((x + 0.5) * width / cols).floor().clamp(0, width - 1);
        final idx = (sy * width + sx) * 4;
        final r = rgba[idx];
        final g = rgba[idx + 1];
        final b = rgba[idx + 2];
        lum[y * cols + x] = 0.299 * r + 0.587 * g + 0.114 * b;
      }
    }

    var high = 0;
    var low = 0;
    var bitIndex = 0;
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols - 1; x++) {
        final bit = lum[y * cols + x] < lum[y * cols + x + 1] ? 1 : 0;
        if (bitIndex < 32) {
          low = ((low << 1) | bit).toUnsigned(32);
        } else {
          high = ((high << 1) | bit).toUnsigned(32);
        }
        bitIndex++;
      }
    }
    return '${high.toUnsigned(32).toRadixString(16).padLeft(8, '0')}'
        '${low.toUnsigned(32).toRadixString(16).padLeft(8, '0')}';
  }

  static final RegExp _hex16 = RegExp(r'^[0-9a-fA-F]{16}$');

  /// Computes Hamming distance between two 16-char hex dHash strings.
  /// Rejects non-hex (including +/- signs) and degenerate all-zero blank hashes (BDK-R36-C9/C10).
  static int hammingDistance(String hexA, String hexB) {
    if (!_hex16.hasMatch(hexA) || !_hex16.hasMatch(hexB)) return 64;
    if (hexA == '0000000000000000' || hexB == '0000000000000000') {
      return 64;
    }
    final hiA = int.parse(hexA.substring(0, 8), radix: 16);
    final loA = int.parse(hexA.substring(8, 16), radix: 16);
    final hiB = int.parse(hexB.substring(0, 8), radix: 16);
    final loB = int.parse(hexB.substring(8, 16), radix: 16);
    return _popCount32(hiA ^ hiB) + _popCount32(loA ^ loB);
  }

  static int _popCount32(int v) {
    var x = v & 0xFFFFFFFF;
    var count = 0;
    while (x != 0) {
      x &= x - 1;
      count++;
    }
    return count;
  }

  /// Captures a [RenderRepaintBoundary] and computes its 64-bit dHash.
  static Future<String?> computeFromBoundary(
    RenderRepaintBoundary? boundary,
  ) async {
    if (boundary == null) return null;
    try {
      final image = await boundary.toImage(pixelRatio: 0.25);
      try {
        final byteData =
            await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (byteData == null) return null;
        return computeFromRgba(
          byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          ),
          image.width,
          image.height,
        );
      } finally {
        image.dispose();
      }
    } catch (err) {
      debugPrint('[BodockTbpPageDHash] computeFromBoundary failed: $err');
      return null;
    }
  }
}

/// Supported hotspot types (mirrors Boardest's `TbpHotspotOverlay`).
class BodockTbpHotspotMeta {
  static const List<(String id, String label, String emoji, Color color)>
      types = [
    ('url', '웹 링크', '🌐', Color(0xFF2EC4B6)),
    ('pdf', 'PDF 문서', '📄', Color(0xFF7F5AF0)),
    ('hwp', 'HWP 문서', '📝', Color(0xFF3B82F6)),
    ('ppt', 'PPT 자료', '📊', Color(0xFFF97316)),
    ('vid', '동영상', '🎬', Color(0xFFFF6B6B)),
    ('memo', '판서 메모', '✏️', Color(0xFFFACC15)),
  ];

  static (String id, String label, String emoji, Color color) resolve(
    String? type,
  ) {
    final normalized = (type ?? 'url').trim().toLowerCase();
    for (final entry in types) {
      if (entry.$1 == normalized) return entry;
    }
    if (normalized == 'video') return types[4];
    if (normalized == 'doc') return types[1];
    return types[0];
  }
}

/// A page bookmark inside a TBP textbook URL.
class BodockTbpBookmark {
  const BodockTbpBookmark({
    required this.page,
    required this.label,
    required this.createdAtMs,
  });

  final int page;
  final String label;
  final int createdAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'page': page,
        'label': label,
        'createdAtMs': createdAtMs,
      };

  static BodockTbpBookmark? fromJson(Map<String, dynamic> json) {
    final page = BodockTbpViewerStateData._stateIntValue(json['page']);
    if (page < 1) return null;
    final label = (json['label'] ?? '$page 쪽').toString().trim();
    final createdAtMs =
        BodockTbpViewerStateData._stateIntValue(json['createdAtMs']);
    return BodockTbpBookmark(
      page: page,
      label: label.isEmpty ? '$page 쪽' : label,
      createdAtMs: createdAtMs,
    );
  }
}

/// A BBplus / Boardest-style page hotspot / attached material (URL or file)
/// associated with a textbook page number, page hash (`dhash` / `pageHash`),
/// and optional relative pin coordinates (`rx`, `ry`).
class BodockTbpHotspot {
  const BodockTbpHotspot({
    required this.id,
    required this.page,
    required this.title,
    required this.url,
    this.pageHash,
    this.dhash,
    this.pageDhash64,
    this.rx,
    this.ry,
    this.type,
    this.icon,
    this.createdAtMs = 0,
  });

  final String id;
  final int page;
  final String? pageHash;
  final String? dhash;
  final String? pageDhash64;
  final double? rx;
  final double? ry;
  final String? type;
  final String? icon;
  final String title;
  final String url;
  final int createdAtMs;

  bool get hasPinPosition => rx != null && ry != null;

  bool matchesPage(
    int currentPage,
    String? currentHash, {
    String? currentPageDhash64,
  }) {
    final cur64 = currentPageDhash64?.trim();
    final hs64 = pageDhash64?.trim();
    if (cur64 != null &&
        cur64.length == 16 &&
        hs64 != null &&
        hs64.length == 16) {
      return BodockTbpPageDHash.hammingDistance(cur64, hs64) <= 6;
    }

    final cur = currentHash?.trim();
    final hasCur = cur != null && cur.isNotEmpty && cur != 'default';
    final d = dhash?.trim();
    if (d != null && d.isNotEmpty && hasCur) {
      if (d == cur) return true;
      if (d.length == 16 && cur.length == 16) {
        return BodockTbpDhashEngine.strictHex64HammingDistance(cur, d) <= 6;
      }
      return false;
    }

    final ph = pageHash?.trim();
    if (hasCur && ph != null && ph.isNotEmpty) {
      if (ph == cur) return true;
      if (ph.length == 16 && cur.length == 16) {
        return BodockTbpPageDHash.hammingDistance(cur, ph) <= 6;
      }
      return false;
    }

    if (page == currentPage) return true;
    return false;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'page': page,
        if (pageHash != null && pageHash!.isNotEmpty) 'pageHash': pageHash,
        if (dhash != null && dhash!.isNotEmpty) 'dhash': dhash,
        if (pageDhash64 != null && pageDhash64!.isNotEmpty)
          'pageDhash64': pageDhash64,
        if (rx != null) 'rx': rx,
        if (ry != null) 'ry': ry,
        if (type != null && type!.isNotEmpty) 'type': type,
        if (icon != null && icon!.isNotEmpty) 'icon': icon,
        'title': title,
        'url': url,
        'createdAtMs': createdAtMs,
      };

  static BodockTbpHotspot? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    final page = BodockTbpViewerStateData._stateIntValue(json['page'], fallback: 1);
    final title = (json['title'] ?? json['name'] ?? '').toString().trim();
    final url = (json['url'] ?? json['value'] ?? '').toString().trim();
    if (url.isEmpty) return null;
    final hash = json['pageHash']?.toString().trim();
    final dhash = json['dhash']?.toString().trim();
    final pageDhash64 = json['pageDhash64']?.toString().trim();
    final rx = BodockTbpViewerStateData._stateDoubleValue(json['rx']) ??
        BodockTbpViewerStateData._stateDoubleValue(json['x']);
    final ry = BodockTbpViewerStateData._stateDoubleValue(json['ry']) ??
        BodockTbpViewerStateData._stateDoubleValue(json['y']);
    final type = json['type']?.toString().trim();
    final icon = json['icon']?.toString().trim();
    final createdAtMs =
        BodockTbpViewerStateData._stateIntValue(json['createdAtMs']);
    final safePage = page < 1 ? 1 : page;
    final resolvedTitle = title.isEmpty ? '수업 자료' : title;
    final fallbackId = 'hs_${createdAtMs}_'
        '${BodockTbpAnnotationStore.stableUrlDigest('$safePage|$resolvedTitle|$url|${rx ?? ''}|${ry ?? ''}')}';
    return BodockTbpHotspot(
      id: id.isEmpty ? fallbackId : id,
      page: safePage,
      pageHash: (hash != null && hash.isNotEmpty) ? hash : null,
      dhash: (dhash != null && dhash.isNotEmpty) ? dhash : null,
      pageDhash64:
          (pageDhash64 != null && pageDhash64.isNotEmpty) ? pageDhash64 : null,
      rx: (rx != null && rx.isFinite) ? rx.clamp(0.0, 1.0) : null,
      ry: (ry != null && ry.isFinite) ? ry.clamp(0.0, 1.0) : null,
      type: (type != null && type.isNotEmpty) ? type : null,
      icon: (icon != null && icon.isNotEmpty) ? icon : null,
      title: title.isEmpty ? '수업 자료' : title,
      url: url,
      createdAtMs: createdAtMs,
    );
  }
}

/// Persisted annotation, bookmark, and hotspot state for a single TBP URL.
///
/// Backward-compatible with v1 (`currentPage`, `pages`, `bookmarks`, `hotspots`)
/// and v2 (`currentDhash`, `hashStrokes`), extended with Boardest per-class
/// annotation caches (`selectedClass`, `availableClasses`, `classHashStrokes`).
class BodockTbpViewerStateData {
  static const String defaultClassId = '기본';
  static const List<String> defaultClasses = <String>[
    '기본',
    '1반',
    '2반',
    '3반',
  ];

  const BodockTbpViewerStateData({
    this.currentPage = 1,
    this.currentDhash = '',
    this.currentPageDhash64 = '',
    this.selectedClass = defaultClassId,
    this.availableClasses = defaultClasses,
    this.pageStrokesJson = const <int, String>{},
    this.hashStrokesJson = const <String, String>{},
    this.classHashStrokesJson = const <String, String>{},
    this.pageDhashStrokesJson = const <String, String>{},
    this.bookmarks = const <BodockTbpBookmark>[],
    this.hotspots = const <BodockTbpHotspot>[],
    this.pageTurnMode,
  });

  final int currentPage;
  final String currentDhash;
  final String currentPageDhash64;
  final String selectedClass;
  final List<String> availableClasses;
  final Map<int, String> pageStrokesJson;
  final Map<String, String> hashStrokesJson;
  final Map<String, String> classHashStrokesJson;
  final Map<String, String> pageDhashStrokesJson;
  final List<BodockTbpBookmark> bookmarks;
  final List<BodockTbpHotspot> hotspots;
  final String? pageTurnMode;

  /// Resolves a 64-bit perceptual dHash against stored [pageDhashStrokesJson].
  /// - Hamming <= 6: match (`status = 'exact'` or `'hamming'`, returns stroke JSON).
  /// - Hamming 7..18: near candidate (`status = 'near'`, returns null — no auto-migration).
  /// - Hamming > 18 or invalid: no match (`status = 'none'`, returns null).
  static ({String status, int distance, String? strokesJson})
      resolvePageDhashMatch(
    String currentPageDhash64,
    Map<String, String> pageDhashStrokesJson,
  ) {
    final cur = currentPageDhash64.trim();
    if (cur.length != 16 || pageDhashStrokesJson.isEmpty) {
      return (status: 'none', distance: 64, strokesJson: null);
    }
    final exact = pageDhashStrokesJson[cur];
    if (exact != null && exact.trim().isNotEmpty) {
      return (status: 'exact', distance: 0, strokesJson: exact);
    }
    String? bestJson;
    var bestDist = 65;
    for (final entry in pageDhashStrokesJson.entries) {
      final key = entry.key.trim();
      if (key.length != 16 || entry.value.trim().isEmpty) continue;
      final d = BodockTbpPageDHash.hammingDistance(cur, key);
      if (d < bestDist) {
        bestDist = d;
        bestJson = entry.value;
      }
    }
    if (bestDist <= 6 && bestJson != null) {
      return (status: 'hamming', distance: bestDist, strokesJson: bestJson);
    }
    if (bestDist <= 18) {
      return (status: 'near', distance: bestDist, strokesJson: null);
    }
    return (status: 'none', distance: bestDist, strokesJson: null);
  }

  static String normalizeClassId(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty || trimmed == '전체') return defaultClassId;
    return trimmed;
  }

  static String classCacheKey(String? classId, String dHash) {
    final safeClass = normalizeClassId(classId);
    final safeHash = dHash.trim().isEmpty ? 'default' : dHash.trim();
    return '$safeClass::$safeHash';
  }

  /// Mirrors Boardest `TbpStorageService.getPenFileName`.
  static String penFileName(String? classId, String dHash) {
    final rawClass = normalizeClassId(classId);
    final safeHash = dHash.trim().isEmpty ? 'default' : dHash.trim();
    if (rawClass == defaultClassId) {
      return '기본_$safeHash.pen';
    }
    if (rawClass.startsWith('[') && rawClass.endsWith(']')) {
      return '$rawClass$safeHash.pen';
    }
    return '[$rawClass]$safeHash.pen';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'currentPage': currentPage,
        if (currentDhash.isNotEmpty) 'currentDhash': currentDhash,
        if (currentPageDhash64.isNotEmpty)
          'currentPageDhash64': currentPageDhash64,
        'selectedClass': normalizeClassId(selectedClass),
        'availableClasses': availableClasses,
        'pages': <String, dynamic>{
          for (final entry in pageStrokesJson.entries)
            '${entry.key}': entry.value,
        },
        if (hashStrokesJson.isNotEmpty) 'hashStrokes': hashStrokesJson,
        if (classHashStrokesJson.isNotEmpty)
          'classHashStrokes': classHashStrokesJson,
        if (pageDhashStrokesJson.isNotEmpty)
          'pageDhashStrokes': pageDhashStrokesJson,
        'bookmarks': bookmarks.map((b) => b.toJson()).toList(growable: false),
        'hotspots': hotspots.map((h) => h.toJson()).toList(growable: false),
        if (pageTurnMode != null && pageTurnMode!.isNotEmpty)
          'pageTurnMode': pageTurnMode,
      };

  /// BDK-R54-02: persisted TBP annotation JSON can hold numeric strings or
  /// corrupt values (legacy versions / manual edits). Parse defensively so a
  /// single bad field never throws out of [fromJson] and makes
  /// [BodockTbpAnnotationStore.load] discard the whole saved state.
  static int _stateIntValue(dynamic raw, {int fallback = 0}) {
    if (raw is int) return raw;
    if (raw is num) return raw.isFinite ? raw.toInt() : fallback;
    if (raw is String) {
      final trimmed = raw.trim();
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return asInt;
      final asDouble = double.tryParse(trimmed);
      if (asDouble != null && asDouble.isFinite) return asDouble.toInt();
    }
    return fallback;
  }

  static double? _stateDoubleValue(dynamic raw) {
    if (raw is num) return raw.isFinite ? raw.toDouble() : null;
    if (raw is String) {
      final parsed = double.tryParse(raw.trim());
      return (parsed != null && parsed.isFinite) ? parsed : null;
    }
    return null;
  }

  factory BodockTbpViewerStateData.fromJson(Map<String, dynamic> json) {
    final page =
        _stateIntValue(json['currentPage'], fallback: 1).clamp(1, 9999);
    final currentDhash = (json['currentDhash'] ?? '').toString().trim();
    final currentPageDhash64 =
        (json['currentPageDhash64'] ?? '').toString().trim();
    final selectedClass = normalizeClassId(json['selectedClass']?.toString());

    final classSet = <String>{...defaultClasses, selectedClass};
    final rawClasses = json['availableClasses'];
    if (rawClasses is List) {
      for (final item in rawClasses) {
        final name = item?.toString().trim() ?? '';
        if (name.isNotEmpty) classSet.add(name);
      }
    }

    final pagesOut = <int, String>{};
    final rawPages = json['pages'];
    if (rawPages is Map) {
      for (final entry in rawPages.entries) {
        final p = int.tryParse(entry.key.toString());
        if (p != null && p >= 1 && entry.value != null) {
          pagesOut[p] = entry.value.toString();
        }
      }
    }
    final hashStrokesOut = <String, String>{};
    final rawHashStrokes = json['hashStrokes'];
    if (rawHashStrokes is Map) {
      for (final entry in rawHashStrokes.entries) {
        final k = entry.key.toString().trim();
        if (k.isNotEmpty && entry.value != null) {
          hashStrokesOut[k] = entry.value.toString();
        }
      }
    }
    final classHashStrokesOut = <String, String>{};
    final rawClassHashStrokes = json['classHashStrokes'];
    if (rawClassHashStrokes is Map) {
      for (final entry in rawClassHashStrokes.entries) {
        final k = entry.key.toString().trim();
        if (k.isNotEmpty && entry.value != null) {
          classHashStrokesOut[k] = entry.value.toString();
        }
      }
    }
    final pageDhashStrokesOut = <String, String>{};
    final rawPageDhashStrokes = json['pageDhashStrokes'];
    if (rawPageDhashStrokes is Map) {
      for (final entry in rawPageDhashStrokes.entries) {
        final k = entry.key.toString().trim();
        if (k.isNotEmpty && entry.value != null) {
          pageDhashStrokesOut[k] = entry.value.toString();
        }
      }
    }
    final bookmarkByPage = <int, BodockTbpBookmark>{};
    final rawBookmarks = json['bookmarks'];
    if (rawBookmarks is List) {
      for (final item in rawBookmarks) {
        if (item is Map) {
          final parsed =
              BodockTbpBookmark.fromJson(Map<String, dynamic>.from(item));
          if (parsed != null) {
            final existing = bookmarkByPage[parsed.page];
            if (existing == null || parsed.createdAtMs >= existing.createdAtMs) {
              bookmarkByPage[parsed.page] = parsed;
            }
          }
        }
      }
    }
    final bookmarksOut = bookmarkByPage.values.toList()
      ..sort((a, b) => a.page.compareTo(b.page));

    final hotspotsOut = <BodockTbpHotspot>[];
    final seenHotspotIds = <String>{};
    final rawHotspots = json['hotspots'];
    if (rawHotspots is List) {
      for (final item in rawHotspots) {
        if (item is Map) {
          final parsed =
              BodockTbpHotspot.fromJson(Map<String, dynamic>.from(item));
          if (parsed != null && seenHotspotIds.add(parsed.id)) {
            hotspotsOut.add(parsed);
          }
        }
      }
    }

    return BodockTbpViewerStateData(
      currentPage: page,
      currentDhash: currentDhash,
      currentPageDhash64: currentPageDhash64,
      selectedClass: selectedClass,
      availableClasses: classSet.toList(),
      pageStrokesJson: pagesOut,
      hashStrokesJson: hashStrokesOut,
      classHashStrokesJson: classHashStrokesOut,
      pageDhashStrokesJson: pageDhashStrokesOut,
      bookmarks: bookmarksOut,
      hotspots: hotspotsOut,
      pageTurnMode: BodockTbpPageTurnMode.normalize(
        json['pageTurnMode']?.toString(),
      ),
    );
  }

  /// Merges [local] and [cloud] TBP viewer states without losing hotspots,
  /// bookmarks, or per-class/per-page strokes across teacher -> classroom sync.
  static BodockTbpViewerStateData mergeWithCloud(
    BodockTbpViewerStateData local,
    BodockTbpViewerStateData cloud,
  ) {
    final hotspotById = <String, BodockTbpHotspot>{
      for (final h in cloud.hotspots) h.id: h,
    };
    for (final h in local.hotspots) {
      final existing = hotspotById[h.id];
      if (existing == null || h.createdAtMs >= existing.createdAtMs) {
        hotspotById[h.id] = h;
      }
    }
    final bookmarkByPage = <int, BodockTbpBookmark>{};
    for (final b in cloud.bookmarks) {
      final existing = bookmarkByPage[b.page];
      if (existing == null || b.createdAtMs >= existing.createdAtMs) {
        bookmarkByPage[b.page] = b;
      }
    }
    for (final b in local.bookmarks) {
      final existing = bookmarkByPage[b.page];
      if (existing == null || b.createdAtMs >= existing.createdAtMs) {
        bookmarkByPage[b.page] = b;
      }
    }
    final mergedBookmarks = bookmarkByPage.values.toList()
      ..sort((a, b) => a.page.compareTo(b.page));
    final mergedClasses = <String>{
      ...defaultClasses,
      ...local.availableClasses,
      ...cloud.availableClasses,
      local.selectedClass,
      cloud.selectedClass,
    }.toList(growable: false);
    return BodockTbpViewerStateData(
      currentPage: local.currentPage > 1 ? local.currentPage : cloud.currentPage,
      currentDhash:
          local.currentDhash.isNotEmpty ? local.currentDhash : cloud.currentDhash,
      currentPageDhash64: local.currentPageDhash64.isNotEmpty
          ? local.currentPageDhash64
          : cloud.currentPageDhash64,
      selectedClass: local.selectedClass != defaultClassId
          ? local.selectedClass
          : cloud.selectedClass,
      availableClasses: mergedClasses,
      pageStrokesJson: <int, String>{
        ...cloud.pageStrokesJson,
        ...local.pageStrokesJson,
      },
      hashStrokesJson: <String, String>{
        ...cloud.hashStrokesJson,
        ...local.hashStrokesJson,
      },
      classHashStrokesJson: <String, String>{
        ...cloud.classHashStrokesJson,
        ...local.classHashStrokesJson,
      },
      pageDhashStrokesJson: <String, String>{
        ...cloud.pageDhashStrokesJson,
        ...local.pageDhashStrokesJson,
      },
      bookmarks: List<BodockTbpBookmark>.unmodifiable(mergedBookmarks),
      hotspots: hotspotById.values.toList(growable: false),
      pageTurnMode: local.pageTurnMode ?? cloud.pageTurnMode,
    );
  }
}

/// SharedPreferences store for per-URL, per-page/hash TBP annotations,
/// bookmarks, and BBplus hotspots.
class BodockTbpAnnotationStore {
  static int _imul32(int a, int b) {
    final aLo = a & 0xFFFF;
    final aHi = (a >>> 16) & 0xFFFF;
    final bLo = b & 0xFFFF;
    final bHi = (b >>> 16) & 0xFFFF;
    return (aLo * bLo + (((aHi * bLo + aLo * bHi) & 0xFFFF) << 16)) & 0xFFFFFFFF;
  }

  static String stableUrlDigest(String url) {
    var hash = 0x811c9dc5;
    for (final unit in url.trim().codeUnits) {
      hash ^= unit;
      hash = _imul32(hash, 0x01000193);
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static String storageKeyForUrl(String url) =>
      'bodock_tbp_state_v1_${stableUrlDigest(url)}';

  static Future<BodockTbpViewerStateData> load(String url) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKeyForUrl(url));
      if (raw == null || raw.trim().isEmpty) {
        return const BodockTbpViewerStateData();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return BodockTbpViewerStateData.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (err) {
      debugPrint(
        '[BodockTbpViewer] state load failed: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
    return const BodockTbpViewerStateData();
  }

  static Future<void> save(String url, BodockTbpViewerStateData data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKeyForUrl(url), jsonEncode(data.toJson()));
    } catch (err) {
      debugPrint(
        '[BodockTbpViewer] state save failed: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
  }
}

/// Notice dialog shown on Web (`kIsWeb == true`) where the desktop-only
/// embedded TBP textbook viewer & pen overlay are disabled.
class BodockTbpWebBlockedDialog extends StatelessWidget {
  const BodockTbpWebBlockedDialog({
    super.key,
    required this.title,
    required this.url,
    required this.onOpenExternal,
  });

  final String title;
  final String url;
  final Future<void> Function() onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final validUrl = BodockTbpLink.isValidTbpUrl(url);
    return AlertDialog(
      key: const Key('bodock_tbp_web_blocked_dialog'),
      title: Row(
        children: [
          const Icon(Icons.desktop_windows_rounded, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '데스크탑 앱 전용 기능',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          const Text(
            'TBP 스마트 교과서 뷰어 및 판서 오버레이는 데스크탑 앱(Windows / macOS) 전용입니다. 웹 브라우저에서는 원본 URL을 새 탭에서 열 수 있습니다.',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 10),
          SelectableText(
            url,
            key: const Key('bodock_tbp_viewer_url'),
            style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
          ),
        ],
      ),
      actions: [
        if (validUrl)
          FilledButton.icon(
            key: const Key('bodock_tbp_open_external_button'),
            onPressed: onOpenExternal,
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('새 탭에서 원본 URL 열기'),
          ),
        TextButton(
          key: const Key('bodock_tbp_close_button'),
          onPressed: () {
            final route = ModalRoute.of(context);
            if (route != null && route.isActive) {
              if (route.isCurrent && (route.navigator?.canPop() ?? false)) {
                route.navigator!.pop();
              } else {
                route.navigator?.removeRoute(route);
              }
            }
          },
          child: const Text('닫기'),
        ),
      ],
    );
  }
}

/// Desktop-only full-featured TBP smart textbook viewer dialog with:
/// - Vertical BBSidebar-style annotation toolbar (Pen / Highlighter / Laser / Eraser)
/// - 3-mode input system (`pen` / `touch` / `smart` 500ms long-press pass-through + DOM click injection)
/// - Transparent pen overlay (`BodockNativePenEngine`) with `PenMode.laser` glowing spotlight
/// - Boardest-ported JS page tracking engine (`BodockTbpDhashEngine`)
/// - Per-class annotation cache (`classId::dHash`) and top class selector (`_buildClassSelector`)
/// - Local `.tbp` / `.bsttbp` package (`info.json` `webUrl`) & `downloadRequest` interception
/// - Left/Right 44×74 touch page-turn buttons, keyboard shortcuts (P/H/L/E/Ctrl+Z/Ctrl+S), and toast feedback
/// - Relative-coordinate (rx, ry) hotspot pin overlay with right-click modal
/// - Fullscreen toggle, PNG composite capture, and 1536px zoom lock
class BodockTbpViewerDialog extends StatefulWidget {
  /// Optional test hook to simulate `kIsWeb == true` for TBP web-blocking tests.
  static bool? debugForceWebTbpBlock;

  const BodockTbpViewerDialog({
    super.key,
    required this.title,
    required this.url,
    required this.onOpenExternal,
    this.onOpenHotspotUrl,
    this.onOpenDownloadedFile,
    this.onCloudSave,
    this.onCloudLoad,
    this.packagePath,
    this.tbpFolderPath,
    this.initialPageTurnMode,
    this.httpClient,
    this.penController,
    this.webViewController,
    this.dhashEngine,
    this.storageService,
    this.blankScreenWatchdogTimeout = const Duration(seconds: 12),
    this.blankScreenPollInterval = const Duration(seconds: 1),
    this.enableBlankScreenWatchdog = true,
    this.forceBlankScreenWatchdogForTest = false,
  });

  final String title;
  final String url;
  final Future<void> Function() onOpenExternal;
  final Future<void> Function(String url)? onOpenHotspotUrl;
  final Future<void> Function(String filePath, String filename)?
      onOpenDownloadedFile;
  final Future<void> Function(
    String storageKeyUrl,
    Map<String, dynamic> stateJson,
  )? onCloudSave;
  final Future<Map<String, dynamic>?> Function(String storageKeyUrl)?
      onCloudLoad;
  final String? packagePath;
  final String? tbpFolderPath;
  final String? initialPageTurnMode;
  final http.Client? httpClient;
  final BodockPenController? penController;
  final BodockNativeWebViewController? webViewController;
  final BodockTbpDhashEngine? dhashEngine;
  final BodockTbpStorageService? storageService;
  final Duration blankScreenWatchdogTimeout;
  final Duration blankScreenPollInterval;
  final bool enableBlankScreenWatchdog;
  final bool forceBlankScreenWatchdogForTest;

  @override
  State<BodockTbpViewerDialog> createState() => _BodockTbpViewerDialogState();
}

enum _TbpCtxAction { addHotspot, addInkNote, editHotspot, deleteHotspot }

class _BodockTbpViewerDialogState extends State<BodockTbpViewerDialog> {
  static const Duration _smartLongPressDuration = Duration(milliseconds: 500);
  static const Duration _toastDuration = Duration(milliseconds: 1400);

  static const List<(String label, int value)> _palette = [
    ('검정', 0xFF1E293B),
    ('빨강', 0xFFEF4444),
    ('파랑', 0xFF2563EB),
    ('초록', 0xFF16A34A),
    ('노랑', 0xFFEAB308),
    ('주황', 0xFFF97316),
    ('보라', 0xFF9333EA),
  ];

  static const List<(String label, double width)> _widths = [
    ('가는', 2.5),
    ('보통', 5.0),
    ('굵은', 9.0),
  ];

  late final BodockPenController _penController;
  late final bool _ownsPenController;
  late final BodockNativeWebViewController _webViewController;
  late final bool _ownsWebViewController;
  late final BodockTbpDhashEngine _dhashEngine;
  late final bool _ownsDhashEngine;
  final GlobalKey _captureKey = GlobalKey();
  final GlobalKey _surfaceKey = GlobalKey();
  final GlobalKey _pageOnlyKey = GlobalKey();
  Size _surfaceSize = Size.zero;
  final FocusNode _keyboardFocus = FocusNode();
  final TextEditingController _pageJumpController = TextEditingController();
  final FocusNode _pageJumpFocusNode = FocusNode();
  String _pageJumpDraft = '';
  int? _totalPages;
  bool _isClosing = false;
  int _subModalOpenCount = 0;
  int _hotspotIdCounter = 0;
  double? _lastSurfacePointerRx;
  double? _lastSurfacePointerRy;
  int _lastSurfacePointerAtMs = 0;

  void _recordSurfacePointer(Offset localPos, double surfW, double surfH) {
    if (surfW <= 0 || surfH <= 0) return;
    final rx = (localPos.dx / surfW).clamp(0.0, 1.0);
    final ry = (localPos.dy / surfH).clamp(0.0, 1.0);
    if (rx > 0.0 || ry > 0.0) {
      _lastSurfacePointerRx = rx;
      _lastSurfacePointerRy = ry;
      _lastSurfacePointerAtMs = DateTime.now().millisecondsSinceEpoch;
    }
  }
  bool _webViewPageLoaded = false;
  bool _webViewContentReady = false;
  bool _webViewBlankTimedOut = false;
  bool _webViewError = false;
  bool _autoRetriedOnce = false;
  int _webViewReloadNonce = 0;
  Timer? _readinessWatchdogTimer;
  Timer? _readinessPollTimer;
  bool _readinessProbeInFlight = false;
  Object? _modalOverlayToken;
  DateTime? _lastReclaimFocusAt;
  final List<Timer> _postJumpCheckTimers = <Timer>[];
  final FocusNode _pageJumpGoFocusNode = FocusNode(canRequestFocus: false);

  late String _resolvedUrl;
  late String _resolvedTitle;
  String _tbpFolderPath = '';
  String _pageTurnMode = BodockTbpPageTurnMode.arrow;
  bool _pageTurnModeManualOverride = false;
  bool _resolvingPackage = false;
  String? _packageError;

  BodockTbpStorageService get _storage =>
      widget.storageService ?? BodockTbpStorageService.instance;

  int _currentPage = 1;
  int? _pendingNavDelta;
  DateTime? _pendingNavAt;
  String _currentDhash = '';
  String _currentPageDhash64 = '';
  Timer? _pageDhashDebounce;
  String _selectedClass = BodockTbpViewerStateData.defaultClassId;
  List<String> _availableClasses =
      List<String>.from(BodockTbpViewerStateData.defaultClasses);
  static const int _maxCachedStrokePages = 32;
  // 0ms instant in-memory LRU cache keyed by '$classId::$dHash'
  final Map<String, List<BodockPenStroke>> _pageStrokesMemory =
      <String, List<BodockPenStroke>>{};

  void _cachePageStrokesLru(String key, List<BodockPenStroke> strokes) {
    _pageStrokesMemory.remove(key);
    if (strokes.isEmpty) return;
    _pageStrokesMemory[key] = strokes;
    while (_pageStrokesMemory.length > _maxCachedStrokePages) {
      _pageStrokesMemory.remove(_pageStrokesMemory.keys.first);
    }
  }
  Map<int, String> _pageStrokesJson = <int, String>{};
  Map<String, String> _hashStrokesJson = <String, String>{};
  Map<String, String> _classHashStrokesJson = <String, String>{};
  Map<String, String> _pageDhashStrokesJson = <String, String>{};
  List<BodockTbpBookmark> _bookmarks = <BodockTbpBookmark>[];
  List<BodockTbpHotspot> _hotspots = <BodockTbpHotspot>[];
  bool _isFullscreen = false;
  bool _isSwitchingPage = false;
  int _lastStrokeCount = 0;
  double _lastAppliedZoom = -1.0;

  // 3-mode input state (pen / touch / smart with 500ms long-press pass-through)
  BodockTbpInputMode _inputMode = BodockTbpInputMode.touch;
  bool _longPressActive = false;
  Offset? _smartDownPosition;
  Timer? _longPressTimer;

  // Laser pointer fade-glow state
  Offset? _laserPosition;
  bool _laserVisible = false;
  Timer? _laserFadeTimer;

  // Toast feedback state
  String _feedbackMessage = '';
  Timer? _feedbackTimer;

  String get _storageKeyUrl =>
      _resolvedUrl.isNotEmpty ? _resolvedUrl : widget.url;

  String get _effectiveHashKey => _currentDhash.trim().isNotEmpty
      ? _currentDhash.trim()
      : 'page_$_currentPage';

  String get _currentClassCacheKey =>
      BodockTbpViewerStateData.classCacheKey(_selectedClass, _effectiveHashKey);

  @override
  void initState() {
    super.initState();
    _resolvedTitle = widget.title;
    _resolvedUrl = widget.url.trim();
    _tbpFolderPath = (widget.tbpFolderPath ?? '').trim();
    final explicitTurnMode =
        BodockTbpPageTurnMode.normalize(widget.initialPageTurnMode);
    _pageTurnModeManualOverride = explicitTurnMode != null;
    _pageTurnMode = BodockTbpPageTurnMode.resolve(
      explicitMode: explicitTurnMode,
      url: _resolvedUrl,
    );

    _ownsPenController = widget.penController == null;
    _penController = widget.penController ?? BodockPenController();
    // Default mode is textbook interaction mode (touch / passThrough = true).
    _inputMode = BodockTbpInputMode.touch;
    _penController.passThrough = true;
    _penController.laserMode = false;
    _penController.strokeWidth = _widths[1].$2;
    _penController.addListener(_onPenChanged);

    _ownsWebViewController = widget.webViewController == null;
    _webViewController =
        widget.webViewController ?? BodockNativeWebViewController();

    _ownsDhashEngine = widget.dhashEngine == null;
    _dhashEngine = widget.dhashEngine ??
        BodockTbpDhashEngine(
          onDhashChanged: _onDhashDetected,
          onWebContextMenu: (rx, ry) {
            if (!mounted) return;
            unawaited(_showTbpContextMenu(rx: rx, ry: ry));
          },
          onNavigationRequested: (isNext) {
            if (!mounted) return;
            unawaited(_onNavButtonPressed(isNext));
          },
          onDownloadRequested: (downloadUrl, filename) {
            if (!mounted) return;
            unawaited(_handleDownloadRequest(downloadUrl, filename));
          },
        );
    _modalOverlayToken = BodockModalOverlayRegistry.instance.acquire();
    _webViewController.onJsMessage = _onWebViewJsMessage;
    _pageJumpFocusNode.addListener(_onPageJumpFocusChanged);
    if (!kIsWeb) {
      _dhashEngine.attachController(_webViewController);
      _startBlankScreenWatchdog();
    }

    final pkgCandidate = (widget.packagePath ?? '').trim().isNotEmpty
        ? widget.packagePath!.trim()
        : (BodockTbpDownloadInterceptor.isPackagePath(widget.url)
            ? widget.url.trim()
            : '');
    if (pkgCandidate.isNotEmpty) {
      _resolvingPackage = true;
      unawaited(_resolvePackageAndRestore(pkgCandidate));
    } else {
      unawaited(_restoreState());
    }
  }

  Future<void> _resolvePackageAndRestore(String pkgPath) async {
    final info = await BodockTbpDownloadInterceptor.loadPackageInfo(pkgPath);
    if (!mounted) return;
    if (info != null && BodockTbpLink.isValidTbpUrl(info.webUrl)) {
      setState(() {
        _resolvedUrl = info.webUrl;
        if (info.title != null &&
            info.title!.isNotEmpty &&
            widget.title.trim().isEmpty) {
          _resolvedTitle = info.title!;
        }
        if (_tbpFolderPath.isEmpty) {
          _tbpFolderPath = info.folderPath;
        }
        _pageTurnMode = BodockTbpPageTurnMode.resolve(
          explicitMode: _pageTurnModeManualOverride ? _pageTurnMode : null,
          metadata: info.metadata,
          url: info.webUrl,
        );
        _resolvingPackage = false;
        _packageError = null;
      });
      _showFeedback('📦 TBP 패키지 로드 완료 (info.json webUrl)');
      await _restoreState();
    } else {
      setState(() {
        _resolvingPackage = false;
        if (!BodockTbpLink.isValidTbpUrl(_resolvedUrl)) {
          _packageError = 'TBP 패키지 내 info.json(webUrl) 설정을 찾을 수 없습니다.';
        }
      });
      if (BodockTbpLink.isValidTbpUrl(_resolvedUrl)) {
        await _restoreState();
      }
    }
  }

  @override
  void dispose() {
    _subModalOpenCount = 0;
    _longPressTimer?.cancel();
    _laserFadeTimer?.cancel();
    _feedbackTimer?.cancel();
    _pageDhashDebounce?.cancel();
    _cancelBlankScreenWatchdog();
    for (final t in _postJumpCheckTimers) {
      t.cancel();
    }
    _postJumpCheckTimers.clear();
    _keyboardFocus.dispose();
    _pageJumpController.dispose();
    _pageJumpFocusNode.removeListener(_onPageJumpFocusChanged);
    _pageJumpFocusNode.dispose();
    _pageJumpGoFocusNode.dispose();
    _penController.removeListener(_onPenChanged);
    if (_webViewController.onJsMessage == _onWebViewJsMessage) {
      _webViewController.onJsMessage = null;
    }
    if (!_isClosing) {
      unawaited(_saveCurrentState());
    }
    if (_ownsDhashEngine) {
      _dhashEngine.dispose();
    }
    if (_ownsWebViewController) {
      _webViewController.dispose();
    }
    _pageStrokesMemory.clear();
    if (_ownsPenController) {
      _penController.dispose();
    }
    final overlayToken = _modalOverlayToken;
    _modalOverlayToken = null;
    if (overlayToken != null) {
      BodockModalOverlayRegistry.instance.release(
        overlayToken,
        deferThroughCurrentFrame: true,
      );
    }
    super.dispose();
  }

  void _showFeedback(String message) {
    _feedbackTimer?.cancel();
    if (!mounted) return;
    setState(() => _feedbackMessage = message);
    _feedbackTimer = Timer(_toastDuration, () {
      if (mounted) {
        setState(() => _feedbackMessage = '');
      }
    });
  }

  void _syncPenPassThrough() {
    if (_penController.laserMode) {
      _penController.passThrough = true;
      return;
    }
    switch (_inputMode) {
      case BodockTbpInputMode.pen:
        _penController.passThrough = false;
        break;
      case BodockTbpInputMode.touch:
        _penController.passThrough = true;
        break;
      case BodockTbpInputMode.smart:
        _penController.passThrough = _longPressActive;
        break;
    }
  }

  void _setInputMode(BodockTbpInputMode mode, {bool announce = true}) {
    _longPressTimer?.cancel();
    setState(() {
      _inputMode = mode;
      _longPressActive = false;
      if (mode != BodockTbpInputMode.pen && _penController.laserMode) {
        _penController.laserMode = false;
        _laserVisible = false;
      }
      _syncPenPassThrough();
    });
    if (!announce) return;
    switch (mode) {
      case BodockTbpInputMode.pen:
        _showFeedback('✏️ 펜 모드 (판서 활성)');
        break;
      case BodockTbpInputMode.touch:
        _showFeedback('👆 터치 모드 (교과서 조작 통과)');
        break;
      case BodockTbpInputMode.smart:
        _showFeedback('✨ 스마트 모드 (500ms 길게누르기 시 통과)');
        break;
    }
  }

  void _onSmartPointerDown(PointerDownEvent event) {
    if (_inputMode != BodockTbpInputMode.smart || _penController.laserMode) {
      return;
    }
    _smartDownPosition = event.localPosition;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(_smartLongPressDuration, () {
      if (!mounted || _inputMode != BodockTbpInputMode.smart) return;
      final clickPos = _smartDownPosition ?? event.localPosition;
      setState(() {
        _longPressActive = true;
        _syncPenPassThrough();
      });
      _showFeedback('👆 길게누르기: 터치 통과 & DOM 클릭 주입');
      unawaited(_injectDomClick(clickPos));
    });
  }

  void _onSmartPointerMove(PointerMoveEvent event) {
    if (_inputMode != BodockTbpInputMode.smart || _longPressActive) return;
    final start = _smartDownPosition;
    if (start != null && (event.localPosition - start).distance > 12.0) {
      // User is actively drawing a stroke -> cancel long-press pass-through.
      _longPressTimer?.cancel();
    }
  }

  void _onSmartPointerUp() {
    _longPressTimer?.cancel();
    _smartDownPosition = null;
    if (_longPressActive) {
      if (mounted) {
        setState(() {
          _longPressActive = false;
          _syncPenPassThrough();
        });
      } else {
        _longPressActive = false;
      }
    }
  }

  Future<void> _injectDomClick(Offset localPos) async {
    final script =
        BodockTbpDhashEngine.buildDomClickScript(localPos.dx, localPos.dy);
    await _webViewController.evaluateJavascript(script);
  }

  void _showLaserAt(
    Offset localPos, {
    Duration fadeAfter = const Duration(milliseconds: 600),
  }) {
    if (!_penController.laserMode) return;
    setState(() {
      _laserPosition = localPos;
      _laserVisible = true;
    });
    _laserFadeTimer?.cancel();
    _laserFadeTimer = Timer(fadeAfter, () {
      if (mounted) {
        setState(() => _laserVisible = false);
      }
    });
  }

  void _onPenChanged() {
    if (_isSwitchingPage) return;
    final count = _penController.strokes.length;
    if (count != _lastStrokeCount) {
      _lastStrokeCount = count;
      unawaited(_saveCurrentState());
    }
    if (mounted) setState(() {});
  }

  Future<void> _restoreState() async {
    var restored = await BodockTbpAnnotationStore.load(_storageKeyUrl);
    final cloudLoader = widget.onCloudLoad;
    if (cloudLoader != null) {
      try {
        final cloudJson = await cloudLoader(_storageKeyUrl);
        if (cloudJson != null && cloudJson.isNotEmpty) {
          final cloudState = BodockTbpViewerStateData.fromJson(cloudJson);
          restored = BodockTbpViewerStateData.mergeWithCloud(
            restored,
            cloudState,
          );
          await BodockTbpAnnotationStore.save(_storageKeyUrl, restored);
        }
      } catch (err) {
        debugPrint('[BodockTbpViewerDialog] cloud load fallback: $err');
      }
    }
    if (!mounted) return;
    _isSwitchingPage = true;
    try {
      _currentPage = restored.currentPage;
      _currentDhash = restored.currentDhash;
      _currentPageDhash64 = restored.currentPageDhash64;
      _selectedClass =
          BodockTbpViewerStateData.normalizeClassId(restored.selectedClass);
      final mergedClasses = <String>{
        ...BodockTbpViewerStateData.defaultClasses,
        ...restored.availableClasses,
        _selectedClass,
      };
      _availableClasses = mergedClasses.toList();
      _pageStrokesJson = Map<int, String>.from(restored.pageStrokesJson);
      _hashStrokesJson = Map<String, String>.from(restored.hashStrokesJson);
      _classHashStrokesJson =
          Map<String, String>.from(restored.classHashStrokesJson);
      _pageDhashStrokesJson =
          Map<String, String>.from(restored.pageDhashStrokesJson);
      _bookmarks = List<BodockTbpBookmark>.from(restored.bookmarks);
      _hotspots = List<BodockTbpHotspot>.from(restored.hotspots);
      if (!_pageTurnModeManualOverride && restored.pageTurnMode != null) {
        _pageTurnMode = restored.pageTurnMode!;
      }
      _dhashEngine.registerKnownHashes(_hashStrokesJson.keys);
      _dhashEngine.registerKnownHashes(
        _hotspots.map((h) => h.dhash ?? h.pageHash ?? ''),
      );
      _loadStrokesForCurrentState();
    } finally {
      _isSwitchingPage = false;
    }
    if (_tbpFolderPath.isNotEmpty) {
      await _loadDiskPackageStateForCurrentHash();
    }
    if (mounted) setState(() {});
  }

  void _loadStrokesForCurrentState({bool allowPageFallback = true}) {
    final prevSwitching = _isSwitchingPage;
    _isSwitchingPage = true;
    try {
      final memKey = _currentClassCacheKey;
      final memStrokes = _pageStrokesMemory.remove(memKey);
      if (memStrokes != null) {
        // Refresh LRU recency on hit so recently viewed pages stay cached.
        _pageStrokesMemory[memKey] = memStrokes;
        final encoded = jsonEncode(
          memStrokes.map((s) => s.toJson()).toList(growable: false),
        );
        _penController.importJson(encoded);
        _lastStrokeCount = _penController.strokes.length;
        return;
      }

      final isDefaultClass =
          _selectedClass == BodockTbpViewerStateData.defaultClassId;
      String? raw;

      // 1) 64-bit perceptual pageDhash64 exact / Hamming <= 6 match
      if (_currentPageDhash64.length == 16 && isDefaultClass) {
        final match = BodockTbpViewerStateData.resolvePageDhashMatch(
          _currentPageDhash64,
          _pageDhashStrokesJson,
        );
        if (match.strokesJson != null && match.strokesJson!.trim().isNotEmpty) {
          raw = match.strokesJson;
        }
      }

      // 2) Fallback to classHash -> hash -> page (backward compatibility; near candidates 7..18 do not auto-migrate)
      raw ??= _classHashStrokesJson[memKey];
      if ((raw == null || raw.trim().isEmpty) && isDefaultClass) {
        if (_currentDhash.isNotEmpty) {
          raw = _hashStrokesJson[_currentDhash];
        }
        if ((raw == null || raw.trim().isEmpty) && allowPageFallback) {
          raw = _pageStrokesJson[_currentPage];
        }
      }

      if (raw != null && raw.trim().isNotEmpty) {
        try {
          _penController.importNormalizedJson(raw, _surfaceSize);
          _cachePageStrokesLru(memKey, List<BodockPenStroke>.from(_penController.strokes));
          _lastStrokeCount = _penController.strokes.length;
          return;
        } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }
      }
      _penController.clear();
      _cachePageStrokesLru(memKey, <BodockPenStroke>[]);
      _lastStrokeCount = 0;
    } finally {
      _isSwitchingPage = prevSwitching;
    }
  }

  void _snapshotCurrentStrokesIntoMaps() {
    final memKey = _currentClassCacheKey;
    final snapshot = List<BodockPenStroke>.from(_penController.strokes);
    _cachePageStrokesLru(memKey, snapshot);

    final currentJson = _penController.exportNormalizedJson(_surfaceSize);
    final isDefaultClass =
        _selectedClass == BodockTbpViewerStateData.defaultClassId;

    if (snapshot.isEmpty) {
      _classHashStrokesJson.remove(memKey);
      if (isDefaultClass) {
        _pageStrokesJson.remove(_currentPage);
        if (_currentDhash.isNotEmpty) {
          _hashStrokesJson.remove(_currentDhash);
        }
        if (_currentPageDhash64.length == 16) {
          _pageDhashStrokesJson.remove(_currentPageDhash64);
        }
      }
    } else {
      _classHashStrokesJson[memKey] = currentJson;
      if (isDefaultClass) {
        _pageStrokesJson[_currentPage] = currentJson;
        if (_currentDhash.isNotEmpty) {
          _hashStrokesJson[_currentDhash] = currentJson;
        }
        if (_currentPageDhash64.length == 16) {
          _pageDhashStrokesJson[_currentPageDhash64] = currentJson;
        }
      }
    }
  }

  Future<void> _saveQueue = Future<void>.value();

  Future<void> _saveCurrentState({bool showToast = false}) {
    _snapshotCurrentStrokesIntoMaps();
    final snapshot = BodockTbpViewerStateData(
      currentPage: _currentPage,
      currentDhash: _currentDhash,
      currentPageDhash64: _currentPageDhash64,
      selectedClass: _selectedClass,
      availableClasses: List<String>.from(_availableClasses),
      pageStrokesJson: Map<int, String>.from(_pageStrokesJson),
      hashStrokesJson: Map<String, String>.from(_hashStrokesJson),
      classHashStrokesJson: Map<String, String>.from(_classHashStrokesJson),
      pageDhashStrokesJson: Map<String, String>.from(_pageDhashStrokesJson),
      bookmarks: List<BodockTbpBookmark>.from(_bookmarks),
      hotspots: List<BodockTbpHotspot>.from(_hotspots),
      pageTurnMode: _pageTurnModeManualOverride ? _pageTurnMode : null,
    );
    final activeSpots = _activeHotspots
        .map((h) => h.toJson())
        .toList(growable: false);
    final targetHash = _effectiveHashKey;
    final targetClass = _selectedClass;
    final strokeJson = _penController.exportJson();

    final storageKeyUrl = _storageKeyUrl;
    final cloudSaver = widget.onCloudSave;
    final tbpFolderPath = _tbpFolderPath;
    final storage = _storage;
    final run = _saveQueue.then((_) async {
      await BodockTbpAnnotationStore.save(storageKeyUrl, snapshot);
      if (tbpFolderPath.isNotEmpty) {
        await storage.saveStrokeJson(
          tbpFolderPath: tbpFolderPath,
          dHash: targetHash,
          classId: targetClass,
          strokeJson: strokeJson,
        );
        await storage.saveHotspotsJson(
          tbpFolderPath: tbpFolderPath,
          dHash: targetHash,
          hotspots: activeSpots,
        );
      }
      if (cloudSaver != null) {
        unawaited(
          Future<void>.sync(() => cloudSaver(storageKeyUrl, snapshot.toJson()))
              .catchError((Object err) {
            debugPrint('[BodockTbpViewerDialog] cloud save skipped: $err');
          }),
        );
      }
      if (showToast && mounted) {
        _showFeedback('💾 판서가 저장되었습니다');
      }
    });
    _saveQueue = run.catchError((Object err) {
      debugPrint('[BodockTbpViewerDialog] serialized save failed: $err');
    });
    return run;
  }

  Future<void> _switchClass(String newClass) async {
    final normalized = BodockTbpViewerStateData.normalizeClassId(newClass);
    if (normalized == _selectedClass && _availableClasses.contains(normalized)) {
      return;
    }
    _isSwitchingPage = true;
    try {
      // Save outgoing class strokes to memory + persistent maps.
      _snapshotCurrentStrokesIntoMaps();
      unawaited(_saveCurrentState());

      setState(() {
        _selectedClass = normalized;
        if (!_availableClasses.contains(normalized)) {
          _availableClasses.add(normalized);
        }
      });
      _loadStrokesForCurrentState(allowPageFallback: true);
    } finally {
      _isSwitchingPage = false;
    }
    unawaited(_saveCurrentState());
    _showFeedback('🏫 [$_selectedClass] 학급 판서로 전환 (핫스팟 유지)');
  }

  /// BDK-R37-03: Scoped sub-modal counter helper with per-call acquisition guard.
  /// Guarantees `_subModalOpenCount` never leaks on exceptions, cancel, barrier
  /// dismiss, nested/concurrent modals, or external unmount/dispose.
  Future<T?> _withSubModal<T>(Future<T?> Function() open) async {
    if (!mounted) return null;
    FocusManager.instance.primaryFocus?.unfocus();
    var acquired = false;
    if (mounted) {
      acquired = true;
      setState(() => _subModalOpenCount++);
    }
    try {
      return await open();
    } finally {
      if (acquired && _subModalOpenCount > 0) {
        _subModalOpenCount--;
        if (mounted) {
          setState(() {});
          if (_subModalOpenCount == 0 && !_isClosing) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted &&
                  !_isClosing &&
                  _subModalOpenCount == 0 &&
                  _keyboardFocus.canRequestFocus) {
                _keyboardFocus.requestFocus();
              }
            });
          }
        }
      }
    }
  }

  Future<void> _promptNewClass() async {
    final created = await _withSubModal(
      () => showDialog<String>(
        context: context,
        builder: (_) => const _NewClassDialog(),
      ),
    );
    if (created != null && created.isNotEmpty && mounted) {
      await _switchClass(created);
    }
  }

  Widget _buildClassSelector() {
    final activeVal = _availableClasses.contains(_selectedClass)
        ? _selectedClass
        : (_availableClasses.isNotEmpty
            ? _availableClasses.first
            : BodockTbpViewerStateData.defaultClassId);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('bodock_tbp_class_selector'),
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: const Color(0xFF00F5D4).withValues(alpha: 0.6),
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: activeVal,
          isDense: true,
          icon: const Icon(Icons.arrow_drop_down_rounded, size: 18),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
          onChanged: (val) {
            if (val == '__new__') {
              unawaited(_promptNewClass());
            } else if (val != null) {
              unawaited(_switchClass(val));
            }
          },
          items: [
            for (final c in _availableClasses)
              DropdownMenuItem<String>(
                value: c,
                child: Text('🏫 $c'),
              ),
            const DropdownMenuItem<String>(
              value: '__new__',
              child: Text('➕ 새 학급 추가...'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleDownloadRequest(
    String downloadUrl,
    String filename,
  ) async {
    _showFeedback('📥 자료 요청 가로채기: $filename');
    final result = await BodockTbpDownloadInterceptor.interceptDownload(
      tbpFolderPath: _tbpFolderPath,
      currentDhash: _effectiveHashKey,
      downloadUrl: downloadUrl,
      filename: filename,
      client: widget.httpClient,
    );
    if (!mounted) return;

    if (result.opensInternally) {
      final path = result.filePath!;
      _showFeedback(
        result.status == BodockTbpDownloadStatus.cached
            ? '📂 캐시된 자료 열기 (판서 보존): ${result.filename}'
            : '✅ 자료 저장 & 내장 뷰어 열기: ${result.filename}',
      );
      if (widget.onOpenDownloadedFile != null) {
        await widget.onOpenDownloadedFile!(path, result.filename);
      } else if (BodockTbpDownloadInterceptor.customViewerOpener != null) {
        BodockTbpDownloadInterceptor.customViewerOpener!(
          context,
          path,
          result.filename,
        );
      } else {
        await _showEmbeddedFileDialog(path, result.filename);
      }
      return;
    }

    if (result.status == BodockTbpDownloadStatus.external) {
      _showFeedback('🌐 외부 앱으로 열기: ${result.filename}');
      if (widget.onOpenHotspotUrl != null) {
        await widget.onOpenHotspotUrl!(result.url);
      }
      return;
    }

    _showFeedback('⚠️ 자료 다운로드 실패: ${result.filename}');
  }

  Future<void> _showEmbeddedFileDialog(String filePath, String filename) async {
    final lower = filename.toLowerCase();
    final isImage = lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg');
    final imgBytes =
        isImage ? await BodockTbpDownloadInterceptor.readLocalFileBytes(filePath) : null;
    if (!mounted) return;
    await _withSubModal(
      () => showDialog<void>(
        context: context,
        useRootNavigator: false,
        builder: (ctx) => AlertDialog(
          key: const Key('bodock_tbp_embedded_file_dialog'),
        title: Row(
          children: [
            const Icon(Icons.description_rounded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                filename,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '페이지 해시: $_effectiveHashKey',
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
              const SizedBox(height: 6),
              SelectableText(
                filePath,
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
              if (imgBytes != null && imgBytes.isNotEmpty) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: Image.memory(
                    Uint8List.fromList(imgBytes),
                    fit: BoxFit.contain,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (widget.onOpenHotspotUrl != null)
            TextButton.icon(
              onPressed: () async {
                await widget.onOpenHotspotUrl!(Uri.file(filePath).toString());
              },
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('외부 뷰어로 열기'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('닫기'),
          ),
        ],
      ),
      ),
    );
  }

  void _onDhashDetected(String newHash) {
    if (!mounted || newHash.isEmpty) return;
    final explicitPage = _dhashEngine.lastDetectedPage;
    if (_dhashEngine.lastTotalPages != null &&
        _dhashEngine.lastTotalPages! >= 1) {
      _totalPages = _dhashEngine.lastTotalPages;
    }
    final hashChanged = newHash != _currentDhash;
    final hashParsedPage = BodockTbpDhashEngine.tryParsePageNumber(newHash);
    int? parsedPage = explicitPage ?? hashParsedPage;
    if (parsedPage == null &&
        hashChanged &&
        !newHash.toLowerCase().startsWith('ui_home') &&
        _pendingNavDelta != null &&
        _pendingNavAt != null &&
        DateTime.now().difference(_pendingNavAt!) <= const Duration(milliseconds: 2000)) {
      parsedPage = (_currentPage + _pendingNavDelta!).clamp(1, 99999);
    }
    if (!hashChanged && (parsedPage == null || parsedPage == _currentPage)) {
      return;
    }
    _pendingNavDelta = null;
    _pendingNavAt = null;
    _isSwitchingPage = true;
    try {
      // Persist strokes for the previous page/hash/class before switching.
      _snapshotCurrentStrokesIntoMaps();
      final prevPage = _currentPage;
      final pageChanged = parsedPage != null && parsedPage != prevPage;

      setState(() {
        if (hashChanged || pageChanged) {
          _currentPageDhash64 = '';
        }
        _currentDhash = newHash;
        if (parsedPage != null) {
          _currentPage = parsedPage;
        }
      });
      _loadStrokesForCurrentState(allowPageFallback: pageChanged);
    } finally {
      _isSwitchingPage = false;
    }
    _schedulePageDhashCapture();
    unawaited(_saveCurrentState());
  }

  int _pageDhashCaptureGen = 0;

  void _schedulePageDhashCapture() {
    _pageDhashCaptureGen++;
    _pageDhashDebounce?.cancel();
    _pageDhashDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted || _isClosing) return;
      unawaited(_capturePageDhash64());
    });
  }

  Future<void> _capturePageDhash64() async {
    if (!mounted || _isClosing) return;
    final gen = _pageDhashCaptureGen;
    final targetPage = _currentPage;
    final targetDhash = _currentDhash;
    try {
      final boundary =
          (_pageOnlyKey.currentContext?.findRenderObject() as RenderRepaintBoundary?) ??
              (_captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?);
      if (boundary == null) return;
      final computed = await BodockTbpPageDHash.computeFromBoundary(boundary);
      if (!mounted ||
          _isClosing ||
          gen != _pageDhashCaptureGen ||
          targetPage != _currentPage ||
          targetDhash != _currentDhash ||
          computed == null ||
          !BodockTbpDhashEngine.isValidPerceptualHex64(computed)) {
        return;
      }
      if (_currentPageDhash64.length == 16 &&
          BodockTbpPageDHash.hammingDistance(_currentPageDhash64, computed) <= 6) {
        return;
      }
      _currentPageDhash64 = computed;
      if (_penController.strokes.isEmpty) {
        _loadStrokesForCurrentState(allowPageFallback: false);
      } else {
        _snapshotCurrentStrokesIntoMaps();
      }
    } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }
  }

  void _applyZoomFactorForWidth(double width) {
    if (kIsWeb || width <= 0) return;
    final targetZoom = (width / 1536.0).clamp(0.4, 2.5);
    if ((_lastAppliedZoom - targetZoom).abs() > 0.005) {
      _lastAppliedZoom = targetZoom;
      unawaited(_webViewController.setZoomFactor(targetZoom));
    }
  }

  Future<void> _loadDiskPackageStateForCurrentHash() async {
    if (_tbpFolderPath.isEmpty || !mounted) return;
    final targetHash = _effectiveHashKey;
    final targetClass = _selectedClass;
    if (_penController.strokes.isEmpty) {
      final diskStrokes = await _storage.loadStrokeJson(
        tbpFolderPath: _tbpFolderPath,
        dHash: targetHash,
        classId: targetClass,
      );
      if (mounted &&
          diskStrokes != null &&
          diskStrokes.trim().isNotEmpty &&
          _effectiveHashKey == targetHash &&
          _selectedClass == targetClass) {
        _isSwitchingPage = true;
        try {
          _penController.importJson(diskStrokes);
          _cachePageStrokesLru(_currentClassCacheKey, List<BodockPenStroke>.from(_penController.strokes));
          _lastStrokeCount = _penController.strokes.length;
        } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); } finally {
          _isSwitchingPage = false;
        }
      }
    }
    final diskSpots = await _storage.loadHotspotsJson(
      tbpFolderPath: _tbpFolderPath,
      dHash: targetHash,
    );
    if (mounted && diskSpots.isNotEmpty) {
      final existingIds = _hotspots.map((h) => h.id).toSet();
      var added = false;
      for (final raw in diskSpots) {
        final parsed = BodockTbpHotspot.fromJson(raw);
        if (parsed != null && existingIds.add(parsed.id)) {
          _hotspots.add(parsed);
          added = true;
        }
      }
      if (added) setState(() {});
    }
  }

  void _togglePageTurnMode() {
    final nextMode = _pageTurnMode == BodockTbpPageTurnMode.pageUpDown
        ? BodockTbpPageTurnMode.arrow
        : BodockTbpPageTurnMode.pageUpDown;
    setState(() {
      _pageTurnMode = nextMode;
      _pageTurnModeManualOverride = true;
    });
    unawaited(_saveCurrentState());
    _showFeedback('⌨️ 페이지 넘김: ${BodockTbpPageTurnMode.description(nextMode)}');
  }

  Widget _buildPageTurnModeChip() {
    final isPg = _pageTurnMode == BodockTbpPageTurnMode.pageUpDown;
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message:
          '페이지 넘김 방식: ${BodockTbpPageTurnMode.description(_pageTurnMode)} (클릭하여 전환)',
      child: InkWell(
        key: const Key('bodock_tbp_page_turn_mode_button'),
        borderRadius: BorderRadius.circular(8),
        onTap: _togglePageTurnMode,
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: (isPg ? const Color(0xFF3B82F6) : const Color(0xFF7F5AF0))
                  .withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isPg ? Icons.swap_vert_rounded : Icons.swap_horiz_rounded,
                size: 14,
                color: scheme.onSurface,
              ),
              const SizedBox(width: 4),
              Text(
                BodockTbpPageTurnMode.shortLabel(_pageTurnMode),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _reclaimHostFocus({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastReclaimFocusAt != null &&
        now.difference(_lastReclaimFocusAt!) < const Duration(milliseconds: 120)) {
      return;
    }
    _lastReclaimFocusAt = now;
    try {
      await _webViewController.reclaimHostFocus();
    } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }
  }

  void _reclaimHostFocusThrottled() {
    unawaited(_reclaimHostFocus(force: false));
  }

  void _focusPageJumpInputOnPointerDown() {
    if (!_pageJumpFocusNode.hasFocus && _pageJumpFocusNode.canRequestFocus) {
      _pageJumpFocusNode.requestFocus();
    }
    unawaited(() async {
      await _reclaimHostFocus(force: true);
      if (!mounted || _isClosing) return;
      if (_pageJumpFocusNode.canRequestFocus) {
        _pageJumpFocusNode.requestFocus();
        try {
          unawaited(
            SystemChannels.textInput
                .invokeMethod<void>('TextInput.show')
                .catchError((_) {}),
          );
        } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }
      }
    }());
  }

  void _onPageJumpFocusChanged() {
    if (_pageJumpFocusNode.hasFocus) {
      _reclaimHostFocusThrottled();
    }
  }

  static const int _maxEscBridgeDiagLogs = 8;
  int _escBridgeDiagLogs = 0;
  final Set<String> _escBridgeDiagSeen = <String>{};

  void _onWebViewJsMessage(String raw) {
    // BDK-R50-04: bridge diagnostics share the `bodock_tbp_escape` prefix, so
    // they must be recognised first and logged without closing the viewer.
    if (raw.contains('bodock_tbp_escape_diag')) {
      _logEscBridgeDiagnostic(raw);
      return;
    }
    if (raw.contains('bodock_tbp_escape')) {
      if (_subModalOpenCount > 0) {
        BodockModalOverlayRegistry.instance.noteBlockedEscape();
      }
      if (_isClosing || _subModalOpenCount > 0) return;
      unawaited(_handleClosePressed(source: 'webview_js_escape'));
      return;
    }
    _dhashEngine.onDhashMessage(raw);
  }

  void _logEscBridgeDiagnostic(String raw) {
    if (_escBridgeDiagLogs >= _maxEscBridgeDiagLogs) return;
    final key = BodockErrorSanitizer.sanitize(raw);
    if (!_escBridgeDiagSeen.add(key)) return;
    _escBridgeDiagLogs++;
    debugPrint('[BodockTbpViewer] esc bridge skipped: $key');
  }

  /// Canonical JS Escape bridge injected at WebView2 document creation
  /// (`addScriptToExecuteOnDocumentCreated`, covering top-level + child iframes
  /// before `onPageFinished`) and re-ensured idempotently on page start/finish.
  static const String webViewEscapeBridgeScript = '''
(function() {
  function postRaw(payload) {
    try {
      if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
        window.chrome.webview.postMessage(payload);
        return true;
      }
    } catch (err) { /* try next bridge */ }
    try {
      if (window.BodockNativeChannel && window.BodockNativeChannel.postMessage) {
        window.BodockNativeChannel.postMessage(payload);
        return true;
      }
    } catch (err) { /* try next bridge */ }
    try {
      if (window.BodockBridge && window.BodockBridge.postMessage) {
        window.BodockBridge.postMessage(payload);
        return true;
      }
    } catch (err) { /* no host bridge available */ }
    return false;
  }
  function escDiag(where, err) {
    try {
      window.__bodockTbpEscFailures = (window.__bodockTbpEscFailures || 0) + 1;
      if (!window.__bodockTbpEscDiagSent) window.__bodockTbpEscDiagSent = {};
      if (window.__bodockTbpEscDiagSent[where]) return;
      window.__bodockTbpEscDiagSent[where] = true;
      console.debug('[tbp-esc] skipped:', err);
      var detail = (err && err.message) ? String(err.message) : String(err || '');
      postRaw(JSON.stringify({
        type: 'bodock_tbp_escape_diag',
        where: String(where),
        message: detail.slice(0, 120)
      }));
    } catch (inner) { /* diagnostics must never break Esc handling */ }
  }
  function postEsc() {
    var payload = JSON.stringify({ type: 'bodock_tbp_escape' });
    return postRaw(payload);
  }
  function onEscKey(e) {
    if (!e) return;
    // BDK-R50-04: while an IME (Korean composition) is active Esc cancels the
    // composition; consuming it here would close the whole viewer instead.
    if (e.isComposing || e.keyCode === 229) return;
    if (e.key === 'Escape' || e.keyCode === 27) {
      try {
        e.preventDefault(); e.stopPropagation();
        if (e.stopImmediatePropagation) e.stopImmediatePropagation();
      } catch (err) { escDiag('consume', err); }
      if (e.type === 'keydown' && !e.repeat) {
        if (!postEsc()) escDiag('post', 'no-host-bridge');
      }
    }
  }
  function bindFrame(f) {
    if (!f) return;
    try {
      if (f.contentWindow || f.contentDocument) {
        bindTarget(f.contentWindow, f.contentDocument);
      }
    } catch (err) { escDiag('frame-target', err); }
    if (!f.__bodockTbpEscLoadBound) {
      f.__bodockTbpEscLoadBound = true;
      try {
        f.addEventListener('load', function() {
          try { bindTarget(f.contentWindow, f.contentDocument); } catch (err) { escDiag('frame-rebind', err); }
        });
      } catch (err) { escDiag('frame-load-listener', err); }
    }
  }
  function bindTarget(win, doc) {
    if (win && !win.__bodockTbpEscBound) {
      win.__bodockTbpEscBound = true;
      try { win.addEventListener('keydown', onEscKey, true); } catch (err) { escDiag('window-keydown', err); }
      try { win.addEventListener('keyup', onEscKey, true); } catch (err) { escDiag('window-keyup', err); }
    }
    if (doc && !doc.__bodockTbpEscBound) {
      doc.__bodockTbpEscBound = true;
      try { doc.addEventListener('keydown', onEscKey, true); } catch (err) { escDiag('document-keydown', err); }
      try { doc.addEventListener('keyup', onEscKey, true); } catch (err) { escDiag('document-keyup', err); }
    }
    if (!doc || !doc.querySelectorAll) return;
    try {
      var frames = doc.querySelectorAll('iframe');
      for (var i = 0; i < frames.length; i++) {
        bindFrame(frames[i]);
      }
    } catch (err) { escDiag('query-frames', err); }
    try {
      if (!doc.__bodockTbpEscObs && typeof MutationObserver !== 'undefined') {
        doc.__bodockTbpEscObs = true;
        var root = doc.documentElement || doc.body;
        if (root) {
          var obs = new MutationObserver(function(mutations) {
            for (var m = 0; m < mutations.length; m++) {
              var added = mutations[m].addedNodes;
              if (!added) continue;
              for (var n = 0; n < added.length; n++) {
                var node = added[n];
                if (!node || node.nodeType !== 1) continue;
                if (node.tagName === 'IFRAME') {
                  bindFrame(node);
                } else if (node.querySelectorAll) {
                  var nested = node.querySelectorAll('iframe');
                  for (var k = 0; k < nested.length; k++) {
                    bindFrame(nested[k]);
                  }
                }
              }
            }
          });
          obs.observe(root, { childList: true, subtree: true });
        }
      }
    } catch (err) { escDiag('observe-frames', err); }
  }
  window.__bodockTbpEscInstalled = true;
  bindTarget(window, document);
})();
''';

  Future<void> _installWebViewEscapeBridge() async {
    try {
      await _webViewController.evaluateJavascript(webViewEscapeBridgeScript);
    } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }
  }

  bool get _shouldRunBlankScreenProbe =>
      widget.enableBlankScreenWatchdog &&
      !kIsWeb &&
      (_webViewController.engineName != 'headless' ||
          widget.forceBlankScreenWatchdogForTest);

  void _cancelBlankScreenWatchdog() {
    _readinessWatchdogTimer?.cancel();
    _readinessWatchdogTimer = null;
    _readinessPollTimer?.cancel();
    _readinessPollTimer = null;
    _readinessProbeInFlight = false;
  }

  void _startBlankScreenWatchdog() {
    if (!_shouldRunBlankScreenProbe || _isClosing) return;
    _cancelBlankScreenWatchdog();
    _readinessWatchdogTimer = Timer(widget.blankScreenWatchdogTimeout, () {
      if (!mounted || _isClosing || _webViewContentReady) return;
      if (!_autoRetriedOnce) {
        _autoRetriedOnce = true;
        _handleWebViewRetry(isAuto: true);
        return;
      }
      _cancelBlankScreenWatchdog();
      setState(() {
        _webViewPageLoaded = true;
        _webViewError = true;
        _webViewBlankTimedOut = true;
      });
    });
  }

  void _startContentReadinessPolling() {
    if (!_shouldRunBlankScreenProbe || _isClosing) {
      _autoRetriedOnce = false;
      if (mounted && !_webViewContentReady) {
        setState(() {
          _webViewContentReady = true;
          _webViewBlankTimedOut = false;
          _webViewError = false;
        });
      }
      return;
    }
    if (_readinessWatchdogTimer == null || !_readinessWatchdogTimer!.isActive) {
      _startBlankScreenWatchdog();
    }
    _readinessPollTimer?.cancel();
    unawaited(_probeWebViewContentReadiness());
    _readinessPollTimer = Timer.periodic(widget.blankScreenPollInterval, (_) {
      unawaited(_probeWebViewContentReadiness());
    });
  }

  Future<void> _probeWebViewContentReadiness() async {
    if (!mounted || _isClosing || _webViewContentReady || _readinessProbeInFlight) {
      return;
    }
    _readinessProbeInFlight = true;
    try {
      final ready = await _dhashEngine.checkContentReadiness();
      if (!mounted || _isClosing) return;
      if (ready) {
        _cancelBlankScreenWatchdog();
        _autoRetriedOnce = false;
        setState(() {
          _webViewContentReady = true;
          _webViewBlankTimedOut = false;
          _webViewError = false;
        });
      }
    } finally {
      _readinessProbeInFlight = false;
    }
  }

  void _handleWebViewRetry({bool isAuto = false}) {
    if (!mounted || _isClosing) return;
    _cancelBlankScreenWatchdog();
    final activeUrl = _resolvedUrl.trim();
    if (!isAuto) {
      _autoRetriedOnce = false;
    }
    setState(() {
      _webViewPageLoaded = false;
      _webViewContentReady = false;
      _webViewBlankTimedOut = false;
      _webViewError = false;
      _lastAppliedZoom = -1.0;
      _webViewReloadNonce++;
    });
    _webViewController.clearError();
    _startBlankScreenWatchdog();
    if (isAuto) {
      _showFeedback('교과서 화면이 비어 있어 자동으로 다시 불러오는 중입니다...');
    } else {
      _showFeedback('교과서 화면을 다시 불러오는 중입니다...');
    }
    if (activeUrl.isNotEmpty && _webViewController.engineName == 'headless') {
      unawaited(_webViewController.loadUrl(activeUrl));
    } else {
      unawaited(_webViewController.reload());
    }
  }

  Future<void> _handleClosePressed({String source = 'unknown'}) async {
    if (_isClosing) return;
    _isClosing = true;
    BodockTbpCloseDiag.log(
      'TbpViewer._handleClosePressed.start',
      'source=$source engine=${_webViewController.engineName}',
    );

    // (1) t0 anchor — suppress Escape-close from the moment close starts,
    // covering save, texture unmount, pop, reverse animation, and teardown.
    BodockModalOverlayRegistry.instance
        .markTbpClosed(guard: const Duration(seconds: 2));

    if (!mounted) return;
    final dialogRoute = ModalRoute.of(context);
    final routeNav = dialogRoute?.navigator ?? Navigator.of(context);
    setState(() => _isClosing = true);
    _cancelBlankScreenWatchdog();
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _laserFadeTimer?.cancel();
    _laserFadeTimer = null;
    _feedbackTimer?.cancel();
    _feedbackTimer = null;
    _pageDhashCaptureGen++;
    _pageDhashDebounce?.cancel();
    _pageDhashDebounce = null;
    for (final t in _postJumpCheckTimers) {
      t.cancel();
    }
    _postJumpCheckTimers.clear();
    if (_ownsDhashEngine) {
      // Avoid firing unawaited WebView2 JS cleanup concurrently with teardown.
      _dhashEngine.dispose(runJsCleanup: false);
    }

    // (2) Detach Windows WebView2 texture and wait ~2 unmount frames BEFORE
    // popping the dialog so `dispose()` never destroys `TextureBridgeGpu`
    // while the raster thread is still sampling it (prevents sub-window crash).
    try {
      await _webViewController
          .detachWindowsForBackgroundDispose()
          .timeout(const Duration(milliseconds: 300));
    } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }

    try {
      await _saveCurrentState().timeout(const Duration(milliseconds: 250));
    } catch (err) {
      // Never block closing the viewer if persistence I/O stalls or throws.
      debugPrint(
        '[BodockTbpViewer] suppressed error: close-time save skipped: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }

    // (3) Pop immediately after texture unmount + save so the UI never freezes
    // waiting on slow COM `wc.dispose()` (strictly pop ONLY this dialog route).
    if (mounted) {
      var popped = false;
      final fallbackNav = Navigator.maybeOf(context, rootNavigator: true);
      if (dialogRoute != null && dialogRoute.isActive) {
        if (dialogRoute.isCurrent && routeNav.canPop()) {
          routeNav.pop();
          popped = true;
        } else {
          try {
            routeNav.removeRoute(dialogRoute);
            popped = true;
          } catch (err) {
            debugPrint(
              '[BodockTbpViewer] suppressed error: removeRoute fallback: ${BodockErrorSanitizer.sanitize(err)}',
            );
            if (routeNav.canPop()) {
              routeNav.pop();
              popped = true;
            }
          }
        }
      } else if (routeNav.canPop()) {
        routeNav.pop();
        popped = true;
      }
      if (!popped && fallbackNav != null && fallbackNav.canPop()) {
        fallbackNav.pop();
        popped = true;
      }
      if (!popped && mounted) {
        setState(() => _isClosing = false);
      }
    }

    BodockTbpCloseDiag.log(
      'TbpViewer._handleClosePressed.afterPop',
      'source=$source mounted=$mounted',
    );
    // (4) Wait for background COM dispose to finish BEFORE reclaiming Win32
    // host focus so AttachThreadInput never touches a tearing-down WebView2.
    unawaited(_teardownPlatformWebViewAfterPop());

    // (5) Extend blackout + tbpClosedAt after pop to cover dispose + cooldown.
    BodockModalOverlayRegistry.instance
        .markTbpClosed(guard: const Duration(seconds: 2));
  }

  Future<void> _teardownPlatformWebViewAfterPop() async {
    BodockTbpCloseDiag.log('TbpViewer._teardownAfterPop.start');
    try {
      await BodockNativeWebViewController.awaitPendingWindowsDispose();
    } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }
    BodockTbpCloseDiag.log('TbpViewer._teardownAfterPop.afterPendingDispose');
    try {
      await _webViewController
          .disposePlatformWebView()
          .timeout(const Duration(milliseconds: 2600));
    } catch (err) {
      // Never block closing the viewer if WebView2 teardown stalls.
      debugPrint(
        '[BodockTbpViewer] suppressed error: platform teardown skipped: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
    try {
      await _webViewController
          .reclaimHostFocus(blurDom: false)
          .timeout(const Duration(milliseconds: 300));
    } catch (err) { debugPrint('[BodockTbpViewer] suppressed error: $err'); }
    BodockTbpCloseDiag.log('TbpViewer._teardownAfterPop.done');
    // Brief safety margin after native teardown completes.
    BodockModalOverlayRegistry.instance
        .blackoutEscape(duration: const Duration(milliseconds: 600));
  }

  Future<void> _onPageJumpSubmitted([String? rawValue]) async {
    final controllerText = _pageJumpController.text.trim();
    final candidate = (rawValue != null && rawValue.trim().isNotEmpty)
        ? rawValue.trim()
        : (controllerText.isNotEmpty ? controllerText : _pageJumpDraft.trim());
    final target = int.tryParse(candidate);
    if (target == null || target < 1) {
      _showFeedback('1 이상의 쪽수를 입력해 주세요.');
      return;
    }
    final maxPage = _totalPages ?? _dhashEngine.lastTotalPages;
    if (maxPage != null && target > maxPage) {
      _showFeedback('1~$maxPage 사이의 쪽수를 입력해 주세요.');
      return;
    }
    _pendingNavDelta = null;
    _pendingNavAt = null;
    final beforeHash = _currentDhash;
    final acted = await _dhashEngine.navigatePage(
      isNext: target >= _currentPage,
      pageTurnMode: _pageTurnMode,
      targetPage: target,
    );
    if (!mounted) return;
    if (!acted) {
      _showFeedback('$target쪽으로 이동하지 못했습니다. (현재 $_currentPage쪽)');
      return;
    }
    _pageJumpFocusNode.unfocus();
    unawaited(_reclaimHostFocus(force: true));
    if (_keyboardFocus.canRequestFocus) {
      _keyboardFocus.requestFocus();
    }
    _pageJumpController.clear();
    _pageJumpDraft = '';
    if (_webViewController.engineName == 'headless' &&
        _currentDhash == beforeHash) {
      await _goToPage(target);
      _showFeedback('$target쪽으로 이동');
      return;
    }
    _dhashEngine.requestLightweightCheck(force: true);
    for (final t in _postJumpCheckTimers) {
      t.cancel();
    }
    _postJumpCheckTimers.clear();
    const checkDelays = <int>[250, 700, 1300];
    for (var idx = 0; idx < checkDelays.length; idx++) {
      final delayMs = checkDelays[idx];
      final isFinalCheck = idx == checkDelays.length - 1;
      _postJumpCheckTimers.add(
        Timer(Duration(milliseconds: delayMs), () {
          if (!mounted || _isClosing) return;
          if (_currentPage == target) return;
          _dhashEngine.requestLightweightCheck(force: true);
          if (isFinalCheck &&
              _currentDhash == beforeHash &&
              _webViewController.engineName != 'headless') {
            _showFeedback('$target쪽으로 이동하지 못했습니다. (현재 $_currentPage쪽)');
          }
        }),
      );
    }
    _showFeedback('$target쪽으로 이동');
  }

  Future<void> _onNavButtonPressed(bool isNext) async {
    final beforeHash = _currentDhash;
    _pendingNavDelta = isNext ? 1 : -1;
    _pendingNavAt = DateTime.now();
    final acted = await _dhashEngine.navigatePage(
      isNext: isNext,
      pageTurnMode: _pageTurnMode,
    );
    if (!mounted) return;
    // In headless/test environments without a live DOM WebView, fall back to
    // manual page stepping so rapid test taps still update page state & strokes.
    if (_webViewController.engineName == 'headless' &&
        _currentDhash == beforeHash) {
      final target = _currentPage + (isNext ? 1 : -1);
      if (target >= 1) {
        await _goToPage(target);
      }
      _showFeedback(isNext ? '다음 슬라이드 ▶' : '◀ 이전 슬라이드');
      return;
    }
    if (!acted) {
      _showFeedback('페이지를 이동하지 못했습니다. (현재 $_currentPage쪽)');
      return;
    }
    _showFeedback(isNext ? '다음 슬라이드 ▶' : '◀ 이전 슬라이드');
  }

  Future<void> _goToPage(int targetPage) async {
    if (targetPage < 1 || targetPage == _currentPage) return;
    _isSwitchingPage = true;
    try {
      await _saveCurrentState();
      if (!mounted) return;
      setState(() {
        if (targetPage != _currentPage) {
          _currentPageDhash64 = '';
        }
        _currentPage = targetPage;
        if (_currentDhash.isNotEmpty) {
          final parsed = BodockTbpDhashEngine.tryParsePageNumber(_currentDhash);
          if (parsed != null && parsed != targetPage) {
            _currentDhash = '';
          }
        }
      });
      _loadStrokesForCurrentState(allowPageFallback: true);
    } finally {
      _isSwitchingPage = false;
    }
    await _saveCurrentState();
  }

  bool get _isCurrentPageBookmarked =>
      _bookmarks.any((b) => b.page == _currentPage);

  List<BodockTbpHotspot> get _activeHotspots => _hotspots
      .where(
        (h) => h.matchesPage(
          _currentPage,
          _currentDhash.isNotEmpty ? _currentDhash : null,
          currentPageDhash64:
              _currentPageDhash64.length == 16 ? _currentPageDhash64 : null,
        ),
      )
      .toList(growable: false);

  Future<void> _toggleBookmark() async {
    setState(() {
      if (_isCurrentPageBookmarked) {
        _bookmarks.removeWhere((b) => b.page == _currentPage);
      } else {
        _bookmarks.add(
          BodockTbpBookmark(
            page: _currentPage,
            label: '$_currentPage 쪽',
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _bookmarks.sort((a, b) => a.page.compareTo(b.page));
      }
    });
    await _saveCurrentState();
  }

  Future<void> _showBookmarksDialog() async {
    final selectedPage = await _withSubModal(
      () => showDialog<int>(
        context: context,
        useRootNavigator: false,
        builder: (ctx) => AlertDialog(
          key: const Key('bodock_tbp_bookmarks_dialog'),
        title: const Text('북마크 목록'),
        content: _bookmarks.isEmpty
            ? const Text('저장된 북마크가 없습니다. 사이드바 별표 버튼으로 현재 쪽을 추가하세요.')
            : SizedBox(
                width: 320,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _bookmarks.length,
                  itemBuilder: (_, idx) {
                    final bm = _bookmarks[idx];
                    return ListTile(
                      leading: const Icon(
                        Icons.star_rounded,
                        color: Colors.amber,
                      ),
                      title: Text(bm.label),
                      trailing: bm.page == _currentPage
                          ? const Text(
                              '현재 쪽',
                              style: TextStyle(fontSize: 12),
                            )
                          : null,
                      onTap: () => Navigator.of(ctx).pop(bm.page),
                    );
                  },
                ),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('닫기'),
          ),
        ],
      ),
      ),
    );
    if (selectedPage != null && mounted) {
      await _goToPage(selectedPage);
    }
  }

  Future<void> _showTbpContextMenu({
    required double rx,
    required double ry,
    BodockTbpHotspot? existing,
  }) async {
    if (!mounted) return;
    var resolvedRx = rx.isFinite ? rx.clamp(0.0, 1.0) : 0.0;
    var resolvedRy = ry.isFinite ? ry.clamp(0.0, 1.0) : 0.0;
    if (resolvedRx == 0.0 &&
        resolvedRy == 0.0 &&
        _lastSurfacePointerRx != null &&
        _lastSurfacePointerRy != null &&
        (DateTime.now().millisecondsSinceEpoch - _lastSurfacePointerAtMs) <
            5000) {
      resolvedRx = _lastSurfacePointerRx!;
      resolvedRy = _lastSurfacePointerRy!;
    }
    final safeRx = resolvedRx;
    final safeRy = resolvedRy;
    final rawOverlay = Overlay.maybeOf(context)?.context.findRenderObject();
    final overlay = (rawOverlay is RenderBox && rawOverlay.hasSize && rawOverlay.attached)
        ? rawOverlay
        : null;
    if (overlay == null) {
      await _showAddHotspotPinModal(rx: safeRx, ry: safeRy, existing: existing);
      return;
    }
    final rawSurf = _surfaceKey.currentContext?.findRenderObject();
    final surfBox = (rawSurf is RenderBox && rawSurf.hasSize && rawSurf.attached)
        ? rawSurf
        : null;
    final local = surfBox != null
        ? Offset(safeRx * surfBox.size.width, safeRy * surfBox.size.height)
        : Offset(safeRx * overlay.size.width, safeRy * overlay.size.height);
    final gpos = surfBox != null
        ? surfBox.localToGlobal(local, ancestor: overlay)
        : local;

    BodockModalOverlayRegistry.instance
        .blackoutEscape(duration: const Duration(milliseconds: 400));

    final picked = await _withSubModal(
      () => showMenu<_TbpCtxAction>(
        context: context,
        useRootNavigator: false,
        position: RelativeRect.fromRect(
        Rect.fromLTWH(
          gpos.dx.clamp(0.0, (overlay.size.width - 1).clamp(0.0, double.infinity)),
          gpos.dy.clamp(0.0, (overlay.size.height - 1).clamp(0.0, double.infinity)),
          1,
          1,
        ),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<_TbpCtxAction>>[
        if (existing != null)
          const PopupMenuItem<_TbpCtxAction>(
            key: Key('bodock_tbp_ctx_edit_hotspot'),
            value: _TbpCtxAction.editHotspot,
            child: Text('📌 핫스팟 편집…'),
          ),
        if (existing != null)
          const PopupMenuItem<_TbpCtxAction>(
            key: Key('bodock_tbp_ctx_delete_hotspot'),
            value: _TbpCtxAction.deleteHotspot,
            child: Text('🗑 핫스팟 삭제'),
          ),
        if (existing == null)
          const PopupMenuItem<_TbpCtxAction>(
            key: Key('bodock_tbp_ctx_add_hotspot'),
            value: _TbpCtxAction.addHotspot,
            child: Text('📌 이 위치에 핫스팟 추가…'),
          ),
        const PopupMenuItem<_TbpCtxAction>(
          key: Key('bodock_tbp_ctx_add_ink_note'),
          value: _TbpCtxAction.addInkNote,
          child: Text('✏️ 이 위치에 판서 메모…'),
        ),
      ],
      ),
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case _TbpCtxAction.addHotspot:
        await _showAddHotspotPinModal(rx: safeRx, ry: safeRy);
      case _TbpCtxAction.editHotspot:
        await _showAddHotspotPinModal(
          rx: safeRx,
          ry: safeRy,
          existing: existing,
        );
      case _TbpCtxAction.deleteHotspot:
        if (existing != null) {
          setState(() {
            _hotspots.removeWhere((h) => h.id == existing.id);
          });
          await _saveCurrentState();
        }
      case _TbpCtxAction.addInkNote:
        await _showAddHotspotPinModal(
          rx: safeRx,
          ry: safeRy,
          initialType: 'memo',
        );
    }
  }

  Future<void> _showAddHotspotPinModal({
    required double rx,
    required double ry,
    BodockTbpHotspot? existing,
    String? initialType,
  }) async {
    final isEdit = existing != null;
    final clampedRx = rx.isFinite ? rx.clamp(0.0, 1.0) : 0.5;
    final clampedRy = ry.isFinite ? ry.clamp(0.0, 1.0) : 0.5;
    final initialSelectedType =
        BodockTbpHotspotMeta.resolve(existing?.type ?? initialType).$1;

    // BDK-R36-18 / BDK-R37-03: Suspend underlying NativeWebView focus & hit-testing
    // via `_withSubModal` (with local navigator so external pop never orphans modal).
    final result = await _withSubModal(
      () => showDialog<_HotspotPinDialogResult>(
        context: context,
        useRootNavigator: false,
        barrierDismissible: true,
        builder: (ctx) => _HotspotPinDialog(
          isEdit: isEdit,
          clampedRx: clampedRx,
          clampedRy: clampedRy,
          currentDhash: _currentDhash,
          initialTitle: existing?.title ?? '',
          initialUrl: existing?.url ?? '',
          initialSelectedType: initialSelectedType,
        ),
      ),
    );

    if (!mounted || result == null || result.action == 'cancel') return;
    if (result.action == 'delete' && existing != null) {
      setState(() {
        _hotspots.removeWhere((h) => h.id == existing.id);
      });
      await _saveCurrentState();
      return;
    }
    if (result.action == 'save') {
      final selectedType = result.selectedType;
      final meta = BodockTbpHotspotMeta.resolve(selectedType);
      final rawUrl = result.url.isEmpty && selectedType == 'memo'
          ? 'memo://note'
          : result.url;
      final spot = BodockTbpHotspot(
        id: existing?.id ?? 'hs_${DateTime.now().millisecondsSinceEpoch}_${++_hotspotIdCounter}',
        page: existing?.page ?? _currentPage,
        pageHash: existing?.pageHash,
        dhash: existing?.dhash ??
            (_currentDhash.isNotEmpty ? _currentDhash : null),
        pageDhash64: existing?.pageDhash64 ??
            (_currentPageDhash64.length == 16 ? _currentPageDhash64 : null),
        rx: clampedRx,
        ry: clampedRy,
        type: meta.$1,
        icon: meta.$3,
        title: result.title.isEmpty ? meta.$2 : result.title,
        url: rawUrl,
        createdAtMs:
            existing?.createdAtMs ?? DateTime.now().millisecondsSinceEpoch,
      );
      setState(() {
        if (isEdit) {
          final idx = _hotspots.indexWhere((h) => h.id == existing.id);
          if (idx >= 0) {
            _hotspots[idx] = spot;
          } else {
            _hotspots.add(spot);
          }
        } else {
          _hotspots.add(spot);
        }
      });
      await _saveCurrentState();
    }
  }

  Future<void> _showHotspotsDialog() async {
    await _withSubModal(
      () => showDialog<void>(
        context: context,
        useRootNavigator: false,
        builder: (ctx) => _HotspotsListDialog(
        currentPage: _currentPage,
        currentDhash: _currentDhash,
        getActiveHotspots: () => _activeHotspots,
        onOpenHotspotUrl: widget.onOpenHotspotUrl,
        onDeleteHotspot: (id) async {
          if (!mounted) return;
          setState(() {
            _hotspots.removeWhere((h) => h.id == id);
          });
          await _saveCurrentState();
        },
        onAddHotspot: (title, rawUrl) async {
          if (!mounted) return;
          final offsetCount = _activeHotspots.length;
          final rx = (0.2 + (offsetCount % 5) * 0.14).clamp(0.1, 0.88);
          final ry = (0.22 + (offsetCount ~/ 5) * 0.14).clamp(0.15, 0.82);
          final hs = BodockTbpHotspot(
            id: 'hs_${DateTime.now().millisecondsSinceEpoch}_${++_hotspotIdCounter}',
            page: _currentPage,
            dhash: _currentDhash.isNotEmpty ? _currentDhash : null,
            pageDhash64: _currentPageDhash64.length == 16 ? _currentPageDhash64 : null,
            rx: rx,
            ry: ry,
            type: 'url',
            icon: '🌐',
            title: title.isEmpty ? '수업 자료' : title,
            url: rawUrl,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
          );
          setState(() {
            _hotspots.add(hs);
          });
          await _saveCurrentState();
        },
      ),
      ),
    );
  }

  Future<void> _captureScreen() async {
    try {
      final boundary = _captureKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('캡처할 화면을 찾지 못했습니다.')),
          );
        }
        return;
      }
      final image = await boundary.toImage(pixelRatio: 2.0);
      final ByteData? byteData;
      try {
        byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        image.dispose();
      }
      if (byteData == null) return;
      final bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final ts = DateTime.now().millisecondsSinceEpoch;
      final savedPath =
          await saveTbpCapturePng(bytes, 'bodock_tbp_p${_currentPage}_$ts.png');
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            savedPath != null
                ? '판서 합성 캡처 저장 완료: $savedPath'
                : '화면 캡처가 생성되었습니다 (${bytes.length} bytes)',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('화면 캡처에 실패했습니다: $e')),
      );
    }
  }

  void _selectPenTool() {
    setState(() {
      _inputMode = BodockTbpInputMode.pen;
      _longPressActive = false;
      _penController.setPenMode(PenMode.pen);
      _laserVisible = false;
    });
    _showFeedback('✏️ 일반 펜 (P)');
  }

  void _selectHighlighterTool() {
    setState(() {
      _inputMode = BodockTbpInputMode.pen;
      _longPressActive = false;
      _penController.setPenMode(PenMode.highlighter);
      _laserVisible = false;
    });
    _showFeedback('🖍️ 형광펜 (H)');
  }

  void _selectLaserTool({bool toggle = true}) {
    final enable = toggle ? !_penController.laserMode : true;
    setState(() {
      if (enable) {
        _penController.setPenMode(PenMode.laser);
      } else {
        _inputMode = BodockTbpInputMode.pen;
        _longPressActive = false;
        _penController.setPenMode(PenMode.pen);
        _laserVisible = false;
      }
    });
    _showFeedback(enable ? '🔴 레이저 포인터 활성화 (L)' : '✏️ 일반 펜 복귀');
  }

  void _selectEraserTool() {
    setState(() {
      _inputMode = BodockTbpInputMode.pen;
      _longPressActive = false;
      _penController.setPenMode(PenMode.eraser);
      _laserVisible = false;
    });
    _showFeedback('🧹 지우개 (E)');
  }

  void _toggleMode() {
    if (_penController.passThrough) {
      _setInputMode(BodockTbpInputMode.pen);
    } else {
      _setInputMode(BodockTbpInputMode.touch);
    }
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_subModalOpenCount > 0) {
        BodockModalOverlayRegistry.instance.noteBlockedEscape();
        return KeyEventResult.handled;
      }
      // Consume every Esc phase (KeyDown/KeyRepeat/KeyUp) while the TBP viewer
      // dialog is mounted so Esc never bubbles to the CloudDock sub-window.
      if (event is KeyDownEvent && !_isClosing) {
        if (_pageJumpFocusNode.hasFocus) {
          _pageJumpFocusNode.unfocus();
        }
        BodockModalOverlayRegistry.instance.blackoutEscape(
          duration: const Duration(seconds: 2),
        );
        unawaited(_handleClosePressed(source: 'flutter_key_escape'));
      } else {
        BodockModalOverlayRegistry.instance.noteBlockedEscape();
      }
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    // Do not hijack key presses while typing inside a text field.
    if (_pageJumpFocusNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    final primaryFocusWidget =
        FocusManager.instance.primaryFocus?.context?.widget;
    if (primaryFocusWidget is EditableText) {
      return KeyEventResult.ignored;
    }

    final kb = HardwareKeyboard.instance;
    final isCtrlOrMeta = kb.isControlPressed || kb.isMetaPressed;
    final key = event.logicalKey;

    if (isCtrlOrMeta && key == LogicalKeyboardKey.keyZ) {
      if (_penController.canUndo) {
        _penController.undo();
      }
      _showFeedback('↩️ 실행 취소');
      return KeyEventResult.handled;
    }
    if (isCtrlOrMeta && key == LogicalKeyboardKey.keyS) {
      unawaited(_saveCurrentState(showToast: true));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.pageDown) {
      unawaited(_onNavButtonPressed(true));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageUp) {
      unawaited(_onNavButtonPressed(false));
      return KeyEventResult.handled;
    }
    if (!isCtrlOrMeta && key == LogicalKeyboardKey.keyP) {
      _selectPenTool();
      return KeyEventResult.handled;
    }
    if (!isCtrlOrMeta && key == LogicalKeyboardKey.keyH) {
      _selectHighlighterTool();
      return KeyEventResult.handled;
    }
    if (!isCtrlOrMeta && key == LogicalKeyboardKey.keyL) {
      _selectLaserTool(toggle: true);
      return KeyEventResult.handled;
    }
    if (!isCtrlOrMeta && key == LogicalKeyboardKey.keyE) {
      _selectEraserTool();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildInputModeSelector() {
    final scheme = Theme.of(context).colorScheme;
    Widget chip({
      required Key key,
      required BodockTbpInputMode mode,
      required String label,
      required IconData icon,
    }) {
      final selected = _inputMode == mode && !_penController.laserMode;
      return InkWell(
        key: key,
        borderRadius: BorderRadius.circular(7),
        onTap: () => _setInputMode(mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF7F5AF0) : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 13,
                color: selected ? Colors.white : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      key: const Key('bodock_tbp_input_mode_selector'),
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.black.withValues(alpha: 0.08)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          chip(
            key: const Key('bodock_tbp_input_mode_pen'),
            mode: BodockTbpInputMode.pen,
            label: '펜',
            icon: Icons.edit_rounded,
          ),
          chip(
            key: const Key('bodock_tbp_input_mode_touch'),
            mode: BodockTbpInputMode.touch,
            label: '터치',
            icon: Icons.touch_app_rounded,
          ),
          chip(
            key: const Key('bodock_tbp_input_mode_smart'),
            mode: BodockTbpInputMode.smart,
            label: '스마트',
            icon: Icons.auto_awesome_rounded,
          ),
        ],
      ),
    );
  }

  Widget _buildTouchNavButton({required bool isNext}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key(
          isNext ? 'bodock_tbp_touch_next_button' : 'bodock_tbp_touch_prev_button',
        ),
        borderRadius: BorderRadius.circular(16),
        hoverColor: const Color(0xFF00F5D4).withValues(alpha: 0.2),
        onTap: () => unawaited(_onNavButtonPressed(isNext)),
        child: Container(
          width: 44,
          height: 74,
          decoration: BoxDecoration(
            color: const Color(0xFF16161A).withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white24, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Icon(
            isNext ? Icons.chevron_right_rounded : Icons.chevron_left_rounded,
            color: Colors.white,
            size: 34,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context).size;
    final dialogWidth =
        _isFullscreen ? mq.width : (mq.width * 0.95).clamp(320.0, 1600.0);
    final dialogHeight =
        _isFullscreen ? mq.height : (mq.height * 0.92).clamp(280.0, 1100.0);
    final activeUrl = _resolvedUrl;
    final validUrl = BodockTbpLink.isValidTbpUrl(activeUrl);
    final isLaserActive = _penController.laserMode;
    final isDrawMode = !_penController.passThrough && !isLaserActive;
    final isPenActive = isDrawMode &&
        !_penController.highlighterMode &&
        !_penController.partialEraserMode &&
        !_penController.eraserMode;
    final isHighlighterActive = isDrawMode && _penController.highlighterMode;
    final isEraserActive = isDrawMode && _penController.partialEraserMode;
    final pageHotspots = _activeHotspots;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _isClosing || _subModalOpenCount > 0) return;
        BodockModalOverlayRegistry.instance
            .blackoutEscape(duration: const Duration(seconds: 2));
        unawaited(_handleClosePressed(source: 'pop_scope'));
      },
      child: Focus(
        focusNode: _keyboardFocus,
        autofocus: true,
        onKeyEvent: _onKeyEvent,
        child: Dialog(
        key: const Key('bodock_tbp_viewer_dialog'),
        insetPadding: _isFullscreen ? EdgeInsets.zero : const EdgeInsets.all(12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_isFullscreen ? 0 : 14),
        ),
        child: SizedBox(
          width: dialogWidth,
          height: dialogHeight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Compact Header row
                Row(
                  children: [
                    const Icon(Icons.menu_book_rounded, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _resolvedTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SelectableText(
                            activeUrl,
                            key: const Key('bodock_tbp_viewer_url'),
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 0,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildClassSelector(),
                            const SizedBox(width: 6),
                            _buildPageTurnModeChip(),
                            const SizedBox(width: 6),
                            _buildInputModeSelector(),
                            if (validUrl) ...[
                              const SizedBox(width: 6),
                              FilledButton.tonalIcon(
                                key: const Key('bodock_tbp_open_external_button'),
                                onPressed: widget.onOpenExternal,
                                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                                label: const Text('브라우저에서 열기'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  IconButton(
                    key: const Key('bodock_tbp_fullscreen_button'),
                    tooltip: _isFullscreen ? '전체화면 종료' : '전체화면',
                    onPressed: () =>
                        setState(() => _isFullscreen = !_isFullscreen),
                    icon: Icon(
                      _isFullscreen
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                    ),
                  ),
                  TextButton(
                    key: const Key('bodock_tbp_close_button'),
                    onPressed: _isClosing
                        ? null
                        : () => unawaited(
                              _handleClosePressed(source: 'close_button'),
                            ),
                    child: const Text('닫기'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Main body: Vertical BBSidebar + Textbook WebView/Pen/Pin Surface
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Vertical BBSidebar-style toolbar
                    Container(
                      key: const Key('bodock_tbp_sidebar'),
                      width: 74,
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.black.withValues(alpha: 0.08),
                        ),
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            _SidebarActionButton(
                              key: const Key('bodock_tbp_mode_toggle_button'),
                              icon: isDrawMode
                                  ? Icons.edit_rounded
                                  : Icons.touch_app_rounded,
                              label: isDrawMode ? '판서 모드' : '조작 모드',
                              selected: isDrawMode,
                              onTap: _toggleMode,
                            ),
                            const Divider(height: 12),
                            _SidebarActionButton(
                              key: const Key('bodock_tbp_tool_pen'),
                              icon: Icons.brush_rounded,
                              label: '펜',
                              selected: isPenActive,
                              onTap: _selectPenTool,
                            ),
                            const SizedBox(height: 4),
                            _SidebarActionButton(
                              key: const Key('bodock_tbp_tool_highlighter'),
                              icon: Icons.highlight_rounded,
                              label: '형광펜',
                              selected: isHighlighterActive,
                              onTap: _selectHighlighterTool,
                            ),
                            const SizedBox(height: 4),
                            _SidebarActionButton(
                              key: const Key('bodock_tbp_tool_laser'),
                              icon: Icons.flare_rounded,
                              label: '레이저',
                              selected: isLaserActive,
                              onTap: () => _selectLaserTool(toggle: true),
                            ),
                            const SizedBox(height: 4),
                            _SidebarActionButton(
                              key: const Key('bodock_tbp_tool_eraser'),
                              icon: Icons.auto_fix_normal_rounded,
                              label: '지우개',
                              selected: isEraserActive,
                              onTap: _selectEraserTool,
                            ),
                            const Divider(height: 12),
                            Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              alignment: WrapAlignment.center,
                              children: [
                                for (var i = 0; i < _palette.length; i++)
                                  Tooltip(
                                    message: _palette[i].$1,
                                    child: InkWell(
                                      key: Key('bodock_tbp_color_$i'),
                                      customBorder: const CircleBorder(),
                                      onTap: () {
                                        setState(() {
                                          _penController.colorValue =
                                              _palette[i].$2;
                                          _penController.passThrough = false;
                                          _inputMode = BodockTbpInputMode.pen;
                                        });
                                      },
                                      child: Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: Color(_palette[i].$2),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: _penController.colorValue ==
                                                    _palette[i].$2
                                                ? Colors.black
                                                : Colors.black26,
                                            width: _penController.colorValue ==
                                                    _palette[i].$2
                                                ? 2.5
                                                : 1,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const Divider(height: 12),
                            for (var i = 0; i < _widths.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: ChoiceChip(
                                  key: Key('bodock_tbp_width_$i'),
                                  label: Text(
                                    _widths[i].$1,
                                    style: const TextStyle(fontSize: 10.5),
                                  ),
                                  selected: _penController.strokeWidth ==
                                      _widths[i].$2,
                                  onSelected: (_) {
                                    setState(() {
                                      _penController.strokeWidth =
                                          _widths[i].$2;
                                    });
                                  },
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                            const Divider(height: 12),
                            IconButton(
                              key: const Key('bodock_tbp_undo_button'),
                              tooltip: '실행 취소 (Ctrl+Z)',
                              onPressed: _penController.canUndo
                                  ? () {
                                      _penController.undo();
                                      _showFeedback('↩️ 실행 취소');
                                    }
                                  : null,
                              icon: const Icon(Icons.undo_rounded, size: 18),
                            ),
                            IconButton(
                              key: const Key('bodock_tbp_redo_button'),
                              tooltip: '다시 실행',
                              onPressed: _penController.canRedo
                                  ? () {
                                      _penController.redo();
                                      _showFeedback('↪️ 다시 실행');
                                    }
                                  : null,
                              icon: const Icon(Icons.redo_rounded, size: 18),
                            ),
                            IconButton(
                              key: const Key('bodock_tbp_clear_button'),
                              tooltip: '전체 지우기',
                              onPressed: _penController.strokes.isNotEmpty
                                  ? () {
                                      _penController.clear();
                                      unawaited(_saveCurrentState());
                                      _showFeedback('🗑️ 판서 초기화');
                                    }
                                  : null,
                              icon: const Icon(
                                Icons.delete_sweep_rounded,
                                size: 18,
                              ),
                            ),
                            IconButton(
                              key: const Key('bodock_tbp_save_button'),
                              tooltip: '판서 저장 (Ctrl+S)',
                              onPressed: () =>
                                  unawaited(_saveCurrentState(showToast: true)),
                              icon: const Icon(Icons.save_rounded, size: 18),
                            ),
                            const Divider(height: 12),
                            IconButton(
                              key: const Key('bodock_tbp_bookmark_toggle_button'),
                              tooltip: _isCurrentPageBookmarked
                                  ? '북마크 해제'
                                  : '북마크 추가',
                              onPressed: _toggleBookmark,
                              icon: Icon(
                                _isCurrentPageBookmarked
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded,
                                color: _isCurrentPageBookmarked
                                    ? Colors.amber
                                    : null,
                                size: 20,
                              ),
                            ),
                            IconButton(
                              key: const Key('bodock_tbp_bookmark_list_button'),
                              tooltip: '북마크 목록',
                              onPressed: _showBookmarksDialog,
                              icon: const Icon(
                                Icons.bookmarks_outlined,
                                size: 18,
                              ),
                            ),
                            IconButton(
                              key: const Key('bodock_tbp_hotspot_button'),
                              tooltip: '쪽별 자료·핫스팟 (BBplus)',
                              onPressed: _showHotspotsDialog,
                              icon: const Icon(
                                Icons.auto_awesome_mosaic_outlined,
                                size: 18,
                              ),
                            ),
                            IconButton(
                              key: const Key('bodock_tbp_capture_button'),
                              tooltip: '판서 합성 캡처 (PNG)',
                              onPressed: _captureScreen,
                              icon: const Icon(
                                Icons.camera_alt_outlined,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Textbook WebView + Pen Overlay + Relative Hotspot Pins
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _resolvingPackage
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : validUrl
                                    ? RepaintBoundary(
                                        key: _captureKey,
                                        child: LayoutBuilder(
                                          key: const Key(
                                            'bodock_tbp_viewer_surface',
                                          ),
                                          builder: (context, constraints) {
                                            final surfW = constraints.maxWidth;
                                            final surfH = constraints.maxHeight;
                                            _surfaceSize = Size(surfW, surfH);
                                            WidgetsBinding.instance
                                                .addPostFrameCallback((_) {
                                              if (mounted) {
                                                _applyZoomFactorForWidth(surfW);
                                              }
                                            });
                                            return Listener(
                                              key: _surfaceKey,
                                              behavior:
                                                  HitTestBehavior.translucent,
                                              onPointerDown: (event) {
                                                if (event.kind ==
                                                        PointerDeviceKind
                                                            .mouse &&
                                                    event.buttons !=
                                                        kPrimaryButton) {
                                                  return;
                                                }
                                                _showLaserAt(
                                                  event.localPosition,
                                                );
                                                _onSmartPointerDown(event);
                                              },
                                              onPointerMove: (event) {
                                                if (event.kind ==
                                                        PointerDeviceKind
                                                            .mouse &&
                                                    event.buttons !=
                                                        kPrimaryButton) {
                                                  return;
                                                }
                                                _showLaserAt(
                                                  event.localPosition,
                                                );
                                                _onSmartPointerMove(event);
                                              },
                                              onPointerHover: (event) {
                                                if (isLaserActive) {
                                                  _showLaserAt(
                                                    event.localPosition,
                                                  );
                                                }
                                              },
                                              onPointerUp: (_) {
                                                if (isLaserActive) {
                                                  _laserFadeTimer?.cancel();
                                                  _laserFadeTimer = Timer(
                                                    const Duration(
                                                      milliseconds: 300,
                                                    ),
                                                    () {
                                                      if (mounted) {
                                                        setState(
                                                          () => _laserVisible =
                                                              false,
                                                        );
                                                      }
                                                    },
                                                  );
                                                }
                                                _onSmartPointerUp();
                                              },
                                              onPointerCancel: (_) =>
                                                  _onSmartPointerUp(),
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.translucent,
                                                onSecondaryTapDown: (details) {
                                                  _recordSurfacePointer(
                                                    details.localPosition,
                                                    surfW,
                                                    surfH,
                                                  );
                                                },
                                                onSecondaryTapUp: (details) {
                                                  _recordSurfacePointer(
                                                    details.localPosition,
                                                    surfW,
                                                    surfH,
                                                  );
                                                  if (surfW <= 0 ||
                                                      surfH <= 0) {
                                                    return;
                                                  }
                                                  final rx = (details
                                                              .localPosition
                                                              .dx /
                                                          surfW)
                                                      .clamp(0.0, 1.0);
                                                  final ry = (details
                                                              .localPosition
                                                              .dy /
                                                          surfH)
                                                      .clamp(0.0, 1.0);
                                                  unawaited(
                                                    _showTbpContextMenu(
                                                      rx: rx,
                                                      ry: ry,
                                                    ),
                                                  );
                                                },
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                  child: DecoratedBox(
                                                    decoration: BoxDecoration(
                                                      border: Border.all(
                                                        color: Colors.black
                                                            .withValues(
                                                          alpha: 0.12,
                                                        ),
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        10,
                                                      ),
                                                    ),
                                                    child: Stack(
                                                      fit: StackFit.expand,
                                                      children: [
                                                        if (!kIsWeb && !_isClosing)
                                                          RepaintBoundary(
                                                            key: _pageOnlyKey,
                                                            child: ExcludeFocus(
                                                              excluding: _subModalOpenCount > 0,
                                                              child: IgnorePointer(
                                                                ignoring: _subModalOpenCount > 0,
                                                                child: BodockNativeWebView(
                                                            key: ValueKey(
                                                              'bodock_tbp_webview_${activeUrl.hashCode}_$_webViewReloadNonce',
                                                            ),
                                                            controller:
                                                                _webViewController,
                                                            initialUrl:
                                                                activeUrl,
                                                            initialDocumentScripts:
                                                                const <String>[
                                                              _BodockTbpViewerDialogState
                                                                  .webViewEscapeBridgeScript,
                                                            ],
                                                            onJsMessage:
                                                                _onWebViewJsMessage,
                                                            onRetry: () =>
                                                                _handleWebViewRetry(
                                                              isAuto: false,
                                                            ),
                                                            loadTimeout: const Duration(
                                                              seconds: 15,
                                                            ),
                                                            onPageStarted: (_) {
                                                              _startBlankScreenWatchdog();
                                                              unawaited(
                                                                _installWebViewEscapeBridge(),
                                                              );
                                                              if (mounted &&
                                                                  (_webViewPageLoaded ||
                                                                      _webViewContentReady ||
                                                                      _webViewError ||
                                                                      _webViewBlankTimedOut)) {
                                                                setState(() {
                                                                  _webViewPageLoaded = false;
                                                                  _webViewContentReady = false;
                                                                  _webViewBlankTimedOut = false;
                                                                  _webViewError = false;
                                                                });
                                                              }
                                                            },
                                                            onPageFinished:
                                                                (_) {
                                                              if (mounted &&
                                                                  (!_webViewPageLoaded || _webViewError)) {
                                                                setState(() {
                                                                  _webViewPageLoaded = true;
                                                                  _webViewError = false;
                                                                });
                                                              }
                                                              _startContentReadinessPolling();
                                                              _dhashEngine
                                                                  .requestHashNow(
                                                                    force: true,
                                                                  );
                                                              _dhashEngine
                                                                  .triggerBurstCapture(
                                                                    immediate:
                                                                        false,
                                                                  );
                                                              _applyZoomFactorForWidth(
                                                                surfW,
                                                              );
                                                              unawaited(
                                                                _installWebViewEscapeBridge(),
                                                              );
                                                              _schedulePageDhashCapture();
                                                            },
                                                            onError: (_) {
                                                              if (!mounted || _isClosing) return;
                                                              _cancelBlankScreenWatchdog();
                                                              if (!_autoRetriedOnce) {
                                                                _autoRetriedOnce = true;
                                                                _handleWebViewRetry(
                                                                  isAuto: true,
                                                                );
                                                                return;
                                                              }
                                                              setState(() {
                                                                _webViewPageLoaded = true;
                                                                _webViewError = true;
                                                                _webViewBlankTimedOut = true;
                                                              });
                                                            },
                                                            backgroundColor:
                                                                Colors.white,
                                                          ))),
                                                          ),
                                                        if (!kIsWeb &&
                                                            !_isClosing &&
                                                            !_webViewContentReady &&
                                                            !_webViewError &&
                                                            !_webViewBlankTimedOut &&
                                                            _shouldRunBlankScreenProbe)
                                                          IgnorePointer(
                                                            child: ColoredBox(
                                                              key: const Key('bodock_tbp_loading_overlay'),
                                                              color: const Color(0xFFF6F7FB),
                                                              child: Center(
                                                                child: Column(
                                                                  mainAxisSize: MainAxisSize.min,
                                                                  children: const [
                                                                    CircularProgressIndicator(strokeWidth: 2.5),
                                                                    SizedBox(height: 12),
                                                                    Text(
                                                                      '교과서 화면을 불러오는 중입니다...',
                                                                      style: TextStyle(fontSize: 13, color: Color(0xFF4B5563)),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        if (!kIsWeb &&
                                                            !_isClosing &&
                                                            (_webViewError ||
                                                                _webViewBlankTimedOut))
                                                          ColoredBox(
                                                            key: const Key('bodock_tbp_blank_retry_overlay'),
                                                            color: const Color(0xFFF8FAFC),
                                                            child: Center(
                                                              child: Padding(
                                                                padding: const EdgeInsets.all(24),
                                                                child: Column(
                                                                  mainAxisSize: MainAxisSize.min,
                                                                  children: [
                                                                    const Icon(
                                                                      Icons.refresh_rounded,
                                                                      size: 36,
                                                                      color: Color(0xFF475569),
                                                                    ),
                                                                    const SizedBox(height: 12),
                                                                    const Text(
                                                                      '교과서 화면이 표시되지 않았습니다.',
                                                                      style: TextStyle(
                                                                        fontSize: 15,
                                                                        fontWeight: FontWeight.w600,
                                                                        color: Color(0xFF0F172A),
                                                                      ),
                                                                    ),
                                                                    const SizedBox(height: 6),
                                                                    const Text(
                                                                      '다시 시도를 누르거나 외부 브라우저로 열어 주세요.',
                                                                      style: TextStyle(
                                                                        fontSize: 13,
                                                                        color: Color(0xFF475569),
                                                                      ),
                                                                    ),
                                                                    const SizedBox(height: 16),
                                                                    Wrap(
                                                                      spacing: 10,
                                                                      children: [
                                                                        FilledButton.icon(
                                                                          key: const Key('bodock_tbp_retry_button'),
                                                                          onPressed: () =>
                                                                              _handleWebViewRetry(
                                                                            isAuto: false,
                                                                          ),
                                                                          icon: const Icon(
                                                                            Icons.refresh_rounded,
                                                                            size: 16,
                                                                          ),
                                                                          label: const Text('다시 시도'),
                                                                        ),
                                                                        OutlinedButton.icon(
                                                                          onPressed: () => unawaited(
                                                                            widget.onOpenExternal(),
                                                                          ),
                                                                          icon: const Icon(
                                                                            Icons.open_in_new_rounded,
                                                                            size: 16,
                                                                          ),
                                                                          label: const Text('외부 브라우저로 열기'),
                                                                        ),
                                                                      ],
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        Positioned.fill(
                                                          child:
                                                              BodockNativePenEngine(
                                                            key: const Key(
                                                              'bodock_tbp_pen_overlay',
                                                            ),
                                                            controller:
                                                                _penController,
                                                            onSecondaryTap: (p) {
                                                              if (surfW <= 0 ||
                                                                  surfH <= 0) {
                                                                return;
                                                              }
                                                              unawaited(
                                                                _showTbpContextMenu(
                                                                  rx: (p.dx /
                                                                          surfW)
                                                                      .clamp(
                                                                    0.0,
                                                                    1.0,
                                                                  ),
                                                                  ry: (p.dy /
                                                                          surfH)
                                                                      .clamp(
                                                                    0.0,
                                                                    1.0,
                                                                  ),
                                                                ),
                                                              );
                                                            },
                                                          ),
                                                        ),
                                                        // Relative-coordinate hotspot pin overlay (Boardest style)
                                                        for (final hs
                                                            in pageHotspots)
                                                          if (hs.hasPinPosition &&
                                                              surfW > 0 &&
                                                              surfH > 0)
                                                            _buildHotspotPin(
                                                              hs: hs,
                                                              surfaceWidth:
                                                                  surfW,
                                                              surfaceHeight:
                                                                  surfH,
                                                              interactable:
                                                                  !isDrawMode,
                                                            ),
                                                        // Laser pointer fade-glow spotlight overlay
                                                        if (isLaserActive &&
                                                            _laserPosition !=
                                                                null)
                                                          Positioned(
                                                            left: _laserPosition!
                                                                    .dx -
                                                                12,
                                                            top: _laserPosition!
                                                                    .dy -
                                                                12,
                                                            child:
                                                                IgnorePointer(
                                                              child:
                                                                  AnimatedOpacity(
                                                                key: const Key(
                                                                  'bodock_tbp_laser_pointer',
                                                                ),
                                                                opacity:
                                                                    _laserVisible
                                                                        ? 1.0
                                                                        : 0.0,
                                                                duration:
                                                                    const Duration(
                                                                  milliseconds:
                                                                      220,
                                                                ),
                                                                child:
                                                                    Container(
                                                                  width: 24,
                                                                  height: 24,
                                                                  decoration:
                                                                      BoxDecoration(
                                                                    shape: BoxShape
                                                                        .circle,
                                                                    color: const Color(
                                                                      0xFFFF2A6D,
                                                                    ),
                                                                    boxShadow: [
                                                                      BoxShadow(
                                                                        color: const Color(
                                                                          0xFFFF2A6D,
                                                                        ).withValues(
                                                                          alpha:
                                                                              0.85,
                                                                        ),
                                                                        blurRadius:
                                                                            18,
                                                                        spreadRadius:
                                                                            6,
                                                                      ),
                                                                      const BoxShadow(
                                                                        color: Colors
                                                                            .white,
                                                                        blurRadius:
                                                                            6,
                                                                      ),
                                                                    ],
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        // Left/Right 44×74 touch page-turn buttons (Boardest style)
                                                        Positioned(
                                                          left: 8,
                                                          top: 0,
                                                          bottom: 0,
                                                          child: Center(
                                                            child:
                                                                _buildTouchNavButton(
                                                              isNext: false,
                                                            ),
                                                          ),
                                                        ),
                                                        Positioned(
                                                          right: 8,
                                                          top: 0,
                                                          bottom: 0,
                                                          child: Center(
                                                            child:
                                                                _buildTouchNavButton(
                                                              isNext: true,
                                                            ),
                                                          ),
                                                        ),
                                                        // Toast feedback pill
                                                        if (_feedbackMessage
                                                            .isNotEmpty)
                                                          Positioned(
                                                            bottom: 18,
                                                            left: 0,
                                                            right: 0,
                                                            child: Center(
                                                              child:
                                                                  IgnorePointer(
                                                                child:
                                                                    Container(
                                                                  key:
                                                                      const Key(
                                                                    'bodock_tbp_toast_feedback',
                                                                  ),
                                                                  padding:
                                                                      const EdgeInsets
                                                                          .symmetric(
                                                                    horizontal:
                                                                        18,
                                                                    vertical: 9,
                                                                  ),
                                                                  decoration:
                                                                      BoxDecoration(
                                                                    color: const Color(
                                                                      0xFF16161A,
                                                                    ).withValues(
                                                                      alpha:
                                                                          0.92,
                                                                    ),
                                                                    borderRadius:
                                                                        BorderRadius.circular(
                                                                      20,
                                                                    ),
                                                                    border: Border
                                                                        .all(
                                                                      color: const Color(
                                                                        0xFF00F5D4,
                                                                      ),
                                                                      width:
                                                                          1.2,
                                                                    ),
                                                                    boxShadow: [
                                                                      BoxShadow(
                                                                        color: const Color(
                                                                          0xFF00F5D4,
                                                                        ).withValues(
                                                                          alpha:
                                                                              0.2,
                                                                        ),
                                                                        blurRadius:
                                                                            12,
                                                                      ),
                                                                    ],
                                                                  ),
                                                                  child: Text(
                                                                    _feedbackMessage,
                                                                    style:
                                                                        const TextStyle(
                                                                      color: Colors
                                                                          .white,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold,
                                                                      fontSize:
                                                                          13,
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      )
                                    : Center(
                                        child: Text(
                                          _packageError ??
                                              '유효한 TBP URL이 아닙니다.',
                                        ),
                                      ),
                          ),
                          if (pageHotspots.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            SingleChildScrollView(
                              key: const Key('bodock_tbp_hotspot_bar'),
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.attach_file_rounded,
                                    size: 15,
                                  ),
                                  const SizedBox(width: 4),
                                  for (final hs in pageHotspots)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ActionChip(
                                        label: Text(hs.title),
                                        onPressed: () async {
                                          if (widget.onOpenHotspotUrl != null) {
                                            await widget
                                                .onOpenHotspotUrl!(hs.url);
                                          }
                                        },
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              // Bottom page navigation bar
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const Key('bodock_tbp_prev_page_button'),
                    onPressed: _currentPage > 1 ||
                            _webViewController.engineName != 'headless'
                        ? () => _onNavButtonPressed(false)
                        : null,
                    icon: const Icon(Icons.chevron_left_rounded, size: 18),
                    label: const Text('이전 쪽'),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$_currentPage 쪽',
                        key: const Key('bodock_tbp_page_label'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (_currentDhash.isNotEmpty)
                        Text(
                          _currentDhash,
                          key: const Key('bodock_tbp_dhash_label'),
                          style: const TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                            color: Colors.black54,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  OutlinedButton.icon(
                    key: const Key('bodock_tbp_next_page_button'),
                    onPressed: () => _onNavButtonPressed(true),
                    icon: const Icon(Icons.chevron_right_rounded, size: 18),
                    label: const Text('다음 쪽'),
                  ),
                  const SizedBox(width: 14),
                  Listener(
                    key: const Key('bodock_tbp_page_input_listener'),
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) => _focusPageJumpInputOnPointerDown(),
                    child: SizedBox(
                      width: 68,
                      height: 34,
                      child: TextField(
                        key: const Key('bodock_tbp_page_input'),
                        controller: _pageJumpController,
                        focusNode: _pageJumpFocusNode,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.go,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13),
                        decoration: InputDecoration(
                          hintText: '$_currentPage',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 7,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.outline,
                              width: 1.0,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2.0,
                            ),
                          ),
                        ),
                        onTap: _reclaimHostFocusThrottled,
                        onChanged: (value) => _pageJumpDraft = value,
                        onSubmitted: _onPageJumpSubmitted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonal(
                    key: const Key('bodock_tbp_page_go_button'),
                    focusNode: _pageJumpGoFocusNode,
                    onPressed: () => unawaited(
                      _onPageJumpSubmitted(
                        _pageJumpController.text.trim().isNotEmpty
                            ? _pageJumpController.text
                            : _pageJumpDraft,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('GO'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    ),
    );
  }

  Widget _buildHotspotPin({
    required BodockTbpHotspot hs,
    required double surfaceWidth,
    required double surfaceHeight,
    required bool interactable,
  }) {
    final meta = BodockTbpHotspotMeta.resolve(hs.type);
    final emoji = hs.icon ?? meta.$3;
    final color = meta.$4;
    final left = ((hs.rx ?? 0.5) * surfaceWidth - 20)
        .clamp(4.0, (surfaceWidth - 150).clamp(4.0, double.infinity));
    final top = ((hs.ry ?? 0.5) * surfaceHeight - 18)
        .clamp(4.0, (surfaceHeight - 44).clamp(4.0, double.infinity));

    return Positioned(
      key: Key('bodock_tbp_hotspot_pin_${hs.id}'),
      left: left,
      top: top,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: interactable ? 1.0 : 0.55,
        child: GestureDetector(
          onTap: interactable
              ? () async {
                  if (widget.onOpenHotspotUrl != null) {
                    await widget.onOpenHotspotUrl!(hs.url);
                  }
                }
              : null,
          onSecondaryTap: () => unawaited(
            _showTbpContextMenu(
              rx: hs.rx ?? 0.5,
              ry: hs.ry ?? 0.5,
              existing: hs,
            ),
          ),
          onLongPress: () => unawaited(
            _showAddHotspotPinModal(
              rx: hs.rx ?? 0.5,
              ry: hs.ry ?? 0.5,
              existing: hs,
            ),
          ),
          child: Tooltip(
            message: '${hs.title} (클릭: 열기 / 우클릭·길게누르기: 편집·삭제)',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFF16161A).withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: interactable ? color : Colors.white38,
                  width: 1.8,
                ),
                boxShadow: interactable
                    ? [
                        BoxShadow(
                          color: color.withValues(alpha: 0.35),
                          blurRadius: 8,
                        ),
                      ]
                    : const [],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(emoji, style: const TextStyle(fontSize: 13)),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      hs.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarActionButton extends StatelessWidget {
  const _SidebarActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? scheme.onPrimaryContainer : null,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onPrimaryContainer : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewClassDialog extends StatefulWidget {
  const _NewClassDialog();

  @override
  State<_NewClassDialog> createState() => _NewClassDialogState();
}

class _NewClassDialogState extends State<_NewClassDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('bodock_tbp_new_class_dialog'),
      title: const Text('새 학급 추가'),
      content: TextField(
        key: const Key('bodock_tbp_new_class_input'),
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: '예: 4반, 특별반',
        ),
        onSubmitted: (val) => Navigator.of(context).pop(val.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_tbp_new_class_confirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('추가'),
        ),
      ],
    );
  }
}

class _HotspotPinDialogResult {
  const _HotspotPinDialogResult({
    required this.action,
    this.title = '',
    this.url = '',
    this.selectedType = 'url',
  });

  final String action;
  final String title;
  final String url;
  final String selectedType;
}

class _HotspotPinDialog extends StatefulWidget {
  const _HotspotPinDialog({
    required this.isEdit,
    required this.clampedRx,
    required this.clampedRy,
    required this.currentDhash,
    required this.initialTitle,
    required this.initialUrl,
    required this.initialSelectedType,
  });

  final bool isEdit;
  final double clampedRx;
  final double clampedRy;
  final String currentDhash;
  final String initialTitle;
  final String initialUrl;
  final String initialSelectedType;

  @override
  State<_HotspotPinDialog> createState() => _HotspotPinDialogState();
}

class _HotspotPinDialogState extends State<_HotspotPinDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _urlCtrl;
  late String _selectedType;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.initialTitle);
    _urlCtrl = TextEditingController(text: widget.initialUrl);
    _selectedType = widget.initialSelectedType;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final meta = BodockTbpHotspotMeta.resolve(_selectedType);
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (ModalRoute.of(context)?.isCurrent == true &&
              Navigator.of(context).canPop()) {
            Navigator.of(context)
                .pop(const _HotspotPinDialogResult(action: 'cancel'));
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: AlertDialog(
      key: const Key('bodock_tbp_hotspot_pin_dialog'),
      title: Row(
        children: [
          Text(meta.$3, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.isEdit ? '핫스팟 핀 편집' : '핫스팟 핀 추가',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            'X ${(widget.clampedRx * 100).toStringAsFixed(0)}% · Y ${(widget.clampedRy * 100).toStringAsFixed(0)}%',
            style: const TextStyle(fontSize: 11, color: Colors.black54),
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.currentDhash.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '페이지 해시: ${widget.currentDhash}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            TextField(
              key: const Key('bodock_tbp_pin_title_input'),
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: '핫스팟 이름',
                hintText: '예: 탐구 영상 / 활동지 PDF',
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: const Key('bodock_tbp_pin_type_dropdown'),
              initialValue: _selectedType,
              decoration: const InputDecoration(labelText: '자료 유형'),
              items: [
                for (final t in BodockTbpHotspotMeta.types)
                  DropdownMenuItem(
                    value: t.$1,
                    child: Text('${t.$3} ${t.$2}'),
                  ),
              ],
              onChanged: (v) {
                if (v != null) {
                  setState(() => _selectedType = v);
                }
              },
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('bodock_tbp_pin_url_input'),
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL 또는 파일 경로',
                hintText: 'https://...',
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.isEdit)
          TextButton(
            key: const Key('bodock_tbp_pin_delete_button'),
            onPressed: () => Navigator.of(context).pop(
              const _HotspotPinDialogResult(action: 'delete'),
            ),
            child: const Text('삭제'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(
            const _HotspotPinDialogResult(action: 'cancel'),
          ),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_tbp_pin_save_button'),
          onPressed: () {
            if (_selectedType != 'memo' && _urlCtrl.text.trim().isEmpty) {
              return;
            }
            Navigator.of(context).pop(
              _HotspotPinDialogResult(
                action: 'save',
                title: _titleCtrl.text.trim(),
                url: _urlCtrl.text.trim(),
                selectedType: _selectedType,
              ),
            );
          },
          child: Text(widget.isEdit ? '저장' : '핀 추가'),
        ),
      ],
    )));
  }
}

class _HotspotsListDialog extends StatefulWidget {
  const _HotspotsListDialog({
    required this.currentPage,
    required this.currentDhash,
    required this.getActiveHotspots,
    required this.onDeleteHotspot,
    required this.onAddHotspot,
    this.onOpenHotspotUrl,
  });

  final int currentPage;
  final String currentDhash;
  final List<BodockTbpHotspot> Function() getActiveHotspots;
  final Future<void> Function(String url)? onOpenHotspotUrl;
  final Future<void> Function(String id) onDeleteHotspot;
  final Future<void> Function(String title, String rawUrl) onAddHotspot;

  @override
  State<_HotspotsListDialog> createState() => _HotspotsListDialogState();
}

class _HotspotsListDialogState extends State<_HotspotsListDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _urlCtrl;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController();
    _urlCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pageHotspots = widget.getActiveHotspots();
    return AlertDialog(
      key: const Key('bodock_tbp_hotspots_dialog'),
      title: Text('${widget.currentPage} 쪽 자료 · 핫스팟 (BBplus)'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.currentDhash.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '페이지 dHash: ${widget.currentDhash}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            if (pageHotspots.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '현재 쪽에 등록된 자료가 없습니다. 화면 우클릭으로 핀을 추가할 수도 있습니다.',
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: pageHotspots.length,
                  itemBuilder: (_, idx) {
                    final hs = pageHotspots[idx];
                    final meta = BodockTbpHotspotMeta.resolve(hs.type);
                    return ListTile(
                      dense: true,
                      leading: Text(
                        hs.icon ?? meta.$3,
                        style: const TextStyle(fontSize: 18),
                      ),
                      title: Text(hs.title),
                      subtitle: Text(
                        hs.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () async {
                        if (widget.onOpenHotspotUrl != null) {
                          await widget.onOpenHotspotUrl!(hs.url);
                        }
                      },
                      trailing: IconButton(
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                        ),
                        onPressed: () async {
                          await widget.onDeleteHotspot(hs.id);
                          if (mounted) setState(() {});
                        },
                      ),
                    );
                  },
                ),
              ),
            const Divider(),
            TextField(
              key: const Key('bodock_tbp_hotspot_title_input'),
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: '자료 이름',
                hintText: '예: 참고 영상 / 활동지 PDF',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('bodock_tbp_hotspot_url_input'),
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL 또는 파일 경로',
                hintText: 'https://...',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('닫기'),
        ),
        FilledButton(
          key: const Key('bodock_tbp_hotspot_add_button'),
          onPressed: () async {
            final rawUrl = _urlCtrl.text.trim();
            if (rawUrl.isEmpty) return;
            final title = _titleCtrl.text.trim();
            _titleCtrl.clear();
            _urlCtrl.clear();
            await widget.onAddHotspot(title, rawUrl);
            if (mounted) setState(() {});
          },
          child: const Text('등록'),
        ),
      ],
    );
  }
}
