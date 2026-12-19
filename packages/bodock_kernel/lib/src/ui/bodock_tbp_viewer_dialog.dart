import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../evc/bodock_native_pen_engine.dart';
import '../evc/bodock_native_webview.dart';
import '../services/bodock_tbp_link_service.dart';
import 'bodock_tbp_capture_stub.dart'
    if (dart.library.io) 'bodock_tbp_capture_io.dart';
import 'bodock_tbp_dhash_engine.dart';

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
          low = (low << 1) | bit;
        } else {
          high = (high << 1) | bit;
        }
        bitIndex++;
      }
    }
    return '${high.toRadixString(16).padLeft(8, '0')}'
        '${low.toRadixString(16).padLeft(8, '0')}';
  }

  /// Computes Hamming distance between two 16-char hex dHash strings.
  static int hammingDistance(String hexA, String hexB) {
    if (hexA.length != 16 || hexB.length != 16) return 64;
    final hiA = int.tryParse(hexA.substring(0, 8), radix: 16);
    final loA = int.tryParse(hexA.substring(8, 16), radix: 16);
    final hiB = int.tryParse(hexB.substring(0, 8), radix: 16);
    final loB = int.tryParse(hexB.substring(8, 16), radix: 16);
    if (hiA == null || loA == null || hiB == null || loB == null) return 64;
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
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return null;
      return computeFromRgba(
        byteData.buffer.asUint8List(),
        image.width,
        image.height,
      );
    } catch (_) {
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
    final page = (json['page'] as num?)?.toInt() ?? 0;
    if (page < 1) return null;
    final label = (json['label'] ?? '$page 쪽').toString().trim();
    final createdAtMs = (json['createdAtMs'] as num?)?.toInt() ?? 0;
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
  final double? rx;
  final double? ry;
  final String? type;
  final String? icon;
  final String title;
  final String url;
  final int createdAtMs;

  bool get hasPinPosition => rx != null && ry != null;

  bool matchesPage(int currentPage, String? currentHash) {
    final cur = currentHash?.trim();
    final hasCur = cur != null && cur.isNotEmpty && cur != 'default';
    final d = dhash?.trim();
    if (d != null && d.isNotEmpty && hasCur) {
      if (d == cur) return true;
      if (d.length == 16 && cur.length == 16) {
        return BodockTbpDhashEngine.hammingDistance(cur, d) <= 6;
      }
      return false;
    }

    if (page == currentPage) return true;

    final ph = pageHash?.trim();
    if (hasCur && ph != null && ph.isNotEmpty) {
      if (ph == cur) return true;
      if (ph.length == 16 && cur.length == 16) {
        return BodockTbpPageDHash.hammingDistance(cur, ph) <= 6;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'page': page,
        if (pageHash != null && pageHash!.isNotEmpty) 'pageHash': pageHash,
        if (dhash != null && dhash!.isNotEmpty) 'dhash': dhash,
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
    final page = (json['page'] as num?)?.toInt() ?? 1;
    final title = (json['title'] ?? json['name'] ?? '').toString().trim();
    final url = (json['url'] ?? json['value'] ?? '').toString().trim();
    if (url.isEmpty) return null;
    final hash = json['pageHash']?.toString().trim();
    final dhash = json['dhash']?.toString().trim();
    final rx = (json['rx'] as num?)?.toDouble() ??
        (json['x'] as num?)?.toDouble();
    final ry = (json['ry'] as num?)?.toDouble() ??
        (json['y'] as num?)?.toDouble();
    final type = json['type']?.toString().trim();
    final icon = json['icon']?.toString().trim();
    return BodockTbpHotspot(
      id: id.isEmpty ? 'hs_${json['createdAtMs'] ?? 0}' : id,
      page: page < 1 ? 1 : page,
      pageHash: (hash != null && hash.isNotEmpty) ? hash : null,
      dhash: (dhash != null && dhash.isNotEmpty) ? dhash : null,
      rx: rx?.clamp(0.02, 0.98),
      ry: ry?.clamp(0.02, 0.98),
      type: (type != null && type.isNotEmpty) ? type : null,
      icon: (icon != null && icon.isNotEmpty) ? icon : null,
      title: title.isEmpty ? '수업 자료' : title,
      url: url,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Persisted annotation, bookmark, and hotspot state for a single TBP URL.
///
/// Backward-compatible with v1 (`currentPage`, `pages`, `bookmarks`, `hotspots`)
/// and extended with Boardest JS page-hash maps (`currentDhash`, `hashStrokes`).
class BodockTbpViewerStateData {
  const BodockTbpViewerStateData({
    this.currentPage = 1,
    this.currentDhash = '',
    this.pageStrokesJson = const <int, String>{},
    this.hashStrokesJson = const <String, String>{},
    this.bookmarks = const <BodockTbpBookmark>[],
    this.hotspots = const <BodockTbpHotspot>[],
  });

  final int currentPage;
  final String currentDhash;
  final Map<int, String> pageStrokesJson;
  final Map<String, String> hashStrokesJson;
  final List<BodockTbpBookmark> bookmarks;
  final List<BodockTbpHotspot> hotspots;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'currentPage': currentPage,
        if (currentDhash.isNotEmpty) 'currentDhash': currentDhash,
        'pages': <String, dynamic>{
          for (final entry in pageStrokesJson.entries)
            '${entry.key}': entry.value,
        },
        if (hashStrokesJson.isNotEmpty) 'hashStrokes': hashStrokesJson,
        'bookmarks': bookmarks.map((b) => b.toJson()).toList(growable: false),
        'hotspots': hotspots.map((h) => h.toJson()).toList(growable: false),
      };

  factory BodockTbpViewerStateData.fromJson(Map<String, dynamic> json) {
    final page = ((json['currentPage'] as num?)?.toInt() ?? 1).clamp(1, 9999);
    final currentDhash = (json['currentDhash'] ?? '').toString().trim();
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
    final bookmarksOut = <BodockTbpBookmark>[];
    final rawBookmarks = json['bookmarks'];
    if (rawBookmarks is List) {
      for (final item in rawBookmarks) {
        if (item is Map) {
          final parsed =
              BodockTbpBookmark.fromJson(Map<String, dynamic>.from(item));
          if (parsed != null) bookmarksOut.add(parsed);
        }
      }
    }
    bookmarksOut.sort((a, b) => a.page.compareTo(b.page));

    final hotspotsOut = <BodockTbpHotspot>[];
    final rawHotspots = json['hotspots'];
    if (rawHotspots is List) {
      for (final item in rawHotspots) {
        if (item is Map) {
          final parsed =
              BodockTbpHotspot.fromJson(Map<String, dynamic>.from(item));
          if (parsed != null) hotspotsOut.add(parsed);
        }
      }
    }

    return BodockTbpViewerStateData(
      currentPage: page,
      currentDhash: currentDhash,
      pageStrokesJson: pagesOut,
      hashStrokesJson: hashStrokesOut,
      bookmarks: bookmarksOut,
      hotspots: hotspotsOut,
    );
  }
}

/// SharedPreferences store for per-URL, per-page/hash TBP annotations,
/// bookmarks, and BBplus hotspots.
class BodockTbpAnnotationStore {
  static String stableUrlDigest(String url) {
    var hash = 0x811c9dc5;
    for (final unit in url.trim().codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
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
    } catch (_) {}
    return const BodockTbpViewerStateData();
  }

  static Future<void> save(String url, BodockTbpViewerStateData data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKeyForUrl(url), jsonEncode(data.toJson()));
    } catch (_) {}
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('닫기'),
        ),
      ],
    );
  }
}

