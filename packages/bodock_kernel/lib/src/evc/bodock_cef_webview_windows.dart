import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bodock_native_webview.dart';

/// Loading state transitions emitted by the embedded Windows CEF browser.
enum BodockCefLoadingState {
  none,
  loading,
  navigationCompleted,
}

/// Typed loading state event including current URL and navigation history state.
class BodockCefLoadingEvent {
  const BodockCefLoadingEvent({
    required this.state,
    this.url = '',
    this.canGoBack = false,
  });

  final BodockCefLoadingState state;
  final String url;
  final bool canGoBack;
}

/// Typed error event emitted on CEF load failures or renderer subprocess crashes.
class BodockCefLoadError {
  const BodockCefLoadError({
    required this.message,
    this.code = 0,
    this.url = '',
    this.isRenderProcessTerminated = false,
  });

  final int code;
  final String message;
  final String url;
  final bool isRenderProcessTerminated;

  @override
  String toString() =>
      'BodockCefLoadError(code: $code, terminated: $isRenderProcessTerminated, url: $url, message: $message)';
}

/// Emitted when native CEF `OnBeforeBrowse` blocks a disallowed navigation target.
class BodockCefNavigationBlockedEvent {
  const BodockCefNavigationBlockedEvent({
    required this.url,
    this.isMainFrame = true,
  });

  final String url;
  final bool isMainFrame;
}

/// Bitmask flags matching CEF `cef_event_flags_t` for mouse and key forwarding.
class BodockCefEventFlags {
  const BodockCefEventFlags._();

  static const int none = 0;
  static const int capsLockOn = 1 << 0;
  static const int shiftDown = 1 << 1;
  static const int controlDown = 1 << 2;
  static const int altDown = 1 << 3;
  static const int leftMouseButton = 1 << 4;
  static const int middleMouseButton = 1 << 5;
  static const int rightMouseButton = 1 << 6;
}

/// Embedded CEF (Chromium Embedded Framework) Windows x64 WebView controller.
///
/// Communicates over `MethodChannel('com.bodock/cef_webview')` with the native
/// C++ off-screen CEF browser (`windows_cef/bodock_cef_webview_plugin.cpp`) and
/// renders via Flutter's external `Texture` widget without any dependency on
/// `webview_windows_plugin.dll` or `WebView2Loader.dll` / Edge WebView2 Runtime.
class BodockCefWindowsController implements BodockNativeWebViewTransport {
  BodockCefWindowsController({
    MethodChannel? channel,
    this.onJsMessage,
    this.enforceJsBridgeNonce = false,
  }) : _channel = channel ?? _sharedChannel;

  static const MethodChannel _sharedChannel =
      MethodChannel('com.bodock/cef_webview');
  static final Map<MethodChannel, Map<int, BodockCefWindowsController>>
      _controllersByChannel =
      <MethodChannel, Map<int, BodockCefWindowsController>>{};

  static void _ensureDispatcherInstalledFor(MethodChannel channel) {
    if (_controllersByChannel.containsKey(channel)) return;
    _controllersByChannel[channel] = <int, BodockCefWindowsController>{};
    channel.setMethodCallHandler(
      (call) => _handleNativeCallback(channel, call),
    );
  }

  @visibleForTesting
  static void resetDispatcherForTest() {
    for (final channel in _controllersByChannel.keys.toList()) {
      channel.setMethodCallHandler(null);
    }
    _controllersByChannel.clear();
  }

