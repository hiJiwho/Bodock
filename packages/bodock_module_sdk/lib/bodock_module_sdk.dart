library bodock_module_sdk;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

// =============================================================================
// 1. Manifest & 4-Tier BDM Specification Helper
// =============================================================================

/// 4-Tier BoDockMod tier classification.
enum BodockTier {
  system,
  first,
  second,
  third;

  String get id => name;

  String get bdmExtension {
    switch (this) {
      case BodockTier.system:
        return '.sys.BDM';
      case BodockTier.first:
      case BodockTier.second:
        return '.flutter.BDM';
      case BodockTier.third:
        return '.web.BDM';
    }
  }

  static BodockTier parse(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'system':
      case 'sys':
        return BodockTier.system;
      case 'first':
      case 'flutter':
        return BodockTier.first;
      case 'second':
        return BodockTier.second;
      case 'third':
      case 'web':
      default:
        return BodockTier.third;
    }
  }
}

/// Home Screen Widget size bucket derived from `(spanX, spanY)`.
enum BodockWidgetSize {
  micro,  // 1x1
  small,  // 2x1 or 1x2
  medium, // 2x2 or 3x2
  large;  // 3x3+ or 4x2+

  static BodockWidgetSize fromSpans(int spanX, int spanY) {
    final area = spanX * spanY;
    if (area <= 1) return BodockWidgetSize.micro;
    if (area <= 2) return BodockWidgetSize.small;
    if (area <= 6) return BodockWidgetSize.medium;
    return BodockWidgetSize.large;
  }
}

/// Home Screen Widget specification in schema v3 manifests (`first`, `second`, `third` only).
class BodockWidgetSpec {
  final String id;
  final String name;
  final bool enabled;
  final String entry;
  final int defaultSpanX;
  final int defaultSpanY;
  final int minSpanX;
  final int minSpanY;
  final int maxSpanX;
  final int maxSpanY;
  final int refreshSec;

  const BodockWidgetSpec({
    this.id = 'default',
    this.name = '',
    this.enabled = true,
    this.entry = 'buildWidget',
    this.defaultSpanX = 2,
    this.defaultSpanY = 2,
    this.minSpanX = 1,
    this.minSpanY = 1,
    this.maxSpanX = 4,
    this.maxSpanY = 4,
    this.refreshSec = 300,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        if (name.isNotEmpty) 'name': name,
        'enabled': enabled,
        'entry': entry,
        'defaultSpanX': defaultSpanX,
        'defaultSpanY': defaultSpanY,
        'minSpanX': minSpanX,
        'minSpanY': minSpanY,
        'maxSpanX': maxSpanX,
        'maxSpanY': maxSpanY,
        'refreshSec': refreshSec,
      };

  factory BodockWidgetSpec.fromJson(Map<String, dynamic> json) {
    return BodockWidgetSpec(
      id: (json['id'] ?? 'default').toString().trim().isEmpty
          ? 'default'
          : json['id'].toString().trim(),
      name: (json['name'] ?? '').toString().trim(),
      enabled: json['enabled'] != false,
      entry: (json['entry'] ?? 'buildWidget').toString(),
      defaultSpanX: ((json['defaultSpanX'] as num?)?.toInt() ?? 2).clamp(1, 6),
      defaultSpanY: ((json['defaultSpanY'] as num?)?.toInt() ?? 2).clamp(1, 6),
      minSpanX: ((json['minSpanX'] as num?)?.toInt() ?? 1).clamp(1, 6),
      minSpanY: ((json['minSpanY'] as num?)?.toInt() ?? 1).clamp(1, 6),
      maxSpanX: ((json['maxSpanX'] as num?)?.toInt() ?? 4).clamp(1, 6),
      maxSpanY: ((json['maxSpanY'] as num?)?.toInt() ?? 4).clamp(1, 6),
      refreshSec: () {
        final raw = (json['refreshSec'] as num?)?.toInt() ?? 300;
        return raw == 0 ? 0 : raw.clamp(10, 86400);
      }(),
    );
  }
}

/// Strongly typed v3 BoDockMod manifest representation and helper utilities.
class BodockManifest {
  final String id;
  final String name;
  final String description;
  final String version;
  final BodockTier tier;
  final List<String> modes;
  final bool hasUi;
  final bool hasBoot;
  final bool hasWidget;
  final BodockWidgetSpec? widget;
  final List<BodockWidgetSpec> widgets;
  final List<String> permissions;
  final String entryLibrary;
  final String? url;
  final String? sha256;
  final int? sizeBytes;
  final String? platform;

  const BodockManifest({
    required this.id,
    required this.name,
    required this.description,
    required this.version,
    required this.tier,
    this.modes = const ['classroom', 'teacher'],
    this.hasUi = true,
    this.hasBoot = false,
    bool hasWidget = false,
    BodockWidgetSpec? widget,
    List<BodockWidgetSpec> widgets = const [],
    this.permissions = const [],
    this.entryLibrary = 'package:bodock_module/main.dart',
    this.url,
    this.sha256,
    this.sizeBytes,
    this.platform,
  })  : hasWidget = tier == BodockTier.system ? false : hasWidget,
        widget = tier == BodockTier.system ? null : widget,
        widgets = tier == BodockTier.system ? const [] : widgets;

  String get bdmFileName => '$id${tier.bdmExtension}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'version': version,
        'tier': tier.id,
        'format': tier.bdmExtension.substring(1),
        'modes': modes,
        'hasUi': hasUi,
        'hasBoot': hasBoot,
        'hasWidget': tier == BodockTier.system ? false : hasWidget,
        if (tier != BodockTier.system && widget != null)
          'widget': widget!.toJson(),
        if (tier != BodockTier.system && widgets.isNotEmpty)
          'widgets': widgets.map((w) => w.toJson()).toList(growable: false),
        'permissions': permissions,
        'entryLibrary': entryLibrary,
        if (url != null) 'url': url,
        if (sha256 != null) 'sha256': sha256,
        if (sizeBytes != null) 'sizeBytes': sizeBytes,
        if (platform != null) 'platform': platform,
      };

