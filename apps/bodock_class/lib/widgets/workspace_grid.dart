import 'dart:math' as math;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../services/wallpaper_luminance_service.dart';
import '../theme/aosp_theme.dart';
import 'launcher_icon.dart';
import 'web_widget_card.dart';

typedef DragPreviewCallback = void Function(
  LauncherItem item,
  int screenId,
  int pixelX,
  int pixelY,
);

typedef DragCommitCallback = void Function(
  LauncherItem item,
  int screenId,
  int pixelX,
  int pixelY,
);

typedef DropOnItemCallback = void Function(
  LauncherItem targetItem,
  LauncherItem draggedItem,
);

/// Authentic AOSP CellLayout workspace page backed by verbatim
/// GridOccupancy + ReorderAlgorithm + CellPosMapper.
class WorkspaceGrid extends StatefulWidget {
  const WorkspaceGrid({
    super.key,
    required this.screenId,
    required this.countX,
    required this.countY,
    required this.engineCellWidth,
    required this.engineCellHeight,
    required this.items,
    required this.settings,
    required this.previewResult,
    required this.activeDraggedId,
    required this.resizingItemId,
    required this.onTapItem,
    required this.onItemSecondaryTap,
    required this.onResizeDelta,
    required this.onExitResize,
    required this.onEmptySpaceMenu,
    required this.onDragStart,
    required this.onDragPreview,
    required this.onDragCommit,
    required this.onDropOnItem,
    required this.onDragEnd,
    this.onTapFolderWithRect,
    this.isVerticalBarLayout = false,
    this.landscapeQsbTrailing,
    this.isSpringLoaded = false,
    this.showNotificationDots = true,
    this.now,
    this.gridKey,
    this.externalHoverCell,
    this.externalHoverTargetId,
    this.manager,
    this.wallpaperStyle,
  });

  final int screenId;
  final int countX;
  final int countY;
  final int engineCellWidth;
  final int engineCellHeight;
  final List<LauncherItem> items;
  final LauncherVisualSettings settings;
  final ReorderPreviewResult? previewResult;
  final int? activeDraggedId;
  final int? resizingItemId;
  final ValueChanged<LauncherItem> onTapItem;
  final void Function(LauncherItem folder, Rect originRect)?
      onTapFolderWithRect;
  final void Function(LauncherItem item, Offset globalPos) onItemSecondaryTap;
  final void Function(LauncherItem item, int deltaX, int deltaY) onResizeDelta;
  final VoidCallback onExitResize;
  final ValueChanged<Offset> onEmptySpaceMenu;
  final ValueChanged<LauncherItem> onDragStart;
  final DragPreviewCallback onDragPreview;
  final DragCommitCallback onDragCommit;
  final DropOnItemCallback onDropOnItem;
  final VoidCallback onDragEnd;
  final bool isVerticalBarLayout;
  final Widget? landscapeQsbTrailing;
  final bool isSpringLoaded;
  final bool showNotificationDots;
  final DateTime? now;
  final GlobalKey? gridKey;
  final ({int cellX, int cellY, int spanX, int spanY})? externalHoverCell;
  final int? externalHoverTargetId;
  final BodockModuleManager? manager;
  final WallpaperAdaptiveStyle? wallpaperStyle;

  @override
  State<WorkspaceGrid> createState() => _WorkspaceGridState();
}

class _WorkspaceGridState extends State<WorkspaceGrid> {
  int? _folderHoverTargetId;
  Offset? _lastPointerDownPos;
  Offset? _dragStartPos;
  Offset? _dragCurrentPos;
  bool _dragMovedSignificantly = false;
  bool _isLocalWorkspaceDrag = false;

  static const double _aospPreDragThreshold = 16.0;

