import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Active drawing/pointer mode for [BodockNativePenEngine] (mirrors Boardest).
enum PenMode { none, pen, highlighter, eraser, laser }

/// Geometric shape types supported by [BodockPenStroke] and [BodockPenController].
enum BodockPenShapeType { line, rect, ellipse, arrow }

/// A single freehand stroke or geometric shape rendered by [BodockNativePenEngine].
class BodockPenStroke {
  final List<Offset> points;
  final int colorValue;
  final double strokeWidth;
  final bool isEraser;
  final bool isHighlighter;
  final BodockPenShapeType? shapeType;

  const BodockPenStroke({
    required this.points,
    required this.colorValue,
    required this.strokeWidth,
    this.isEraser = false,
    this.isHighlighter = false,
    this.shapeType,
  });

  bool get isShape => shapeType != null;

  Map<String, dynamic> toJson() => {
        'c': colorValue,
        'w': strokeWidth,
        if (isEraser) 'e': true,
        if (isHighlighter) 'h': true,
        if (shapeType != null) 'sh': shapeType!.name,
        'p': points.map((o) => [o.dx, o.dy]).toList(growable: false),
      };

  factory BodockPenStroke.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['p'];
    final pts = <Offset>[];
    if (rawPoints is List) {
      for (final p in rawPoints) {
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
          final dx = (p[0] as num).toDouble();
          final dy = (p[1] as num).toDouble();
          if (dx.isFinite && dy.isFinite) {
            pts.add(Offset(dx, dy));
          }
        }
      }
    }
    BodockPenShapeType? parsedShape;
    final rawShape = json['sh'];
    if (rawShape is String && rawShape.isNotEmpty) {
      for (final t in BodockPenShapeType.values) {
        if (t.name == rawShape) {
          parsedShape = t;
          break;
        }
      }
    }
    final rawColor = json['c'];
    final colorValue = (rawColor is num && rawColor.isFinite)
        ? rawColor.toInt()
        : 0xFF000000;
    final rawWidth = json['w'];
    final strokeWidth =
        (rawWidth is num && rawWidth.isFinite && rawWidth > 0)
            ? rawWidth.toDouble()
            : 4.0;
    final isEraser = json['e'] == true && parsedShape == null;
    final isHighlighter =
        json['h'] == true && !isEraser && parsedShape == null;
    return BodockPenStroke(
      points: pts,
      colorValue: colorValue,
      strokeWidth: strokeWidth,
      isEraser: isEraser,
      isHighlighter: isHighlighter,
      shapeType: parsedShape,
    );
  }
}

/// Computes the shortest distance from [point] to the line segment `[a, b]`.
double _distanceToSegment(Offset point, Offset a, Offset b) {
  final abx = b.dx - a.dx;
  final aby = b.dy - a.dy;
  final lenSq = abx * abx + aby * aby;
  if (lenSq <= 1e-9) {
    return (point - a).distance;
  }
  final t = (((point.dx - a.dx) * abx + (point.dy - a.dy) * aby) / lenSq)
      .clamp(0.0, 1.0);
  final proj = Offset(a.dx + t * abx, a.dy + t * aby);
  return (point - proj).distance;
}

/// Returns the two wing endpoints for an arrow from [start] to [end].
({Offset left, Offset right}) bodockPenArrowHeadPoints(
  Offset start,
  Offset end,
  double strokeWidth,
) {
  final dx = end.dx - start.dx;
  final dy = end.dy - start.dy;
  final len = math.sqrt(dx * dx + dy * dy);
  if (len < 1e-3) {
    return (left: end, right: end);
  }
  final headLen = math.min(
    (strokeWidth * 3.5).clamp(12.0, 28.0),
    len * 0.45,
  );
  final angle = math.atan2(dy, dx);
  const spread = math.pi / 6; // 30 degrees
  final left = Offset(
    end.dx - headLen * math.cos(angle - spread),
    end.dy - headLen * math.sin(angle - spread),
  );
  final right = Offset(
    end.dx - headLen * math.cos(angle + spread),
    end.dy - headLen * math.sin(angle + spread),
  );
  return (left: left, right: right);
}