  factory BodockManifest.fromJson(Map<String, dynamic> json) {
    final rawModes = (json['modes'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(growable: false) ??
        const ['classroom', 'teacher'];
    final rawPerms = (json['permissions'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(growable: false) ??
        const <String>[];
    final tier = BodockTier.parse((json['tier'] ?? 'first').toString());
    final rawWidget = json['widget'];
    final parsedWidget = (tier != BodockTier.system && rawWidget is Map)
        ? BodockWidgetSpec.fromJson(Map<String, dynamic>.from(rawWidget))
        : null;
    final rawWidgets = json['widgets'];
    final parsedWidgets = (tier != BodockTier.system && rawWidgets is List)
        ? rawWidgets
            .whereType<Map>()
            .map((m) => BodockWidgetSpec.fromJson(Map<String, dynamic>.from(m)))
            .toList(growable: false)
        : const <BodockWidgetSpec>[];
    final effectiveHasWidget = tier == BodockTier.system
        ? false
        : (json['hasWidget'] == true ||
            (parsedWidget?.enabled ?? false) ||
            parsedWidgets.any((w) => w.enabled));
    return BodockManifest(
      id: (json['id'] ?? '').toString().trim(),
      name: (json['name'] ?? json['id'] ?? '').toString().trim(),
      description: (json['description'] ?? '').toString().trim(),
      version: (json['version'] ?? '1.0.0').toString().trim(),
      tier: tier,
      modes: rawModes,
      hasUi: json['hasUi'] != false,
      hasBoot: json['hasBoot'] == true,
      hasWidget: effectiveHasWidget,
      widget: parsedWidget,
      widgets: parsedWidgets,
      permissions: rawPerms,
      entryLibrary: (json['entryLibrary'] ?? 'package:bodock_module/main.dart')
          .toString(),
      url: json['url']?.toString() ?? json['downloadUrl']?.toString(),
      sha256: json['sha256']?.toString(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt(),
      platform: json['platform']?.toString(),
    );
  }

  /// Compares two semantic version strings (e.g. `2.1.0` vs `2.0.9`).
  /// Returns negative if `a < b`, 0 if equal, positive if `a > b`.
  static int compareSemver(String a, String b) {
    List<int> parse(String v) {
      final clean = v.trim().replaceFirst(RegExp(r'^v'), '').split('-').first;
      return clean
          .split('.')
          .map((part) => int.tryParse(part.trim()) ?? 0)
          .toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final maxLen = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < maxLen; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// Validates that [moduleId] is canonical and prefix-free (no `sys-` or `mod-`).
  static bool isValidCanonicalId(String moduleId) {
    final trimmed = moduleId.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('sys-') || trimmed.startsWith('mod-')) return false;
    return RegExp(r'^[a-z0-9][a-z0-9-]{1,63}$').hasMatch(trimmed);
  }
}

// =============================================================================
// 2. Typed Root Bridge API Interfaces
// =============================================================================

/// HTTP response returned by [BodockNetApi].
class BodockHttpResponse {
  final bool ok;
  final int status;
  final Map<String, String> headers;
  final String body;
  final Uint8List? bodyBytes;
  final String? error;

  const BodockHttpResponse({
    required this.ok,
    required this.status,
    this.headers = const {},
    this.body = '',
    this.bodyBytes,
    this.error,
  });

  dynamic jsonOrNull() {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'status': status,
        'headers': headers,
        'body': body,
        if (error != null) 'error': error,
      };
}

/// Network API matching `BodockRootBridge.netFetch`.
abstract class BodockNetApi {
  Future<BodockHttpResponse> fetch({
    required String method,
    required String url,
    Map<String, String>? headers,
    Object? body,
    int timeoutSeconds = 15,
  });

  Future<BodockHttpResponse> get(
    String url, {
    Map<String, String>? headers,
    int timeoutSeconds = 15,
  }) =>
      fetch(
        method: 'GET',
        url: url,
        headers: headers,
        timeoutSeconds: timeoutSeconds,
      );

  Future<BodockHttpResponse> post(
    String url, {
    Map<String, String>? headers,
    Object? body,
    int timeoutSeconds = 15,
  }) =>
      fetch(
        method: 'POST',
        url: url,
        headers: headers,
        body: body,
        timeoutSeconds: timeoutSeconds,
      );

  Future<BodockHttpResponse> put(
    String url, {
    Map<String, String>? headers,
    Object? body,
    int timeoutSeconds = 15,
  }) =>
      fetch(
        method: 'PUT',
        url: url,
        headers: headers,
        body: body,
        timeoutSeconds: timeoutSeconds,
      );

  Future<BodockHttpResponse> patch(
    String url, {
    Map<String, String>? headers,
    Object? body,
    int timeoutSeconds = 15,
  }) =>
      fetch(
        method: 'PATCH',
        url: url,
        headers: headers,
        body: body,
        timeoutSeconds: timeoutSeconds,
      );

  Future<BodockHttpResponse> delete(
    String url, {
    Map<String, String>? headers,
    int timeoutSeconds = 15,
  }) =>
      fetch(
        method: 'DELETE',
        url: url,
        headers: headers,
        timeoutSeconds: timeoutSeconds,
      );
}

/// Persistent KV Storage API matching `BodockRootBridge.kvGet/kvSet/kvRemove`.
abstract class BodockKvApi {
  Future<String?> get(String key);
  Future<void> set(String key, String value);
  Future<void> remove(String key);

  Future<Map<String, dynamic>?> getJson(String key) async {
    final raw = await get(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (e) {
      debugPrint('[ModuleSdk] BodockKvApi.getJson($key) decode failed: $e');
    }
    return null;
  }

  Future<void> setJson(String key, Map<String, dynamic> value) =>
      set(key, jsonEncode(value));
}

/// File metadata entry returned by [BodockFsApi.list].
class BodockFsEntry {
  final String path;
  final String name;
  final bool isDirectory;
  final int sizeBytes;
  final int modifiedAtMs;

  const BodockFsEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    this.sizeBytes = 0,
    this.modifiedAtMs = 0,
  });

  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot).toLowerCase();
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'isDirectory': isDirectory,
        'sizeBytes': sizeBytes,
        'modifiedAtMs': modifiedAtMs,
        'extension': extension,
      };
}

/// Filesystem API matching `BodockRootBridge.fs*`.
abstract class BodockFsApi {
  Future<List<BodockFsEntry>> list(String dirPath, {bool recursive = false});
  Future<String> readText(String filePath);
  Future<void> writeText(String filePath, String content);
  Future<Uint8List> readBytes(String filePath);
  Future<void> writeBytes(String filePath, Uint8List bytes);
  Future<bool> exists(String path);
  Future<void> delete(String path);
}

/// ZIP archive API matching `BodockRootBridge.zipExtract/zipCreate`.
abstract class BodockZipApi {
  Future<Map<String, Uint8List>> extractBytes(Uint8List zipBytes);
  Future<Uint8List> createBytes(Map<String, Uint8List> files);
  Future<List<String>> listEntries(Uint8List zipBytes);
}

/// Cryptographic primitives matching `BodockRootBridge.crypto`.
abstract class BodockCryptoApi {
  String sha256Hex(String text);
  String sha256BytesHex(Uint8List bytes);
  String hmacSha256Hex(String key, String message);
  String randomHex(int byteLength);

  /// Generates an RFC 6238 TOTP code (default 6 digits, 30-second window).
  String generateTotp({
    required String secret,
    int digits = 6,
    int periodSeconds = 30,
    int? timestampMs,
  });

  /// Verifies an RFC 6238 TOTP code allowing `window` step drift (default +/-1).
  bool verifyTotp({
    required String secret,
    required String code,
    int digits = 6,
    int periodSeconds = 30,
    int window = 1,
    int? timestampMs,
  });
}

/// Result of launching an OS process via [BodockOsApi.launchProcess].
class BodockProcessResult {
  final bool ok;
  final int exitCode;
  final int? pid;
  final String stdout;
  final String stderr;
  final String? error;

  const BodockProcessResult({
    required this.ok,
    this.exitCode = 0,
    this.pid,
    this.stdout = '',
    this.stderr = '',
    this.error,
  });

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'exitCode': exitCode,
        if (pid != null) 'pid': pid,
        'stdout': stdout,
        'stderr': stderr,
        if (error != null) 'error': error,
      };
}

/// Loopback callback payload received by [BodockOsApi.startLoopback].
typedef BodockLoopbackCallback = void Function(Map<String, dynamic> request);

/// OS integration API matching `BodockRootBridge.os*`.
abstract class BodockOsApi {
  String platformName();

  /// Launches a native process (System-tier only in Root Bridge).
  Future<BodockProcessResult> launchProcess(
    String executable,
    List<String> arguments, {
    bool detached = false,
  });

  /// Opens a URL in the system default browser.
  Future<bool> openUrl(String url);

  /// Clipboard access.
  Future<String?> clipboardGet();
  Future<void> clipboardSet(String text);

  /// Starts a local 127.0.0.1 HTTP loopback server for OAuth redirects.
  Future<int> startLoopback({
    int port = 0,
    required BodockLoopbackCallback onCallback,
    String htmlResponse =
        '<html><head><meta charset="utf-8"></head><body><h3>Bodock 인증이 완료되었습니다. 이 탭을 닫아도 됩니다.</h3></body></html>',
  });

  Future<void> stopLoopback(int port);

  /// Configures always-on-top / click-through transparent window overlay (Windows/Desktop).
  Future<bool> setWindowOverlay({
    required bool alwaysOnTop,
    required bool clickThrough,
  });
}

typedef BodockIpcHandler = FutureOr<String> Function(String payloadJson);
typedef BodockEventListener = void Function(String payloadJson);

/// IPC Bus API matching `BodockRootBridge.registerIpc/callIpc`.
abstract class BodockIpcApi {
  void register(String channel, BodockIpcHandler handler);
  void unregister(String channel);
  bool has(String channel);
  Future<String> call(String channel, [String payloadJson = '{}']);

  Future<Map<String, dynamic>> callJson(
    String channel, [
    Map<String, dynamic> payload = const {},
  ]) async {
    final raw = await call(channel, jsonEncode(payload));
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'ok': true, 'data': decoded};
    } catch (_) {
      return {'ok': true, 'raw': raw};
    }
  }
}

/// Event Bus API matching `BodockRootBridge.onEvent/emitEvent`.
abstract class BodockEventApi {
  void on(String eventName, BodockEventListener listener);
  void off(String eventName, BodockEventListener listener);
  void emit(String eventName, [String payloadJson = '{}']);

