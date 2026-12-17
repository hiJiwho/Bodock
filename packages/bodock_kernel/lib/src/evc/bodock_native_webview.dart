import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

/// Low-level, domain-agnostic controller for [BodockNativeWebView].
///
/// Contains ZERO domain logic and ZERO `BodockSDK` injection.
/// `webview.sys.BDM` builds the sandboxed `window.BodockSDK` bridge on top of
/// [evaluateJavascript] and [onJsMessage].
class BodockNativeWebViewController extends ChangeNotifier {
  wf.WebViewController? _flutterController;
  ww.WebviewController? _windowsController;
  bool _windowsReady = false;
  bool _isReady = false;
  String _engineName = 'headless';
  String? _currentUrl;
  String? _currentHtml;
  String? _baseUrl;
  String? _lastError;
  final List<String> _evaluatedScripts = [];

  /// Raw JS -> Dart message channel callback.
  void Function(String rawMessage)? onJsMessage;

  /// Optional custom evaluator hook (useful in headless / unit tests).
  Future<String?> Function(String script)? headlessJsEvaluator;

  bool get isReady => _isReady;
  String get engineName => _engineName;
  String? get currentUrl => _currentUrl;
  String? get currentHtml => _currentHtml;
  String? get lastError => _lastError;
  List<String> get evaluatedScripts => List.unmodifiable(_evaluatedScripts);

  void _attachFlutter(wf.WebViewController controller) {
    _flutterController = controller;
    _engineName = 'webview_flutter';
    _isReady = true;
    notifyListeners();
  }

  void _attachWindows(ww.WebviewController controller) {
    _windowsController = controller;
    _windowsReady = true;
    _engineName = 'webview_windows';
    _isReady = true;
    notifyListeners();
  }

  void _attachHeadless({String? error}) {
    _flutterController = null;
    _windowsController = null;
    _windowsReady = false;
    _engineName = 'headless';
    _lastError = error;
    _isReady = true;
    notifyListeners();
  }

  /// Dispatches a raw JS -> Dart message into [onJsMessage].
  void dispatchJsMessage(String rawMessage) {
    onJsMessage?.call(rawMessage);
  }

  Future<void> loadUrl(String url) async {
    _currentUrl = url;
    _currentHtml = null;
    notifyListeners();

    if (_flutterController != null) {
      await _flutterController!.loadRequest(Uri.parse(url));
      return;
    }
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.loadUrl(url);
      return;
    }
  }

  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    _currentHtml = html;
    _baseUrl = baseUrl;
    _currentUrl = baseUrl;
    notifyListeners();

    if (_flutterController != null) {
      await _flutterController!.loadHtmlString(html, baseUrl: baseUrl);
      return;
    }
    if (_windowsReady && _windowsController != null) {
      await _windowsController!.loadStringContent(html);
      return;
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
    unawaited(_initPlatformWebView());
  }

  @override
  void didUpdateWidget(covariant BodockNativeWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onJsMessage != oldWidget.onJsMessage &&
        widget.onJsMessage != null) {
      _controller.onJsMessage = widget.onJsMessage;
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
          _controller.dispatchJsMessage(msg.toString());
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