  /// Balanced DPI scale derived from the workspace viewport size so phone,
  /// tablet, laptop (1280x800), FHD (1920x1080), and QHD (2560x1440) all
  /// maintain crisp, well-proportioned cells, icons, and labels.
  double _computeBalancedScale(Size viewport) {
    final w = viewport.width;
    final h = viewport.height;
    if (w <= 0 || h <= 0) return 1.0;

    if (w < 600) {
      return (w / 412.0).clamp(0.86, 1.05);
    }
    final scaleW = w / 1280.0;
    final scaleH = h / 800.0;
    return math.min(scaleW, scaleH).clamp(0.85, 1.32);
  }

  double _gapXForScale(double scale) =>
      (widget.isVerticalBarLayout ? 18.0 : 10.0) * scale;
  double _gapYForScale(double scale) =>
      (widget.isVerticalBarLayout ? 12.0 : 10.0) * scale;

  bool _canCombineIntoFolder(LauncherItem dragged, LauncherItem target) {
    if (dragged.id == target.id) return false;
    if (dragged.isWidget || dragged.isFolder) return false;
    if (target.isWidget) return false;
    return true;
  }

  LauncherItem? _findFolderTargetAt(
    Offset localCenter,
    double cellW,
    double cellH,
    double gapX,
    double gapY,
    LauncherItem dragged,
  ) {
    for (final candidate in widget.items) {
      if (!_canCombineIntoFolder(dragged, candidate)) continue;
      final left = candidate.cellX * (cellW + gapX);
      final top = candidate.cellY * (cellH + gapY);
      final center = Offset(left + cellW / 2, top + cellH / 2);
      final dx = (localCenter.dx - center.dx).abs();
      final dy = (localCenter.dy - center.dy).abs();
      // AOSP folder-creation zone: inner ~76% of the target icon cell.
      if (dx <= cellW * 0.38 && dy <= cellH * 0.38) {
        return candidate;
      }
    }
    return null;
  }

  int _toEnginePixelX(double localX, double gridWidth) {
    final totalEngineWidth =
        widget.countX * widget.engineCellWidth + (widget.countX - 1) * 8;
    final ratio = (localX / gridWidth).clamp(0.0, 1.0);
    return (ratio * totalEngineWidth).round();
  }

  int _toEnginePixelY(double localY, double gridHeight) {
    final totalEngineHeight =
        widget.countY * widget.engineCellHeight + (widget.countY - 1) * 8;
    final ratio = (localY / gridHeight).clamp(0.0, 1.0);
    return (ratio * totalEngineHeight).round();
  }

