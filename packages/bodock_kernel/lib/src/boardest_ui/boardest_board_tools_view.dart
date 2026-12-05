import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

enum _PenTool { pen, highlighter, laser, shape, eraser }

enum _PenShape { line, rect, circle }

enum _BoardTemplate { blackboard, whiteboard, grid, lined }

class _BoardStroke {
  const _BoardStroke({
    required this.points,
    required this.color,
    required this.strokeWidth,
    this.isHighlighter = false,
    this.shape,
  });

  final List<Offset> points;
  final Color color;
  final double strokeWidth;
  final bool isHighlighter;
  final _PenShape? shape;

  Map<String, dynamic> toJson() => {
        'points': points.map((p) => {'x': p.dx, 'y': p.dy}).toList(),
        'color': color.toARGB32(),
        'strokeWidth': strokeWidth,
        'isHighlighter': isHighlighter,
        if (shape != null) 'shape': shape!.name,
      };

  factory _BoardStroke.fromJson(Map<String, dynamic> json) {
    final pts = (json['points'] as List? ?? const []).map((raw) {
      if (raw is Map) {
        final x = ((raw['x'] ?? raw['dx'] ?? 0) as num).toDouble();
        final y = ((raw['y'] ?? raw['dy'] ?? 0) as num).toDouble();
        return Offset(x, y);
      }
      return Offset.zero;
    }).toList();

    _PenShape? parsedShape;
    final shapeName = json['shape']?.toString();
    if (shapeName != null) {
      for (final candidate in _PenShape.values) {
        if (candidate.name == shapeName) {
          parsedShape = candidate;
          break;
        }
      }
    }

    return _BoardStroke(
      points: pts,
      color: Color((json['color'] as num?)?.toInt() ?? 0xFFFFFFFF),
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 4.0,
      isHighlighter: json['isHighlighter'] == true,
      shape: parsedShape,
    );
  }
}

class _PenPageData {
  _PenPageData({
    List<_BoardStroke>? strokes,
    this.template = _BoardTemplate.blackboard,
  }) : strokes = strokes ?? <_BoardStroke>[];

  final List<_BoardStroke> strokes;
  final List<List<_BoardStroke>> undoHistory = [];
  final List<List<_BoardStroke>> redoStack = [];
  _BoardTemplate template;

  Map<String, dynamic> toJson() => {
        'template': template.name,
        'strokes': strokes.map((s) => s.toJson()).toList(),
      };