/// Desktop-only full-featured TBP smart textbook viewer dialog with:
/// - Vertical BBSidebar-style annotation toolbar
/// - Transparent pen overlay (`BodockNativePenEngine`)
/// - Boardest-ported JS page tracking engine (`BodockTbpDhashEngine`)
/// - Relative-coordinate (rx, ry) hotspot pin overlay with right-click modal
/// - Interaction <-> annotation mode toggle
/// - Per-URL, per-page & per-hash annotation & bookmark persistence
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
    this.penController,
    this.webViewController,
    this.dhashEngine,
  });

  final String title;
  final String url;
  final Future<void> Function() onOpenExternal;
  final Future<void> Function(String url)? onOpenHotspotUrl;
  final BodockPenController? penController;
  final BodockNativeWebViewController? webViewController;
  final BodockTbpDhashEngine? dhashEngine;

  @override
  State<BodockTbpViewerDialog> createState() => _BodockTbpViewerDialogState();
}

class _BodockTbpViewerDialogState extends State<BodockTbpViewerDialog> {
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

  int _currentPage = 1;
  String _currentDhash = '';
  Map<int, String> _pageStrokesJson = <int, String>{};
  Map<String, String> _hashStrokesJson = <String, String>{};
  List<BodockTbpBookmark> _bookmarks = <BodockTbpBookmark>[];
  List<BodockTbpHotspot> _hotspots = <BodockTbpHotspot>[];
  bool _isFullscreen = false;
  int _lastStrokeCount = 0;
  double _lastAppliedZoom = -1.0;

