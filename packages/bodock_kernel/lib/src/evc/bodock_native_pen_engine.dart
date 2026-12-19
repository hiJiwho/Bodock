import 'dart:convert';

import 'package:flutter/material.dart';

/// Active drawing/pointer mode for [BodockNativePenEngine] (mirrors Boardest).
enum PenMode { none, pen, highlighter, eraser, laser }

/// A single freehand stroke rendered by [BodockNativePenEngine].
class BodockPenStroke {
  final List<Offset> points;
  final int colorValue;
  final double strokeWidth;
  final bool isEraser;
  final bool isHighlighter;

  const BodockPenStroke({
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

  factory BodockPenStroke.fromJson(Map<String, dynamic> json) {
    final rawPoints = (json['p'] as List<dynamic>?) ?? const [];
    final pts = <Offset>[];
    for (final p in rawPoints) {
      if (p is List && p.length >= 2) {
        pts.add(Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()));
      }
    }
    return BodockPenStroke(
      points: pts,
      colorValue: (json['c'] as num?)?.toInt() ?? 0xFF000000,
      strokeWidth: (json['w'] as num?)?.toDouble() ?? 4.0,
      isEraser: json['e'] == true,
      isHighlighter: json['h'] == true,
    );
  }
}

/// Pure, domain-agnostic controller for [BodockNativePenEngine].
///
/// Contains ZERO toolbar UI, ZERO file-format opinions, and ZERO cloud logic.
/// `sys-pen-tools`, `mod-pendock`, and `mod-tbp` drive this controller.
class BodockPenController extends ChangeNotifier {
  final List<List<BodockPenStroke>> _pages = [<BodockPenStroke>[]];
  final List<List<BodockPenStroke>> _redoPages = [<BodockPenStroke>[]];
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
  List<BodockPenStroke> get _redoStack => _redoPages[_currentPage];

  int get currentPage => _currentPage;
  int get pageCount => _pages.length;
  List<BodockPenStroke> get strokes => List.unmodifiable(_strokes);
  List<Offset>? get activePoints => _activePoints;
  bool get canUndo => _strokes.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  void addPage() {
    _pages.add(<BodockPenStroke>[]);
    _redoPages.add(<BodockPenStroke>[]);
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
    }
    notifyListeners();
  }

  void setPartialEraser(bool enabled) {
    partialEraserMode = enabled;
    if (enabled) {
      eraserMode = false;
      highlighterMode = false;
      laserMode = false;
    }
    notifyListeners();
  }

  void setLaser(bool enabled) {
    laserMode = enabled;
    if (enabled) {
      eraserMode = false;
      partialEraserMode = false;
      highlighterMode = false;
    }
    notifyListeners();
  }

  void setPenMode(PenMode mode) {
    switch (mode) {
      case PenMode.none:
        passThrough = true;
        laserMode = false;
        break;
      case PenMode.pen:
        passThrough = false;
        eraserMode = false;
        partialEraserMode = false;
        highlighterMode = false;
        laserMode = false;
        break;
      case PenMode.highlighter:
        passThrough = false;
        eraserMode = false;
        partialEraserMode = false;
        highlighterMode = true;
        laserMode = false;
        break;
      case PenMode.eraser:
        passThrough = false;
        eraserMode = false;
        partialEraserMode = true;
        highlighterMode = false;
        laserMode = false;
        break;
      case PenMode.laser:
        passThrough = true;
        eraserMode = false;
        partialEraserMode = false;
        highlighterMode = false;
        laserMode = true;
        break;
    }
    notifyListeners();
  }

  void eraseAt(Offset point, {double? radius}) {
    final r = radius ?? eraserRadius;
    final r2 = r * r;
    var removed = false;
    for (var i = _strokes.length - 1; i >= 0; i--) {
      final hit = _strokes[i].points.any((p) {
        final dx = p.dx - point.dx;
        final dy = p.dy - point.dy;
        return dx * dx + dy * dy <= r2;
      });
      if (hit) {
        _redoStack.add(_strokes.removeAt(i));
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
    _activePoints = <Offset>[point];
    notifyListeners();
  }

  void appendPoint(Offset point) {
    if (passThrough || laserMode) return;
    if (partialEraserMode) {
      eraseAt(point);
      return;
    }
    if (_activePoints == null) return;
    _activePoints!.add(point);
    notifyListeners();
  }

  void endStroke() {
    if (partialEraserMode) return;
    if (_activePoints == null) return;
    if (_activePoints!.isNotEmpty) {
      _strokes.add(
        BodockPenStroke(
          points: List<Offset>.from(_activePoints!),
          colorValue: colorValue,
          strokeWidth: highlighterMode
              ? strokeWidth * highlighterWidthMultiplier
              : strokeWidth,
          isEraser: eraserMode,
          isHighlighter: highlighterMode && !eraserMode,
        ),
      );
      _redoStack.clear();
    }
    _activePoints = null;
    notifyListeners();
  }

  void undo() {
    if (_strokes.isEmpty) return;
    _redoStack.add(_strokes.removeLast());
    notifyListeners();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _strokes.add(_redoStack.removeLast());
    notifyListeners();
  }

  void clear() {
    _strokes.clear();
    _redoStack.clear();
    _activePoints = null;
    notifyListeners();
  }

  String exportJson() =>
      jsonEncode(_strokes.map((s) => s.toJson()).toList(growable: false));

  String exportAllPagesJson() => jsonEncode({
        'page': _currentPage,
        'pages': _pages
            .map((pg) => pg.map((s) => s.toJson()).toList(growable: false))
            .toList(growable: false),
      });

  void importJson(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is Map && decoded['pages'] is List) {
      final rawPages = decoded['pages'] as List;
      if (rawPages.isNotEmpty) {
        _pages
          ..clear()
          ..addAll(rawPages.map((pg) => (pg is List ? pg : const [])
              .whereType<Map>()
              .map((m) => BodockPenStroke.fromJson(Map<String, dynamic>.from(m)))
              .toList()));
        _redoPages
          ..clear()
          ..addAll(List.generate(_pages.length, (_) => <BodockPenStroke>[]));
        _currentPage =
            ((decoded['page'] as num?)?.toInt() ?? 0).clamp(0, _pages.length - 1);
        notifyListeners();
        return;
      }
    }
    if (decoded is! List) return;
    _strokes
      ..clear()
      ..addAll(
        decoded
            .whereType<Map>()
            .map((m) => BodockPenStroke.fromJson(Map<String, dynamic>.from(m))),
      );
    _redoStack.clear();
    notifyListeners();
  }
}

/// Root (L0) Pure Transparent Pen Canvas Engine.
///
/// Can be stacked directly over a blank whiteboard, PDF, or NativeWebView (TBP).
class BodockNativePenEngine extends StatelessWidget {
  final BodockPenController controller;
  final Color backgroundColor;

  const BodockNativePenEngine({
    super.key,
    required this.controller,
    this.backgroundColor = Colors.transparent,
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
                activeWidth: controller.highlighterMode
                    ? controller.strokeWidth * controller.highlighterWidthMultiplier
                    : controller.strokeWidth,
                activeEraser: controller.eraserMode,
                activeHighlighter:
                    controller.highlighterMode && !controller.eraserMode,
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
  final int highlighterAlpha;

  const _BodockNativePenPainter({
    required this.strokes,
    required this.activePoints,
    required this.activeColor,
    required this.activeWidth,
    required this.activeEraser,
    required this.activeHighlighter,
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