/// Shared hit test for freehand strokes and geometric shapes.
bool bodockPenStrokeHitTest(
  BodockPenStroke stroke,
  Offset point,
  double radius,
) {
  final pts = stroke.points;
  if (pts.isEmpty) return false;
  final tol = radius + stroke.strokeWidth / 2;
  final shape = stroke.shapeType;
  if (shape != null) {
    final start = pts.first;
    final end = pts.last;
    switch (shape) {
      case BodockPenShapeType.line:
        return _distanceToSegment(point, start, end) <= tol;
      case BodockPenShapeType.arrow:
        if (_distanceToSegment(point, start, end) <= tol) return true;
        final wings = bodockPenArrowHeadPoints(start, end, stroke.strokeWidth);
        return _distanceToSegment(point, end, wings.left) <= tol ||
            _distanceToSegment(point, end, wings.right) <= tol;
      case BodockPenShapeType.rect:
        final rect = Rect.fromPoints(start, end);
        final tl = rect.topLeft;
        final tr = rect.topRight;
        final br = rect.bottomRight;
        final bl = rect.bottomLeft;
        return _distanceToSegment(point, tl, tr) <= tol ||
            _distanceToSegment(point, tr, br) <= tol ||
            _distanceToSegment(point, br, bl) <= tol ||
            _distanceToSegment(point, bl, tl) <= tol;
      case BodockPenShapeType.ellipse:
        final rect = Rect.fromPoints(start, end);
        final rx = rect.width / 2;
        final ry = rect.height / 2;
        if (rx < 1e-3 || ry < 1e-3) {
          return _distanceToSegment(point, start, end) <= tol;
        }
        final cx = rect.center.dx;
        final cy = rect.center.dy;
        const segments = 32;
        var prev = Offset(cx + rx, cy);
        for (var i = 1; i <= segments; i++) {
          final theta = (2 * math.pi * i) / segments;
          final curr =
              Offset(cx + rx * math.cos(theta), cy + ry * math.sin(theta));
          if (_distanceToSegment(point, prev, curr) <= tol) return true;
          prev = curr;
        }
        return false;
    }
  }

  final r2 = radius * radius;
  return pts.any((p) {
    final dx = p.dx - point.dx;
    final dy = p.dy - point.dy;
    return dx * dx + dy * dy <= r2;
  });
}

/// Shared canvas renderer for a single geometric shape.
void paintBodockPenShape(
  Canvas canvas,
  BodockPenShapeType shapeType,
  Offset start,
  Offset end,
  Paint paint, {
  required double strokeWidth,
}) {
  switch (shapeType) {
    case BodockPenShapeType.line:
      canvas.drawLine(start, end, paint);
    case BodockPenShapeType.rect:
      canvas.drawRect(Rect.fromPoints(start, end), paint);
    case BodockPenShapeType.ellipse:
      canvas.drawOval(Rect.fromPoints(start, end), paint);
    case BodockPenShapeType.arrow:
      canvas.drawLine(start, end, paint);
      final wings = bodockPenArrowHeadPoints(start, end, strokeWidth);
      if (wings.left != end || wings.right != end) {
        final headPath = Path()
          ..moveTo(wings.left.dx, wings.left.dy)
          ..lineTo(end.dx, end.dy)
          ..lineTo(wings.right.dx, wings.right.dy);
        canvas.drawPath(headPath, paint);
      }
  }
}

enum _PenHistoryKind { add, erase, clear }

class _PenHistoryEntry {
  const _PenHistoryEntry.add(BodockPenStroke stroke)
      : kind = _PenHistoryKind.add,
        strokes = const <BodockPenStroke>[],
        stroke = stroke,
        index = -1;

  const _PenHistoryEntry.erase(BodockPenStroke stroke, this.index)
      : kind = _PenHistoryKind.erase,
        strokes = const <BodockPenStroke>[],
        stroke = stroke;

  const _PenHistoryEntry.clear(this.strokes)
      : kind = _PenHistoryKind.clear,
        stroke = null,
        index = -1;

