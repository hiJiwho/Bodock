import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../runtime/bodock_module_manager.dart';
import '../services/teacher_parity_service.dart';
import '../theme/bodock_design_system.dart';

// ─────────────────────────────────────────────────────────────────────────────
// PenDock v2 Models & Presets
// ─────────────────────────────────────────────────────────────────────────────

enum _PenTool {
  pen,
  fountain,
  highlighter,
  laser,
  shape,
  text,
  eraser,
  select,
  pan,
}

enum _PenShape {
  line,
  arrow,
  triangle,
  rectangle,
  circle,
  cube,
  cylinder,
}

enum _EraserMode { partial, whole }

enum _BgPattern { none, grid, line, dot, english, staff }

enum _FloatingPopup { none, pen, shape, eraser }

class _BgColorPreset {
  const _BgColorPreset(this.name, this.color, this.hex);

  final String name;
  final Color color;
  final String hex;
}

const List<_BgColorPreset> _kBgColorPresets = [
  _BgColorPreset('Obsidian Dark', Color(0xFF0A0D14), '#0A0D14'),
  _BgColorPreset('Blackboard Green', Color(0xFF122C1E), '#122C1E'),
  _BgColorPreset('Charcoal', Color(0xFF1C1A27), '#1C1A27'),
  _BgColorPreset('Navy', Color(0xFF0B132B), '#0B132B'),
  _BgColorPreset('Deep Forest', Color(0xFF0A2016), '#0A2016'),
  _BgColorPreset('Deep Purple', Color(0xFF1E152A), '#1E152A'),
  _BgColorPreset('Mocha', Color(0xFF231B19), '#231B19'),
  _BgColorPreset('Whiteboard', Color(0xFFFAFAFA), '#FAFAFA'),
  _BgColorPreset('Warm Sand', Color(0xFFF7F4EB), '#F7F4EB'),
  _BgColorPreset('Pastel Mint', Color(0xFFE0F2F1), '#E0F2F1'),
  _BgColorPreset('Soft Sky', Color(0xFFE3F2FD), '#E3F2FD'),
];

