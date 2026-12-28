import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Windows CEF runner wiring — backend selection', () {
    test('defaults to WebView2-only when BODOCK_ENABLE_CEF is false', () {
      expect(kBodockEnableCef, isFalse);
      expect(
        resolveWindowsWebViewBackendOrder(cefEnabled: false),
        equals(const <BodockWindowsWebViewBackend>[
          BodockWindowsWebViewBackend.webView2,
        ]),
      );
    });

    test('prefers CEF first with WebView2 fallback when CEF is enabled', () {
      expect(
        resolveWindowsWebViewBackendOrder(cefEnabled: true),
        equals(const <BodockWindowsWebViewBackend>[
          BodockWindowsWebViewBackend.cef,
          BodockWindowsWebViewBackend.webView2,
        ]),
      );
    });
  });

  group('Windows CEF runner wiring — friendly Korean error normalization', () {
    test('detects missing CEF runtime files individually and in combination',
        () {
      const raw = 'PlatformException(CEF_INIT_FAILED, Missing required CEF '
          'runtime files: bodock_cef_helper.exe, libcef.dll, chrome_elf.dll, '
          'icudtl.dat, locales/*.pak, null, null)';
      final detected = detectMissingBodockCefFiles(raw);
      expect(
        detected,
        containsAll(<String>[
          'bodock_cef_helper.exe',
          'libcef.dll',
          'chrome_elf.dll',
          'icudtl.dat',
          'locales/*.pak',
        ]),
      );

      final msg = formatBodockWindowsWebViewError(
        PlatformException(code: 'CEF_INIT_FAILED', message: raw),
        backend: BodockWindowsWebViewBackend.cef,
      );
      expect(msg, contains('내장 CEF 브라우저 필수 파일이 누락'));
      expect(msg, contains('libcef.dll'));
      expect(msg, contains('chrome_elf.dll'));
      expect(msg, contains('icudtl.dat'));
      expect(msg, contains('bodock_cef_helper.exe'));
      expect(msg, contains('locales/*.pak'));
      expect(msg, contains('해결 방법'));
    });

    test('normalizes generic CEF_INIT_FAILED with required file checklist', () {
      final msg = formatBodockWindowsWebViewError(
        PlatformException(
          code: 'CEF_INIT_FAILED',
          message: 'CefInitialize returned false',
        ),
        backend: BodockWindowsWebViewBackend.cef,
      );
      expect(msg, contains('내장 CEF 브라우저를 초기화하지 못했습니다'));
      expect(msg, contains('libcef.dll'));
      expect(msg, contains('bodock_cef_helper.exe'));
    });

    test('normalizes MissingPluginException on CEF channel', () {
      final msg = formatBodockWindowsWebViewError(
        MissingPluginException(
          'No implementation found for method create on channel com.bodock/cef_webview',
        ),
        backend: BodockWindowsWebViewBackend.cef,
      );
      expect(msg, contains('BODOCK_ENABLE_CEF'));
      expect(msg, contains('Edge WebView2'));
    });

    test('normalizes missing Edge WebView2 Runtime error in Korean', () {
      final msg = formatBodockWindowsWebViewError(
        PlatformException(
          code: 'environment_creation_failed',
          message: 'WebView2Loader.dll ERROR_FILE_NOT_FOUND (0x80070002)',
        ),
        backend: BodockWindowsWebViewBackend.webView2,
      );
      expect(msg, contains('Microsoft Edge WebView2 런타임'));
      expect(msg, contains('Evergreen'));
      expect(msg, contains('BODOCK_ENABLE_CEF'));
    });

    test('combines CEF failure and WebView2 fallback failure cleanly', () {
      final cefErr = PlatformException(
        code: 'CEF_INIT_FAILED',
        message: 'Missing required CEF runtime files: libcef.dll, icudtl.dat',
      );
      final wv2Err = PlatformException(
        code: 'environment_creation_failed',
        message: 'WebView2 runtime not installed',
      );
      final msg = formatBodockWindowsWebViewError(
        cefErr,
        backend: BodockWindowsWebViewBackend.cef,
        fallbackError: wv2Err,
      );
      expect(msg, contains('내장 브라우저(CEF)와 WebView2를 모두 시작하지 못했습니다'));
      expect(msg, contains('libcef.dll'));
      expect(msg, contains('icudtl.dat'));
      expect(msg, contains('WebView2 런타임 미설치'));
      expect(msg, contains('해결 방법'));
    });
  });

  group('BodockCefWindowsController channel lifecycle', () {
    test('initialize and dispose invoke create/dispose on custom channel',
        () async {
      const testChannel = MethodChannel('com.bodock/cef_webview_test_wiring');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        calls.add(call);
        if (call.method == 'create') {
          return <String, Object?>{'viewId': 7, 'textureId': 42};
        }
        if (call.method == 'dispose') {
          return true;
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      final ctrl = BodockCefWindowsController(channel: testChannel);
      await ctrl.initialize(jsChannelName: 'BodockNativeChannel');
      expect(ctrl.isInitialized, isTrue);
      expect(ctrl.viewId, 7);
      expect(ctrl.textureId, 42);

      await ctrl.dispose();
      expect(ctrl.isInitialized, isFalse);
      expect(ctrl.viewId, isNull);
      expect(ctrl.textureId, isNull);
      // Idempotent second dispose does not re-send dispose call.
      await ctrl.dispose();

      expect(calls.map((c) => c.method).toList(), <String>['create', 'dispose']);
      expect((calls.last.arguments as Map)['viewId'], 7);
    });
  });
}
