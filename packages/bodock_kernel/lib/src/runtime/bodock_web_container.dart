import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

import '../theme/bodock_design_system.dart';
import 'bodock_module_manager.dart';

/// Real Embedded In-App WebView Container for Second-Layer modules.
/// - Android / macOS / iOS: `WebViewWidget` (`webview_flutter`)
/// - Windows: real Edge WebView2 (`webview_windows`)
/// - Linux / Web / `flutter test`: graceful in-app Bo-dock container card (never crashes,
///   and NEVER auto-launches external browsers like msedge/Safari/Firefox).
class BodockNativeWebContainer extends StatefulWidget {
  const BodockNativeWebContainer({
    required this.url,
    required this.moduleId,
    this.title,
    this.manager,
  });

  final String url;
  final String moduleId;
  final String? title;
  final BodockModuleManager? manager;

  @override
  State<BodockNativeWebContainer> createState() =>
      _BodockNativeWebContainerState();
}

class _BodockNativeWebContainerState extends State<BodockNativeWebContainer> {
  wf.WebViewController? _flutterController;
  ww.WebviewController? _windowsController;
  final List<StreamSubscription<dynamic>> _winSubs = [];

  String _currentUrl = '';
  double _progress = 0.0;
  bool _isLoading = true;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _windowsReady = false;
  bool _disposed = false;
  String? _engineError;

  bool get _isFlutterWebViewPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  bool get _isWindowsWebViewPlatform => !kIsWeb && Platform.isWindows;

  String get _effectiveInitialUrl => widget.url.trim().isNotEmpty
      ? widget.url.trim()
      : 'https://bodock.web.app';

  @override
  void initState() {
    super.initState();
    _currentUrl = _effectiveInitialUrl;
    _initEmbeddedEngine();
  }