  @override
  void initState() {
    super.initState();
    _ownsPenController = widget.penController == null;
    _penController = widget.penController ?? BodockPenController();
    // Default mode is textbook interaction mode (passThrough = true).
    _penController.passThrough = true;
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
            unawaited(_showAddHotspotPinModal(rx: rx, ry: ry));
          },
          onNavigationRequested: (isNext) {
            if (!mounted) return;
            unawaited(_onNavButtonPressed(isNext));
          },
        );
    _webViewController.onJsMessage = _dhashEngine.onDhashMessage;
    if (!kIsWeb) {
      _dhashEngine.attachController(_webViewController);
    }

    unawaited(_restoreState());
  }

  @override
  void dispose() {
    _penController.removeListener(_onPenChanged);
    unawaited(_saveCurrentState());
    if (_ownsDhashEngine) {
      _dhashEngine.dispose();
    }
    if (_ownsWebViewController) {
      _webViewController.dispose();
    }
    if (_ownsPenController) {
      _penController.dispose();
    }
    super.dispose();
  }

  void _onPenChanged() {
    final count = _penController.strokes.length;
    if (count != _lastStrokeCount) {
      _lastStrokeCount = count;
      unawaited(_saveCurrentState());
    }
    if (mounted) setState(() {});
  }

  Future<void> _restoreState() async {
    final restored = await BodockTbpAnnotationStore.load(widget.url);
    if (!mounted) return;
    _currentPage = restored.currentPage;
    _currentDhash = restored.currentDhash;
    _pageStrokesJson = Map<int, String>.from(restored.pageStrokesJson);
    _hashStrokesJson = Map<String, String>.from(restored.hashStrokesJson);
    _bookmarks = List<BodockTbpBookmark>.from(restored.bookmarks);
    _hotspots = List<BodockTbpHotspot>.from(restored.hotspots);
    _dhashEngine.registerKnownHashes(_hashStrokesJson.keys);
    _dhashEngine.registerKnownHashes(
      _hotspots.map((h) => h.dhash ?? h.pageHash ?? ''),
    );
    _loadStrokesForCurrentState();
    setState(() {});
  }

  void _loadStrokesForCurrentState({bool allowPageFallback = true}) {
    String? raw;
    if (_currentDhash.isNotEmpty) {
      raw = _hashStrokesJson[_currentDhash];
    }
    if ((raw == null || raw.trim().isEmpty) && allowPageFallback) {
      raw = _pageStrokesJson[_currentPage];
    }
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        _penController.importJson(raw);
        _lastStrokeCount = _penController.strokes.length;
        return;
      } catch (_) {}
    }
    _penController.clear();
    _lastStrokeCount = 0;
  }

  void _snapshotCurrentStrokesIntoMaps() {
    final currentJson = _penController.exportJson();
    if (_penController.strokes.isEmpty) {
      _pageStrokesJson.remove(_currentPage);
      if (_currentDhash.isNotEmpty) {
        _hashStrokesJson.remove(_currentDhash);
      }
    } else {
      _pageStrokesJson[_currentPage] = currentJson;
      if (_currentDhash.isNotEmpty) {
        _hashStrokesJson[_currentDhash] = currentJson;
      }
    }
  }

  Future<void> _saveCurrentState() async {
    _snapshotCurrentStrokesIntoMaps();
    await BodockTbpAnnotationStore.save(
      widget.url,
      BodockTbpViewerStateData(
        currentPage: _currentPage,
        currentDhash: _currentDhash,
        pageStrokesJson: _pageStrokesJson,
        hashStrokesJson: _hashStrokesJson,
        bookmarks: _bookmarks,
        hotspots: _hotspots,
      ),
    );
  }

  void _onDhashDetected(String newHash) {
    if (!mounted || newHash.isEmpty || newHash == _currentDhash) return;
    // Persist strokes for the previous page/hash before switching.
    _snapshotCurrentStrokesIntoMaps();
    final prevPage = _currentPage;
    final parsedPage = BodockTbpDhashEngine.tryParsePageNumber(newHash);
    final pageChanged = parsedPage != null && parsedPage != prevPage;

    setState(() {
      _currentDhash = newHash;
      if (parsedPage != null) {
        _currentPage = parsedPage;
      }
    });
    _loadStrokesForCurrentState(allowPageFallback: pageChanged);
    unawaited(_saveCurrentState());
  }

  void _applyZoomFactorForWidth(double width) {
    if (kIsWeb || width <= 0) return;
    final targetZoom = (width / 1536.0).clamp(0.4, 2.5);
    if ((_lastAppliedZoom - targetZoom).abs() > 0.005) {
      _lastAppliedZoom = targetZoom;
      unawaited(_webViewController.setZoomFactor(targetZoom));
    }
  }

  Future<void> _onNavButtonPressed(bool isNext) async {
    final beforeHash = _currentDhash;
    await _dhashEngine.navigatePage(isNext: isNext);
    if (!mounted) return;
    // In headless/test environments without a live DOM WebView, fall back to
    // manual page stepping so the button still updates page state & strokes.
    if (_webViewController.engineName == 'headless' &&
        _currentDhash == beforeHash) {
      final target = _currentPage + (isNext ? 1 : -1);
      if (target >= 1) {
        await _goToPage(target);
      }
    }
  }

  Future<void> _goToPage(int targetPage) async {
    if (targetPage < 1 || targetPage == _currentPage) return;
    await _saveCurrentState();
    if (!mounted) return;
    setState(() {
      _currentPage = targetPage;
      if (_currentDhash.isNotEmpty) {
        final parsed = BodockTbpDhashEngine.tryParsePageNumber(_currentDhash);
        if (parsed != null && parsed != targetPage) {
          _currentDhash = '';
        }
      }
    });
    _loadStrokesForCurrentState(allowPageFallback: true);
    await _saveCurrentState();
  }

  bool get _isCurrentPageBookmarked =>
      _bookmarks.any((b) => b.page == _currentPage);

  List<BodockTbpHotspot> get _activeHotspots => _hotspots
      .where(
        (h) => h.matchesPage(
          _currentPage,
          _currentDhash.isNotEmpty ? _currentDhash : null,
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
    final selectedPage = await showDialog<int>(
      context: context,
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
    );
    if (selectedPage != null && mounted) {
      await _goToPage(selectedPage);
    }
  }

  Future<void> _showAddHotspotPinModal({
    required double rx,
    required double ry,
    BodockTbpHotspot? existing,
  }) async {
    final isEdit = existing != null;
    final clampedRx = rx.clamp(0.02, 0.98);
    final clampedRy = ry.clamp(0.02, 0.98);
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final urlCtrl = TextEditingController(text: existing?.url ?? '');
    var selectedType = BodockTbpHotspotMeta.resolve(existing?.type).$1;

    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final meta = BodockTbpHotspotMeta.resolve(selectedType);
          return AlertDialog(
            key: const Key('bodock_tbp_hotspot_pin_dialog'),
            title: Row(
              children: [
                Text(meta.$3, style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isEdit ? '핫스팟 핀 편집' : '핫스팟 핀 추가',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  'X ${(clampedRx * 100).toStringAsFixed(0)}% · Y ${(clampedRy * 100).toStringAsFixed(0)}%',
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
                  if (_currentDhash.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '페이지 해시: $_currentDhash',
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  TextField(
                    key: const Key('bodock_tbp_pin_title_input'),
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: '핫스팟 이름',
                      hintText: '예: 탐구 영상 / 활동지 PDF',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: const Key('bodock_tbp_pin_type_dropdown'),
                    initialValue: selectedType,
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
                        setModalState(() => selectedType = v);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('bodock_tbp_pin_url_input'),
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'URL 또는 파일 경로',
                      hintText: 'https://...',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              if (isEdit)
                TextButton(
                  key: const Key('bodock_tbp_pin_delete_button'),
                  onPressed: () => Navigator.of(ctx).pop('delete'),
                  child: const Text('삭제'),
                ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop('cancel'),
                child: const Text('취소'),
              ),
              FilledButton(
                key: const Key('bodock_tbp_pin_save_button'),
                onPressed: () {
                  if (urlCtrl.text.trim().isEmpty) return;
                  Navigator.of(ctx).pop('save');
                },
                child: Text(isEdit ? '저장' : '핀 추가'),
              ),
            ],
          );
        },
      ),
    );

    if (!mounted || result == null || result == 'cancel') return;
    if (result == 'delete' && existing != null) {
      setState(() {
        _hotspots.removeWhere((h) => h.id == existing.id);
      });
      await _saveCurrentState();
      return;
    }
    if (result == 'save') {
      final meta = BodockTbpHotspotMeta.resolve(selectedType);
      final rawUrl = urlCtrl.text.trim();
      final spot = BodockTbpHotspot(
        id: existing?.id ?? 'hs_${DateTime.now().millisecondsSinceEpoch}',
        page: existing?.page ?? _currentPage,
        pageHash: existing?.pageHash,
        dhash: existing?.dhash ??
            (_currentDhash.isNotEmpty ? _currentDhash : null),
        rx: clampedRx,
        ry: clampedRy,
        type: meta.$1,
        icon: meta.$3,
        title: titleCtrl.text.trim().isEmpty ? meta.$2 : titleCtrl.text.trim(),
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
    final titleCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final pageHotspots = _activeHotspots;
          return AlertDialog(
            key: const Key('bodock_tbp_hotspots_dialog'),
            title: Text('$_currentPage 쪽 자료 · 핫스팟 (BBplus)'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_currentDhash.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '페이지 dHash: $_currentDhash',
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
                                setState(() {
                                  _hotspots.removeWhere((h) => h.id == hs.id);
                                });
                                setDialogState(() {});
                                await _saveCurrentState();
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  const Divider(),
                  TextField(
                    key: const Key('bodock_tbp_hotspot_title_input'),
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: '자료 이름',
                      hintText: '예: 참고 영상 / 활동지 PDF',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('bodock_tbp_hotspot_url_input'),
                    controller: urlCtrl,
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
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('닫기'),
              ),
              FilledButton(
                key: const Key('bodock_tbp_hotspot_add_button'),
                onPressed: () async {
                  final rawUrl = urlCtrl.text.trim();
                  if (rawUrl.isEmpty) return;
                  final offsetCount = pageHotspots.length;
                  final rx = (0.2 + (offsetCount % 5) * 0.14).clamp(0.1, 0.88);
                  final ry = (0.22 + (offsetCount ~/ 5) * 0.14).clamp(0.15, 0.82);
                  final hs = BodockTbpHotspot(
                    id: 'hs_${DateTime.now().millisecondsSinceEpoch}',
                    page: _currentPage,
                    dhash: _currentDhash.isNotEmpty ? _currentDhash : null,
                    rx: rx,
                    ry: ry,
                    type: 'url',
                    icon: '🌐',
                    title: titleCtrl.text.trim().isEmpty
                        ? '수업 자료'
                        : titleCtrl.text.trim(),
                    url: rawUrl,
                    createdAtMs: DateTime.now().millisecondsSinceEpoch,
                  );
                  setState(() {
                    _hotspots.add(hs);
                  });
                  titleCtrl.clear();
                  urlCtrl.clear();
                  setDialogState(() {});
                  await _saveCurrentState();
                },
                child: const Text('등록'),
              ),
            ],
          );
        },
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
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;
      final bytes = byteData.buffer.asUint8List();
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
      _penController.passThrough = false;
      _penController.eraserMode = false;
      _penController.setHighlighter(false);
      _penController.setPartialEraser(false);
    });
  }

  void _selectHighlighterTool() {
    setState(() {
      _penController.passThrough = false;
      _penController.setHighlighter(true);
    });
  }

  void _selectEraserTool() {
    setState(() {
      _penController.passThrough = false;
      _penController.setPartialEraser(true);
    });
  }

  void _toggleMode() {
    setState(() {
      _penController.passThrough = !_penController.passThrough;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context).size;
    final dialogWidth =
        _isFullscreen ? mq.width : (mq.width * 0.95).clamp(320.0, 1600.0);
    final dialogHeight =
        _isFullscreen ? mq.height : (mq.height * 0.92).clamp(280.0, 1100.0);
    final validUrl = BodockTbpLink.isValidTbpUrl(widget.url);
    final isDrawMode = !_penController.passThrough;
    final isPenActive = isDrawMode &&
        !_penController.highlighterMode &&
        !_penController.partialEraserMode &&
        !_penController.eraserMode;
    final isHighlighterActive = isDrawMode && _penController.highlighterMode;
    final isEraserActive = isDrawMode && _penController.partialEraserMode;
    final pageHotspots = _activeHotspots;

    return Dialog(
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
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SelectableText(
                          widget.url,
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
                  if (validUrl)
                    FilledButton.tonalIcon(
                      key: const Key('bodock_tbp_open_external_button'),
                      onPressed: widget.onOpenExternal,
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('브라우저에서 열기'),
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
                    onPressed: () async {
                      await _saveCurrentState();
                      if (context.mounted) Navigator.of(context).pop();
                    },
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
                              tooltip: '실행 취소',
                              onPressed: _penController.canUndo
                                  ? _penController.undo
                                  : null,
                              icon: const Icon(Icons.undo_rounded, size: 18),
                            ),
                            IconButton(
                              key: const Key('bodock_tbp_redo_button'),
                              tooltip: '다시 실행',
                              onPressed: _penController.canRedo
                                  ? _penController.redo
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
                                    }
                                  : null,
                              icon: const Icon(
                                Icons.delete_sweep_rounded,
                                size: 18,
                              ),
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
                            child: validUrl
                                ? RepaintBoundary(
                                    key: _captureKey,
                                    child: LayoutBuilder(
                                      key: const Key(
                                        'bodock_tbp_viewer_surface',
                                      ),
                                      builder: (context, constraints) {
                                        final surfW = constraints.maxWidth;
                                        final surfH = constraints.maxHeight;
                                        _applyZoomFactorForWidth(surfW);
                                        return GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          onSecondaryTapUp: (details) {
                                            if (surfW <= 0 || surfH <= 0) {
                                              return;
                                            }
                                            final rx = (details.localPosition.dx /
                                                    surfW)
                                                .clamp(0.02, 0.98);
                                            final ry = (details.localPosition.dy /
                                                    surfH)
                                                .clamp(0.02, 0.98);
                                            unawaited(
                                              _showAddHotspotPinModal(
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
                                                      .withValues(alpha: 0.12),
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  if (!kIsWeb)
                                                    BodockNativeWebView(
                                                      key: ValueKey(
                                                        'bodock_tbp_webview_${widget.url.hashCode}',
                                                      ),
                                                      controller:
                                                          _webViewController,
                                                      initialUrl: widget.url,
                                                      onJsMessage: _dhashEngine
                                                          .onDhashMessage,
                                                      onPageFinished: (_) {
                                                        _dhashEngine
                                                            .requestHashNow();
                                                        _applyZoomFactorForWidth(
                                                          surfW,
                                                        );
                                                      },
                                                      backgroundColor:
                                                          Colors.white,
                                                    ),
                                                  Positioned.fill(
                                                    child:
                                                        BodockNativePenEngine(
                                                      key: const Key(
                                                        'bodock_tbp_pen_overlay',
                                                      ),
                                                      controller:
                                                          _penController,
                                                    ),
                                                  ),
                                                  // Relative-coordinate hotspot pin overlay (Boardest style)
                                                  for (final hs in pageHotspots)
                                                    if (hs.hasPinPosition &&
                                                        surfW > 0 &&
                                                        surfH > 0)
                                                      _buildHotspotPin(
                                                        hs: hs,
                                                        surfaceWidth: surfW,
                                                        surfaceHeight: surfH,
                                                        interactable:
                                                            !isDrawMode,
                                                      ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  )
                                : const Center(
                                    child: Text('유효한 TBP URL이 아닙니다.'),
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
                ],
              ),
            ],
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
            _showAddHotspotPinModal(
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