  @override
  Widget build(BuildContext context) {
    final springActive =
        widget.isSpringLoaded || widget.activeDraggedId != null;

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final scale = _computeBalancedScale(outerConstraints.biggest);
        final layoutPadding = (widget.isVerticalBarLayout
                ? AospThemeTokens.landscapeCellLayoutPadding
                : AospThemeTokens.cellLayoutPadding) *
            scale;

        return AnimatedScale(
          scale: springActive ? AospThemeTokens.springLoadedScale : 1.0,
          alignment: Alignment.bottomCenter,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: EdgeInsets.all(layoutPadding),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24 * scale),
              color: springActive
                  ? AospThemeTokens.springLoadedPanelColor
                      .withValues(alpha: 0.20)
                  : Colors.transparent,
              border: springActive
                  ? Border.all(
                      color: Colors.white.withValues(alpha: 0.85),
                      width: 2 * scale,
                    )
                  : null,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final gridWidth = constraints.maxWidth;
                final gridHeight = constraints.maxHeight;
                final gapX = _gapXForScale(scale);
                final gapY = _gapYForScale(scale);
                final cellW = ((gridWidth - (gapX * (widget.countX - 1))) /
                        widget.countX)
                    .clamp(44.0, double.infinity);
                final cellH = ((gridHeight - (gapY * (widget.countY - 1))) /
                        widget.countY)
                    .clamp(56.0, double.infinity);

                // Sort items so any currently resizing item renders on top
                // of sibling widgets and icons.
                final orderedItems = List<LauncherItem>.from(widget.items);
                if (widget.resizingItemId != null) {
                  orderedItems.sort((a, b) {
                    final aResizing = a.id == widget.resizingItemId ? 1 : 0;
                    final bResizing = b.id == widget.resizingItemId ? 1 : 0;
                    return aResizing.compareTo(bResizing);
                  });
                }

                return GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: widget.resizingItemId != null
                      ? widget.onExitResize
                      : null,
                  onLongPressStart: (details) =>
                      widget.onEmptySpaceMenu(details.globalPosition),
                  onSecondaryTapDown: (details) =>
                      widget.onEmptySpaceMenu(details.globalPosition),
                  child: DragTarget<LauncherItem>(
                    onLeave: (_) {
                      if (_folderHoverTargetId != null) {
                        setState(() => _folderHoverTargetId = null);
                      }
                    },
                    onMove: (details) {
                      if (_isLocalWorkspaceDrag && !_dragMovedSignificantly) {
                        return;
                      }
                      final box = context.findRenderObject() as RenderBox?;
                      if (box == null) return;
                      final itemW = details.data.spanX * cellW +
                          (details.data.spanX - 1) * gapX;
                      final itemH = details.data.spanY * cellH +
                          (details.data.spanY - 1) * gapY;
                      final localCenter = _dragCurrentPos != null
                          ? box.globalToLocal(_dragCurrentPos!)
                          : (box.globalToLocal(details.offset) +
                              Offset(itemW / 2, itemH / 2));

                      final folderTarget = _findFolderTargetAt(
                        localCenter,
                        cellW,
                        cellH,
                        gapX,
                        gapY,
                        details.data,
                      );
                      if (folderTarget != null) {
                        if (_folderHoverTargetId != folderTarget.id) {
                          setState(
                              () => _folderHoverTargetId = folderTarget.id);
                        }
                        return;
                      }
                      if (_folderHoverTargetId != null) {
                        setState(() => _folderHoverTargetId = null);
                      }

                      final enginePx =
                          _toEnginePixelX(localCenter.dx, gridWidth);
                      final enginePy =
                          _toEnginePixelY(localCenter.dy, gridHeight);
                      widget.onDragPreview(
                        details.data,
                        widget.screenId,
                        enginePx,
                        enginePy,
                      );
                    },
                    onAcceptWithDetails: (details) {
                      if (_isLocalWorkspaceDrag && !_dragMovedSignificantly) {
                        return;
                      }
                      final box = context.findRenderObject() as RenderBox?;
                      if (box == null) return;
                      final itemW = details.data.spanX * cellW +
                          (details.data.spanX - 1) * gapX;
                      final itemH = details.data.spanY * cellH +
                          (details.data.spanY - 1) * gapY;
                      final localCenter = _dragCurrentPos != null
                          ? box.globalToLocal(_dragCurrentPos!)
                          : (box.globalToLocal(details.offset) +
                              Offset(itemW / 2, itemH / 2));

                      final folderTarget = _findFolderTargetAt(
                        localCenter,
                        cellW,
                        cellH,
                        gapX,
                        gapY,
                        details.data,
                      );
                      setState(() => _folderHoverTargetId = null);
                      if (folderTarget != null) {
                        widget.onDropOnItem(folderTarget, details.data);
                        return;
                      }

                      final enginePx =
                          _toEnginePixelX(localCenter.dx, gridWidth);
                      final enginePy =
                          _toEnginePixelY(localCenter.dy, gridHeight);
                      widget.onDragCommit(
                        details.data,
                        widget.screenId,
                        enginePx,
                        enginePy,
                      );
                    },
                    builder: (context, candidateData, rejectedData) {
                      final showReorderOutline = candidateData.isNotEmpty &&
                          _folderHoverTargetId == null &&
                          widget.previewResult != null &&
                          widget.previewResult!.isSolution;

                      final externalCell = widget.externalHoverCell;
                      final showExternalOutline = externalCell != null &&
                          widget.externalHoverTargetId == null;

                      return SizedBox.expand(
                        key: widget.gridKey,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            if (showReorderOutline)
                              _buildDropOutline(
                                cellX: widget.previewResult!.targetCellX,
                                cellY: widget.previewResult!.targetCellY,
                                spanX: widget.previewResult!.targetSpanX,
                                spanY: widget.previewResult!.targetSpanY,
                                cellW: cellW,
                                cellH: cellH,
                                gapX: gapX,
                                gapY: gapY,
                                scale: scale,
                              ),
                            if (showExternalOutline)
                              _buildDropOutline(
                                cellX: externalCell.cellX,
                                cellY: externalCell.cellY,
                                spanX: externalCell.spanX,
                                spanY: externalCell.spanY,
                                cellW: cellW,
                                cellH: cellH,
                                gapX: gapX,
                                gapY: gapY,
                                scale: scale,
                              ),
                            for (final item in orderedItems)
                              _buildPositionedItem(
                                item,
                                cellW: cellW,
                                cellH: cellH,
                                gapX: gapX,
                                gapY: gapY,
                                scale: scale,
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildDropOutline({
    required int cellX,
    required int cellY,
    required int spanX,
    required int spanY,
    required double cellW,
    required double cellH,
    required double gapX,
    required double gapY,
    required double scale,
  }) {
    final left = cellX * (cellW + gapX);
    final top = cellY * (cellH + gapY);
    final width = spanX * cellW + ((spanX - 1) * gapX);
    final height = spanY * cellH + ((spanY - 1) * gapY);

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      left: left,
      top: top,
      width: width,
      height: height,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22 * scale),
            color:
                AospThemeTokens.springLoadedPanelColor.withValues(alpha: 0.25),
            border: Border.all(
              color: AospThemeTokens.workspaceAccentLight,
              width: 1.5,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPositionedItem(
    LauncherItem item, {
    required double cellW,
    required double cellH,
    required double gapX,
    required double gapY,
    required double scale,
  }) {
    final usePreview = _folderHoverTargetId == null;
    final previewPlacement =
        usePreview ? widget.previewResult?.placements[item.id] : null;
    final cx = previewPlacement?.cellX ?? item.cellX;
    final cy = previewPlacement?.cellY ?? item.cellY;
    final sx = previewPlacement?.spanX ?? item.spanX;
    final sy = previewPlacement?.spanY ?? item.spanY;

    final left = cx * (cellW + gapX);
    final top = cy * (cellH + gapY);
    final width = sx * cellW + ((sx - 1) * gapX);
    final height = sy * cellH + ((sy - 1) * gapY);

    final isResizing = widget.resizingItemId == item.id;
    final isFolderHover = _folderHoverTargetId == item.id ||
        widget.externalHoverTargetId == item.id;
    final childWidget = _buildTileContent(
      item,
      cellW: cellW,
      cellH: cellH,
      scale: scale,
      isFolderDropTarget: isFolderHover,
    );

    // Pinned Smartspace (At a Glance on Row 0) stays anchored per AOSP CellLayout
    // (lp.canReorder = false) and resizes immediately with viewport changes.
    if (item.isPinnedSmartspace) {
      return Positioned(
        key: ValueKey('workspace_item_${item.id}'),
        left: left,
        top: top,
        width: width,
        height: height,
        child: childWidget,
      );
    }

    // While resizing a widget, render the glowing #00F5D4 4-edge interactive
    // resize frame directly without LongPressDraggable so edge pan drags are
    // silky smooth and never stolen by drag-and-drop.
    if (isResizing && item.isWidget) {
      return AnimatedPositioned(
        key: ValueKey('workspace_item_${item.id}'),
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        left: left,
        top: top,
        width: width,
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: childWidget),
            _WorkspaceResizeOverlay(
              cellWidth: cellW,
              cellHeight: cellH,
              scale: scale,
              onResizeDelta: (dx, dy) => widget.onResizeDelta(item, dx, dy),
              onExitResize: widget.onExitResize,
            ),
          ],
        ),
      );
    }

    return AnimatedPositioned(
      key: ValueKey('workspace_item_${item.id}'),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      left: left,
      top: top,
      width: width,
      height: height,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          _lastPointerDownPos = event.position;
        },
        child: LongPressDraggable<LauncherItem>(
          data: item,
          delay: const Duration(milliseconds: 240),
          onDragStarted: () {
            _dragStartPos = _lastPointerDownPos;
            _dragCurrentPos = _lastPointerDownPos;
            _dragMovedSignificantly = false;
            _isLocalWorkspaceDrag = true;
            widget.onDragStart(item);
          },
          onDragUpdate: (details) {
            _dragStartPos ??= details.globalPosition;
            _dragCurrentPos = details.globalPosition;
            if ((details.globalPosition - _dragStartPos!).distance >=
                _aospPreDragThreshold) {
              _dragMovedSignificantly = true;
            }
          },
          onDragEnd: (details) {
            final showPopup = !_dragMovedSignificantly;
            final anchor = _dragCurrentPos ??
                _lastPointerDownPos ??
                (details.offset + Offset(width / 2, height / 2));
            _isLocalWorkspaceDrag = false;
            _dragMovedSignificantly = false;
            setState(() => _folderHoverTargetId = null);
            widget.onDragEnd();
            if (showPopup) {
              widget.onItemSecondaryTap(item, anchor);
            }
          },
          feedback: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: width,
              height: height,
              child: _buildDragFeedback(
                item,
                cellW: cellW,
                cellH: cellH,
                scale: scale,
              ),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: widget.activeDraggedId == item.id ? 0.0 : 1.0,
            child: childWidget,
          ),
          child: childWidget,
        ),
      ),
    );
  }

