import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
      'pending:true OOBE skips iframe/probe on web and renders built-in fallback',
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

  testWidgets('unreachable/HTTP 500 OOBE enters fallback without mounting view',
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
              return false; // Simulate HTTP 500 / unreachable
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(probeCalled, isTrue);
    expect(find.byType(BodockModuleView), findsNothing);
    expect(find.byType(BodockOobeFallback), findsOneWidget);
  });

  testWidgets(
      'mounted OOBE separates fallback button above module view without overlap',
      (tester) async {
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
            oobeUrlProber: (_) async => true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final fallbackBtn = find.byKey(const Key('bodock_oobe_fallback_button'));
    final moduleView = find.byKey(const Key('bodock_oobe_module_view'));
    expect(fallbackBtn, findsOneWidget);
    expect(moduleView, findsOneWidget);

    final btnRect = tester.getRect(fallbackBtn);
    final viewRect = tester.getRect(moduleView);
    expect(btnRect.bottom, lessThanOrEqualTo(viewRect.top));

    await tester.tap(fallbackBtn);
    await tester.pump();
    expect(find.byType(BodockOobeFallback), findsOneWidget);
  });
}