  void emitJson(String eventName, Map<String, dynamic> payload) =>
      emit(eventName, jsonEncode(payload));
}

// =============================================================================
// 3. Pen Engine, Native WebView, and Cross-Module Slot APIs
// =============================================================================

/// Single stroke model compatible with Root `BodockPenStroke`.
class BodockSdkPenStroke {
  final List<Offset> points;
  final int colorValue;
  final double strokeWidth;
  final bool isEraser;
  final bool isHighlighter;

  const BodockSdkPenStroke({
    required this.points,
    required this.colorValue,
    required this.strokeWidth,
    this.isEraser = false,
    this.isHighlighter = false,
  });

  Map<String, dynamic> toJson() => {
        'c': colorValue,
        'w': strokeWidth,
        if (isEraser) 'e': true,
        if (isHighlighter) 'h': true,
        'p': points.map((o) => [o.dx, o.dy]).toList(growable: false),
      };

  factory BodockSdkPenStroke.fromJson(Map<String, dynamic> json) {
    final rawPts = (json['p'] ?? json['points']) as List<dynamic>? ?? const [];
    final pts = <Offset>[];
    for (final p in rawPts) {
      if (p is List && p.length >= 2) {
        pts.add(Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()));
      } else if (p is Map) {
        pts.add(Offset(
          ((p['x'] ?? 0) as num).toDouble(),
          ((p['y'] ?? 0) as num).toDouble(),
        ));
      }
    }
    return BodockSdkPenStroke(
      points: pts,
      colorValue:
          (json['c'] ?? json['color'] as num?)?.toInt() ?? 0xFF1E293B,
      strokeWidth:
          (json['w'] ?? json['width'] as num?)?.toDouble() ?? 4.0,
      isEraser: json['e'] == true || json['eraser'] == true,
      isHighlighter: json['h'] == true || json['highlighter'] == true,
    );
  }
}

/// Multi-page pen controller compatible with Root `BodockNativePenEngine`.
class BodockSdkPenController extends ChangeNotifier {
  final Map<int, List<BodockSdkPenStroke>> _pageStrokes = {1: []};
  final Map<int, List<BodockSdkPenStroke>> _pageRedo = {1: []};
  List<Offset>? _activePoints;

  int currentPage = 1;
  int colorValue = 0xFFEF4444;
  double strokeWidth = 4.0;
  bool eraserMode = false;
  bool highlighterMode = false;
  bool passThrough = false;

  List<BodockSdkPenStroke> get strokes =>
      List.unmodifiable(_pageStrokes[currentPage] ?? const []);
  List<Offset>? get activePoints => _activePoints;
  bool get canUndo => (_pageStrokes[currentPage]?.isNotEmpty ?? false);
  bool get canRedo => (_pageRedo[currentPage]?.isNotEmpty ?? false);
  List<int> get pageNumbers => _pageStrokes.keys.toList()..sort();

  void selectPage(int page) {
    final target = page < 1 ? 1 : page;
    currentPage = target;
    _pageStrokes.putIfAbsent(target, () => []);
    _pageRedo.putIfAbsent(target, () => []);
    _activePoints = null;
    notifyListeners();
  }

  void setPen({int? color, double? width}) {
    eraserMode = false;
    highlighterMode = false;
    passThrough = false;
    if (color != null) colorValue = color;
    if (width != null) strokeWidth = width.clamp(1.0, 48.0);
    notifyListeners();
  }

  void setHighlighter({int? color, double? width}) {
    eraserMode = false;
    highlighterMode = true;
    passThrough = false;
    if (color != null) colorValue = color;
    if (width != null) strokeWidth = width.clamp(6.0, 48.0);
    notifyListeners();
  }

  void setEraser({double? width}) {
    eraserMode = true;
    highlighterMode = false;
    passThrough = false;
    if (width != null) strokeWidth = width.clamp(8.0, 64.0);
    notifyListeners();
  }

  void setPassThrough(bool value) {
    passThrough = value;
    _activePoints = null;
    notifyListeners();
  }

  void beginStroke(Offset point) {
    if (passThrough) return;
    _activePoints = <Offset>[point];
    notifyListeners();
  }

  void appendPoint(Offset point) {
    if (passThrough || _activePoints == null) return;
    _activePoints!.add(point);
    notifyListeners();
  }

  void endStroke() {
    if (_activePoints == null) return;
    if (_activePoints!.isNotEmpty) {
      final list = _pageStrokes.putIfAbsent(currentPage, () => []);
      list.add(BodockSdkPenStroke(
        points: List<Offset>.from(_activePoints!),
        colorValue: highlighterMode
            ? ((colorValue & 0x00FFFFFF) | 0x66000000)
            : colorValue,
        strokeWidth: strokeWidth,
        isEraser: eraserMode,
        isHighlighter: highlighterMode,
      ));
      _pageRedo[currentPage]?.clear();
    }
    _activePoints = null;
    notifyListeners();
  }

  void undo() {
    final list = _pageStrokes[currentPage];
    if (list == null || list.isEmpty) return;
    _pageRedo.putIfAbsent(currentPage, () => []).add(list.removeLast());
    notifyListeners();
  }

  void redo() {
    final redoList = _pageRedo[currentPage];
    if (redoList == null || redoList.isEmpty) return;
    _pageStrokes.putIfAbsent(currentPage, () => []).add(redoList.removeLast());
    notifyListeners();
  }

  void clearCurrentPage() {
    _pageStrokes[currentPage]?.clear();
    _pageRedo[currentPage]?.clear();
    _activePoints = null;
    notifyListeners();
  }

  String exportJson({String source = ''}) {
    final pagesJson = <String, dynamic>{};
    for (final entry in _pageStrokes.entries) {
      pagesJson['${entry.key}'] =
          entry.value.map((s) => s.toJson()).toList(growable: false);
    }
    return jsonEncode({
      'format': 'boardest.file.pen',
      'version': 2,
      'source': source,
      'currentPage': currentPage,
      'updatedAt': DateTime.now().toIso8601String(),
      'pages': pagesJson,
    });
  }

  void importJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      _pageStrokes[currentPage] = decoded
          .whereType<Map>()
          .map((m) =>
              BodockSdkPenStroke.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      _pageRedo[currentPage]?.clear();
      notifyListeners();
      return;
    }
    if (decoded is Map) {
      final pages = decoded['pages'];
      if (pages is Map) {
        _pageStrokes.clear();
        _pageRedo.clear();
        for (final entry in pages.entries) {
          final pageNum = int.tryParse(entry.key.toString());
          if (pageNum == null) continue;
          final rawList = entry.value as List<dynamic>? ?? const [];
          _pageStrokes[pageNum] = rawList
              .whereType<Map>()
              .map((m) =>
                  BodockSdkPenStroke.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          _pageRedo[pageNum] = [];
        }
        if (_pageStrokes.isEmpty) {
          _pageStrokes[1] = [];
          _pageRedo[1] = [];
        }
        final cp = (decoded['currentPage'] as num?)?.toInt();
        if (cp != null && _pageStrokes.containsKey(cp)) {
          currentPage = cp;
        }
        notifyListeners();
      }
    }
  }
}

/// Factory API for mounting Root `BodockNativePenEngine`.
abstract class BodockPenEngineApi {
  Widget buildCanvas({
    required BodockSdkPenController controller,
    Color backgroundColor = Colors.transparent,
  });
}

/// Handle for interacting with a mounted Root `BodockNativeWebView`.
abstract class BodockWebViewHandle {
  Future<void> loadUrl(String url);
  Future<void> loadHtml(String html, {String? baseUrl});
  Future<String?> evaluateJavascript(String script);
}

/// Factory API for mounting Root `BodockNativeWebView`.
abstract class BodockNativeWebViewApi {
  Widget buildWebView({
    String? initialUrl,
    String? initialHtml,
    void Function(BodockWebViewHandle handle)? onCreated,
    void Function(String rawMessage)? onJsMessage,
    void Function(String url)? onPageFinished,
  });
}