  factory _PenPageData.fromJson(Map<String, dynamic> json) {
    var tmpl = _BoardTemplate.blackboard;
    final tmplName = json['template']?.toString();
    for (final candidate in _BoardTemplate.values) {
      if (candidate.name == tmplName) {
        tmpl = candidate;
        break;
      }
    }
    final rawStrokes = json['strokes'] as List? ?? const [];
    final strokes = <_BoardStroke>[];
    for (final item in rawStrokes) {
      if (item is Map) {
        strokes.add(
          _BoardStroke.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        );
      }
    }
    return _PenPageData(strokes: strokes, template: tmpl);
  }
}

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
  static const Color _cyan = BodockColors.cyan;
  static const Color _purple = BodockColors.indigo;
  static const Color _orange = BodockColors.warning;
  static const Color _green = BodockColors.success;
  static const Color _yellow = Color(0xFFFFD166);
  static const Color _coral = Color(0xFFFF6B6B);
  static const Color _inkBlack = Color(0xFF111827);

  static const String _penPagesKvNamespace = 'boardest_pen_pages';
  static const String _penPagesKvKey = 'pages_v1';

  static const List<({Color color, String label})> _penPalette = [
    (color: Colors.white, label: '화이트'),
    (color: _inkBlack, label: '블랙'),
    (color: _cyan, label: '시안'),
    (color: _yellow, label: '옐로우'),
    (color: _coral, label: '코랄'),
    (color: _green, label: '그린'),
    (color: _purple, label: '퍼플'),
  ];

  int _selectedTab = 0;

  // Tab 1: Full Boardest Pen App state
  final List<_PenPageData> _pages = [_PenPageData()];
  int _currentPageIndex = 0;
  _PenTool _activeTool = _PenTool.pen;
  _PenShape _activeShape = _PenShape.line;
  Color _penColor = Colors.white;
  double _strokeWidth = 4.5;
  _BoardStroke? _activeStroke;
  bool _eraserUndoPushed = false;

  // Laser pointer trail state (fades automatically)
  List<Offset> _laserPoints = [];
  double _laserOpacity = 1.0;
  Timer? _laserFadeTimer;

  bool _isSavingPages = false;
  bool _isLoadingPages = false;

  // Tab 2: Random Presenter & Dice state
  final Random _random = Random();
  int _maxNumber = 30;
  int? _currentResult;
  bool _isSpinning = false;
  bool _isDiceResult = false;
  final List<int> _drawHistory = [];
  Timer? _spinTimer;

  // Tab 3: Overlay state
  bool _overlayActive = false;

  _PenPageData get _currentPage => _pages[_currentPageIndex];

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab.clamp(0, 2);
    _loadSavedPages(silent: true);
  }

  @override
  void dispose() {
    _spinTimer?.cancel();
    _laserFadeTimer?.cancel();
    super.dispose();
  }

  // ─────────────────────────────────────────────────────────────
  // Pen App: Undo / Redo / Pages / Persistence
  // ─────────────────────────────────────────────────────────────

  void _pushUndoSnapshot() {
    final page = _currentPage;
    page.undoHistory.add(List<_BoardStroke>.from(page.strokes));
    if (page.undoHistory.length > 40) {
      page.undoHistory.removeAt(0);
    }
    page.redoStack.clear();
  }

  void _undo() {
    final page = _currentPage;
    if (page.undoHistory.isEmpty) return;
    setState(() {
      page.redoStack.add(List<_BoardStroke>.from(page.strokes));
      page.strokes
        ..clear()
        ..addAll(page.undoHistory.removeLast());
      _activeStroke = null;
    });
  }

  void _redo() {
    final page = _currentPage;
    if (page.redoStack.isEmpty) return;
    setState(() {
      page.undoHistory.add(List<_BoardStroke>.from(page.strokes));
      page.strokes
        ..clear()
        ..addAll(page.redoStack.removeLast());
      _activeStroke = null;
    });
  }

  void _clearCurrentPage() {
    final page = _currentPage;
    if (page.strokes.isEmpty) return;
    _pushUndoSnapshot();
    setState(() {
      page.strokes.clear();
      _activeStroke = null;
    });
  }

  void _goToPage(int index) {
    if (index < 0 || index >= _pages.length) return;
    setState(() {
      _currentPageIndex = index;
      _activeStroke = null;
      _laserPoints = [];
    });
  }

  void _addPage() {
    setState(() {
      _pages.add(_PenPageData(template: _currentPage.template));
      _currentPageIndex = _pages.length - 1;
      _activeStroke = null;
      _laserPoints = [];
    });
  }

  void _setTemplate(_BoardTemplate template) {
    setState(() {
      _currentPage.template = template;
      if (template == _BoardTemplate.whiteboard && _penColor == Colors.white) {
        _penColor = _inkBlack;
      } else if (template != _BoardTemplate.whiteboard &&
          _penColor == _inkBlack) {
        _penColor = Colors.white;
      }
    });
  }

  Future<void> _savePages() async {
    if (_isSavingPages) return;
    setState(() => _isSavingPages = true);
    try {
      final payload = <String, dynamic>{
        'currentPageIndex': _currentPageIndex,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'pages': _pages.map((p) => p.toJson()).toList(),
      };
      await widget.manager.syscalls
          .kvSet(_penPagesKvNamespace, _penPagesKvKey, payload);
      if (!mounted) return;
      setState(() => _isSavingPages = false);
      _showToast('판서 ${_pages.length}페이지가 저장되었습니다.', _green);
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
      final raw = await widget.manager.syscalls
          .kvGet(_penPagesKvNamespace, _penPagesKvKey);
      if (!mounted) return;
      if (raw is Map && raw['pages'] is List) {
        final loadedPages = <_PenPageData>[];
        for (final item in raw['pages'] as List) {
          if (item is Map) {
            loadedPages.add(
              _PenPageData.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
            );
          }
        }
        if (loadedPages.isNotEmpty) {
          final savedIdx = (raw['currentPageIndex'] as num?)?.toInt() ?? 0;
          setState(() {
            _pages
              ..clear()
              ..addAll(loadedPages);
            _currentPageIndex = savedIdx.clamp(0, _pages.length - 1);
            _activeStroke = null;
            _isLoadingPages = false;
          });
          if (!silent) {
            _showToast('저장된 판서 ${_pages.length}페이지를 불러왔습니다.', _cyan);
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

  // ─────────────────────────────────────────────────────────────
  // Pen App: Gesture Handling
  // ─────────────────────────────────────────────────────────────

  void _handlePanStart(DragStartDetails details) {
    final pos = details.localPosition;
    switch (_activeTool) {
      case _PenTool.eraser:
        _eraserUndoPushed = false;
        _eraseNear(pos);
        return;
      case _PenTool.laser:
        _laserFadeTimer?.cancel();
        setState(() {
          _laserPoints = [pos];
          _laserOpacity = 1.0;
        });
        return;
      case _PenTool.shape:
        _pushUndoSnapshot();
        setState(() {
          _activeStroke = _BoardStroke(
            points: [pos, pos],
            color: _penColor,
            strokeWidth: _strokeWidth,
            shape: _activeShape,
          );
        });
        return;
      case _PenTool.highlighter:
        _pushUndoSnapshot();
        setState(() {
          _activeStroke = _BoardStroke(
            points: [pos],
            color: _penColor,
            strokeWidth: _strokeWidth * 2.8,
            isHighlighter: true,
          );
        });
        return;
      case _PenTool.pen:
        _pushUndoSnapshot();
        setState(() {
          _activeStroke = _BoardStroke(
            points: [pos],
            color: _penColor,
            strokeWidth: _strokeWidth,
          );
        });
        return;
    }
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    final pos = details.localPosition;
    switch (_activeTool) {
      case _PenTool.eraser:
        _eraseNear(pos);
        return;
      case _PenTool.laser:
        setState(() {
          _laserPoints = [..._laserPoints, pos];
          if (_laserPoints.length > 48) {
            _laserPoints = _laserPoints.sublist(_laserPoints.length - 48);
          }
          _laserOpacity = 1.0;
        });
        return;
      case _PenTool.shape:
        if (_activeStroke == null || _activeStroke!.points.isEmpty) return;
        setState(() {
          _activeStroke = _BoardStroke(
            points: [_activeStroke!.points.first, pos],
            color: _activeStroke!.color,
            strokeWidth: _activeStroke!.strokeWidth,
            shape: _activeStroke!.shape,
          );
        });
        return;
      case _PenTool.highlighter:
      case _PenTool.pen:
        if (_activeStroke == null) return;
        setState(() {
          _activeStroke = _BoardStroke(
            points: [..._activeStroke!.points, pos],
            color: _activeStroke!.color,
            strokeWidth: _activeStroke!.strokeWidth,
            isHighlighter: _activeStroke!.isHighlighter,
          );
        });
        return;
    }
  }

  void _handlePanEnd(DragEndDetails details) {
    if (_activeTool == _PenTool.eraser) {
      _eraserUndoPushed = false;
      return;
    }
    if (_activeTool == _PenTool.laser) {
      _startLaserFadeOut();
      return;
    }
    if (_activeStroke == null) return;
    setState(() {
      _currentPage.strokes.add(_activeStroke!);
      _activeStroke = null;
    });
  }

  void _startLaserFadeOut() {
    _laserFadeTimer?.cancel();
    _laserFadeTimer = Timer.periodic(const Duration(milliseconds: 60), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final nextOpacity = _laserOpacity - 0.1;
      if (nextOpacity <= 0.02) {
        timer.cancel();
        setState(() {
          _laserPoints = [];
          _laserOpacity = 1.0;
        });
      } else {
        setState(() {
          _laserOpacity = nextOpacity;
        });
      }
    });
  }

  bool _strokeHitByEraser(_BoardStroke stroke, Offset center, double radius) {
    if (stroke.points.isEmpty) return false;
    if (stroke.shape != null && stroke.points.length >= 2) {
      final a = stroke.points.first;
      final b = stroke.points.last;
      final rect = Rect.fromPoints(a, b).inflate(radius);
      return rect.contains(center);
    }
    return stroke.points.any((pt) => (pt - center).distance <= radius);
  }

  void _eraseNear(Offset center) {
    final page = _currentPage;
    final radius = max(18.0, _strokeWidth * 3.0);
    final remaining = <_BoardStroke>[];
    var changed = false;
    for (final s in page.strokes) {
      if (_strokeHitByEraser(s, center, radius)) {
        changed = true;
      } else {
        remaining.add(s);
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
          ..addAll(remaining);
      });
    }
  }

  // ─────────────────────────────────────────────────────────────
  // Tab 2 & Tab 3 logic
  // ─────────────────────────────────────────────────────────────

  void _drawRandomNumber({bool dice = false}) {
    if (_isSpinning) return;
    final limit = dice ? 6 : _maxNumber;
    final pool = <int>[];
    if (!dice) {
      for (var i = 1; i <= limit; i++) {
        if (!_drawHistory.contains(i)) pool.add(i);
      }
    }
    if (!dice && pool.isEmpty) {
      _showToast('모든 번호를 다 뽑았습니다! 초기화를 눌러 다시 시작하세요.', _orange);
      return;
    }

    final finalPick = dice
        ? (_random.nextInt(6) + 1)
        : pool[_random.nextInt(pool.length)];

    setState(() {
      _isSpinning = true;
      _isDiceResult = dice;
    });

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
          _currentResult = _random.nextInt(limit) + 1;
        });
      } else {
        timer.cancel();
        setState(() {
          _currentResult = finalPick;
          _isSpinning = false;
          if (!dice) {
            _drawHistory.insert(0, finalPick);
          }
        });
      }
    });
  }

  void _resetDrawHistory() {
    _spinTimer?.cancel();
    setState(() {
      _isSpinning = false;
      _currentResult = null;
      _isDiceResult = false;
      _drawHistory.clear();
    });
  }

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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: accent,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // UI
  // ─────────────────────────────────────────────────────────────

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
        ? '랜덤 발표자 뽑기 · 중복 방지 추첨 & 수업 주사위'
        : _selectedTab == 2
            ? 'PDF · TBP · PPT · HWP 오버레이 실행'
            : 'Bo-dock 전자칠판 판서 캔버스 · 도형 · 레이저 포인터';

    return Container(
      color: _bgDark,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BodockModuleHeader(
            moduleId: activeModuleId,
            title: activeTitle,
            subtitle: activeSubtitle,
          ),
          if (!widget.lockedMode) ...[
            const SizedBox(height: 12),
            _buildTabSelector(),
          ],
          const SizedBox(height: 14),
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
    );
  }

  Widget _buildTabSelector() {
    const tabs = [
      (label: 'PenDock 판서 캔버스', icon: Icons.draw_rounded),
      (label: 'RandomDock 뽑기 & 주사위', icon: Icons.casino_rounded),
      (label: 'PDF · TBP · PPT 오버레이', icon: Icons.layers_rounded),
    ];

    return Container(
      padding: const EdgeInsets.all(6),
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
                    const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                decoration: BoxDecoration(
                  color: active
                      ? _cyan.withValues(alpha: 0.16)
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
                      size: 18,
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
                          fontSize: 13,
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

  Widget _buildBoardestPenAppTab() {
    final page = _currentPage;
    final isLightBoard = page.template == _BoardTemplate.whiteboard;

    const toolItems = [
      (tool: _PenTool.pen, label: '펜', icon: Icons.edit_rounded, color: _cyan),
      (
        tool: _PenTool.highlighter,
        label: '형광펜',
        icon: Icons.border_color_rounded,
        color: _yellow,
      ),
      (
        tool: _PenTool.laser,
        label: '레이저',
        icon: Icons.flare_rounded,
        color: _coral,
      ),
      (
        tool: _PenTool.shape,
        label: '도형',
        icon: Icons.category_rounded,
        color: _purple,
      ),
      (
        tool: _PenTool.eraser,
        label: '지우개',
        icon: Icons.auto_fix_normal_rounded,
        color: _orange,
      ),
    ];

    const shapeItems = [
      (shape: _PenShape.line, label: '직선', icon: Icons.show_chart_rounded),
      (
        shape: _PenShape.rect,
        label: '사각형',
        icon: Icons.crop_square_rounded,
      ),
      (
        shape: _PenShape.circle,
        label: '원',
        icon: Icons.radio_button_unchecked_rounded,
      ),
    ];

    const templateItems = [
      (template: _BoardTemplate.blackboard, label: '칠판'),
      (template: _BoardTemplate.whiteboard, label: '화이트보드'),
      (template: _BoardTemplate.grid, label: '모눈종이'),
      (template: _BoardTemplate.lined, label: '줄노트'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Row 1: Tool bar (Pen, Highlighter, Laser, Shapes, Eraser + Color + Width)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _cardDark,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...toolItems.map((t) {
                    final selected = _activeTool == t.tool;
                    return ChoiceChip(
                      selected: selected,
                      onSelected: (_) => setState(() => _activeTool = t.tool),
                      backgroundColor: _surfaceDark,
                      selectedColor: t.color.withValues(alpha: 0.24),
                      side: BorderSide(
                        color: selected ? t.color : Colors.white24,
                      ),
                      avatar: Icon(
                        t.icon,
                        size: 16,
                        color: selected ? t.color : Colors.white70,
                      ),
                      label: Text(
                        t.label,
                        style: TextStyle(
                          color: selected ? t.color : Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    );
                  }),
                  if (_activeTool == _PenTool.shape) ...[
                    const SizedBox(width: 4),
                    ...shapeItems.map((sh) {
                      final selected = _activeShape == sh.shape;
                      return ChoiceChip(
                        selected: selected,
                        onSelected: (_) =>
                            setState(() => _activeShape = sh.shape),
                        backgroundColor: _bgDark,
                        selectedColor: _purple.withValues(alpha: 0.3),
                        side: BorderSide(
                          color: selected ? _purple : Colors.white24,
                        ),
                        avatar: Icon(
                          sh.icon,
                          size: 15,
                          color: selected ? Colors.white : Colors.white60,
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
                    }),
                  ],
                  const SizedBox(width: 6),
                  // Color swatches
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: _penPalette.map((entry) {
                      final selected = _activeTool != _PenTool.eraser &&
                          _penColor == entry.color;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Tooltip(
                          message: entry.label,
                          child: GestureDetector(
                            onTap: () => setState(() {
                              if (_activeTool == _PenTool.eraser) {
                                _activeTool = _PenTool.pen;
                              }
                              _penColor = entry.color;
                            }),
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: entry.color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: selected ? _cyan : Colors.white38,
                                  width: selected ? 2.8 : 1.2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  // Stroke width slider
                  SizedBox(
                    width: 148,
                    child: Row(
                      children: [
                        const Icon(Icons.line_weight_rounded,
                            size: 15, color: Colors.white70),
                        Expanded(
                          child: Slider(
                            value: _strokeWidth,
                            min: 2.0,
                            max: 18.0,
                            activeColor: _cyan,
                            inactiveColor: Colors.white24,
                            onChanged: (v) => setState(() => _strokeWidth = v),
                          ),
                        ),
                        Text(
                          _strokeWidth.toStringAsFixed(0),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Row 2: Templates + Undo/Redo/Clear + Multi-Page + Save/Load
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...templateItems.map((tmpl) {
                    final selected = page.template == tmpl.template;
                    return ChoiceChip(
                      selected: selected,
                      onSelected: (_) => _setTemplate(tmpl.template),
                      backgroundColor: _surfaceDark,
                      selectedColor: _cyan.withValues(alpha: 0.2),
                      side: BorderSide(
                        color: selected ? _cyan : Colors.white24,
                      ),
                      label: Text(
                        tmpl.label,
                        style: TextStyle(
                          color: selected ? _cyan : Colors.white70,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    );
                  }),
                  const SizedBox(width: 4),
                  OutlinedButton.icon(
                    onPressed: page.undoHistory.isEmpty ? null : _undo,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                    ),
                    icon: const Icon(Icons.undo_rounded, size: 16),
                    label: const Text('실행취소', style: TextStyle(fontSize: 12)),
                  ),
                  OutlinedButton.icon(
                    onPressed: page.redoStack.isEmpty ? null : _redo,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                    ),
                    icon: const Icon(Icons.redo_rounded, size: 16),
                    label: const Text('다시실행', style: TextStyle(fontSize: 12)),
                  ),
                  OutlinedButton.icon(
                    onPressed: page.strokes.isEmpty ? null : _clearCurrentPage,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _coral,
                      side: BorderSide(color: _coral.withValues(alpha: 0.45)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                    ),
                    icon: const Icon(Icons.delete_sweep_rounded, size: 16),
                    label: const Text('전체 지우기', style: TextStyle(fontSize: 12)),
                  ),
                  // Multi-page navigator (1 / N)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: _surfaceDark,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: _currentPageIndex > 0
                              ? () => _goToPage(_currentPageIndex - 1)
                              : null,
                          icon: const Icon(Icons.chevron_left_rounded, size: 18),
                          color: Colors.white,
                          visualDensity: VisualDensity.compact,
                          tooltip: '이전 페이지',
                        ),
                        Text(
                          '${_currentPageIndex + 1} / ${_pages.length}',
                          style: const TextStyle(
                            color: _cyan,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        IconButton(
                          onPressed: _currentPageIndex < _pages.length - 1
                              ? () => _goToPage(_currentPageIndex + 1)
                              : null,
                          icon:
                              const Icon(Icons.chevron_right_rounded, size: 18),
                          color: Colors.white,
                          visualDensity: VisualDensity.compact,
                          tooltip: '다음 페이지',
                        ),
                        IconButton(
                          onPressed: _addPage,
                          icon: const Icon(Icons.add_box_rounded, size: 18),
                          color: _green,
                          visualDensity: VisualDensity.compact,
                          tooltip: '페이지 추가',
                        ),
                      ],
                    ),
                  ),
                  // Save / Load buttons via manager.syscalls.kvSet('boardest_pen_pages', ...)
                  ElevatedButton.icon(
                    onPressed: _isSavingPages ? null : _savePages,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _green,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    icon: const Icon(Icons.save_rounded, size: 16),
                    label: const Text(
                      '판서 저장',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isLoadingPages
                        ? null
                        : () => _loadSavedPages(silent: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _cyan,
                      side: BorderSide(color: _cyan.withValues(alpha: 0.45)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: const Text(
                      '불러오기',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Drawing Canvas
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: _cyan.withValues(alpha: 0.28)),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      onPanStart: _handlePanStart,
                      onPanUpdate: _handlePanUpdate,
                      onPanEnd: _handlePanEnd,
                      child: CustomPaint(
                        painter: _BoardestPenPainter(
                          template: page.template,
                          strokes: page.strokes,
                          activeStroke: _activeStroke,
                          laserPoints: _laserPoints,
                          laserOpacity: _laserOpacity,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 14,
                    bottom: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: (isLightBoard ? Colors.black : _surfaceDark)
                            .withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14)),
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
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _statusHintText() {
    final count = _currentPage.strokes.length;
    final pageLabel = '${_currentPageIndex + 1}/${_pages.length}쪽';
    return switch (_activeTool) {
      _PenTool.eraser => '$pageLabel · 지우개 모드 · 획/도형을 문질러 지우세요',
      _PenTool.laser => '$pageLabel · 레이저 포인터 · 드래그 후 자동 소멸',
      _PenTool.highlighter => '$pageLabel · 형광펜 · 획 $count개',
      _PenTool.shape =>
        '$pageLabel · 도형(${_activeShape.name}) · 드래그하여 도형 그리기',
      _PenTool.pen => '$pageLabel · 펜 모드 · 획 $count개',
    };
  }

  Widget _buildRandomPickerTab() {
    const maxOptions = [20, 25, 30, 35, 40];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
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
                    final selected = _maxNumber == numVal;
                    return ChoiceChip(
                      selected: selected,
                      onSelected: (_) => setState(() => _maxNumber = numVal),
                      backgroundColor: _surfaceDark,
                      selectedColor: _purple.withValues(alpha: 0.3),
                      side: BorderSide(
                        color: selected
                            ? _purple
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
                  duration: const Duration(milliseconds: 180),
                  width: 190,
                  height: 190,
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
                          _isDiceResult ? '주사위' : '발표자 번호',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 12.5,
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
                      onPressed: _isSpinning
                          ? null
                          : () => _drawRandomNumber(dice: false),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _cyan,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.auto_awesome_rounded),
                      label: const Text(
                        '발표자 뽑기',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _isSpinning
                          ? null
                          : () => _drawRandomNumber(dice: true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _purple,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.casino_rounded),
                      label: const Text(
                        '주사위 (1~6)',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _resetDrawHistory,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.2)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 14),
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
                Text(
                  '뽑힌 번호 기록 (${_drawHistory.length}/$_maxNumber)',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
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
        ],
      ),
    );
  }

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

class _BoardestPenPainter extends CustomPainter {
  const _BoardestPenPainter({
    required this.template,
    required this.strokes,
    required this.activeStroke,
    required this.laserPoints,
    required this.laserOpacity,
  });

  final _BoardTemplate template;
  final List<_BoardStroke> strokes;
  final _BoardStroke? activeStroke;
  final List<Offset> laserPoints;
  final double laserOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    _paintBackground(canvas, size);

    for (final stroke in strokes) {
      _drawStroke(canvas, stroke);
    }
    if (activeStroke != null) {
      _drawStroke(canvas, activeStroke!);
    }
    if (laserPoints.isNotEmpty) {
      _drawLaserTrail(canvas);
    }
  }

  void _paintBackground(Canvas canvas, Size size) {
    final bgColor = switch (template) {
      _BoardTemplate.blackboard => const Color(0xFF0E221B),
      _BoardTemplate.whiteboard => const Color(0xFFF8FAFC),
      _BoardTemplate.grid => const Color(0xFF121524),
      _BoardTemplate.lined => const Color(0xFF141826),
    };

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = bgColor,
    );

    if (template == _BoardTemplate.grid) {
      final gridPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.08)
        ..strokeWidth = 1.0;
      const step = 32.0;
      for (double x = 0; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      }
      for (double y = 0; y < size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
      }
    } else if (template == _BoardTemplate.lined) {
      final linePaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.1)
        ..strokeWidth = 1.0;
      const rowHeight = 36.0;
      for (double y = rowHeight; y < size.height; y += rowHeight) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
      }
      final marginPaint = Paint()
        ..color = const Color(0xFFFF6B6B).withValues(alpha: 0.35)
        ..strokeWidth = 1.5;
      canvas.drawLine(
        const Offset(56, 0),
        Offset(56, size.height),
        marginPaint,
      );
    }
  }

  void _drawStroke(Canvas canvas, _BoardStroke stroke) {
    if (stroke.points.isEmpty) return;

    final paint = Paint()
      ..color = stroke.isHighlighter
          ? stroke.color.withValues(alpha: 0.35)
          : stroke.color
      ..strokeWidth = stroke.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (stroke.shape != null && stroke.points.length >= 2) {
      final start = stroke.points.first;
      final end = stroke.points.last;
      switch (stroke.shape!) {
        case _PenShape.line:
          canvas.drawLine(start, end, paint);
          return;
        case _PenShape.rect:
          canvas.drawRect(Rect.fromPoints(start, end), paint);
          return;
        case _PenShape.circle:
          canvas.drawOval(Rect.fromPoints(start, end), paint);
          return;
      }
    }

    if (stroke.points.length == 1) {
      canvas.drawCircle(
        stroke.points.first,
        stroke.strokeWidth / 2,
        paint..style = PaintingStyle.fill,
      );
      return;
    }

    final path = Path()
      ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
    for (var i = 1; i < stroke.points.length; i++) {
      path.lineTo(stroke.points[i].dx, stroke.points[i].dy);
    }
    canvas.drawPath(path, paint);
  }

  void _drawLaserTrail(Canvas canvas) {
    final glowPaint = Paint()
      ..color = const Color(0xFFFF3B30).withValues(alpha: 0.42 * laserOpacity)
      ..strokeWidth = 14.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);

    final corePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.95 * laserOpacity)
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (laserPoints.length == 1) {
      canvas.drawCircle(
        laserPoints.first,
        9.0,
        glowPaint..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        laserPoints.first,
        4.0,
        corePaint..style = PaintingStyle.fill,
      );
      return;
    }

    final path = Path()..moveTo(laserPoints.first.dx, laserPoints.first.dy);
    for (var i = 1; i < laserPoints.length; i++) {
      path.lineTo(laserPoints[i].dx, laserPoints[i].dy);
    }
    canvas.drawPath(path, glowPaint);
    canvas.drawPath(path, corePaint);

    // Bright tip dot
    canvas.drawCircle(
      laserPoints.last,
      5.5,
      Paint()..color = const Color(0xFFFF3B30).withValues(alpha: laserOpacity),
    );
  }

  @override
  bool shouldRepaint(covariant _BoardestPenPainter oldDelegate) => true;
}