  final _PenHistoryKind kind;
  final List<BodockPenStroke> strokes;
  final BodockPenStroke? stroke;
  final int index;
}

/// Pure, domain-agnostic controller for [BodockNativePenEngine].
///
/// Contains ZERO toolbar UI, ZERO file-format opinions, and ZERO cloud logic.
/// `sys-pen-tools`, `mod-pendock`, and `mod-tbp` drive this controller.
class BodockPenController extends ChangeNotifier {
  final List<List<BodockPenStroke>> _pages = [<BodockPenStroke>[]];
  final List<List<_PenHistoryEntry>> _undoPages = [<_PenHistoryEntry>[]];
  final List<List<_PenHistoryEntry>> _redoPages = [<_PenHistoryEntry>[]];
  int _currentPage = 0;
  List<Offset>? _activePoints;

  int colorValue = 0xFF1E293B;
  double strokeWidth = 4.0;
  bool eraserMode = false;
  bool highlighterMode = false;
  double highlighterWidthMultiplier = 4.0;
  int highlighterAlpha = 0x66;
  bool partialEraserMode = false;
  bool laserMode = false;
  BodockPenShapeType? shapeMode;
  double eraserRadius = 18.0;
  bool passThrough = false;

  PenMode get penMode {
    if (laserMode) return PenMode.laser;
    if (passThrough) return PenMode.none;
    if (eraserMode || partialEraserMode) return PenMode.eraser;
    if (highlighterMode) return PenMode.highlighter;
    return PenMode.pen;
  }

  List<BodockPenStroke> get _strokes => _pages[_currentPage];
  List<_PenHistoryEntry> get _undoStack => _undoPages[_currentPage];
  List<_PenHistoryEntry> get _redoStack => _redoPages[_currentPage];

  int get currentPage => _currentPage;
  int get pageCount => _pages.length;
  List<BodockPenStroke> get strokes => List.unmodifiable(_strokes);
  List<Offset>? get activePoints => _activePoints;
  bool get canUndo => _undoStack.isNotEmpty || _strokes.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  void addPage() {
    _pages.add(<BodockPenStroke>[]);
    _undoPages.add(<_PenHistoryEntry>[]);
    _redoPages.add(<_PenHistoryEntry>[]);
    _currentPage = _pages.length - 1;
    _activePoints = null;
    notifyListeners();
  }

  void setPage(int index) {
    if (index < 0 || index >= _pages.length || index == _currentPage) return;
    _currentPage = index;
    _activePoints = null;
    notifyListeners();
  }

  /// Returns an unmodifiable snapshot of strokes for page [index],
  /// or an empty list when [index] is out of range.
  List<BodockPenStroke> strokesOfPage(int index) {
    if (index < 0 || index >= _pages.length) return const <BodockPenStroke>[];
    return List<BodockPenStroke>.unmodifiable(_pages[index]);
  }

  /// Removes the page at [index] while always preserving at least 1 page.
  void removePage(int index) {
    if (_pages.length <= 1 || index < 0 || index >= _pages.length) return;
    _pages.removeAt(index);
    _undoPages.removeAt(index);
    _redoPages.removeAt(index);
    if (_currentPage >= _pages.length) {
      _currentPage = _pages.length - 1;
    } else if (index < _currentPage) {
      _currentPage--;
    }
    _activePoints = null;
    notifyListeners();
  }

  void setHighlighter(bool enabled) {
    highlighterMode = enabled;
    if (enabled) {
      eraserMode = false;
      partialEraserMode = false;
      laserMode = false;
      shapeMode = null;
    }
    notifyListeners();
  }

  void setPartialEraser(bool enabled) {
    partialEraserMode = enabled;
    if (enabled) {
      eraserMode = false;
      highlighterMode = false;
      laserMode = false;
      shapeMode = null;
    }
    notifyListeners();
  }

  void setLaser(bool enabled) {
    laserMode = enabled;
    if (enabled) {
      eraserMode = false;
      partialEraserMode = false;
      highlighterMode = false;
      shapeMode = null;
    }
    notifyListeners();
  }