  static Future<Object?> _handleNativeCallback(
    MethodChannel channel,
    MethodCall call,
  ) async {
    final rawArgs = call.arguments;
    if (rawArgs is! Map) return null;
    final rawViewId = rawArgs['viewId'];
    final int? viewId = rawViewId is int
        ? rawViewId
        : (rawViewId is num ? rawViewId.toInt() : null);
    if (viewId == null) return null;
    final controller = _controllersByChannel[channel]?[viewId];
    if (controller == null) return null;

    switch (call.method) {
      case 'webMessage':
        final msg = rawArgs['message']?.toString() ?? '';
        controller._handleIncomingJsMessage(msg);
        break;
      case 'loadingState':
        final stateStr = rawArgs['state']?.toString() ?? '';
        final url = rawArgs['url']?.toString() ?? '';
        final canGoBack = rawArgs['canGoBack'];
        if (canGoBack is bool) {
          controller._canGoBack = canGoBack;
        }
        controller._currentUrl = url;
        if (stateStr == 'loading') {
          controller._emitLoadingEvent(
            BodockCefLoadingEvent(
              state: BodockCefLoadingState.loading,
              url: url,
              canGoBack: controller._canGoBack,
            ),
          );
        } else if (stateStr == 'navigationCompleted') {
          controller._emitLoadingEvent(
            BodockCefLoadingEvent(
              state: BodockCefLoadingState.navigationCompleted,
              url: url,
              canGoBack: controller._canGoBack,
            ),
          );
        }
        break;
      case 'loadError':
        final errMsg = rawArgs['error']?.toString() ?? 'CEF load error';
        final code = (rawArgs['code'] as num?)?.toInt() ?? 0;
        final url = rawArgs['url']?.toString() ?? '';
        final terminated = rawArgs['isRenderProcessTerminated'] == true;
        controller._emitLoadError(
          BodockCefLoadError(
            code: code,
            message: errMsg,
            url: url,
            isRenderProcessTerminated: terminated,
          ),
        );
        break;
      case 'navigationBlocked':
        final url = rawArgs['url']?.toString() ?? '';
        final isMain = rawArgs['isMainFrame'] != false;
        controller._emitNavigationBlocked(
          BodockCefNavigationBlockedEvent(url: url, isMainFrame: isMain),
        );
        break;
    }
    return null;
  }

  final MethodChannel _channel;
  void Function(String message)? onJsMessage;
  final bool enforceJsBridgeNonce;
  String? _jsBridgeNonce;
  final Set<String> _registeredDocumentScripts = <String>{};

  final StreamController<dynamic> _webMessageController =
      StreamController<dynamic>.broadcast();
  final StreamController<BodockCefLoadingState> _loadingStateController =
      StreamController<BodockCefLoadingState>.broadcast();
  final StreamController<BodockCefLoadingEvent> _loadingEventController =
      StreamController<BodockCefLoadingEvent>.broadcast();
  final StreamController<String> _navigationErrorController =
      StreamController<String>.broadcast();
  final StreamController<BodockCefLoadError> _loadErrorController =
      StreamController<BodockCefLoadError>.broadcast();
  final StreamController<BodockCefNavigationBlockedEvent>
      _navigationBlockedController =
      StreamController<BodockCefNavigationBlockedEvent>.broadcast();

  int? _viewId;
  int? _textureId;
  bool _initialized = false;
  bool _disposed = false;
  bool _canGoBack = false;
  String _currentUrl = '';
  BodockCefLoadError? _lastError;

  int? get viewId => _viewId;
  int? get textureId => _textureId;
  bool get isInitialized => _initialized;
  bool get isDisposed => _disposed;
  bool get canGoBackSync => _canGoBack;
  String get currentUrl => _currentUrl;
  BodockCefLoadError? get lastError => _lastError;
  String? get jsBridgeNonce => _jsBridgeNonce;
  Set<String> get registeredDocumentScripts =>
      Set<String>.unmodifiable(_registeredDocumentScripts);

  Stream<dynamic> get webMessage => _webMessageController.stream;
  Stream<BodockCefLoadingState> get loadingState =>
      _loadingStateController.stream;
  Stream<BodockCefLoadingEvent> get loadingEvents =>
      _loadingEventController.stream;
  Stream<String> get navigationError => _navigationErrorController.stream;
  Stream<BodockCefLoadError> get errorStream => _loadErrorController.stream;
  Stream<BodockCefNavigationBlockedEvent> get navigationBlocked =>
      _navigationBlockedController.stream;

  void setJsBridgeNonce(String? nonce) {
    _jsBridgeNonce = nonce;
  }

