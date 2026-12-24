import 'dart:convert';
import 'dart:io';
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

  test('BodockStandaloneLaunchConfig parses CLI args, dart-define, and Web ?bdm= query params', () {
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

    final webQuery = BodockStandaloneLaunchConfig.parse(
      const [],
      browserUri: Uri.parse(
        'https://standalone.example.com/?bdm=https%3A%2F%2Fcdn.example.com%2Ftimer.web.BDM&module=timer&title=Web%20Timer',
      ),
    );
    expect(webQuery.bdmUrl, 'https://cdn.example.com/timer.web.BDM');
    expect(webQuery.bdmFromQuery, isTrue);
    expect(webQuery.moduleId, 'timer');
    expect(webQuery.title, 'Web Timer');
    final webSource = webQuery.toSource();
    expect(webSource, isNotNull);
    expect(webSource!.url, 'https://cdn.example.com/timer.web.BDM');

    final positional = BodockStandaloneLaunchConfig.parse(
      const [r'C:\Users\teacher\Downloads\demo.flutter.BDM'],
    );
    expect(positional.bdmFilePath, r'C:\Users\teacher\Downloads\demo.flutter.BDM');
  });

  test('bodockRequiresCrossOriginBdmConfirmation distinguishes same-origin, allowlisted, and cross-origin URLs', () {
    final appOrigin = Uri.parse('https://standalone.example.com/app/');
    expect(
      bodockRequiresCrossOriginBdmConfirmation(
        'https://standalone.example.com/mods/demo.web.BDM',
        currentOriginUri: appOrigin,
      ),
      isFalse,
    );
    expect(
      bodockRequiresCrossOriginBdmConfirmation(
        './mods/demo.web.BDM',
        currentOriginUri: appOrigin,
      ),
      isFalse,
    );
    expect(
      bodockRequiresCrossOriginBdmConfirmation(
        'https://cdn.example.com/mods/demo.web.BDM',
        currentOriginUri: appOrigin,
      ),
      isTrue,
    );
    expect(
      bodockRequiresCrossOriginBdmConfirmation(
        'https://cdn.example.com/mods/demo.web.BDM',
        currentOriginUri: appOrigin,
        allowedOrigins: const {'https://cdn.example.com'},
      ),
      isFalse,
    );
  });

  testWidgets('BodockStandaloneRunnerApp shows guidance screen with BDM file picker button when no BDM is configured', (tester) async {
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
    expect(
      find.byKey(const Key('bodock_standalone_pick_bdm_button')),
      findsOneWidget,
    );
    expect(find.text('BDM 파일 선택'), findsOneWidget);
  });

  testWidgets('Tapping BDM 파일 선택 mounts a picked .web.BDM package with standalone prelude', (tester) async {
    String? receivedHtml;
    final webZip = _zipBytes({
      'manifest.json': utf8.encode(jsonEncode({
        'id': 'picked-demo-web',
        'name': 'Picked Demo Web',
        'version': '1.0.0',
        'tier': 'third',
        'format': 'web.BDM',
      })),
      'index.html': utf8.encode(
        '<!doctype html><html><head></head><body><p>Picked</p></body></html>',
      ),
    });

    await tester.pumpWidget(
      BodockStandaloneRunnerApp(
        launchConfig: const BodockStandaloneLaunchConfig(),
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        onPickBdmFile: () async => BodockPickedFile(
          name: 'picked-demo-web.web.BDM',
          bytes: webZip,
        ),
        onOpenWebView: (html, url, moduleId) {
          receivedHtml = html;
          return Text('picked-mounted:$moduleId');
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('bodock_standalone_pick_bdm_button')));
    await tester.pumpAndSettle();

    expect(find.text('picked-mounted:picked-demo-web'), findsOneWidget);
    expect(receivedHtml, contains('sdk.hostMode = "standalone"'));
    expect(receivedHtml, contains('E_HOST_API_UNAVAILABLE'));
    expect(
      find.byKey(const Key('bodock_standalone_switch_bdm_button')),
      findsOneWidget,
    );
  });

  testWidgets('Cross-origin ?bdm=<https-url> requires explicit confirmation before fetch and scrubs param on launch', (tester) async {
    final scrubbed = <List<String>>[];
    bodockWebDebugOnScrubQueryParams = scrubbed.add;
    addTearDown(() => bodockWebDebugOnScrubQueryParams = null);

    var fetchCount = 0;
    final webZip = _zipBytes({
      'manifest.json': utf8.encode(jsonEncode({
        'id': 'query-demo-web',
        'name': 'Query Demo Web',
        'version': '1.0.0',
        'tier': 'third',
        'format': 'web.BDM',
      })),
      'index.html': utf8.encode(
        '<!doctype html><html><head></head><body><p>From URL</p></body></html>',
      ),
    });

    final cfg = BodockStandaloneLaunchConfig.parse(
      const [],
      browserUri: Uri.parse(
        'https://standalone.example.com/?bdm=https%3A%2F%2Fcdn.example.com%2Fquery-demo-web.web.BDM',
      ),
    );

    await tester.pumpWidget(
      BodockStandaloneRunnerApp(
        launchConfig: cfg,
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        urlLoader: (uri) async {
          fetchCount++;
          expect(uri.toString(), 'https://cdn.example.com/query-demo-web.web.BDM');
          return webZip;
        },
        onOpenWebView: (html, url, moduleId) => Text('url-mounted:$moduleId'),
      ),
    );
    await tester.pumpAndSettle();

    // Cross-origin URL MUST NOT fetch until user confirms.
    expect(fetchCount, 0);
    expect(
      find.byKey(const Key('bodock_standalone_cross_origin_confirm_view')),
      findsOneWidget,
    );
    expect(find.text('외부 출처 BDM 모듈을 실행하시겠습니까?'), findsOneWidget);

    // Confirm -> fetches, scrubs bdm=, and mounts.
    await tester.tap(
      find.byKey(const Key('bodock_standalone_confirm_remote_bdm_button')),
    );
    await tester.pumpAndSettle();

    expect(fetchCount, 1);
    expect(find.text('url-mounted:query-demo-web'), findsOneWidget);
    expect(scrubbed, isNotEmpty);
    expect(scrubbed.last, contains('bdm'));
  });

  testWidgets('Cancelling cross-origin ?bdm= confirmation scrubs param and returns to file picker screen', (tester) async {
    final scrubbed = <List<String>>[];
    bodockWebDebugOnScrubQueryParams = scrubbed.add;
    addTearDown(() => bodockWebDebugOnScrubQueryParams = null);

    var fetchCount = 0;
    final cfg = BodockStandaloneLaunchConfig.parse(
      const [],
      browserUri: Uri.parse(
        'https://standalone.example.com/?bdm=https%3A%2F%2Fcdn.example.com%2Funtrusted.web.BDM',
      ),
    );

    await tester.pumpWidget(
      BodockStandaloneRunnerApp(
        launchConfig: cfg,
        urlLoader: (uri) async {
          fetchCount++;
          return Uint8List(0);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('bodock_standalone_cancel_remote_bdm_button')),
    );
    await tester.pumpAndSettle();

    expect(fetchCount, 0);
    expect(scrubbed, isNotEmpty);
    expect(scrubbed.last, contains('bdm'));
    expect(
      find.byKey(const Key('bodock_standalone_pick_bdm_button')),
      findsOneWidget,
    );
  });

  testWidgets('Same-origin ?bdm= loads immediately without cross-origin confirmation prompt', (tester) async {
    final webZip = _zipBytes({
      'manifest.json': utf8.encode(jsonEncode({
        'id': 'same-origin-web',
        'name': 'Same Origin Web',
        'version': '1.0.0',
        'tier': 'third',
        'format': 'web.BDM',
      })),
      'index.html': utf8.encode('<html><body>Same Origin</body></html>'),
    });

    final cfg = BodockStandaloneLaunchConfig.parse(
      const [],
      browserUri: Uri.parse(
        'https://standalone.example.com/?bdm=https%3A%2F%2Fstandalone.example.com%2Fmods%2Fsame-origin-web.web.BDM',
      ),
    );

    await tester.pumpWidget(
      BodockStandaloneRunnerApp(
        launchConfig: cfg,
        hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
        urlLoader: (uri) async => webZip,
        onOpenWebView: (html, url, moduleId) => Text('same-mounted:$moduleId'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('bodock_standalone_cross_origin_confirm_view')),
      findsNothing,
    );
    expect(find.text('same-mounted:same-origin-web'), findsOneWidget);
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

  test('BodockStandaloneLaunchConfig.parse supports space-separated CLI flags matching Windows runner', () {
    final cfg = BodockStandaloneLaunchConfig.parse(
      const [
        '--title',
        'My Standalone Viewer',
        '--bdm',
        r'C:\modules\demo.flutter.BDM',
        '--module',
        'demo-mod',
      ],
    );
    expect(cfg.title, 'My Standalone Viewer');
    expect(cfg.bdmFilePath, r'C:\modules\demo.flutter.BDM');
    expect(cfg.moduleId, 'demo-mod');

    final urlCfg = BodockStandaloneLaunchConfig.parse(
      const [
        '--bdm-url',
        'https://cdn.example.com/demo.web.BDM',
      ],
    );
    expect(urlCfg.bdmUrl, 'https://cdn.example.com/demo.web.BDM');

    final assetCfg = BodockStandaloneLaunchConfig.parse(
      const [
        '--bdm-asset',
        'assets/pdf-viewer.flutter.BDM',
      ],
    );
    expect(assetCfg.bdmAssetPath, 'assets/pdf-viewer.flutter.BDM');

    // Flag followed immediately by another flag must not swallow the next flag.
    final emptyValCfg = BodockStandaloneLaunchConfig.parse(
      const ['--title', '--bdm', 'C:/mods/a.BDM'],
    );
    expect(emptyValCfg.title, isNull);
    expect(emptyValCfg.bdmFilePath, 'C:/mods/a.BDM');
  });

  test('tools/pack_standalone_app.ps1 validates inputs and emits standalone_bundle.json', () {
    final script = File('../../tools/pack_standalone_app.ps1');
    expect(script.existsSync(), isTrue, reason: 'pack_standalone_app.ps1 must exist');
    final src = script.readAsStringSync();
    expect(src, contains(r'$BdmPath'));
    expect(src, contains(r'$StandaloneZip'));
    expect(src, contains(r'$StandaloneDir'));
    expect(src, contains(r'$OutputDir'));
    expect(src, contains('bodock_standalone.exe'));
    expect(src, contains('standalone_bundle.json'));
    expect(src, contains('Unsafe BDM file name'));
    // BDK-R7-03: overlap guards prevent self-deletion and self-archiving,
    // including relative paths under Windows PowerShell 5.1 ($PWD vs process CWD).
    expect(src, contains('Resolve-NormalizedPath'));
    expect(src, contains('GetUnresolvedProviderPathFromPSPath'));
    expect(src, contains('Test-PathInsideDirectory'));
    expect(src, contains('BdmPath must not be located inside OutputDir'));
    expect(src, contains('OutputDir must not be located inside StandaloneDir'));
    expect(src, contains('OutputZip must not be located inside OutputDir'));
  });
}
