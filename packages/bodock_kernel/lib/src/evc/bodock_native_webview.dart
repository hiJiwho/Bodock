import '../services/bodock_error_sanitizer.dart';
import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode, utf8;
import 'dart:io' show Platform;
import 'dart:math' show Random;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

import '../models/bodock_module.dart';
import '../ui/bodock_tbp_close_diag_stub.dart'
    if (dart.library.io) '../ui/bodock_tbp_close_diag_io.dart';
import 'bodock_cef_webview_windows.dart';
import 'bodock_local_html_host.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

export 'bodock_cef_webview_windows.dart';
export 'bodock_local_html_host.dart';

/// Compile-time flag enabling the embedded Windows CEF WebView backend first,
/// with automatic fallback to `webview_windows` (Edge WebView2) when the CEF
/// native channel is unavailable or fails to initialize.
const bool kBodockEnableCef = bool.fromEnvironment(
  'BODOCK_ENABLE_CEF',
  defaultValue: false,
);

/// Windows native WebView backend candidates.
enum BodockWindowsWebViewBackend {
  cef,
  webView2,
}

/// Required runtime artifacts that must live beside the Windows runner
/// executable when built with `BODOCK_ENABLE_CEF=ON`.
const List<String> kBodockCefRequiredRuntimeFiles = <String>[
  'libcef.dll',
  'chrome_elf.dll',
  'icudtl.dat',
  'bodock_cef_helper.exe',
  'locales/*.pak',
];

/// Returns the ordered Windows WebView backends to attempt.
/// When [cefEnabled] is true, CEF is preferred and WebView2 serves as fallback.
List<BodockWindowsWebViewBackend> resolveWindowsWebViewBackendOrder({
  bool cefEnabled = kBodockEnableCef,
}) {
  if (cefEnabled) {
    return const <BodockWindowsWebViewBackend>[
      BodockWindowsWebViewBackend.cef,
      BodockWindowsWebViewBackend.webView2,
    ];
  }
  return const <BodockWindowsWebViewBackend>[
    BodockWindowsWebViewBackend.webView2,
  ];
}

/// Extracts known missing CEF runtime file names from a native/Dart error string.
List<String> detectMissingBodockCefFiles(String rawError) {
  final lower = rawError.toLowerCase();
  final missing = <String>[];
  if (lower.contains('libcef.dll')) missing.add('libcef.dll');
  if (lower.contains('chrome_elf.dll')) missing.add('chrome_elf.dll');
  if (lower.contains('icudtl.dat')) missing.add('icudtl.dat');
  if (lower.contains('bodock_cef_helper.exe')) {
    missing.add('bodock_cef_helper.exe');
  }
  if (lower.contains('locales') ||
      lower.contains('ko.pak') ||
      lower.contains('en-us.pak')) {
    missing.add('locales/*.pak');
  }
  if (lower.contains('v8_context_snapshot.bin')) {
    missing.add('v8_context_snapshot.bin');
  }
  if (lower.contains('snapshot_blob.bin')) {
    missing.add('snapshot_blob.bin');
  }
  if (lower.contains('cef.pak') || lower.contains('resources.pak')) {
    missing.add('resources.pak');
  }
  return missing;
}

bool _looksLikeMissingWebView2Error(String rawLower) {
  return rawLower.contains('webview2') ||
      rawLower.contains('environment_creation_failed') ||
      rawLower.contains('webview2loader') ||
      rawLower.contains('0x80070002') ||
      rawLower.contains('error_file_not_found') ||
      rawLower.contains('edge runtime');
}

/// Normalizes Windows CEF and WebView2 initialization/load failures into
/// actionable Korean diagnostic messages compatible with [BodockNativeWebView]
/// `onError` and the built-in error card.
String formatBodockWindowsWebViewError(
  Object? error, {
  BodockWindowsWebViewBackend? backend,
  Object? fallbackError,
}) {
  final primaryRaw = error?.toString() ?? '';
  final fallbackRaw = fallbackError?.toString() ?? '';
  final combinedRaw =
      fallbackRaw.isEmpty ? primaryRaw : '$primaryRaw\n$fallbackRaw';
  final primaryLower = primaryRaw.toLowerCase();
  final fallbackLower = fallbackRaw.toLowerCase();
  final combinedLower = combinedRaw.toLowerCase();

  final missingCefFiles = detectMissingBodockCefFiles(combinedRaw);
  final isCefMissingPlugin = error is MissingPluginException ||
      primaryLower.contains('missingpluginexception') ||
      primaryLower.contains('no implementation found');
  final isCefInitFailure = backend == BodockWindowsWebViewBackend.cef ||
      primaryLower.contains('cef_init_failed') ||
      primaryLower.contains('cef_browser_create_failed') ||
      primaryLower.contains('cef_texture_failed') ||
      missingCefFiles.isNotEmpty;
  final isWebView2Missing = _looksLikeMissingWebView2Error(combinedLower) ||
      (fallbackError != null &&
          _looksLikeMissingWebView2Error(fallbackLower));

  if (fallbackError != null) {
    final cefHint = missingCefFiles.isNotEmpty
        ? 'CEF 누락 파일(${missingCefFiles.join(', ')})'
        : (isCefMissingPlugin
            ? 'CEF 플러그인 미등록(BODOCK_ENABLE_CEF 미포함 빌드)'
            : 'CEF 초기화 실패');
    final wv2Hint = isWebView2Missing
        ? 'Microsoft Edge WebView2 런타임 미설치'
        : 'WebView2 폴백 실패';
    return '내장 브라우저(CEF)와 WebView2를 모두 시작하지 못했습니다 '
        '($cefHint / $wv2Hint). '
        '해결 방법: 보독 Windows 배포 ZIP 전체를 다시 압축 해제(필수: '
        '${kBodockCefRequiredRuntimeFiles.join(', ')})하거나 '
        'Microsoft Edge WebView2 런타임을 설치해 주세요.';
  }

  if (missingCefFiles.isNotEmpty) {
    return '내장 CEF 브라우저 필수 파일이 누락되었습니다: '
        '${missingCefFiles.join(', ')}. '
        '해결 방법: 설치 폴더에 CEF 런타임 파일이 모두 포함되어 있는지 확인하고 '
        '보독 Windows 배포본을 다시 설치하거나 압축을 완전히 해제해 주세요.';
  }

  if (backend == BodockWindowsWebViewBackend.cef && isCefMissingPlugin) {
    return '현재 Windows 실행 파일에 내장 CEF 플러그인이 등록되어 있지 않습니다 '
        '(BODOCK_ENABLE_CEF 미활성 빌드). '
        '해결 방법: CEF 포함 배포본을 사용하거나 Edge WebView2 런타임을 설치해 주세요.';
  }

  if (isCefInitFailure) {
    return '내장 CEF 브라우저를 초기화하지 못했습니다. '
        '실행 폴더에 ${kBodockCefRequiredRuntimeFiles.join(', ')} 파일이 '
        '모두 있는지 확인하고 보독 앱을 재설치해 주세요.';
  }

  if (backend == BodockWindowsWebViewBackend.webView2 || isWebView2Missing) {
    if (isWebView2Missing) {
      return 'Microsoft Edge WebView2 런타임이 설치되어 있지 않거나 손상되었습니다. '
          '해결 방법: Microsoft Edge WebView2 Runtime(Evergreen)을 설치하거나 '
          'CEF 내장(BODOCK_ENABLE_CEF) 보독 배포본을 사용해 주세요.';
    }
  }

  final sanitized = BodockErrorSanitizer.sanitize(error ?? '알 수 없는 오류');
  if (sanitized.isEmpty) {
    return '웹 페이지를 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.';
  }
  return '웹 페이지를 불러오지 못했습니다: $sanitized';
}

/// Envelope key carrying the per-session JS bridge nonce.
const String kBodockJsBridgeNonceKey = '__bodockNonce';

/// Envelope key carrying the original JS -> Dart payload string.
const String kBodockJsBridgePayloadKey = '__bodockPayload';

/// Extracts canonical origin (`scheme://host[:port]`) for `http`/`https` URIs.
/// Returns `null` for invalid URIs, non-HTTP(S) schemes, or URIs with userInfo.
String? canonicalizeNavigationOrigin(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.hasScheme ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  final host = uri.host.toLowerCase();
  final formattedHost = host.contains(':') ? '[$host]' : host;
  final isDefaultPort = !uri.hasPort ||
      (scheme == 'http' && uri.port == 80) ||
      (scheme == 'https' && uri.port == 443);
  return isDefaultPort
      ? '$scheme://$formattedHost'
      : '$scheme://$formattedHost:${uri.port}';
}

