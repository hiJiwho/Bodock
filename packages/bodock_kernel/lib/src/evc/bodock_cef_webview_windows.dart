import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Loading state transitions emitted by the embedded Windows CEF browser.
enum BodockCefLoadingState {
  none,
  loading,
  navigationCompleted,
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
class BodockCefWindowsController {
  BodockCefWindowsController({MethodChannel? channel})
      : _channel = channel ?? _sharedChannel;

  static const MethodChannel _sharedChannel =
      MethodChannel('com.bodock/cef_webview');
  static bool _dispatcherInstalled = false;
  static final Map<int, BodockCefWindowsController> _controllersByViewId =
      <int, BodockCefWindowsController>{};

  static void _ensureDispatcherInstalled() {
    if (_dispatcherInstalled) return;
    _dispatcherInstalled = true;
    _sharedChannel.setMethodCallHandler(_handleNativeCallback);
  }

  @visibleForTesting
  static void resetDispatcherForTest() {
    _controllersByViewId.clear();
    if (_dispatcherInstalled) {
      _sharedChannel.setMethodCallHandler(null);
      _dispatcherInstalled = false;
    }
  }

  static Future<Object?> _handleNativeCallback(MethodCall call) async {
    final rawArgs = call.arguments;
    if (rawArgs is! Map) return null;
    final rawViewId = rawArgs['viewId'];
    final int? viewId = rawViewId is int
        ? rawViewId
        : (rawViewId is num ? rawViewId.toInt() : null);
    if (viewId == null) return null;
    final controller = _controllersByViewId[viewId];
    if (controller == null) return null;

    switch (call.method) {
      case 'webMessage':
        final msg = rawArgs['message']?.toString() ?? '';
        controller._emitWebMessage(msg);
        break;
      case 'loadingState':
        final stateStr = rawArgs['state']?.toString() ?? '';
        final canGoBack = rawArgs['canGoBack'];
        if (canGoBack is bool) {
          controller._canGoBack = canGoBack;
        }
        if (stateStr == 'loading') {
          controller._emitLoadingState(BodockCefLoadingState.loading);
        } else if (stateStr == 'navigationCompleted') {
          controller
              ._emitLoadingState(BodockCefLoadingState.navigationCompleted);
        }
        break;
      case 'loadError':
        final err = rawArgs['error']?.toString() ?? 'CEF load error';
        controller._emitNavigationError(err);
        break;
    }
    return null;
  }

  final MethodChannel _channel;
  final StreamController<dynamic> _webMessageController =
      StreamController<dynamic>.broadcast();
  final StreamController<BodockCefLoadingState> _loadingStateController =
      StreamController<BodockCefLoadingState>.broadcast();
  final StreamController<String> _navigationErrorController =
      StreamController<String>.broadcast();

  int? _viewId;
  int? _textureId;
  bool _initialized = false;
  bool _canGoBack = false;

  int? get viewId => _viewId;
  int? get textureId => _textureId;
  bool get isInitialized => _initialized;
  bool get canGoBackSync => _canGoBack;

  Stream<dynamic> get webMessage => _webMessageController.stream;
  Stream<BodockCefLoadingState> get loadingState =>
      _loadingStateController.stream;
  Stream<String> get navigationError => _navigationErrorController.stream;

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

  void _emitNavigationError(String error) {
    if (!_navigationErrorController.isClosed) {
      _navigationErrorController.add(error);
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
  }) async {
    if (_initialized && _viewId != null) return;
    if (identical(_channel, _sharedChannel)) {
      _ensureDispatcherInstalled();
    }
    final res = await _channel.invokeMapMethod<String, dynamic>(
      'create',
      <String, Object?>{
        'jsChannelName': jsChannelName,
        'width': initialWidth,
        'height': initialHeight,
        'scaleFactor': scaleFactor,
      },
    );
    final createdViewId = (res?['viewId'] as num?)?.toInt();
    final createdTextureId = (res?['textureId'] as num?)?.toInt();
    if (createdViewId == null || createdTextureId == null) {
      throw StateError('CEF WebView failed to return viewId/textureId.');
    }
    _viewId = createdViewId;
    _textureId = createdTextureId;
    _initialized = true;
    if (identical(_channel, _sharedChannel)) {
      _controllersByViewId[createdViewId] = this;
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

  Future<void> loadUrl(String url) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('loadUrl', <String, Object?>{
      'viewId': id,
      'url': url,
    });
  }

  Future<void> loadStringContent(String html, {String? baseUrl}) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>('loadHtmlString', <String, Object?>{
      'viewId': id,
      'html': html,
      'baseUrl': baseUrl ?? '',
    });
  }

  Future<void> addScriptToExecuteOnDocumentCreated(String script) async {
    final id = _viewId;
    if (id == null) return;
    await _channel.invokeMethod<bool>(
      'addScriptToExecuteOnDocumentCreated',
      <String, Object?>{
        'viewId': id,
        'script': script,
      },
    );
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

  /// Releases the native CEF browser view and closes Dart event streams.
  /// Safe to call multiple times or when the native channel is unavailable.
  Future<void> dispose() async {
    final id = _viewId;
    _viewId = null;
    _textureId = null;
    _initialized = false;
    if (id != null) {
      if (identical(_controllersByViewId[id], this)) {
        _controllersByViewId.remove(id);
      }
      try {
        await _channel.invokeMethod<bool>('dispose', <String, Object?>{
          'viewId': id,
        });
      } on MissingPluginException {
        // Channel unavailable in tests or non-CEF runner builds.
      } catch (e) {
        debugPrint('[BodockCefWindowsController] dispose error: $e');
      }
    }
    closeStreams();
  }

  void closeStreams() {
    final id = _viewId;
    if (id != null && identical(_controllersByViewId[id], this)) {
      _controllersByViewId.remove(id);
    }
    unawaited(_webMessageController.close());
    unawaited(_loadingStateController.close());
    unawaited(_navigationErrorController.close());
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
    unawaited(
      widget.controller
          .setSize(width: w, height: h, scaleFactor: scale)
          .catchError((Object e) {
        debugPrint('[BodockCefWebView] setSize error: $e');
      }),
    );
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
