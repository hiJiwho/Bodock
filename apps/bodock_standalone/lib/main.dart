import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';

const String _kDefinedBdmFile = String.fromEnvironment('BDM_FILE');
const String _kDefinedBdmAsset = String.fromEnvironment('BDM_ASSET');
const String _kDefinedModuleId = String.fromEnvironment('MODULE_ID');
const String _kDefinedTitle = String.fromEnvironment('APP_TITLE');

/// Parsed standalone launch configuration from CLI flags or `--dart-define`.
class BodockStandaloneLaunchConfig {
  const BodockStandaloneLaunchConfig({
    this.bdmFilePath,
    this.bdmAssetPath,
    this.moduleId,
    this.title,
  });

  final String? bdmFilePath;
  final String? bdmAssetPath;
  final String? moduleId;
  final String? title;

  BodockStandaloneBdmSource? toSource() {
    if (bdmFilePath != null && bdmFilePath!.trim().isNotEmpty) {
      return BodockStandaloneBdmSource.file(
        bdmFilePath!.trim(),
        moduleId: moduleId,
      );
    }
    if (bdmAssetPath != null && bdmAssetPath!.trim().isNotEmpty) {
      return BodockStandaloneBdmSource.asset(
        bdmAssetPath!.trim(),
        moduleId: moduleId,
      );
    }
    return null;
  }

  static BodockStandaloneLaunchConfig parse(
    List<String> args, {
    String definedBdmFile = _kDefinedBdmFile,
    String definedBdmAsset = _kDefinedBdmAsset,
    String definedModuleId = _kDefinedModuleId,
    String definedTitle = _kDefinedTitle,
  }) {
    String? bdmFile = definedBdmFile.trim().isNotEmpty ? definedBdmFile.trim() : null;
    String? bdmAsset = definedBdmAsset.trim().isNotEmpty ? definedBdmAsset.trim() : null;
    String? moduleId = definedModuleId.trim().isNotEmpty ? definedModuleId.trim() : null;
    String? title = definedTitle.trim().isNotEmpty ? definedTitle.trim() : null;

    for (final arg in args) {
      final trimmed = arg.trim();
      if (trimmed.startsWith('--bdm=')) {
        bdmFile = trimmed.substring('--bdm='.length).trim();
      } else if (trimmed.startsWith('--bdm-asset=')) {
        bdmAsset = trimmed.substring('--bdm-asset='.length).trim();
      } else if (trimmed.startsWith('--module=')) {
        moduleId = trimmed.substring('--module='.length).trim();
      } else if (trimmed.startsWith('--title=')) {
        title = trimmed.substring('--title='.length).trim();
      }
    }

    return BodockStandaloneLaunchConfig(
      bdmFilePath: bdmFile,
      bdmAssetPath: bdmAsset,
      moduleId: moduleId,
      title: title,
    );
  }
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final config = BodockStandaloneLaunchConfig.parse(args);
  runApp(BodockStandaloneRunnerApp(launchConfig: config));
}

/// Entry widget for `apps/bodock_standalone`.
class BodockStandaloneRunnerApp extends StatelessWidget {
  const BodockStandaloneRunnerApp({
    super.key,
    required this.launchConfig,
    this.sourceOverride,
    this.hostConfig = const BodockStandaloneHostConfig(),
  });

  final BodockStandaloneLaunchConfig launchConfig;
  final BodockStandaloneBdmSource? sourceOverride;
  final BodockStandaloneHostConfig hostConfig;

  @override
  Widget build(BuildContext context) {
    final source = sourceOverride ?? launchConfig.toSource();
    if (source != null) {
      return BodockStandaloneApp(
        source: source,
        title: launchConfig.title,
        hostConfig: hostConfig,
      );
    }

    return MaterialApp(
      title: launchConfig.title ?? 'Bo-dock Standalone',
      debugShowCheckedModeBanner: false,
      theme: bodockThemeData(),
      home: Scaffold(
        backgroundColor: BodockSurfaceTokens.bg,
        appBar: AppBar(
          title: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.apps_rounded, size: 20),
              SizedBox(width: 8),
              Text('Bo-dock Standalone'),
            ],
          ),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.extension_rounded, size: 48, color: Colors.teal),
                SizedBox(height: 16),
                Text(
                  'BDM 패키지를 지정해 Standalone 앱으로 실행하세요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 8),
                Text(
                  '예: --bdm=tbp-viewer.flutter.BDM 또는 --dart-define=BDM_ASSET=assets/pdf-viewer.flutter.BDM',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
