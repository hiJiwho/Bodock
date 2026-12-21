import 'package:flutter/material.dart';

import 'bodock_design_system.dart';

/// Resolved platform accessibility preferences from [MediaQuery].
///
/// Uses `MediaQuery.maybe*` helpers so isolated widget tests without a
/// [MediaQuery] ancestor never throw.
@immutable
class BodockAccessibilityFlags {
  const BodockAccessibilityFlags({
    required this.highContrast,
    required this.boldText,
    required this.disableAnimations,
  });

  static const BodockAccessibilityFlags standard = BodockAccessibilityFlags(
    highContrast: false,
    boldText: false,
    disableAnimations: false,
  );

  final bool highContrast;
  final bool boldText;
  final bool disableAnimations;

  static BodockAccessibilityFlags of(BuildContext context) {
    return BodockAccessibilityFlags(
      highContrast: MediaQuery.maybeHighContrastOf(context) ?? false,
      boldText: MediaQuery.maybeBoldTextOf(context) ?? false,
      disableAnimations:
          (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
          bodockLowSpecModeOf(context),
    );
  }
}

/// Inherited scope exposing Bo-dock's persisted low-spec / performance mode.
///
/// When [enabled] is `true`, [bodockLowSpecModeOf] and [bodockDisableAnimationsOf]
/// both return `true`, disabling heavy animations, blurs, and frequent timers
/// consistently across the kernel and shell without breaking core classroom flows.
class BodockLowSpecScope extends InheritedWidget {
  const BodockLowSpecScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<BodockLowSpecScope>();
    return scope?.enabled ?? false;
  }

  @override
  bool updateShouldNotify(BodockLowSpecScope oldWidget) =>
      oldWidget.enabled != enabled;
}

/// Returns `true` when Bo-dock's low-spec / performance mode is active.
bool bodockLowSpecModeOf(BuildContext context) {
  return BodockLowSpecScope.of(context);
}