  void _handleIncomingJsMessage(String rawMessage) {
    if (enforceJsBridgeNonce) {
      final verified = verifyJsMessageNonce(
        rawMessage,
        _jsBridgeNonce ?? '',
      );
      if (!verified.isValid || verified.payload == null) {
        return;
      }
      _emitWebMessage(verified.payload!);
      onJsMessage?.call(verified.payload!);
      return;
    }
    _emitWebMessage(rawMessage);
    onJsMessage?.call(rawMessage);
  }

  void _emitWebMessage(dynamic message) {
    if (!_webMessageController.isClosed) {
      _webMessageController.add(message);
    }
  }

  void _emitLoadingState(BodockCefLoadingState state) {
    if (!_loadingStateController.isClosed) {
      _loadingStateController.add(state);
    }
  }

  void _emitLoadingEvent(BodockCefLoadingEvent event) {
    _emitLoadingState(event.state);
    if (!_loadingEventController.isClosed) {
      _loadingEventController.add(event);
    }
  }

  void _emitLoadError(BodockCefLoadError error) {
    _lastError = error;
    if (!_loadErrorController.isClosed) {
      _loadErrorController.add(error);
    }
    if (!_navigationErrorController.isClosed) {
      _navigationErrorController.add(error.message);
    }
  }

  void _emitNavigationBlocked(BodockCefNavigationBlockedEvent event) {
    if (!_navigationBlockedController.isClosed) {
      _navigationBlockedController.add(event);
    }
  }

  @visibleForTesting
  void debugEmitWebMessage(dynamic message) => _emitWebMessage(message);

  @visibleForTesting
  void debugEmitLoadingState(BodockCefLoadingState state) =>
      _emitLoadingState(state);

  /// Initializes the embedded CEF off-screen browser instance and acquires its
  /// external Flutter texture ID.
  Future<void> initialize({
    String jsChannelName = 'BodockNativeChannel',
    int initialWidth = 800,
    int initialHeight = 600,
    double scaleFactor = 1.0,
    List<String> initialDocumentScripts = const <String>[],
  }) async {
    if (_initialized && _viewId != null) return;
    _ensureDispatcherInstalledFor(_channel);
    Map<String, dynamic>? res;
    try {
      res = await _channel.invokeMapMethod<String, dynamic>(
        'create',
        <String, Object?>{
          'jsChannelName': jsChannelName,
          'width': initialWidth,
          'height': initialHeight,
          'scaleFactor': scaleFactor,
        },
      );
    } on PlatformException catch (e) {
      final err = BodockCefLoadError(
        code: -1,
        message: e.message ?? e.code,
      );
      _emitLoadError(err);
      rethrow;
    }
    final createdViewId = (res?['viewId'] as num?)?.toInt();
    final createdTextureId = (res?['textureId'] as num?)?.toInt();
    if (createdViewId == null || createdTextureId == null) {
      const err = BodockCefLoadError(
        code: -2,
        message: 'CEF WebView failed to return viewId/textureId.',
      );
      _emitLoadError(err);
      throw StateError(err.message);
    }
    _viewId = createdViewId;
    _textureId = createdTextureId;
    _initialized = true;
    _controllersByChannel[_channel]![createdViewId] = this;

    if (enforceJsBridgeNonce) {
      final bootstrap = buildBodockJsBridgeNonceBootstrapScript(
        channelName: jsChannelName,
      );
      await addScriptToExecuteOnDocumentCreated(bootstrap);
    }
    for (final script in initialDocumentScripts) {
      if (script.trim().isEmpty) continue;
      await addScriptToExecuteOnDocumentCreated(script);
    }
  }

