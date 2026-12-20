import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Compact mobile width breakpoint (e.g., 360px–480px phones).
const double kCompactMobileBreakpoint = 480.0;

/// Standard mobile vs tablet/desktop breakpoint.
const double kMobileBreakpoint = 600.0;

/// Minimum accessible touch target size (logical pixels).
const double kMinTouchTarget = 44.0;

/// Returns true when [width] is within the compact phone range (< 480px).
bool isCompactMobileWidth(double width) => width < kCompactMobileBreakpoint;

/// Returns true when [width] is within the mobile range (< 600px).
bool isMobileWidth(double width) => width < kMobileBreakpoint;

/// Returns true when viewport [height] is short (e.g., 640px phones or keyboard open).
bool isShortViewport(double height) => height < 700.0;

/// Returns compact dialog inset padding on narrow screens while preserving
/// comfortable defaults on tablet/desktop viewports (>= 600px).
EdgeInsets responsiveDialogInsetPadding(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  if (size.width < 420.0) {
    return const EdgeInsets.symmetric(horizontal: 14.0, vertical: 16.0);
  }
  if (size.width < kMobileBreakpoint) {
    return const EdgeInsets.symmetric(horizontal: 20.0, vertical: 20.0);
  }
  return const EdgeInsets.symmetric(horizontal: 40.0, vertical: 24.0);
}

/// Minimum 44x44 touch target constraints.
BoxConstraints minTouchConstraints({
  double minWidth = kMinTouchTarget,
  double minHeight = kMinTouchTarget,
}) {
  return BoxConstraints(
    minWidth: math.max(kMinTouchTarget, minWidth),
    minHeight: math.max(kMinTouchTarget, minHeight),
  );
}

/// Returns a clamped text scale factor for layout reserve calculations so
/// extreme accessibility scaling does not trigger RenderFlex overflows.
double clampedTextScale(BuildContext context, {double maxScale = 1.6}) {
  return MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, maxScale);
}
