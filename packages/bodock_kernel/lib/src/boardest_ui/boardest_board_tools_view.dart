import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';

class _BoardStroke {
  const _BoardStroke({
    required this.points,
    required this.color,
    required this.strokeWidth,
  });

  final List<Offset> points;
  final Color color;
  final double strokeWidth;
}

/// Boardest Whiteboard, Random Presenter Picker & Overlay Launcher view.
class BoardestBoardToolsView extends StatefulWidget {
  const BoardestBoardToolsView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BoardestBoardToolsView> createState() => _BoardestBoardToolsViewState();
}

class _BoardestBoardToolsViewState extends State<BoardestBoardToolsView> {
  static const Color _bgDark = Color(0xFF0F0E17);
  static const Color _surfaceDark = Color(0xFF16161A);
  static const Color _cardDark = Color(0xFF1E2030);
  static const Color _cyan = Color(0xFF00F5D4);
  static const Color _purple = Color(0xFF7F5AF0);
  static const Color _orange = Color(0xFFFF8906);
  static const Color _green = Color(0xFF2CB67D);
  static const Color _yellow = Color(0xFFFFD166);
  static const Color _coral = Color(0xFFFF6B6B);

  static const List<({Color color, String label})> _penPalette = [
    (color: Colors.white, label: '화이트'),
    (color: _cyan, label: '시안'),
    (color: _yellow, label: '옐로우'),
    (color: _coral, label: '코랄'),
    (color: _green, label: '그린'),
  ];

  int _selectedTab = 0;

  // Tab 1: Interactive Whiteboard state
  final List<_BoardStroke> _strokes = [];
  final List<List<_BoardStroke>> _undoHistory = [];
  _BoardStroke? _activeStroke;
  Color _penColor = Colors.white;
  double _strokeWidth = 4.5;
  bool _isEraser = false;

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

  @override
  void dispose() {
    _spinTimer?.cancel();
    super.dispose();
  }

  void _pushUndoSnapshot() {
    _undoHistory.add(List<_BoardStroke>.from(_strokes));
    if (_undoHistory.length > 30) {
      _undoHistory.removeAt(0);
    }
  }

  void _handlePanStart(DragStartDetails details) {
    final pos = details.localPosition;
    if (_isEraser) {
      _pushUndoSnapshot();
      _eraseNear(pos);
      return;
    }
    _pushUndoSnapshot();
    setState(() {
      _activeStroke = _BoardStroke(
        points: [pos],
        color: _penColor,
        strokeWidth: _strokeWidth,
      );
    });
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    final pos = details.localPosition;
    if (_isEraser) {
      _eraseNear(pos);
      return;
    }
    if (_activeStroke == null) return;
    setState(() {
      _activeStroke = _BoardStroke(
        points: [..._activeStroke!.points, pos],
        color: _activeStroke!.color,
        strokeWidth: _activeStroke!.strokeWidth,
      );
    });
  }

  void _handlePanEnd(DragEndDetails details) {
    if (_isEraser || _activeStroke == null) return;
    setState(() {
      _strokes.add(_activeStroke!);
      _activeStroke = null;
    });
  }

  void _eraseNear(Offset center) {
    final radius = max(18.0, _strokeWidth * 3.0);
    final remaining = <_BoardStroke>[];
    var changed = false;
    for (final s in _strokes) {
      final hit = s.points.any((pt) => (pt - center).distance <= radius);
      if (hit) {
        changed = true;
      } else {
        remaining.add(s);
      }
    }
    if (changed) {
      setState(() {
        _strokes
          ..clear()
          ..addAll(remaining);
      });
    }
  }

  void _undo() {
    if (_undoHistory.isEmpty) return;
    setState(() {
      _strokes
        ..clear()
        ..addAll(_undoHistory.removeLast());
    });
  }