/// Pure-Dart WebView navigation allowlist check (BDK-R45-02).
///
/// Permits `about:blank`, `data:`, exact `http://127.0.0.1:<port>` matching
/// [loopbackOrigin], and exact canonical origins listed in [allowedOrigins].
/// Denies `javascript:`, `file:`, `vbscript:`, `blob:`, userInfo URLs,
/// `localhost` vs `127.0.0.1` mismatches, port/scheme mismatches, and
/// look-alike hosts (`evil.127.0.0.1`, `127.0.0.1.evil.com`).
bool isAllowedNavigationUrl(
  String url, {
  Set<String> allowedOrigins = const <String>{},
  Uri? loopbackOrigin,
  Uri? allowedHostedFileUri,
}) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('javascript:') ||
      lower.startsWith('vbscript:') ||
      lower.startsWith('blob:')) {
    return false;
  }
  if (lower.startsWith('file:')) {
    if (allowedHostedFileUri == null) return false;
    final parsedFile = Uri.tryParse(trimmed);
    if (parsedFile == null ||
        parsedFile.scheme.toLowerCase() != 'file' ||
        parsedFile.host.isNotEmpty) {
      return false;
    }
    try {
      return parsedFile.toFilePath() == allowedHostedFileUri.toFilePath();
    } catch (e) {
      debugPrint(
        '[BodockNativeWebView] file URI comparison failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return false;
    }
  }
  if (lower == 'about:blank' || lower.startsWith('data:')) {
    return true;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.hasScheme ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return false;
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;

  if (loopbackOrigin != null) {
    final lScheme = loopbackOrigin.scheme.toLowerCase();
    final lHost = loopbackOrigin.host.toLowerCase();
    final lPort = loopbackOrigin.hasPort
        ? loopbackOrigin.port
        : (lScheme == 'https' ? 443 : 80);
    final uPort = uri.hasPort ? uri.port : (scheme == 'https' ? 443 : 80);
    if (scheme == lScheme &&
        uri.host.toLowerCase() == lHost &&
        uPort == lPort) {
      return true;
    }
  }

  final candidateOrigin = canonicalizeNavigationOrigin(trimmed);
  if (candidateOrigin == null) return false;
  for (final allowed in allowedOrigins) {
    final normalizedAllowed = canonicalizeNavigationOrigin(allowed);
    if (normalizedAllowed != null && normalizedAllowed == candidateOrigin) {
      return true;
    }
  }
  return false;
}

/// Result of verifying a nonce-bound JS -> Dart bridge message.
class VerifiedJsBridgeMessage {
  const VerifiedJsBridgeMessage({
    required this.isValid,
    this.payload,
    this.reason,
  });

  final bool isValid;
  final String? payload;
  final String? reason;
}

/// Verifies that [rawMessage] carries a valid [expectedNonce] envelope and
/// returns the unwrapped payload string. Uses constant-time byte comparison.
VerifiedJsBridgeMessage verifyJsMessageNonce(
  String rawMessage,
  String expectedNonce,
) {
  if (expectedNonce.isEmpty) {
    return const VerifiedJsBridgeMessage(
      isValid: false,
      reason: 'empty_expected_nonce',
    );
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(rawMessage);
  } catch (e) {
    debugPrint(
      '[BodockNativeWebView] JS bridge JSON decode failed: ${BodockErrorSanitizer.sanitize(e)}',
    );
    return const VerifiedJsBridgeMessage(
      isValid: false,
      reason: 'invalid_json',
    );
  }
  if (decoded is! Map<String, dynamic>) {
    return const VerifiedJsBridgeMessage(
      isValid: false,
      reason: 'not_an_envelope',
    );
  }
  final nonce = decoded[kBodockJsBridgeNonceKey];
  final payload = decoded[kBodockJsBridgePayloadKey];
  if (nonce is! String || payload is! String) {
    return const VerifiedJsBridgeMessage(
      isValid: false,
      reason: 'missing_envelope_fields',
    );
  }
  if (!_constantTimeEquals(nonce, expectedNonce)) {
    return const VerifiedJsBridgeMessage(
      isValid: false,
      reason: 'nonce_mismatch',
    );
  }
  return VerifiedJsBridgeMessage(isValid: true, payload: payload);
}

bool _constantTimeEquals(String a, String b) {
  final ab = utf8.encode(a);
  final bb = utf8.encode(b);
  if (ab.length != bb.length) return false;
  var diff = 0;
  for (var i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff == 0;
}

/// Builds a transparent init-script that wraps `window.<channelName>.postMessage`
/// and `window.chrome.webview.postMessage` so existing modules keep sending
/// raw payloads while every message is automatically bound to the session nonce.
String buildBodockJsBridgeNonceBootstrapScript({
  String channelName = 'BodockNativeChannel',
}) {
  final safeChannel = channelName.replaceAll(RegExp(r'[^a-zA-Z0-9_$]'), '');
  final ch = safeChannel.isEmpty ? 'BodockNativeChannel' : safeChannel;
  return '''
(function() {
  var _activeNonce = null;
  function wrapTarget(obj) {
    if (!obj || typeof obj.postMessage !== 'function') return;
    if (obj.postMessage.__bodockWrapped) return;
    var orig = obj.postMessage.bind(obj);
    var wrapped = function(msg) {
      if (!_activeNonce) return;
      var raw = (typeof msg === 'string') ? msg : JSON.stringify(msg);
      return orig(JSON.stringify({
        $kBodockJsBridgeNonceKey: _activeNonce,
        $kBodockJsBridgePayloadKey: raw
      }));
    };
    wrapped.__bodockWrapped = true;
    try { obj.postMessage = wrapped; } catch (e) { void e; }
  }
  if (!window.__bodockSetBridgeNonce) {
    Object.defineProperty(window, '__bodockSetBridgeNonce', {
      value: function(n) { _activeNonce = (typeof n === 'string' && n.length > 0) ? n : null; },
      configurable: false,
      writable: false,
      enumerable: false
    });
  }
  try { wrapTarget(window.$ch); } catch (e) { void e; }
  try { if (window.chrome && window.chrome.webview) wrapTarget(window.chrome.webview); } catch (e) { void e; }
  try { if (window.BodockBridge) wrapTarget(window.BodockBridge); } catch (e) { void e; }
})();
''';
}

/// Low-level transport abstraction used by [BodockNativeWebViewController]
/// so large-HTML routing and fallback order can be unit-tested without a
/// platform WebView plugin.
abstract class BodockNativeWebViewTransport {
  Future<void> loadUrl(String url);
  Future<void> loadHtmlString(String html, {String? baseUrl});
}

/// Reusable Windows WebView2 slot kept parked (suspended on `about:blank`)
/// across dialog closes instead of calling `webview_windows 0.4.0`'s
/// `WebviewController.dispose()`.
///
/// `webview_windows 0.4.0`'s native `~WebviewBridge()` calls deprecated
/// 1-arg `TextureRegistrar::UnregisterTexture(id)` (which removes the texture
/// asynchronously on the raster thread) and immediately destroys
/// `TextureBridgeGpu`, `flutter::TextureVariant`, and `Webview` without
/// closing `ICoreWebView2Controller`, causing `0xC0000409` fail-fast crashes
/// inside `flutter_windows.dll` during TBP viewer close.
class _WindowsWebViewSlot {
  _WindowsWebViewSlot(this.controller, {this.scriptSignature = ''}) {
    _webMessageSub = controller.webMessage.listen((msg) {
      onWebMessage?.call(msg);
    });
  }

  final ww.WebviewController controller;
  final String scriptSignature;
  final Set<String> registeredScripts = <String>{};
  String? activeNonce;
  String? activeOrigin;
  void Function(dynamic msg)? onWebMessage;
  bool _subDisposed = false;
  // Kept alive for the lifetime of the pooled controller because
  // `webview_windows` exposes `webMessage` as a single-subscription stream.
  late final StreamSubscription<dynamic> _webMessageSub;

  bool get isSubDisposed => _subDisposed;

  void disposeSub() {
    onWebMessage = null;
    if (_subDisposed) return;
    _subDisposed = true;
    unawaited(_webMessageSub.cancel());
  }
}

/// Low-level, domain-agnostic controller for [BodockNativeWebView].
///
/// Contains ZERO domain logic and ZERO `BodockSDK` injection.
/// `webview.sys.BDM` builds the sandboxed `window.BodockSDK` bridge on top of
/// [evaluateJavascript] and [onJsMessage].
class BodockNativeWebViewController extends ChangeNotifier {
  BodockNativeWebViewController({
    BodockLocalHtmlHost? localHtmlHost,
    int largeHtmlThresholdBytes = kBodockLargeHtmlThresholdBytes,
    BodockNativeWebViewTransport? customTransport,
    bool? isWebOverride,
  })  : _localHtmlHost = localHtmlHost ?? createDefaultBodockLocalHtmlHost(),
        _largeHtmlThresholdBytes = largeHtmlThresholdBytes,
        _customTransport = customTransport,
        _isWebOverride = isWebOverride;

  final BodockLocalHtmlHost _localHtmlHost;
  final int _largeHtmlThresholdBytes;
  final BodockNativeWebViewTransport? _customTransport;
  final bool? _isWebOverride;

  wf.WebViewController? _flutterController;
  ww.WebviewController? _windowsController;
  BodockCefWindowsController? _cefController;
  BodockHostedHtmlHandle? _hostedHtmlHandle;
  int _loadGeneration = 0;
  int _disposeGeneration = 0;
  bool _navigationIssued = false;
  Future<bool>? _inFlightReclaim;
  bool _windowsReady = false;
  bool _cefReady = false;
  bool _isReady = false;
  bool _disposed = false;
  String _engineName = 'headless';
  String? _currentUrl;
  String? _currentHtml;
  String? _baseUrl;
  String? _lastError;
  final List<String> _evaluatedScripts = [];

  /// Raw JS -> Dart message channel callback.
  void Function(String rawMessage)? onJsMessage;

  /// Optional error callback invoked when loading fails.
  void Function(String error)? onError;

  /// Optional custom evaluator hook (useful in headless / unit tests).
  Future<String?> Function(String script)? headlessJsEvaluator;

  bool get isReady => _isReady;
  String get engineName => _engineName;
  String? get currentUrl => _currentUrl;
  String? get currentHtml => _currentHtml;
  static const MethodChannel _windowOverlayChannel =
      MethodChannel('com.bodock/window_overlay');
  static bool _nativeWebViewUsedNotified = false;

  /// Notifies the Windows runner once per process that a native WebView2
  /// controller was created so Main Home / sub-window teardown skips
  /// `~WebviewBridge() -> UnregisterTexture` crashes on exit.
  static Future<void> markNativeWebViewUsedOnce() async {
    if (_nativeWebViewUsedNotified) return;
    _nativeWebViewUsedNotified = true;
    try {
      await _windowOverlayChannel.invokeMethod<bool>('markNativeWebViewUsed');
    } on MissingPluginException {
      // Non-Windows or headless tests without window_overlay channel.
    } catch (e) {
      debugPrint('[BodockNativeWebView] window_overlay error: $e');
    }
  }

  @visibleForTesting
  static void resetNativeWebViewUsedFlagForTest() {
    _nativeWebViewUsedNotified = false;
  }

  bool get isDisposed => _disposed;
  String? get lastError => _lastError;
  String? get hostedHtmlUrl => _hostedHtmlHandle?.url;
  bool get isLoopbackHostedHtml => _hostedHtmlHandle?.isLoopbackHttp ?? false;
  final List<String> _registeredDocumentScripts = <String>[];
  List<String> get evaluatedScripts => List.unmodifiable(_evaluatedScripts);
  /// Document-created scripts registered on the active platform WebView before
  /// navigation (WebView2 `addScriptToExecuteOnDocumentCreated` / headless test).
  List<String> get registeredDocumentScripts =>
      List<String>.unmodifiable(_registeredDocumentScripts);

  bool get _hasTransport =>
      _customTransport != null ||
      _flutterController != null ||
      (_cefReady && _cefController != null) ||
      (_windowsReady && _windowsController != null);

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Shuts down any active local loopback HTTP server and deletes temporary
  /// hosted HTML files.
  Future<void> releaseHostedHtml() async {
    final handle = _hostedHtmlHandle;
    _hostedHtmlHandle = null;
    if (handle != null) {
      await handle.dispose();
    }
  }

  void _attachFlutter(wf.WebViewController controller) {
    _flutterController = controller;
    _engineName = 'webview_flutter';
    _isReady = true;
    _safeNotifyListeners();
  }

  void _attachWindows(ww.WebviewController controller) {
    _cefController = null;
    _cefReady = false;
    _windowsController = controller;
    _windowsReady = true;
    _navigationIssued = false;
    _engineName = 'webview_windows';
    _isReady = true;
    _safeNotifyListeners();
  }

  void _attachCef(BodockCefWindowsController controller) {
    _windowsController = null;
    _windowsReady = false;
    _cefController = controller;
    _cefReady = true;
    _navigationIssued = false;
    _engineName = 'cef_windows';
    _isReady = true;
    _safeNotifyListeners();
  }

  void _attachHeadless({String? error}) {
    _flutterController = null;
    _windowsController = null;
    _windowsReady = false;
    _cefController = null;
    _cefReady = false;
    _engineName = 'headless';
    _lastError = error;
    _isReady = true;
    _safeNotifyListeners();
  }

  String? _jsBridgeNonce;
  bool enforceJsBridgeNonce = false;

  /// Current per-session JS bridge nonce, if generated.
  String? get jsBridgeNonce => _jsBridgeNonce;

  /// Active loopback HTTP origin (`http://127.0.0.1:<port>`) when large HTML
  /// is currently hosted via [BodockLocalHtmlHost.hostViaLoopbackHttp].
  Uri? get activeLoopbackOrigin {
    final handle = _hostedHtmlHandle;
    if (handle == null || !handle.isLoopbackHttp) return null;
    return Uri.tryParse(handle.url);
  }

  /// Active hosted temp-file URI (`file:///.../bodock_webview_file_*/index.html`)
  /// when large HTML falls back to [BodockLocalHtmlHost.hostViaTempFile].
  Uri? get activeHostedFileUri {
    final handle = _hostedHtmlHandle;
    if (handle == null || handle.isLoopbackHttp) return null;
    final parsed = Uri.tryParse(handle.url);
    if (parsed == null || parsed.scheme.toLowerCase() != 'file') return null;
    return parsed;
  }

  /// Optional navigation origin allowlist enforced on initial/programmatic [loadUrl].
  /// When empty, dangerous schemes (`javascript:`, `vbscript:`, `blob:`, unauthorized `file:`)
  /// are still blocked unconditionally.
  Set<String> allowedNavigationOrigins = const <String>{};

  bool _isPermittedNavigationTarget(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    if (allowedNavigationOrigins.isNotEmpty) {
      return isAllowedNavigationUrl(
        trimmed,
        allowedOrigins: allowedNavigationOrigins,
        loopbackOrigin: activeLoopbackOrigin,
        allowedHostedFileUri: activeHostedFileUri,
      );
    }
    final lower = trimmed.toLowerCase();
    if (lower == 'about:blank' || lower.startsWith('data:')) return true;
    if (lower.startsWith('javascript:') ||
        lower.startsWith('vbscript:') ||
        lower.startsWith('blob:')) {
      return false;
    }
    if (lower.startsWith('file:')) {
      return isAllowedNavigationUrl(
        trimmed,
        allowedHostedFileUri: activeHostedFileUri,
      );
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty || parsed.userInfo.isNotEmpty) {
      return false;
    }
    final scheme = parsed.scheme.toLowerCase();
    return scheme == 'http' || scheme == 'https';
  }

  /// Generates a fresh 128-bit CSPRNG hex nonce for the current WebView session.
  String rotateJsBridgeNonce({bool? enforce}) {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    final nonce = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _jsBridgeNonce = nonce;
    if (enforce != null) {
      enforceJsBridgeNonce = enforce;
    }
    return nonce;
  }

  /// Dispatches a raw JS -> Dart message into [onJsMessage].
  /// When [enforceJsBridgeNonce] is enabled, validates and unwraps the nonce
  /// envelope before invoking [onJsMessage]; mismatched/missing messages are
  /// dropped with a sanitized debug log.
  void dispatchJsMessage(String rawMessage) {
    if (enforceJsBridgeNonce) {
      final expected = _jsBridgeNonce ?? '';
      final verified = verifyJsMessageNonce(rawMessage, expected);
      if (!verified.isValid) {
        debugPrint(
          '[BodockNativeWebView] Dropped unverified JS bridge message (${verified.reason})',
        );
        return;
      }
      onJsMessage?.call(verified.payload!);
      return;
    }
    onJsMessage?.call(rawMessage);
  }

  /// Reports an external load/timeout error and notifies listeners.
  void reportError(String error) {
    _lastError = error;
    onError?.call(error);
    _safeNotifyListeners();
  }

  /// Clears any previously reported error before retrying a load.
  void clearError() {
    if (_lastError == null) return;
    _lastError = null;
    _safeNotifyListeners();
  }

  Future<void> _transportLoadUrl(String url) async {
    if (!_isPermittedNavigationTarget(url)) {
      throw ArgumentError('Blocked disallowed WebView navigation URL');
    }
    if (_customTransport != null) {
      await _customTransport.loadUrl(url);
      return;
    }
    if (_flutterController != null) {
      final parsed = Uri.tryParse(url.trim());
      if (parsed == null) {
        throw const FormatException('Invalid WebView navigation URL');
      }
      if (parsed.scheme.toLowerCase() == 'file') {
        await _flutterController!.loadFile(parsed.toFilePath());
      } else {
        await _flutterController!.loadRequest(parsed);
      }
      return;
    }
    if (_cefReady && _cefController != null) {
      await _cefController!.setNavigationPolicy(
        enforce: allowedNavigationOrigins.isNotEmpty,
        allowedOrigins: allowedNavigationOrigins,
        loopbackOrigin: activeLoopbackOrigin?.toString(),
        allowedHostedFileUri: activeHostedFileUri?.toString(),
      );
      await _cefController!.loadUrl(url);
      return;
    }
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.loadUrl(url);
      return;
    }
  }

  Future<void> _transportLoadHtmlString(String html, {String? baseUrl}) async {
    if (_customTransport != null) {
      await _customTransport.loadHtmlString(html, baseUrl: baseUrl);
      return;
    }
    if (_flutterController != null) {
      await _flutterController!.loadHtmlString(html, baseUrl: baseUrl);
      return;
    }
    if (_cefReady && _cefController != null) {
      await _cefController!.setNavigationPolicy(
        enforce: allowedNavigationOrigins.isNotEmpty,
        allowedOrigins: allowedNavigationOrigins,
        loopbackOrigin: activeLoopbackOrigin?.toString(),
        allowedHostedFileUri: activeHostedFileUri?.toString(),
      );
      await _cefController!.loadStringContent(html, baseUrl: baseUrl);
      return;
    }
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.loadStringContent(html);
      return;
    }
  }

  Future<void> loadUrl(String url) async {
    final loadGen = ++_loadGeneration;
    _navigationIssued = false;
    await releaseHostedHtml();
    if (_disposed || loadGen != _loadGeneration) return;
    if (!_isPermittedNavigationTarget(url)) {
      debugPrint(
        '[BodockNativeWebView] Blocked disallowed loadUrl target',
      );
      _lastError = 'Blocked disallowed WebView navigation URL';
      onError?.call(_lastError!);
      _safeNotifyListeners();
      return;
    }
    _currentUrl = url;
    _currentHtml = null;
    if (_hasTransport) {
      _lastError = null;
    }
    _safeNotifyListeners();

    if (!_hasTransport) return;
    try {
      _navigationIssued = true;
      await _transportLoadUrl(url);
    } catch (e) {
      if (_disposed || loadGen != _loadGeneration) return;
      _lastError = BodockErrorSanitizer.sanitize(e);
      onError?.call(_lastError!);
      _safeNotifyListeners();
    }
  }

  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    final loadGen = ++_loadGeneration;
    _navigationIssued = false;
    await releaseHostedHtml();
    if (_disposed || loadGen != _loadGeneration) return;
    _currentHtml = html;
    _baseUrl = baseUrl;
    _currentUrl = baseUrl;
    if (_hasTransport) {
      _lastError = null;
    }
    _safeNotifyListeners();

    if (!_hasTransport) return;

    final bool isWeb = _isWebOverride ?? kIsWeb;
    if (!isWeb &&
        isBodockLargeHtml(html, thresholdBytes: _largeHtmlThresholdBytes)) {
      Object? loopbackError;
      try {
        final handle = await _localHtmlHost.hostViaLoopbackHttp(html);
        if (_disposed || loadGen != _loadGeneration) {
          await handle.dispose();
          return;
        }
        _hostedHtmlHandle = handle;
        _currentUrl = handle.url;
        _navigationIssued = true;
        await _transportLoadUrl(handle.url);
        if (!_disposed && loadGen == _loadGeneration) {
          _safeNotifyListeners();
        }
        return;
      } catch (e) {
        loopbackError = e;
        await releaseHostedHtml();
        if (_disposed || loadGen != _loadGeneration) return;
      }

      Object? fileError;
      try {
        final handle = await _localHtmlHost.hostViaTempFile(html);
        if (_disposed || loadGen != _loadGeneration) {
          await handle.dispose();
          return;
        }
        _hostedHtmlHandle = handle;
        _currentUrl = handle.url;
        _navigationIssued = true;
        await _transportLoadUrl(handle.url);
        if (!_disposed && loadGen == _loadGeneration) {
          _safeNotifyListeners();
        }
        return;
      } catch (e) {
        fileError = e;
        await releaseHostedHtml();
        if (_disposed || loadGen != _loadGeneration) return;
      }

      try {
        _navigationIssued = true;
        await _transportLoadHtmlString(html, baseUrl: baseUrl);
        if (!_disposed && loadGen == _loadGeneration) {
          _safeNotifyListeners();
        }
        return;
      } catch (e) {
        if (_disposed || loadGen != _loadGeneration) return;
        _lastError =
            'HTML 로드 실패 (loopback: ${BodockErrorSanitizer.sanitize(loopbackError)}, file: ${BodockErrorSanitizer.sanitize(fileError)}, inline: ${BodockErrorSanitizer.sanitize(e)})';
        onError?.call(_lastError!);
        _safeNotifyListeners();
        return;
      }
    }

    try {
      _navigationIssued = true;
      await _transportLoadHtmlString(html, baseUrl: baseUrl);
    } catch (e) {
      if (_disposed || loadGen != _loadGeneration) return;
      _lastError = BodockErrorSanitizer.sanitize(e);
      onError?.call(_lastError!);
      _safeNotifyListeners();
    }
  }

  Future<void> reload() async {
    if (_flutterController != null) {
      try {
        await _flutterController!.reload();
        return;
      } catch (e) {
        debugPrint('[BodockNativeWebView] reload error: $e');
      }
    }
    if (_cefReady && _cefController != null) {
      try {
        if (_currentHtml != null) {
          await loadHtmlString(_currentHtml!, baseUrl: _baseUrl);
          return;
        }
        if (_currentUrl != null &&
            _currentUrl!.isNotEmpty &&
            _currentUrl != 'about:blank') {
          await loadUrl(_currentUrl!);
          return;
        }
        await _cefController!.reload();
        return;
      } catch (e) {
        _lastError = formatBodockWindowsWebViewError(
          e,
          backend: BodockWindowsWebViewBackend.cef,
        );
        onError?.call(_lastError!);
        _safeNotifyListeners();
        return;
      }
    }
    if (_windowsReady && _windowsController != null) {
      // If we know the target URL/HTML, prefer explicit re-navigation on error
      // or if reload fails so a blank/stuck WebView2 page actually recovers.
      try {
        if (_currentHtml != null) {
          await loadHtmlString(_currentHtml!, baseUrl: _baseUrl);
          return;
        }
        if (_currentUrl != null &&
            _currentUrl!.isNotEmpty &&
            _currentUrl != 'about:blank') {
          await loadUrl(_currentUrl!);
          return;
        }
        await _windowsController!.reload();
        return;
      } catch (e) {
        _lastError = formatBodockWindowsWebViewError(
          e,
          backend: BodockWindowsWebViewBackend.webView2,
        );
        onError?.call(_lastError!);
        _safeNotifyListeners();
        return;
      }
    }
    if (_currentHtml != null) {
      await loadHtmlString(_currentHtml!, baseUrl: _baseUrl);
    } else if (_currentUrl != null) {
      await loadUrl(_currentUrl!);
    }
  }

  Future<bool> canGoBack() async {
    if (_flutterController != null) {
      return _flutterController!.canGoBack();
    }
    if (_cefReady && _cefController != null) {
      return _cefController!.canGoBack();
    }
    return false;
  }

  Future<void> goBack() async {
    if (_flutterController != null) {
      if (await _flutterController!.canGoBack()) {
        await _flutterController!.goBack();
      }
      return;
    }
    if (_cefReady && _cefController != null) {
      await _cefController!.goBack();
      return;
    }
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.goBack();
    }
  }

  /// Adjusts the native WebView zoom factor when supported (Windows CEF / WebView2).
  Future<void> setZoomFactor(double zoomFactor) async {
    if (_cefReady && _cefController != null) {
      try {
        await _cefController!.setZoomFactor(zoomFactor);
      } catch (e) {
        debugPrint('[BodockNativeWebView] CEF setZoomFactor error: $e');
      }
      return;
    }
    if (_windowsReady && _windowsController != null) {
      try {
        await _windowsController!.setZoomFactor(zoomFactor);
      } catch (e) {
        debugPrint('[BodockNativeWebView] setZoomFactor error: $e');
      }
    }
  }

  /// Evaluates raw JavaScript inside the mounted WebView and returns the string
  /// result if available.
  Future<String?> evaluateJavascript(String script) async {
    _evaluatedScripts.add(script);
    if (_flutterController != null) {
      try {
        final result =
            await _flutterController!.runJavaScriptReturningResult(script);
        return result.toString();
      } catch (_) {
        await _flutterController!.runJavaScript(script);
        return null;
      }
    }
    if (_cefReady && _cefController != null) {
      try {
        final result = await _cefController!.executeScript(script);
        return result?.toString();
      } catch (_) {
        return null;
      }
    }
    if (_windowsReady && _windowsController != null) {
      try {
        final result = await _windowsController!.executeScript(script);
        return result?.toString();
      } catch (_) {
        return null;
      }
    }
    if (headlessJsEvaluator != null) {
      return headlessJsEvaluator!(script);
    }
    return null;
  }

  /// Explicitly tears down the underlying platform WebView controller and
  /// hosted HTML server so callers (such as modal viewers) can await clean
  /// Win32 WebView2 disposal before popping or reopening.
  static Future<void> _pendingWindowsDispose = Future<void>.value();
  VoidCallback? _onCancelWindowsSubs;

  /// Waits for one Flutter frame after detaching [_windowsController] so
  /// `ww.Webview` (`Texture(textureId)`) is removed from the layer tree before
  /// `webview_windows` destroys its native `TextureBridgeGpu` on the platform
  /// thread. Prevents raster-thread use-after-free crashes in Windows sub-windows.
  static Future<void> _awaitTextureUnmountFrame() async {
    try {
      final binding = WidgetsBinding.instance;
      for (var i = 0; i < 2; i++) {
        final completer = Completer<void>();
        binding.addPostFrameCallback((_) {
          if (!completer.isCompleted) {
            completer.complete();
          }
        });
        binding.scheduleFrame();
        await completer.future.timeout(const Duration(milliseconds: 125));
      }
    } catch (_) {
      // Non-binding unit tests or already-shutting-down bindings.
    }
  }

  static final Map<ww.WebviewController, _WindowsWebViewSlot>
      _windowsSlotsByController =
      <ww.WebviewController, _WindowsWebViewSlot>{};
  static final Map<String, List<_WindowsWebViewSlot>>
      _parkedWindowsSlotsBySignature =
      <String, List<_WindowsWebViewSlot>>{};
  static const int _maxParkedWindowsSlots = 2;

  static int get _totalParkedWindowsSlots =>
      _parkedWindowsSlotsBySignature.values
          .fold<int>(0, (sum, list) => sum + list.length);

  static String windowsPoolSignatureForScripts(List<String> scripts) {
    final normalized = scripts
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList()
      ..sort();
    return normalized.join('\u0000');
  }

  @visibleForTesting
  static Future<void> Function(
    String op,
    ww.WebviewController wc,
  )? windowsParkOpOverride;

  @visibleForTesting
  static int get parkedWindowsCountForTest => _totalParkedWindowsSlots;

  @visibleForTesting
  static int get trackedWindowsSlotCountForTest =>
      _windowsSlotsByController.length;

  @visibleForTesting
  static String? windowsSlotNonceForTest(ww.WebviewController wc) =>
      _windowsSlotsByController[wc]?.activeNonce;

  @visibleForTesting
  static int parkedWindowsCountForScriptsForTest(List<String> scripts) {
    final sig = windowsPoolSignatureForScripts(scripts);
    return _parkedWindowsSlotsBySignature[sig]?.length ?? 0;
  }

  @visibleForTesting
  static ww.WebviewController? takeParkedWindowsControllerForTest(
    List<String> scripts,
  ) {
    final sig = windowsPoolSignatureForScripts(scripts);
    return _takeParkedWindowsSlot(sig)?.controller;
  }

  @visibleForTesting
  static bool releaseUnparkedWindowsSlotForTest(ww.WebviewController wc) {
    final slot = _windowsSlotsByController[wc];
    _releaseUnparkedWindowsSlot(wc);
    return slot?.isSubDisposed ?? false;
  }

  @visibleForTesting
  static void resetWindowsPoolForTest() {
    for (final slot in _windowsSlotsByController.values) {
      slot.disposeSub();
    }
    _parkedWindowsSlotsBySignature.clear();
    _windowsSlotsByController.clear();
    windowsParkOpOverride = null;
    _pendingWindowsDispose = Future<void>.value();
  }

  static _WindowsWebViewSlot _slotForWindowsController(
    ww.WebviewController wc, {
    String scriptSignature = '',
  }) {
    return _windowsSlotsByController.putIfAbsent(
      wc,
      () => _WindowsWebViewSlot(wc, scriptSignature: scriptSignature),
    );
  }

  static _WindowsWebViewSlot? _takeParkedWindowsSlot(String scriptSignature) {
    final bucket = _parkedWindowsSlotsBySignature[scriptSignature];
    if (bucket == null || bucket.isEmpty) return null;
    final slot = bucket.removeLast();
    if (bucket.isEmpty) {
      _parkedWindowsSlotsBySignature.remove(scriptSignature);
    }
    return slot;
  }

  /// Drops an overflow or dead-on-resume slot from the Dart tracking map and
  /// cancels its `webMessage` subscription WITHOUT calling native `wc.dispose()`.
  static void _releaseUnparkedWindowsSlot(ww.WebviewController wc) {
    final removed = _windowsSlotsByController.remove(wc);
    removed?.disposeSub();
  }

  static Future<void> _runWindowsParkOp(
    String op,
    ww.WebviewController wc,
    Future<void> Function() action,
  ) async {
    final override = windowsParkOpOverride;
    if (override != null) {
      await override(op, wc);
      return;
    }
    await action();
  }

  /// Safely parks a Windows WebView2 controller (stop -> about:blank ->
  /// suspend) and returns it to the reusable pool WITHOUT calling
  /// `wc.dispose()`, avoiding `webview_windows 0.4.0`'s native `0xC0000409`
  /// fail-fast crash in `flutter_windows.dll` during `~WebviewBridge()`.
  static Future<void> _enqueueWindowsDispose(ww.WebviewController wc) {
    final slot = _windowsSlotsByController[wc];
    if (slot != null) {
      slot.onWebMessage = null;
      slot.activeNonce = null;
      slot.activeOrigin = null;
    }
    final next = _pendingWindowsDispose.then((_) async {
      BodockTbpCloseDiag.log(
        'NativeWebView.park.start',
        'parked=$_totalParkedWindowsSlots',
      );
      // 1. Stop any active navigation/timers first.
      try {
        await _runWindowsParkOp(
          'stop',
          wc,
          () => wc.stop().timeout(const Duration(milliseconds: 250)),
        );
      } catch (e) {
        debugPrint('[BodockNativeWebView] park stop error: $e');
      }
      // 2. Navigate to about:blank to release textbook DOM/audio/video/JS.
      try {
        await _runWindowsParkOp(
          'loadBlank',
          wc,
          () => wc
              .loadUrl('about:blank')
              .timeout(const Duration(milliseconds: 250)),
        );
      } catch (e) {
        debugPrint('[BodockNativeWebView] park loadBlank error: $e');
      }
      // 3. Suspend: stops TextureBridge GPU capture & suspends renderer.
      try {
        await _runWindowsParkOp(
          'suspend',
          wc,
          () => wc.suspend().timeout(const Duration(milliseconds: 250)),
        );
      } catch (e) {
        debugPrint('[BodockNativeWebView] park suspend error: $e');
      }
      // 4. Park in signature-partitioned pool (never invoke native `wc.dispose()`).
      if (slot != null && !slot.isSubDisposed) {
        final bucket = _parkedWindowsSlotsBySignature.putIfAbsent(
          slot.scriptSignature,
          () => <_WindowsWebViewSlot>[],
        );
        if (!bucket.contains(slot)) {
          if (_totalParkedWindowsSlots < _maxParkedWindowsSlots) {
            bucket.add(slot);
          } else {
            if (bucket.isEmpty) {
              _parkedWindowsSlotsBySignature.remove(slot.scriptSignature);
            }
            _releaseUnparkedWindowsSlot(wc);
          }
        }
      }
      BodockTbpCloseDiag.log(
        'NativeWebView.park.done',
        'parked=$_totalParkedWindowsSlots tracked=${_windowsSlotsByController.length}',
      );
    });
    _pendingWindowsDispose = next.catchError((_) {});
    return _pendingWindowsDispose;
  }

  @visibleForTesting
  void attachWindowsForTest(
    ww.WebviewController controller, {
    List<String> initialDocumentScripts = const <String>[],
  }) {
    final sig = windowsPoolSignatureForScripts(initialDocumentScripts);
    final slot = BodockNativeWebViewController._slotForWindowsController(
      controller,
      scriptSignature: sig,
    );
    if (enforceJsBridgeNonce) {
      final nonce = _jsBridgeNonce ?? rotateJsBridgeNonce();
      slot.activeNonce = nonce;
    }
    _attachWindows(controller);
  }

  static Future<void> _awaitPendingWindowsDispose() async {
    try {
      await _pendingWindowsDispose.timeout(const Duration(milliseconds: 2200));
    } catch (e) {
      debugPrint('[BodockNativeWebView] pendingWindowsDispose wait error: $e');
    }
  }

  /// Waits for any serialized background Windows WebView2 teardown to settle.
  static Future<void> awaitPendingWindowsDispose() =>
      _awaitPendingWindowsDispose();

  /// Detaches the Windows WebView2 texture from the Flutter layer tree and
  /// waits for two unmount frames (~32 ms) before scheduling slow COM
  /// `suspend/stop/dispose` in the background. Safe to call right before
  /// `Navigator.pop()` so `dispose()` never races with `TextureBridgeGpu`.
  Future<void> detachWindowsForBackgroundDispose() async {
    _disposeGeneration++;
    _loadGeneration++;
    _jsBridgeNonce = null;
    _windowsReady = false;
    _cefReady = false;
    _isReady = false;
    final cancelSubs = _onCancelWindowsSubs;
    _onCancelWindowsSubs = null;
    cancelSubs?.call();
    final wc = _windowsController;
    final cef = _cefController;
    if (wc != null) {
      final slot = _windowsSlotsByController[wc];
      if (slot != null) {
        slot.onWebMessage = null;
        slot.activeNonce = null;
        slot.activeOrigin = null;
      }
    }
    _windowsController = null;
    _cefController = null;
    _flutterController = null;
    _safeNotifyListeners();
    BodockTbpCloseDiag.log(
      'NativeWebView.detachWindowsForBackgroundDispose',
      'hasWc=${wc != null} hasCef=${cef != null}',
    );
    if (wc != null || cef != null) {
      await _awaitTextureUnmountFrame();
    }
    unawaited(releaseHostedHtml());
    if (cef != null) {
      unawaited(cef.dispose());
    }
    if (wc != null) {
      unawaited(_enqueueWindowsDispose(wc));
    }
  }

  Future<void> disposePlatformWebView() async {
    _disposeGeneration++;
    _loadGeneration++;
    _jsBridgeNonce = null;
    _windowsReady = false;
    _cefReady = false;
    _isReady = false;
    final cancelSubs = _onCancelWindowsSubs;
    _onCancelWindowsSubs = null;
    cancelSubs?.call();
    final wc = _windowsController;
    final cef = _cefController;
    _windowsController = null;
    _cefController = null;
    _flutterController = null;
    _safeNotifyListeners();
    if (wc != null || cef != null) {
      await _awaitTextureUnmountFrame();
    }
    await releaseHostedHtml();
    if (cef != null) {
      await cef.dispose();
    }
    if (wc != null) {
      await _enqueueWindowsDispose(wc);
    }
  }

  /// Reclaims native host keyboard focus from an embedded WebView2 child HWND
  /// back to the Flutter view (and optionally blurs any active DOM element).
  ///
  /// Pass `blurDom: false` during dialog teardown so no unawaited
  /// `executeScript` races with `wc.suspend()` / `wc.dispose()`.
  Future<bool> reclaimHostFocus({bool blurDom = true}) {
    final existing = _inFlightReclaim;
    if (existing != null) return existing;
    final future = _reclaimHostFocusInternal(blurDom: blurDom);
    _inFlightReclaim = future;
    future.whenComplete(() {
      if (identical(_inFlightReclaim, future)) {
        _inFlightReclaim = null;
      }
    });
    return future;
  }

  Future<bool> _reclaimHostFocusInternal({bool blurDom = true}) async {
    var focused = true;
    if (!kIsWeb && Platform.isWindows) {
      focused = false;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final res =
              await _windowOverlayChannel.invokeMethod<bool>('focusFlutterView');
          if (res == true) {
            focused = true;
            break;
          }
        } on MissingPluginException {
          // Headless/test environments without the native runner channel.
          focused = true;
          break;
        } catch (e) {
          debugPrint('[BodockNativeWebView] focus attempt $attempt failed: $e');
        }
        if (attempt == 0 && !_disposed) {
          await Future<void>.delayed(const Duration(milliseconds: 24));
        }
      }
    }
    // Blur DOM activeElement asynchronously AFTER native Win32 focus reclaim
    // so slow WebView2 JS never blocks or delays focusFlutterView.
    if (blurDom &&
        !_disposed &&
        (_windowsReady || _isReady || headlessJsEvaluator != null)) {
      unawaited(
        evaluateJavascript(
          'try { if (document.activeElement && document.activeElement.blur) document.activeElement.blur(); } catch (err) { console.debug("[evc-wv] blur skipped:", err); }',
        ).timeout(const Duration(milliseconds: 120)).catchError((_) => null),
      );
    }
    return focused;
  }

  @override
  void dispose() {
    _disposed = true;
    _disposeGeneration++;
    _loadGeneration++;
    _navigationIssued = false;
    _inFlightReclaim = null;
    _windowsReady = false;
    _cefReady = false;
    _isReady = false;
    unawaited(releaseHostedHtml());
    final cancelSubs = _onCancelWindowsSubs;
    _onCancelWindowsSubs = null;
    cancelSubs?.call();
    final wc = _windowsController;
    final cef = _cefController;
    _windowsController = null;
    _cefController = null;
    BodockTbpCloseDiag.log(
      'NativeWebView.dispose',
      'hasWc=${wc != null} hasCef=${cef != null}',
    );
    if (cef != null) {
      unawaited(
        _awaitTextureUnmountFrame().then((_) => cef.dispose()),
      );
    }
    if (wc != null) {
      unawaited(
        _awaitTextureUnmountFrame().then((_) => _enqueueWindowsDispose(wc)),
      );
    }
    _flutterController = null;
    super.dispose();
  }
}

