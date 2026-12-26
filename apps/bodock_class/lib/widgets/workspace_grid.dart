import 'dart:math' as math;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../services/wallpaper_luminance_service.dart';
import '../theme/aosp_theme.dart';
import '../utils/responsive.dart';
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
    this.onResizeBounds,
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
    this.onOpenBodockModule,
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
  final void Function(LauncherItem item, Offset globalPos, {BuildContext? anchorContext}) onItemSecondaryTap;
  final void Function(LauncherItem item, int deltaX, int deltaY) onResizeDelta;
  final void Function(
    LauncherItem item,
    int newCellX,
    int newCellY,
    int newSpanX,
    int newSpanY,
  )? onResizeBounds;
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
  final ValueChanged<String>? onOpenBodockModule;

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

  bool get _isFineGrid => widget.countX >= 9 || widget.countY >= 9;

  double _gapXForScale(double scale) {
    if (_isFineGrid) return 4.0 * scale;
    return (widget.isVerticalBarLayout ? 18.0 : 10.0) * scale;
  }

  double _gapYForScale(double scale) {
    if (_isFineGrid) return 4.0 * scale;
    return (widget.isVerticalBarLayout ? 12.0 : 10.0) * scale;
  }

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
      final candW = candidate.spanX * cellW + (candidate.spanX - 1) * gapX;
      final candH = candidate.spanY * cellH + (candidate.spanY - 1) * gapY;
      final center = Offset(left + candW / 2, top + candH / 2);
      final dx = (localCenter.dx - center.dx).abs();
      final dy = (localCenter.dy - center.dy).abs();
      // AOSP folder-creation zone: inner ~76% of the target icon tile.
      if (dx <= candW * 0.38 && dy <= candH * 0.38) {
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
        final layoutPadding = (_isFineGrid
                ? 8.0
                : (widget.isVerticalBarLayout
                    ? AospThemeTokens.landscapeCellLayoutPadding
                    : AospThemeTokens.cellLayoutPadding)) *
            scale;

        return AnimatedScale(
          scale: springActive ? AospThemeTokens.springLoadedScale : 1.0,
          alignment: Alignment.bottomCenter,
          duration: bodockMotionDuration(context, const Duration(milliseconds: 150)),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: bodockMotionDuration(context, const Duration(milliseconds: 150)),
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
                    .clamp(16.0, double.infinity);
                final cellH = ((gridHeight - (gapY * (widget.countY - 1))) /
                        widget.countY)
                    .clamp(16.0, double.infinity);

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
                            if (widget.resizingItemId != null)
                              for (final item in orderedItems)
                                if (item.id == widget.resizingItemId &&
                                    item.isWidget)
                                  _buildResizeOverlayPositioned(
                                    item,
                                    cellW: cellW,
                                    cellH: cellH,
                                    gapX: gapX,
                                    gapY: gapY,
                                    gridWidth: gridWidth,
                                    gridHeight: gridHeight,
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
      duration: bodockMotionDuration(context, const Duration(milliseconds: 120)),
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

  Widget _buildResizeOverlayPositioned(
    LauncherItem item, {
    required double cellW,
    required double cellH,
    required double gapX,
    required double gapY,
    required double gridWidth,
    required double gridHeight,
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

    final s = scale.clamp(0.85, 1.32);
    final handleSize = math.max(kMinTouchTarget, 38.0 * s);
    final handlePad = handleSize / 2.0;
    final showPillAbove = cy > 0 && top >= 36.0 * s;
    final topPad = showPillAbove ? 38.0 * s : handlePad;

    final minOverlayW = math.min(gridWidth, 256.0 * s);
    var overlayLeft = (left - handlePad).clamp(0.0, gridWidth);
    var overlayRight = (left + width + handlePad).clamp(0.0, gridWidth);
    if (overlayRight - overlayLeft < minOverlayW) {
      final center = left + width / 2.0;
      overlayLeft = (center - minOverlayW / 2.0)
          .clamp(0.0, math.max(0.0, gridWidth - minOverlayW));
      overlayRight = (overlayLeft + minOverlayW).clamp(0.0, gridWidth);
    }
    final overlayTop = (top - topPad).clamp(0.0, gridHeight);
    final overlayBottom = (top + height + handlePad).clamp(0.0, gridHeight);

    final overlayWidth = (overlayRight - overlayLeft).clamp(1.0, gridWidth);
    final overlayHeight = (overlayBottom - overlayTop).clamp(1.0, gridHeight);

    final frameLeft = left - overlayLeft;
    final frameTop = top - overlayTop;

    return AnimatedPositioned(
      key: ValueKey('workspace_resize_overlay_${item.id}'),
      duration: bodockMotionDuration(context, const Duration(milliseconds: 140)),
      curve: Curves.easeOutCubic,
      left: overlayLeft,
      top: overlayTop,
      width: overlayWidth,
      height: overlayHeight,
      child: _WorkspaceResizeOverlay(
        cellWidth: cellW,
        cellHeight: cellH,
        scale: scale,
        cellX: cx,
        cellY: cy,
        spanX: item.spanX,
        spanY: item.spanY,
        maxSpanX: widget.countX,
        maxSpanY: widget.countY,
        frameLeft: frameLeft,
        frameTop: frameTop,
        frameWidth: width,
        frameHeight: height,
        overlayWidth: overlayWidth,
        overlayHeight: overlayHeight,
        showPillAbove: showPillAbove,
        onResizeDelta: (dx, dy) => widget.onResizeDelta(item, dx, dy),
        onResizeBounds: widget.onResizeBounds != null
            ? (nx, ny, nsx, nsy) =>
                widget.onResizeBounds!(item, nx, ny, nsx, nsy)
            : null,
        onExitResize: widget.onExitResize,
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
      tileW: width,
      tileH: height,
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

    // While resizing a widget, block all accidental taps on the underlying
    // widget card with AbsorbPointer; the interactive 8-handle resize overlay
    // and floating pill bar render as an expanded sibling in the outer Stack so
    // every handle and button stays inside its hit-test bounds.
    if (isResizing && item.isWidget) {
      return AnimatedPositioned(
        key: ValueKey('workspace_item_${item.id}'),
        duration: bodockMotionDuration(context, const Duration(milliseconds: 140)),
        curve: Curves.easeOutCubic,
        left: left,
        top: top,
        width: width,
        height: height,
        child: AbsorbPointer(
          absorbing: isResizing,
          child: childWidget,
        ),
      );
    }

    return AnimatedPositioned(
      key: ValueKey('workspace_item_${item.id}'),
      duration: bodockMotionDuration(context, const Duration(milliseconds: 180)),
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
            _dragCurrentPos = null;
            _dragStartPos = null;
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
                tileW: width,
                tileH: height,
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

  double _resolvedIconSize(double tileW, double tileH, double scale) {
    final maxFromTile = math.min(tileW * 0.62, tileH * 0.56);
    final scaled = (widget.settings.iconSize * scale).clamp(32.0, 66.0);
    final floor = math.min(24.0, maxFromTile);
    return math.min(scaled, maxFromTile).clamp(floor, 66.0);
  }

  double _resolvedLabelSize(double tileH, double scale) {
    final scaled = (widget.settings.iconTextSize * scale).clamp(10.0, 14.5);
    if (tileH < 64) return math.min(scaled, 10.5);
    if (tileH < 78) return math.min(scaled, 11.5);
    return scaled;
  }

  Widget _buildTileContent(
    LauncherItem item, {
    required double cellW,
    required double cellH,
    required double tileW,
    required double tileH,
    required double scale,
    required bool isFolderDropTarget,
  }) {
    if (item.isWidget) {
      final card = Builder(
        builder: (cardContext) => WebWidgetCard(
          item: item,
          settings: widget.settings,
          // WorkspaceGrid renders the dedicated glowing #00F5D4 resize overlay.
          isResizing: false,
          onOpen: () => widget.onTapItem(item),
          onSecondaryTap: (details) => widget.onItemSecondaryTap(
            item,
            details.globalPosition,
            anchorContext: cardContext,
          ),
        onResizeDelta: (dx, dy) => widget.onResizeDelta(item, dx, dy),
        onExitResize: widget.onExitResize,
        now: widget.now,
        cellWidth: cellW,
        cellHeight: cellH,
        manager: widget.manager,
          wallpaperStyle: widget.wallpaperStyle,
          onOpenModule: widget.onOpenBodockModule,
        ),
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
      // R36 Bento gutter: comfortable breathing room between adjacent widgets
      // (12px total visual gutter @ 1368x912 200% DPI, ~16px @ 1920x1080).
      final widgetGutter = item.isPinnedSmartspace
          ? 0.0
          : (4.0 * scale).clamp(3.0, 6.0);
      return Padding(
        padding: EdgeInsets.all(widgetGutter),
        child: card,
      );
    }

    final drawablePadding = (_isFineGrid
            ? 3.0
            : (widget.isVerticalBarLayout
                ? AospThemeTokens.landscapeIconDrawablePadding
                : AospThemeTokens.iconDrawablePadding)) *
        scale;
    final iconSize = _resolvedIconSize(tileW, tileH, scale);
    final labelSize = _resolvedLabelSize(tileH, scale);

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
            onSecondaryTap: (details) => widget.onItemSecondaryTap(
              item,
              details.globalPosition,
              anchorContext: iconContext,
            ),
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
    required double tileW,
    required double tileH,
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
            iconSize: _resolvedIconSize(tileW, tileH, scale),
            showNotificationDots: false,
            isDarkSurface: widget.settings.isDarkSurface,
            onTap: () {},
          ),
        ),
      ),
    );
  }
}

/// Ultra-Free 8-Point Widget Resize Overlay (Bo-dock Obsidian Carbon +
/// Electric Cobalt/Cyan):
/// - 4 edge handles + 4 corner handles with smooth per-cell pan accumulation
/// - Compact floating pill bar with `가로 -/+`, `세로 -/+`, and `완료` buttons
/// - Resizable freely from `1×1` up to full grid `countX × countY`
class _WorkspaceResizeOverlay extends StatefulWidget {
  const _WorkspaceResizeOverlay({
    required this.cellWidth,
    required this.cellHeight,
    required this.scale,
    required this.cellX,
    required this.cellY,
    required this.spanX,
    required this.spanY,
    required this.maxSpanX,
    required this.maxSpanY,
    required this.frameLeft,
    required this.frameTop,
    required this.frameWidth,
    required this.frameHeight,
    required this.overlayWidth,
    required this.overlayHeight,
    required this.showPillAbove,
    required this.onResizeDelta,
    this.onResizeBounds,
    required this.onExitResize,
  });

  final double cellWidth;
  final double cellHeight;
  final double scale;
  final int cellX;
  final int cellY;
  final int spanX;
  final int spanY;
  final int maxSpanX;
  final int maxSpanY;
  final double frameLeft;
  final double frameTop;
  final double frameWidth;
  final double frameHeight;
  final double overlayWidth;
  final double overlayHeight;
  final bool showPillAbove;
  final void Function(int deltaX, int deltaY) onResizeDelta;
  final void Function(int newCellX, int newCellY, int newSpanX, int newSpanY)?
      onResizeBounds;
  final VoidCallback onExitResize;

  @override
  State<_WorkspaceResizeOverlay> createState() =>
      _WorkspaceResizeOverlayState();
}

class _WorkspaceResizeOverlayState extends State<_WorkspaceResizeOverlay> {
  static const Color _obsidianBg = Color(0xFF0A0D14);
  static const Color _cobaltAccent = Color(0xFF3B82F6);
  static const Color _cyanAccent = Color(0xFF22D3EE);

  double _accumX = 0.0;
  double _accumY = 0.0;

  void _onDragUpdate(
    Offset delta, {
    int signX = 0,
    int signY = 0,
  }) {
    var stepX = 0;
    var stepY = 0;

    if (signX != 0) {
      _accumX += delta.dx * signX;
      final thresholdX = (widget.cellWidth * 0.52).clamp(14.0, 140.0);
      while (_accumX.abs() >= thresholdX) {
        final step = _accumX > 0 ? 1 : -1;
        _accumX -= step * thresholdX;
        stepX += step;
      }
    }
    if (signY != 0) {
      _accumY += delta.dy * signY;
      final thresholdY = (widget.cellHeight * 0.52).clamp(14.0, 140.0);
      while (_accumY.abs() >= thresholdY) {
        final step = _accumY > 0 ? 1 : -1;
        _accumY -= step * thresholdY;
        stepY += step;
      }
    }

    // Prevent left/top edge expansion from spilling rightward/downward when
    // already flush against cellX == 0 or cellY == 0.
    if (signX < 0 && stepX > 0) {
      stepX = math.min(stepX, widget.cellX);
      if (widget.cellX == 0 && _accumX > 0) _accumX = 0.0;
    }
    if (signY < 0 && stepY > 0) {
      stepY = math.min(stepY, widget.cellY);
      if (widget.cellY == 0 && _accumY > 0) _accumY = 0.0;
    }

    if (stepX != 0 || stepY != 0) {
      if (widget.onResizeBounds != null && (signX < 0 || signY < 0)) {
        final maxAllowedSpanX = math.max(
          1,
          signX < 0
              ? widget.cellX + widget.spanX
              : widget.maxSpanX - widget.cellX,
        );
        final maxAllowedSpanY = math.max(
          1,
          signY < 0
              ? widget.cellY + widget.spanY
              : widget.maxSpanY - widget.cellY,
        );
        final nextSpanX = (widget.spanX + stepX).clamp(1, maxAllowedSpanX);
        final nextSpanY = (widget.spanY + stepY).clamp(1, maxAllowedSpanY);
        final actualDeltaX = nextSpanX - widget.spanX;
        final actualDeltaY = nextSpanY - widget.spanY;
        final nextCellX =
            (signX < 0 ? widget.cellX - actualDeltaX : widget.cellX)
                .clamp(0, widget.maxSpanX - nextSpanX);
        final nextCellY =
            (signY < 0 ? widget.cellY - actualDeltaY : widget.cellY)
                .clamp(0, widget.maxSpanY - nextSpanY);
        if (nextCellX != widget.cellX ||
            nextCellY != widget.cellY ||
            nextSpanX != widget.spanX ||
            nextSpanY != widget.spanY) {
          widget.onResizeBounds!(nextCellX, nextCellY, nextSpanX, nextSpanY);
        }
      } else {
        widget.onResizeDelta(stepX, stepY);
      }
    }
  }

  void _resetAccum() {
    _accumX = 0.0;
    _accumY = 0.0;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.scale.clamp(0.85, 1.32);
    final handleSize = math.max(kMinTouchTarget, 38.0 * s);
    final halfHandle = handleSize / 2.0;

    final fLeft = widget.frameLeft;
    final fTop = widget.frameTop;
    final fRight = widget.frameLeft + widget.frameWidth;
    final fBottom = widget.frameTop + widget.frameHeight;
    final fCenterX = widget.frameLeft + widget.frameWidth / 2.0;
    final fCenterY = widget.frameTop + widget.frameHeight / 2.0;

    double clampHandleX(double centerX) => (centerX - halfHandle)
        .clamp(0.0, math.max(0.0, widget.overlayWidth - handleSize));
    double clampHandleY(double centerY) => (centerY - halfHandle)
        .clamp(0.0, math.max(0.0, widget.overlayHeight - handleSize));

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Glowing Electric Cobalt/Cyan border frame + tap-to-exit body shield
        Positioned(
          left: fLeft,
          top: fTop,
          width: widget.frameWidth,
          height: widget.frameHeight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onExitResize,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22 * s),
                border: Border.all(
                  color: _cyanAccent,
                  width: 2.2 * s,
                ),
                boxShadow: [
                  BoxShadow(
                    color: _cobaltAccent.withValues(alpha: 0.48),
                    blurRadius: 16 * s,
                    spreadRadius: 1.5 * s,
                  ),
                ],
              ),
            ),
          ),
        ),

        // 4 Edge Handles (fully inside expanded overlay hit-test bounds)
        Positioned(
          left: clampHandleX(fRight),
          top: clampHandleY(fCenterY),
          child: _buildEdgeHandle(
            key: const Key('workspace_resize_handle_right'),
            scale: s,
            horizontal: true,
            onTap: () => widget.onResizeDelta(1, 0),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signX: 1),
            onPanEnd: _resetAccum,
          ),
        ),
        Positioned(
          left: clampHandleX(fLeft),
          top: clampHandleY(fCenterY),
          child: _buildEdgeHandle(
            key: const Key('workspace_resize_handle_left'),
            scale: s,
            horizontal: true,
            onTap: () => widget.onResizeDelta(-1, 0),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signX: -1),
            onPanEnd: _resetAccum,
          ),
        ),
        Positioned(
          left: clampHandleX(fCenterX),
          top: clampHandleY(fBottom),
          child: _buildEdgeHandle(
            key: const Key('workspace_resize_handle_bottom'),
            scale: s,
            horizontal: false,
            onTap: () => widget.onResizeDelta(0, 1),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signY: 1),
            onPanEnd: _resetAccum,
          ),
        ),
        Positioned(
          left: clampHandleX(fCenterX),
          top: clampHandleY(fTop),
          child: _buildEdgeHandle(
            key: const Key('workspace_resize_handle_top'),
            scale: s,
            horizontal: false,
            onTap: () => widget.onResizeDelta(0, -1),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signY: -1),
            onPanEnd: _resetAccum,
          ),
        ),

        // 4 Corner Handles (fully inside expanded overlay hit-test bounds)
        Positioned(
          left: clampHandleX(fLeft),
          top: clampHandleY(fTop),
          child: _buildCornerHandle(
            key: const Key('workspace_resize_handle_top_left'),
            scale: s,
            onTap: () => widget.onResizeDelta(-1, -1),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signX: -1, signY: -1),
            onPanEnd: _resetAccum,
          ),
        ),
        Positioned(
          left: clampHandleX(fRight),
          top: clampHandleY(fTop),
          child: _buildCornerHandle(
            key: const Key('workspace_resize_handle_top_right'),
            scale: s,
            onTap: () => widget.onResizeDelta(1, -1),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signX: 1, signY: -1),
            onPanEnd: _resetAccum,
          ),
        ),
        Positioned(
          left: clampHandleX(fLeft),
          top: clampHandleY(fBottom),
          child: _buildCornerHandle(
            key: const Key('workspace_resize_handle_bottom_left'),
            scale: s,
            onTap: () => widget.onResizeDelta(-1, 1),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signX: -1, signY: 1),
            onPanEnd: _resetAccum,
          ),
        ),
        Positioned(
          left: clampHandleX(fRight),
          top: clampHandleY(fBottom),
          child: _buildCornerHandle(
            key: const Key('workspace_resize_handle_bottom_right'),
            scale: s,
            onTap: () => widget.onResizeDelta(1, 1),
            onPanUpdate: (d) => _onDragUpdate(d.delta, signX: 1, signY: 1),
            onPanEnd: _resetAccum,
          ),
        ),

        // Compact Floating Step Pill Bar: 가로 -/+ | 세로 -/+ | 완료
        // Rendered inside the expanded overlay's layout box so all buttons
        // receive taps 100% reliably.
        Positioned(
          top: widget.showPillAbove ? 2.0 * s : (fTop + handleSize * 0.5 + 4.0),
          left: 0.0,
          right: 0.0,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Material(
                  color: _obsidianBg.withValues(alpha: 0.94),
                  elevation: 8,
                  shadowColor: _cobaltAccent.withValues(alpha: 0.55),
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: _cyanAccent.withValues(alpha: 0.65),
                      width: 1.2 * s,
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 8 * s,
                      vertical: 4 * s,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildStepGroup(
                          label: '가로',
                          minusKey: const Key('workspace_resize_w_minus'),
                          plusKey: const Key('workspace_resize_w_plus'),
                          canMinus: widget.spanX > 1,
                          canPlus: widget.spanX < widget.maxSpanX,
                          onMinus: () => widget.onResizeDelta(-1, 0),
                          onPlus: () => widget.onResizeDelta(1, 0),
                          scale: s,
                        ),
                        Container(
                          width: 1,
                          height: 16 * s,
                          margin: EdgeInsets.symmetric(horizontal: 6 * s),
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                        _buildStepGroup(
                          label: '세로',
                          minusKey: const Key('workspace_resize_h_minus'),
                          plusKey: const Key('workspace_resize_h_plus'),
                          canMinus: widget.spanY > 1,
                          canPlus: widget.spanY < widget.maxSpanY,
                          onMinus: () => widget.onResizeDelta(0, -1),
                          onPlus: () => widget.onResizeDelta(0, 1),
                          scale: s,
                        ),
                        SizedBox(width: 6 * s),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: 6 * s,
                            vertical: 2 * s,
                          ),
                          decoration: BoxDecoration(
                            color: _cobaltAccent.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${widget.spanX}×${widget.spanY}',
                            style: TextStyle(
                              color: _cyanAccent,
                              fontSize: 10.5 * s,
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        SizedBox(width: 6 * s),
                        Material(
                          color: _cobaltAccent,
                          borderRadius: BorderRadius.circular(999),
                          child: InkWell(
                            key: const Key('workspace_resize_done_button'),
                            onTap: widget.onExitResize,
                            borderRadius: BorderRadius.circular(999),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: kMinTouchTarget,
                                minHeight: 36.0,
                              ),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 10 * s,
                                  vertical: 6 * s,
                                ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.check_rounded,
                                    size: 13 * s,
                                    color: Colors.white,
                                  ),
                                  SizedBox(width: 3 * s),
                                  Text(
                                    '완료',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11 * s,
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
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildStepGroup({
    required String label,
    required Key minusKey,
    required Key plusKey,
    required bool canMinus,
    required bool canPlus,
    required VoidCallback onMinus,
    required VoidCallback onPlus,
    required double scale,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.78),
            fontSize: 10.5 * scale,
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(width: 4 * scale),
        _buildStepButton(
          key: minusKey,
          icon: Icons.remove_rounded,
          enabled: canMinus,
          onTap: onMinus,
          scale: scale,
        ),
        SizedBox(width: 3 * scale),
        _buildStepButton(
          key: plusKey,
          icon: Icons.add_rounded,
          enabled: canPlus,
          onTap: onPlus,
          scale: scale,
        ),
      ],
    );
  }

  Widget _buildStepButton({
    required Key key,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
    required double scale,
  }) {
    final isPlus = icon == Icons.add_rounded;
    final keyStr = key.toString();
    final axis = keyStr.contains('_h_') ? '세로' : '가로';
    final label = '위젯 $axis 크기 ${isPlus ? "늘리기" : "줄이기"}';
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        button: true,
        enabled: enabled,
        child: Material(
      color: enabled
          ? Colors.white.withValues(alpha: 0.14)
          : Colors.white.withValues(alpha: 0.05),
      shape: CircleBorder(
        side: bodockHighContrastOf(context)
            ? const BorderSide(color: Colors.white, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        key: key,
        onTap: enabled ? onTap : null,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: math.max(36.0, 28.0 * scale),
          height: math.max(36.0, 28.0 * scale),
          child: Icon(
            icon,
            size: 14 * scale,
            color: enabled ? _cyanAccent : Colors.white.withValues(alpha: 0.25),
          ),
        ),
      ),
    ),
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
    final pillW = (horizontal ? 11.0 : 28.0) * scale;
    final pillH = (horizontal ? 28.0 : 11.0) * scale;
    final edgeKeyStr = key.toString();
    final edgeLabel = edgeKeyStr.contains('right')
        ? '오른쪽 크기 조절 핸들'
        : edgeKeyStr.contains('left')
            ? '왼쪽 크기 조절 핸들'
            : edgeKeyStr.contains('bottom')
                ? '아래쪽 크기 조절 핸들'
                : '위쪽 크기 조절 핸들';
    return Tooltip(
      message: edgeLabel,
      child: Semantics(
        label: edgeLabel,
        button: true,
        child: FocusableActionDetector(
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onPanUpdate: onPanUpdate,
      onPanEnd: (_) => onPanEnd(),
      onPanCancel: onPanEnd,
      child: SizedBox(
        width: math.max(kMinTouchTarget, 38.0 * scale),
        height: math.max(kMinTouchTarget, 38.0 * scale),
        child: Center(
          child: Container(
            width: pillW,
            height: pillH,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [_cyanAccent, _cobaltAccent],
              ),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _obsidianBg,
                width: 1.8 * scale,
              ),
              boxShadow: [
                BoxShadow(
                  color: _cyanAccent.withValues(alpha: 0.65),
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
    ),
        ),
      ),
    );
  }

  Widget _buildCornerHandle({
    required Key key,
    required double scale,
    required VoidCallback onTap,
    required GestureDragUpdateCallback onPanUpdate,
    required VoidCallback onPanEnd,
  }) {
    final dotSize = 15.0 * scale;
    final cornerKeyStr = key.toString();
    final cornerLabel = cornerKeyStr.contains('top_left')
        ? '왼쪽 위 모서리 크기 조절 핸들'
        : cornerKeyStr.contains('top_right')
            ? '오른쪽 위 모서리 크기 조절 핸들'
            : cornerKeyStr.contains('bottom_left')
                ? '왼쪽 아래 모서리 크기 조절 핸들'
                : '오른쪽 아래 모서리 크기 조절 핸들';
    return Tooltip(
      message: cornerLabel,
      child: Semantics(
        label: cornerLabel,
        button: true,
        child: FocusableActionDetector(
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onPanUpdate: onPanUpdate,
      onPanEnd: (_) => onPanEnd(),
      onPanCancel: onPanEnd,
      child: SizedBox(
        width: math.max(kMinTouchTarget, 38.0 * scale),
        height: math.max(kMinTouchTarget, 38.0 * scale),
        child: Center(
          child: Container(
            width: dotSize,
            height: dotSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [_cyanAccent, _cobaltAccent],
              ),
              border: Border.all(
                color: _obsidianBg,
                width: 2.0 * scale,
              ),
              boxShadow: [
                BoxShadow(
                  color: _cobaltAccent.withValues(alpha: 0.72),
                  blurRadius: 8 * scale,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
        ),
      ),
    );
  }
}