/// Context passed to Home Screen Widgets (`first`, `second`, `third` tiers).
class BodockWidgetContext {
  final String moduleId;
  final String widgetId;
  final int spanX;
  final int spanY;
  final BodockModuleContext? moduleContext;
  final Future<void> Function(Map<String, dynamic> params)? _onOpenApp;

  const BodockWidgetContext({
    required this.moduleId,
    this.widgetId = 'default',
    this.spanX = 2,
    this.spanY = 2,
    this.moduleContext,
    Future<void> Function(Map<String, dynamic> params)? onOpenApp,
  }) : _onOpenApp = onOpenApp;

  BodockWidgetSize get size => BodockWidgetSize.fromSpans(spanX, spanY);
  bool get isCompact =>
      size == BodockWidgetSize.micro || size == BodockWidgetSize.small;

  /// Opens the module's full-screen app from the home widget.
  Future<void> openApp([Map<String, dynamic> params = const {}]) async {
    if (_onOpenApp != null) {
      await _onOpenApp(params);
      return;
    }
    if (moduleContext != null) {
      await moduleContext!.moduleSlot.openModule(moduleId, params: params);
    }
  }
}

/// Reusable dark-glass Bodock Home Screen Widget Card container.
class BodockWidgetCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accentColor;
  final Widget child;
  final VoidCallback? onTap;
  final Widget? trailing;

  const BodockWidgetCard({
    super.key,
    required this.title,
    required this.icon,
    this.accentColor = const Color(0xFF38BDF8),
    required this.child,
    this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF0F172A),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: accentColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFE2E8F0),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
              const SizedBox(height: 10),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cross-module widget embedding & navigation API (`moduleSlot`).
abstract class BodockModuleSlotApi {
  Future<Widget?> buildModuleWidget(
    String moduleId, {
    Map<String, dynamic> params = const {},
  });

  Future<Widget?> buildModuleHomeWidget(
    String moduleId, {
    Map<String, dynamic> params = const {},
  });

  Future<void> openModule(
    String moduleId, {
    Map<String, dynamic> params = const {},
  });
}

// =============================================================================
// 4. Unified Module Context
// =============================================================================

/// Entry-point context passed to System and First-Party Bodock modules.
class BodockModuleContext {
  final String moduleId;
  final BodockTier tier;
  final String operatingMode; // 'classroom' | 'teacher'
  final BodockNetApi net;
  final BodockKvApi kv;
  final BodockFsApi fs;
  final BodockZipApi zip;
  final BodockCryptoApi crypto;
  final BodockOsApi os;
  final BodockIpcApi ipc;
  final BodockEventApi event;
  final BodockPenEngineApi penEngine;
  final BodockNativeWebViewApi nativeWebView;
  final BodockModuleSlotApi moduleSlot;

  const BodockModuleContext({
    required this.moduleId,
    required this.tier,
    this.operatingMode = 'classroom',
    required this.net,
    required this.kv,
    required this.fs,
    required this.zip,
    required this.crypto,
    required this.os,
    required this.ipc,
    required this.event,
    required this.penEngine,
    required this.nativeWebView,
    required this.moduleSlot,
  });

  void showToast(String message, {String level = 'info'}) {
    event.emitJson('ui.toast', {
      'moduleId': moduleId,
      'message': message,
      'level': level,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// Creates a fully functional standalone context backed by pure Dart/Flutter
  /// implementations for standalone module execution and unit tests.
  factory BodockModuleContext.standalone({
    required String moduleId,
    BodockTier tier = BodockTier.system,
    String operatingMode = 'classroom',
    http.Client? httpClient,
  }) {
    final net = DefaultBodockNetApi(httpClient: httpClient);
    final kv = MemoryBodockKvApi();
    final fs = DefaultBodockFsApi();
    final zip = DefaultBodockZipApi();
    final crypto = DefaultBodockCryptoApi();
    final os = DefaultBodockOsApi(callerTier: tier);
    final ipc = DefaultBodockIpcApi();
    final event = DefaultBodockEventApi();
    final penEngine = DefaultBodockPenEngineApi();
    final nativeWebView = DefaultBodockNativeWebViewApi();
    final moduleSlot = DefaultBodockModuleSlotApi();
    return BodockModuleContext(
      moduleId: moduleId,
      tier: tier,
      operatingMode: operatingMode,
      net: net,
      kv: kv,
      fs: fs,
      zip: zip,
      crypto: crypto,
      os: os,
      ipc: ipc,
      event: event,
      penEngine: penEngine,
      nativeWebView: nativeWebView,
      moduleSlot: moduleSlot,
    );
  }
}

// =============================================================================
// 5. Default Pure-Dart / Flutter Implementations
// =============================================================================

class DefaultBodockNetApi extends BodockNetApi {
  static const int defaultMaxResponseBytes = 16 * 1024 * 1024;
  final http.Client _client;
  final bool _ownsClient;
  final int maxResponseBytes;

  DefaultBodockNetApi({
    http.Client? httpClient,
    this.maxResponseBytes = defaultMaxResponseBytes,
  })  : _client = httpClient ?? http.Client(),
        _ownsClient = httpClient == null;

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  static Future<Uint8List> _readBoundedStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    required Duration timeout,
  }) {
    final completer = Completer<Uint8List>();
    final builder = BytesBuilder(copy: false);
    var total = 0;
    StreamSubscription<List<int>>? sub;
    Timer? timer;

    void fail(Object err) {
      if (completer.isCompleted) return;
      timer?.cancel();
      unawaited(sub?.cancel());
      completer.completeError(err);
    }

    timer = Timer(timeout, () {
      fail(TimeoutException('Network response timed out', timeout));
    });
    sub = stream.listen(
      (chunk) {
        total += chunk.length;
        if (total > maxBytes) {
          fail(FormatException('Response exceeds maximum allowed size ($maxBytes bytes)'));
          return;
        }
        builder.add(chunk);
      },
      onError: fail,
      onDone: () {
        if (completer.isCompleted) return;
        timer?.cancel();
        completer.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  @override
  Future<BodockHttpResponse> fetch({
    required String method,
    required String url,
    Map<String, String>? headers,
    Object? body,
    int timeoutSeconds = 15,
  }) async {
    try {
      final uri = Uri.tryParse(url.trim());
      final scheme = uri?.scheme.toLowerCase() ?? '';
      if (uri == null ||
          (scheme != 'http' && scheme != 'https') ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        return const BodockHttpResponse(
          ok: false,
          status: 0,
          error: 'Invalid or unsupported URL',
        );
      }
      final safeTimeout = Duration(seconds: timeoutSeconds.clamp(1, 120));
      final deadline = DateTime.now().add(safeTimeout);
      const maxRedirects = 5;
      var currentUri = uri;
      var currentMethod = method.toUpperCase();
      final currentHeaders = <String, String>{...?headers};
      Object? currentBody = body;
      http.StreamedResponse? streamed;
      for (var hop = 0; hop <= maxRedirects; hop++) {
        final hopRemaining = deadline.difference(DateTime.now());
        if (hopRemaining <= Duration.zero) {
          throw TimeoutException('Request timed out');
        }
        final req = http.Request(currentMethod, currentUri)
          ..followRedirects = false
          ..maxRedirects = 0;
        req.headers.addAll(currentHeaders);
        if (currentBody is Uint8List) {
          req.bodyBytes = currentBody;
        } else if (currentBody is List<int>) {
          req.bodyBytes = currentBody;
        } else if (currentBody is String && currentBody.isNotEmpty) {
          req.body = currentBody;
        } else if (currentBody != null) {
          req.body = jsonEncode(currentBody);
        }
        final candidate = await _client.send(req).timeout(hopRemaining);
        String? loc;
        for (final entry in candidate.headers.entries) {
          if (entry.key.toLowerCase() == 'location') {
            loc = entry.value.trim();
            break;
          }
        }
        const redirectStatuses = {301, 302, 303, 307, 308};
        if (redirectStatuses.contains(candidate.statusCode) &&
            loc != null &&
            loc.isNotEmpty) {
          final sub = candidate.stream.listen((_) {}, onError: (_) {});
          unawaited(sub.cancel().catchError((_) {}));
          if (hop == maxRedirects) {
            return const BodockHttpResponse(
              ok: false,
              status: 0,
              error: 'Too many redirects',
            );
          }
          if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(loc)) {
            return const BodockHttpResponse(
              ok: false,
              status: 0,
              error: 'Disallowed redirect target',
            );
          }
          final Uri nextUri;
          try {
            nextUri = currentUri.resolve(loc);
          } on FormatException {
            return const BodockHttpResponse(
              ok: false,
              status: 0,
              error: 'Disallowed redirect target',
            );
          }
          final nextScheme = nextUri.scheme.toLowerCase();
          if ((nextScheme != 'http' && nextScheme != 'https') ||
              (currentUri.scheme.toLowerCase() == 'https' &&
                  nextScheme != 'https') ||
              nextUri.host.isEmpty ||
              nextUri.userInfo.isNotEmpty) {
            return const BodockHttpResponse(
              ok: false,
              status: 0,
              error: 'Disallowed redirect target',
            );
          }
          final sameOrigin =
              nextScheme == currentUri.scheme.toLowerCase() &&
              nextUri.host.toLowerCase() == currentUri.host.toLowerCase() &&
              nextUri.port == currentUri.port;
          if (!sameOrigin) {
            currentHeaders.removeWhere((k, _) {
              final kl = k.toLowerCase();
              return kl == 'authorization' ||
                  kl == 'cookie' ||
                  kl == 'proxy-authorization' ||
                  kl == 'host';
            });
          }
          if ((candidate.statusCode == 303 && currentMethod != 'HEAD') ||
              ((candidate.statusCode == 301 || candidate.statusCode == 302) &&
                  currentMethod == 'POST')) {
            currentMethod = 'GET';
            currentBody = null;
            currentHeaders.removeWhere((k, _) {
              final kl = k.toLowerCase();
              return kl == 'content-type' ||
                  kl == 'content-length' ||
                  kl == 'content-encoding' ||
                  kl == 'content-language' ||
                  kl == 'content-location';
            });
          }
          currentUri = nextUri;
          continue;
        }
        streamed = candidate;
        break;
      }
      if (streamed == null) {
        return const BodockHttpResponse(
          ok: false,
          status: 0,
          error: 'No response received',
        );
      }
      final declared = streamed.contentLength;
      if (declared != null && declared > maxResponseBytes) {
        final sub = streamed.stream.listen((_) {}, onError: (_) {});
        unawaited(sub.cancel().catchError((_) {}));
        return BodockHttpResponse(
          ok: false,
          status: 0,
          error: 'Response exceeds maximum allowed size ($maxResponseBytes bytes)',
        );
      }
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        final sub = streamed.stream.listen((_) {}, onError: (_) {});
        unawaited(sub.cancel().catchError((_) {}));
        throw TimeoutException('Request timed out');
      }
      final bodyBytes = await _readBoundedStream(
        streamed.stream,
        maxBytes: maxResponseBytes,
        timeout: remaining,
      );
      return BodockHttpResponse(
        ok: streamed.statusCode >= 200 && streamed.statusCode < 300,
        status: streamed.statusCode,
        headers: streamed.headers,
        body: utf8.decode(bodyBytes, allowMalformed: true),
        bodyBytes: bodyBytes,
      );
    } catch (e) {
      return BodockHttpResponse(
        ok: false,
        status: 0,
        error: e.runtimeType.toString(),
      );
    }
  }
}

class MemoryBodockKvApi extends BodockKvApi {
  final Map<String, String> _store = {};

  @override
  Future<String?> get(String key) async => _store[key];

  @override
  Future<void> set(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    _store.remove(key);
  }
}

class DefaultBodockFsApi extends BodockFsApi {
  @override
  Future<List<BodockFsEntry>> list(
    String dirPath, {
    bool recursive = false,
  }) async {
    if (kIsWeb) return const [];
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const [];
    final entries = <BodockFsEntry>[];
    await for (final entity
        in dir.list(recursive: recursive, followLinks: false)) {
      final stat = await entity.stat();
      final name = entity.path
          .replaceAll('\\', '/')
          .split('/')
          .where((s) => s.isNotEmpty)
          .last;
      entries.add(BodockFsEntry(
        path: entity.path,
        name: name,
        isDirectory: entity is Directory,
        sizeBytes: stat.size,
        modifiedAtMs: stat.modified.millisecondsSinceEpoch,
      ));
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  @override
  Future<String> readText(String filePath) => File(filePath).readAsString();

  @override
  Future<void> writeText(String filePath, String content) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
  }

  @override
  Future<Uint8List> readBytes(String filePath) => File(filePath).readAsBytes();

  @override
  Future<void> writeBytes(String filePath, Uint8List bytes) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<bool> exists(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    return type != FileSystemEntityType.notFound;
  }

  @override
  Future<void> delete(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      await Link(path).delete();
    } else if (type == FileSystemEntityType.file) {
      await File(path).delete();
    } else if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    }
  }
}

class DefaultBodockZipApi extends BodockZipApi {
  DefaultBodockZipApi({
    this.maxArchiveBytes = 64 * 1024 * 1024,
    this.maxEntries = 1000,
    this.maxEntryBytes = 32 * 1024 * 1024,
    this.maxTotalBytes = 64 * 1024 * 1024,
  });