  /// Activates a geometric shape drawing tool, or returns to freehand pen when `null`.
  void setShapeMode(BodockPenShapeType? shape) {
    shapeMode = shape;
    if (shape != null) {
      passThrough = false;
      eraserMode = false;
      partialEraserMode = false;
      highlighterMode = false;
      laserMode = false;
    }
    notifyListeners();
  }

  void setPenMode(PenMode mode) {
    switch (mode) {
      case PenMode.none:
        passThrough = true;
        laserMode = false;
        shapeMode = null;
        break;
      case PenMode.pen:
        passThrough = false;
        eraserMode = false;
        partialEraserMode = false;
        highlighterMode = false;
        laserMode = false;
        shapeMode = null;
        break;
      case PenMode.highlighter:
        passThrough = false;
        eraserMode = false;
        partialEraserMode = false;
        highlighterMode = true;
        laserMode = false;
        shapeMode = null;
        break;
      case PenMode.eraser:
        passThrough = false;
        eraserMode = false;
        partialEraserMode = true;
        highlighterMode = false;
        laserMode = false;
        shapeMode = null;
        break;
      case PenMode.laser:
        passThrough = true;
        eraserMode = false;
        partialEraserMode = false;
        highlighterMode = false;
        laserMode = true;
        shapeMode = null;
        break;
    }
    notifyListeners();
  }

  void eraseAt(Offset point, {double? radius}) {
    final r = radius ?? eraserRadius;
    var removed = false;
    for (var i = _strokes.length - 1; i >= 0; i--) {
      if (bodockPenStrokeHitTest(_strokes[i], point, r)) {
        final erased = _strokes.removeAt(i);
        _undoStack.add(_PenHistoryEntry.erase(erased, i));
        _redoStack.clear();
        removed = true;
      }
    }
    if (removed) notifyListeners();
  }

  void beginStroke(Offset point) {
    if (passThrough || laserMode) return;
    if (partialEraserMode) {
      eraseAt(point);
      return;
    }
    if (shapeMode != null) {
      _activePoints = <Offset>[point, point];
    } else {
      _activePoints = <Offset>[point];
    }
    notifyListeners();
  }

  void appendPoint(Offset point) {
    if (passThrough || laserMode) return;
    if (partialEraserMode) {
      eraseAt(point);
      return;
    }
    if (_activePoints == null) return;
    if (shapeMode != null) {
      if (_activePoints!.length < 2) {
        _activePoints!.add(point);
      } else {
        _activePoints![1] = point;
      }
    } else {
      _activePoints!.add(point);
    }
    notifyListeners();
  }

  void endStroke() {
    if (partialEraserMode) return;
    if (_activePoints == null) return;
    if (_activePoints!.isNotEmpty) {
      final isShape = shapeMode != null;
      final points = isShape
          ? <Offset>[_activePoints!.first, _activePoints!.last]
          : List<Offset>.from(_activePoints!);
      final created = BodockPenStroke(
        points: points,
        colorValue: colorValue,
        strokeWidth: (!isShape && highlighterMode)
            ? strokeWidth * highlighterWidthMultiplier
            : strokeWidth,
        isEraser: !isShape && eraserMode,
        isHighlighter: !isShape && highlighterMode && !eraserMode,
        shapeType: shapeMode,
      );
      _strokes.add(created);
      _undoStack.add(_PenHistoryEntry.add(created));
      _redoStack.clear();
    }
    _activePoints = null;
    notifyListeners();
  }