  Future<void> setNavigationPolicy({
    required bool enforce,
    Set<String> allowedOrigins = const <String>{},
    String? loopbackOrigin,
    String? allowedHostedFileUri,
  }) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('setNavigationPolicy', <String, Object?>{
      'viewId': id,
      'enforce': enforce,
      'allowedOrigins': allowedOrigins.toList(growable: false),
      'loopbackOrigin': loopbackOrigin ?? '',
      'allowedHostedFileUri': allowedHostedFileUri ?? '',
    });
  }

  @override
  Future<void> loadUrl(String url) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('loadUrl', <String, Object?>{
      'viewId': id,
      'url': url,
    });
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('loadHtmlString', <String, Object?>{
      'viewId': id,
      'html': html,
      'baseUrl': baseUrl ?? '',
    });
  }

  Future<void> loadStringContent(String html, {String? baseUrl}) =>
      loadHtmlString(html, baseUrl: baseUrl);

  Future<void> addScriptToExecuteOnDocumentCreated(String script) async {
    final id = _viewId;
    if (id == null || script.trim().isEmpty) return;
    if (_registeredDocumentScripts.contains(script)) return;
    await _channel.invokeMethod<bool>(
      'addScriptToExecuteOnDocumentCreated',
      <String, Object?>{
        'viewId': id,
        'script': script,
      },
    );
    _registeredDocumentScripts.add(script);
  }

  /// Registers an idempotent `window.BodockSDK` prelude script for document
  /// creation and optionally evaluates it immediately if a page is loaded.
  Future<void> injectBodockSdkPrelude(
    String preludeScript, {
    bool evaluateNow = false,
  }) async {
    if (preludeScript.trim().isEmpty) return;
    await addScriptToExecuteOnDocumentCreated(preludeScript);
    if (evaluateNow && _initialized && _viewId != null) {
      await evaluateJavascript(preludeScript);
    }
  }

  /// Android/generic `BodockNativeWebViewController.evaluateJavascript` parity.
  Future<String?> evaluateJavascript(String script) async {
    final result = await executeScript(script);
    if (result == null) return null;
    return result.toString();
  }

  Future<dynamic> executeScript(String script) async {
    final id = _viewId;
    if (id == null) return null;
    return _channel.invokeMethod<dynamic>('executeScript', <String, Object?>{
      'viewId': id,
      'script': script,
    });
  }

  Future<void> setBackgroundColor(Color color) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('setBackgroundColor', <String, Object?>{
      'viewId': id,
      'color': color.toARGB32(),
    });
  }

  Future<void> setSize({
    required int width,
    required int height,
    required double scaleFactor,
  }) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('setSize', <String, Object?>{
      'viewId': id,
      'width': width,
      'height': height,
      'scaleFactor': scaleFactor,
    });
  }

  Future<void> setZoomFactor(double zoomFactor) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('setZoomFactor', <String, Object?>{
      'viewId': id,
      'zoomFactor': zoomFactor,
    });
  }

  Future<void> reload() async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('reload', <String, Object?>{
      'viewId': id,
    });
  }

  Future<bool> canGoBack() async {
    final id = _viewId;
    if (id == null) return false;
    final res = await _channel.invokeMethod<bool>('canGoBack', <String, Object?>{
      'viewId': id,
    });
    _canGoBack = res ?? false;
    return _canGoBack;
  }

  Future<void> goBack() async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('goBack', <String, Object?>{
      'viewId': id,
    });
  }

  Future<void> stop() async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('stop', <String, Object?>{
      'viewId': id,
    });
  }

  Future<void> suspend() async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('suspend', <String, Object?>{
      'viewId': id,
    });
  }

  Future<void> resume() async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('resume', <String, Object?>{
      'viewId': id,
    });
  }

  Future<void> setFocus(bool focused) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('setFocus', <String, Object?>{
      'viewId': id,
      'focused': focused,
    });
  }

  Future<void> sendPointerMove({
    required int x,
    required int y,
    required int modifiers,
    bool leave = false,
  }) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<void>('pointerMove', <String, Object?>{
      'viewId': id,
      'x': x,
      'y': y,
      'modifiers': modifiers,
      'leave': leave,
    });
  }

  Future<void> sendPointerButton({
    required int x,
    required int y,
    required int modifiers,
    required int button,
    required bool up,
    int clickCount = 1,
  }) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<void>('pointerButton', <String, Object?>{
      'viewId': id,
      'x': x,
      'y': y,
      'modifiers': modifiers,
      'button': button,
      'up': up,
      'clickCount': clickCount,
    });
  }

  Future<void> sendPointerScroll({
    required int x,
    required int y,
    required int modifiers,
    required int deltaX,
    required int deltaY,
  }) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<void>('pointerScroll', <String, Object?>{
      'viewId': id,
      'x': x,
      'y': y,
      'modifiers': modifiers,
      'deltaX': deltaX,
      'deltaY': deltaY,
    });
  }

  Future<void> sendKeyEvent({
    required int type,
    required int windowsKeyCode,
    int nativeKeyCode = 0,
    int modifiers = 0,
    int character = 0,
  }) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<void>('keyEvent', <String, Object?>{
      'viewId': id,
      'type': type,
      'windowsKeyCode': windowsKeyCode,
      'nativeKeyCode': nativeKeyCode,
      'modifiers': modifiers,
      'character': character,
    });
  }

  /// Disposes the native CEF browser + external texture and closes Dart streams.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final id = _viewId;
    _viewId = null;
    _textureId = null;
    _initialized = false;
    _registeredDocumentScripts.clear();
    if (id != null) {
      final map = _controllersByChannel[_channel];
      if (map != null && identical(map[id], this)) {
        map.remove(id);
      }
      try {
        await _channel.invokeMethod<bool>('dispose', <String, Object?>{
          'viewId': id,
        });
      } catch (e) {
        debugPrint('[BodockCefWindowsController] dispose invoke error: $e');
      }
    }
    closeStreams();
  }

  void closeStreams() {
    final id = _viewId;
    if (id != null) {
      final map = _controllersByChannel[_channel];
      if (map != null && identical(map[id], this)) {
        map.remove(id);
      }
    }
    if (!_webMessageController.isClosed) {
      unawaited(_webMessageController.close());
    }
    if (!_loadingStateController.isClosed) {
      unawaited(_loadingStateController.close());
    }
    if (!_loadingEventController.isClosed) {
      unawaited(_loadingEventController.close());
    }
    if (!_navigationErrorController.isClosed) {
      unawaited(_navigationErrorController.close());
    }
    if (!_loadErrorController.isClosed) {
      unawaited(_loadErrorController.close());
    }
    if (!_navigationBlockedController.isClosed) {
      unawaited(_navigationBlockedController.close());
    }
  }
}