  @override
  void didUpdateWidget(covariant BodockNativeWebContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _currentUrl = _effectiveInitialUrl;
      _loadUrl(_currentUrl);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in _winSubs) {
      sub.cancel();
    }
    _winSubs.clear();
    final winCtrl = _windowsController;
    _windowsController = null;
    if (winCtrl != null) {
      unawaited(winCtrl.dispose());
    }
    super.dispose();
  }

  String _buildBodockSdkScript() {
    final mgr = widget.manager;
    final ctxJson = jsonEncode({
      'moduleId': widget.moduleId,
      'schoolId': mgr?.schoolId ?? '',
      'schoolName': mgr?.schoolName ?? '',
      'role': mgr?.userRole ?? 'class',
      'grade': mgr?.grade ?? 1,
      'classNo': mgr?.classNo ?? 1,
    });
    return '''
(function() {
  var ctx = $ctxJson;
  if (!window.__bodockPending) {
    window.__bodockPending = {};
    window.__bodockSeq = 0;
  }
  window.__bodockResolve = function(id, ok, data, error) {
    var pending = window.__bodockPending && window.__bodockPending[id];
    if (!pending) return;
    delete window.__bodockPending[id];
    if (ok) pending.resolve(data);
    else pending.reject(new Error(error || 'BodockSDK call failed'));
  };
  function postToHost(payload) {
    var raw = JSON.stringify(payload);
    if (window.BodockBridge && typeof window.BodockBridge.postMessage === 'function') {
      window.BodockBridge.postMessage(raw);
      return true;
    }
    if (window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === 'function') {
      window.chrome.webview.postMessage(raw);
      return true;
    }
    if (window.parent && window.parent !== window && typeof window.parent.postMessage === 'function') {
      window.parent.postMessage({ __bodockBridge: true, payload: payload }, '*');
      return true;
    }
    return false;
  }
  function invoke(service, method, params) {
    return new Promise(function(resolve, reject) {
      var id = 'bdk_' + (++window.__bodockSeq) + '_' + Date.now();
      window.__bodockPending[id] = { resolve: resolve, reject: reject };
      var sent = postToHost({ id: id, service: service, method: method, params: params || {} });
      if (!sent) {
        delete window.__bodockPending[id];
        reject(new Error('BodockBridge not available'));
        return;
      }
      setTimeout(function() {
        if (window.__bodockPending && window.__bodockPending[id]) {
          delete window.__bodockPending[id];
          reject(new Error('BodockSDK timeout: ' + service + '.' + method));
        }
      }, 15000);
    });
  }
  window.BodockSDK = {
    version: '0.8.0.0',
    context: ctx,
    school: {
      getProfile: function() { return invoke('sys-school', 'getProfile', {}); }
    },
    neis: {
      getTimetable: function(opts) { return invoke('sys-neis', 'getTimetable', opts || {}); },
      getMeal: function(opts) { return invoke('sys-neis', 'getMeal', opts || {}); }
    },
    kv: {
      get: function(key) { return invoke('sys-kv', 'get', { key: String(key) }); },
      set: function(key, value) { return invoke('sys-kv', 'set', { key: String(key), value: value }); }
    },
    ui: {
      toast: function(message) { return invoke('sys-ui', 'toast', { message: String(message || '') }); },
      openModule: function(moduleId, params) { return invoke('sys-ui', 'openModule', { moduleId: String(moduleId || ''), params: params || {} }); }
    }
  };
  try {
    window.dispatchEvent(new CustomEvent('bodock:ready', { detail: window.BodockSDK }));
  } catch (_) {}
})();
''';
  }

  Future<void> _runJavaScript(String script) async {
    try {
      if (_flutterController != null) {
        await _flutterController!.runJavaScript(script);
      } else if (_windowsController != null && _windowsReady) {
        await _windowsController!.executeScript(script);
      }
    } catch (_) {
      // Ignore JS execution errors on closed or cross-origin frames.
    }
  }

  Future<void> _injectBodockSdk() async {
    await _runJavaScript(_buildBodockSdkScript());
  }

  Future<void> _handleBridgeMessage(dynamic rawMessage) async {
    Map<String, dynamic>? payload;
    try {
      if (rawMessage is String) {
        final decoded = jsonDecode(rawMessage);
        if (decoded is Map<String, dynamic>) payload = decoded;
      } else if (rawMessage is Map) {
        payload = Map<String, dynamic>.from(rawMessage);
      }
    } catch (_) {
      return;
    }
    if (payload == null) return;

    final reqId = payload['id']?.toString();
    final service = payload['service']?.toString() ?? '';
    final method = payload['method']?.toString() ?? '';
    final params = payload['params'] is Map
        ? Map<String, dynamic>.from(payload['params'] as Map)
        : <String, dynamic>{};

    Future<void> respond(bool ok, dynamic data, String? error) async {
      if (reqId == null || reqId.isEmpty) return;
      final call =
          'window.__bodockResolve && window.__bodockResolve(${jsonEncode(reqId)}, $ok, ${jsonEncode(data)}, ${jsonEncode(error)});';
      await _runJavaScript(call);
    }

    try {
      final mgr = widget.manager;
      if (service == 'sys-ui') {
        if (method == 'toast') {
          final msg = params['message']?.toString() ?? '';
          if (mounted && msg.isNotEmpty) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(msg),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          await respond(true, {'shown': true}, null);
          return;
        }
        if (method == 'openModule') {
          final targetId = params['moduleId']?.toString() ?? '';
          final targetParams = params['params'] is Map
              ? Map<String, dynamic>.from(params['params'] as Map)
              : <String, dynamic>{};
          if (mgr != null && targetId.isNotEmpty) {
            await mgr.syscalls.openModule(targetId, targetParams);
          }
          await respond(true, {'opened': targetId}, null);
          return;
        }
      }

      if (mgr == null) {
        await respond(false, null, 'Kernel manager unavailable');
        return;
      }

      if (service == 'sys-kv') {
        final key = params['key']?.toString() ?? '';
        if (method == 'get') {
          final val = await mgr.syscalls.kvGet(widget.moduleId, key);
          await respond(true, val, null);
          return;
        }
        if (method == 'set') {
          await mgr.syscalls.kvSet(widget.moduleId, key, params['value']);
          await respond(true, {'ok': true}, null);
          return;
        }
      }

      if (service == 'sys-school' || service == 'sys-neis') {
        final res = await mgr.syscalls.ipcCall(service, method, params);
        await respond(true, res, null);
        return;
      }

      await respond(false, null, 'Unsupported BodockSDK call: $service.$method');
    } catch (e) {
      await respond(false, null, e.toString());
    }
  }

  Future<void> _initEmbeddedEngine() async {
    final target = _effectiveInitialUrl;
    if (_isFlutterWebViewPlatform) {
      try {
        final ctrl = wf.WebViewController()
          ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
          ..setBackgroundColor(BodockColors.background)
          ..addJavaScriptChannel(
            'BodockBridge',
            onMessageReceived: (wf.JavaScriptMessage message) {
              unawaited(_handleBridgeMessage(message.message));
            },
          )
          ..setNavigationDelegate(
            wf.NavigationDelegate(
              onProgress: (int progress) {
                if (!mounted) return;
                setState(() {
                  _progress = (progress / 100.0).clamp(0.0, 1.0);
                  _isLoading = progress < 100;
                });
              },
              onPageStarted: (String url) {
                if (!mounted) return;
                setState(() {
                  _currentUrl = url;
                  _isLoading = true;
                  _engineError = null;
                });
              },
              onPageFinished: (String url) async {
                if (!mounted) return;
                await _injectBodockSdk();
                final back = await _flutterController?.canGoBack() ?? false;
                final fwd = await _flutterController?.canGoForward() ?? false;
                if (!mounted) return;
                setState(() {
                  _currentUrl = url;
                  _isLoading = false;
                  _progress = 1.0;
                  _canGoBack = back;
                  _canGoForward = fwd;
                });
              },
              onUrlChange: (wf.UrlChange change) {
                if (!mounted || change.url == null) return;
                setState(() => _currentUrl = change.url!);
              },
              onWebResourceError: (wf.WebResourceError error) {
                if (!mounted) return;
                if (error.isForMainFrame ?? true) {
                  setState(() {
                    _isLoading = false;
                    _engineError = error.description;
                  });
                }
              },
            ),
          );
        await ctrl.loadRequest(Uri.parse(target));
        if (!mounted) return;
        setState(() {
          _flutterController = ctrl;
          _engineError = null;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _flutterController = null;
          _isLoading = false;
          _engineError = '임베디드 WebView 초기화 대기: $e';
        });
      }
      return;
    }

    if (_isWindowsWebViewPlatform) {
      ww.WebviewController? ctrl;
      try {
        ctrl = ww.WebviewController();
        await ctrl.initialize();
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        await ctrl.setBackgroundColor(BodockColors.background);
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        await ctrl.setPopupWindowPolicy(ww.WebviewPopupWindowPolicy.sameWindow);
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        await ctrl.loadUrl(target);
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        _winSubs.add(
          ctrl.url.listen((url) {
            if (_disposed || !mounted) return;
            setState(() => _currentUrl = url);
          }),
        );
        _winSubs.add(
          ctrl.webMessage.listen((message) {
            if (_disposed || !mounted) return;
            unawaited(_handleBridgeMessage(message));
          }),
        );
        _winSubs.add(
          ctrl.loadingState.listen((state) {
            if (_disposed || !mounted) return;
            if (state == ww.LoadingState.navigationCompleted) {
              unawaited(_injectBodockSdk());
            }
            setState(() {
              _isLoading = state == ww.LoadingState.loading;
              _progress = _isLoading ? 0.55 : 1.0;
            });
          }),
        );
        _winSubs.add(
          ctrl.historyChanged.listen((history) {
            if (_disposed || !mounted) return;
            setState(() {
              _canGoBack = history.canGoBack;
              _canGoForward = history.canGoForward;
            });
          }),
        );
        setState(() {
          _windowsController = ctrl;
          _windowsReady = true;
          _isLoading = false;
          _engineError = null;
        });
      } catch (e) {
        if (_disposed && ctrl != null) {
          unawaited(ctrl.dispose());
          return;
        }
        if (_disposed || !mounted) return;
        setState(() {
          _windowsReady = false;
          _isLoading = false;
          _engineError = 'Windows WebView2 초기화 오류: $e';
        });
      }
      return;
    }

    // Linux / Web / Test graceful in-app container
    if (mounted) {
      setState(() {
        _isLoading = false;
        _progress = 1.0;
      });
    }
  }

  Future<void> _loadUrl(String url) async {
    setState(() {
      _isLoading = true;
      _engineError = null;
    });
    try {
      if (_flutterController != null) {
        await _flutterController!.loadRequest(Uri.parse(url));
      } else if (_windowsController != null && _windowsReady) {
        await _windowsController!.loadUrl(url);
      } else {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _engineError = '페이지 로드 오류: $e';
      });
    }
  }

  Future<void> _goBack() async {
    if (_flutterController != null) {
      if (await _flutterController!.canGoBack()) {
        await _flutterController!.goBack();
        return;
      }
    } else if (_windowsController != null && _windowsReady && _canGoBack) {
      await _windowsController!.goBack();
      return;
    }
    if (mounted) {
      await Navigator.of(context).maybePop();
    }
  }

  Future<void> _goForward() async {
    if (_flutterController != null) {
      if (await _flutterController!.canGoForward()) {
        await _flutterController!.goForward();
      }
    } else if (_windowsController != null && _windowsReady && _canGoForward) {
      await _windowsController!.goForward();
    }
  }

  Future<void> _reload() async {
    setState(() {
      _isLoading = true;
      _engineError = null;
    });
    if (_flutterController != null) {
      await _flutterController!.reload();
    } else if (_windowsController != null && _windowsReady) {
      await _windowsController!.reload();
    } else {
      await _initEmbeddedEngine();
    }
  }

  Future<void> _copyUrl() async {
    await Clipboard.setData(ClipboardData(text: _currentUrl));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text(
          'URL이 클립보드에 복사되었습니다.',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
        ),
        backgroundColor: BodockColors.cyan,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  String get _engineBadgeLabel {
    if (_flutterController != null) {
      return Platform.isMacOS
          ? 'macOS WKWebView'
          : Platform.isIOS
              ? 'iOS WKWebView'
              : 'Android WebView';
    }
    if (_windowsReady && _windowsController != null) {
      return 'Windows Edge WebView2';
    }
    if (kIsWeb) return 'In-App Web Container';
    return 'In-App Container (${Platform.operatingSystem})';
  }

  @override
  Widget build(BuildContext context) {
    final displayTitle = (widget.title != null && widget.title!.trim().isNotEmpty)
        ? widget.title!.trim()
        : bodockDisplayName(widget.moduleId, fallback: 'WebDock');

    return Container(
      color: BodockColors.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolbar(displayTitle),
          if (_isLoading)
            LinearProgressIndicator(
              value: _progress > 0 && _progress < 1 ? _progress : null,
              minHeight: 2.5,
              backgroundColor: BodockColors.surface,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(BodockColors.cyan),
            ),
          Expanded(
            child: _buildWebBody(displayTitle),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(String displayTitle) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        color: BodockColors.surface,
        border: Border(
          bottom: BorderSide(color: BodockColors.border),
        ),
      ),
      child: Row(
        children: [
          Tooltip(
            message: '뒤로가기',
            child: InkWell(
              onTap: _goBack,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: BodockColors.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BodockColors.border),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 15,
                      color: BodockColors.textPrimary,
                    ),
                    SizedBox(width: 4),
                    Text(
                      '뒤로가기',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: '앞으로',
            onPressed: _canGoForward ? _goForward : null,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.arrow_forward_ios_rounded,
              size: 15,
              color: _canGoForward
                  ? BodockColors.textPrimary
                  : BodockColors.textSecondary.withValues(alpha: 0.4),
            ),
          ),
          IconButton(
            tooltip: '새로고침',
            onPressed: _reload,
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Icons.refresh_rounded,
              size: 18,
              color: BodockColors.cyan,
            ),
          ),
          const SizedBox(width: 6),
          BodockPluginLogo(moduleId: widget.moduleId, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: BodockColors.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BodockColors.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    size: 14,
                    color: BodockColors.cyan,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$displayTitle · $_currentUrl',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: _copyUrl,
                    child: const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Icon(
                        Icons.copy_rounded,
                        size: 14,
                        color: BodockColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: '닫기',
            child: IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: BodockColors.elevated,
                foregroundColor: BodockColors.textPrimary,
              ),
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebBody(String displayTitle) {
    if (_flutterController != null) {
      return wf.WebViewWidget(controller: _flutterController!);
    }
    if (_windowsReady && _windowsController != null) {
      return ww.Webview(_windowsController!);
    }

    // Graceful in-app container card for Linux / Web / headless widget tests
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: BodockColors.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: BodockColors.primary.withValues(alpha: 0.45),
              ),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                BodockPluginLogo(moduleId: widget.moduleId, size: 58),
                const SizedBox(height: 14),
                Text(
                  displayTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: BodockColors.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: BodockColors.cyan.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    _engineBadgeLabel,
                    style: const TextStyle(
                      color: BodockColors.cyan,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _engineError ??
                      'Bo-dock 인앱 웹 컨테이너가 활성 상태입니다. (Android · macOS · iOS · Windows에서 네이티브 임베디드 WebView로 렌더링됩니다)',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: BodockColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: BodockColors.border),
                  ),
                  child: SelectableText(
                    _currentUrl,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: BodockColors.cyan,
                      fontSize: 12.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _reload,
                      style: FilledButton.styleFrom(
                        backgroundColor: BodockColors.primary,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text(
                        '새로고침',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyUrl,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: BodockColors.textPrimary,
                        side: const BorderSide(color: BodockColors.border),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('URL 복사'),
                    ),
                  ],
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}