String _colorToHex(Color c) {
  final argb = c.toARGB32();
  final rgb = argb & 0x00FFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

Color _parseColor(dynamic raw, {Color fallback = const Color(0xFF0A0D14)}) {
  if (raw is int) return Color(raw);
  if (raw is num) return Color(raw.toInt());
  if (raw is String) {
    final cleaned = raw.trim().replaceFirst('#', '');
    if (cleaned.length == 6) {
      final v = int.tryParse('FF$cleaned', radix: 16);
      if (v != null) return Color(v);
    } else if (cleaned.length == 8) {
      final v = int.tryParse(cleaned, radix: 16);
      if (v != null) return Color(v);
    }
  }
  return fallback;
}

class _BoardStroke {
  const _BoardStroke({
    required this.id,
    required this.points,
    required this.color,
    required this.strokeWidth,
    this.tool = 'pen',
    this.widths = const [],
    this.shape,
  });

  final String id;
  final List<Offset> points;
  final List<double> widths;
  final Color color;
  final double strokeWidth;
  final String tool;
  final _PenShape? shape;

  bool get isHighlighter => tool == 'highlighter';
  bool get isFountain => tool == 'fountain';

  _BoardStroke translate(Offset delta) {
    return _BoardStroke(
      id: id,
      points: points.map((p) => p + delta).toList(),
      widths: List<double>.from(widths),
      color: color,
      strokeWidth: strokeWidth,
      tool: tool,
      shape: shape,
    );
  }

  Rect get bounds {
    if (points.isEmpty) return Rect.zero;
    var minX = points.first.dx;
    var maxX = points.first.dx;
    var minY = points.first.dy;
    var maxY = points.first.dy;
    for (final p in points) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tool': tool,
        'points': points.map((p) => {'x': p.dx, 'y': p.dy}).toList(),
        if (widths.isNotEmpty) 'widths': widths,
        'color': _colorToHex(color),
        'strokeWidth': strokeWidth,
        'isHighlighter': isHighlighter,
        if (shape != null) 'shape': shape!.name,
      };

  factory _BoardStroke.fromJson(Map<String, dynamic> json, {int fallbackIdx = 0}) {
    final pts = (json['points'] as List? ?? const []).map((raw) {
      if (raw is Map) {
        final x = ((raw['x'] ?? raw['dx'] ?? 0) as num).toDouble();
        final y = ((raw['y'] ?? raw['dy'] ?? 0) as num).toDouble();
        return Offset(x, y);
      }
      return Offset.zero;
    }).toList();

    final widths = (json['widths'] as List? ?? const [])
        .whereType<num>()
        .map((n) => n.toDouble())
        .toList();

    _PenShape? parsedShape;
    final shapeName = json['shape']?.toString();
    if (shapeName != null) {
      final normalized = shapeName == 'rect' ? 'rectangle' : shapeName;
      for (final candidate in _PenShape.values) {
        if (candidate.name == normalized) {
          parsedShape = candidate;
          break;
        }
      }
    }

    var tool = json['tool']?.toString() ?? 'pen';
    if (json['isHighlighter'] == true) {
      tool = 'highlighter';
    } else if (parsedShape != null) {
      tool = 'shape';
    }

    return _BoardStroke(
      id: json['id']?.toString() ??
          'st_${DateTime.now().microsecondsSinceEpoch}_$fallbackIdx',
      points: pts,
      widths: widths,
      color: _parseColor(json['color'], fallback: Colors.white),
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 4.0,
      tool: tool,
      shape: parsedShape,
    );
  }
}

class _TextAnnotation {
  const _TextAnnotation({
    required this.id,
    required this.position,
    required this.text,
    required this.color,
    this.fontSize = 22.0,
  });

  final String id;
  final Offset position;
  final String text;
  final Color color;
  final double fontSize;

  _TextAnnotation copyWith({
    Offset? position,
    String? text,
    Color? color,
    double? fontSize,
  }) {
    return _TextAnnotation(
      id: id,
      position: position ?? this.position,
      text: text ?? this.text,
      color: color ?? this.color,
      fontSize: fontSize ?? this.fontSize,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': position.dx,
        'y': position.dy,
        'text': text,
        'color': _colorToHex(color),
        'fontSize': fontSize,
      };

  factory _TextAnnotation.fromJson(
    Map<String, dynamic> json, {
    int fallbackIdx = 0,
  }) {
    return _TextAnnotation(
      id: json['id']?.toString() ??
          'txt_${DateTime.now().microsecondsSinceEpoch}_$fallbackIdx',
      position: Offset(
        ((json['x'] ?? 60) as num).toDouble(),
        ((json['y'] ?? 60) as num).toDouble(),
      ),
      text: json['text']?.toString() ?? '',
      color: _parseColor(json['color'], fallback: Colors.white),
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 22.0,
    );
  }
}

class _PageSnapshot {
  _PageSnapshot({
    required List<_BoardStroke> strokes,
    required List<_TextAnnotation> texts,
  })  : strokes = List<_BoardStroke>.from(strokes),
        texts = List<_TextAnnotation>.from(texts);

  final List<_BoardStroke> strokes;
  final List<_TextAnnotation> texts;
}

class _PenPageData {
  _PenPageData({
    List<_BoardStroke>? strokes,
    List<_TextAnnotation>? texts,
    this.bgColor = const Color(0xFF0A0D14),
    this.bgPattern = _BgPattern.none,
  })  : strokes = strokes ?? <_BoardStroke>[],
        texts = texts ?? <_TextAnnotation>[];

  final List<_BoardStroke> strokes;
  final List<_TextAnnotation> texts;
  final List<_PageSnapshot> undoHistory = [];
  final List<_PageSnapshot> redoStack = [];
  Color bgColor;
  _BgPattern bgPattern;

  _PenPageData clone() {
    return _PenPageData(
      strokes: strokes
          .map(
            (s) => _BoardStroke(
              id: '${s.id}_copy_${DateTime.now().microsecondsSinceEpoch}',
              points: List<Offset>.from(s.points),
              widths: List<double>.from(s.widths),
              color: s.color,
              strokeWidth: s.strokeWidth,
              tool: s.tool,
              shape: s.shape,
            ),
          )
          .toList(),
      texts: texts
          .map(
            (t) => _TextAnnotation(
              id: '${t.id}_copy_${DateTime.now().microsecondsSinceEpoch}',
              position: t.position,
              text: t.text,
              color: t.color,
              fontSize: t.fontSize,
            ),
          )
          .toList(),
      bgColor: bgColor,
      bgPattern: bgPattern,
    );
  }
}

Widget _wrapWithLocalizations(BuildContext context, Widget child) {
  if (Localizations.of<MaterialLocalizations>(context, MaterialLocalizations) !=
      null) {
    return child;
  }
  return Localizations(
    locale: const Locale('ko', 'KR'),
    delegates: const [
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    child: child,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Exported Entrypoint Views
// ─────────────────────────────────────────────────────────────────────────────

/// Dedicated PenDock (`mod-pendock`) native canvas view.
class BodockPenView extends StatelessWidget {
  const BodockPenView({super.key, required this.manager});

  final BodockModuleManager manager;

  @override
  Widget build(BuildContext context) {
    return BoardestBoardToolsView(
      manager: manager,
      initialTab: 0,
      lockedMode: true,
    );
  }
}

/// Dedicated RandomDock (`mod-randomdock`) presenter picker & dice view.
class BodockRandomView extends StatelessWidget {
  const BodockRandomView({super.key, required this.manager});

  final BodockModuleManager manager;

  @override
  Widget build(BuildContext context) {
    return BoardestBoardToolsView(
      manager: manager,
      initialTab: 1,
      lockedMode: true,
    );
  }
}

/// Backwards-compatible PenDock / RandomDock host view.
/// Defaults to PenDock when invoked via legacy `mod-board-tools`.
class BoardestBoardToolsView extends StatefulWidget {
  const BoardestBoardToolsView({
    super.key,
    required this.manager,
    this.initialTab = 0,
    this.lockedMode = false,
  });

  final BodockModuleManager manager;
  final int initialTab;
  final bool lockedMode;

  @override
  State<BoardestBoardToolsView> createState() => _BoardestBoardToolsViewState();
}

class _BoardestBoardToolsViewState extends State<BoardestBoardToolsView> {
  static const Color _bgDark = BodockColors.background;
  static const Color _surfaceDark = BodockColors.surface;
  static const Color _cardDark = BodockColors.card;
  static const Color _cobalt = BodockColors.primary;
  static const Color _cyan = BodockColors.cyan;
  static const Color _purple = BodockColors.indigo;
  static const Color _orange = BodockColors.warning;
  static const Color _green = BodockColors.success;
  static const Color _yellow = Color(0xFFFFD166);
  static const Color _coral = Color(0xFFEF4444);
  static const Color _inkBlack = Color(0xFF111827);

  static const String _penKvNamespace = 'mod-pendock';
  static const String _penKvKeyV2 = 'bstpen_v2';
  static const String _legacyPenKvNamespace = 'boardest_pen_pages';
  static const String _legacyPenKvKey = 'pages_v1';
  static const String _randomKvNamespace = 'mod-randomdock';
  static const String _randomKvKey = 'widget_state_v1';

  static const int _maxUndoSnapshots = 60;

  static const List<({Color color, String label})> _penPalette = [
    (color: Colors.white, label: '화이트'),
    (color: _inkBlack, label: '잉크 블랙'),
    (color: _cobalt, label: '코발트'),
    (color: _cyan, label: '시안'),
    (color: _green, label: '에메랄드'),
    (color: _yellow, label: '옐로우'),
    (color: Color(0xFFF97316), label: '오렌지'),
    (color: _coral, label: '크림슨'),
    (color: Color(0xFFA855F7), label: '퍼플'),
  ];

  int _selectedTab = 0;

  // ── PenDock v2 State ──
  final List<_PenPageData> _pages = [_PenPageData()];
  int _currentPageIndex = 0;
  _PenTool _activeTool = _PenTool.pen;
  _PenTool? _toolBeforeInvertedStylus;
  _PenShape _activeShape = _PenShape.line;
  _EraserMode _eraserMode = _EraserMode.partial;
  _FloatingPopup _openPopup = _FloatingPopup.none;

  Color _penColor = Colors.white;
  double _strokeWidth = 4.0;
  double _eraserSize = 24.0;
  bool _laserIsCrimson = true;
  bool _palmRejectionEnabled = true;
  bool _showFilmstrip = false;
  bool _splitViewEnabled = false;
  String _roomTag = '';

  // Active pointer / stylus / fountain velocity tracking
  int? _activePointerId;
  int _lastStylusMs = 0;
  int _lastPointMs = 0;
  double _lastFountainWidth = 4.0;
  _BoardStroke? _activeStroke;
  bool _eraserUndoPushed = false;

  // Laser pointer trail (fades over 1.2s, never saved to strokes)
  List<Offset> _laserPoints = [];
  double _laserOpacity = 1.0;
  Timer? _laserFadeTimer;

  // Lasso selection & move state
  List<Offset> _lassoPoints = [];
  final Set<String> _selectedStrokeIds = {};
  final Set<String> _selectedTextIds = {};
  bool _isDraggingSelection = false;
  Offset? _lastSelectionDragPos;

  // Pan & Zoom state
  double _canvasScale = 1.0;
  Offset _canvasOffset = Offset.zero;
  Offset? _lastPanScreenPos;

  // Persistence & CloudDock sync state
  bool _isSavingPages = false;
  bool _isLoadingPages = false;
  bool _isSyncingCloud = false;
  int _idCounter = 0;

  // ── RandomDock State ──
  final Random _secureRandom = Random.secure();
  int _randomSubMode = 0; // 0: 발표자 뽑기, 1: 다중 주사위
  int _maxStudent = 30;
  int? _currentResult;
  bool _isSpinning = false;
  final List<int> _drawHistory = [];
  int _diceCount = 1;
  List<int> _diceValues = [1];
  Timer? _spinTimer;

  // ── FilesDock Overlay State ──
  bool _overlayActive = false;

  _PenPageData get _currentPage => _pages[_currentPageIndex];

  String _nextId(String prefix) {
    _idCounter++;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab.clamp(0, 2);
    _loadSavedPages(silent: true);
    _loadRandomState();
    _loadRoomTag();
  }

  @override
  void dispose() {
    _spinTimer?.cancel();
    _laserFadeTimer?.cancel();
    super.dispose();
  }

  // ───────────────────────────────────────────────────────────────────────────
  // PenDock: Undo / Redo / Pages / Templates
  // ───────────────────────────────────────────────────────────────────────────

  void _pushUndoSnapshot() {
    final page = _currentPage;
    page.undoHistory.add(
      _PageSnapshot(strokes: page.strokes, texts: page.texts),
    );
    if (page.undoHistory.length > _maxUndoSnapshots) {
      page.undoHistory.removeAt(0);
    }
    page.redoStack.clear();
  }

  void _undo() {
    final page = _currentPage;
    if (page.undoHistory.isEmpty) return;
    setState(() {
      page.redoStack.add(
        _PageSnapshot(strokes: page.strokes, texts: page.texts),
      );
      final snap = page.undoHistory.removeLast();
      page.strokes
        ..clear()
        ..addAll(snap.strokes);
      page.texts
        ..clear()
        ..addAll(snap.texts);
      _activeStroke = null;
      _clearSelection();
    });
  }

  void _redo() {
    final page = _currentPage;
    if (page.redoStack.isEmpty) return;
    setState(() {
      page.undoHistory.add(
        _PageSnapshot(strokes: page.strokes, texts: page.texts),
      );
      final snap = page.redoStack.removeLast();
      page.strokes
        ..clear()
        ..addAll(snap.strokes);
      page.texts
        ..clear()
        ..addAll(snap.texts);
      _activeStroke = null;
      _clearSelection();
    });
  }

  void _clearCurrentPage() {
    final page = _currentPage;
    if (page.strokes.isEmpty && page.texts.isEmpty) return;
    _pushUndoSnapshot();
    setState(() {
      page.strokes.clear();
      page.texts.clear();
      _activeStroke = null;
      _clearSelection();
    });
  }

  void _clearSelection() {
    _selectedStrokeIds.clear();
    _selectedTextIds.clear();
    _lassoPoints = [];
    _isDraggingSelection = false;
    _lastSelectionDragPos = null;
  }

  void _goToPage(int index) {
    if (index < 0 || index >= _pages.length) return;
    setState(() {
      _currentPageIndex = index;
      _activeStroke = null;
      _laserPoints = [];
      _clearSelection();
    });
  }

  void _addPage() {
    setState(() {
      _pages.add(
        _PenPageData(
          bgColor: _currentPage.bgColor,
          bgPattern: _currentPage.bgPattern,
        ),
      );
      _currentPageIndex = _pages.length - 1;
      _activeStroke = null;
      _laserPoints = [];
      _clearSelection();
    });
  }

  void _duplicatePage(int index) {
    if (index < 0 || index >= _pages.length) return;
    setState(() {
      _pages.insert(index + 1, _pages[index].clone());
      _currentPageIndex = index + 1;
      _activeStroke = null;
      _clearSelection();
    });
    _showToast('${index + 1}페이지를 복제했습니다.', _cyan);
  }

  void _deletePage(int index) {
    if (_pages.length <= 1) {
      _clearCurrentPage();
      return;
    }
    setState(() {
      _pages.removeAt(index);
      if (_currentPageIndex >= _pages.length) {
        _currentPageIndex = _pages.length - 1;
      }
      _activeStroke = null;
      _clearSelection();
    });
  }

  void _setBackground({Color? color, _BgPattern? pattern}) {
    setState(() {
      if (color != null) {
        _currentPage.bgColor = color;
        final isLight = color.computeLuminance() > 0.5;
        if (isLight && _penColor == Colors.white) {
          _penColor = _inkBlack;
        } else if (!isLight && _penColor == _inkBlack) {
          _penColor = Colors.white;
        }
      }
      if (pattern != null) {
        _currentPage.bgPattern = pattern;
      }
    });
  }

  // ───────────────────────────────────────────────────────────────────────────
  // PenDock: .bstpen JSON v2 Save / Load / Export / CloudDock Sync
  // ───────────────────────────────────────────────────────────────────────────

  Map<String, dynamic> _buildBstPenV2Payload() {
    final pagesMap = <String, dynamic>{};
    final textsMap = <String, dynamic>{};
    final pageStyles = <String, dynamic>{};
    for (var i = 0; i < _pages.length; i++) {
      final key = '${i + 1}';
      pagesMap[key] = _pages[i].strokes.map((s) => s.toJson()).toList();
      textsMap[key] = _pages[i].texts.map((t) => t.toJson()).toList();
      pageStyles[key] = {
        'bgColor': _colorToHex(_pages[i].bgColor),
        'bgPattern': _pages[i].bgPattern.name,
      };
    }

    return {
      'version': 2,
      'strokesOnly': false,
      'totalPages': _pages.length,
      'currentPageIndex': _currentPageIndex,
      'bgColor': _colorToHex(_currentPage.bgColor),
      'bgPattern': _currentPage.bgPattern.name,
      'pageStyles': pageStyles,
      'pages': pagesMap,
      'texts': textsMap,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
    };
  }

  _BgPattern _parseBgPattern(String? raw) {
    if (raw == null) return _BgPattern.none;
    if (raw == 'lined') return _BgPattern.line;
    for (final p in _BgPattern.values) {
      if (p.name == raw) return p;
    }
    return _BgPattern.none;
  }

  bool _applyBstPenPayload(Map<String, dynamic> raw) {
    // Format v2: {version: 2, totalPages, bgColor, bgPattern, pages: {"1": [...]}, texts: {"1": [...]}}
    if (raw['pages'] is Map) {
      final pagesMap = (raw['pages'] as Map)
          .map((k, v) => MapEntry(k.toString(), v));
      final textsMap = raw['texts'] is Map
          ? (raw['texts'] as Map).map((k, v) => MapEntry(k.toString(), v))
          : <String, dynamic>{};
      final stylesMap = raw['pageStyles'] is Map
          ? (raw['pageStyles'] as Map)
              .map((k, v) => MapEntry(k.toString(), v))
          : <String, dynamic>{};

      final defaultBg = _parseColor(raw['bgColor']);
      final defaultPattern = _parseBgPattern(raw['bgPattern']?.toString());
      final totalPages = max(
        (raw['totalPages'] as num?)?.toInt() ?? 0,
        pagesMap.length,
      );
      if (totalPages <= 0) return false;

      final loaded = <_PenPageData>[];
      for (var i = 1; i <= totalPages; i++) {
        final key = '$i';
        final rawStrokes = pagesMap[key] as List? ?? const [];
        final strokes = <_BoardStroke>[];
        for (var idx = 0; idx < rawStrokes.length; idx++) {
          final item = rawStrokes[idx];
          if (item is Map) {
            strokes.add(
              _BoardStroke.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
                fallbackIdx: idx,
              ),
            );
          }
        }

        final rawTexts = textsMap[key] as List? ?? const [];
        final texts = <_TextAnnotation>[];
        for (var idx = 0; idx < rawTexts.length; idx++) {
          final item = rawTexts[idx];
          if (item is Map) {
            texts.add(
              _TextAnnotation.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
                fallbackIdx: idx,
              ),
            );
          }
        }

        var pageBg = defaultBg;
        var pagePattern = defaultPattern;
        final style = stylesMap[key];
        if (style is Map) {
          pageBg = _parseColor(style['bgColor'], fallback: defaultBg);
          pagePattern = _parseBgPattern(
            style['bgPattern']?.toString() ?? defaultPattern.name,
          );
        }

        loaded.add(
          _PenPageData(
            strokes: strokes,
            texts: texts,
            bgColor: pageBg,
            bgPattern: pagePattern,
          ),
        );
      }

      if (loaded.isNotEmpty) {
        final savedIdx = (raw['currentPageIndex'] as num?)?.toInt() ?? 0;
        setState(() {
          _pages
            ..clear()
            ..addAll(loaded);
          _currentPageIndex = savedIdx.clamp(0, _pages.length - 1);
          _activeStroke = null;
          _clearSelection();
        });
        return true;
      }
    }

    // Legacy v1 fallback: {pages: [{template, strokes: [...]}]}
    if (raw['pages'] is List) {
      final loaded = <_PenPageData>[];
      for (final item in raw['pages'] as List) {
        if (item is Map) {
          final map = item.map((k, v) => MapEntry(k.toString(), v));
          final tmpl = map['template']?.toString() ?? 'blackboard';
          final bg = switch (tmpl) {
            'whiteboard' => const Color(0xFFFAFAFA),
            'blackboard' => const Color(0xFF122C1E),
            _ => const Color(0xFF0A0D14),
          };
          final pat = switch (tmpl) {
            'grid' => _BgPattern.grid,
            'lined' => _BgPattern.line,
            _ => _BgPattern.none,
          };
          final rawStrokes = map['strokes'] as List? ?? const [];
          final strokes = <_BoardStroke>[];
          for (var idx = 0; idx < rawStrokes.length; idx++) {
            final s = rawStrokes[idx];
            if (s is Map) {
              strokes.add(
                _BoardStroke.fromJson(
                  s.map((k, v) => MapEntry(k.toString(), v)),
                  fallbackIdx: idx,
                ),
              );
            }
          }
          loaded.add(
            _PenPageData(strokes: strokes, bgColor: bg, bgPattern: pat),
          );
        }
      }
      if (loaded.isNotEmpty) {
        final savedIdx = (raw['currentPageIndex'] as num?)?.toInt() ?? 0;
        setState(() {
          _pages
            ..clear()
            ..addAll(loaded);
          _currentPageIndex = savedIdx.clamp(0, _pages.length - 1);
          _activeStroke = null;
          _clearSelection();
        });
        return true;
      }
    }
    return false;
  }

  Future<void> _savePages({bool syncCloud = false}) async {
    if (_isSavingPages) return;
    setState(() => _isSavingPages = true);
    try {
      final payload = _buildBstPenV2Payload();
      await widget.manager.syscalls
          .kvSet(_penKvNamespace, _penKvKeyV2, payload);
      if (syncCloud) {
        await _syncToCloudDock(payload, quiet: true);
      }
      if (!mounted) return;
      setState(() => _isSavingPages = false);
      _showToast(
        syncCloud
            ? '판서 ${_pages.length}페이지 저장 + CloudDock(bst-pen) 동기화 완료!'
            : '.bstpen v2 판서 ${_pages.length}페이지가 저장되었습니다.',
        _green,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSavingPages = false);
      _showToast('판서 저장 오류: $e', _coral);
    }
  }

  Future<void> _loadSavedPages({bool silent = false}) async {
    if (_isLoadingPages) return;
    setState(() => _isLoadingPages = true);
    try {
      var raw = await widget.manager.syscalls
          .kvGet(_penKvNamespace, _penKvKeyV2);
      raw ??= await widget.manager.syscalls
          .kvGet(_legacyPenKvNamespace, _legacyPenKvKey);
      if (!mounted) return;
      if (raw is Map) {
        final ok = _applyBstPenPayload(
          raw.map((k, v) => MapEntry(k.toString(), v)),
        );
        setState(() => _isLoadingPages = false);
        if (ok) {
          if (!silent) {
            _showToast('.bstpen 판서 ${_pages.length}페이지를 불러왔습니다.', _cyan);
          }
          return;
        }
      }
      setState(() => _isLoadingPages = false);
      if (!silent) {
        _showToast('저장된 판서 데이터가 없습니다.', _orange);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingPages = false);
      if (!silent) {
        _showToast('판서 불러오기 오류: $e', _coral);
      }
    }
  }

  Future<void> _syncToCloudDock(
    Map<String, dynamic> payload, {
    bool quiet = false,
  }) async {
    if (_isSyncingCloud) return;
    setState(() => _isSyncingCloud = true);
    try {
      var origin = 'local-cache';
      if (widget.manager.syscalls.hasService('sys-drive')) {
        final ensured = await widget.manager.syscalls
            .ipcCall('sys-drive', 'ensureStandardFolders', {});
        if (ensured is Map && ensured['origin'] != null) {
          origin = ensured['origin'].toString();
        }
        await widget.manager.syscalls.ipcCall(
          'sys-drive',
          'createMirroredFolder',
          {
            'name': 'pendock_${DateTime.now().millisecondsSinceEpoch}.bstpen',
            'parent': 'bst-pen',
          },
        );
      }
      await widget.manager.syscalls.kvSet('mod-cloud', 'bst_pen_latest', {
        ...payload,
        'folder': 'bst-pen',
        'origin': origin,
      });
      if (!mounted) return;
      setState(() => _isSyncingCloud = false);
      if (!quiet) {
        final label = origin == 'drive'
            ? 'CloudDock Google Drive (bst-pen) 동기화 완료!'
            : 'CloudDock 로컬 캐시 (bst-pen) 저장 완료 (미연결 시 자동 대기)';
        _showToast(label, origin == 'drive' ? _cyan : _orange);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSyncingCloud = false);
      if (!quiet) {
        _showToast('CloudDock 동기화 오류: $e', _coral);
      }
    }
  }

  Future<void> _showBstPenExportImportDialog() async {
    final jsonString = const JsonEncoder.withIndent('  ')
        .convert(_buildBstPenV2Payload());
    final controller = TextEditingController(text: jsonString);

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: _surfaceDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: _cobalt.withValues(alpha: 0.45)),
          ),
          title: const Row(
            children: [
              Icon(Icons.description_rounded, color: _cyan, size: 22),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  '.bstpen JSON v2 내보내기 / 가져오기',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '아래 .bstpen v2 JSON을 복사해 백업하거나, 외부 .bstpen JSON을 붙여넣어 판서를 즉시 복원할 수 있습니다.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 12.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: controller,
                    maxLines: 12,
                    style: const TextStyle(
                      color: _cyan,
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: _bgDark,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: controller.text));
                if (!mounted) return;
                _showToast('.bstpen JSON이 클립보드에 복사되었습니다.', _cyan);
              },
              icon: const Icon(Icons.copy_rounded, size: 16, color: _cyan),
              label: const Text('JSON 복사', style: TextStyle(color: _cyan)),
            ),
            ElevatedButton.icon(
              onPressed: () {
                try {
                  final decoded = jsonDecode(controller.text);
                  if (decoded is Map) {
                    final ok = _applyBstPenPayload(
                      decoded.map((k, v) => MapEntry(k.toString(), v)),
                    );
                    if (ok) {
                      Navigator.of(dialogCtx).pop();
                      _showToast('.bstpen v2 파일 가져오기 완료!', _green);
                      return;
                    }
                  }
                  _showToast('유효한 .bstpen v2 형식이 아닙니다.', _coral);
                } catch (e) {
                  _showToast('JSON 파싱 오류: $e', _coral);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: _cobalt,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.file_upload_rounded, size: 16),
              label: const Text('가져오기 적용'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('닫기', style: TextStyle(color: Colors.white70)),
            ),
          ],
        );
      },
    );
    controller.dispose();
  }

  // ───────────────────────────────────────────────────────────────────────────
  // PenDock: Pointer Handling (Palm Rejection, Inverted Stylus, Tools)
  // ───────────────────────────────────────────────────────────────────────────

  Offset _toCanvasPos(Offset localPos) {
    return (localPos - _canvasOffset) / _canvasScale;
  }

  bool _shouldRejectPalm(PointerEvent event) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      _lastStylusMs = now;
      return false;
    }
    if (!_palmRejectionEnabled) return false;
    if (event.kind == PointerDeviceKind.touch) {
      if (now - _lastStylusMs < 2500) return true;
      if (event.radiusMajor > 22.0 || event.size > 0.08) return true;
    }
    return false;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_shouldRejectPalm(event)) return;
    if (_activePointerId != null && _activePointerId != event.pointer) return;
    _activePointerId = event.pointer;

    if (_openPopup != _FloatingPopup.none) {
      setState(() => _openPopup = _FloatingPopup.none);
    }

    // Auto-switch to eraser on invertedStylus
    if (event.kind == PointerDeviceKind.invertedStylus &&
        _activeTool != _PenTool.eraser) {
      _toolBeforeInvertedStylus = _activeTool;
      setState(() => _activeTool = _PenTool.eraser);
    }

    final screenPos = event.localPosition;
    final canvasPos = _toCanvasPos(screenPos);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastPointMs = nowMs;

    switch (_activeTool) {
      case _PenTool.pan:
        _lastPanScreenPos = screenPos;
        return;

      case _PenTool.text:
        _activePointerId = null;
        _handleTextCanvasTap(canvasPos);
        return;

      case _PenTool.eraser:
        _eraserUndoPushed = false;
        _eraseAt(canvasPos);
        return;

      case _PenTool.laser:
        _laserFadeTimer?.cancel();
        setState(() {
          _laserPoints = [canvasPos];
          _laserOpacity = 1.0;
        });
        return;

      case _PenTool.select:
        final selRect = _selectedBounds();
        if (selRect != null && selRect.inflate(16).contains(canvasPos)) {
          _pushUndoSnapshot();
          setState(() {
            _isDraggingSelection = true;
            _lastSelectionDragPos = canvasPos;
          });
        } else {
          setState(() {
            _clearSelection();
            _lassoPoints = [canvasPos];
          });
        }
        return;

      case _PenTool.shape:
        _pushUndoSnapshot();
        setState(() {
          _activeStroke = _BoardStroke(
            id: _nextId('shape'),
            points: [canvasPos, canvasPos],
            color: _penColor,
            strokeWidth: _strokeWidth,
            tool: 'shape',
            shape: _activeShape,
          );
        });
        return;

      case _PenTool.highlighter:
        _pushUndoSnapshot();
        setState(() {
          _activeStroke = _BoardStroke(
            id: _nextId('hl'),
            points: [canvasPos],
            color: _penColor,
            strokeWidth: _strokeWidth * 3.2,
            tool: 'highlighter',
          );
        });
        return;

      case _PenTool.fountain:
        _pushUndoSnapshot();
        _lastFountainWidth = _strokeWidth * 1.1;
        setState(() {
          _activeStroke = _BoardStroke(
            id: _nextId('ftn'),
            points: [canvasPos],
            widths: [_lastFountainWidth],
            color: _penColor,
            strokeWidth: _strokeWidth,
            tool: 'fountain',
          );
        });
        return;

      case _PenTool.pen:
        _pushUndoSnapshot();
        setState(() {
          _activeStroke = _BoardStroke(
            id: _nextId('pen'),
            points: [canvasPos],
            color: _penColor,
            strokeWidth: _strokeWidth,
            tool: 'pen',
          );
        });
        return;
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_activePointerId != event.pointer) return;
    final screenPos = event.localPosition;
    final canvasPos = _toCanvasPos(screenPos);

    switch (_activeTool) {
      case _PenTool.pan:
        if (_lastPanScreenPos != null) {
          final delta = screenPos - _lastPanScreenPos!;
          setState(() {
            _canvasOffset += delta;
            _lastPanScreenPos = screenPos;
          });
        }
        return;

      case _PenTool.text:
        return;

      case _PenTool.eraser:
        _eraseAt(canvasPos);
        return;

      case _PenTool.laser:
        setState(() {
          _laserPoints = [..._laserPoints, canvasPos];
          if (_laserPoints.length > 56) {
            _laserPoints = _laserPoints.sublist(_laserPoints.length - 56);
          }
          _laserOpacity = 1.0;
        });
        return;

      case _PenTool.select:
        if (_isDraggingSelection && _lastSelectionDragPos != null) {
          final delta = canvasPos - _lastSelectionDragPos!;
          setState(() {
            for (var i = 0; i < _currentPage.strokes.length; i++) {
              final s = _currentPage.strokes[i];
              if (_selectedStrokeIds.contains(s.id)) {
                _currentPage.strokes[i] = s.translate(delta);
              }
            }
            for (var i = 0; i < _currentPage.texts.length; i++) {
              final t = _currentPage.texts[i];
              if (_selectedTextIds.contains(t.id)) {
                _currentPage.texts[i] = t.copyWith(
                  position: t.position + delta,
                );
              }
            }
            _lastSelectionDragPos = canvasPos;
          });
        } else {
          setState(() {
            _lassoPoints = [..._lassoPoints, canvasPos];
          });
        }
        return;

      case _PenTool.shape:
        if (_activeStroke == null || _activeStroke!.points.isEmpty) return;
        setState(() {
          _activeStroke = _BoardStroke(
            id: _activeStroke!.id,
            points: [_activeStroke!.points.first, canvasPos],
            color: _activeStroke!.color,
            strokeWidth: _activeStroke!.strokeWidth,
            tool: 'shape',
            shape: _activeStroke!.shape,
          );
        });
        return;

      case _PenTool.fountain:
        if (_activeStroke == null) return;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final dt = max(1, nowMs - _lastPointMs);
        final dist = (canvasPos - _activeStroke!.points.last).distance;
        if (dist < 1.2) return;
        final velocity = dist / dt; // px/ms
        final targetWidth =
            (_strokeWidth * (1.45 - velocity * 0.48)).clamp(
          max(1.0, _strokeWidth * 0.42),
          _strokeWidth * 1.48,
        );
        _lastFountainWidth = _lastFountainWidth * 0.65 + targetWidth * 0.35;
        _lastPointMs = nowMs;
        setState(() {
          _activeStroke = _BoardStroke(
            id: _activeStroke!.id,
            points: [..._activeStroke!.points, canvasPos],
            widths: [..._activeStroke!.widths, _lastFountainWidth],
            color: _activeStroke!.color,
            strokeWidth: _activeStroke!.strokeWidth,
            tool: 'fountain',
          );
        });
        return;

      case _PenTool.highlighter:
      case _PenTool.pen:
        if (_activeStroke == null) return;
        if ((canvasPos - _activeStroke!.points.last).distance < 1.2) return;
        setState(() {
          _activeStroke = _BoardStroke(
            id: _activeStroke!.id,
            points: [..._activeStroke!.points, canvasPos],
            color: _activeStroke!.color,
            strokeWidth: _activeStroke!.strokeWidth,
            tool: _activeStroke!.tool,
          );
        });
        return;
    }
  }

  void _handlePointerEnd(PointerEvent event) {
    if (_activePointerId != event.pointer) return;
    _activePointerId = null;
    _lastPanScreenPos = null;

    if (_activeTool == _PenTool.eraser) {
      _eraserUndoPushed = false;
    } else if (_activeTool == _PenTool.laser) {
      _startLaserFadeOut();
    } else if (_activeTool == _PenTool.select) {
      if (_isDraggingSelection) {
        setState(() {
          _isDraggingSelection = false;
          _lastSelectionDragPos = null;
        });
      } else if (_lassoPoints.length >= 3) {
        _finalizeLassoSelection();
      } else {
        setState(() => _lassoPoints = []);
      }
    } else if (_activeStroke != null) {
      setState(() {
        _currentPage.strokes.add(_activeStroke!);
        _activeStroke = null;
      });
    }

    if (_toolBeforeInvertedStylus != null) {
      setState(() {
        _activeTool = _toolBeforeInvertedStylus!;
        _toolBeforeInvertedStylus = null;
      });
    }
  }

  void _startLaserFadeOut() {
    _laserFadeTimer?.cancel();
    // 24 ticks * 50ms = 1.2s smooth fade out
    var tick = 0;
    const totalTicks = 24;
    _laserFadeTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      tick++;
      final nextOpacity = (1.0 - (tick / totalTicks)).clamp(0.0, 1.0);
      if (tick >= totalTicks) {
        timer.cancel();
        setState(() {
          _laserPoints = [];
          _laserOpacity = 1.0;
        });
      } else {
        setState(() => _laserOpacity = nextOpacity);
      }
    });
  }

  // ── Eraser (Partial-segment vs Whole-stroke) ──

  void _eraseAt(Offset center) {
    final page = _currentPage;
    final radius = _eraserSize / _canvasScale;
    final nextStrokes = <_BoardStroke>[];
    var changed = false;

    for (final s in page.strokes) {
      if (_eraserMode == _EraserMode.whole || s.shape != null) {
        if (_strokeHitByEraser(s, center, radius)) {
          changed = true;
        } else {
          nextStrokes.add(s);
        }
      } else {
        // Partial-segment eraser: split freehand strokes around erased points
        final splitPieces = _splitStrokeByEraser(s, center, radius);
        if (splitPieces == null) {
          nextStrokes.add(s);
        } else {
          changed = true;
          nextStrokes.addAll(splitPieces);
        }
      }
    }

    if (changed) {
      if (!_eraserUndoPushed) {
        _pushUndoSnapshot();
        _eraserUndoPushed = true;
      }
      setState(() {
        page.strokes
          ..clear()
          ..addAll(nextStrokes);
      });
    }
  }

  bool _strokeHitByEraser(_BoardStroke stroke, Offset center, double radius) {
    if (stroke.points.isEmpty) return false;
    if (stroke.shape != null && stroke.points.length >= 2) {
      final rect =
          Rect.fromPoints(stroke.points.first, stroke.points.last).inflate(radius);
      return rect.contains(center);
    }
    return stroke.points.any((pt) => (pt - center).distance <= radius);
  }

  List<_BoardStroke>? _splitStrokeByEraser(
    _BoardStroke stroke,
    Offset center,
    double radius,
  ) {
    var hitAny = false;
    final segments = <List<int>>[];
    var current = <int>[];

    for (var i = 0; i < stroke.points.length; i++) {
      if ((stroke.points[i] - center).distance <= radius) {
        hitAny = true;
        if (current.isNotEmpty) {
          segments.add(current);
          current = <int>[];
        }
      } else {
        current.add(i);
      }
    }
    if (current.isNotEmpty) {
      segments.add(current);
    }
    if (!hitAny) return null;

    final result = <_BoardStroke>[];
    for (final seg in segments) {
      if (seg.length < 2 && stroke.points.length > 1) continue;
      final pts = seg.map((idx) => stroke.points[idx]).toList();
      final ws = stroke.widths.length == stroke.points.length
          ? seg.map((idx) => stroke.widths[idx]).toList()
          : const <double>[];
      result.add(
        _BoardStroke(
          id: _nextId('seg'),
          points: pts,
          widths: ws,
          color: stroke.color,
          strokeWidth: stroke.strokeWidth,
          tool: stroke.tool,
        ),
      );
    }
    return result;
  }

  // ── Lasso Ray-Casting Point-in-Polygon Selection ──

  bool _pointInPolygon(Offset point, List<Offset> polygon) {
    if (polygon.length < 3) return false;
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final xi = polygon[i].dx;
      final yi = polygon[i].dy;
      final xj = polygon[j].dx;
      final yj = polygon[j].dy;
      final dy = (yj - yi) == 0 ? 1e-9 : (yj - yi);
      final intersect = ((yi > point.dy) != (yj > point.dy)) &&
          (point.dx < (xj - xi) * (point.dy - yi) / dy + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  void _finalizeLassoSelection() {
    final poly = _lassoPoints;
    final matchedStrokes = <String>{};
    final matchedTexts = <String>{};

    for (final s in _currentPage.strokes) {
      if (s.points.any((pt) => _pointInPolygon(pt, poly)) ||
          _pointInPolygon(s.bounds.center, poly)) {
        matchedStrokes.add(s.id);
      }
    }
    for (final t in _currentPage.texts) {
      if (_pointInPolygon(t.position, poly)) {
        matchedTexts.add(t.id);
      }
    }

    setState(() {
      _selectedStrokeIds
        ..clear()
        ..addAll(matchedStrokes);
      _selectedTextIds
        ..clear()
        ..addAll(matchedTexts);
      _lassoPoints = [];
    });
  }

  Rect? _selectedBounds() {
    Rect? acc;
    for (final s in _currentPage.strokes) {
      if (_selectedStrokeIds.contains(s.id)) {
        acc = acc == null ? s.bounds : acc.expandToInclude(s.bounds);
      }
    }
    for (final t in _currentPage.texts) {
      if (_selectedTextIds.contains(t.id)) {
        final r = Rect.fromLTWH(t.position.dx, t.position.dy, 120, t.fontSize + 14);
        acc = acc == null ? r : acc.expandToInclude(r);
      }
    }
    return acc;
  }

  void _deleteSelectedItems() {
    if (_selectedStrokeIds.isEmpty && _selectedTextIds.isEmpty) return;
    _pushUndoSnapshot();
    setState(() {
      _currentPage.strokes
          .removeWhere((s) => _selectedStrokeIds.contains(s.id));
      _currentPage.texts.removeWhere((t) => _selectedTextIds.contains(t.id));
      _clearSelection();
    });
  }

  // ── Text Annotation Placement & Editing ──

  Future<void> _handleTextCanvasTap(Offset canvasPos) async {
    _TextAnnotation? existing;
    for (final t in _currentPage.texts) {
      final hitRect = Rect.fromLTWH(
        t.position.dx - 10,
        t.position.dy - 10,
        max(100.0, t.text.length * t.fontSize * 0.65 + 24),
        t.fontSize + 28,
      );
      if (hitRect.contains(canvasPos)) {
        existing = t;
        break;
      }
    }
    await _showTextAnnotationDialog(
      position: existing?.position ?? canvasPos,
      existing: existing,
    );
  }

  Future<void> _showTextAnnotationDialog({
    required Offset position,
    _TextAnnotation? existing,
  }) async {
    final controller = TextEditingController(text: existing?.text ?? '');
    var pickedColor = existing?.color ?? _penColor;
    var pickedSize = existing?.fontSize ?? 24.0;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: _surfaceDark,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: _cobalt.withValues(alpha: 0.45)),
              ),
              title: Text(
                existing == null ? '텍스트 주석 추가' : '텍스트 주석 편집',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              content: SingleChildScrollView(
                child: SizedBox(
                  width: 380,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: controller,
                        autofocus: true,
                        maxLines: 3,
                        style: TextStyle(
                          color: pickedColor == _inkBlack
                              ? Colors.white
                              : pickedColor,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: InputDecoration(
                          hintText: '칠판에 표시할 텍스트를 입력하세요...',
                          hintStyle: TextStyle(
                            color: Colors.white.withValues(alpha: 0.4),
                          ),
                          filled: true,
                          fillColor: _bgDark,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Text(
                            '글자 크기',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: pickedSize,
                              min: 14,
                              max: 52,
                              activeColor: _cyan,
                              onChanged: (v) =>
                                  setDialogState(() => pickedSize = v),
                            ),
                          ),
                          Text(
                            '${pickedSize.round()}px',
                            style: const TextStyle(
                              color: _cyan,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _penPalette.map((entry) {
                          final active = pickedColor == entry.color;
                          return GestureDetector(
                            onTap: () =>
                                setDialogState(() => pickedColor = entry.color),
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: entry.color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: active ? _cyan : Colors.white38,
                                  width: active ? 3 : 1.2,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                if (existing != null)
                  TextButton(
                    onPressed: () {
                      _pushUndoSnapshot();
                      setState(() {
                        _currentPage.texts
                            .removeWhere((t) => t.id == existing.id);
                      });
                      Navigator.of(dialogCtx).pop();
                    },
                    child:
                        const Text('삭제', style: TextStyle(color: _coral)),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text(
                    '취소',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
                ElevatedButton(
                  onPressed: () {
                    final text = controller.text.trim();
                    if (text.isEmpty) {
                      Navigator.of(dialogCtx).pop();
                      return;
                    }
                    _pushUndoSnapshot();
                    setState(() {
                      if (existing == null) {
                        _currentPage.texts.add(
                          _TextAnnotation(
                            id: _nextId('txt'),
                            position: position,
                            text: text,
                            color: pickedColor,
                            fontSize: pickedSize,
                          ),
                        );
                      } else {
                        final idx = _currentPage.texts
                            .indexWhere((t) => t.id == existing.id);
                        if (idx >= 0) {
                          _currentPage.texts[idx] = existing.copyWith(
                            text: text,
                            color: pickedColor,
                            fontSize: pickedSize,
                          );
                        }
                      }
                    });
                    Navigator.of(dialogCtx).pop();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _cobalt,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('적용'),
                ),
              ],
            );
          },
        );
      },
    );
    controller.dispose();
  }

  // ── Background Template Modal ──

  Future<void> _showBackgroundModal() async {
    const patternItems = [
      (pattern: _BgPattern.none, label: '무지', icon: Icons.crop_din_rounded),
      (pattern: _BgPattern.grid, label: '모눈 40px', icon: Icons.grid_4x4_rounded),
      (pattern: _BgPattern.line, label: '줄노트 30px', icon: Icons.notes_rounded),
      (pattern: _BgPattern.dot, label: '도트 40px', icon: Icons.blur_on_rounded),
      (
        pattern: _BgPattern.english,
        label: '영어 4선',
        icon: Icons.abc_rounded,
      ),
      (
        pattern: _BgPattern.staff,
        label: '오선지',
        icon: Icons.music_note_rounded,
      ),
    ];

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return AlertDialog(
              backgroundColor: _surfaceDark,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
                side: BorderSide(color: _cobalt.withValues(alpha: 0.45)),
              ),
              title: const Row(
                children: [
                  Icon(Icons.palette_rounded, color: _cyan, size: 22),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '배경 색상 & 속지 템플릿',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: SizedBox(
                  width: 480,
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '배경 색상 (11종 프리셋)',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: _kBgColorPresets.map((preset) {
                        final selected = _currentPage.bgColor == preset.color;
                        return Tooltip(
                          message: '${preset.name} (${preset.hex})',
                          child: InkWell(
                            onTap: () {
                              _setBackground(color: preset.color);
                              setModalState(() {});
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              width: 78,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: preset.color,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: selected
                                      ? _cyan
                                      : Colors.white.withValues(alpha: 0.22),
                                  width: selected ? 2.5 : 1.0,
                                ),
                              ),
                              child: Text(
                                preset.name.split(' ').first,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: preset.color.computeLuminance() > 0.5
                                      ? _inkBlack
                                      : Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      '배경 속지 템플릿 (6종)',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: patternItems.map((item) {
                        final selected = _currentPage.bgPattern == item.pattern;
                        return ChoiceChip(
                          selected: selected,
                          onSelected: (_) {
                            _setBackground(pattern: item.pattern);
                            setModalState(() {});
                          },
                          backgroundColor: _bgDark,
                          selectedColor: _cobalt.withValues(alpha: 0.32),
                          side: BorderSide(
                            color: selected ? _cyan : Colors.white24,
                          ),
                          avatar: Icon(
                            item.icon,
                            size: 16,
                            color: selected ? _cyan : Colors.white70,
                          ),
                          label: Text(
                            item.label,
                            style: TextStyle(
                              color: selected ? Colors.white : Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              ),
              actions: [
                ElevatedButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _cobalt,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('완료'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // RandomDock Logic + Shared KV Persistence (`mod-randomdock`/`widget_state_v1`)
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> _loadRandomState() async {
    try {
      final raw = await widget.manager.syscalls
          .kvGet(_randomKvNamespace, _randomKvKey);
      if (!mounted || raw is! Map) return;
      final savedMax =
          (raw['maxStudent'] ?? raw['maxNumber']) as num?;
      final savedHistory = raw['drawHistory'] as List?;
      final savedDiceCount = raw['diceCount'] as num?;
      setState(() {
        if (savedMax != null) {
          _maxStudent = savedMax.toInt().clamp(1, 60);
        }
        if (savedHistory != null) {
          _drawHistory
            ..clear()
            ..addAll(savedHistory.whereType<num>().map((e) => e.toInt()));
          if (_drawHistory.isNotEmpty) {
            _currentResult = _drawHistory.first;
          }
        }
        if (savedDiceCount != null) {
          _diceCount = savedDiceCount.toInt().clamp(1, 3);
          _diceValues = List<int>.filled(_diceCount, 1);
        }
      });
    } catch (_) {}
  }

  Future<void> _persistRandomState() async {
    try {
      await widget.manager.syscalls.kvSet(
        _randomKvNamespace,
        _randomKvKey,
        {
          'maxStudent': _maxStudent,
          'drawHistory': List<int>.from(_drawHistory),
          'diceCount': _diceCount,
          'lastResult': _currentResult,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        },
      );
    } catch (_) {}
  }

  void _drawPresenter() {
    if (_isSpinning) return;
    final pool = <int>[];
    for (var i = 1; i <= _maxStudent; i++) {
      if (!_drawHistory.contains(i)) pool.add(i);
    }
    if (pool.isEmpty) {
      _showToast('모든 번호를 다 뽑았습니다! 초기화를 눌러 다시 시작하세요.', _orange);
      return;
    }

    final finalPick = pool[_secureRandom.nextInt(pool.length)];
    setState(() => _isSpinning = true);

    var ticks = 0;
    _spinTimer?.cancel();
    _spinTimer = Timer.periodic(const Duration(milliseconds: 55), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      ticks++;
      if (ticks < 12) {
        setState(() {
          _currentResult = _secureRandom.nextInt(_maxStudent) + 1;
        });
      } else {
        timer.cancel();
        setState(() {
          _currentResult = finalPick;
          _isSpinning = false;
          _drawHistory.insert(0, finalPick);
        });
        _persistRandomState();
      }
    });
  }

  void _rollMultiDice() {
    if (_isSpinning) return;
    final finalDice =
        List<int>.generate(_diceCount, (_) => _secureRandom.nextInt(6) + 1);
    setState(() => _isSpinning = true);

    var ticks = 0;
    _spinTimer?.cancel();
    _spinTimer = Timer.periodic(const Duration(milliseconds: 55), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      ticks++;
      if (ticks < 11) {
        setState(() {
          _diceValues = List<int>.generate(
            _diceCount,
            (_) => _secureRandom.nextInt(6) + 1,
          );
        });
      } else {
        timer.cancel();
        setState(() {
          _diceValues = finalDice;
          _isSpinning = false;
        });
      }
    });
  }

  void _resetDrawHistory() {
    _spinTimer?.cancel();
    setState(() {
      _isSpinning = false;
      _currentResult = null;
      _drawHistory.clear();
    });
    _persistRandomState();
  }

  // ───────────────────────────────────────────────────────────────────────────
  // FilesDock Overlay Launchers
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> _launchOverlayTarget({
    required String url,
    required String title,
    required String moduleId,
    bool togglePptOverlay = false,
  }) async {
    if (togglePptOverlay) {
      final res = await widget.manager.syscalls
          .ipcCall('sys-ppt-overlay', 'toggleOverlay', {'type': 'ppt'});
      if (mounted && res is Map) {
        setState(() {
          _overlayActive = res['overlayActive'] == true;
        });
      }
    }
    await widget.manager.syscalls.openModule('second-layer', {
      'url': url,
      'title': title,
      'moduleId': moduleId,
    });
    if (!mounted) return;
    _showToast('$title 실행 요청 완료', _cyan);
  }

  void _showToast(String message, Color accent) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(
            color: accent.computeLuminance() > 0.4 ? Colors.black : Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: accent,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Main Build
  // ───────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final activeModuleId = _selectedTab == 1
        ? 'mod-randomdock'
        : _selectedTab == 2
            ? 'mod-filesdock'
            : 'mod-pendock';
    final activeTitle = _selectedTab == 1
        ? 'RandomDock'
        : _selectedTab == 2
            ? 'FilesDock 오버레이'
            : 'PenDock';
    final activeSubtitle = _selectedTab == 1
        ? '랜덤 발표자 뽑기 · 중복 방지 추첨 & 다중 주사위'
        : _selectedTab == 2
            ? 'PDF · TBP · PPT · HWP 오버레이 실행'
            : 'Bo-dock 전자칠판 판서 캔버스 · 베지어 펜 · 7종 도형 · .bstpen v2';

    return _wrapWithLocalizations(
      context,
      Container(
        color: _bgDark,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BodockModuleHeader(
              moduleId: activeModuleId,
              title: activeTitle,
              subtitle: activeSubtitle,
              trailing: _selectedTab == 0 ? [_buildPenTopControls()] : const [],
            ),
            if (!widget.lockedMode) ...[
              const SizedBox(height: 10),
              _buildTabSelector(),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: IndexedStack(
                index: _selectedTab,
                children: [
                  _buildBoardestPenAppTab(),
                  _buildRandomPickerTab(),
                  _buildOverlayLaunchersTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String get _displayRoomTag {
    if (_roomTag.trim().isNotEmpty) return _roomTag.trim();
    return '${widget.manager.grade}학년 ${widget.manager.classNo}반';
  }

  Future<void> _loadRoomTag() async {
    final settings = await BodockSpecialRoomService.loadSettings();
    if (!mounted) return;
    if (settings.roomName.trim().isNotEmpty) {
      setState(() => _roomTag = settings.roomName.trim());
    }
  }

  Future<void> _showQuickRoomTagDialog() async {
    final ctrl = TextEditingController(text: _displayRoomTag);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surfaceDark,
        title: const Text(
          '교실 / 특별실 태그 설정',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            labelText: '교실 또는 특별실 이름',
            hintText: '예: 제1과학실, 2학년 3반',
            labelStyle: TextStyle(color: Colors.white70),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('저장'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved == null) return;
    final current = await BodockSpecialRoomService.loadSettings();
    await BodockSpecialRoomService.saveSettings(
      type: current.type,
      roomName: saved,
      teacherAbbr: current.teacherAbbr,
    );
    if (!mounted) return;
    setState(() => _roomTag = saved);
  }

  Widget _buildPenTopControls() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: '교실 / 특별실 태그 변경',
          child: InkWell(
            onTap: _showQuickRoomTagDialog,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: _surfaceDark,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _cyan.withValues(alpha: 0.45)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.meeting_room_rounded,
                    size: 14,
                    color: _cyan,
                  ),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: Text(
                      _displayRoomTag,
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
        const SizedBox(width: 6),
        Tooltip(
          message: _splitViewEnabled ? '화면 분할 끄기' : '화면 분할 (보조 보드)',
          child: IconButton(
            onPressed: () =>
                setState(() => _splitViewEnabled = !_splitViewEnabled),
            icon: const Icon(Icons.vertical_split_rounded, size: 19),
            color: _splitViewEnabled ? _cyan : Colors.white70,
            style: IconButton.styleFrom(
              backgroundColor: _splitViewEnabled
                  ? _cobalt.withValues(alpha: 0.26)
                  : _surfaceDark,
              side: BorderSide(
                color: _splitViewEnabled
                    ? _cyan.withValues(alpha: 0.55)
                    : Colors.white.withValues(alpha: 0.14),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: _palmRejectionEnabled
              ? '팜 리젝션 ON (스타일러스 활성 시 손바닥 무시)'
              : '팜 리젝션 OFF',
          child: InkWell(
            onTap: () => setState(
              () => _palmRejectionEnabled = !_palmRejectionEnabled,
            ),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: _palmRejectionEnabled
                    ? _cobalt.withValues(alpha: 0.22)
                    : _surfaceDark,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _palmRejectionEnabled
                      ? _cyan.withValues(alpha: 0.6)
                      : Colors.white24,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.pan_tool_alt_rounded,
                    size: 15,
                    color: _palmRejectionEnabled ? _cyan : Colors.white54,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '팜방지',
                    style: TextStyle(
                      color: _palmRejectionEnabled ? _cyan : Colors.white60,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: '배경 색상 & 속지 템플릿',
          child: IconButton(
            onPressed: _showBackgroundModal,
            icon: const Icon(Icons.palette_rounded, size: 19),
            color: _cyan,
            style: IconButton.styleFrom(
              backgroundColor: _surfaceDark,
              side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: '페이지 필름스트립 토글',
          child: IconButton(
            onPressed: () => setState(() => _showFilmstrip = !_showFilmstrip),
            icon: const Icon(Icons.view_sidebar_rounded, size: 19),
            color: _showFilmstrip ? _cyan : Colors.white70,
            style: IconButton.styleFrom(
              backgroundColor:
                  _showFilmstrip ? _cobalt.withValues(alpha: 0.26) : _surfaceDark,
              side: BorderSide(
                color: _showFilmstrip
                    ? _cyan.withValues(alpha: 0.55)
                    : Colors.white.withValues(alpha: 0.14),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTabSelector() {
    const tabs = [
      (label: 'PenDock 판서 캔버스', icon: Icons.draw_rounded),
      (label: 'RandomDock 뽑기 & 주사위', icon: Icons.casino_rounded),
      (label: 'PDF · TBP · PPT 오버레이', icon: Icons.layers_rounded),
    ];

    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: List.generate(tabs.length, (idx) {
          final active = _selectedTab == idx;
          return Expanded(
            child: InkWell(
              onTap: () => setState(() => _selectedTab = idx),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                decoration: BoxDecoration(
                  color: active
                      ? _cobalt.withValues(alpha: 0.2)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: active
                        ? _cyan.withValues(alpha: 0.55)
                        : Colors.transparent,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      tabs[idx].icon,
                      size: 17,
                      color: active ? _cyan : Colors.white60,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        tabs[idx].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? _cyan : Colors.white70,
                          fontSize: 12.5,
                          fontWeight:
                              active ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // PenDock Full Canvas UI (Filmstrip + Floating Glass Dock + Popups + Zoom)
  // ───────────────────────────────────────────────────────────────────────────

  Widget _buildBoardestPenAppTab() {
    final page = _currentPage;
    final selectionBounds = _selectedBounds();
    final hasSelection =
        _selectedStrokeIds.isNotEmpty || _selectedTextIds.isNotEmpty;

    return Row(
      children: [
        if (_showFilmstrip) ...[
          _buildFilmstripSidebar(),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: _cobalt.withValues(alpha: 0.32)),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Stack(
                children: [
                  // Interactive Drawing Canvas
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: _handlePointerDown,
                      onPointerMove: _handlePointerMove,
                      onPointerUp: _handlePointerEnd,
                      onPointerCancel: _handlePointerEnd,
                      child: CustomPaint(
                        painter: _BoardestPenPainter(
                          bgColor: page.bgColor,
                          bgPattern: page.bgPattern,
                          strokes: page.strokes,
                          texts: page.texts,
                          activeStroke: _activeStroke,
                          laserPoints: _laserPoints,
                          laserOpacity: _laserOpacity,
                          laserColor: _laserIsCrimson ? _coral : _cyan,
                          lassoPoints: _lassoPoints,
                          selectedStrokeIds: _selectedStrokeIds,
                          selectedTextIds: _selectedTextIds,
                          selectionBounds: selectionBounds,
                          scale: _canvasScale,
                          offset: _canvasOffset,
                        ),
                      ),
                    ),
                  ),

                  // Top-left status badge
                  Positioned(
                    left: 14,
                    top: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _surfaceDark.withValues(alpha: 0.84),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _cobalt.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        _statusHintText(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),

                  // Top-right floating zoom pill (- / 100% / +)
                  Positioned(
                    right: 14,
                    top: 12,
                    child: _buildZoomPill(),
                  ),

                  // Selection quick actions bar
                  if (hasSelection)
                    Positioned(
                      top: 52,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _surfaceDark.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: _cyan.withValues(alpha: 0.6)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.open_with_rounded,
                                size: 15,
                                color: _cyan,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '선택됨 (${_selectedStrokeIds.length + _selectedTextIds.length}) · 드래그 이동',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 10),
                              InkWell(
                                onTap: _deleteSelectedItems,
                                child: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: _coral,
                                ),
                              ),
                              const SizedBox(width: 8),
                              InkWell(
                                onTap: () => setState(_clearSelection),
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Contextual Floating Tool Popup above bottom dock
                  if (_openPopup != _FloatingPopup.none)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 84,
                      child: Center(child: _buildContextualPopup()),
                    ),

                  // Floating Glass Bottom Dock
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 14,
                    child: Center(child: _buildFloatingGlassDock()),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_splitViewEnabled) ...[
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _surfaceDark,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _cyan.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.vertical_split_rounded,
                        size: 17,
                        color: _cyan,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '화면 분할 보드 · $_displayRoomTag',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '분할 닫기',
                        onPressed: () =>
                            setState(() => _splitViewEnabled = false),
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: Colors.white60,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 14, color: Colors.white12),
                  Expanded(
                    child: Center(
                      child: Text(
                        '현재 ${_currentPageIndex + 1} / ${_pages.length} 페이지\n보조 참고 자료 또는 판서 비교 영역',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12.5,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildZoomPill() {
    final pct = (_canvasScale * 100).round();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: _surfaceDark.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _cobalt.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(
              () => _canvasScale = (_canvasScale - 0.25).clamp(0.5, 4.0),
            ),
            borderRadius: BorderRadius.circular(14),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.remove_rounded, size: 16, color: Colors.white),
            ),
          ),
          InkWell(
            onTap: () => setState(() {
              _canvasScale = 1.0;
              _canvasOffset = Offset.zero;
            }),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                '$pct%',
                style: const TextStyle(
                  color: _cyan,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          InkWell(
            onTap: () => setState(
              () => _canvasScale = (_canvasScale + 0.25).clamp(0.5, 4.0),
            ),
            borderRadius: BorderRadius.circular(14),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.add_rounded, size: 16, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloatingGlassDock() {
    final page = _currentPage;
    final pageNum = '${_currentPageIndex + 1}'.padLeft(2, '0');
    final pageTotal = '${_pages.length}'.padLeft(2, '0');

    const tools = [
      (tool: _PenTool.pen, label: '펜', icon: Icons.edit_rounded, popup: _FloatingPopup.pen),
      (
        tool: _PenTool.fountain,
        label: '만년필',
        icon: Icons.draw_rounded,
        popup: _FloatingPopup.pen,
      ),
      (
        tool: _PenTool.highlighter,
        label: '형광펜',
        icon: Icons.border_color_rounded,
        popup: _FloatingPopup.pen,
      ),
      (
        tool: _PenTool.laser,
        label: '레이저',
        icon: Icons.flare_rounded,
        popup: _FloatingPopup.pen,
      ),
      (
        tool: _PenTool.shape,
        label: '도형',
        icon: Icons.category_rounded,
        popup: _FloatingPopup.shape,
      ),
      (
        tool: _PenTool.text,
        label: '텍스트',
        icon: Icons.text_fields_rounded,
        popup: _FloatingPopup.none,
      ),
      (
        tool: _PenTool.eraser,
        label: '지우개',
        icon: Icons.auto_fix_normal_rounded,
        popup: _FloatingPopup.eraser,
      ),
      (
        tool: _PenTool.select,
        label: '올가미',
        icon: Icons.gesture_rounded,
        popup: _FloatingPopup.none,
      ),
      (
        tool: _PenTool.pan,
        label: '이동/줌',
        icon: Icons.pan_tool_rounded,
        popup: _FloatingPopup.none,
      ),
    ];

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xFF111726).withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: _cobalt.withValues(alpha: 0.45)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // File Menu Button (.bstpen Save/Load/Export/CloudDock)
                PopupMenuButton<String>(
                  tooltip: '파일 · .bstpen · CloudDock',
                  color: _surfaceDark,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: _cobalt.withValues(alpha: 0.4)),
                  ),
                  onSelected: (action) {
                    switch (action) {
                      case 'save':
                        _savePages();
                      case 'load':
                        _loadSavedPages(silent: false);
                      case 'export':
                        _showBstPenExportImportDialog();
                      case 'cloud':
                        _syncToCloudDock(_buildBstPenV2Payload());
                      case 'bg':
                        _showBackgroundModal();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'save',
                      child: Row(
                        children: [
                          Icon(Icons.save_rounded, size: 18, color: _green),
                          SizedBox(width: 8),
                          Text('판서 저장 (.bstpen v2)'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'load',
                      child: Row(
                        children: [
                          Icon(Icons.folder_open_rounded,
                              size: 18, color: _cyan),
                          SizedBox(width: 8),
                          Text('저장된 판서 불러오기'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'export',
                      child: Row(
                        children: [
                          Icon(Icons.code_rounded, size: 18, color: _purple),
                          SizedBox(width: 8),
                          Text('.bstpen JSON 내보내기/가져오기'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'cloud',
                      child: Row(
                        children: [
                          Icon(Icons.cloud_sync_rounded,
                              size: 18, color: _cobalt),
                          SizedBox(width: 8),
                          Text('CloudDock (bst-pen) 동기화'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'bg',
                      child: Row(
                        children: [
                          Icon(Icons.palette_rounded, size: 18, color: _yellow),
                          SizedBox(width: 8),
                          Text('배경 색상 & 속지 템플릿'),
                        ],
                      ),
                    ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _cobalt.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Icon(
                      _isSavingPages || _isSyncingCloud
                          ? Icons.sync_rounded
                          : Icons.folder_rounded,
                      size: 19,
                      color: _cyan,
                    ),
                  ),
                ),
                const SizedBox(width: 6),

                // Page Controls < 01 / 01 > +
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  decoration: BoxDecoration(
                    color: _bgDark.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(18),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _dockMiniBtn(
                        icon: Icons.chevron_left_rounded,
                        tooltip: '이전 페이지',
                        onTap: _currentPageIndex > 0
                            ? () => _goToPage(_currentPageIndex - 1)
                            : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          '$pageNum / $pageTotal',
                          style: const TextStyle(
                            color: _cyan,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      _dockMiniBtn(
                        icon: Icons.chevron_right_rounded,
                        tooltip: '다음 페이지',
                        onTap: _currentPageIndex < _pages.length - 1
                            ? () => _goToPage(_currentPageIndex + 1)
                            : null,
                      ),
                      _dockMiniBtn(
                        icon: Icons.add_rounded,
                        tooltip: '새 페이지 추가',
                        color: _green,
                        onTap: _addPage,
                      ),
                    ],
                  ),
                ),

                _dockDivider(),

                // 9 Tool Buttons
                ...tools.map((t) {
                  final active = _activeTool == t.tool;
                  return Tooltip(
                    message: t.label,
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          if (_activeTool == t.tool &&
                              t.popup != _FloatingPopup.none) {
                            _openPopup = _openPopup == t.popup
                                ? _FloatingPopup.none
                                : t.popup;
                          } else {
                            _activeTool = t.tool;
                            _openPopup = t.popup;
                          }
                        });
                      },
                      borderRadius: BorderRadius.circular(18),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? _cobalt.withValues(alpha: 0.34)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: active
                                ? _cyan.withValues(alpha: 0.85)
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              t.icon,
                              size: 18,
                              color: active ? _cyan : Colors.white70,
                            ),
                            if (active &&
                                (t.tool == _PenTool.pen ||
                                    t.tool == _PenTool.fountain ||
                                    t.tool == _PenTool.highlighter)) ...[
                              const SizedBox(width: 4),
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: _penColor,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white54,
                                    width: 1,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                }),

                _dockDivider(),

                // Undo / Redo (60 snapshots/page)
                _dockMiniBtn(
                  icon: Icons.undo_rounded,
                  tooltip: '실행취소 (${page.undoHistory.length}/$_maxUndoSnapshots)',
                  onTap: page.undoHistory.isEmpty ? null : _undo,
                ),
                _dockMiniBtn(
                  icon: Icons.redo_rounded,
                  tooltip: '다시실행',
                  onTap: page.redoStack.isEmpty ? null : _redo,
                ),

                _dockDivider(),

                // Filmstrip Toggle
                _dockMiniBtn(
                  icon: Icons.view_sidebar_rounded,
                  tooltip: '페이지 필름스트립',
                  color: _showFilmstrip ? _cyan : Colors.white70,
                  onTap: () =>
                      setState(() => _showFilmstrip = !_showFilmstrip),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dockDivider() {
    return Container(
      width: 1,
      height: 22,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: Colors.white.withValues(alpha: 0.14),
    );
  }

  Widget _dockMiniBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
    Color color = Colors.white,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
            icon,
            size: 18,
            color: onTap == null ? Colors.white24 : color,
          ),
        ),
      ),
    );
  }

  Widget _buildContextualPopup() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF111726).withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _cyan.withValues(alpha: 0.45)),
          ),
          child: switch (_openPopup) {
            _FloatingPopup.pen => _buildPenPopupContent(),
            _FloatingPopup.shape => _buildShapePopupContent(),
            _FloatingPopup.eraser => _buildEraserPopupContent(),
            _FloatingPopup.none => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }

  Widget _buildPenPopupContent() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_activeTool == _PenTool.laser)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '레이저 색상:',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 10),
              ChoiceChip(
                selected: _laserIsCrimson,
                onSelected: (_) => setState(() => _laserIsCrimson = true),
                selectedColor: _coral.withValues(alpha: 0.35),
                label: const Text('크림슨', style: TextStyle(color: Colors.white)),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                selected: !_laserIsCrimson,
                onSelected: (_) => setState(() => _laserIsCrimson = false),
                selectedColor: _cyan.withValues(alpha: 0.35),
                label: const Text('시안', style: TextStyle(color: Colors.white)),
              ),
            ],
          )
        else ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: _penPalette.map((entry) {
              final selected = _penColor == entry.color;
              return Tooltip(
                message: entry.label,
                child: GestureDetector(
                  onTap: () => setState(() => _penColor = entry.color),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: entry.color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? _cyan : Colors.white38,
                        width: selected ? 3.0 : 1.2,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.line_weight_rounded,
                size: 16,
                color: Colors.white70,
              ),
              const SizedBox(width: 6),
              const Text(
                '굵기',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              SizedBox(
                width: 200,
                child: Slider(
                  value: _strokeWidth,
                  min: 1.0,
                  max: 20.0,
                  activeColor: _cyan,
                  inactiveColor: Colors.white24,
                  onChanged: (v) => setState(() => _strokeWidth = v),
                ),
              ),
              Text(
                '${_strokeWidth.toStringAsFixed(0)}px',
                style: const TextStyle(
                  color: _cyan,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildShapePopupContent() {
    const shapes = [
      (shape: _PenShape.line, label: '직선', icon: Icons.show_chart_rounded),
      (shape: _PenShape.arrow, label: '화살표', icon: Icons.north_east_rounded),
      (
        shape: _PenShape.triangle,
        label: '삼각형',
        icon: Icons.change_history_rounded,
      ),
      (
        shape: _PenShape.rectangle,
        label: '사각형',
        icon: Icons.crop_square_rounded,
      ),
      (
        shape: _PenShape.circle,
        label: '원/타원',
        icon: Icons.radio_button_unchecked_rounded,
      ),
      (shape: _PenShape.cube, label: '정육면체', icon: Icons.view_in_ar_rounded),
      (
        shape: _PenShape.cylinder,
        label: '원기둥',
        icon: Icons.panorama_vertical_rounded,
      ),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: shapes.map((sh) {
        final selected = _activeShape == sh.shape;
        return ChoiceChip(
          selected: selected,
          onSelected: (_) => setState(() => _activeShape = sh.shape),
          backgroundColor: _bgDark,
          selectedColor: _cobalt.withValues(alpha: 0.35),
          side: BorderSide(color: selected ? _cyan : Colors.white24),
          avatar: Icon(
            sh.icon,
            size: 15,
            color: selected ? _cyan : Colors.white70,
          ),
          label: Text(
            sh.label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildEraserPopupContent() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            ChoiceChip(
              selected: _eraserMode == _EraserMode.partial,
              onSelected: (_) =>
                  setState(() => _eraserMode = _EraserMode.partial),
              backgroundColor: _bgDark,
              selectedColor: _cobalt.withValues(alpha: 0.35),
              side: BorderSide(
                color: _eraserMode == _EraserMode.partial
                    ? _cyan
                    : Colors.white24,
              ),
              label: const Text(
                '부분 지우개',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            ChoiceChip(
              selected: _eraserMode == _EraserMode.whole,
              onSelected: (_) =>
                  setState(() => _eraserMode = _EraserMode.whole),
              backgroundColor: _bgDark,
              selectedColor: _cobalt.withValues(alpha: 0.35),
              side: BorderSide(
                color: _eraserMode == _EraserMode.whole
                    ? _cyan
                    : Colors.white24,
              ),
              label: const Text(
                '획 단위 지우개',
                style: TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () {
                _clearCurrentPage();
                setState(() => _openPopup = _FloatingPopup.none);
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: _coral,
                side: BorderSide(color: _coral.withValues(alpha: 0.6)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              icon: const Icon(Icons.delete_sweep_rounded, size: 16),
              label: const Text('페이지 전체 지우기', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '크기',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            SizedBox(
              width: 210,
              child: Slider(
                value: _eraserSize,
                min: 5.0,
                max: 100.0,
                activeColor: _orange,
                inactiveColor: Colors.white24,
                onChanged: (v) => setState(() => _eraserSize = v),
              ),
            ),
            Text(
              '${_eraserSize.round()}px',
              style: const TextStyle(
                color: _orange,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFilmstripSidebar() {
    return Container(
      width: 158,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _cobalt.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.collections_rounded, size: 16, color: _cyan),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '페이지 (${_pages.length})',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              InkWell(
                onTap: _addPage,
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.all(3),
                  child: Icon(Icons.add_circle_rounded, size: 18, color: _green),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.separated(
              itemCount: _pages.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, idx) {
                final p = _pages[idx];
                final active = idx == _currentPageIndex;
                return InkWell(
                  onTap: () => _goToPage(idx),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: active
                            ? _cobalt
                            : Colors.white.withValues(alpha: 0.14),
                        width: active ? 2.4 : 1.0,
                      ),
                    ),
                    child: Column(
                      children: [
                        ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(10),
                          ),
                          child: SizedBox(
                            height: 78,
                            width: double.infinity,
                            child: CustomPaint(
                              painter: _BoardestPenPainter(
                                bgColor: p.bgColor,
                                bgPattern: p.bgPattern,
                                strokes: p.strokes,
                                texts: p.texts,
                                activeStroke: null,
                                laserPoints: const [],
                                laserOpacity: 0,
                                laserColor: _coral,
                                lassoPoints: const [],
                                selectedStrokeIds: const {},
                                selectedTextIds: const {},
                                selectionBounds: null,
                                scale: 0.18,
                                offset: Offset.zero,
                              ),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: active
                                ? _cobalt.withValues(alpha: 0.25)
                                : _bgDark,
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(10),
                            ),
                          ),
                          child: Row(
                            children: [
                              Text(
                                '${idx + 1}'.padLeft(2, '0'),
                                style: TextStyle(
                                  color: active ? _cyan : Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const Spacer(),
                              InkWell(
                                onTap: () => _duplicatePage(idx),
                                child: const Padding(
                                  padding: EdgeInsets.all(2),
                                  child: Icon(
                                    Icons.content_copy_rounded,
                                    size: 13,
                                    color: Colors.white60,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              InkWell(
                                onTap: () => _deletePage(idx),
                                child: const Padding(
                                  padding: EdgeInsets.all(2),
                                  child: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 14,
                                    color: _coral,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _statusHintText() {
    final count = _currentPage.strokes.length;
    final pageLabel =
        '${'${_currentPageIndex + 1}'.padLeft(2, '0')}/${'${_pages.length}'.padLeft(2, '0')}';
    return switch (_activeTool) {
      _PenTool.pen => '$pageLabel · 펜 (베지어) · 획 $count개',
      _PenTool.fountain => '$pageLabel · 만년필 (속도 필압) · 획 $count개',
      _PenTool.highlighter => '$pageLabel · 형광펜 · 획 $count개',
      _PenTool.laser => '$pageLabel · 레이저 포인터 (1.2초 자동 소멸)',
      _PenTool.shape => '$pageLabel · 도형 (${_activeShape.name})',
      _PenTool.text => '$pageLabel · 텍스트 · 캔버스를 탭해 추가/편집',
      _PenTool.eraser =>
        '$pageLabel · ${_eraserMode == _EraserMode.partial ? '부분' : '획'} 지우개 (${_eraserSize.round()}px)',
      _PenTool.select => '$pageLabel · 올가미 선택 · 영역을 그려 이동',
      _PenTool.pan =>
        '$pageLabel · 이동/줌 (${(_canvasScale * 100).round()}%)',
    };
  }

  // ───────────────────────────────────────────────────────────────────────────
  // RandomDock Tab (발표자 뽑기 + 다중 주사위 1/2/3개 + Shared KV)
  // ───────────────────────────────────────────────────────────────────────────

  Widget _buildRandomPickerTab() {
    const maxOptions = [20, 25, 30, 35, 40];
    const diceCountOptions = [1, 2, 3];
    final diceSum = _diceValues.fold<int>(0, (a, b) => a + b);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Mode Switcher: 발표자 뽑기 vs 다중 주사위
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _randomModeTabButton(
                    index: 0,
                    label: '발표자 뽑기',
                    icon: Icons.auto_awesome_rounded,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _randomModeTabButton(
                    index: 1,
                    label: '다중 주사위 굴리기',
                    icon: Icons.casino_rounded,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          if (_randomSubMode == 0) ...[
            // 발표자 뽑기 Card
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: _cardDark,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _cyan.withValues(alpha: 0.3)),
              ),
              child: Column(
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: maxOptions.map((numVal) {
                      final selected = _maxStudent == numVal;
                      return ChoiceChip(
                        selected: selected,
                        onSelected: (_) {
                          setState(() => _maxStudent = numVal);
                          _persistRandomState();
                        },
                        backgroundColor: _surfaceDark,
                        selectedColor: _cobalt.withValues(alpha: 0.34),
                        side: BorderSide(
                          color: selected
                              ? _cyan
                              : Colors.white.withValues(alpha: 0.14),
                        ),
                        label: Text(
                          '1 ~ $numVal번',
                          style: TextStyle(
                            color: selected ? Colors.white : Colors.white70,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 192,
                    height: 192,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _bgDark,
                      border: Border.all(
                        color: _isSpinning ? _orange : _cyan,
                        width: 4,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (_isSpinning ? _orange : _cyan)
                              .withValues(alpha: 0.28),
                          blurRadius: 28,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '발표자 번호 (중복 방지)',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.62),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _currentResult == null ? '?' : '$_currentResult',
                            style: TextStyle(
                              color: _isSpinning ? _orange : _cyan,
                              fontSize: 64,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _isSpinning ? null : _drawPresenter,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _cyan,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 26,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.auto_awesome_rounded),
                        label: const Text(
                          '발표자 뽑기',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _resetDrawHistory,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white70,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.2),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.restart_alt_rounded),
                        label: const Text('초기화'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _surfaceDark,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '뽑힌 번호 기록 (${_drawHistory.length}/$_maxStudent)',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '홈 위젯과 실시간 공유됨',
                        style: TextStyle(
                          color: _cyan.withValues(alpha: 0.78),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_drawHistory.isEmpty)
                    Text(
                      '아직 뽑힌 번호가 없습니다. 발표자 뽑기 버튼을 눌러보세요.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12.5,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _drawHistory.map((n) {
                        return Chip(
                          backgroundColor: _cyan.withValues(alpha: 0.16),
                          side: BorderSide(color: _cyan.withValues(alpha: 0.45)),
                          label: Text(
                            '$n번',
                            style: const TextStyle(
                              color: _cyan,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                ],
              ),
            ),
          ] else ...[
            // 다중 주사위 굴리기 Card (1개 / 2개 / 3개)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: _cardDark,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _purple.withValues(alpha: 0.38)),
              ),
              child: Column(
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: diceCountOptions.map((cnt) {
                      final selected = _diceCount == cnt;
                      return ChoiceChip(
                        selected: selected,
                        onSelected: (_) {
                          setState(() {
                            _diceCount = cnt;
                            _diceValues = List<int>.filled(cnt, 1);
                          });
                          _persistRandomState();
                        },
                        backgroundColor: _surfaceDark,
                        selectedColor: _purple.withValues(alpha: 0.36),
                        side: BorderSide(
                          color: selected ? _purple : Colors.white24,
                        ),
                        label: Text(
                          '주사위 $cnt개',
                          style: TextStyle(
                            color: selected ? Colors.white : Colors.white70,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 28),
                  Wrap(
                    spacing: 18,
                    runSpacing: 18,
                    alignment: WrapAlignment.center,
                    children: _diceValues
                        .map((val) => _buildDiceTile(val))
                        .toList(),
                  ),
                  if (_diceCount > 1) ...[
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _cobalt.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(14),
                        border:
                            Border.all(color: _cyan.withValues(alpha: 0.45)),
                      ),
                      child: Text(
                        '주사위 합계: $diceSum',
                        style: const TextStyle(
                          color: _cyan,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  ElevatedButton.icon(
                    onPressed: _isSpinning ? null : _rollMultiDice,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _purple,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 28,
                        vertical: 14,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.casino_rounded),
                    label: Text(
                      '주사위 $_diceCount개 굴리기',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _randomModeTabButton({
    required int index,
    required String label,
    required IconData icon,
  }) {
    final active = _randomSubMode == index;
    return InkWell(
      onTap: () => setState(() => _randomSubMode = index),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: active ? _cobalt.withValues(alpha: 0.24) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? _cyan.withValues(alpha: 0.6) : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: active ? _cyan : Colors.white60),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: active ? _cyan : Colors.white70,
                fontSize: 13,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiceTile(int value) {
    final activeColor = _isSpinning ? _orange : _cyan;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: 104,
      height: 104,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _bgDark,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: activeColor, width: 2.5),
        boxShadow: [
          BoxShadow(
            color: activeColor.withValues(alpha: 0.26),
            blurRadius: 18,
          ),
        ],
      ),
      child: CustomPaint(
        painter: _DiceFacePainter(value: value, pipColor: activeColor),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // FilesDock Overlay Launchers Tab
  // ───────────────────────────────────────────────────────────────────────────

  Widget _buildOverlayLaunchersTab() {
    final cards = [
      (
        title: 'PDF · 판서 뷰어',
        desc: '교안 PDF를 열고 즉시 판서 레이어를 덧씌웁니다.',
        url: 'https://bdo.web.app/pdf-pen/',
        moduleId: 'pdf-pen',
        icon: Icons.picture_as_pdf_rounded,
        color: _cyan,
        toggleOverlay: false,
      ),
      (
        title: 'TBP 스마트 교과서',
        desc: 'TextBook Pro 디지털 교과서와 단원별 판서 보관함을 실행합니다.',
        url: 'https://bdo.web.app/textbookpro/',
        moduleId: 'sys-tbp',
        icon: Icons.menu_book_rounded,
        color: _orange,
        toggleOverlay: false,
      ),
      (
        title: 'PPT · HWP 투명 판서 오버레이',
        desc: _overlayActive
            ? '현재 오버레이 활성 상태 — 눌러서 전환합니다.'
            : 'PowerPoint · 한글 슬라이드 위에 실시간 투명 판서를 띄웁니다.',
        url: 'https://bdo.web.app/overlay/',
        moduleId: 'sys-ppt-overlay',
        icon: Icons.layers_rounded,
        color: _purple,
        toggleOverlay: true,
      ),
    ];

    return ListView.separated(
      itemCount: cards.length,
      separatorBuilder: (_, _) => const SizedBox(height: 14),
      itemBuilder: (context, index) {
        final item = cards[index];
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: _cardDark,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: item.color.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: item.color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(item.icon, color: item.color, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.desc,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: () => _launchOverlayTarget(
                  url: item.url,
                  title: item.title,
                  moduleId: item.moduleId,
                  togglePptOverlay: item.toggleOverlay,
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: item.color,
                  foregroundColor:
                      item.color == _purple ? Colors.white : Colors.black,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.launch_rounded, size: 18),
                label: const Text(
                  '실행',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Dedicated NoiseDock (`BodockNoiseView`) Native Popup View
// ─────────────────────────────────────────────────────────────────────────────

class BodockNoiseView extends StatefulWidget {
  const BodockNoiseView({super.key, required this.manager});

  final BodockModuleManager manager;

  @override
  State<BodockNoiseView> createState() => _BodockNoiseViewState();
}

class _BodockNoiseViewState extends State<BodockNoiseView> {
  static const Color _bgDark = BodockColors.background;
  static const Color _surfaceDark = BodockColors.surface;
  static const Color _cardDark = BodockColors.card;
  static const Color _cobalt = BodockColors.primary;
  static const Color _cyan = BodockColors.cyan;
  static const Color _safeGreen = Color(0xFF10B981);
  static const Color _alertCrimson = Color(0xFFEF4444);

  static const String _noiseKvNamespace = 'mod-noisedock';
  static const String _noiseKvKey = 'settings_v1';

  static const List<({String label, double db, IconData icon})> _presets = [
    (label: '자습 시간 (50 dB)', db: 50.0, icon: Icons.menu_book_rounded),
    (label: '발표 시간 (60 dB)', db: 60.0, icon: Icons.record_voice_over_rounded),
    (label: '모둠 활동 (78 dB)', db: 78.0, icon: Icons.groups_rounded),
  ];

  final Random _rng = Random();
  Timer? _meterTimer;

  double _thresholdDb = 60.0;
  double _currentDb = 44.0;
  double _manualTestDb = 52.0;
  bool _manualMode = false;
  bool _isPaused = false;
  final List<double> _bars = List<double>.filled(24, 38.0);

  bool get _isOverThreshold => _currentDb > _thresholdDb;

  @override
  void initState() {
    super.initState();
    _loadNoiseSettings();
    _startMeterLoop();
  }

  @override
  void dispose() {
    _meterTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadNoiseSettings() async {
    try {
      final raw = await widget.manager.syscalls
          .kvGet(_noiseKvNamespace, _noiseKvKey);
      if (!mounted || raw is! Map) return;
      final savedThreshold = (raw['thresholdDb'] as num?)?.toDouble();
      if (savedThreshold != null) {
        setState(() => _thresholdDb = savedThreshold.clamp(40.0, 90.0));
      }
    } catch (_) {}
  }

  Future<void> _saveNoiseSettings() async {
    try {
      await widget.manager.syscalls.kvSet(_noiseKvNamespace, _noiseKvKey, {
        'thresholdDb': _thresholdDb,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {}
  }

  void _startMeterLoop() {
    _meterTimer?.cancel();
    _meterTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || _isPaused) return;
      final nextDb = _manualMode
          ? (_manualTestDb + (_rng.nextDouble() - 0.5) * 3.0).clamp(30.0, 100.0)
          : _simulateAmbientDb();
      setState(() {
        _currentDb = nextDb;
        for (var i = 0; i < _bars.length; i++) {
          final wave = sin((DateTime.now().millisecondsSinceEpoch / 240.0) +
                  i * 0.45) *
              6.0;
          final jitter = (_rng.nextDouble() - 0.5) * 8.0;
          _bars[i] = (nextDb + wave + jitter).clamp(25.0, 100.0);
        }
      });
    });
  }

  double _simulateAmbientDb() {
    final drift = (_rng.nextDouble() - 0.48) * 6.5;
    final spike = _rng.nextDouble() > 0.92 ? 12.0 : 0.0;
    return (_currentDb * 0.72 + (48.0 + drift + spike) * 0.28)
        .clamp(32.0, 96.0);
  }

  @override
  Widget build(BuildContext context) {
    final accent = _isOverThreshold ? _alertCrimson : _safeGreen;

    return _wrapWithLocalizations(
      context,
      Container(
        color: _bgDark,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BodockModuleHeader(
              moduleId: 'mod-noisedock',
              title: 'NoiseDock',
              subtitle: '교실 실시간 소음 측정 · 3종 수업 모드 · 초과 경고',
              trailing: [
                FilledButton.tonalIcon(
                  onPressed: () => setState(() => _isPaused = !_isPaused),
                  style: FilledButton.styleFrom(
                    backgroundColor: _isPaused
                        ? _cobalt.withValues(alpha: 0.28)
                        : _surfaceDark,
                    foregroundColor: _isPaused ? _cyan : Colors.white,
                  ),
                  icon: Icon(
                    _isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    size: 18,
                  ),
                  label: Text(
                    _isPaused ? '측정 재개' : '일시정지',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 3 Preset Mode Chips
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: _presets.map((preset) {
                        final selected = (_thresholdDb - preset.db).abs() < 0.5;
                        return ChoiceChip(
                          selected: selected,
                          onSelected: (_) {
                            setState(() => _thresholdDb = preset.db);
                            _saveNoiseSettings();
                          },
                          backgroundColor: _surfaceDark,
                          selectedColor: _cobalt.withValues(alpha: 0.32),
                          side: BorderSide(
                            color: selected ? _cyan : Colors.white24,
                          ),
                          avatar: Icon(
                            preset.icon,
                            size: 16,
                            color: selected ? _cyan : Colors.white70,
                          ),
                          label: Text(
                            preset.label,
                            style: TextStyle(
                              color: selected ? Colors.white : Colors.white70,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),

                    // Main Gauge + Alert Status Pill + 24-Bar Visualizer
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: _cardDark,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.45),
                          width: 1.5,
                        ),
                      ),
                      child: Column(
                        children: [
                          // Alert Status Pill
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.7),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _isOverThreshold
                                      ? Icons.warning_amber_rounded
                                      : Icons.check_circle_rounded,
                                  size: 17,
                                  color: accent,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  _isOverThreshold
                                      ? '경고: 소음 초과!'
                                      : '정상 수치',
                                  style: TextStyle(
                                    color: accent,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),

                          // 140x140 Glowing Circular dB Gauge
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            width: 140,
                            height: 140,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _bgDark,
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.34),
                                  blurRadius: 28,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                            child: CustomPaint(
                              painter: _NoiseGaugePainter(
                                currentDb: _currentDb,
                                thresholdDb: _thresholdDb,
                                accentColor: accent,
                              ),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _currentDb.toStringAsFixed(0),
                                      style: TextStyle(
                                        color: accent,
                                        fontSize: 40,
                                        fontWeight: FontWeight.w900,
                                        height: 1.0,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'dB',
                                      style: TextStyle(
                                        color: Colors.white
                                            .withValues(alpha: 0.68),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '기준 ${_thresholdDb.round()} dB',
                                      style: TextStyle(
                                        color: Colors.white
                                            .withValues(alpha: 0.48),
                                        fontSize: 10.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 22),

                          // 24-Bar Real-Time Animated Visualizer
                          SizedBox(
                            height: 68,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: List.generate(_bars.length, (i) {
                                final barDb = _bars[i];
                                final norm =
                                    ((barDb - 25.0) / 75.0).clamp(0.08, 1.0);
                                final barColor = barDb > _thresholdDb
                                    ? _alertCrimson
                                    : _safeGreen;
                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 1.8,
                                    ),
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 100),
                                      height: 64 * norm,
                                      decoration: BoxDecoration(
                                        color: barColor,
                                        borderRadius: BorderRadius.circular(4),
                                        boxShadow: [
                                          BoxShadow(
                                            color:
                                                barColor.withValues(alpha: 0.35),
                                            blurRadius: 6,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Threshold & Simulation Test Controls
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: _surfaceDark,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.tune_rounded,
                                size: 17,
                                color: _cyan,
                              ),
                              const SizedBox(width: 7),
                              const Text(
                                '허용 소음 임계치',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${_thresholdDb.round()} dB',
                                style: const TextStyle(
                                  color: _cyan,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: _thresholdDb,
                            min: 40.0,
                            max: 90.0,
                            divisions: 50,
                            activeColor: _cyan,
                            inactiveColor: Colors.white24,
                            onChanged: (v) => setState(() => _thresholdDb = v),
                            onChangeEnd: (_) => _saveNoiseSettings(),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Icon(
                                Icons.science_rounded,
                                size: 17,
                                color: _cobalt,
                              ),
                              const SizedBox(width: 7),
                              const Text(
                                '시뮬레이션 / 수동 레벨 테스트',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const Spacer(),
                              Switch(
                                value: _manualMode,
                                activeThumbColor: _cyan,
                                onChanged: (v) => setState(() {
                                  _manualMode = v;
                                  if (v) _currentDb = _manualTestDb;
                                }),
                              ),
                            ],
                          ),
                          if (_manualMode)
                            Row(
                              children: [
                                Text(
                                  '테스트 ${_manualTestDb.round()} dB',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                                Expanded(
                                  child: Slider(
                                    value: _manualTestDb,
                                    min: 30.0,
                                    max: 100.0,
                                    activeColor: _manualTestDb > _thresholdDb
                                        ? _alertCrimson
                                        : _safeGreen,
                                    inactiveColor: Colors.white24,
                                    onChanged: (v) => setState(() {
                                      _manualTestDb = v;
                                      _currentDb = v;
                                    }),
                                  ),
                                ),
                              ],
                            )
                          else
                            Text(
                              '마이크 권한 없이도 모든 OS에서 안전하게 동작하는 실시간 시뮬레이션 모드입니다.',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 11.5,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom Painters: PenDock Canvas, Dice Face, Noise Gauge
// ─────────────────────────────────────────────────────────────────────────────

class _BoardestPenPainter extends CustomPainter {
  const _BoardestPenPainter({
    required this.bgColor,
    required this.bgPattern,
    required this.strokes,
    required this.texts,
    required this.activeStroke,
    required this.laserPoints,
    required this.laserOpacity,
    required this.laserColor,
    required this.lassoPoints,
    required this.selectedStrokeIds,
    required this.selectedTextIds,
    required this.selectionBounds,
    required this.scale,
    required this.offset,
  });

  final Color bgColor;
  final _BgPattern bgPattern;
  final List<_BoardStroke> strokes;
  final List<_TextAnnotation> texts;
  final _BoardStroke? activeStroke;
  final List<Offset> laserPoints;
  final double laserOpacity;
  final Color laserColor;
  final List<Offset> lassoPoints;
  final Set<String> selectedStrokeIds;
  final Set<String> selectedTextIds;
  final Rect? selectionBounds;
  final double scale;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    _paintBackground(canvas, size);

    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);

    for (final stroke in strokes) {
      final isSelected = selectedStrokeIds.contains(stroke.id);
      _drawStroke(canvas, stroke, isSelected: isSelected);
    }
    if (activeStroke != null) {
      _drawStroke(canvas, activeStroke!, isSelected: false);
    }

    for (final annotation in texts) {
      _drawTextAnnotation(
        canvas,
        annotation,
        isSelected: selectedTextIds.contains(annotation.id),
      );
    }

    if (selectionBounds != null) {
      final boxPaint = Paint()
        ..color = BodockColors.cyan.withValues(alpha: 0.75)
        ..strokeWidth = 1.6 / scale
        ..style = PaintingStyle.stroke;
      canvas.drawRect(selectionBounds!.inflate(10), boxPaint);
    }

    if (lassoPoints.length >= 2) {
      final lassoPath = Path()
        ..moveTo(lassoPoints.first.dx, lassoPoints.first.dy);
      for (var i = 1; i < lassoPoints.length; i++) {
        lassoPath.lineTo(lassoPoints[i].dx, lassoPoints[i].dy);
      }
      final fillPaint = Paint()
        ..color = BodockColors.cyan.withValues(alpha: 0.12)
        ..style = PaintingStyle.fill;
      final borderPaint = Paint()
        ..color = BodockColors.cyan
        ..strokeWidth = 2.0 / scale
        ..style = PaintingStyle.stroke;
      canvas.drawPath(lassoPath, fillPaint);
      canvas.drawPath(lassoPath, borderPaint);
    }

    if (laserPoints.isNotEmpty && laserOpacity > 0.01) {
      _drawLaserTrail(canvas);
    }

    canvas.restore();
  }

  void _paintBackground(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bgColor);
    if (bgPattern == _BgPattern.none) return;

    final isLight = bgColor.computeLuminance() > 0.5;
    final lineColor = isLight
        ? Colors.black.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.1);
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.0;

    switch (bgPattern) {
      case _BgPattern.none:
        return;

      case _BgPattern.grid:
        const step = 40.0;
        for (double x = step; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
        }
        for (double y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
        }
        return;

      case _BgPattern.line:
        const step = 30.0;
        for (double y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
        }
        return;

      case _BgPattern.dot:
        const step = 40.0;
        final dotPaint = Paint()
          ..color = isLight
              ? Colors.black.withValues(alpha: 0.2)
              : Colors.white.withValues(alpha: 0.2)
          ..style = PaintingStyle.fill;
        for (double x = step; x < size.width; x += step) {
          for (double y = step; y < size.height; y += step) {
            canvas.drawCircle(Offset(x, y), 1.6, dotPaint);
          }
        }
        return;

      case _BgPattern.english:
        // 4-line English notebook with red baseline (3rd line)
        const lineGap = 14.0;
        const groupStep = 84.0;
        final redBaselinePaint = Paint()
          ..color = const Color(0xFFEF4444).withValues(alpha: 0.65)
          ..strokeWidth = 1.4;
        for (double top = 28.0; top + lineGap * 3 < size.height; top += groupStep) {
          canvas.drawLine(
            Offset(0, top),
            Offset(size.width, top),
            linePaint,
          );
          canvas.drawLine(
            Offset(0, top + lineGap),
            Offset(size.width, top + lineGap),
            linePaint,
          );
          canvas.drawLine(
            Offset(0, top + lineGap * 2),
            Offset(size.width, top + lineGap * 2),
            redBaselinePaint,
          );
          canvas.drawLine(
            Offset(0, top + lineGap * 3),
            Offset(size.width, top + lineGap * 3),
            linePaint,
          );
        }
        return;

      case _BgPattern.staff:
        // 5-line musical staff
        const lineGap = 11.0;
        const groupStep = 94.0;
        for (double top = 30.0; top + lineGap * 4 < size.height; top += groupStep) {
          for (var i = 0; i < 5; i++) {
            final y = top + i * lineGap;
            canvas.drawLine(Offset(20, y), Offset(size.width - 20, y), linePaint);
          }
        }
        return;
    }
  }

  void _drawStroke(
    Canvas canvas,
    _BoardStroke stroke, {
    required bool isSelected,
  }) {
    if (stroke.points.isEmpty) return;

    // Cyan glow halo for selected strokes
    if (isSelected) {
      final glowPaint = Paint()
        ..color = BodockColors.cyan.withValues(alpha: 0.75)
        ..strokeWidth = stroke.strokeWidth + 8.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      _drawStrokeGeometry(canvas, stroke, glowPaint);
    }

    final paint = Paint()
      ..color = stroke.isHighlighter
          ? stroke.color.withValues(alpha: 0.38)
          : stroke.color
      ..strokeWidth = stroke.strokeWidth
      ..strokeCap =
          stroke.isHighlighter ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (stroke.isFountain &&
        stroke.widths.length == stroke.points.length &&
        stroke.points.length >= 2) {
      _drawFountainBezier(canvas, stroke, paint);
      return;
    }

    _drawStrokeGeometry(canvas, stroke, paint);
  }

  void _drawStrokeGeometry(Canvas canvas, _BoardStroke stroke, Paint paint) {
    final pts = stroke.points;
    if (stroke.shape != null && pts.length >= 2) {
      _drawShape(canvas, stroke.shape!, pts.first, pts.last, paint);
      return;
    }

    if (pts.length == 1) {
      canvas.drawCircle(
        pts.first,
        paint.strokeWidth / 2,
        paint..style = PaintingStyle.fill,
      );
      return;
    }

    // Smooth Midpoint Quadratic Bézier Curve Rendering
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    if (pts.length == 2) {
      path.lineTo(pts[1].dx, pts[1].dy);
    } else {
      for (var i = 0; i < pts.length - 1; i++) {
        final curr = pts[i];
        final next = pts[i + 1];
        final mid = Offset((curr.dx + next.dx) / 2, (curr.dy + next.dy) / 2);
        if (i == 0) {
          path.lineTo(mid.dx, mid.dy);
        } else {
          path.quadraticBezierTo(curr.dx, curr.dy, mid.dx, mid.dy);
        }
      }
      path.lineTo(pts.last.dx, pts.last.dy);
    }
    canvas.drawPath(path, paint);
  }

  void _drawFountainBezier(Canvas canvas, _BoardStroke stroke, Paint basePaint) {
    final pts = stroke.points;
    final ws = stroke.widths;
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = i == 0
          ? pts[0]
          : Offset((pts[i - 1].dx + pts[i].dx) / 2, (pts[i - 1].dy + pts[i].dy) / 2);
      final p1 = pts[i];
      final p2 = i == pts.length - 2
          ? pts.last
          : Offset((pts[i].dx + pts[i + 1].dx) / 2, (pts[i].dy + pts[i + 1].dy) / 2);

      final segPath = Path()
        ..moveTo(p0.dx, p0.dy)
        ..quadraticBezierTo(p1.dx, p1.dy, p2.dx, p2.dy);
      final segPaint = Paint()
        ..color = basePaint.color
        ..strokeWidth = (ws[i] + ws[i + 1]) / 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      canvas.drawPath(segPath, segPaint);
    }
  }

  void _drawShape(
    Canvas canvas,
    _PenShape shape,
    Offset start,
    Offset end,
    Paint paint,
  ) {
    final rect = Rect.fromPoints(start, end);
    switch (shape) {
      case _PenShape.line:
        canvas.drawLine(start, end, paint);
        return;

      case _PenShape.arrow:
        canvas.drawLine(start, end, paint);
        final angle = atan2(end.dy - start.dy, end.dx - start.dx);
        final headLen = (paint.strokeWidth * 3.4).clamp(14.0, 32.0);
        const wingAngle = pi / 6;
        final leftWing = Offset(
          end.dx - headLen * cos(angle - wingAngle),
          end.dy - headLen * sin(angle - wingAngle),
        );
        final rightWing = Offset(
          end.dx - headLen * cos(angle + wingAngle),
          end.dy - headLen * sin(angle + wingAngle),
        );
        canvas.drawLine(end, leftWing, paint);
        canvas.drawLine(end, rightWing, paint);
        return;

      case _PenShape.triangle:
        final path = Path()
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right, rect.bottom)
          ..lineTo(rect.left, rect.bottom)
          ..close();
        canvas.drawPath(path, paint);
        return;

      case _PenShape.rectangle:
        canvas.drawRect(rect, paint);
        return;

      case _PenShape.circle:
        canvas.drawOval(rect, paint);
        return;

      case _PenShape.cube:
        final depth = min(rect.width.abs(), rect.height.abs()) * 0.28;
        final front = Rect.fromLTRB(
          rect.left,
          rect.top + depth,
          rect.right - depth,
          rect.bottom,
        );
        final back = Rect.fromLTRB(
          rect.left + depth,
          rect.top,
          rect.right,
          rect.bottom - depth,
        );
        canvas.drawRect(front, paint);
        canvas.drawRect(back, paint);
        canvas.drawLine(front.topLeft, back.topLeft, paint);
        canvas.drawLine(front.topRight, back.topRight, paint);
        canvas.drawLine(front.bottomLeft, back.bottomLeft, paint);
        canvas.drawLine(front.bottomRight, back.bottomRight, paint);
        return;

      case _PenShape.cylinder:
        final ry = min(rect.height.abs() * 0.16, 26.0);
        final topOval = Rect.fromLTRB(
          rect.left,
          rect.top,
          rect.right,
          rect.top + ry * 2,
        );
        final bottomOval = Rect.fromLTRB(
          rect.left,
          rect.bottom - ry * 2,
          rect.right,
          rect.bottom,
        );
        canvas.drawOval(topOval, paint);
        canvas.drawOval(bottomOval, paint);
        canvas.drawLine(
          Offset(rect.left, rect.top + ry),
          Offset(rect.left, rect.bottom - ry),
          paint,
        );
        canvas.drawLine(
          Offset(rect.right, rect.top + ry),
          Offset(rect.right, rect.bottom - ry),
          paint,
        );
        return;
    }
  }

  void _drawTextAnnotation(
    Canvas canvas,
    _TextAnnotation annotation, {
    required bool isSelected,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: annotation.text,
        style: TextStyle(
          color: annotation.color,
          fontSize: annotation.fontSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 520);

    if (isSelected) {
      final glowRect = Rect.fromLTWH(
        annotation.position.dx - 6,
        annotation.position.dy - 4,
        tp.width + 12,
        tp.height + 8,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(glowRect, const Radius.circular(8)),
        Paint()
          ..color = BodockColors.cyan.withValues(alpha: 0.22)
          ..style = PaintingStyle.fill,
      );
    }

    tp.paint(canvas, annotation.position);
  }

  void _drawLaserTrail(Canvas canvas) {
    final path = Path()..moveTo(laserPoints.first.dx, laserPoints.first.dy);
    if (laserPoints.length == 2) {
      path.lineTo(laserPoints[1].dx, laserPoints[1].dy);
    } else {
      for (var i = 0; i < laserPoints.length - 1; i++) {
        final curr = laserPoints[i];
        final next = laserPoints[i + 1];
        final mid = Offset((curr.dx + next.dx) / 2, (curr.dy + next.dy) / 2);
        if (i == 0) {
          path.lineTo(mid.dx, mid.dy);
        } else {
          path.quadraticBezierTo(curr.dx, curr.dy, mid.dx, mid.dy);
        }
      }
      path.lineTo(laserPoints.last.dx, laserPoints.last.dy);
    }

    final outerGlow = Paint()
      ..color = laserColor.withValues(alpha: 0.5 * laserOpacity)
      ..strokeWidth = 14.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    final innerCore = Paint()
      ..color = Colors.white.withValues(alpha: 0.95 * laserOpacity)
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    canvas.drawPath(path, outerGlow);
    canvas.drawPath(path, innerCore);
    canvas.drawCircle(
      laserPoints.last,
      7.0,
      Paint()
        ..color = laserColor.withValues(alpha: 0.9 * laserOpacity)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
  }

  @override
  bool shouldRepaint(covariant _BoardestPenPainter oldDelegate) => true;
}

class _DiceFacePainter extends CustomPainter {
  const _DiceFacePainter({required this.value, required this.pipColor});

  final int value;
  final Color pipColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = pipColor
      ..style = PaintingStyle.fill;
    final r = size.width * 0.1;
    final c = size.width * 0.5;
    final l = size.width * 0.22;
    final h = size.width * 0.78;

    final positions = switch (value) {
      1 => [Offset(c, c)],
      2 => [Offset(l, l), Offset(h, h)],
      3 => [Offset(l, l), Offset(c, c), Offset(h, h)],
      4 => [Offset(l, l), Offset(h, l), Offset(l, h), Offset(h, h)],
      5 => [
          Offset(l, l),
          Offset(h, l),
          Offset(c, c),
          Offset(l, h),
          Offset(h, h),
        ],
      _ => [
          Offset(l, l),
          Offset(h, l),
          Offset(l, c),
          Offset(h, c),
          Offset(l, h),
          Offset(h, h),
        ],
    };

    for (final pt in positions) {
      canvas.drawCircle(pt, r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DiceFacePainter oldDelegate) {
    return oldDelegate.value != value || oldDelegate.pipColor != pipColor;
  }
}

class _NoiseGaugePainter extends CustomPainter {
  const _NoiseGaugePainter({
    required this.currentDb,
    required this.thresholdDb,
    required this.accentColor,
  });

  final double currentDb;
  final double thresholdDb;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 8;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.1)
      ..strokeWidth = 9
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, radius, trackPaint);

    final progress = ((currentDb - 25.0) / 75.0).clamp(0.0, 1.0);
    final sweepPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawArc(
      rect,
      -pi / 2,
      2 * pi * progress,
      false,
      sweepPaint,
    );

    // Threshold tick mark
    final thresholdProgress = ((thresholdDb - 25.0) / 75.0).clamp(0.0, 1.0);
    final angle = -pi / 2 + 2 * pi * thresholdProgress;
    final tickStart = Offset(
      center.dx + (radius - 6) * cos(angle),
      center.dy + (radius - 6) * sin(angle),
    );
    final tickEnd = Offset(
      center.dx + (radius + 6) * cos(angle),
      center.dy + (radius + 6) * sin(angle),
    );
    canvas.drawLine(
      tickStart,
      tickEnd,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _NoiseGaugePainter oldDelegate) {
    return oldDelegate.currentDb != currentDb ||
        oldDelegate.thresholdDb != thresholdDb ||
        oldDelegate.accentColor != accentColor;
  }
}