/// Returns `true` when the platform or user requests reduced/disabled motion
/// or when Bo-dock's low-spec / performance mode is active.
bool bodockDisableAnimationsOf(BuildContext context) {
  return (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      bodockLowSpecModeOf(context);
}

/// Returns `true` when high-contrast mode is active.
bool bodockHighContrastOf(BuildContext context) {
  return MediaQuery.maybeHighContrastOf(context) ?? false;
}

/// Returns `true` when bold text is requested by the platform.
bool bodockBoldTextOf(BuildContext context) {
  return MediaQuery.maybeBoldTextOf(context) ?? false;
}

/// Returns [Duration.zero] when reduced motion is active, otherwise [normal].
Duration bodockMotionDuration(BuildContext context, Duration normal) {
  return bodockDisableAnimationsOf(context) ? Duration.zero : normal;
}

/// Returns [AnimationStyle.noAnimation] when reduced motion is active,
/// otherwise `null` so Flutter uses the default sheet/popup animation.
AnimationStyle? bodockSheetAnimationStyle(BuildContext context) {
  return bodockDisableAnimationsOf(context) ? AnimationStyle.noAnimation : null;
}

/// Navigates a [PageController] respecting [MediaQuery.disableAnimationsOf].
///
/// Uses [PageController.jumpToPage] when animations are disabled to avoid
/// Flutter's `duration > Duration.zero` assertion in `animateToPage`.
void bodockGoToPage(
  PageController controller,
  int page, {
  required BuildContext context,
  required Duration duration,
  Curve curve = Curves.easeOutCubic,
}) {
  if (!controller.hasClients) return;
  if (bodockDisableAnimationsOf(context) || duration <= Duration.zero) {
    controller.jumpToPage(page);
  } else {
    controller.animateToPage(page, duration: duration, curve: curve);
  }
}

/// Scrolls a [ScrollController] respecting [MediaQuery.disableAnimationsOf].
///
/// Uses [ScrollController.jumpTo] when animations are disabled to avoid
/// Flutter's `duration > Duration.zero` assertion in `animateTo`.
void bodockScrollToOffset(
  ScrollController controller,
  double offset, {
  required BuildContext context,
  required Duration duration,
  Curve curve = Curves.easeOutCubic,
}) {
  if (!controller.hasClients) return;
  if (bodockDisableAnimationsOf(context) || duration <= Duration.zero) {
    controller.jumpTo(offset);
  } else {
    controller.animateTo(offset, duration: duration, curve: curve);
  }
}

/// Boosts subtle font weights cleanly when platform bold-text mode is active.
FontWeight bodockBoostFontWeight(
  FontWeight base, {
  required bool boldText,
}) {
  if (!boldText) return base;
  return switch (base) {
    FontWeight.w100 || FontWeight.w200 || FontWeight.w300 => FontWeight.w500,
    FontWeight.w400 => FontWeight.w600,
    FontWeight.w500 => FontWeight.w700,
    FontWeight.w600 => FontWeight.w800,
    _ => base,
  };
}

/// Resolves a border [BorderSide] with stronger contrast and thickness in
/// high-contrast mode while keeping default styling unchanged.
BorderSide bodockBorderSide(
  BuildContext context,
  Color normalColor, {
  double width = 1.0,
  Color? highContrastColor,
  double highContrastWidth = 2.0,
}) {
  if (!bodockHighContrastOf(context)) {
    return BorderSide(color: normalColor, width: width);
  }
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final effectiveColor = highContrastColor ??
      (isDark ? BodockColors.textPrimary : const Color(0xFF1A1B20));
  return BorderSide(
    color: effectiveColor,
    width: highContrastWidth > width ? highContrastWidth : width,
  );
}

/// Resolves a border [Color] with stronger contrast in high-contrast mode.
Color bodockOutlineColor(
  BuildContext context,
  Color normalColor, {
  Color? highContrastColor,
}) {
  if (!bodockHighContrastOf(context)) return normalColor;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return highContrastColor ??
      (isDark ? BodockColors.textPrimary : const Color(0xFF1A1B20));
}

TextStyle? _boostTextStyle(
  TextStyle? style, {
  required bool boldText,
  required bool highContrast,
  required Color highContrastFg,
}) {
  if (style == null) return null;
  var next = style;
  if (boldText) {
    next = next.copyWith(
      fontWeight: bodockBoostFontWeight(
        style.fontWeight ?? FontWeight.w400,
        boldText: true,
      ),
    );
  }
  if (highContrast && style.color != null) {
    next = next.copyWith(color: highContrastFg);
  }
  return next;
}

/// Applies non-disruptive high-contrast, bold-text, and visible keyboard focus
/// enhancements onto an existing [ThemeData] using existing palette tokens.
ThemeData bodockApplyAccessibility(
  ThemeData base, {
  required bool highContrast,
  required bool boldText,
  Color? accentColor,
}) {
  final isDark = base.brightness == Brightness.dark;
  final effectiveAccent = accentColor ?? base.colorScheme.secondary;
  final focusHighlight = effectiveAccent.withValues(
    alpha: highContrast ? 0.36 : 0.22,
  );

  // Always ensure keyboard focus is clearly visible on dark/light surfaces.
  var result = base.copyWith(
    focusColor: focusHighlight,
  );

  if (!highContrast && !boldText) {
    return result;
  }

  final strongOutline = isDark
      ? BodockColors.textSecondary
      : const Color(0xFF1A1B20);
  final strongFg = isDark
      ? BodockColors.textPrimary
      : const Color(0xFF1A1B20);

  if (highContrast) {
    final scheme = result.colorScheme.copyWith(
      outline: strongOutline,
      outlineVariant: strongOutline,
      onSurface: strongFg,
      onSurfaceVariant: strongFg,
    );
    final existingCardShape = result.cardTheme.shape;
    final ShapeBorder cardShape = existingCardShape is RoundedRectangleBorder
        ? existingCardShape.copyWith(
            side: BorderSide(color: strongOutline, width: 1.5),
          )
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: strongOutline, width: 1.5),
          );

    result = result.copyWith(
      colorScheme: scheme,
      dividerColor: strongOutline,
      dividerTheme: result.dividerTheme.copyWith(
        color: strongOutline,
        thickness: 1.5,
      ),
      cardTheme: result.cardTheme.copyWith(
        shape: cardShape,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return BorderSide(color: effectiveAccent, width: 2.0);
            }
            return BorderSide.none;
          }),
        ),
      ),
    );
  }

  if (boldText || highContrast) {
    final tt = result.textTheme;
    result = result.copyWith(
      textTheme: tt.copyWith(
        displayLarge: _boostTextStyle(tt.displayLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        displayMedium: _boostTextStyle(tt.displayMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        displaySmall: _boostTextStyle(tt.displaySmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        headlineLarge: _boostTextStyle(tt.headlineLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        headlineMedium: _boostTextStyle(tt.headlineMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        headlineSmall: _boostTextStyle(tt.headlineSmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        titleLarge: _boostTextStyle(tt.titleLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        titleMedium: _boostTextStyle(tt.titleMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        titleSmall: _boostTextStyle(tt.titleSmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        bodyLarge: _boostTextStyle(tt.bodyLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        bodyMedium: _boostTextStyle(tt.bodyMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        bodySmall: _boostTextStyle(tt.bodySmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        labelLarge: _boostTextStyle(tt.labelLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        labelMedium: _boostTextStyle(tt.labelMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
        labelSmall: _boostTextStyle(tt.labelSmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      ),
    );
  }

  return result;
}