  final int maxArchiveBytes;
  final int maxEntries;
  final int maxEntryBytes;
  final int maxTotalBytes;

  static final RegExp _drivePrefixRe = RegExp(r'^[a-zA-Z]:');
  static final RegExp _windowsReservedRe = RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
    caseSensitive: false,
  );

  static String validateSafeEntryPath(String rawName) {
    final normalized = rawName.replaceAll('\\', '/');
    if (normalized.isEmpty || normalized.contains('\u0000')) {
      throw FormatException('Unsafe ZIP entry path: $rawName');
    }
    if (normalized.startsWith('/') || _drivePrefixRe.hasMatch(normalized)) {
      throw FormatException('Absolute ZIP entry path rejected: $rawName');
    }
    final segments = normalized.split('/');
    final cleanSegments = <String>[];
    for (final seg in segments) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..' || seg.contains(':')) {
        throw FormatException('Zip-slip path traversal rejected: $rawName');
      }
      final trimmedSeg = seg.replaceFirst(RegExp(r'[. ]+$'), '');
      if (trimmedSeg.isNotEmpty && _windowsReservedRe.hasMatch(trimmedSeg)) {
        throw FormatException('Windows reserved ZIP entry path rejected: $rawName');
      }
      cleanSegments.add(seg);
    }
    if (cleanSegments.isEmpty) {
      throw FormatException('Empty ZIP entry path rejected: $rawName');
    }
    return cleanSegments.join('/');
  }

  void _preflightZipCentralDirectory(Uint8List bytes) {
    if (bytes.length < 22) {
      throw const FormatException('Invalid ZIP: missing EOCD');
    }
    final view = ByteData.sublistView(bytes);
    final minOff = bytes.length > 65557 ? bytes.length - 65557 : 0;
    var eocd = -1;
    for (var i = bytes.length - 22; i >= minOff; i--) {
      if (view.getUint32(i, Endian.little) == 0x06054b50) {
        final commentLen = view.getUint16(i + 20, Endian.little);
        if (i + 22 + commentLen == bytes.length) {
          eocd = i;
          break;
        }
      }
    }
    if (eocd < 0) {
      throw const FormatException('Invalid ZIP: EOCD not found');
    }
    final totalEntries = view.getUint16(eocd + 10, Endian.little);
    final cdSize = view.getUint32(eocd + 12, Endian.little);
    final cdOffset = view.getUint32(eocd + 16, Endian.little);
    if (totalEntries == 0xFFFF ||
        cdSize == 0xFFFFFFFF ||
        cdOffset == 0xFFFFFFFF) {
      throw const FormatException('ZIP64 archives are not supported');
    }
    if (totalEntries > maxEntries) {
      throw FormatException('ZIP archive exceeds maxEntries ($maxEntries)');
    }
    if (cdOffset + cdSize > eocd) {
      throw const FormatException('Invalid ZIP: Central Directory out of bounds');
    }
    var pos = cdOffset;
    final cdEnd = cdOffset + cdSize;
    var totalUncompressed = 0;
    var parsed = 0;
    while (pos + 46 <= cdEnd) {
      if (view.getUint32(pos, Endian.little) != 0x02014b50) {
        throw const FormatException('Corrupt ZIP Central Directory header');
      }
      final uncomp = view.getUint32(pos + 24, Endian.little);
      final nameLen = view.getUint16(pos + 28, Endian.little);
      final extraLen = view.getUint16(pos + 30, Endian.little);
      final commentLen = view.getUint16(pos + 32, Endian.little);
      final extAttr = view.getUint32(pos + 38, Endian.little);
      if (pos + 46 + nameLen + extraLen + commentLen > cdEnd) {
        throw const FormatException('Truncated ZIP Central Directory entry');
      }
      if (((extAttr >> 16) & 0xF000) == 0xA000) {
        throw const FormatException('ZIP symlink entries are not allowed');
      }
      if (uncomp == 0xFFFFFFFF || uncomp > maxEntryBytes) {
        throw FormatException(
          'ZIP entry exceeds maxEntryBytes ($maxEntryBytes)',
        );
      }
      totalUncompressed += uncomp;
      if (totalUncompressed > maxTotalBytes) {
        throw FormatException(
          'ZIP archive exceeds maxTotalBytes ($maxTotalBytes)',
        );
      }
      parsed++;
      pos += 46 + nameLen + extraLen + commentLen;
    }
    if (parsed != totalEntries) {
      throw const FormatException('ZIP Central Directory entry count mismatch');
    }
  }

  @override
  Future<Map<String, Uint8List>> extractBytes(Uint8List zipBytes) async {
    if (zipBytes.length > maxArchiveBytes) {
      throw FormatException(
        'ZIP archive exceeds maxArchiveBytes ($maxArchiveBytes)',
      );
    }
    _preflightZipCentralDirectory(zipBytes);
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final result = <String, Uint8List>{};
    var entryCount = 0;
    var totalBytes = 0;
    for (final entry in archive) {
      if (!entry.isFile) continue;
      entryCount++;
      if (entryCount > maxEntries) {
        throw FormatException('ZIP archive exceeds maxEntries ($maxEntries)');
      }
      final safeName = validateSafeEntryPath(entry.name);
      if (entry.size > maxEntryBytes) {
        throw FormatException(
          'ZIP entry "$safeName" exceeds maxEntryBytes ($maxEntryBytes)',
        );
      }
      final bytes = Uint8List.fromList(entry.content);
      if (bytes.length > maxEntryBytes) {
        throw FormatException(
          'ZIP entry "$safeName" exceeds maxEntryBytes ($maxEntryBytes)',
        );
      }
      totalBytes += bytes.length;
      if (totalBytes > maxTotalBytes) {
        throw FormatException(
          'ZIP archive exceeds maxTotalBytes ($maxTotalBytes)',
        );
      }
      if (result.containsKey(safeName)) {
        throw FormatException('Duplicate normalized ZIP entry: $safeName');
      }
      result[safeName] = bytes;
    }
    return result;
  }

  @override
  Future<Uint8List> createBytes(Map<String, Uint8List> files) async {
    if (files.length > maxEntries) {
      throw FormatException('ZIP archive exceeds maxEntries ($maxEntries)');
    }
    var totalBytes = 0;
    final archive = Archive();
    for (final entry in files.entries) {
      final safeName = validateSafeEntryPath(entry.key);
      if (entry.value.length > maxEntryBytes) {
        throw FormatException(
          'ZIP entry "$safeName" exceeds maxEntryBytes ($maxEntryBytes)',
        );
      }
      totalBytes += entry.value.length;
      if (totalBytes > maxTotalBytes) {
        throw FormatException('ZIP archive exceeds maxTotalBytes ($maxTotalBytes)');
      }
      archive.addFile(
        ArchiveFile(safeName, entry.value.length, entry.value),
      );
    }
    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  @override
  Future<List<String>> listEntries(Uint8List zipBytes) async {
    if (zipBytes.length > maxArchiveBytes) {
      throw FormatException(
        'ZIP archive exceeds maxArchiveBytes ($maxArchiveBytes)',
      );
    }
    _preflightZipCentralDirectory(zipBytes);
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final entries = <String>[];
    for (final e in archive) {
      if (!e.isFile) continue;
      if (entries.length >= maxEntries) {
        throw FormatException('ZIP archive exceeds maxEntries ($maxEntries)');
      }
      entries.add(validateSafeEntryPath(e.name));
    }
    return entries;
  }
}