/// Root (L0) Low-Level Native WebView Widget.
///
/// Strictly domain-agnostic: mounts `webview_flutter` (Android/iOS/macOS),
/// `webview_windows` (Windows WebView2), or a headless fallback (Linux/Web/tests).
/// Exposes [BodockNativeWebViewController.evaluateJavascript] and raw JS->Dart
/// message callbacks via [onJsMessage] so `webview.sys.BDM` can inject
/// `window.BodockSDK` and enforce third-party sandboxing on top of it.
class BodockNativeWebView extends StatefulWidget {
  const BodockNativeWebView({
    super.key,
    this.initialUrl,
    this.initialHtml,
    this.baseUrl,
    this.controller,
    this.jsChannelName = 'BodockNativeChannel',
    this.initialDocumentScripts = const <String>[],
    this.allowedOrigins = const <String>{},
    this.enforceJsBridgeNonce = false,
    this.onJsMessage,
    this.onPageStarted,
    this.onPageFinished,
    this.onError,
    this.onRetry,
    this.loadTimeout,
    this.backgroundColor = Colors.transparent,
    this.enableCefOverride,
    this.cefControllerFactory,
  });

  final String? initialUrl;
  final String? initialHtml;
  final String? baseUrl;
  final BodockNativeWebViewController? controller;
  final String jsChannelName;
  /// Scripts registered to run on every document (and child iframe) creation
  /// before page scripts execute and before [onPageFinished] fires.
  final List<String> initialDocumentScripts;
  /// Explicit navigation origin allowlist (`scheme://host[:port]`). When empty,
  /// origins derived from [initialUrl], [baseUrl], and loopback HTTP hosting
  /// are permitted automatically while external navigations are blocked.
  final Set<String> allowedOrigins;
  /// When true, enforces per-session nonce verification in [dispatchJsMessage].
  final bool enforceJsBridgeNonce;
  final void Function(String rawMessage)? onJsMessage;
  final void Function(String url)? onPageStarted;
  final void Function(String url)? onPageFinished;
  final void Function(String error)? onError;
  final VoidCallback? onRetry;
  final Duration? loadTimeout;
  final Color backgroundColor;
  /// Optional override for [kBodockEnableCef] (useful in tests or per-view opt-out).
  final bool? enableCefOverride;
  /// Optional factory for creating [BodockCefWindowsController] instances in tests.
  final BodockCefWindowsController Function()? cefControllerFactory;