  void undo() {
    if (_undoStack.isNotEmpty) {
      final entry = _undoStack.removeLast();
      switch (entry.kind) {
        case _PenHistoryKind.add:
          if (_strokes.isNotEmpty) {
            _strokes.removeLast();
          }
        case _PenHistoryKind.erase:
          final restored = entry.stroke;
          if (restored != null) {
            final insertAt = entry.index.clamp(0, _strokes.length);
            _strokes.insert(insertAt, restored);
          }
        case _PenHistoryKind.clear:
          _strokes
            ..clear()
            ..addAll(entry.strokes);
      }
      _redoStack.add(entry);
      notifyListeners();
      return;
    }
    if (_strokes.isEmpty) return;
    final popped = _strokes.removeLast();
    _redoStack.add(_PenHistoryEntry.add(popped));
    notifyListeners();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    final entry = _redoStack.removeLast();
    switch (entry.kind) {
      case _PenHistoryKind.add:
        final restored = entry.stroke;
        if (restored != null) {
          _strokes.add(restored);
        }
      case _PenHistoryKind.erase:
        final removeAt = entry.index;
        if (removeAt >= 0 && removeAt < _strokes.length) {
          _strokes.removeAt(removeAt);
        }
      case _PenHistoryKind.clear:
        _strokes.clear();
    }
    _undoStack.add(entry);
    notifyListeners();
  }

  void clear() {
    if (_strokes.isEmpty && _activePoints == null) return;
    if (_strokes.isNotEmpty) {
      _undoStack.add(
        _PenHistoryEntry.clear(List<BodockPenStroke>.from(_strokes)),
      );
      _strokes.clear();
      _redoStack.clear();
    }
    _activePoints = null;
    notifyListeners();
  }

  /// Replaces all pages, undo/redo stacks, and current page index atomically.
  void loadPages(List<List<BodockPenStroke>> pages, {int currentPage = 0}) {
    if (pages.isEmpty) {
      _pages
        ..clear()
        ..add(<BodockPenStroke>[]);
      _undoPages
        ..clear()
        ..add(<_PenHistoryEntry>[]);
      _redoPages
        ..clear()
        ..add(<_PenHistoryEntry>[]);
      _currentPage = 0;
    } else {
      _pages
        ..clear()
        ..addAll(pages.map((pg) => List<BodockPenStroke>.from(pg)));
      _undoPages
        ..clear()
        ..addAll(List.generate(_pages.length, (_) => <_PenHistoryEntry>[]));
      _redoPages
        ..clear()
        ..addAll(List.generate(_pages.length, (_) => <_PenHistoryEntry>[]));
      _currentPage = currentPage.clamp(0, _pages.length - 1);
    }
    _activePoints = null;
    notifyListeners();
  }

  /// Returns a snapshot of all pages (unmodifiable outer list, copied inner lists).
  List<List<BodockPenStroke>> snapshotPages() =>
      _pages.map((pg) => List<BodockPenStroke>.from(pg)).toList(growable: false);

  String exportJson() =>
      jsonEncode(_strokes.map((s) => s.toJson()).toList(growable: false));

  bool _isValidSurface(Size surface) =>
      surface.width.isFinite &&
      surface.height.isFinite &&
      surface.width > 0 &&
      surface.height > 0;

  /// Exports strokes with coordinates normalized to [0..1] relative to [surface]
  /// so ink stays anchored across window resizes and WebView zoom changes.
  String exportNormalizedJson(Size surface) {
    if (!_isValidSurface(surface)) {
      return exportJson();
    }
    final normalizedStrokes = _strokes.map((s) {
      final m = s.toJson();
      m['p'] = s.points
          .where((pt) => pt.dx.isFinite && pt.dy.isFinite)
          .map((pt) => [pt.dx / surface.width, pt.dy / surface.height])
          .where((pair) => pair[0].isFinite && pair[1].isFinite)
          .toList(growable: false);
      return m;
    }).toList(growable: false);
    return jsonEncode(<String, dynamic>{
      'normalized': true,
      'strokes': normalizedStrokes,
    });
  }

  /// Imports either normalized (`{"normalized": true, "strokes": [...]}`) or
  /// legacy logical-pixel stroke JSON, scaling normalized points to [surface].
  void importNormalizedJson(String raw, Size surface) {
    tryImportNormalizedJson(raw, surface);
  }