  double _resolvedIconSize(double cellW, double cellH, double scale) {
    final maxFromCell = math.min(cellW * 0.60, cellH * 0.54);
    final scaled = (widget.settings.iconSize * scale).clamp(40.0, 66.0);
    return math.min(scaled, maxFromCell).clamp(34.0, 66.0);
  }

  double _resolvedLabelSize(double cellH, double scale) {
    final scaled = (widget.settings.iconTextSize * scale).clamp(11.0, 14.5);
    if (cellH < 78) return math.min(scaled, 11.5);
    return scaled;
  }

  Widget _buildTileContent(
    LauncherItem item, {
    required double cellW,
    required double cellH,
    required double scale,
    required bool isFolderDropTarget,
  }) {
    if (item.isWidget) {
      final card = WebWidgetCard(
        item: item,
        settings: widget.settings,
        // WorkspaceGrid renders the dedicated glowing #00F5D4 resize overlay.
        isResizing: false,
        onOpen: () => widget.onTapItem(item),
        onSecondaryTap: (details) =>
            widget.onItemSecondaryTap(item, details.globalPosition),
        onResizeDelta: (dx, dy) => widget.onResizeDelta(item, dx, dy),
        onExitResize: widget.onExitResize,
        now: widget.now,
        cellWidth: cellW,
        cellHeight: cellH,
        manager: widget.manager,
        wallpaperStyle: widget.wallpaperStyle,
      );
      if (item.isPinnedSmartspace &&
          widget.isVerticalBarLayout &&
          widget.landscapeQsbTrailing != null) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final qsbMaxW =
                (constraints.maxWidth * 0.45).clamp(0.0, 340.0 * scale);
            if (constraints.maxWidth < 360 * scale) {
              return card;
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: card),
                SizedBox(width: 16 * scale),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: qsbMaxW),
                  child: widget.landscapeQsbTrailing!,
                ),
              ],
            );
          },
        );
      }
      return card;
    }

    final drawablePadding = (widget.isVerticalBarLayout
            ? AospThemeTokens.landscapeIconDrawablePadding
            : AospThemeTokens.iconDrawablePadding) *
        scale;
    final iconSize = _resolvedIconSize(cellW, cellH, scale);
    final labelSize = _resolvedLabelSize(cellH, scale);

    return Center(
      child: Builder(
        builder: (iconContext) {
          return LauncherIcon(
            item: item,
            iconSize: iconSize,
            labelFontSize: labelSize,
            drawablePadding: drawablePadding,
            showNotificationDots: widget.showNotificationDots,
            isFolderDropTarget: isFolderDropTarget,
            isDarkSurface: widget.settings.isDarkSurface,
            onTap: () {
              if (item.isFolder && widget.onTapFolderWithRect != null) {
                final box = iconContext.findRenderObject() as RenderBox?;
                if (box != null && box.hasSize) {
                  final rect = box.localToGlobal(Offset.zero) & box.size;
                  widget.onTapFolderWithRect!(item, rect);
                  return;
                }
              }
              widget.onTapItem(item);
            },
            onSecondaryTap: (details) =>
                widget.onItemSecondaryTap(item, details.globalPosition),
          );
        },
      ),
    );
  }

  /// Authentic AOSP DragView feedback:
  /// - App/folder icons: ONLY the circular icon scaled 1.1x with NO label underneath.
  /// - Widgets: clean translucent scaled widget preview.
  Widget _buildDragFeedback(
    LauncherItem item, {
    required double cellW,
    required double cellH,
    required double scale,
  }) {
    if (item.isWidget) {
      return Transform.scale(
        scale: 1.04,
        child: Opacity(
          opacity: 0.92,
          child: WebWidgetCard(
            item: item,
            settings: widget.settings,
            isResizing: false,
            onOpen: () {},
            onSecondaryTap: null,
            onResizeDelta: (_, _) {},
            onExitResize: () {},
            now: widget.now,
            cellWidth: cellW,
            cellHeight: cellH,
            manager: widget.manager,
            wallpaperStyle: widget.wallpaperStyle,
          ),
        ),
      );
    }

    return Center(
      child: Transform.scale(
        scale: 1.10,
        child: Opacity(
          opacity: 0.94,
          child: LauncherIcon(
            item: item,
            showLabel: false,
            iconSize: _resolvedIconSize(cellW, cellH, scale),
            showNotificationDots: false,
            isDarkSurface: widget.settings.isDarkSurface,
            onTap: () {},
          ),
        ),
      ),
    );
  }
}

