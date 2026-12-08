import 'package:flutter/material.dart';

import '../evc/bodock_native_pen_engine.dart';

/// Split layout modes matching Boardest PenDock (Single, 2-Way H/V, 4-Way).
enum BodockSplitLayoutMode {
  single,
  twoWayHorizontal,
  twoWayVertical,
  fourWay,
}

/// Multi-pane split whiteboard with shared palette, per-pane lock/sync/undo/delete,
/// draggable dividers, and 1:1 ratio reset.
class BodockSplitBoardPanel extends StatefulWidget {
  final BodockSplitLayoutMode initialMode;

  const BodockSplitBoardPanel({
    super.key,
    this.initialMode = BodockSplitLayoutMode.twoWayHorizontal,
  });

  @override
  State<BodockSplitBoardPanel> createState() => _BodockSplitBoardPanelState();
}

class _BodockSplitBoardPanelState extends State<BodockSplitBoardPanel> {
  static const List<int> _nineColors = [
    0xFF1E293B,
    0xFFEF4444,
    0xFFF97316,
    0xFFF59E0B,
    0xFF10B981,
    0xFF06B6D4,
    0xFF2563EB,
    0xFF8B5CF6,
    0xFFFFFFFF,
  ];

  late BodockSplitLayoutMode _mode;
  double _splitH = 0.5;
  double _splitV = 0.5;
  int _sharedColor = _nineColors.first;
  double _sharedWidth = 4.0;
  bool _sharedEraser = false;

  final List<BodockPenController> _panes =
      List.generate(4, (_) => BodockPenController());
  final List<bool> _locked = [false, false, false, false];
  final List<bool> _synced = [true, true, true, true];

  // Multi-page support (01/01, add/prev/next/delete) preserving all 4 panes per page.
  final List<List<String>> _pageSnapshots = [
    ['[]', '[]', '[]', '[]'],
  ];
  int _pageIndex = 0;

  void _saveCurrentPage() {
    _pageSnapshots[_pageIndex] =
        _panes.map((p) => p.exportJson()).toList(growable: false);
  }

  void _loadPage(int index) {
    final snaps = _pageSnapshots[index];
    for (var i = 0; i < _panes.length; i++) {
      _panes[i].importJson(snaps[i]);
    }
  }

  void _addPage() {
    setState(() {
      _saveCurrentPage();
      _pageSnapshots.add(['[]', '[]', '[]', '[]']);
      _pageIndex = _pageSnapshots.length - 1;
      _loadPage(_pageIndex);
    });
  }

  void _goToPage(int target) {
    if (target < 0 || target >= _pageSnapshots.length || target == _pageIndex) {
      return;
    }
    setState(() {
      _saveCurrentPage();
      _pageIndex = target;
      _loadPage(_pageIndex);
    });
  }

  void _deleteCurrentPage() {
    if (_pageSnapshots.length <= 1) {
      for (final p in _panes) {
        p.clear();
      }
      return;
    }
    setState(() {
      _pageSnapshots.removeAt(_pageIndex);
      if (_pageIndex >= _pageSnapshots.length) {
        _pageIndex = _pageSnapshots.length - 1;
      }
      _loadPage(_pageIndex);
    });
  }

