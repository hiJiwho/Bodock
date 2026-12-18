import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' as flutter_material
    show DefaultMaterialLocalizations;
import 'package:material_ui/material_ui.dart';

import 'screens/bodock_class_shell.dart';
import 'screens/home_screen.dart';
import 'theme/aosp_theme.dart';
import 'theme/boardest_theme.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  installBodockHttpOverrides();

  final subWindowArgs = BodockSubWindowArgs.tryParse(args);
  if (subWindowArgs != null) {
    runApp(
      BodockModuleSubWindowApp(
        args: subWindowArgs,
      ),
    );
    return;
  }

  runApp(const BodockClassApp());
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
  const BodockClassApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bo-dock',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _AospScrollBehavior(),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        flutter_material.DefaultMaterialLocalizations.delegate,
      ],
      theme: BoardestTokens.dark,
      home: const BodockClassShell(),
    );
  }
}

/// Preserved for existing AOSP Launcher3 widget tests compatibility.
class Launcher3App extends StatelessWidget {
  const Launcher3App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bo-dock',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _AospScrollBehavior(),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        flutter_material.DefaultMaterialLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: AospThemeTokens.systemPrimaryDark,
        scaffoldBackgroundColor: AospThemeTokens.systemSurfaceDark,
      ),
      home: const HomeScreen(),
    );
  }
}
