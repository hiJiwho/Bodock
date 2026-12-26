import 'package:bodock_kernel/bodock_kernel.dart';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../services/wallpaper_luminance_service.dart';
import '../theme/aosp_theme.dart';

/// Paints a Material You organic tonal wallpaper reminiscent of Android 15 / Pixel Launcher3,
/// or renders a local/GitHub-synced photo wallpaper when [customImagePath] exists.
class AospWallpaper extends StatelessWidget {
  const AospWallpaper({
    super.key,
    required this.preset,
    this.dimAmount = 0.0,
    this.customImagePath,
    this.wallpaperStyle,
  });

  final AospWallpaperPreset preset;
  final double dimAmount;
  final String? customImagePath;
  final WallpaperAdaptiveStyle? wallpaperStyle;

  String? get _resolvedCustomImagePath {
    if (kIsWeb) return null;
    final path = customImagePath?.trim();
    if (path == null || path.isEmpty) return null;
    return File(path).existsSync() ? path : null;
  }

  @override
  Widget build(BuildContext context) {
    final resolvedPath = _resolvedCustomImagePath;
    final hasCustom = resolvedPath != null;
    final isLight = wallpaperStyle?.isLightWallpaper ?? false;
    final fallbackPainter = CustomPaint(
      painter: _MaterialYouWallpaperPainter(preset: preset),
    );

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          fallbackPainter,
          AnimatedSwitcher(
            duration: bodockMotionDuration(context, const Duration(milliseconds: 450)),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              children: [
                ...previousChildren,
                ?currentChild,
              ],
            ),
            child: hasCustom
                ? Image.file(
                    File(resolvedPath),
                    key: ValueKey<String>('wallpaper_file_$resolvedPath'),
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    frameBuilder:
                        (context, child, frame, wasSynchronouslyLoaded) {
                      if (wasSynchronouslyLoaded) return child;
                      return AnimatedOpacity(
                        opacity: frame == null ? 0.0 : 1.0,
                        duration: bodockMotionDuration(context, const Duration(milliseconds: 350)),
                        curve: Curves.easeOutCubic,
                        child: child,
                      );
                    },
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  )
                : const SizedBox.shrink(
                    key: ValueKey<String>('wallpaper_preset_only'),
                  ),
          ),
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: hasCustom ? 1.0 : 0.0,
              duration: bodockMotionDuration(context, const Duration(milliseconds: 450)),
              curve: Curves.easeOutCubic,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: isLight ? 0.24 : 0.14),
                      Colors.transparent,
                      Colors.black.withValues(alpha: isLight ? 0.28 : 0.16),
                    ],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                ),
              ),
            ),
          ),
          if (dimAmount > 0)
            Container(
              color: Colors.black.withValues(alpha: dimAmount.clamp(0.0, 0.85)),
            ),
        ],
      ),
    );
  }
}

class _MaterialYouWallpaperPainter extends CustomPainter {
  _MaterialYouWallpaperPainter({required this.preset});

  final AospWallpaperPreset preset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final bgPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          preset.baseColor,
          Color.lerp(preset.baseColor, preset.blobA, 0.28) ?? preset.baseColor,
          preset.baseColor,
        ],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    final shortest = math.min(size.width, size.height);
    final longest = math.max(size.width, size.height);

    // Primary organic radial bloom (upper-right)
    _drawGlow(
      canvas,
      Offset(size.width * 0.78, size.height * 0.24),
      longest * 0.62,
      preset.blobA.withValues(alpha: 0.56),
    );

    // Secondary tonal bloom (lower-left)
    _drawGlow(
      canvas,
      Offset(size.width * 0.2, size.height * 0.76),
      longest * 0.58,
      preset.blobB.withValues(alpha: 0.48),
    );

    // Tertiary soft contour (center-top)
    _drawGlow(
      canvas,
      Offset(size.width * 0.36, size.height * 0.34),
      shortest * 0.85,
      preset.blobC.withValues(alpha: 0.34),
    );

    // Subtle Material You curved ribbon band
    final ribbonPath = Path()
      ..moveTo(-size.width * 0.1, size.height * 0.62)
      ..cubicTo(
        size.width * 0.28,
        size.height * 0.42,
        size.width * 0.65,
        size.height * 0.74,
        size.width * 1.12,
        size.height * 0.38,
      )
      ..lineTo(size.width * 1.12, size.height * 1.1)
      ..lineTo(-size.width * 0.1, size.height * 1.1)
      ..close();

    final ribbonPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          preset.accent.withValues(alpha: 0.12),
          preset.blobB.withValues(alpha: 0.16),
          Colors.transparent,
        ],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(rect);
    canvas.drawPath(ribbonPath, ribbonPaint);
  }

  void _drawGlow(Canvas canvas, Offset center, double radius, Color color) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          color,
          color.withValues(alpha: color.a * 0.35),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _MaterialYouWallpaperPainter oldDelegate) {
    return oldDelegate.preset != preset;
  }
}