class DefaultBodockCryptoApi extends BodockCryptoApi {
  final Random _rng = Random.secure();

  @override
  String sha256Hex(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  @override
  String sha256BytesHex(Uint8List bytes) => sha256.convert(bytes).toString();

  @override
  String hmacSha256Hex(String key, String message) {
    final hmac = Hmac(sha256, utf8.encode(key));
    return hmac.convert(utf8.encode(message)).toString();
  }

  @override
  String randomHex(int byteLength) {
    final sb = StringBuffer();
    for (var i = 0; i < byteLength; i++) {
      sb.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  @override
  String generateTotp({
    required String secret,
    int digits = 6,
    int periodSeconds = 30,
    int? timestampMs,
  }) {
    if (digits < 1 || digits > 10) {
      throw ArgumentError.value(digits, 'digits', 'Must be between 1 and 10');
    }
    if (periodSeconds < 1) {
      throw ArgumentError.value(periodSeconds, 'periodSeconds', 'Must be >= 1');
    }
    final nowMs = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    final counter = (nowMs ~/ 1000) ~/ periodSeconds;
    final counterBytes = Uint8List(8);
    var v = counter;
    for (var i = 7; i >= 0; i--) {
      counterBytes[i] = v & 0xFF;
      v >>= 8;
    }
    final keyBytes = _decodeBase32OrUtf8(secret);
    final digest = Hmac(sha1, keyBytes).convert(counterBytes).bytes;
    final offset = digest[digest.length - 1] & 0x0F;
    final binary = ((digest[offset] & 0x7F) << 24) |
        ((digest[offset + 1] & 0xFF) << 16) |
        ((digest[offset + 2] & 0xFF) << 8) |
        (digest[offset + 3] & 0xFF);
    final mod = pow(10, digits).toInt();
    return (binary % mod).toString().padLeft(digits, '0');
  }

  @override
  bool verifyTotp({
    required String secret,
    required String code,
    int digits = 6,
    int periodSeconds = 30,
    int window = 1,
    int? timestampMs,
  }) {
    if (digits < 1 || digits > 10 || periodSeconds < 1 || window < 0) {
      return false;
    }
    final clean = code.trim();
    if (clean.length != digits) return false;
    final baseMs = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    var matched = false;
    for (var step = -window; step <= window; step++) {
      final candidate = generateTotp(
        secret: secret,
        digits: digits,
        periodSeconds: periodSeconds,
        timestampMs: baseMs + step * periodSeconds * 1000,
      );
      if (candidate.length == clean.length) {
        var diff = 0;
        for (var i = 0; i < clean.length; i++) {
          diff |= candidate.codeUnitAt(i) ^ clean.codeUnitAt(i);
        }
        if (diff == 0) matched = true;
      }
    }
    return matched;
  }

  static Uint8List _decodeBase32OrUtf8(String input) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final normalized =
        input.toUpperCase().replaceAll(RegExp(r'[\s=-]+'), '');
    if (normalized.isEmpty) return Uint8List(0);
    final isBase32 = normalized.split('').every((c) => alphabet.contains(c));
    if (!isBase32) return Uint8List.fromList(utf8.encode(input));
    final out = <int>[];
    var bits = 0;
    var value = 0;
    for (var i = 0; i < normalized.length; i++) {
      final idx = alphabet.indexOf(normalized[i]);
      value = (value << 5) | idx;
      bits += 5;
      if (bits >= 8) {
        out.add((value >> (bits - 8)) & 0xFF);
        bits -= 8;
      }
    }
    return Uint8List.fromList(out);
  }
}

class DefaultBodockOsApi extends BodockOsApi {
  /// Default trusted login portal origin (kept aligned with
  /// `BodockDomains.loginPortalBaseUrl` in `bodock_kernel`).
  static const String defaultLoginPortalBaseUrl =
      'https://login.bodock.753210.xyz';

  DefaultBodockOsApi({
    this.callerTier = BodockTier.system,
    String loginPortalBaseUrl = defaultLoginPortalBaseUrl,
  }) : loginPortalBaseUrl = loginPortalBaseUrl
            .trim()
            .toLowerCase()
            .replaceFirst(RegExp(r'/+$'), '');

  final BodockTier callerTier;
  final String loginPortalBaseUrl;
  final Map<int, HttpServer> _loopbackServers = {};
  final Map<int, String> _loopbackNonces = {};

  /// Returns the active 128-bit hex callback nonce for a bound loopback [port].
  String? loopbackNonceForPort(int port) => _loopbackNonces[port];

  /// Returns the exact loopback callback URL (`http://127.0.0.1:<port>/callback/<nonce>`).
  String? loopbackCallbackUrlForPort(int port) {
    final nonce = _loopbackNonces[port];
    if (nonce == null || nonce.isEmpty || port <= 0) return null;
    return 'http://127.0.0.1:$port/callback/$nonce';
  }

  static String generateLoopbackNonce() {
    final rng = Random.secure();
    final sb = StringBuffer();
    for (var i = 0; i < 16; i++) {
      sb.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static bool constantTimeEquals(String a, String b) {
    final ab = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ab.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ab.length; i++) {
      diff |= ab[i] ^ bb[i];
    }
    return diff == 0;
  }

  @override
  String platformName() {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    if (Platform.isIOS) return 'ios';
    return 'unknown';
  }

  @override
  Future<BodockProcessResult> launchProcess(
    String executable,
    List<String> arguments, {
    bool detached = false,
  }) async {
    if (callerTier != BodockTier.system) {
      return const BodockProcessResult(
        ok: false,
        exitCode: -1,
        error: 'Capability denied: os.launchProcess requires system tier.',
      );
    }
    if (kIsWeb) {
      return const BodockProcessResult(
        ok: false,
        exitCode: -1,
        error: 'Process launch is not supported on web.',
      );
    }
    try {
      if (detached) {
        final proc = await Process.start(
          executable,
          arguments,
          mode: ProcessStartMode.detached,
        );
        return BodockProcessResult(ok: true, exitCode: 0, pid: proc.pid);
      }
      final res = await Process.run(executable, arguments);
      return BodockProcessResult(
        ok: res.exitCode == 0,
        exitCode: res.exitCode,
        stdout: res.stdout.toString(),
        stderr: res.stderr.toString(),
      );
    } catch (e) {
      return BodockProcessResult(ok: false, exitCode: -1, error: e.toString());
    }
  }

  static final RegExp _unsafeUrlCharsRe = RegExp(r'[\x00-\x1F\x7F\s"`<>]');

  static String? sanitizeExternalHttpUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || _unsafeUrlCharsRe.hasMatch(trimmed)) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (uri.host.trim().isEmpty || uri.userInfo.isNotEmpty) return null;
    return uri.toString();
  }

  @override
  Future<bool> openUrl(String url) async {
    if (kIsWeb) return false;
    final safeUrl = sanitizeExternalHttpUrl(url);
    if (safeUrl == null) return false;
    try {
      if (Platform.isWindows) {
        final env = Platform.environment;
        final pf = (env['ProgramFiles'] ?? r'C:\Program Files').trim();
        final pf86 = (env['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)').trim();
        final localApp = (env['LOCALAPPDATA'] ?? '').trim();
        final candidates = <String>[
          '$pf86\Microsoft\Edge\Application\msedge.exe',
          '$pf\Microsoft\Edge\Application\msedge.exe',
          if (localApp.isNotEmpty) '$localApp\Microsoft\Edge\Application\msedge.exe',
          '$pf\Google\Chrome\Application\chrome.exe',
          '$pf86\Google\Chrome\Application\chrome.exe',
          if (localApp.isNotEmpty) '$localApp\Google\Chrome\Application\chrome.exe',
          '$pf\Mozilla Firefox\firefox.exe',
          '$pf86\Mozilla Firefox\firefox.exe',
        ];
        for (final bin in candidates) {
          if (bin.toLowerCase().contains('iexplore')) continue;
          if (!File(bin).existsSync()) continue;
          try {
            await Process.start(
              bin,
              [safeUrl],
              runInShell: false,
              mode: ProcessStartMode.detached,
            );
            return true;
          } catch (_) {
            // Try next installed modern browser.
          }
        }
        await Process.start(
          'rundll32.exe',
          ['url.dll,FileProtocolHandler', safeUrl],
          runInShell: false,
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', ['--', safeUrl], mode: ProcessStartMode.detached);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [safeUrl], mode: ProcessStartMode.detached);
        return true;
      }
    } catch (e) {
      debugPrint('[DefaultBodockOsApi] openUrl failed: $e');
    }
    return false;
  }

  @override
  Future<String?> clipboardGet() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }

  @override
  Future<void> clipboardSet(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  /// Starts a loopback callback server and returns `{ok, port, nonce, callbackUrl}`.
  Future<Map<String, dynamic>> startLoopbackSession({
    int port = 0,
    required BodockLoopbackCallback onCallback,
    String htmlResponse =
        '<html><head><meta charset="utf-8"></head><body><h3>Bodock 인증이 완료되었습니다. 이 탭을 닫아도 됩니다.</h3></body></html>',
  }) async {
    final actualPort = await startLoopback(
      port: port,
      onCallback: onCallback,
      htmlResponse: htmlResponse,
    );
    final nonce = actualPort > 0 ? (_loopbackNonces[actualPort] ?? '') : '';
    final callbackUrl =
        actualPort > 0 && nonce.isNotEmpty ? 'http://127.0.0.1:$actualPort/callback/$nonce' : '';
    return {
      'ok': actualPort > 0,
      'port': actualPort,
      'nonce': nonce,
      'callbackUrl': callbackUrl,
    };
  }

  @override
  Future<int> startLoopback({
    int port = 0,
    required BodockLoopbackCallback onCallback,
    String htmlResponse =
        '<html><head><meta charset="utf-8"></head><body><h3>Bodock 인증이 완료되었습니다. 이 탭을 닫아도 됩니다.</h3></body></html>',
  }) async {
    if (callerTier != BodockTier.system) {
      throw StateError('Capability denied: os.loopbackServer requires system tier.');
    }
    if (kIsWeb) return 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final actualPort = server.port;
    final nonce = generateLoopbackNonce();
    _loopbackServers[actualPort] = server;
    _loopbackNonces[actualPort] = nonce;
    unawaited(() async {
      const loopbackCsp =
          "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'";
      const callbackPrefix = '/callback/';
      try {
        await for (final req in server) {
          try {
            final host = (req.headers.value(HttpHeaders.hostHeader) ?? '').trim().toLowerCase();
            final validHost = host == '127.0.0.1:$actualPort' || host == 'localhost:$actualPort';
            final origin = (req.headers.value('origin') ?? '').trim().toLowerCase();
            final badOrigin = origin.isNotEmpty &&
                (origin == 'null' ||
                    (origin != 'http://127.0.0.1:$actualPort' &&
                        origin != 'http://localhost:$actualPort' &&
                        origin != loginPortalBaseUrl));
            final secFetchSite =
                (req.headers.value('sec-fetch-site') ?? '').trim().toLowerCase();
            final secFetchMode =
                (req.headers.value('sec-fetch-mode') ?? '').trim().toLowerCase();
            final badSecFetch = secFetchSite == 'cross-site' ||
                (secFetchMode == 'navigate' &&
                    secFetchSite.isNotEmpty &&
                    secFetchSite != 'same-origin' &&
                    secFetchSite != 'none');
            if (!validHost || badOrigin || badSecFetch) {
              debugPrint(
                '[ModuleSdk] DefaultBodockOsApi.startLoopback rejected request '
                '(validHost=$validHost, badOrigin=$badOrigin, badSecFetch=$badSecFetch)',
              );
              req.response
                ..statusCode = HttpStatus.forbidden
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store')
                ..headers.set('Content-Security-Policy', loopbackCsp);
              await req.response.close();
              continue;
            }
            if (req.method.toUpperCase() != 'GET') {
              req.response
                ..statusCode = HttpStatus.methodNotAllowed
                ..headers.set('Allow', 'GET')
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store')
                ..headers.set('Content-Security-Policy', loopbackCsp);
              await req.response.close();
              continue;
            }
            if (req.uri.path == '/favicon.ico') {
              req.response
                ..statusCode = HttpStatus.noContent
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store');
              await req.response.close();
              continue;
            }
            final path = req.uri.path;
            final candidateNonce = path.startsWith(callbackPrefix)
                ? path.substring(callbackPrefix.length)
                : '';
            final validNonce = candidateNonce.isNotEmpty &&
                !candidateNonce.contains('/') &&
                constantTimeEquals(candidateNonce, nonce);
            if (!validNonce) {
              debugPrint(
                '[ModuleSdk] DefaultBodockOsApi.startLoopback rejected invalid path/nonce',
              );
              req.response
                ..statusCode = HttpStatus.forbidden
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store')
                ..headers.set('Content-Security-Policy', loopbackCsp);
              await req.response.close();
              continue;
            }
            onCallback({
              'method': req.method,
              'path': req.uri.path,
              'query': Map<String, String>.from(req.uri.queryParameters),
              'url': req.uri.toString(),
            });
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.set('X-Content-Type-Options', 'nosniff')
              ..headers.set('Cache-Control', 'no-store')
              ..headers.set('Content-Security-Policy', loopbackCsp)
              ..headers.contentType = ContentType.html
              ..write(htmlResponse);
            await req.response.close();
          } catch (e) {
            debugPrint('[ModuleSdk] DefaultBodockOsApi.startLoopback request failed: ${e.runtimeType}');
            try {
              req.response.statusCode = HttpStatus.internalServerError;
              await req.response.close();
            } catch (closeErr) {
              debugPrint(
                '[ModuleSdk] DefaultBodockOsApi.startLoopback error response close failed: ${closeErr.runtimeType}',
              );
            }
          }
        }
      } catch (e) {
        debugPrint('[ModuleSdk] DefaultBodockOsApi.startLoopback server loop ended: $e');
      } finally {
        if (identical(_loopbackServers[actualPort], server)) {
          _loopbackServers.remove(actualPort);
          _loopbackNonces.remove(actualPort);
        }
      }
    }());
    return actualPort;
  }

  @override
  Future<void> stopLoopback(int port) async {
    if (callerTier != BodockTier.system) {
      throw StateError('Capability denied: os.loopbackServer requires system tier.');
    }
    final server = _loopbackServers.remove(port);
    _loopbackNonces.remove(port);
    await server?.close(force: true);
  }

  @override
  Future<bool> setWindowOverlay({
    required bool alwaysOnTop,
    required bool clickThrough,
  }) async =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
}

class DefaultBodockIpcApi extends BodockIpcApi {
  final Map<String, BodockIpcHandler> _handlers = {};

  @override
  void register(String channel, BodockIpcHandler handler) {
    _handlers[channel] = handler;
  }

  @override
  void unregister(String channel) => _handlers.remove(channel);

  @override
  bool has(String channel) => _handlers.containsKey(channel);

  @override
  Future<String> call(String channel, [String payloadJson = '{}']) async {
    final handler = _handlers[channel];
    if (handler == null) {
      return jsonEncode(
          {'ok': false, 'error': 'IPC channel not registered: $channel'});
    }
    try {
      return await handler(payloadJson);
    } catch (e) {
      return jsonEncode({'ok': false, 'error': e.toString()});
    }
  }
}

class DefaultBodockEventApi extends BodockEventApi {
  final Map<String, List<BodockEventListener>> _listeners = {};

  @override
  void on(String eventName, BodockEventListener listener) {
    _listeners.putIfAbsent(eventName, () => []).add(listener);
  }

  @override
  void off(String eventName, BodockEventListener listener) {
    _listeners[eventName]?.remove(listener);
  }

  @override
  void emit(String eventName, [String payloadJson = '{}']) {
    final list = _listeners[eventName];
    if (list == null) return;
    for (final l in List<BodockEventListener>.from(list)) {
      try {
        l(payloadJson);
      } catch (e) {
        debugPrint('[ModuleSdk] DefaultBodockEventApi.emit($eventName) listener failed: $e');
      }
    }
  }
}

class DefaultBodockPenEngineApi extends BodockPenEngineApi {
  @override
  Widget buildCanvas({
    required BodockSdkPenController controller,
    Color backgroundColor = Colors.transparent,
  }) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final canvas = ColoredBox(
          color: backgroundColor,
          child: CustomPaint(
            painter: _SdkPenPainter(controller: controller),
            size: Size.infinite,
          ),
        );
        if (controller.passThrough) {
          return IgnorePointer(ignoring: true, child: canvas);
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => controller.beginStroke(d.localPosition),
          onPanUpdate: (d) => controller.appendPoint(d.localPosition),
          onPanEnd: (_) => controller.endStroke(),
          child: canvas,
        );
      },
    );
  }
}