  @override
  State<BodockNativeWebView> createState() => _BodockNativeWebViewState();
}

class _BodockNativeWebViewState extends State<BodockNativeWebView> {
  late final BodockNativeWebViewController _controller;
  late final bool _ownsController;
  int _initGeneration = 0;
  StreamSubscription<ww.LoadingState>? _windowsLoadingSub;
  StreamSubscription<BodockCefLoadingState>? _cefLoadingSub;
  StreamSubscription<dynamic>? _cefWebMessageSub;
  StreamSubscription<String>? _cefErrorSub;
  Timer? _loadTimeoutTimer;
  bool _pageFinished = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? BodockNativeWebViewController();
    if (widget.onJsMessage != null) {
      _controller.onJsMessage = widget.onJsMessage;
    }
    if (widget.onError != null) {
      _controller.onError = widget.onError;
    }
    if (widget.enforceJsBridgeNonce) {
      _controller.rotateJsBridgeNonce(enforce: true);
    }
    _startLoadTimeout();
    unawaited(_initPlatformWebView());
  }

  void _startLoadTimeout() {
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = null;
    final timeout = widget.loadTimeout;
    if (timeout == null) return;
    _loadTimeoutTimer = Timer(timeout, () {
      if (!mounted || _pageFinished) return;
      _controller.reportError('위젯 데이터를 불러오지 못했습니다 (시간 초과)');
    });
  }

  Set<String> _effectiveAllowedOrigins() {
    final origins = <String>{...widget.allowedOrigins};
    for (final candidate in <String?>[
      widget.initialUrl,
      widget.baseUrl,
      _controller.currentUrl,
    ]) {
      if (candidate == null || candidate.trim().isEmpty) continue;
      final canonical = canonicalizeNavigationOrigin(candidate);
      if (canonical != null) {
        origins.add(canonical);
      }
    }
    return origins;
  }

  void _syncBridgeNonceToPage() {
    if (!_controller.enforceJsBridgeNonce) return;
    final nonce = _controller.jsBridgeNonce;
    if (nonce == null || nonce.isEmpty) return;
    final bootstrap = buildBodockJsBridgeNonceBootstrapScript(
      channelName: widget.jsChannelName,
    );
    unawaited(
      _controller
          .evaluateJavascript(
            '$bootstrap\nwindow.__bodockSetBridgeNonce?.(${jsonEncode(nonce)});',
          )
          .catchError((Object e) {
            debugPrint(
              '[BodockNativeWebView] nonce sync failed: ${BodockErrorSanitizer.sanitize(e)}',
            );
            return '';
          }),
    );
  }

  void _markPageFinished(String url) {
    _pageFinished = true;
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = null;
    _syncBridgeNonceToPage();
    widget.onPageFinished?.call(url);
  }

  void _handleRetry() {
    _pageFinished = false;
    _controller.clearError();
    final targetUrl =
        _controller.currentUrl ?? widget.initialUrl ?? widget.baseUrl ?? 'about:blank';
    widget.onPageStarted?.call(targetUrl);
    _startLoadTimeout();
    if (widget.onRetry != null) {
      widget.onRetry!();
      return;
    }
    if (!kIsWeb && Platform.isWindows && !_controller._hasTransport) {
      unawaited(_initPlatformWebView());
      return;
    }
    unawaited(_controller.reload());
  }

  @override
  void didUpdateWidget(covariant BodockNativeWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onJsMessage != oldWidget.onJsMessage &&
        widget.onJsMessage != null) {
      _controller.onJsMessage = widget.onJsMessage;
    }
    if (widget.onError != oldWidget.onError && widget.onError != null) {
      _controller.onError = widget.onError;
    }
    if (widget.initialUrl != oldWidget.initialUrl &&
        widget.initialUrl != null &&
        widget.initialUrl!.isNotEmpty) {
      _pageFinished = false;
      _startLoadTimeout();
      unawaited(_controller.loadUrl(appendBodockEmbedParam(widget.initialUrl!)));
    } else if (widget.initialHtml != oldWidget.initialHtml &&
        widget.initialHtml != null) {
      _pageFinished = false;
      _startLoadTimeout();
      unawaited(
        _controller.loadHtmlString(widget.initialHtml!, baseUrl: widget.baseUrl),
      );
    }
  }

  @override
  void dispose() {
    _initGeneration++;
    _loadTimeoutTimer?.cancel();
    unawaited(_windowsLoadingSub?.cancel());
    unawaited(_cefLoadingSub?.cancel());
    unawaited(_cefWebMessageSub?.cancel());
    unawaited(_cefErrorSub?.cancel());
    if (_ownsController) {
      _controller.dispose();
    } else {
      unawaited(_controller.releaseHostedHtml());
    }
    super.dispose();
  }

  Future<void> _initPlatformWebView() async {
    if (kIsWeb ||
        _controller._customTransport != null ||
        _controller.headlessJsEvaluator != null) {
      await _mountHeadless();
      return;
    }

    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      try {
        final fc = wf.WebViewController()
          ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
          ..setBackgroundColor(widget.backgroundColor)
          ..addJavaScriptChannel(
            widget.jsChannelName,
            onMessageReceived: (msg) {
              _controller.dispatchJsMessage(msg.message);
            },
          )
          ..setNavigationDelegate(
            wf.NavigationDelegate(
              onNavigationRequest: (req) {
                final allowed = isAllowedNavigationUrl(
                  req.url,
                  allowedOrigins: _effectiveAllowedOrigins(),
                  loopbackOrigin: _controller.activeLoopbackOrigin,
                  allowedHostedFileUri: _controller.activeHostedFileUri,
                );
                if (!allowed) {
                  debugPrint(
                    '[BodockNativeWebView] Blocked navigation: ${BodockErrorSanitizer.sanitize(req.url)}',
                  );
                  return wf.NavigationDecision.prevent;
                }
                return wf.NavigationDecision.navigate;
              },
              onPageStarted: (url) {
                _syncBridgeNonceToPage();
                widget.onPageStarted?.call(url);
              },
              onPageFinished: (url) => _markPageFinished(url),
              onWebResourceError: (err) {
                _loadTimeoutTimer?.cancel();
                widget.onError?.call(err.description);
              },
            ),
          );
        _controller._attachFlutter(fc);
        if (widget.initialHtml != null) {
          await _controller.loadHtmlString(
            widget.initialHtml!,
            baseUrl: widget.baseUrl,
          );
        } else if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
          await _controller.loadUrl(appendBodockEmbedParam(widget.initialUrl!));
        }
        if (mounted) setState(() {});
        return;
      } catch (e) {
        await _mountHeadless(error: e.toString());
        return;
      }
    }

    if (Platform.isWindows) {
      final gen = ++_initGeneration;
      final disposeGen = _controller._disposeGeneration;
      final cefEnabled = widget.enableCefOverride ?? kBodockEnableCef;
      final backendOrder = resolveWindowsWebViewBackendOrder(
        cefEnabled: cefEnabled,
      );
      Object? cefInitError;

      if (backendOrder.first == BodockWindowsWebViewBackend.cef) {
        BodockCefWindowsController? cef;
        try {
          cef = widget.cefControllerFactory?.call() ??
              BodockCefWindowsController();
          await cef
              .initialize(jsChannelName: widget.jsChannelName)
              .timeout(const Duration(seconds: 8));
          if (!mounted ||
              _controller.isDisposed ||
              gen != _initGeneration ||
              disposeGen != _controller._disposeGeneration) {
            await cef.dispose();
            return;
          }
          await cef
              .setBackgroundColor(widget.backgroundColor)
              .timeout(const Duration(seconds: 2));
          await cef
              .setNavigationPolicy(
                enforce: _effectiveAllowedOrigins().isNotEmpty,
                allowedOrigins: _effectiveAllowedOrigins(),
                loopbackOrigin: _controller.activeLoopbackOrigin?.toString(),
                allowedHostedFileUri: _controller.activeHostedFileUri?.toString(),
              )
              .timeout(const Duration(seconds: 2));
          for (final script in widget.initialDocumentScripts) {
            if (script.trim().isEmpty) continue;
            try {
              await cef
                  .addScriptToExecuteOnDocumentCreated(script)
                  .timeout(const Duration(seconds: 2));
              _controller._registeredDocumentScripts.add(script);
            } catch (e) {
              debugPrint('[BodockNativeWebView] CEF script register error: $e');
            }
          }
          if (_controller.enforceJsBridgeNonce) {
            final bootstrap = buildBodockJsBridgeNonceBootstrapScript(
              channelName: widget.jsChannelName,
            );
            try {
              await cef
                  .addScriptToExecuteOnDocumentCreated(bootstrap)
                  .timeout(const Duration(seconds: 2));
            } catch (e) {
              debugPrint(
                '[BodockNativeWebView] CEF nonce bootstrap register error: ${BodockErrorSanitizer.sanitize(e)}',
              );
            }
            _controller.rotateJsBridgeNonce(enforce: true);
          }
          _cefWebMessageSub = cef.webMessage.listen((msg) {
            final raw =
                msg is Map || msg is List ? jsonEncode(msg) : msg.toString();
            _controller.dispatchJsMessage(raw);
          });
          _cefLoadingSub = cef.loadingState.listen((state) {
            if (!mounted) return;
            final activeUrl =
                _controller.currentUrl ?? widget.baseUrl ?? 'about:blank';
            if (state == BodockCefLoadingState.loading) {
              _pageFinished = false;
              if (_loadTimeoutTimer == null || !_loadTimeoutTimer!.isActive) {
                _startLoadTimeout();
              }
              _syncBridgeNonceToPage();
              widget.onPageStarted?.call(activeUrl);
            } else if (state == BodockCefLoadingState.navigationCompleted) {
              if (!_controller._navigationIssued) {
                return;
              }
              final expectsRealContent = (widget.initialUrl != null &&
                      widget.initialUrl!.isNotEmpty &&
                      widget.initialUrl != 'about:blank') ||
                  (widget.initialHtml != null &&
                      widget.initialHtml!.isNotEmpty);
              if (expectsRealContent && activeUrl == 'about:blank') {
                return;
              }
              _markPageFinished(activeUrl);
            }
          });
          _cefErrorSub = cef.navigationError.listen((rawErr) {
            if (!mounted) return;
            _loadTimeoutTimer?.cancel();
            final friendly = formatBodockWindowsWebViewError(
              rawErr,
              backend: BodockWindowsWebViewBackend.cef,
            );
            _controller.reportError(friendly);
          });
          final cefWebMsgSub = _cefWebMessageSub;
          final cefLoadSub = _cefLoadingSub;
          final cefErrSub = _cefErrorSub;
          _controller._onCancelWindowsSubs = () {
            unawaited(cefWebMsgSub?.cancel());
            unawaited(cefLoadSub?.cancel());
            unawaited(cefErrSub?.cancel());
            if (identical(_cefWebMessageSub, cefWebMsgSub)) {
              _cefWebMessageSub = null;
            }
            if (identical(_cefLoadingSub, cefLoadSub)) {
              _cefLoadingSub = null;
            }
            if (identical(_cefErrorSub, cefErrSub)) {
              _cefErrorSub = null;
            }
          };
          _controller._attachCef(cef);
          _pageFinished = false;
          _startLoadTimeout();
          if (widget.initialHtml != null) {
            await _controller.loadHtmlString(
              widget.initialHtml!,
              baseUrl: widget.baseUrl,
            );
          } else if (widget.initialUrl != null &&
              widget.initialUrl!.isNotEmpty) {
            await _controller.loadUrl(appendBodockEmbedParam(widget.initialUrl!));
          }
          if (mounted) setState(() {});
          return;
        } on MissingPluginException catch (e) {
          cefInitError = e;
          debugPrint(
            '[BodockNativeWebView] CEF channel unavailable (MissingPluginException) — falling back to webview_windows: ${BodockErrorSanitizer.sanitize(e)}',
          );
          BodockTbpCloseDiag.log(
            'NativeWebView.cefFallback',
            'reason=MissingPluginException',
          );
          if (cef != null && _controller._cefController != cef) {
            unawaited(cef.dispose());
          }
        } on PlatformException catch (e) {
          cefInitError = e;
          debugPrint(
            '[BodockNativeWebView] CEF PlatformException (${e.code}) — falling back to webview_windows: ${BodockErrorSanitizer.sanitize(e)}',
          );
          BodockTbpCloseDiag.log(
            'NativeWebView.cefFallback',
            'reason=PlatformException(${e.code})',
          );
          if (cef != null && _controller._cefController != cef) {
            unawaited(cef.dispose());
          }
        } catch (e) {
          cefInitError = e;
          debugPrint(
            '[BodockNativeWebView] CEF init failed (${e.runtimeType}) — falling back to webview_windows: ${BodockErrorSanitizer.sanitize(e)}',
          );
          BodockTbpCloseDiag.log(
            'NativeWebView.cefFallback',
            'reason=${e.runtimeType}',
          );
          if (cef != null && _controller._cefController != cef) {
            unawaited(cef.dispose());
          }
        }
        if (!mounted ||
            _controller.isDisposed ||
            gen != _initGeneration ||
            disposeGen != _controller._disposeGeneration) {
          return;
        }
      }

      await BodockNativeWebViewController._awaitPendingWindowsDispose();
      if (!mounted ||
          _controller.isDisposed ||
          gen != _initGeneration ||
          disposeGen != _controller._disposeGeneration) {
        return;
      }
      final scriptSignature =
          BodockNativeWebViewController.windowsPoolSignatureForScripts(
        widget.initialDocumentScripts,
      );
      ww.WebviewController? wc;
      _WindowsWebViewSlot? slot;
      try {
        final parked = BodockNativeWebViewController._takeParkedWindowsSlot(
          scriptSignature,
        );
        if (parked != null) {
          try {
            await parked.controller
                .resume()
                .timeout(const Duration(seconds: 2));
            try {
              await parked.controller
                  .setZoomFactor(1.0)
                  .timeout(const Duration(seconds: 2));
            } catch (e) {
              debugPrint('[BodockNativeWebView] parked setZoomFactor error: $e');
            }
            slot = parked;
            wc = parked.controller;
            BodockTbpCloseDiag.log('NativeWebView.reuseParked', 'resumed=true');
          } catch (_) {
            // Parked renderer died; clean up Dart slot/sub without native dispose.
            BodockNativeWebViewController._releaseUnparkedWindowsSlot(
              parked.controller,
            );
            slot = null;
            wc = null;
          }
        }
        if (wc == null) {
          wc = ww.WebviewController();
          unawaited(BodockNativeWebViewController.markNativeWebViewUsedOnce());
          await wc.initialize().timeout(const Duration(seconds: 8));
          slot = BodockNativeWebViewController._slotForWindowsController(
            wc,
            scriptSignature: scriptSignature,
          );
        }
        if (!mounted ||
            _controller.isDisposed ||
            gen != _initGeneration ||
            disposeGen != _controller._disposeGeneration) {
          await BodockNativeWebViewController._enqueueWindowsDispose(wc);
          return;
        }
        await wc
            .setBackgroundColor(widget.backgroundColor)
            .timeout(const Duration(seconds: 2));
        if (!mounted ||
            _controller.isDisposed ||
            gen != _initGeneration ||
            disposeGen != _controller._disposeGeneration) {
          await BodockNativeWebViewController._enqueueWindowsDispose(wc);
          return;
        }
        final activeSlot = slot!;
        void handleWebMessage(dynamic msg) {
          if (_controller.enforceJsBridgeNonce &&
              (activeSlot.activeNonce == null ||
                  activeSlot.activeNonce != _controller.jsBridgeNonce)) {
            debugPrint(
              '[BodockNativeWebView] Dropped Windows slot web message (slot_nonce_mismatch)',
            );
            return;
          }
          final raw = msg is Map || msg is List
              ? jsonEncode(msg)
              : msg.toString();
          _controller.dispatchJsMessage(raw);
        }
        _windowsLoadingSub = wc.loadingState.listen((state) {
          if (!mounted) return;
          final activeUrl =
              _controller.currentUrl ?? widget.baseUrl ?? 'about:blank';
          if (state == ww.LoadingState.loading) {
            _pageFinished = false;
            if (_loadTimeoutTimer == null || !_loadTimeoutTimer!.isActive) {
              _startLoadTimeout();
            }
            _syncBridgeNonceToPage();
            widget.onPageStarted?.call(activeUrl);
          } else if (state == ww.LoadingState.navigationCompleted) {
            if (!_controller._navigationIssued) {
              return;
            }
            final expectsRealContent = (widget.initialUrl != null &&
                    widget.initialUrl!.isNotEmpty &&
                    widget.initialUrl != 'about:blank') ||
                (widget.initialHtml != null && widget.initialHtml!.isNotEmpty);
            if (expectsRealContent && activeUrl == 'about:blank') {
              return;
            }
            _markPageFinished(activeUrl);
          }
        });
        final loadingSub = _windowsLoadingSub;
        _controller._onCancelWindowsSubs = () {
          if (identical(activeSlot.onWebMessage, handleWebMessage)) {
            activeSlot.onWebMessage = null;
          }
          unawaited(loadingSub?.cancel());
          if (identical(_windowsLoadingSub, loadingSub)) _windowsLoadingSub = null;
        };
        for (final script in widget.initialDocumentScripts) {
          if (script.trim().isEmpty) continue;
          if (activeSlot.registeredScripts.contains(script)) {
            _controller._registeredDocumentScripts.add(script);
            continue;
          }
          try {
            await wc
                .addScriptToExecuteOnDocumentCreated(script)
                .timeout(const Duration(seconds: 2));
            activeSlot.registeredScripts.add(script);
            _controller._registeredDocumentScripts.add(script);
          } catch (e) {
            debugPrint('[BodockNativeWebView] script register error: $e');
          }
        }
        if (_controller.enforceJsBridgeNonce) {
          final bootstrap = buildBodockJsBridgeNonceBootstrapScript(
            channelName: widget.jsChannelName,
          );
          if (!activeSlot.registeredScripts.contains(bootstrap)) {
            try {
              await wc
                  .addScriptToExecuteOnDocumentCreated(bootstrap)
                  .timeout(const Duration(seconds: 2));
              activeSlot.registeredScripts.add(bootstrap);
            } catch (e) {
              debugPrint(
                '[BodockNativeWebView] nonce bootstrap register error: ${BodockErrorSanitizer.sanitize(e)}',
              );
            }
          }
          final sessionNonce = _controller.rotateJsBridgeNonce(enforce: true);
          activeSlot.activeNonce = sessionNonce;
          activeSlot.activeOrigin = canonicalizeNavigationOrigin(
            widget.initialUrl ?? widget.baseUrl ?? '',
          );
        } else {
          activeSlot.activeNonce = null;
          activeSlot.activeOrigin = null;
        }
        _controller._attachWindows(wc);
        // Bind webMessage only right before issuing the new navigation so any
        // stale messages drained during resume()/setup are dropped.
        activeSlot.onWebMessage = handleWebMessage;
        // Start the load timeout now that WebView2 init & prior teardown finished.
        _pageFinished = false;
        _startLoadTimeout();
        if (widget.initialHtml != null) {
          await _controller.loadHtmlString(
            widget.initialHtml!,
            baseUrl: widget.baseUrl,
          );
        } else if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
          await _controller.loadUrl(appendBodockEmbedParam(widget.initialUrl!));
        }
        if (mounted) setState(() {});
        return;
      } catch (e) {
        if (wc != null && _controller._windowsController != wc) {
          try {
            await BodockNativeWebViewController._enqueueWindowsDispose(wc);
          } catch (e) {
            debugPrint('[BodockNativeWebView] enqueueWindowsDispose error: $e');
          }
        }
        if (!mounted || _controller.isDisposed || gen != _initGeneration || disposeGen != _controller._disposeGeneration) return;
        final friendlyError = cefInitError != null
            ? formatBodockWindowsWebViewError(
                cefInitError,
                backend: BodockWindowsWebViewBackend.cef,
                fallbackError: e,
              )
            : formatBodockWindowsWebViewError(
                e,
                backend: BodockWindowsWebViewBackend.webView2,
              );
        await _mountHeadless(error: friendlyError);
        return;
      }
    }

    await _mountHeadless();
  }

  Future<void> _mountHeadless({String? error}) async {
    for (final script in widget.initialDocumentScripts) {
      if (script.trim().isNotEmpty &&
          !_controller._registeredDocumentScripts.contains(script)) {
        _controller._registeredDocumentScripts.add(script);
      }
    }
    _controller._attachHeadless(error: error);
    if (error != null && error.isNotEmpty) {
      _loadTimeoutTimer?.cancel();
      if (widget.onError != null) {
        unawaited(Future<void>.microtask(() {
          if (mounted) widget.onError?.call(error);
        }));
      }
      if (mounted) setState(() {});
      return;
    }
    if (widget.initialHtml != null) {
      await _controller.loadHtmlString(
        widget.initialHtml!,
        baseUrl: widget.baseUrl,
      );
      _markPageFinished(widget.baseUrl ?? 'about:blank');
    } else if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
      await _controller.loadUrl(appendBodockEmbedParam(widget.initialUrl!));
      _markPageFinished(widget.initialUrl!);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final error = _controller.lastError;
        if (error != null && error.isNotEmpty) {
          return Container(
            key: const Key('bodock_native_webview_error'),
            color: widget.backgroundColor,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '페이지를 불러올 수 없습니다.\n$error',
                  textAlign: TextAlign.center,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('bodock_native_webview_retry_button'),
                  onPressed: _handleRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('다시 시도'),
                ),
              ],
            ),
          );
        }
        if (_controller._flutterController != null) {
          return wf.WebViewWidget(controller: _controller._flutterController!);
        }
        if (_controller._cefReady && _controller._cefController != null) {
          return BodockCefWebView(_controller._cefController!);
        }
        if (_controller._windowsReady && _controller._windowsController != null) {
          return ww.Webview(_controller._windowsController!);
        }
        return Container(
          color: widget.backgroundColor,
          alignment: Alignment.center,
          child: Text(
            _controller.currentUrl ??
                (_controller.currentHtml != null
                    ? 'HTML (${_controller.currentHtml!.length} chars)'
                    : 'BodockNativeWebView (headless)'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
          ),
        );
      },
    );
  }
}
