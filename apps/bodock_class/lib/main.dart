import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' as flutter_material
    show DefaultMaterialLocalizations;
import 'package:material_ui/material_ui.dart';

import 'screens/bodock_class_shell.dart';
import 'screens/home_screen.dart';
import 'services/deep_link_service.dart';
import 'theme/aosp_theme.dart';
import 'theme/boardest_theme.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  installBodockGlobalErrorHandlers(appTag: 'Bo-dock Class');
  installBodockHttpOverrides();
  BodockSafePrefsGuard.ensureHealthyStartupPrefsSync();

  final subWindowArgs = BodockSubWindowArgs.tryParse(args);
  if (subWindowArgs != null) {
    runApp(
      BodockModuleSubWindowApp(
        args: subWindowArgs,
      ),
    );
    return;
  }

  final initialDeepLink = BodockDeepLinkService.extractInitialDeepLinkArg(args);
  runApp(BodockClassApp(initialDeepLink: initialDeepLink));
}

class _AospScrollBehavior extends MaterialScrollBehavior {
  const _AospScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class BodockClassApp extends StatelessWidget {
  const BodockClassApp({super.key, this.initialDeepLink});

  final String? initialDeepLink;

  @override
  Widget build(BuildContext context) {
    final a11y = BodockAccessibilityFlags.of(context);
    return MaterialApp(
      title: 'Bo-dock',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _AospScrollBehavior(),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        flutter_material.DefaultMaterialLocalizations.delegate,
      ],
      theme: BoardestTokens.darkFor(
        highContrast: a11y.highContrast,
        boldText: a11y.boldText,
      ),
      highContrastTheme: BoardestTokens.darkFor(
        highContrast: true,
        boldText: a11y.boldText,
      ),
      highContrastDarkTheme: BoardestTokens.darkFor(
        highContrast: true,
        boldText: a11y.boldText,
      ),
      home: BodockClassShell(initialDeepLink: initialDeepLink),
    );
  }
}

/// Preserved for existing AOSP Launcher3 widget tests compatibility.
class Launcher3App extends StatelessWidget {
  const Launcher3App({super.key});

  @override
  Widget build(BuildContext context) {
    final a11y = BodockAccessibilityFlags.of(context);
    final baseTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorSchemeSeed: AospThemeTokens.systemPrimaryDark,
      scaffoldBackgroundColor: AospThemeTokens.systemSurfaceDark,
      fontFamily: BoardestTokens.fontFamily,
      fontFamilyFallback: BoardestTokens.fontFamilyFallback,
    );
    return MaterialApp(
      title: 'Bo-dock',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _AospScrollBehavior(),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        flutter_material.DefaultMaterialLocalizations.delegate,
      ],
      theme: applyClassAccessibilityTheme(
        baseTheme,
        highContrast: a11y.highContrast,
        boldText: a11y.boldText,
        accentColor: AospThemeTokens.systemPrimaryDark,
      ),
      highContrastDarkTheme: applyClassAccessibilityTheme(
        baseTheme,
        highContrast: true,
        boldText: a11y.boldText,
        accentColor: AospThemeTokens.systemPrimaryDark,
      ),
      home: const HomeScreen(),
    );
  }
}
