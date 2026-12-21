import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

/// Boardest look & feel (ported from Boardest/packages/common/bst_ui AppTheme
/// and boardest_student: dark navy surfaces, violet/teal/cyan accents).
class BoardestTokens {
  static const bg = Color(0xFF0F0E17);
  static const navBg = Color(0xFF141926);
  static const card = Color(0xFF161922);
  static const primary = Color(0xFF7F5AF0);
  static const secondary = Color(0xFF2EC4B6);
  static const accent = Color(0xFF00F5D4);
  static const fontFamily = 'SiwonhanSeolreim';
  static const List<String> fontFamilyFallback = <String>[
    bodockKoreanFontFamily,
    'Noto Sans KR',
    'Malgun Gothic',
    'Apple SD Gothic Neo',
    'sans-serif',
  ];

  static ThemeData get dark {
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: Brightness.dark,
      primary: primary,
      secondary: secondary,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      cardTheme: CardThemeData(
        elevation: 4,
        color: card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navBg,
        indicatorColor: accent.withValues(alpha: 0.2),
        elevation: 0,
      ),
    );
  }

  static ThemeData darkFor({
    bool highContrast = false,
    bool boldText = false,
  }) {
    return applyClassAccessibilityTheme(
      dark,
      highContrast: highContrast,
      boldText: boldText,
      accentColor: accent,
    );
  }
}

/// Boardest `AppCard` equivalent.
class BoardestCard extends StatelessWidget {
  const BoardestCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) =>
      Card(child: Padding(padding: padding, child: child));
}


TextStyle? _boostClassTextStyle(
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
/// enhancements onto a `material_ui` [ThemeData] without altering default visuals.
ThemeData applyClassAccessibilityTheme(
  ThemeData base, {
  required bool highContrast,
  required bool boldText,
  Color? accentColor,
}) {
  final isDark = base.brightness == Brightness.dark;
  final effectiveAccent = accentColor ?? base.colorScheme.secondary;
  var result = base.copyWith(
    focusColor: effectiveAccent.withValues(alpha: highContrast ? 0.36 : 0.22),
  );
  if (!highContrast && !boldText) return result;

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
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: strongOutline, width: 1.5),
          );
    result = result.copyWith(
      colorScheme: scheme,
      dividerColor: strongOutline,
      dividerTheme: result.dividerTheme.copyWith(
        color: strongOutline,
        thickness: 1.5,
      ),
      cardTheme: result.cardTheme.copyWith(shape: cardShape),
    );
  }

  final tt = result.textTheme;
  result = result.copyWith(
    textTheme: tt.copyWith(
      displayLarge: _boostClassTextStyle(tt.displayLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      displayMedium: _boostClassTextStyle(tt.displayMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      displaySmall: _boostClassTextStyle(tt.displaySmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      headlineLarge: _boostClassTextStyle(tt.headlineLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      headlineMedium: _boostClassTextStyle(tt.headlineMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      headlineSmall: _boostClassTextStyle(tt.headlineSmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      titleLarge: _boostClassTextStyle(tt.titleLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      titleMedium: _boostClassTextStyle(tt.titleMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      titleSmall: _boostClassTextStyle(tt.titleSmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      bodyLarge: _boostClassTextStyle(tt.bodyLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      bodyMedium: _boostClassTextStyle(tt.bodyMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      bodySmall: _boostClassTextStyle(tt.bodySmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      labelLarge: _boostClassTextStyle(tt.labelLarge, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      labelMedium: _boostClassTextStyle(tt.labelMedium, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
      labelSmall: _boostClassTextStyle(tt.labelSmall, boldText: boldText, highContrast: highContrast, highContrastFg: strongFg),
    ),
  );
  return result;
}
