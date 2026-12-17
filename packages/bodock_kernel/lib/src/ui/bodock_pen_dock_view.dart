import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../evc/bodock_native_pen_engine.dart';
import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

/// SharedPreferences key used to persist all PenDock pages as JSON.
const String kBodockPenDockStorageKey = 'pendock_doc_v1';

/// Canvas background presets for [BodockPenDockView].
enum BodockPenBackground {
  white,
  grid,
  chalkboard,
}

/// Active drawing tool in [BodockPenDockView].
enum BodockPenTool {
  pen,
  highlighter,
  partialEraser,
}

/// Native Flutter PenDock canvas & toolbar built directly on
/// [BodockNativePenEngine] and [BodockPenController].
class BodockPenDockView extends StatefulWidget {
  const BodockPenDockView({
    super.key,
    this.manager,
    this.controller,
    this.autoLoad = true,
    this.autoSaveDebounce = const Duration(seconds: 2),
  });

  final BodockModuleManager? manager;
  final BodockPenController? controller;
  final bool autoLoad;
  final Duration autoSaveDebounce;

  static const List<Color> paletteColors = <Color>[
    Color(0xFF1E293B), // 검정/슬레이트
    Color(0xFFFFFFFF), // 흰색
    Color(0xFFEF4444), // 빨강
    Color(0xFFF97316), // 주황
    Color(0xFFEAB308), // 노랑
    Color(0xFF22C55E), // 초록
    Color(0xFF3B82F6), // 파랑
    Color(0xFF8B5CF6), // 보라
  ];

  static const List<double> strokeWidths = <double>[3.0, 6.0, 12.0];

  @override
  State<BodockPenDockView> createState() => _BodockPenDockViewState();
}

class _BodockPenDockViewState extends State<BodockPenDockView> {
  late final BodockPenController _controller;
  late final bool _ownsController;

  BodockPenBackground _background = BodockPenBackground.chalkboard;
  BodockPenTool _tool = BodockPenTool.pen;
  Timer? _autoSaveTimer;
  bool _hadActiveStroke = false;
  int _lastStrokeCount = 0;
  int _lastPageCount = 1;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? BodockPenController();
    _controller.highlighterWidthMultiplier = 4.0;
    _controller.highlighterAlpha = 0x66;
    if (_ownsController) {
      // Default white ink on chalkboard background so strokes are immediately visible.
      _controller.colorValue = 0xFFFFFFFF;
      _controller.strokeWidth = BodockPenDockView.strokeWidths[1];
    }
    _lastStrokeCount = _controller.strokes.length;
    _lastPageCount = _controller.pageCount;
    _controller.addListener(_onControllerChanged);