/// Interactive glowing `#00F5D4` 4-edge widget resize frame with smooth
/// per-cell drag accumulation on left, right, top, and bottom handles plus
/// a compact "완료" button.
class _WorkspaceResizeOverlay extends StatefulWidget {
  const _WorkspaceResizeOverlay({
    required this.cellWidth,
    required this.cellHeight,
    required this.scale,
    required this.onResizeDelta,
    required this.onExitResize,
  });

  final double cellWidth;
  final double cellHeight;
  final double scale;
  final void Function(int deltaX, int deltaY) onResizeDelta;
  final VoidCallback onExitResize;

  @override
  State<_WorkspaceResizeOverlay> createState() =>
      _WorkspaceResizeOverlayState();
}

class _WorkspaceResizeOverlayState extends State<_WorkspaceResizeOverlay> {
  static const Color _glowAccent = Color(0xFF00F5D4);
  static const Color _darkRing = Color(0xFF04241F);

  double _accumX = 0.0;
  double _accumY = 0.0;

  void _onEdgeDragUpdate(
    Offset delta, {
    required bool horizontal,
    required int sign,
  }) {
    if (horizontal) {
      _accumX += delta.dx * sign;
      final stepThreshold = (widget.cellWidth * 0.55).clamp(28.0, 140.0);
      while (_accumX.abs() >= stepThreshold) {
        final step = _accumX > 0 ? 1 : -1;
        _accumX -= step * stepThreshold;
        widget.onResizeDelta(step, 0);
      }
    } else {
      _accumY += delta.dy * sign;
      final stepThreshold = (widget.cellHeight * 0.55).clamp(28.0, 140.0);
      while (_accumY.abs() >= stepThreshold) {
        final step = _accumY > 0 ? 1 : -1;
        _accumY -= step * stepThreshold;
        widget.onResizeDelta(0, step);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale.clamp(0.85, 1.32);

    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Glowing #00F5D4 border frame
          IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22 * s),
                border: Border.all(
                  color: _glowAccent,
                  width: 2.2 * s,
                ),
                boxShadow: [
                  BoxShadow(
                    color: _glowAccent.withValues(alpha: 0.44),
                    blurRadius: 14 * s,
                    spreadRadius: 1 * s,
                  ),
                ],
              ),
            ),
          ),
          // Right edge handle
          Align(
            alignment: Alignment.centerRight,
            child: Transform.translate(
              offset: Offset(10 * s, 0),
              child: _buildEdgeHandle(
                key: const Key('workspace_resize_handle_right'),
                scale: s,
                horizontal: true,
                onTap: () => widget.onResizeDelta(1, 0),
                onPanUpdate: (d) =>
                    _onEdgeDragUpdate(d.delta, horizontal: true, sign: 1),
                onPanEnd: () => _accumX = 0.0,
              ),
            ),
          ),
          // Left edge handle
          Align(
            alignment: Alignment.centerLeft,
            child: Transform.translate(
              offset: Offset(-10 * s, 0),
              child: _buildEdgeHandle(
                key: const Key('workspace_resize_handle_left'),
                scale: s,
                horizontal: true,
                onTap: () => widget.onResizeDelta(-1, 0),
                onPanUpdate: (d) =>
                    _onEdgeDragUpdate(d.delta, horizontal: true, sign: -1),
                onPanEnd: () => _accumX = 0.0,
              ),
            ),
          ),
          // Bottom edge handle
          Align(
            alignment: Alignment.bottomCenter,
            child: Transform.translate(
              offset: Offset(0, 10 * s),
              child: _buildEdgeHandle(
                key: const Key('workspace_resize_handle_bottom'),
                scale: s,
                horizontal: false,
                onTap: () => widget.onResizeDelta(0, 1),
                onPanUpdate: (d) =>
                    _onEdgeDragUpdate(d.delta, horizontal: false, sign: 1),
                onPanEnd: () => _accumY = 0.0,
              ),
            ),
          ),
          // Top edge handle
          Align(
            alignment: Alignment.topCenter,
            child: Transform.translate(
              offset: Offset(0, -10 * s),
              child: _buildEdgeHandle(
                key: const Key('workspace_resize_handle_top'),
                scale: s,
                horizontal: false,
                onTap: () => widget.onResizeDelta(0, -1),
                onPanUpdate: (d) =>
                    _onEdgeDragUpdate(d.delta, horizontal: false, sign: -1),
                onPanEnd: () => _accumY = 0.0,
              ),
            ),
          ),
          // Compact "완료" button
          Positioned(
            top: -15 * s,
            right: 8 * s,
            child: Material(
              color: _glowAccent,
              elevation: 5,
              shadowColor: _glowAccent.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                key: const Key('workspace_resize_done_button'),
                onTap: widget.onExitResize,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 11 * s,
                    vertical: 4.5 * s,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_rounded,
                        size: 13.5 * s,
                        color: _darkRing,
                      ),
                      SizedBox(width: 3 * s),
                      Text(
                        '완료',
                        style: TextStyle(
                          color: _darkRing,
                          fontSize: 11.5 * s,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEdgeHandle({
    required Key key,
    required double scale,
    required bool horizontal,
    required VoidCallback onTap,
    required GestureDragUpdateCallback onPanUpdate,
    required VoidCallback onPanEnd,
  }) {
    final pillW = (horizontal ? 12.0 : 28.0) * scale;
    final pillH = (horizontal ? 28.0 : 12.0) * scale;
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onPanUpdate: onPanUpdate,
      onPanEnd: (_) => onPanEnd(),
      onPanCancel: onPanEnd,
      child: SizedBox(
        width: 38 * scale,
        height: 38 * scale,
        child: Center(
          child: Container(
            width: pillW,
            height: pillH,
            decoration: BoxDecoration(
              color: _glowAccent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _darkRing,
                width: 1.8 * scale,
              ),
              boxShadow: [
                BoxShadow(
                  color: _glowAccent.withValues(alpha: 0.65),
                  blurRadius: 8 * scale,
                ),
                const BoxShadow(
                  color: Colors.black45,
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
