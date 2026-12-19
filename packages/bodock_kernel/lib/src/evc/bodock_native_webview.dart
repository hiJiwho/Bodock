import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import 'bodock_local_html_host.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

export 'bodock_local_html_host.dart';

/// Low-level transport abstraction used by [BodockNativeWebViewController]
/// so large-HTML routing and fallback order can be unit-tested without a
/// platform WebView plugin.
abstract class BodockNativeWebViewTransport {
  Future<void> loadUrl(String url);
  Future<void> loadHtmlString(String html, {String? baseUrl});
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
  BodockHostedHtmlHandle? _hostedHtmlHandle;
  bool _windowsReady = false;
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
  String? get lastError => _lastError;
  String? get hostedHtmlUrl => _hostedHtmlHandle?.url;
  bool get isLoopbackHostedHtml => _hostedHtmlHandle?.isLoopbackHttp ?? false;
  List<String> get evaluatedScripts => List.unmodifiable(_evaluatedScripts);

  bool get _hasTransport =>
      _customTransport != null ||
      _flutterController != null ||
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
    _windowsController = controller;
    _windowsReady = true;
    _engineName = 'webview_windows';
    _isReady = true;
    _safeNotifyListeners();
  }

  void _attachHeadless({String? error}) {
    _flutterController = null;
    _windowsController = null;
    _windowsReady = false;
    _engineName = 'headless';
    _lastError = error;
    _isReady = true;
    _safeNotifyListeners();
  }

  /// Dispatches a raw JS -> Dart message into [onJsMessage].
  void dispatchJsMessage(String rawMessage) {
    onJsMessage?.call(rawMessage);
  }

  Future<void> _transportLoadUrl(String url) async {
    if (_customTransport != null) {
      await _customTransport.loadUrl(url);
      return;
    }
    if (_flutterController != null) {
      if (url.startsWith('file://')) {
        await _flutterController!.loadFile(Uri.parse(url).toFilePath());
      } else {
        await _flutterController!.loadRequest(Uri.parse(url));
      }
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
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.loadStringContent(html);
      return;
    }
  }

  Future<void> loadUrl(String url) async {
    await releaseHostedHtml();
    _currentUrl = url;
    _currentHtml = null;
    if (_hasTransport) {
      _lastError = null;
    }
    _safeNotifyListeners();

    if (!_hasTransport) return;
    try {
      await _transportLoadUrl(url);
    } catch (e) {
      _lastError = e.toString();
      onError?.call(_lastError!);
      _safeNotifyListeners();
    }
  }

  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    await releaseHostedHtml();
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
        if (_disposed) {
          await handle.dispose();
          return;
        }
        _hostedHtmlHandle = handle;
        _currentUrl = handle.url;
        await _transportLoadUrl(handle.url);
        _safeNotifyListeners();
        return;
      } catch (e) {
        loopbackError = e;
        await releaseHostedHtml();
      }

      Object? fileError;
      try {
        final handle = await _localHtmlHost.hostViaTempFile(html);
        if (_disposed) {
          await handle.dispose();
          return;
        }
        _hostedHtmlHandle = handle;
        _currentUrl = handle.url;
        await _transportLoadUrl(handle.url);
        _safeNotifyListeners();
        return;
      } catch (e) {
        fileError = e;
        await releaseHostedHtml();
      }

      try {
        await _transportLoadHtmlString(html, baseUrl: baseUrl);
        _safeNotifyListeners();
        return;
      } catch (e) {
        _lastError =
            'HTML 로드 실패 (loopback: $loopbackError, file: $fileError, inline: $e)';
        onError?.call(_lastError!);
        _safeNotifyListeners();
        return;
      }
    }

    try {
      await _transportLoadHtmlString(html, baseUrl: baseUrl);
    } catch (e) {
      _lastError = e.toString();
      onError?.call(_lastError!);
      _safeNotifyListeners();
    }
  }

  Future<void> reload() async {
    if (_flutterController != null) {
      await _flutterController!.reload();
      return;
    }
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.reload();
      return;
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
    return false;
  }

  Future<void> goBack() async {
    if (_flutterController != null) {
      if (await _flutterController!.canGoBack()) {
        await _flutterController!.goBack();
      }
      return;
    }
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.goBack();
    }
  }

  /// Adjusts the native WebView zoom factor when supported (Windows WebView2).
  Future<void> setZoomFactor(double zoomFactor) async {
    if (_windowsReady && _windowsController != null) {
      try {
        await _windowsController!.setZoomFactor(zoomFactor);
      } catch (_) {}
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

  @override
  void dispose() {
    _disposed = true;
    unawaited(releaseHostedHtml());
    if (_windowsController != null) {
      unawaited(_windowsController!.dispose());
      _windowsController = null;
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
    this.onJsMessage,
    this.onPageStarted,
    this.onPageFinished,
    this.onError,
    this.backgroundColor = Colors.transparent,
  });

  final String? initialUrl;
  final String? initialHtml;
  final String? baseUrl;
  final BodockNativeWebViewController? controller;
  final String jsChannelName;
  final void Function(String rawMessage)? onJsMessage;
  final void Function(String url)? onPageStarted;
  final void Function(String url)? onPageFinished;
  final void Function(String error)? onError;
  final Color backgroundColor;

  @override
  State<BodockNativeWebView> createState() => _BodockNativeWebViewState();
}

class _BodockNativeWebViewState extends State<BodockNativeWebView> {
  late final BodockNativeWebViewController _controller;
  late final bool _ownsController;
  StreamSubscription<dynamic>? _windowsMsgSub;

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
    unawaited(_initPlatformWebView());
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
      unawaited(_controller.loadUrl(appendBodockEmbedParam(widget.initialUrl!)));
    } else if (widget.initialHtml != oldWidget.initialHtml &&
        widget.initialHtml != null) {
      unawaited(
        _controller.loadHtmlString(widget.initialHtml!, baseUrl: widget.baseUrl),
      );
    }
  }

  @override
  void dispose() {
    unawaited(_windowsMsgSub?.cancel());
    if (_ownsController) {
      _controller.dispose();
    } else {
      unawaited(_controller.releaseHostedHtml());
    }
    super.dispose();
  }

  Future<void> _initPlatformWebView() async {
    if (kIsWeb) {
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
              onPageStarted: (url) => widget.onPageStarted?.call(url),
              onPageFinished: (url) => widget.onPageFinished?.call(url),
              onWebResourceError: (err) =>
                  widget.onError?.call(err.description),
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
      try {
        final wc = ww.WebviewController();
        await wc.initialize();
        await wc.setBackgroundColor(widget.backgroundColor);
        _windowsMsgSub = wc.webMessage.listen((msg) {
          final raw = msg is Map || msg is List
              ? jsonEncode(msg)
              : msg.toString();
          _controller.dispatchJsMessage(raw);
        });
        _controller._attachWindows(wc);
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

    await _mountHeadless();
  }

  Future<void> _mountHeadless({String? error}) async {
    _controller._attachHeadless(error: error);
    if (widget.initialHtml != null) {
      await _controller.loadHtmlString(
        widget.initialHtml!,
        baseUrl: widget.baseUrl,
      );
      widget.onPageFinished?.call(widget.baseUrl ?? 'about:blank');
    } else if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
      await _controller.loadUrl(appendBodockEmbedParam(widget.initialUrl!));
      widget.onPageFinished?.call(widget.initialUrl!);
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
            padding: const EdgeInsets.all(16),
            child: Text(
              '페이지를 불러올 수 없습니다.\n$error',
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
            ),
          );
        }
        if (_controller._flutterController != null) {
          return wf.WebViewWidget(controller: _controller._flutterController!);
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