class _SdkPenPainter extends CustomPainter {
  final BodockSdkPenController controller;
  const _SdkPenPainter({required this.controller});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.saveLayer(Offset.zero & size, Paint());
    for (final s in controller.strokes) {
      _draw(canvas, s.points, Color(s.colorValue), s.strokeWidth, s.isEraser);
    }
    final active = controller.activePoints;
    if (active != null && active.isNotEmpty) {
      final activeColor = controller.highlighterMode
          ? Color((controller.colorValue & 0x00FFFFFF) | 0x66000000)
          : Color(controller.colorValue);
      _draw(canvas, active, activeColor, controller.strokeWidth,
          controller.eraserMode);
    }
    canvas.restore();
  }

  void _draw(Canvas canvas, List<Offset> pts, Color color, double width,
      bool isEraser) {
    final paint = Paint()
      ..color = isEraser ? Colors.transparent : color
      ..blendMode = isEraser ? BlendMode.clear : BlendMode.srcOver
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (pts.length == 1) {
      canvas.drawCircle(pts.first, width / 2, paint..style = PaintingStyle.fill);
      return;
    }
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final prev = pts[i - 1];
      final curr = pts[i];
      path.quadraticBezierTo(
          prev.dx, prev.dy, (prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SdkPenPainter oldDelegate) => true;
}

class _HeadlessWebViewHandle implements BodockWebViewHandle {
  String currentUrl = '';
  String currentHtml = '';
  final List<String> evaluatedScripts = [];

  @override
  Future<void> loadUrl(String url) async {
    currentUrl = url;
  }

  @override
  Future<void> loadHtml(String html, {String? baseUrl}) async {
    currentHtml = html;
    if (baseUrl != null) currentUrl = baseUrl;
  }

  @override
  Future<String?> evaluateJavascript(String script) async {
    evaluatedScripts.add(script);
    return 'ok';
  }
}

class DefaultBodockNativeWebViewApi extends BodockNativeWebViewApi {
  @override
  Widget buildWebView({
    String? initialUrl,
    String? initialHtml,
    void Function(BodockWebViewHandle handle)? onCreated,
    void Function(String rawMessage)? onJsMessage,
    void Function(String url)? onPageFinished,
  }) {
    final handle = _HeadlessWebViewHandle()
      ..currentUrl = initialUrl ?? ''
      ..currentHtml = initialHtml ?? '';
    if (onCreated != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onCreated(handle);
        if (onPageFinished != null) {
          onPageFinished(handle.currentUrl);
        }
      });
    }
    return Container(
      color: const Color(0xFF0F172A),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.public, color: Color(0xFF38BDF8), size: 36),
          const SizedBox(height: 8),
          Text(
            initialUrl?.isNotEmpty == true ? initialUrl! : 'Embedded HTML WebView',
            style: const TextStyle(color: Colors.white, fontSize: 13),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class DefaultBodockModuleSlotApi extends BodockModuleSlotApi {
  final Map<String, Widget Function(Map<String, dynamic>)> _widgets = {};

  void registerLocalWidget(
    String moduleId,
    Widget Function(Map<String, dynamic>) builder,
  ) {
    _widgets[moduleId] = builder;
  }

  @override
  Future<Widget?> buildModuleWidget(
    String moduleId, {
    Map<String, dynamic> params = const {},
  }) async {
    final builder = _widgets[moduleId];
    return builder?.call(params);
  }

  @override
  Future<Widget?> buildModuleHomeWidget(
    String moduleId, {
    Map<String, dynamic> params = const {},
  }) =>
      buildModuleWidget(moduleId, params: params);

  @override
  Future<void> openModule(
    String moduleId, {
    Map<String, dynamic> params = const {},
  }) async {}
}
