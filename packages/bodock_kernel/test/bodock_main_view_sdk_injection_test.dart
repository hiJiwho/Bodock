import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';


class _SpyWebViewController extends BodockNativeWebViewController {
  final List<String> evaluatedScripts = <String>[];

  @override
  Future<String?> evaluateJavascript(String script) async {
    evaluatedScripts.add(script);
    return 'ready';
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Task 3: Main view & Widget view window.BodockSDK injection + idempotency', () {
    test('buildBridgeShimScript emits full hostMode, capabilities, _send, __BODOCK_WEBVIEW_BRIDGE__, and double-injection guard', () {
      final mainShim = BodockDesktopWebWidgetHost.buildBridgeShimScript(
        moduleId: 'codock-app',
        isWidgetMode: false,
        hostMode: BodockHostMode.bodockHost,
      );
      final widgetShim = BodockDesktopWebWidgetHost.buildBridgeShimScript(
        moduleId: 'codock-app',
        isWidgetMode: true,
        hostMode: BodockHostMode.bodockHost,
      );

      // Main view contract
      expect(mainShim, contains('window.__BODOCK_WIDGET_MODE__ = false;'));
      expect(mainShim, contains('isWidgetMode: false,'));
      expect(mainShim, contains('window.__BODOCK_HOST_MODE__ = "full";'));
      expect(mainShim, contains('sdk.hostMode = "full";'));
      expect(mainShim, contains('sdk._send = _send;'));
      expect(mainShim, contains('window.__BODOCK_WEBVIEW_BRIDGE__'));
      expect(mainShim, contains('if (window.__bodockDesktopWidgetBridgeReady) return;'));
      expect(mainShim, contains('window.BodockSDK = sdk;'));

      // Widget view contract preserved
      expect(widgetShim, contains('window.__BODOCK_WIDGET_MODE__ = true;'));
      expect(widgetShim, contains('isWidgetMode: true,'));
      expect(widgetShim, contains('window.__BODOCK_HOST_MODE__ = "full";'));
    });

    test('bodockInjectWebWidgetHtmlPrelude is idempotent and never injects duplicate script tags', () {
      const rawHtml = '<!DOCTYPE html><html><head></head><body>Hi</body></html>';
      final once = bodockInjectWebWidgetHtmlPrelude(
        html: rawHtml,
        moduleId: 'codock-app',
        isWidgetMode: false,
        hostMode: BodockHostMode.bodockHost,
      );
      final twice = bodockInjectWebWidgetHtmlPrelude(
        html: once,
        moduleId: 'codock-app',
        isWidgetMode: false,
        hostMode: BodockHostMode.bodockHost,
      );

      expect(twice, equals(once));
      expect(
        RegExp(r'data-bodock-bridge-prelude="1"').allMatches(twice).length,
        1,
      );
      expect(
        once,
        contains('if (window.__bodockDesktopWidgetBridgeReady || window.__bodockBridgePreludeInstalled) return;'),
      );
      expect(once, contains('window.__BODOCK_WIDGET_MODE__ = false;'));
      expect(once, contains('window.__BODOCK_HOST_MODE__ = "full";'));
    });

    testWidgets('Main view BodockDesktopWebWidgetHost injects prelude at document creation & page finish and completes IPC round-trip', (tester) async {
      final controller = _SpyWebViewController();
      final evaluatedScripts = controller.evaluatedScripts;
      final manager = BodockModuleManager();
      const module = BodockModuleManifest(
        id: 'codock-main-test',
        name: 'Codock Main Test',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        tier: BodockTier.third,
        format: 'web.BDM',
        entry: 'index.html',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockDesktopWebWidgetHost(
              manager: manager,
              module: module,
              html: '<html><head></head><body><div id="app">OK</div></body></html>',
              isWidgetMode: false,
              controller: controller,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Document-created script was registered with main-view BodockSDK prelude.
      expect(controller.registeredDocumentScripts, isNotEmpty);
      expect(
        controller.registeredDocumentScripts.first,
        contains('window.__BODOCK_WIDGET_MODE__ = false;'),
      );
      expect(
        controller.registeredDocumentScripts.first,
        contains('sdk.hostMode = "full";'),
      );

      // 2. Page-finished also evaluated the idempotent shim script.
      expect(
        evaluatedScripts.any((s) => s.contains('window.BodockSDK = sdk;')),
        isTrue,
      );

      // 3. IPC round-trip: send a theme.get message and verify __bodockResolve reply.
      evaluatedScripts.clear();
      controller.dispatchJsMessage(
        jsonEncode({
          'id': 'dw_42',
          'moduleId': 'codock-main-test',
          'namespace': 'theme',
          'method': 'get',
          'params': <String, Object?>{},
        }),
      );
      await tester.pumpAndSettle();

      expect(
        evaluatedScripts.any(
          (s) => s.contains('window.__bodockResolve') && s.contains('dw_42'),
        ),
        isTrue,
      );
    });

    testWidgets('Widget view BodockDesktopWebWidgetHost keeps isWidgetMode=true and hostMode=full without regression', (tester) async {
      final controller = _SpyWebViewController();
      final evaluatedScripts = controller.evaluatedScripts;
      final manager = BodockModuleManager();
      const module = BodockModuleManifest(
        id: 'codock-widget-test',
        name: 'Codock Widget Test',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        tier: BodockTier.third,
        format: 'web.BDM',
        entry: 'index.html',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockDesktopWebWidgetHost(
              manager: manager,
              module: module,
              html: '<html><head></head><body>Widget</body></html>',
              isWidgetMode: true,
              spanX: 3,
              spanY: 2,
              controller: controller,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.registeredDocumentScripts, isNotEmpty);
      expect(
        controller.registeredDocumentScripts.first,
        contains('window.__BODOCK_WIDGET_MODE__ = true;'),
      );
      expect(
        controller.registeredDocumentScripts.first,
        contains('window.__BODOCK_WIDGET_SPAN_X__ = 3;'),
      );
      expect(
        controller.registeredDocumentScripts.first,
        contains('sdk.hostMode = "full";'),
      );
    });
  });
}