    if (widget.autoLoad) {
      unawaited(_loadFromPrefs(showNotFoundMessage: false));
    }
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _controller.removeListener(_onControllerChanged);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _onControllerChanged() {
    final isDrawing = _controller.activePoints != null;
    final currentCount = _controller.strokes.length;
    final pageCount = _controller.pageCount;

    final strokeFinished = _hadActiveStroke && !isDrawing;
    final structureChanged =
        !isDrawing && (currentCount != _lastStrokeCount || pageCount != _lastPageCount);

    _hadActiveStroke = isDrawing;
    _lastStrokeCount = currentCount;
    _lastPageCount = pageCount;

    if (strokeFinished || structureChanged) {
      _scheduleAutoSave();
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _scheduleAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(widget.autoSaveDebounce, () {
      unawaited(_saveToPrefs(showToast: false));
    });
  }

  void _selectTool(BodockPenTool tool) {
    setState(() {
      _tool = tool;
    });
    switch (tool) {
      case BodockPenTool.pen:
        _controller.eraserMode = false;
        _controller.setHighlighter(false);
        _controller.setPartialEraser(false);
      case BodockPenTool.highlighter:
        _controller.eraserMode = false;
        _controller.setHighlighter(true);
      case BodockPenTool.partialEraser:
        _controller.setPartialEraser(true);
    }
  }

  void _selectColor(Color color) {
    _controller.colorValue = color.toARGB32();
    if (_tool == BodockPenTool.partialEraser) {
      _selectTool(BodockPenTool.pen);
    } else {
      setState(() {});
    }
  }

  void _selectWidth(double width) {
    _controller.strokeWidth = width;
    setState(() {});
  }

  void _cycleBackground() {
    setState(() {
      _background = switch (_background) {
        BodockPenBackground.white => BodockPenBackground.grid,
        BodockPenBackground.grid => BodockPenBackground.chalkboard,
        BodockPenBackground.chalkboard => BodockPenBackground.white,
      };
      if (_background == BodockPenBackground.chalkboard &&
          _controller.colorValue == 0xFF1E293B) {
        _controller.colorValue = 0xFFFFFFFF;
      } else if (_background != BodockPenBackground.chalkboard &&
          _controller.colorValue == 0xFFFFFFFF) {
        _controller.colorValue = 0xFF1E293B;
      }
    });
  }

  Future<void> _saveToPrefs({required bool showToast}) async {
    if (_isSaving) return;
    _isSaving = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kBodockPenDockStorageKey,
        _controller.exportAllPagesJson(),
      );
      if (showToast && mounted) {
        _showSnack('판서를 저장했습니다 (${_controller.pageCount}쪽)');
      }
    } catch (_) {
      if (showToast && mounted) {
        _showSnack('판서 저장에 실패했습니다');
      }
    } finally {
      _isSaving = false;
    }
  }

  Future<void> _loadFromPrefs({required bool showNotFoundMessage}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kBodockPenDockStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        if (showNotFoundMessage && mounted) {
          _showSnack('저장된 판서가 없습니다');
        }
        return;
      }
      _controller.importJson(raw);
      _lastStrokeCount = _controller.strokes.length;
      _lastPageCount = _controller.pageCount;
      if (showNotFoundMessage && mounted) {
        _showSnack('저장된 판서를 불러왔습니다 (${_controller.pageCount}쪽)');
      }
    } catch (_) {
      if (showNotFoundMessage && mounted) {
        _showSnack('저장된 판서를 불러오지 못했습니다');
      }
    }
  }

  void _showSnack(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  String _backgroundLabel(BodockPenBackground bg) => switch (bg) {
        BodockPenBackground.white => '흰색',
        BodockPenBackground.grid => '모눈',
        BodockPenBackground.chalkboard => '칠판',
      };

  Color _backgroundFillColor(BodockPenBackground bg) => switch (bg) {
        BodockPenBackground.white => const Color(0xFFFFFFFF),
        BodockPenBackground.grid => const Color(0xFFFAFAFC),
        BodockPenBackground.chalkboard => const Color(0xFF14352A),
      };

  Widget _toolButton({
    required Key key,
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool active = false,
    String? label,
  }) {
    final enabled = onPressed != null;
    final bg = active
        ? BodockSurfaceTokens.accentSoft
        : Colors.transparent;
    final fg = active
        ? BodockSurfaceTokens.accent
        : (enabled
            ? BodockSurfaceTokens.textPrimary
            : BodockSurfaceTokens.textSecondary);

    return Tooltip(
      message: tooltip,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(12),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 22, color: fg),
                  if (label != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: TextStyle(
                        color: fg,
                        fontSize: 10.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    final currentPage = _controller.currentPage + 1;
    final pageCount = _controller.pageCount;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        color: BodockSurfaceTokens.surface,
        border: Border(
          bottom: BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _toolButton(
            key: const Key('pendock_tool_pen'),
            icon: Icons.edit_rounded,
            tooltip: '펜',
            label: '펜',
            active: _tool == BodockPenTool.pen,
            onPressed: () => _selectTool(BodockPenTool.pen),
          ),
          _toolButton(
            key: const Key('pendock_tool_highlighter'),
            icon: Icons.border_color_rounded,
            tooltip: '형광펜',
            label: '형광펜',
            active: _tool == BodockPenTool.highlighter,
            onPressed: () => _selectTool(BodockPenTool.highlighter),
          ),
          _toolButton(
            key: const Key('pendock_tool_eraser'),
            icon: Icons.auto_fix_normal_rounded,
            tooltip: '부분지우개',
            label: '지우개',
            active: _tool == BodockPenTool.partialEraser,
            onPressed: () => _selectTool(BodockPenTool.partialEraser),
          ),
          _toolButton(
            key: const Key('pendock_tool_clear'),
            icon: Icons.delete_sweep_rounded,
            tooltip: '전체지우기',
            label: '지우기',
            onPressed: _controller.strokes.isEmpty ? null : _controller.clear,
          ),
          _toolButton(
            key: const Key('pendock_tool_undo'),
            icon: Icons.undo_rounded,
            tooltip: '실행 취소',
            label: '취소',
            onPressed: _controller.canUndo ? _controller.undo : null,
          ),
          _toolButton(
            key: const Key('pendock_tool_redo'),
            icon: Icons.redo_rounded,
            tooltip: '다시 실행',
            label: '다시',
            onPressed: _controller.canRedo ? _controller.redo : null,
          ),
          const SizedBox(width: 4),
          // 8-color palette
          for (var i = 0; i < BodockPenDockView.paletteColors.length; i++)
            _buildColorSwatch(i, BodockPenDockView.paletteColors[i]),
          const SizedBox(width: 4),
          // 3 stroke widths
          for (var i = 0; i < BodockPenDockView.strokeWidths.length; i++)
            _buildWidthButton(i, BodockPenDockView.strokeWidths[i]),
          const SizedBox(width: 4),
          // Background toggle (white / grid / chalkboard)
          _toolButton(
            key: const Key('pendock_bg_toggle'),
            icon: switch (_background) {
              BodockPenBackground.white => Icons.crop_square_rounded,
              BodockPenBackground.grid => Icons.grid_on_rounded,
              BodockPenBackground.chalkboard => Icons.dashboard_rounded,
            },
            tooltip: '배경 전환 (흰색/모눈/칠판)',
            label: _backgroundLabel(_background),
            onPressed: _cycleBackground,
          ),
          // Page navigation
          _toolButton(
            key: const Key('pendock_page_prev'),
            icon: Icons.chevron_left_rounded,
            tooltip: '이전 페이지',
            onPressed: _controller.currentPage > 0
                ? () => _controller.setPage(_controller.currentPage - 1)
                : null,
          ),
          Container(
            key: const Key('pendock_page_indicator'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: BodockSurfaceTokens.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: BodockSurfaceTokens.outline),
            ),
            child: Text(
              '$currentPage/$pageCount',
              style: const TextStyle(
                color: BodockSurfaceTokens.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          _toolButton(
            key: const Key('pendock_page_next'),
            icon: Icons.chevron_right_rounded,
            tooltip: '다음 페이지',
            onPressed: _controller.currentPage < pageCount - 1
                ? () => _controller.setPage(_controller.currentPage + 1)
                : null,
          ),
          _toolButton(
            key: const Key('pendock_page_add'),
            icon: Icons.note_add_rounded,
            tooltip: '페이지 추가',
            label: '추가',
            onPressed: _controller.addPage,
          ),
          // Save / Load
          _toolButton(
            key: const Key('pendock_save'),
            icon: Icons.save_rounded,
            tooltip: '저장',
            label: '저장',
            onPressed: () => unawaited(_saveToPrefs(showToast: true)),
          ),
          _toolButton(
            key: const Key('pendock_load'),
            icon: Icons.folder_open_rounded,
            tooltip: '불러오기',
            label: '불러오기',
            onPressed: () => unawaited(_loadFromPrefs(showNotFoundMessage: true)),
          ),
        ],
      ),
    );
  }

  Widget _buildColorSwatch(int index, Color color) {
    final selected = _controller.colorValue == color.toARGB32() &&
        _tool != BodockPenTool.partialEraser;
    return Tooltip(
      message: '색상 ${index + 1}',
      child: SizedBox(
        width: 44,
        height: 56,
        child: InkWell(
          key: Key('pendock_color_$index'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _selectColor(color),
          child: Center(
            child: Container(
              width: selected ? 26 : 22,
              height: selected ? 26 : 22,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? BodockSurfaceTokens.accent
                      : BodockSurfaceTokens.outline,
                  width: selected ? 2.5 : 1.2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWidthButton(int index, double width) {
    final selected = (_controller.strokeWidth - width).abs() < 0.01;
    final dotSize = 6.0 + index * 5.0;
    return Tooltip(
      message: '굵기 ${index + 1}단계',
      child: SizedBox(
        width: 48,
        height: 56,
        child: Material(
          color: selected ? BodockSurfaceTokens.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: Key('pendock_width_$index'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => _selectWidth(width),
            child: Center(
              child: Container(
                width: dotSize,
                height: dotSize,
                decoration: BoxDecoration(
                  color: selected
                      ? BodockSurfaceTokens.accent
                      : BodockSurfaceTokens.textPrimary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = _backgroundFillColor(_background);
    return Column(
      children: [
        _buildToolbar(),
        Expanded(
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: bgColor),
                if (_background == BodockPenBackground.grid)
                  const IgnorePointer(
                    child: CustomPaint(
                      painter: _BodockPenGridPainter(),
                    ),
                  ),
                BodockNativePenEngine(
                  key: const Key('pendock_canvas'),
                  controller: _controller,
                  backgroundColor: Colors.transparent,
                ),
                Positioned(
                  right: 16,
                  bottom: 14,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${_backgroundLabel(_background)} · ${_controller.currentPage + 1}/${_controller.pageCount}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _BodockPenGridPainter extends CustomPainter {
  const _BodockPenGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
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
  }

  @override
  bool shouldRepaint(covariant _BodockPenGridPainter oldDelegate) => false;
}
