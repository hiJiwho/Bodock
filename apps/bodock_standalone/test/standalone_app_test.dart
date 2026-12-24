import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_standalone/main.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('BodockStandaloneLaunchConfig parses CLI args and dart-define fallbacks', () {
    final cliConfig = BodockStandaloneLaunchConfig.parse(
      const [
        '--bdm=/tmp/tbp-viewer.flutter.BDM',
        '--module=tbp-viewer',
        '--title=TBP Standalone',
      ],
    );
    expect(cliConfig.bdmFilePath, '/tmp/tbp-viewer.flutter.BDM');
    expect(cliConfig.moduleId, 'tbp-viewer');
    expect(cliConfig.title, 'TBP Standalone');

    final defineConfig = BodockStandaloneLaunchConfig.parse(
      const [],
      definedBdmAsset: 'assets/pdf-viewer.flutter.BDM',
      definedTitle: 'PDF Standalone',
    );
    expect(defineConfig.bdmAssetPath, 'assets/pdf-viewer.flutter.BDM');
    expect(defineConfig.title, 'PDF Standalone');
  });

  testWidgets('BodockStandaloneRunnerApp shows guidance when no BDM is given', (
    tester,
  ) async {
    await tester.pumpWidget(
      const BodockStandaloneRunnerApp(
        launchConfig: BodockStandaloneLaunchConfig(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bo-dock Standalone'), findsOneWidget);
    expect(find.textContaining('BDM 패키지를 지정'), findsOneWidget);
  });

  testWidgets('BodockStandaloneRunnerApp boots a compiled .flutter.BDM module', (
    tester,
  ) async {
    final compiler = Compiler()
      ..addPlugin(flutterEvalPlugin)
      ..addPlugin(const BodockEvalPlugin.compileOnly());
    final program = compiler.compile({
      'pdf_viewer': {
        'main.dart': '''
import 'package:flutter/material.dart';

Widget buildRoot() {
  return const Center(child: Text('PDF_STANDALONE_OK'));
}
''',
      },
    });
    final rawEvc = program.write().buffer.asUint8List();
    final encrypted = BodockModuleCrypto.encrypt(
      plaintext: rawEvc,
      moduleId: 'pdf-viewer',
    );

    await tester.pumpWidget(
      BodockStandaloneRunnerApp(
        launchConfig: const BodockStandaloneLaunchConfig(title: 'PDF 뷰어'),
        sourceOverride: BodockStandaloneBdmSource.bytes(
          encrypted,
          fileName: 'pdf-viewer.flutter.BDM',
        ),
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PDF_STANDALONE_OK'), findsOneWidget);
    expect(find.text('Standalone'), findsOneWidget);
  });
}
