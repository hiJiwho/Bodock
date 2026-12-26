import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../evc/bodock_native_pen_engine.dart';
import 'bodock_pen_dock_models.dart';

/// Default export canvas width when the live canvas size is not yet measured.
const double kBodockPenDefaultExportWidth = 1280.0;

/// Default export canvas height when the live canvas size is not yet measured.
const double kBodockPenDefaultExportHeight = 720.0;

/// Vertical gap in pixels between stacked pages in multi-page exports.
const double kBodockPenExportPageGap = 24.0;

String _fmtNum(double v) {
  if (!v.isFinite) return '0';
  if ((v - v.roundToDouble()).abs() < 0.05) {
    return v.round().toString();
  }
  return v.toStringAsFixed(2);
}

String _colorToHex(int argb) {
  final rgb = argb & 0x00FFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

String _escapeXml(String raw) {
  return raw
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

String _buildSvgBackgroundElements(
  BodockPenBackground background,
  double width,
  double height,
) {
  final buf = StringBuffer();
  buf.writeln(
    '    <rect x="0" y="0" width="${_fmtNum(width)}" height="${_fmtNum(height)}" fill="${bodockPenBackgroundHex(background)}"/>',
  );
  if (background == BodockPenBackground.grid) {
    const step = 32.0;
    for (double x = 0; x <= width; x += step) {
      buf.writeln(
        '    <line x1="${_fmtNum(x)}" y1="0" x2="${_fmtNum(x)}" y2="${_fmtNum(height)}" stroke="#CBD5E1" stroke-opacity="0.55" stroke-width="1"/>',
      );
    }
    for (double y = 0; y <= height; y += step) {
      buf.writeln(
        '    <line x1="0" y1="${_fmtNum(y)}" x2="${_fmtNum(width)}" y2="${_fmtNum(y)}" stroke="#CBD5E1" stroke-opacity="0.55" stroke-width="1"/>',
      );
    }
  } else if (background == BodockPenBackground.lined) {
    const step = 36.0;
    for (double y = step; y <= height; y += step) {
      buf.writeln(
        '    <line x1="0" y1="${_fmtNum(y)}" x2="${_fmtNum(width)}" y2="${_fmtNum(y)}" stroke="#94A3B8" stroke-opacity="0.42" stroke-width="1"/>',
      );
    }
    if (width > 96) {
      buf.writeln(
        '    <line x1="72" y1="0" x2="72" y2="${_fmtNum(height)}" stroke="#EF4444" stroke-opacity="0.35" stroke-width="1.2"/>',
      );
    }
  }
  return buf.toString();
}

String _buildSvgStrokeElement(
  BodockPenStroke stroke,
  BodockPenBackground background,
  int highlighterAlpha,
) {
  final pts = stroke.points
      .where((p) => p.dx.isFinite && p.dy.isFinite)
      .toList(growable: false);
  if (pts.isEmpty) return '';

  final colorHex = stroke.isEraser
      ? bodockPenBackgroundHex(background)
      : _colorToHex(stroke.colorValue);
  final opacity = (!stroke.isEraser && stroke.isHighlighter)
      ? (highlighterAlpha.clamp(0, 255) / 255.0).toStringAsFixed(3)
      : null;
  final opacityAttr = opacity != null ? ' stroke-opacity="$opacity"' : '';
  final cap = stroke.isHighlighter ? 'square' : 'round';
  final sw = _fmtNum(stroke.strokeWidth);

  final shape = stroke.shapeType;
  if (shape != null) {
    final start = pts.first;
    final end = pts.last;
    switch (shape) {
      case BodockPenShapeType.line:
        return '    <line x1="${_fmtNum(start.dx)}" y1="${_fmtNum(start.dy)}" x2="${_fmtNum(end.dx)}" y2="${_fmtNum(end.dy)}" stroke="$colorHex" stroke-width="$sw" stroke-linecap="round"$opacityAttr/>';
      case BodockPenShapeType.rect:
        final rect = Rect.fromPoints(start, end);
        return '    <rect x="${_fmtNum(rect.left)}" y="${_fmtNum(rect.top)}" width="${_fmtNum(rect.width)}" height="${_fmtNum(rect.height)}" fill="none" stroke="$colorHex" stroke-width="$sw" stroke-linejoin="round"$opacityAttr/>';
      case BodockPenShapeType.ellipse:
        final rect = Rect.fromPoints(start, end);
        return '    <ellipse cx="${_fmtNum(rect.center.dx)}" cy="${_fmtNum(rect.center.dy)}" rx="${_fmtNum(rect.width / 2)}" ry="${_fmtNum(rect.height / 2)}" fill="none" stroke="$colorHex" stroke-width="$sw"$opacityAttr/>';
      case BodockPenShapeType.arrow:
        final wings = bodockPenArrowHeadPoints(start, end, stroke.strokeWidth);
        final headPoints =
            '${_fmtNum(wings.left.dx)},${_fmtNum(wings.left.dy)} ${_fmtNum(end.dx)},${_fmtNum(end.dy)} ${_fmtNum(wings.right.dx)},${_fmtNum(wings.right.dy)}';
        return '    <g stroke="$colorHex" stroke-width="$sw" stroke-linecap="round" stroke-linejoin="round" fill="none"$opacityAttr>\n'
            '      <line x1="${_fmtNum(start.dx)}" y1="${_fmtNum(start.dy)}" x2="${_fmtNum(end.dx)}" y2="${_fmtNum(end.dy)}"/>\n'
            '      <polyline points="$headPoints"/>\n'
            '    </g>';
    }
  }

  if (pts.length == 1) {
    final fillOpacity = opacity != null ? ' fill-opacity="$opacity"' : '';
    final r = _fmtNum(math.max(0.5, stroke.strokeWidth / 2));
    return '    <circle cx="${_fmtNum(pts.first.dx)}" cy="${_fmtNum(pts.first.dy)}" r="$r" fill="$colorHex"$fillOpacity/>';
  }

  final d = StringBuffer(
    'M ${_fmtNum(pts.first.dx)} ${_fmtNum(pts.first.dy)}',
  );
  for (var i = 1; i < pts.length; i++) {
    final prev = pts[i - 1];
    final curr = pts[i];
    final mx = (prev.dx + curr.dx) / 2;
    final my = (prev.dy + curr.dy) / 2;
    d.write(
      ' Q ${_fmtNum(prev.dx)} ${_fmtNum(prev.dy)} ${_fmtNum(mx)} ${_fmtNum(my)}',
    );
  }
  d.write(' L ${_fmtNum(pts.last.dx)} ${_fmtNum(pts.last.dy)}');

  return '    <path d="${d.toString()}" fill="none" stroke="$colorHex" stroke-width="$sw" stroke-linecap="$cap" stroke-linejoin="round"$opacityAttr/>';
}

/// Pure function generating a standalone SVG document string for a single PenDock page.
String buildBodockPenPageSvg({
  required List<BodockPenStroke> strokes,
  required BodockPenBackground background,
  double width = kBodockPenDefaultExportWidth,
  double height = kBodockPenDefaultExportHeight,
  int highlighterAlpha = 0x66,
  String? title,
}) {
  final w = width.isFinite && width > 1 ? width : kBodockPenDefaultExportWidth;
  final h = height.isFinite && height > 1 ? height : kBodockPenDefaultExportHeight;
  final buf = StringBuffer();
  buf.writeln('<?xml version="1.0" encoding="UTF-8"?>');
  buf.writeln(
    '<svg xmlns="http://www.w3.org/2000/svg" width="${_fmtNum(w)}" height="${_fmtNum(h)}" viewBox="0 0 ${_fmtNum(w)} ${_fmtNum(h)}">',
  );
  if (title != null && title.trim().isNotEmpty) {
    buf.writeln('  <title>${_escapeXml(title.trim())}</title>');
  }
  buf.writeln('  <g id="page-1">');
  buf.write(_buildSvgBackgroundElements(background, w, h));
  for (final stroke in strokes) {
    final el = _buildSvgStrokeElement(stroke, background, highlighterAlpha);
    if (el.isNotEmpty) buf.writeln(el);
  }
  buf.writeln('  </g>');
  buf.writeln('</svg>');
  return buf.toString();
}

/// Pure function generating a single multi-page SVG document with all pages
/// stacked vertically (`<g id="page-1">`, `<g id="page-2">`, ...).
String buildBodockPenAllPagesSvg({
  required List<List<BodockPenStroke>> pages,
  required BodockPenBackground background,
  double width = kBodockPenDefaultExportWidth,
  double height = kBodockPenDefaultExportHeight,
  double pageGap = kBodockPenExportPageGap,
  int highlighterAlpha = 0x66,
  String? title,
}) {
  final w = width.isFinite && width > 1 ? width : kBodockPenDefaultExportWidth;
  final h = height.isFinite && height > 1 ? height : kBodockPenDefaultExportHeight;
  final safePages =
      pages.isEmpty ? const <List<BodockPenStroke>>[<BodockPenStroke>[]] : pages;
  final safeGap = pageGap.isFinite && pageGap >= 0 ? pageGap : 0.0;
  final totalHeight =
      safePages.length * h + (safePages.length - 1) * safeGap;

  final buf = StringBuffer();
  buf.writeln('<?xml version="1.0" encoding="UTF-8"?>');
  buf.writeln(
    '<svg xmlns="http://www.w3.org/2000/svg" width="${_fmtNum(w)}" height="${_fmtNum(totalHeight)}" viewBox="0 0 ${_fmtNum(w)} ${_fmtNum(totalHeight)}">',
  );
  if (title != null && title.trim().isNotEmpty) {
    buf.writeln('  <title>${_escapeXml(title.trim())}</title>');
  }
  if (safePages.length > 1) {
    buf.writeln(
      '  <rect x="0" y="0" width="${_fmtNum(w)}" height="${_fmtNum(totalHeight)}" fill="#0F172A" fill-opacity="0.12"/>',
    );
  }
  for (var i = 0; i < safePages.length; i++) {
    final offsetY = i * (h + pageGap);
    buf.writeln(
      '  <g id="page-${i + 1}" transform="translate(0, ${_fmtNum(offsetY)})">',
    );
    buf.write(_buildSvgBackgroundElements(background, w, h));
    for (final stroke in safePages[i]) {
      final el = _buildSvgStrokeElement(stroke, background, highlighterAlpha);
      if (el.isNotEmpty) buf.writeln(el);
    }
    buf.writeln('  </g>');
  }
  buf.writeln('</svg>');
  return buf.toString();
}

/// Paints a PenDock background preset (solid fill + grid/lined pattern) onto [canvas].
void paintBodockPenBackground(
  Canvas canvas,
  Size size,
  BodockPenBackground background,
) {
  canvas.drawRect(
    Offset.zero & size,
    Paint()..color = bodockPenBackgroundFillColor(background),
  );
  if (background == BodockPenBackground.grid) {
    const step = 32.0;
    final paint = Paint()
      ..color = const Color(0xFFCBD5E1).withValues(alpha: 0.55)
      ..strokeWidth = 1.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  } else if (background == BodockPenBackground.lined) {
    const step = 36.0;
    final linePaint = Paint()
      ..color = const Color(0xFF94A3B8).withValues(alpha: 0.42)
      ..strokeWidth = 1.0;
    final marginPaint = Paint()
      ..color = const Color(0xFFEF4444).withValues(alpha: 0.35)
      ..strokeWidth = 1.2;
    for (double y = step; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    if (size.width > 96) {
      canvas.drawLine(const Offset(72, 0), Offset(72, size.height), marginPaint);
    }
  }
}

void _paintStrokesLayer(
  Canvas canvas,
  Size size,
  List<BodockPenStroke> strokes,
  int highlighterAlpha,
) {
  canvas.saveLayer(Offset.zero & size, Paint());
  for (final stroke in strokes) {
    final pts = stroke.points;
    if (pts.isEmpty) continue;
    final baseColor = Color(stroke.colorValue);
    final effectiveColor = stroke.isEraser
        ? Colors.transparent
        : (stroke.isHighlighter
            ? baseColor.withAlpha(highlighterAlpha)
            : baseColor);
    final paint = Paint()
      ..color = effectiveColor
      ..blendMode = stroke.isEraser ? BlendMode.clear : BlendMode.srcOver
      ..strokeWidth = stroke.strokeWidth
      ..strokeCap = stroke.isHighlighter ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final shape = stroke.shapeType;
    if (shape != null) {
      paintBodockPenShape(
        canvas,
        shape,
        pts.first,
        pts.last,
        paint,
        strokeWidth: stroke.strokeWidth,
      );
      continue;
    }

    if (pts.length == 1) {
      canvas.drawCircle(
        pts.first,
        math.max(0.5, stroke.strokeWidth / 2),
        paint..style = PaintingStyle.fill,
      );
      continue;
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
  canvas.restore();
}

/// Renders a single PenDock page into PNG bytes.
Future<Uint8List> renderBodockPenPagePng({
  required List<BodockPenStroke> strokes,
  required BodockPenBackground background,
  double width = kBodockPenDefaultExportWidth,
  double height = kBodockPenDefaultExportHeight,
  int highlighterAlpha = 0x66,
}) async {
  return renderBodockPenAllPagesPng(
    pages: <List<BodockPenStroke>>[strokes],
    background: background,
    width: width,
    height: height,
    pageGap: 0,
    highlighterAlpha: highlighterAlpha,
  );
}

/// Renders multiple PenDock pages vertically stacked into PNG bytes.
Future<Uint8List> renderBodockPenAllPagesPng({
  required List<List<BodockPenStroke>> pages,
  required BodockPenBackground background,
  double width = kBodockPenDefaultExportWidth,
  double height = kBodockPenDefaultExportHeight,
  double pageGap = kBodockPenExportPageGap,
  int highlighterAlpha = 0x66,
}) async {
  final w = width.isFinite && width > 1 ? width : kBodockPenDefaultExportWidth;
  final h = height.isFinite && height > 1 ? height : kBodockPenDefaultExportHeight;
  final safePages =
      pages.isEmpty ? const <List<BodockPenStroke>>[<BodockPenStroke>[]] : pages;
  final rawTotalH = safePages.length * h + (safePages.length - 1) * pageGap;

  // Guard against excessively tall bitmaps on web/desktop canvases.
  const maxDim = 8192.0;
  final scale = math.min(
    1.0,
    math.min(maxDim / w, maxDim / math.max(1.0, rawTotalH)),
  );
  final outW = math.max(1, (w * scale).round());
  final outH = math.max(1, (rawTotalH * scale).round());

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(scale, scale);

  if (safePages.length > 1) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, rawTotalH),
      Paint()..color = const Color(0xFF1E293B),
    );
  }
  final pageSize = Size(w, h);
  for (var i = 0; i < safePages.length; i++) {
    final dy = i * (h + pageGap);
    canvas.save();
    canvas.translate(0, dy);
    canvas.clipRect(Offset.zero & pageSize);
    paintBodockPenBackground(canvas, pageSize, background);
    _paintStrokesLayer(canvas, pageSize, safePages[i], highlighterAlpha);
    canvas.restore();
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(outW, outH);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('PNG 인코딩 결과가 비어 있습니다.');
    }
    return byteData.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}