/// Interactive Flutter `Texture` viewport bound to a [BodockCefWindowsController],
/// syncing layout dimensions & DPI scale and forwarding pointer, scroll, focus,
/// and keyboard events to the off-screen CEF browser.
class BodockCefWebView extends StatefulWidget {
  const BodockCefWebView(
    this.controller, {
    super.key,
  });

  final BodockCefWindowsController controller;

  @override
  State<BodockCefWebView> createState() => _BodockCefWebViewState();
}

class _BodockCefWebViewState extends State<BodockCefWebView> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'BodockCefWebView');
  int _lastWidth = 0;
  int _lastHeight = 0;
  double _lastScale = 0.0;
  int _activeButtonsMask = 0;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  int _keyboardModifiers() {
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    var flags = 0;
    if (pressed.contains(LogicalKeyboardKey.shiftLeft) ||
        pressed.contains(LogicalKeyboardKey.shiftRight)) {
      flags |= BodockCefEventFlags.shiftDown;
    }
    if (pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight)) {
      flags |= BodockCefEventFlags.controlDown;
    }
    if (pressed.contains(LogicalKeyboardKey.altLeft) ||
        pressed.contains(LogicalKeyboardKey.altRight)) {
      flags |= BodockCefEventFlags.altDown;
    }
    return flags;
  }

  int _pointerModifiers(int flutterButtons) {
    var flags = _keyboardModifiers();
    if ((flutterButtons & kPrimaryMouseButton) != 0) {
      flags |= BodockCefEventFlags.leftMouseButton;
    }
    if ((flutterButtons & kSecondaryMouseButton) != 0) {
      flags |= BodockCefEventFlags.rightMouseButton;
    }
    if ((flutterButtons & kMiddleMouseButton) != 0) {
      flags |= BodockCefEventFlags.middleMouseButton;
    }
    return flags;
  }

  int _logicalKeyToWindowsVk(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.backspace) return 0x08;
    if (key == LogicalKeyboardKey.tab) return 0x09;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      return 0x0D;
    }
    if (key == LogicalKeyboardKey.escape) return 0x1B;
    if (key == LogicalKeyboardKey.space) return 0x20;
    if (key == LogicalKeyboardKey.pageUp) return 0x21;
    if (key == LogicalKeyboardKey.pageDown) return 0x22;
    if (key == LogicalKeyboardKey.end) return 0x23;
    if (key == LogicalKeyboardKey.home) return 0x24;
    if (key == LogicalKeyboardKey.arrowLeft) return 0x25;
    if (key == LogicalKeyboardKey.arrowUp) return 0x26;
    if (key == LogicalKeyboardKey.arrowRight) return 0x27;
    if (key == LogicalKeyboardKey.arrowDown) return 0x28;
    if (key == LogicalKeyboardKey.delete) return 0x2E;
    final id = key.keyId;
    if (id >= 0x61 && id <= 0x7A) {
      return id - 0x20; // 'a'-'z' -> VK_A..VK_Z
    }
    if ((id >= 0x30 && id <= 0x39) || (id >= 0x41 && id <= 0x5A)) {
      return id;
    }
    return id & 0xFF;
  }

  void _syncSizeIfNeeded(BoxConstraints constraints, double scale) {
    final w = constraints.maxWidth.isFinite
        ? constraints.maxWidth.round().clamp(1, 8192)
        : 800;
    final h = constraints.maxHeight.isFinite
        ? constraints.maxHeight.round().clamp(1, 8192)
        : 600;
    if (w == _lastWidth &&
        h == _lastHeight &&
        (scale - _lastScale).abs() < 1e-3) {
      return;
    }
    _lastWidth = w;
    _lastHeight = h;
    _lastScale = scale;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        widget.controller
            .setSize(width: w, height: h, scaleFactor: scale)
            .catchError((Object e) {
          debugPrint('[BodockCefWebView] setSize error: $e');
        }),
      );
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    final vk = _logicalKeyToWindowsVk(event.logicalKey);
    final mods = _keyboardModifiers();
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      unawaited(
        widget.controller
            .sendKeyEvent(type: 0, windowsKeyCode: vk, modifiers: mods)
            .catchError((Object e) {
          debugPrint('[BodockCefWebView] keyDown error: $e');
        }),
      );
      final ch = event.character;
      if (ch != null && ch.isNotEmpty) {
        final codeUnit = ch.codeUnitAt(0);
        if (codeUnit >= 0x20 && codeUnit != 0x7F) {
          unawaited(
            widget.controller
                .sendKeyEvent(
                  type: 2,
                  windowsKeyCode: codeUnit,
                  modifiers: mods,
                  character: codeUnit,
                )
                .catchError((Object e) {
              debugPrint('[BodockCefWebView] keyChar error: $e');
            }),
          );
        }
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      unawaited(
        widget.controller
            .sendKeyEvent(type: 1, windowsKeyCode: vk, modifiers: mods)
            .catchError((Object e) {
          debugPrint('[BodockCefWebView] keyUp error: $e');
        }),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final texId = widget.controller.textureId;
    if (texId == null || texId < 0) {
      return const SizedBox.expand();
    }
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        _syncSizeIfNeeded(constraints, dpr);
        return Focus(
          focusNode: _focusNode,
          onFocusChange: (focused) {
            unawaited(
              widget.controller.setFocus(focused).catchError((Object e) {
                debugPrint('[BodockCefWebView] setFocus error: $e');
              }),
            );
          },
          onKeyEvent: _handleKeyEvent,
          child: MouseRegion(
            onHover: (ev) {
              unawaited(
                widget.controller
                    .sendPointerMove(
                      x: ev.localPosition.dx.round(),
                      y: ev.localPosition.dy.round(),
                      modifiers: _pointerModifiers(_activeButtonsMask),
                    )
                    .catchError((Object e) {
                  debugPrint('[BodockCefWebView] hover error: $e');
                }),
              );
            },
            onExit: (ev) {
              unawaited(
                widget.controller
                    .sendPointerMove(
                      x: ev.localPosition.dx.round(),
                      y: ev.localPosition.dy.round(),
                      modifiers: _pointerModifiers(_activeButtonsMask),
                      leave: true,
                    )
                    .catchError((Object e) {
                  debugPrint('[BodockCefWebView] exit error: $e');
                }),
              );
            },
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (ev) {
                if (!_focusNode.hasFocus) {
                  _focusNode.requestFocus();
                }
                final changed = ev.buttons & ~_activeButtonsMask;
                _activeButtonsMask = ev.buttons;
                var button = 0;
                if ((changed & kSecondaryMouseButton) != 0) {
                  button = 1;
                } else if ((changed & kMiddleMouseButton) != 0) {
                  button = 2;
                }
                unawaited(
                  widget.controller
                      .sendPointerButton(
                        x: ev.localPosition.dx.round(),
                        y: ev.localPosition.dy.round(),
                        modifiers: _pointerModifiers(_activeButtonsMask),
                        button: button,
                        up: false,
                      )
                      .catchError((Object e) {
                    debugPrint('[BodockCefWebView] pointerDown error: $e');
                  }),
                );
              },
              onPointerMove: (ev) {
                _activeButtonsMask = ev.buttons;
                unawaited(
                  widget.controller
                      .sendPointerMove(
                        x: ev.localPosition.dx.round(),
                        y: ev.localPosition.dy.round(),
                        modifiers: _pointerModifiers(_activeButtonsMask),
                      )
                      .catchError((Object e) {
                    debugPrint('[BodockCefWebView] pointerMove error: $e');
                  }),
                );
              },
              onPointerUp: (ev) {
                final released = _activeButtonsMask & ~ev.buttons;
                _activeButtonsMask = ev.buttons;
                var button = 0;
                if ((released & kSecondaryMouseButton) != 0) {
                  button = 1;
                } else if ((released & kMiddleMouseButton) != 0) {
                  button = 2;
                }
                unawaited(
                  widget.controller
                      .sendPointerButton(
                        x: ev.localPosition.dx.round(),
                        y: ev.localPosition.dy.round(),
                        modifiers: _pointerModifiers(_activeButtonsMask),
                        button: button,
                        up: true,
                      )
                      .catchError((Object e) {
                    debugPrint('[BodockCefWebView] pointerUp error: $e');
                  }),
                );
              },
              onPointerCancel: (ev) {
                _activeButtonsMask = 0;
                unawaited(
                  widget.controller
                      .sendPointerButton(
                        x: ev.localPosition.dx.round(),
                        y: ev.localPosition.dy.round(),
                        modifiers: _keyboardModifiers(),
                        button: 0,
                        up: true,
                      )
                      .catchError((Object e) {
                    debugPrint('[BodockCefWebView] pointerCancel error: $e');
                  }),
                );
              },
              onPointerSignal: (signal) {
                if (signal is PointerScrollEvent) {
                  unawaited(
                    widget.controller
                        .sendPointerScroll(
                          x: signal.localPosition.dx.round(),
                          y: signal.localPosition.dy.round(),
                          modifiers: _pointerModifiers(_activeButtonsMask),
                          deltaX: (-signal.scrollDelta.dx).round(),
                          deltaY: (-signal.scrollDelta.dy).round(),
                        )
                        .catchError((Object e) {
                      debugPrint('[BodockCefWebView] scroll error: $e');
                    }),
                  );
                }
              },
              child: SizedBox.expand(
                child: Texture(textureId: texId),
              ),
            ),
          ),
        );
      },
    );
  }
}
