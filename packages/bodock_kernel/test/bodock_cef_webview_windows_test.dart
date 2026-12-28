import 'dart:async';
import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/evc/bodock_cef_webview_windows.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sharedChannel = MethodChannel('com.bodock/cef_webview');
  const customChannel = MethodChannel('com.bodock/cef_webview_custom_test');

  tearDown(() {
    BodockCefWindowsController.resetDispatcherForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(sharedChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(customChannel, null);
  });

  group('BodockCefWindowsController API parity, lifecycle & security', () {
    test('implements BodockNativeWebViewTransport & routes multi-instance callbacks', () async {
      var nextViewId = 10;
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(sharedChannel, (call) async {
        calls.add(call);
        if (call.method == 'create') {
          final id = nextViewId++;
          return <String, Object>{'viewId': id, 'textureId': id + 100};
        }
        if (call.method == 'executeScript') {
          return '"ok_result"';
        }
        return true;
      });

      final c1 = BodockCefWindowsController();
      final c2 = BodockCefWindowsController();
      expect(c1, isA<BodockNativeWebViewTransport>());

      await c1.initialize();
      await c2.initialize();
      expect(c1.viewId, 10);
      expect(c2.viewId, 11);

      await c1.loadHtmlString('<h1>Hello</h1>', baseUrl: 'https://bodock.app/');
      await c2.loadUrl('https://bodock.app/module');
      final evalRes = await c1.evaluateJavascript('1+1');
      expect(evalRes, '"ok_result"');

      expect(
        calls.any((c) =>
            c.method == 'loadHtmlString' &&
            (c.arguments as Map)['viewId'] == 10 &&
            (c.arguments as Map)['baseUrl'] == 'https://bodock.app/'),
        isTrue,
      );
      expect(
        calls.any((c) =>
            c.method == 'loadUrl' &&
            (c.arguments as Map)['viewId'] == 11 &&
            (c.arguments as Map)['url'] == 'https://bodock.app/module'),
        isTrue,
      );

      final c1Msgs = <String>[];
      final c2Msgs = <String>[];
      c1.onJsMessage = c1Msgs.add;
      c2.onJsMessage = c2Msgs.add;

      // Dispatch native -> Dart callbacks for each viewId independently.
      const codec = StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        sharedChannel.name,
        codec.encodeMethodCall(
          const MethodCall('webMessage', {'viewId': 10, 'message': 'msg_for_c1'}),
        ),
        (_) {},
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        sharedChannel.name,
        codec.encodeMethodCall(
          const MethodCall('webMessage', {'viewId': 11, 'message': 'msg_for_c2'}),
        ),
        (_) {},
      );

      expect(c1Msgs, ['msg_for_c1']);
      expect(c2Msgs, ['msg_for_c2']);

      // dispose() must invoke native dispose and clear state.
      await c1.dispose();
      expect(c1.isDisposed, isTrue);
      expect(c1.isInitialized, isFalse);
      expect(c1.viewId, isNull);
      expect(
        calls.any((c) =>
            c.method == 'dispose' && (c.arguments as Map)['viewId'] == 10),
        isTrue,
      );
      await c2.dispose();
    });

    test('custom MethodChannel instances receive callbacks and surface errors/crashes', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(customChannel, (call) async {
        if (call.method == 'create') {
          return <String, Object>{'viewId': 7, 'textureId': 77};
        }
        return true;
      });

      final controller = BodockCefWindowsController(channel: customChannel);
      await controller.initialize();

      final errors = <BodockCefLoadError>[];
      final blocked = <BodockCefNavigationBlockedEvent>[];
      final loading = <BodockCefLoadingEvent>[];
      controller.errorStream.listen(errors.add);
      controller.navigationBlocked.listen(blocked.add);
      controller.loadingEvents.listen(loading.add);

      const codec = StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        customChannel.name,
        codec.encodeMethodCall(const MethodCall('loadError', {
          'viewId': 7,
          'code': 3,
          'error': 'CEF renderer subprocess terminated',
          'url': 'https://bodock.app/',
          'isRenderProcessTerminated': true,
        })),
        (_) {},
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        customChannel.name,
        codec.encodeMethodCall(const MethodCall('navigationBlocked', {
          'viewId': 7,
          'url': 'javascript:alert(1)',
          'isMainFrame': false,
        })),
        (_) {},
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        customChannel.name,
        codec.encodeMethodCall(const MethodCall('loadingState', {
          'viewId': 7,
          'state': 'navigationCompleted',
          'url': 'https://bodock.app/done',
          'canGoBack': true,
        })),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);

      expect(errors.length, 1);
      expect(errors.first.isRenderProcessTerminated, isTrue);
      expect(errors.first.code, 3);
      expect(controller.lastError?.isRenderProcessTerminated, isTrue);

      expect(blocked.length, 1);
      expect(blocked.first.url, 'javascript:alert(1)');
      expect(blocked.first.isMainFrame, isFalse);

      expect(loading.length, 1);
      expect(loading.first.state, BodockCefLoadingState.navigationCompleted);
      expect(loading.first.url, 'https://bodock.app/done');
      expect(controller.canGoBackSync, isTrue);

      await controller.dispose();
    });

    test('CEF_INIT_FAILED surfaces missing binary error to Future and errorStream', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(customChannel, (call) async {
        if (call.method == 'create') {
          throw PlatformException(
            code: 'CEF_INIT_FAILED',
            message: 'Missing CEF core runtime library: libcef.dll',
          );
        }
        return null;
      });

      final controller = BodockCefWindowsController(channel: customChannel);
      final errors = <BodockCefLoadError>[];
      controller.errorStream.listen(errors.add);

      await expectLater(
        controller.initialize(),
        throwsA(isA<PlatformException>()
            .having((e) => e.code, 'code', 'CEF_INIT_FAILED')),
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors.length, 1);
      expect(errors.first.message, contains('libcef.dll'));
      await controller.dispose();
    });

    test('enforces JS bridge nonce and deduplicates BodockSDK prelude registration', () async {
      final addedScripts = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(customChannel, (call) async {
        if (call.method == 'create') {
          return <String, Object>{'viewId': 99, 'textureId': 199};
        }
        if (call.method == 'addScriptToExecuteOnDocumentCreated') {
          addedScripts.add((call.arguments as Map)['script'] as String);
        }
        return true;
      });

      final received = <String>[];
      final controller = BodockCefWindowsController(
        channel: customChannel,
        enforceJsBridgeNonce: true,
        onJsMessage: received.add,
      );
      controller.setJsBridgeNonce('secret_nonce_123456');

      final prelude = BodockDesktopWebWidgetHost.buildBridgeShimScript(
        moduleId: 'codock-main',
        isWidgetMode: false,
        hostMode: BodockHostMode.bodockHost,
      );
      await controller.initialize(initialDocumentScripts: [prelude]);
      // Calling injectBodockSdkPrelude again with the same script must dedup.
      await controller.injectBodockSdkPrelude(prelude);

      // 1 nonce bootstrap + 1 prelude (not 2 preludes).
      expect(addedScripts.length, 2);
      expect(addedScripts[1], contains('window.BodockSDK = sdk;'));

      const codec = StandardMethodCodec();
      // Unverified raw message must be dropped.
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        customChannel.name,
        codec.encodeMethodCall(const MethodCall('webMessage', {
          'viewId': 99,
          'message': '{"spoofed":true}',
        })),
        (_) {},
      );
      expect(received, isEmpty);

      // Valid nonce-wrapped message must be delivered unwrapped.
      final validEnvelope = jsonEncode({
        '__bodockNonce': 'secret_nonce_123456',
        '__bodockPayload': '{"id":"dw_1","namespace":"theme","method":"get"}',
      });
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        customChannel.name,
        codec.encodeMethodCall(MethodCall('webMessage', {
          'viewId': 99,
          'message': validEnvelope,
        })),
        (_) {},
      );
      expect(received, ['{"id":"dw_1","namespace":"theme","method":"get"}']);

      await controller.dispose();
    });
  });
}