  /// Returns `true` when [raw] was parsed and committed cleanly.
  bool tryImportNormalizedJson(String raw, Size surface) {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e) {
      debugPrint('[BodockNativePenEngine] importNormalizedJson failed: $e');
      return false;
    }
    if (decoded is Map &&
        decoded['normalized'] == true &&
        decoded['strokes'] is List) {
      final hasSurface = _isValidSurface(surface);
      if (!hasSurface) {
        debugPrint(
          '[BodockNativePenEngine] importNormalizedJson invalid surface: $surface',
        );
      }
      final rawList = decoded['strokes'] as List;
      final parsed = <BodockPenStroke>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final stroke = BodockPenStroke.fromJson(Map<String, dynamic>.from(item));
        if (hasSurface) {
          final scaled = <Offset>[];
          for (final pt in stroke.points) {
            final sx = pt.dx * surface.width;
            final sy = pt.dy * surface.height;
            if (sx.isFinite && sy.isFinite && sx >= -1e6 && sy >= -1e6 && sx <= 1e6 && sy <= 1e6) {
              scaled.add(Offset(sx, sy));
            }
          }
          parsed.add(
            BodockPenStroke(
              points: scaled,
              colorValue: stroke.colorValue,
              strokeWidth: stroke.strokeWidth,
              isEraser: stroke.isEraser,
              isHighlighter: stroke.isHighlighter,
              shapeType: stroke.shapeType,
            ),
          );
        } else {
          parsed.add(stroke);
        }
      }
      _activePoints = null;
      _strokes
        ..clear()
        ..addAll(parsed);
      _undoStack.clear();
      _redoStack.clear();
      notifyListeners();
      return true;
    }
    return _applyDecodedJson(decoded);
  }

  String exportAllPagesJson() => jsonEncode({
        'page': _currentPage,
        'pages': _pages
            .map((pg) => pg.map((s) => s.toJson()).toList(growable: false))
            .toList(growable: false),
      });

  void importJson(String raw) {
    tryImportJson(raw);
  }

  /// Returns `true` when [raw] was parsed and committed cleanly.
  bool tryImportJson(String raw) {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e) {
      debugPrint('[BodockNativePenEngine] importJson failed: $e');
      return false;
    }
    return _applyDecodedJson(decoded);
  }

  bool _applyDecodedJson(dynamic decoded) {
    if (decoded is Map && decoded['pages'] is List) {
      final rawPages = decoded['pages'] as List;
      if (rawPages.isNotEmpty) {
        final parsedPages = <List<BodockPenStroke>>[];
        for (final pg in rawPages) {
          final pageStrokes = <BodockPenStroke>[];
          if (pg is List) {
            for (final m in pg) {
              if (m is Map) {
                pageStrokes.add(
                  BodockPenStroke.fromJson(Map<String, dynamic>.from(m)),
                );
              }
            }
          }
          parsedPages.add(pageStrokes);
        }
        final rawPage = decoded['page'];
        final pageIdx = (rawPage is num && rawPage.isFinite)
            ? rawPage.toInt().clamp(0, parsedPages.length - 1)
            : 0;
        _activePoints = null;
        _pages
          ..clear()
          ..addAll(parsedPages);
        _undoPages
          ..clear()
          ..addAll(List.generate(_pages.length, (_) => <_PenHistoryEntry>[]));
        _redoPages
          ..clear()
          ..addAll(List.generate(_pages.length, (_) => <_PenHistoryEntry>[]));
        _currentPage = pageIdx;
        notifyListeners();
        return true;
      }
      debugPrint('[BodockNativePenEngine] importJson empty pages list');
      return false;
    }
    if (decoded is! List) {
      debugPrint(
        '[BodockNativePenEngine] importJson unexpected JSON type: ${decoded.runtimeType}',
      );
      return false;
    }
    final parsedStrokes = <BodockPenStroke>[];
    for (final m in decoded) {
      if (m is Map) {
        parsedStrokes.add(
          BodockPenStroke.fromJson(Map<String, dynamic>.from(m)),
        );
      }
    }
    _activePoints = null;
    _strokes
      ..clear()
      ..addAll(parsedStrokes);
    _undoStack.clear();
    _redoStack.clear();
    notifyListeners();
    return true;
  }
}