  void _clearAllStrokes() {
    if (_strokes.isEmpty) return;
    _pushUndoSnapshot();
    setState(() {
      _strokes.clear();
      _activeStroke = null;
    });
  }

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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('모든 번호를 다 뽑았습니다! 초기화를 눌러 다시 시작하세요.'),
          backgroundColor: _orange,
          behavior: SnackBarBehavior.floating,
        ),
      );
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$title 실행 요청 완료',
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: _cyan,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _bgDark,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTabSelector(),
          const SizedBox(height: 16),
          Expanded(
            child: IndexedStack(
              index: _selectedTab,
              children: [
                _buildWhiteboardTab(),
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
      (label: '전자칠판 판서 캔버스', icon: Icons.draw_rounded),
      (label: '랜덤 발표자 뽑기 & 주사위', icon: Icons.casino_rounded),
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

  Widget _buildWhiteboardTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: _cardDark,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: _penPalette.map((entry) {
                  final selected = !_isEraser && _penColor == entry.color;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Tooltip(
                      message: entry.label,
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _isEraser = false;
                          _penColor = entry.color;
                        }),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: entry.color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected ? _cyan : Colors.white24,
                              width: selected ? 3 : 1.5,
                            ),
                            boxShadow: selected
                                ? [
                                    BoxShadow(
                                      color:
                                          entry.color.withValues(alpha: 0.55),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              SizedBox(
                width: 170,
                child: Row(
                  children: [
                    const Icon(Icons.line_weight_rounded,
                        size: 16, color: Colors.white70),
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
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
              FilterChip(
                selected: _isEraser,
                onSelected: (v) => setState(() => _isEraser = v),
                backgroundColor: _surfaceDark,
                selectedColor: _orange.withValues(alpha: 0.25),
                side: BorderSide(
                  color: _isEraser ? _orange : Colors.white24,
                ),
                avatar: Icon(
                  Icons.auto_fix_normal_rounded,
                  size: 16,
                  color: _isEraser ? _orange : Colors.white70,
                ),
                label: Text(
                  '지우개',
                  style: TextStyle(
                    color: _isEraser ? _orange : Colors.white70,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _undoHistory.isEmpty ? null : _undo,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                ),
                icon: const Icon(Icons.undo_rounded, size: 17),
                label: const Text('실행 취소'),
              ),
              OutlinedButton.icon(
                onPressed: _strokes.isEmpty ? null : _clearAllStrokes,
                style: OutlinedButton.styleFrom(
                  foregroundColor: _coral,
                  side: BorderSide(color: _coral.withValues(alpha: 0.45)),
                ),
                icon: const Icon(Icons.delete_sweep_rounded, size: 17),
                label: const Text('전체 지우기'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF12131F),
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
                        painter: _WhiteboardPainter(
                          strokes: _strokes,
                          activeStroke: _activeStroke,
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
                        color: _surfaceDark.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.1)),
                      ),
                      child: Text(
                        _isEraser
                            ? '지우개 모드 · 획을 문질러 지우세요'
                            : '획 ${_strokes.length}개 · 터치 또는 마우스로 판서',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 11.5,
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

class _WhiteboardPainter extends CustomPainter {
  const _WhiteboardPainter({
    required this.strokes,
    required this.activeStroke,
  });

  final List<_BoardStroke> strokes;
  final _BoardStroke? activeStroke;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.045)
      ..strokeWidth = 1.0;

    const gridStep = 36.0;
    for (double x = 0; x < size.width; x += gridStep) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += gridStep) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    for (final stroke in strokes) {
      _drawStroke(canvas, stroke);
    }
    if (activeStroke != null) {
      _drawStroke(canvas, activeStroke!);
    }
  }

  void _drawStroke(Canvas canvas, _BoardStroke stroke) {
    if (stroke.points.isEmpty) return;
    final paint = Paint()
      ..color = stroke.color
      ..strokeWidth = stroke.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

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

  @override
  bool shouldRepaint(covariant _WhiteboardPainter oldDelegate) => true;
}
