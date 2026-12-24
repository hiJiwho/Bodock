import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_standalone/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _zipBytes(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('BodockStandaloneLaunchConfig parses CLI args and dart-define fallbacks', () {
    final cfg = BodockStandaloneLaunchConfig.parse(
      const [
        '--bdm=/tmp/tbp-viewer.flutter.BDM',
        '--module=tbp-viewer',
        '--title=TextBook Pro Standalone',
      ],
    );
    expect(cfg.bdmFilePath, '/tmp/tbp-viewer.flutter.BDM');
    expect(cfg.moduleId, 'tbp-viewer');
    expect(cfg.title, 'TextBook Pro Standalone');
    expect(cfg.toSource(), isNotNull);

    final fallback = BodockStandaloneLaunchConfig.parse(
      const [],
      definedBdmAsset: 'assets/pdf-viewer.flutter.BDM',
      definedModuleId: 'pdf-viewer',
    );
    expect(fallback.bdmAssetPath, 'assets/pdf-viewer.flutter.BDM');
    expect(fallback.toSource(), isNotNull);
  });

  testWidgets('BodockStandaloneRunnerApp shows guidance screen when no BDM is configured', (tester) async {
    await tester.pumpWidget(
      const BodockStandaloneRunnerApp(
        launchConfig: BodockStandaloneLaunchConfig(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bo-dock Standalone'), findsOneWidget);
    expect(
      find.text('BDM 패키지를 지정해 Standalone 앱으로 실행하세요.'),
      findsOneWidget,
    );
  });

  testWidgets('BodockStandaloneApp mounts a real .web.BDM ZIP with standalone BodockSDK prelude', (tester) async {
    String? receivedHtml;
    final webZip = _zipBytes({
      'manifest.json': utf8.encode(jsonEncode({
        'id': 'standalone-demo-web',
        'name': 'Standalone Demo Web',
        'version': '1.0.0',
        'tier': 'third',
        'format': 'web.BDM',
      })),
      'index.html': utf8.encode(
        '<!doctype html><html><head></head><body><p>Demo</p></body></html>',
      ),
    });

    await tester.pumpWidget(
      BodockStandaloneApp(
        source: BodockStandaloneBdmSource.bytes(
          webZip,
          fileName: 'standalone-demo-web.web.BDM',
        ),
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        onOpenWebView: (html, url, moduleId) {
          receivedHtml = html;
          return Text('mounted:$moduleId');
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('mounted:standalone-demo-web'), findsOneWidget);
    expect(receivedHtml, contains('sdk.hostMode = "standalone"'));
    expect(receivedHtml, contains('sdk.can = function'));
  });
}
