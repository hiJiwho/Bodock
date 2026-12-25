import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Adaptive glass & typography palette derived from the active wallpaper's
/// perceived luminance so translucent home widgets remain crisp on both
/// bright daylight photos and dark wallpapers.
class WallpaperAdaptiveStyle {
  const WallpaperAdaptiveStyle({
    required this.isLightWallpaper,
    required this.luminance,
    required this.glassFill,
    required this.glassBorder,
    required this.primaryTextColor,
    required this.secondaryTextColor,
    required this.accentColor,
    required this.textShadows,
  });

  final bool isLightWallpaper;
  final double luminance;
  final Color glassFill;
  final Color glassBorder;
  final Color primaryTextColor;
  final Color secondaryTextColor;
  final Color accentColor;
  final List<Shadow> textShadows;

  /// Default preset for dark Material You presets or dark custom photos.
  static const WallpaperAdaptiveStyle darkDefault = WallpaperAdaptiveStyle(
    isLightWallpaper: false,
    luminance: 0.18,
    glassFill: Color.fromRGBO(10, 13, 20, 0.42),
    glassBorder: Color.fromRGBO(34, 211, 238, 0.28),
    primaryTextColor: Colors.white,
    secondaryTextColor: Color.fromRGBO(255, 255, 255, 0.80),
    accentColor: Color(0xFF22D3EE),
    textShadows: [
      Shadow(
        color: Color(0x73000000),
        blurRadius: 3.0,
        offset: Offset(0, 1),
      ),
    ],
  );

  /// Preset tuned for bright/daylight wallpapers where deeper smoked glass
  /// keeps white foreground typography razor-sharp.
  static const WallpaperAdaptiveStyle lightDefault = WallpaperAdaptiveStyle(
    isLightWallpaper: true,
    luminance: 0.76,
    glassFill: Color.fromRGBO(10, 13, 20, 0.64),
    glassBorder: Color.fromRGBO(59, 130, 246, 0.34),
    primaryTextColor: Colors.white,
    secondaryTextColor: Color.fromRGBO(255, 255, 255, 0.88),
    accentColor: Color(0xFF38BDF8),
    textShadows: [
      Shadow(
        color: Color(0xA6000000),
        blurRadius: 4.5,
        offset: Offset(0, 1),
      ),
      Shadow(
        color: Color(0x66000000),
        blurRadius: 1.5,
        offset: Offset(0, 0.5),
      ),
    ],
  );

  /// Builds a calibrated [WallpaperAdaptiveStyle] from a normalized perceived
  /// luminance value in `[0.0, 1.0]`.
  factory WallpaperAdaptiveStyle.fromLuminance(double rawLuminance) {
    final lum = rawLuminance.clamp(0.0, 1.0);
    final isLight = lum >= 0.50;

    if (isLight) {
      // Brighter photos receive slightly denser smoked glass (0.56 .. 0.68)
      // while remaining unmistakably translucent.
      final t = ((lum - 0.50) / 0.50).clamp(0.0, 1.0);
      final fillAlpha = 0.56 + (0.12 * t);
      return WallpaperAdaptiveStyle(
        isLightWallpaper: true,
        luminance: lum,
        glassFill: Color.fromRGBO(10, 13, 20, fillAlpha),
        glassBorder: Color.fromRGBO(59, 130, 246, 0.26 + (0.10 * t)),
        primaryTextColor: Colors.white,
        secondaryTextColor: const Color.fromRGBO(255, 255, 255, 0.88),
        accentColor: const Color(0xFF38BDF8),
        textShadows: lightDefault.textShadows,
      );
    }

    // Dark-to-mid wallpapers keep a lighter frosted tint (0.34 .. 0.46) so
    // custom photos shine through clearly.
    final t = (lum / 0.50).clamp(0.0, 1.0);
    final fillAlpha = 0.34 + (0.12 * t);
    return WallpaperAdaptiveStyle(
      isLightWallpaper: false,
      luminance: lum,
      glassFill: Color.fromRGBO(10, 13, 20, fillAlpha),
      glassBorder: Color.fromRGBO(34, 211, 238, 0.24 + (0.08 * (1.0 - t))),
      primaryTextColor: Colors.white,
      secondaryTextColor: const Color.fromRGBO(255, 255, 255, 0.80),
      accentColor: const Color(0xFF22D3EE),
      textShadows: darkDefault.textShadows,
    );
  }
}

/// Decodes a custom wallpaper file down to a 32x32 sample and computes its
/// average perceived luminance (`0.2126*R + 0.7152*G + 0.0722*B`).
class WallpaperLuminanceService {
  const WallpaperLuminanceService._();

  static Future<WallpaperAdaptiveStyle> analyzeFile(String? imagePath) async {
    if (kIsWeb) return WallpaperAdaptiveStyle.darkDefault;
    final trimmed = imagePath?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return WallpaperAdaptiveStyle.darkDefault;
    }

    const maxWallpaperAnalyzeBytes = 20 * 1024 * 1024;
    final file = File(trimmed);
    if (FileSystemEntity.isLinkSync(file.path) || !await file.exists()) {
      return WallpaperAdaptiveStyle.darkDefault;
    }
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size <= 0 ||
        stat.size > maxWallpaperAnalyzeBytes) {
      return WallpaperAdaptiveStyle.darkDefault;
    }

    ui.Codec? codec;
    ui.Image? image;
    try {
      final builder = BytesBuilder(copy: false);
      var readTotal = 0;
      await for (final chunk in file.openRead()) {
        readTotal += chunk.length;
        if (readTotal > maxWallpaperAnalyzeBytes) {
          return WallpaperAdaptiveStyle.darkDefault;
        }
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) return WallpaperAdaptiveStyle.darkDefault;

      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 32,
        targetHeight: 32,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;

      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null || byteData.lengthInBytes < 4) {
        return WallpaperAdaptiveStyle.darkDefault;
      }

      final rgba = byteData.buffer.asUint8List();
      var weightedLuminanceSum = 0.0;
      var weightSum = 0.0;

      for (var i = 0; i + 3 < rgba.length; i += 4) {
        final r = rgba[i] / 255.0;
        final g = rgba[i + 1] / 255.0;
        final b = rgba[i + 2] / 255.0;
        final a = rgba[i + 3] / 255.0;
        if (a <= 0.01) continue;

        final lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        weightedLuminanceSum += lum * a;
        weightSum += a;
      }

      if (weightSum <= 0.0) {
        return WallpaperAdaptiveStyle.darkDefault;
      }

      final avgLuminance = (weightedLuminanceSum / weightSum).clamp(0.0, 1.0);
      return WallpaperAdaptiveStyle.fromLuminance(avgLuminance);
    } catch (_) {
      return WallpaperAdaptiveStyle.darkDefault;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }
}