  String get _pageLabel {
    final cur = (_pageIndex + 1).toString().padLeft(2, '0');
    final tot = _pageSnapshots.length.toString().padLeft(2, '0');
    return '$cur/$tot';
  }

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _applySharedStyle();
  }

  @override
  void dispose() {
    for (final p in _panes) {
      p.dispose();
    }
    super.dispose();
  }

  void _applySharedStyle() {
    for (var i = 0; i < _panes.length; i++) {
      if (_synced[i]) {
        _panes[i].colorValue = _sharedColor;
        _panes[i].strokeWidth = _sharedWidth;
        _panes[i].eraserMode = _sharedEraser;
      }
      _panes[i].passThrough = _locked[i];
    }
  }

  Widget _buildPane(int index) {
    return Stack(
      children: [
        Positioned.fill(
          child: BodockNativePenEngine(
            controller: _panes[index],
            backgroundColor: const Color(0xFF0F172A),
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'P${index + 1}',
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
                IconButton(
                  tooltip: _locked[index] ? '잠금 해제' : '잠금',
                  iconSize: 16,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () => setState(() {
                    _locked[index] = !_locked[index];
                    _applySharedStyle();
                  }),
                  icon: Icon(
                    _locked[index] ? Icons.lock : Icons.lock_open,
                    color: _locked[index] ? Colors.amber : Colors.white70,
                  ),
                ),
                IconButton(
                  tooltip: _synced[index] ? '팔레트 동기화 켜짐' : '팔레트 동기화 꺼짐',
                  iconSize: 16,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () => setState(() {
                    _synced[index] = !_synced[index];
                    _applySharedStyle();
                  }),
                  icon: Icon(
                    Icons.sync,
                    color: _synced[index] ? const Color(0xFF38BDF8) : Colors.white38,
                  ),
                ),
                IconButton(
                  tooltip: '실행 취소',
                  iconSize: 16,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: _panes[index].undo,
                  icon: const Icon(Icons.undo, color: Colors.white70),
                ),
                IconButton(
                  tooltip: '전체 지우기',
                  iconSize: 16,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: _panes[index].clear,
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Top Split Control & Shared 9-Color Palette Bar
        Container(
          color: const Color(0xFF1E293B),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                label: const Text('단일'),
                selected: _mode == BodockSplitLayoutMode.single,
                onSelected: (_) => setState(() => _mode = BodockSplitLayoutMode.single),
              ),
              ChoiceChip(
                label: const Text('2분할 좌우'),
                selected: _mode == BodockSplitLayoutMode.twoWayHorizontal,
                onSelected: (_) =>
                    setState(() => _mode = BodockSplitLayoutMode.twoWayHorizontal),
              ),
              ChoiceChip(
                label: const Text('2분할 상하'),
                selected: _mode == BodockSplitLayoutMode.twoWayVertical,
                onSelected: (_) =>
                    setState(() => _mode = BodockSplitLayoutMode.twoWayVertical),
              ),
              ChoiceChip(
                label: const Text('4분할'),
                selected: _mode == BodockSplitLayoutMode.fourWay,
                onSelected: (_) => setState(() => _mode = BodockSplitLayoutMode.fourWay),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _splitH = 0.5;
                  _splitV = 0.5;
                }),
                child: const Text('1:1 초기화'),
              ),
              IconButton(
                tooltip: '이전 페이지',
                onPressed: _pageIndex > 0 ? () => _goToPage(_pageIndex - 1) : null,
                icon: const Icon(Icons.chevron_left, color: Colors.white70),
              ),
              Text(
                _pageLabel,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              IconButton(
                tooltip: '다음 페이지',
                onPressed: _pageIndex < _pageSnapshots.length - 1
                    ? () => _goToPage(_pageIndex + 1)
                    : null,
                icon: const Icon(Icons.chevron_right, color: Colors.white70),
              ),
              IconButton(
                tooltip: '페이지 추가',
                onPressed: _addPage,
                icon: const Icon(Icons.note_add_outlined, color: Color(0xFF38BDF8)),
              ),
              IconButton(
                tooltip: '페이지 삭제',
                onPressed: _deleteCurrentPage,
                icon: const Icon(Icons.delete_sweep_outlined, color: Colors.redAccent),
              ),
              for (final c in _nineColors)
                GestureDetector(
                  onTap: () => setState(() {
                    _sharedColor = c;
                    _sharedEraser = false;
                    _applySharedStyle();
                  }),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: (!_sharedEraser && _sharedColor == c)
                            ? const Color(0xFF38BDF8)
                            : Colors.white30,
                        width: 2,
                      ),
                    ),
                  ),
                ),
              SizedBox(
                width: 90,
                child: Slider(
                  min: 1,
                  max: 24,
                  value: _sharedWidth,
                  onChanged: (v) => setState(() {
                    _sharedWidth = v;
                    _applySharedStyle();
                  }),
                ),
              ),
              IconButton(
                tooltip: '지우개',
                onPressed: () => setState(() {
                  _sharedEraser = !_sharedEraser;
                  _applySharedStyle();
                }),
                icon: Icon(
                  Icons.auto_fix_normal,
                  color: _sharedEraser ? const Color(0xFF38BDF8) : Colors.white70,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (_mode == BodockSplitLayoutMode.single) {
                return _buildPane(0);
              }
              if (_mode == BodockSplitLayoutMode.twoWayHorizontal) {
                final leftW = (constraints.maxWidth * _splitH).clamp(120.0, constraints.maxWidth - 120.0);
                return Row(
                  children: [
                    SizedBox(width: leftW, child: _buildPane(0)),
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragUpdate: (d) => setState(() {
                        _splitH = (_splitH + d.delta.dx / constraints.maxWidth).clamp(0.2, 0.8);
                      }),
                      child: Container(width: 8, color: Colors.white24),
                    ),
                    Expanded(child: _buildPane(1)),
                  ],
                );
              }
              if (_mode == BodockSplitLayoutMode.twoWayVertical) {
                final topH = (constraints.maxHeight * _splitV).clamp(100.0, constraints.maxHeight - 100.0);
                return Column(
                  children: [
                    SizedBox(height: topH, child: _buildPane(0)),
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onVerticalDragUpdate: (d) => setState(() {
                        _splitV = (_splitV + d.delta.dy / constraints.maxHeight).clamp(0.2, 0.8);
                      }),
                      child: Container(height: 8, color: Colors.white24),
                    ),
                    Expanded(child: _buildPane(1)),
                  ],
                );
              }
              // 4-way
              final topH = (constraints.maxHeight * _splitV).clamp(100.0, constraints.maxHeight - 100.0);
              final leftW = (constraints.maxWidth * _splitH).clamp(120.0, constraints.maxWidth - 120.0);
              return Column(
                children: [
                  SizedBox(
                    height: topH,
                    child: Row(
                      children: [
                        SizedBox(width: leftW, child: _buildPane(0)),
                        GestureDetector(
                          onHorizontalDragUpdate: (d) => setState(() {
                            _splitH = (_splitH + d.delta.dx / constraints.maxWidth).clamp(0.2, 0.8);
                          }),
                          child: Container(width: 8, color: Colors.white24),
                        ),
                        Expanded(child: _buildPane(1)),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onVerticalDragUpdate: (d) => setState(() {
                      _splitV = (_splitV + d.delta.dy / constraints.maxHeight).clamp(0.2, 0.8);
                    }),
                    child: Container(height: 8, color: Colors.white24),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        SizedBox(width: leftW, child: _buildPane(2)),
                        Container(width: 8, color: Colors.white24),
                        Expanded(child: _buildPane(3)),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
