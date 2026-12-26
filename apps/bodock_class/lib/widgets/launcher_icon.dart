import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';
import '../utils/responsive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';

/// Authentic AOSP Launcher3 adaptive circular icon (IconShape.Circle) &
/// ClippedFolderIconLayoutRule circular folder icon + BubbleTextView label.
class LauncherIcon extends StatelessWidget {
  const LauncherIcon({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.showLabel = true,
    this.iconSize = 54,
    this.labelFontSize = 13,
    this.drawablePadding = AospThemeTokens.iconDrawablePadding,
    this.labelColor = Colors.white,
    this.showNotificationDots = true,
    this.isFolderDropTarget = false,
    this.isDarkSurface = true,
  });

  final LauncherItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTap;
  final bool showLabel;
  final double iconSize;
  final double labelFontSize;
  final double drawablePadding;
  final Color labelColor;
  final bool showNotificationDots;
  final bool isFolderDropTarget;
  final bool isDarkSurface;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
      builder: (context, constraints) {
        final textScale = clampedTextScale(context, maxScale: 1.6);
        final labelReserve = showLabel
            ? (drawablePadding +
                (labelFontSize * 1.28 * textScale).ceilToDouble() +
                8.0)
            : 4.0;
        final maxIconH = iconSize < 28.0 ? 28.0 : iconSize;
        final maxIconW = iconSize < 24.0 ? 24.0 : iconSize;
        var effectiveIconSize = constraints.hasBoundedHeight
            ? (constraints.maxHeight - labelReserve).clamp(28.0, maxIconH)
            : iconSize;
        if (constraints.hasBoundedWidth) {
          effectiveIconSize = effectiveIconSize.clamp(
            24.0,
            (constraints.maxWidth - 4.0).clamp(24.0, maxIconW),
          );
        }

        final iconWidget = _buildCircularIconSurface(effectiveIconSize);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapDown: onSecondaryTap,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      if (isFolderDropTarget &&
                          item.type != LauncherItemType.folder)
                        AnimatedScale(
                          scale: 1.20,
                          duration: bodockMotionDuration(context, const Duration(milliseconds: 150)),
                          curve: Curves.easeOutCubic,
                          child: Container(
                            width: effectiveIconSize,
                            height: effectiveIconSize,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: (isDarkSurface
                                      ? AospThemeTokens.folderPreviewDark
                                      : AospThemeTokens.folderPreviewLight)
                                  .withValues(alpha: 0.72),
                            ),
                          ),
                        ),
                      AnimatedScale(
                        scale: isFolderDropTarget &&
                                item.type == LauncherItemType.folder
                            ? 1.20
                            : 1.0,
                        duration: bodockMotionDuration(context, const Duration(milliseconds: 150)),
                        curve: Curves.easeOutCubic,
                        child: iconWidget,
                      ),
                      if (showNotificationDots && item.badgeCount > 0)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: Container(
                            width: 12 * (effectiveIconSize / 54.0).clamp(1.0, 2.5),
                            height: 12 * (effectiveIconSize / 54.0).clamp(1.0, 2.5),
                            decoration: BoxDecoration(
                              color: isDarkSurface
                                  ? AospThemeTokens.notificationDotDark
                                  : AospThemeTokens.notificationDotLight,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isDarkSurface
                                    ? AospThemeTokens.systemSurfaceDark
                                    : AospThemeTokens.systemSurfaceLight,
                                width: 1.5 * (effectiveIconSize / 54.0).clamp(1.0, 2.0),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (showLabel) ...[
                    SizedBox(height: drawablePadding),
                    Flexible(
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: labelColor,
                          fontSize: labelFontSize,
                          height: 1.22,
                          fontWeight: FontWeight.w400,
                          shadows: labelColor == Colors.white
                              ? AospThemeTokens.workspaceLabelShadows
                              : null,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          ),
        );
      },
      ),
    );
  }

  Widget _buildCircularIconSurface(double size) {
    if (item.type == LauncherItemType.folder) {
      return _buildClippedFolderIcon(size);
    }
    return _buildAppCircle(item, size);
  }

  static String? _extractBodockModuleId(LauncherItem item) {
    final url = item.url?.trim() ?? '';
    if (url.startsWith('bodock://')) {
      final id = url.substring('bodock://'.length).trim();
      if (id.isNotEmpty) return id;
    }
    final pkg = item.packageName?.trim() ?? '';
    if (pkg.startsWith('bodock.module.')) {
      final id = pkg.substring('bodock.module.'.length).trim();
      if (id.isNotEmpty) return id;
    }
    return null;
  }

  static bool _isFirstPartyOrSystemModule(String moduleId) {
    final normalized = moduleId.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final canonical = BodockModuleIds.canonicalize(normalized);
    if (normalized.startsWith('sys-') ||
        BodockModuleIds.systemModules.contains(canonical) ||
        BodockModuleIds.firstPartyModules.contains(canonical)) {
      return true;
    }
    for (final alias in BodockModuleIds.aliasesFor(normalized)) {
      if (BodockPluginBrand.registry.containsKey(alias.toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  Widget _buildThirdPartyModuleIcon(
    LauncherItem target,
    String moduleId,
    double size,
  ) {
    final brand = BodockPluginBrand.of(moduleId, fallbackName: target.title);
    final base = target.accentColor;
    final tint = Color.lerp(base, Colors.white, 0.16)!;
    final shade = Color.lerp(base, Colors.black, 0.18)!;
    final radius = size * 0.28;
    final decodedBytes = _decodeBase64(target.iconBase64);
    final showThirdPartyBadge = size >= 32;
    final badgeText =
        (brand.badgeText != null && brand.badgeText!.isNotEmpty)
            ? brand.badgeText!
            : '3RD';
    final effectiveIcon = target.iconData ??
        (brand.icon != Icons.widgets_rounded
            ? brand.icon
            : Icons.extension_rounded);

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              gradient: decodedBytes == null
                  ? LinearGradient(
                      colors: [tint, base, shade],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: base.withValues(alpha: 0.78),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: base.withValues(alpha: 0.30),
                  blurRadius: size * 0.26,
                  offset: Offset(0, size * 0.09),
                ),
              ],
            ),
            child: decodedBytes != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(
                      (radius - 1.2).clamp(0.0, radius),
                    ),
                    child: Image.memory(
                      decodedBytes,
                      width: size,
                      height: size,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                    ),
                  )
                : Center(
                    child: (effectiveIcon == Icons.widgets_rounded ||
                                effectiveIcon == Icons.extension_rounded) &&
                            target.title.trim().isNotEmpty
                        ? Text(
                            target.title.trim().characters.first.toUpperCase(),
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: size * (showThirdPartyBadge ? 0.42 : 0.48),
                              fontWeight: FontWeight.w800,
                              height: 1.0,
                            ),
                          )
                        : Icon(
                            effectiveIcon,
                            size: size * (showThirdPartyBadge ? 0.46 : 0.54),
                            color: Colors.white,
                          ),
                  ),
          ),
          if (showThirdPartyBadge)
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                key: Key('bodock_third_party_badge_$moduleId'),
                padding: EdgeInsets.symmetric(
                  horizontal: size >= 40 ? 5 : 3.5,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: BodockColors.background,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: base.withValues(alpha: 0.90),
                    width: 1.1,
                  ),
                ),
                child: Text(
                  badgeText,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: tint,
                    fontSize: size >= 40 ? 8.5 : 7.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                    height: 1.1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAppCircle(LauncherItem target, double size) {
    final bodockModId = _extractBodockModuleId(target);
    if (bodockModId != null) {
      if (_isFirstPartyOrSystemModule(bodockModId)) {
        return BodockPluginLogo(
          moduleId: bodockModId,
          size: size,
          showBadge: size >= 32,
        );
      }
      return _buildThirdPartyModuleIcon(target, bodockModId, size);
    }

    final decodedBytes = _decodeBase64(target.iconBase64);
    if (decodedBytes != null) {
      return SizedBox(
        width: size,
        height: size,
        child: ClipOval(
          child: Image.memory(
            decodedBytes,
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
        ),
      );
    }

    final base = target.accentColor;
    final tint = Color.lerp(base, Colors.white, 0.14)!;
    final shade = Color.lerp(base, Colors.black, 0.12)!;

    return ClipOval(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [tint, base, shade],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          child: Icon(
            target.resolvedIcon,
            color: Colors.white,
            size: size * 0.50,
          ),
        ),
      ),
    );
  }

  /// Authentic AOSP ClippedFolderIconLayoutRule:
  /// Circular folderPreviewColor background (no border/shadow) with circularly
  /// clipped mini-icons arranged symmetrically in reading order:
  /// 1 centered, 2 horizontal, 3 triangle, 4 in 2x2.
  Widget _buildClippedFolderIcon(double size) {
    final previewItems = item.previewItemIds.isNotEmpty
        ? item.folderItems
            .where((c) => item.previewItemIds.contains(c.id))
            .take(4)
            .toList()
        : item.folderItems.take(4).toList();

    final count = previewItems.length;
    final bgColor = isDarkSurface
        ? AospThemeTokens.folderPreviewDark.withValues(alpha: 0.86)
        : Color.lerp(
            AospThemeTokens.folderBackgroundLight,
            AospThemeTokens.folderPreviewLight,
            0.22,
          )!
            .withValues(alpha: 0.90);

    // ClippedFolderIconLayoutRule scale: 0.44 for 4 items, 0.51 for <=3 items.
    final itemScale = count >= 4 ? 0.44 : 0.51;
    final miniSize = size * itemScale * 0.78;
    final center = Offset(size / 2, size / 2);

    List<Offset> computeCenters() {
      if (count <= 1) {
        return [center];
      }
      if (count == 2) {
        final dx = size * 0.21;
        return [
          Offset(center.dx - dx, center.dy),
          Offset(center.dx + dx, center.dy),
        ];
      }
      if (count == 3) {
        final r = size * 0.22;
        // Reading order: top center, bottom-left, bottom-right
        return [
          Offset(center.dx, center.dy - r * 0.92),
          Offset(center.dx - r * math.cos(math.pi / 6), center.dy + r * 0.62),
          Offset(center.dx + r * math.cos(math.pi / 6), center.dy + r * 0.62),
        ];
      }
      // 4 items: 2x2 reading order (TL, TR, BL, BR)
      final offset = size * 0.195;
      return [
        Offset(center.dx - offset, center.dy - offset),
        Offset(center.dx + offset, center.dy - offset),
        Offset(center.dx - offset, center.dy + offset),
        Offset(center.dx + offset, center.dy + offset),
      ];
    }

    final centers = computeCenters();

    return ClipOval(
      child: Container(
        width: size,
        height: size,
        color: bgColor,
        child: previewItems.isEmpty
            ? Center(
                child: Icon(
                  Icons.folder_outlined,
                  color: Colors.white70,
                  size: size * 0.44,
                ),
              )
            : Stack(
                children: [
                  for (var i = 0; i < count; i++)
                    Positioned(
                      left: centers[i].dx - miniSize / 2,
                      top: centers[i].dy - miniSize / 2,
                      width: miniSize,
                      height: miniSize,
                      child: _buildAppCircle(previewItems[i], miniSize),
                    ),
                ],
              ),
      ),
    );
  }

  static final Map<String, Uint8List> _decodedCache = <String, Uint8List>{};

  static Uint8List? _decodeBase64(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final cached = _decodedCache[raw];
    if (cached != null) return cached;
    try {
      final bytes = base64Decode(raw);
      if (_decodedCache.length > 256) _decodedCache.clear();
      _decodedCache[raw] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