/// Root (L0) Pure Transparent Pen Canvas Engine.
///
/// Can be stacked directly over a blank whiteboard, PDF, or NativeWebView (TBP).
class BodockNativePenEngine extends StatelessWidget {
  final BodockPenController controller;
  final Color backgroundColor;
  final void Function(Offset localPosition)? onSecondaryTap;

  const BodockNativePenEngine({
    super.key,
    required this.controller,
    this.backgroundColor = Colors.transparent,
    this.onSecondaryTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final canvas = ColoredBox(
          color: backgroundColor,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _BodockNativePenPainter(
                strokes: controller.strokes,
                activePoints: controller.activePoints,
                activeColor: Color(controller.colorValue),
                activeWidth: (controller.shapeMode == null &&
                        controller.highlighterMode)
                    ? controller.strokeWidth *
                        controller.highlighterWidthMultiplier
                    : controller.strokeWidth,
                activeEraser:
                    controller.shapeMode == null && controller.eraserMode,
                activeHighlighter: controller.shapeMode == null &&
                    controller.highlighterMode &&
                    !controller.eraserMode,
                activeShapeType: controller.shapeMode,
                highlighterAlpha: controller.highlighterAlpha,
              ),
              size: Size.infinite,
            ),
          ),
        );

        if (controller.passThrough || controller.laserMode) {
          return IgnorePointer(ignoring: true, child: canvas);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => controller.beginStroke(d.localPosition),
          onPanUpdate: (d) => controller.appendPoint(d.localPosition),
          onPanEnd: (_) => controller.endStroke(),
          onSecondaryTapUp: onSecondaryTap == null
              ? null
              : (d) => onSecondaryTap!(d.localPosition),
          child: canvas,
        );
      },
    );
  }
}

class _BodockNativePenPainter extends CustomPainter {
  final List<BodockPenStroke> strokes;
  final List<Offset>? activePoints;
  final Color activeColor;
  final double activeWidth;
  final bool activeEraser;
  final bool activeHighlighter;
  final BodockPenShapeType? activeShapeType;
  final int highlighterAlpha;

  const _BodockNativePenPainter({
    required this.strokes,
    required this.activePoints,
    required this.activeColor,
    required this.activeWidth,
    required this.activeEraser,
    required this.activeHighlighter,
    this.activeShapeType,
    this.highlighterAlpha = 0x66,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.saveLayer(Offset.zero & size, Paint());
    for (final stroke in strokes) {
      _drawStroke(
        canvas,
        stroke.points,
        Color(stroke.colorValue),
        stroke.strokeWidth,
        stroke.isEraser,
        stroke.isHighlighter,
        stroke.shapeType,
      );
    }
    if (activePoints != null && activePoints!.isNotEmpty) {
      _drawStroke(
        canvas,
        activePoints!,
        activeColor,
        activeWidth,
        activeEraser,
        activeHighlighter,
        activeShapeType,
      );
    }
    canvas.restore();
  }

  void _drawStroke(
    Canvas canvas,
    List<Offset> pts,
    Color color,
    double width,
    bool isEraser,
    bool isHighlighter,
    BodockPenShapeType? shapeType,
  ) {
    final effectiveColor = isEraser
        ? Colors.transparent
        : (isHighlighter ? color.withAlpha(highlighterAlpha) : color);
    final paint = Paint()
      ..color = effectiveColor
      ..blendMode = isEraser ? BlendMode.clear : BlendMode.srcOver
      ..strokeWidth = width
      ..strokeCap = isHighlighter ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (pts.isEmpty) return;

    if (shapeType != null) {
      paintBodockPenShape(
        canvas,
        shapeType,
        pts.first,
        pts.last,
        paint,
        strokeWidth: width,
      );
      return;
    }

    if (pts.length == 1) {
      canvas.drawCircle(pts.first, width / 2, paint..style = PaintingStyle.fill);
      return;
    }

    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final prev = pts[i - 1];
      final curr = pts[i];
      final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
      path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BodockNativePenPainter oldDelegate) => true;
}
