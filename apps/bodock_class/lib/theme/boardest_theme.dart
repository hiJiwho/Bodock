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
