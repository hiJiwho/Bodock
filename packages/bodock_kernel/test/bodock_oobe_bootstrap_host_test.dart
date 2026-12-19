import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
      'pending:true OOBE skips iframe/probe on web and renders built-in Flutter OOBE',
      (tester) async {
    var probeCalled = false;
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    const pendingOobe = BodockModuleManifest(
      id: 'oobe',
      name: 'Bo-dock OOBE Setup',
      version: '1.0.0',
      layer: BodockLayer.sysmod,
      entry: 'logic.js',
      pending: true,
      webUrl: 'https://oobe.sys.mod.bodock.753210.xyz',
    );
    expect(pendingOobe.isPending, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockBootstrapHost(
            manager: manager,
            presetId: 'class',
            title: 'Bo-dock',
            onReady: () {},
            isWebOverride: true,
            oobeModuleOverride: pendingOobe,
            brandIdentityOverride: BodockBrandIdentity.defaultIdentity,
            oobeUrlProber: (_) async {
              probeCalled = true;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(probeCalled, isFalse);
    expect(find.byType(BodockModuleView), findsNothing);
    expect(find.byType(HtmlElementView), findsNothing);
    expect(find.byType(BodockOobeFallback), findsOneWidget);
  });

  testWidgets(
      'live OOBE always uses Flutter native BodockOobeFallback without probing oobe.sys.mod',
      (tester) async {
    var probeCalled = false;
    final manager = BodockModuleManager();
    addTearDown(manager.dispose);

    const liveOobe = BodockModuleManifest(
      id: 'oobe',
      name: 'Bo-dock OOBE Setup',
      version: '1.0.0',
      layer: BodockLayer.sysmod,
      entry: 'logic.js',
      pending: false,
      webUrl: 'https://oobe.sys.mod.bodock.753210.xyz',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BodockBootstrapHost(
            manager: manager,
            presetId: 'class',
            title: 'Bo-dock',
            onReady: () {},
            isWebOverride: true,
            oobeModuleOverride: liveOobe,
            brandIdentityOverride: BodockBrandIdentity.defaultIdentity,
            oobeUrlProber: (_) async {
              probeCalled = true;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(probeCalled, isFalse);
    expect(find.byType(BodockModuleView), findsNothing);
    expect(find.byType(HtmlElementView), findsNothing);
    expect(find.byType(BodockOobeFallback), findsOneWidget);
  });

  testWidgets(
      'default brand identity has empty oobeWebUrl (Flutter-native OOBE only)',
      (tester) async {
    expect(BodockBrandIdentity.defaultIdentity.oobeWebUrl, isEmpty);
  });
}
