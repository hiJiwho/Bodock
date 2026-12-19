import 'dart:async';
import 'dart:math' as math;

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
  lined,
  chalkboard,
}

/// Active drawing tool in [BodockPenDockView].
enum BodockPenTool {
  pen,
  highlighter,
  partialEraser,
}

/// Native Flutter PenDock canvas & Boardest-parity grouped capsule toolbar
/// built directly on [BodockNativePenEngine] and [BodockPenController].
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

  static const List<String> paletteNames = <String>[
    '검정',
    '흰색',
    '빨강',
    '주황',
    '노랑',
    '초록',
    '파랑',
    '보라',
  ];

  static const List<double> strokeWidths = <double>[3.0, 6.0, 12.0];
  static const List<String> strokeWidthLabels = <String>['얇게', '보통', '굵게'];

  @override
  State<BodockPenDockView> createState() => _BodockPenDockViewState();
}

class _BodockPenDockViewState extends State<BodockPenDockView> {
  late BodockPenController _controller;
  late bool _ownsController;

  BodockPenBackground _background = BodockPenBackground.chalkboard;
  BodockPenTool _tool = BodockPenTool.pen;
  Timer? _autoSaveTimer;
  bool _hadActiveStroke = false;
  int _lastStrokeCount = 0;
  int _lastPageCount = 1;
  bool _isSaving = false;
  String? _inlineToastMessage;
  Timer? _inlineToastTimer;
  final ValueNotifier<Size> _canvasSizeNotifier = ValueNotifier<Size>(Size.zero);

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
  void didUpdateWidget(covariant BodockPenDockView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _controller.removeListener(_onControllerChanged);
      if (_ownsController) {
        _controller.dispose();
      }
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? BodockPenController();
      _controller.highlighterWidthMultiplier = 4.0;
      _controller.highlighterAlpha = 0x66;
      _lastStrokeCount = _controller.strokes.length;
      _lastPageCount = _controller.pageCount;
      _controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _inlineToastTimer?.cancel();
    _controller.removeListener(_onControllerChanged);
    _canvasSizeNotifier.dispose();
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
    final structureChanged = !isDrawing &&
        (currentCount != _lastStrokeCount || pageCount != _lastPageCount);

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
        BodockPenBackground.grid => BodockPenBackground.lined,
        BodockPenBackground.lined => BodockPenBackground.chalkboard,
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
    if (showToast) {
      _autoSaveTimer?.cancel();
    }
    if (_isSaving) {
      if (showToast && mounted) {
        _showSnack('판서를 저장했습니다 (${_controller.pageCount}쪽)');
      }
      return;
    }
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
    if (messenger != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      return;
    }
    // Fallback inline toast when hosted outside a ScaffoldMessenger.
    _inlineToastTimer?.cancel();
    setState(() => _inlineToastMessage = message);
    _inlineToastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _inlineToastMessage = null);
      }
    });
  }

  String _backgroundLabel(BodockPenBackground bg) => switch (bg) {
        BodockPenBackground.white => '흰색',
        BodockPenBackground.grid => '모눈',
        BodockPenBackground.lined => '줄노트',
        BodockPenBackground.chalkboard => '칠판',
      };

  String _toolLabel(BodockPenTool tool) => switch (tool) {
        BodockPenTool.pen => '펜',
        BodockPenTool.highlighter => '형광펜',
        BodockPenTool.partialEraser => '지우개',
      };

  Color _backgroundFillColor(BodockPenBackground bg) => switch (bg) {
        BodockPenBackground.white => const Color(0xFFFFFFFF),
        BodockPenBackground.grid => const Color(0xFFFAFAFC),
        BodockPenBackground.lined => const Color(0xFFFFFDF7),
        BodockPenBackground.chalkboard => const Color(0xFF14352A),
      };

  Widget _toolbarGroup(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: BodockSurfaceTokens.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockSurfaceTokens.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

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
        ? BodockSurfaceTokens.accent.withValues(alpha: 0.18)
        : Colors.transparent;
    final fg = active
        ? BodockSurfaceTokens.accent
        : (enabled
            ? BodockSurfaceTokens.textPrimary
            : BodockSurfaceTokens.textSecondary.withValues(alpha: 0.55));

    return Tooltip(
      message: tooltip,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 48, minHeight: 50),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: active
                  ? BodockSurfaceTokens.accent.withValues(alpha: 0.6)
                  : Colors.transparent,
            ),
          ),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(10),
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: fg),
                  if (label != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: TextStyle(
                        color: fg,
                        fontSize: 10.5,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: BodockSurfaceTokens.surface,
        border: Border(
          bottom: BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // 1. Drawing tools group
          _toolbarGroup([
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
          ]),

          // 2. Undo / Redo / Clear group
          _toolbarGroup([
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
            _toolButton(
              key: const Key('pendock_tool_clear'),
              icon: Icons.delete_sweep_rounded,
              tooltip: '현재 페이지 전체 지우기',
              label: '지우기',
              onPressed: _controller.strokes.isEmpty ? null : _controller.clear,
            ),
          ]),

          // 3. 8-color palette group
          _toolbarGroup([
            for (var i = 0; i < BodockPenDockView.paletteColors.length; i++)
              _buildColorSwatch(i, BodockPenDockView.paletteColors[i]),
          ]),

          // 4. 3 stroke widths group
          _toolbarGroup([
            for (var i = 0; i < BodockPenDockView.strokeWidths.length; i++)
              _buildWidthButton(i, BodockPenDockView.strokeWidths[i]),
          ]),

          // 5. Background & Page navigation group
          _toolbarGroup([
            _toolButton(
              key: const Key('pendock_bg_toggle'),
              icon: switch (_background) {
                BodockPenBackground.white => Icons.crop_square_rounded,
                BodockPenBackground.grid => Icons.grid_on_rounded,
                BodockPenBackground.lined => Icons.format_align_justify_rounded,
                BodockPenBackground.chalkboard => Icons.dashboard_rounded,
              },
              tooltip: '배경 전환 (흰색/모눈/줄노트/칠판)',
              label: _backgroundLabel(_background),
              onPressed: _cycleBackground,
            ),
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
                color: BodockSurfaceTokens.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BodockSurfaceTokens.outline),
              ),
              child: Text(
                '$currentPage/$pageCount',
                style: const TextStyle(
                  color: BodockSurfaceTokens.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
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
          ]),

          // 6. Save / Load group
          _toolbarGroup([
            _toolButton(
              key: const Key('pendock_save'),
              icon: Icons.save_rounded,
              tooltip: '판서 저장',
              label: '저장',
              onPressed: () => unawaited(_saveToPrefs(showToast: true)),
            ),
            _toolButton(
              key: const Key('pendock_load'),
              icon: Icons.folder_open_rounded,
              tooltip: '저장된 판서 불러오기',
              label: '불러오기',
              onPressed: () =>
                  unawaited(_loadFromPrefs(showNotFoundMessage: true)),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildColorSwatch(int index, Color color) {
    final selected = _controller.colorValue == color.toARGB32() &&
        _tool != BodockPenTool.partialEraser;
    final name = index < BodockPenDockView.paletteNames.length
        ? BodockPenDockView.paletteNames[index]
        : '색상 ${index + 1}';
    return Tooltip(
      message: name,
      child: SizedBox(
        width: 44,
        height: 50,
        child: InkWell(
          key: Key('pendock_color_$index'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => _selectColor(color),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: selected ? 26 : 21,
              height: selected ? 26 : 21,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? BodockSurfaceTokens.accent
                      : BodockSurfaceTokens.outline,
                  width: selected ? 2.6 : 1.2,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color:
                              BodockSurfaceTokens.accent.withValues(alpha: 0.4),
                          blurRadius: 6,
                        ),
                      ]
                    : null,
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
    final label = index < BodockPenDockView.strokeWidthLabels.length
        ? BodockPenDockView.strokeWidthLabels[index]
        : '${index + 1}단계';
    return Tooltip(
      message: '굵기 $label (${width.toInt()}px)',
      child: SizedBox(
        width: 46,
        height: 50,
        child: Material(
          color: selected
              ? BodockSurfaceTokens.accent.withValues(alpha: 0.18)
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected
                  ? BodockSurfaceTokens.accent.withValues(alpha: 0.6)
                  : Colors.transparent,
            ),
          ),
          child: InkWell(
            key: Key('pendock_width_$index'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _selectWidth(width),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  height: 20,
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
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    color: selected
                        ? BodockSurfaceTokens.accent
                        : BodockSurfaceTokens.textSecondary,
                    fontSize: 9.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageThumbBar(Color bgColor) {
    final pageCount = _controller.pageCount;
    final currentPage = _controller.currentPage;
    return Container(
      key: const Key('pendock_page_thumb_bar'),
      height: 86,
      decoration: const BoxDecoration(
        color: BodockSurfaceTokens.surface,
        border: Border(
          top: BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
      child: ValueListenableBuilder<Size>(
        valueListenable: _canvasSizeNotifier,
        builder: (context, canvasSize, _) {
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            itemCount: pageCount + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (index == pageCount) {
                return Tooltip(
                  message: '페이지 추가',
                  child: Material(
                    color: BodockSurfaceTokens.surfaceAlt,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: const BorderSide(
                        color: BodockSurfaceTokens.outline,
                      ),
                    ),
                    child: InkWell(
                      key: const Key('pendock_page_thumb_add'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: _controller.addPage,
                      child: const SizedBox(
                        width: 86,
                        height: 68,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 20,
                              color: BodockSurfaceTokens.accent,
                            ),
                            SizedBox(height: 2),
                            Text(
                              '페이지 추가',
                              style: TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }

              final isActive = index == currentPage;
              final pageStrokes = _controller.strokesOfPage(index);
              return SizedBox(
                width: 98,
                height: 68,
                child: Material(
                  color: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: isActive
                          ? BodockSurfaceTokens.accent
                          : BodockSurfaceTokens.outline,
                      width: isActive ? 2.2 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      InkWell(
                        key: Key('pendock_page_thumb_$index'),
                        onTap: () => _controller.setPage(index),
                        child: CustomPaint(
                          painter: _BodockPenThumbPainter(
                            strokes: pageStrokes,
                            backgroundColor: bgColor,
                            canvasSize: canvasSize,
                            highlighterAlpha: _controller.highlighterAlpha,
                          ),
                          size: Size.infinite,
                        ),
                      ),
                      Positioned(
                        left: 5,
                        bottom: 4,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? BodockSurfaceTokens.accent
                                  : BodockSurfaceTokens.bg
                                      .withValues(alpha: 0.78),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${index + 1}',
                              style: TextStyle(
                                color: isActive
                                    ? BodockSurfaceTokens.onAccent
                                    : BodockSurfaceTokens.textPrimary,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (isActive && pageCount > 1)
                        Positioned(
                          right: 3,
                          top: 3,
                          child: Tooltip(
                            message: '현재 페이지 삭제',
                            child: Material(
                              color: BodockSurfaceTokens.bg
                                  .withValues(alpha: 0.85),
                              shape: const CircleBorder(),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                key: Key('pendock_page_delete_$index'),
                                onTap: () => _controller.removePage(index),
                                child: const Padding(
                                  padding: EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 13,
                                    color: BodockSurfaceTokens.danger,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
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
          child: LayoutBuilder(
            builder: (context, constraints) {
              final measured = constraints.biggest;
              if (measured.width > 0 &&
                  measured.height > 0 &&
                  measured != _canvasSizeNotifier.value) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _canvasSizeNotifier.value != measured) {
                    _canvasSizeNotifier.value = measured;
                  }
                });
              }
              return ClipRect(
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
                    if (_background == BodockPenBackground.lined)
                      const IgnorePointer(
                        child: CustomPaint(
                          painter: _BodockPenLinedPainter(),
                        ),
                      ),
                    BodockNativePenEngine(
                      key: const Key('pendock_canvas'),
                      controller: _controller,
                      backgroundColor: Colors.transparent,
                    ),
                    if (_inlineToastMessage != null)
                      Positioned(
                        left: 16,
                        bottom: 14,
                        child: IgnorePointer(
                          child: Container(
                            key: const Key('pendock_inline_toast'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: BodockSurfaceTokens.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: BodockSurfaceTokens.accent
                                    .withValues(alpha: 0.55),
                              ),
                            ),
                            child: Text(
                              _inlineToastMessage!,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      right: 16,
                      bottom: 14,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color:
                                BodockSurfaceTokens.bg.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: BodockSurfaceTokens.outline,
                            ),
                          ),
                          child: Text(
                            '${_toolLabel(_tool)} · ${_backgroundLabel(_background)} · ${_controller.currentPage + 1}/${_controller.pageCount}',
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        _buildPageThumbBar(bgColor),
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

class _BodockPenLinedPainter extends CustomPainter {
  const _BodockPenLinedPainter();

  @override
  void paint(Canvas canvas, Size size) {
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

  @override
  bool shouldRepaint(covariant _BodockPenLinedPainter oldDelegate) => false;
}

class _BodockPenThumbPainter extends CustomPainter {
  const _BodockPenThumbPainter({
    required this.strokes,
    required this.backgroundColor,
    required this.canvasSize,
    this.highlighterAlpha = 0x66,
  });

  final List<BodockPenStroke> strokes;
  final Color backgroundColor;
  final Size canvasSize;
  final int highlighterAlpha;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = backgroundColor,
    );
    if (strokes.isEmpty || size.width <= 0 || size.height <= 0) return;

    double srcW = canvasSize.width;
    double srcH = canvasSize.height;
    if (srcW <= 1 || srcH <= 1) {
      double maxX = 100;
      double maxY = 100;
      for (final s in strokes) {
        for (final pt in s.points) {
          if (pt.dx > maxX) maxX = pt.dx;
          if (pt.dy > maxY) maxY = pt.dy;
        }
      }
      srcW = maxX + 16;
      srcH = maxY + 16;
    }

    const pad = 4.0;
    final availW = math.max(1.0, size.width - pad * 2);
    final availH = math.max(1.0, size.height - pad * 2);
    final scale = math.min(availW / srcW, availH / srcH);
    final offsetX = pad + (availW - srcW * scale) / 2;
    final offsetY = pad + (availH - srcH * scale) / 2;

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
      final scaledWidth = (stroke.strokeWidth * scale).clamp(0.8, 6.0);
      final paint = Paint()
        ..color = effectiveColor
        ..blendMode = stroke.isEraser ? BlendMode.clear : BlendMode.srcOver
        ..strokeWidth = scaledWidth
        ..strokeCap = stroke.isHighlighter ? StrokeCap.square : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      if (pts.length == 1) {
        final p = Offset(
          offsetX + pts.first.dx * scale,
          offsetY + pts.first.dy * scale,
        );
        canvas.drawCircle(
          p,
          math.max(0.8, scaledWidth / 2),
          paint..style = PaintingStyle.fill,
        );
        continue;
      }

      final path = Path()
        ..moveTo(offsetX + pts.first.dx * scale, offsetY + pts.first.dy * scale);
      for (var i = 1; i < pts.length; i++) {
        final prev = pts[i - 1];
        final curr = pts[i];
        final px = offsetX + prev.dx * scale;
        final py = offsetY + prev.dy * scale;
        final mx = offsetX + ((prev.dx + curr.dx) / 2) * scale;
        final my = offsetY + ((prev.dy + curr.dy) / 2) * scale;
        path.quadraticBezierTo(px, py, mx, my);
      }
      final last = pts.last;
      path.lineTo(offsetX + last.dx * scale, offsetY + last.dy * scale);
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BodockPenThumbPainter oldDelegate) {
    return oldDelegate.strokes != strokes ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.canvasSize != canvasSize ||
        oldDelegate.highlighterAlpha != highlighterAlpha;
  }
}
