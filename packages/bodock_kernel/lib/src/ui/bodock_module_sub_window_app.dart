import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_module_view.dart';
import '../runtime/bodock_native_window_launcher_stub.dart'
    if (dart.library.io) '../runtime/bodock_native_window_launcher_io.dart';
import '../runtime/bodock_sub_window_args.dart';
import '../syscalls/bodock_syscalls.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_modal_overlay_registry.dart';
import 'bodock_tbp_close_diag_stub.dart'
    if (dart.library.io) 'bodock_tbp_close_diag_io.dart';
import 'bodock_custom_title_bar.dart';
import 'bodock_module_launcher.dart';

/// Lightweight standalone shell for rendering a single Bodock module in its
/// own real OS window (launched via `launcher3_app.exe --module=<id> --bare=1`).
///
/// - Skips launcher home, OOBE, and Store bootstrap completely.
/// - Loads `SharedPreferences` global keys strictly read-only and persists
///   sub-window geometry only under `modwin_<id>_geometry_v1`.
/// - Supports close via 56×56 `X` button, `Esc` key, and OS window close.
class BodockModuleSubWindowApp extends StatefulWidget {
  const BodockModuleSubWindowApp({
    super.key,
    required this.args,
    this.manager,
    this.theme,
    this.onCloseOverride,
  });

  final BodockSubWindowArgs args;
  final BodockModuleManager? manager;
  final ThemeData? theme;
  final VoidCallback? onCloseOverride;

  @override
  State<BodockModuleSubWindowApp> createState() =>
      _BodockModuleSubWindowAppState();
}

class _BodockModuleSubWindowAppState extends State<BodockModuleSubWindowApp>
    with WidgetsBindingObserver {
  late final BodockModuleManager _manager;
  late final bool _ownsManager;
  BodockModuleManifest? _module;
  String _windowTitle = 'Bodock';
  bool _loading = true;
  bool _closing = false;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  bool _overlayPopFrameGuard = false;
  int _overlayPopGuardGen = 0;
  DateTime? _overlayPopCooldownStartWall;
  Duration? _overlayPopCooldownStartFrame;
  late final _SubWindowOverlayObserver _overlayObserver =
      _SubWindowOverlayObserver(
        onOverlayPopped: () {
          final gen = ++_overlayPopGuardGen;
          _overlayPopFrameGuard = true;
          _overlayPopCooldownStartWall = BodockModalOverlayRegistry.now();
          _overlayPopCooldownStartFrame =
              WidgetsBinding.instance.currentSystemFrameTimeStamp;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_overlayPopGuardGen == gen) {
              _overlayPopFrameGuard = false;
            }
          });
          WidgetsBinding.instance.scheduleFrame();
        },
      );

  bool get _isOverlayPopCooldownActive {
    final wallStart = _overlayPopCooldownStartWall;
    if (wallStart == null) return false;
    var elapsed = BodockModalOverlayRegistry.now().difference(wallStart);
    final frameStart = _overlayPopCooldownStartFrame;
    if (frameStart != null) {
      final frameElapsed =
          WidgetsBinding.instance.currentSystemFrameTimeStamp - frameStart;
      if (frameElapsed > elapsed) {
        elapsed = frameElapsed;
      }
    }
    if (elapsed >= BodockModalOverlayRegistry.defaultReleaseCooldown) {
      _overlayPopCooldownStartWall = null;
      _overlayPopCooldownStartFrame = null;
      return false;
    }
    return true;
  }

  bool get _shouldIgnoreEscapeForOverlay {
    if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return true;
    if (BodockModalOverlayRegistry.instance.isWithinTbpCloseGuard()) {
      return true;
    }
    if (_overlayPopFrameGuard || _isOverlayPopCooldownActive) return true;
    if (_navigatorKey.currentState?.canPop() == true) return true;
    return false;
  }

  void _handleEscapeClose() {
    final reg = BodockModalOverlayRegistry.instance;
    final ignored = _shouldIgnoreEscapeForOverlay;
    BodockTbpCloseDiag.log(
      'SubWindow._handleEscapeClose',
      'ignored=$ignored blocked=${reg.isEscapeBlocked} '
      'tbpGuard=${reg.isWithinTbpCloseGuard()} '
      'tbpClosedAt=${reg.tbpClosedAtEpochMs} '
      'frameGuard=$_overlayPopFrameGuard '
      'canPop=${_navigatorKey.currentState?.canPop() == true}',
    );
    if (ignored) return;
    unawaited(_handleClose(reason: 'escape'));
  }
  bool _isMaximized = true;
  Timer? _resizeDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsManager = widget.manager == null;
    _manager = widget.manager ??
        BodockModuleManager(
          syscalls: BodockSyscalls(onOpenModule: _handleOpenModuleFromSubWindow),
        );
    _windowTitle = widget.args.title ??
        bodockDisplayName(
          widget.args.canonicalModuleId,
          fallback: widget.args.canonicalModuleId,
        );
    unawaited(_bootstrapSubWindow());
  }

  @override
  void dispose() {
    _resizeDebounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsManager) {
      _manager.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _resizeDebounce?.cancel();
    _resizeDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_persistCurrentWindowSize());
    });
  }

  Future<void> _handleOpenModuleFromSubWindow(
    String moduleId,
    Map<String, dynamic> params,
  ) async {
    final canonicalId = BodockModuleLauncher.normalizeModuleId(moduleId);
    if (canonicalId.isEmpty) return;
    final target = _manager.findModuleById(canonicalId) ??
        _manager.findModuleById(moduleId.trim());
    final title = params['title']?.toString().trim().isNotEmpty == true
        ? params['title'].toString().trim()
        : bodockDisplayName(
            target?.id ?? canonicalId,
            fallback: target?.name ?? canonicalId,
          );
    if (!kIsWeb) {
      final launchResult = await BodockNativeWindowLauncher.launch(
        moduleId: canonicalId,
        title: title,
        role: _manager.userRole,
        url: params['url']?.toString() ?? target?.url,
      );
      if (launchResult.launched) return;
    }
    final navContext = _navigatorKey.currentContext;
    if (!mounted || navContext == null || !navContext.mounted) return;
    await BodockModuleLauncher.openById(
      navContext,
      _manager,
      canonicalId,
      params: params,
      onOpenStore: () {
        if (!kIsWeb) {
          unawaited(
            BodockNativeWindowLauncher.launch(
              moduleId: 'store',
              title: 'Bodock Store',
              role: _manager.userRole,
            ),
          );
        }
      },
      fallbackModule: target,
    );
  }

  Future<void> _bootstrapSubWindow() async {
    try {
      await _manager.loadLocalStateForSubWindow(roleOverride: widget.args.role);

      // BDK-R57C-03: a sub-window owns a separate BodockModuleManager that
      // never passes through the main shell's classroom auth bootstrap. Acquire
      // the hidden classroom idToken up-front (teacher & class roles) so
      // MsgDock/MealCallDock RTDB writes carry ?auth= from the first attempt.
      if (_manager.schoolId.trim().isNotEmpty) {
        unawaited(_manager.ensureClassroomAuthIdToken());
      }

      final canonicalId = widget.args.canonicalModuleId.trim();
      if (canonicalId.isEmpty) {
        if (!mounted) return;
        setState(() {
          _module = null;
          _loading = false;
        });
        return;
      }

      var resolved = _manager.findModuleById(canonicalId);
      final argUrl = widget.args.url?.trim();

      if (resolved == null && argUrl != null && argUrl.isNotEmpty) {
        resolved = BodockModuleManifest(
          id: 'second-layer',
          name: widget.args.title ?? canonicalId,
          version: BodockModuleManager.kBodockAppVersion,
          layer: BodockLayer.sysmod,
          entry: 'logic.js',
          url: argUrl,
        );
      }

      resolved ??= BodockModuleManifest(
        id: canonicalId,
        name: widget.args.title ??
            bodockDisplayName(canonicalId, fallback: canonicalId),
        version: BodockModuleManager.kBodockAppVersion,
        layer: _inferFallbackLayer(canonicalId),
        entry: 'logic.js',
        webUrl: _inferFallbackSysmodWebUrl(canonicalId),
      );

      final displayTitle = widget.args.title ??
          bodockDisplayName(resolved.id, fallback: resolved.name);

      await BodockNativeWindowLauncher.setNativeWindowTitle(displayTitle);
      var maximized = _isMaximized;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
        maximized = await BodockNativeWindowLauncher.isNativeWindowMaximized();
      }

      if (!mounted) return;
      setState(() {
        _module = resolved;
        _windowTitle = displayTitle;
        _isMaximized = maximized;
        _loading = false;
      });
    } catch (err) {
      debugPrint('[BodockModuleSubWindowApp] bootstrap failed: $err');
      if (!mounted) return;
      setState(() {
        _module = null;
        _loading = false;
      });
    }
  }

  BodockLayer _inferFallbackLayer(String canonicalId) {
    const sysIds = <String>{
      'auth',
      'class-messaging',
      'cloud-core',
      'files-core',
      'neis',
      'office-overlay',
      'oobe',
      'pdf-viewer',
      'pen-tools',
      'scheduler',
      'school',
      'store',
      'tbp-viewer',
      'timetable',
      'webview',
      'second-layer',
    };
    if (sysIds.contains(canonicalId) || canonicalId.startsWith('sys-')) {
      return BodockLayer.sysmod;
    }
    return BodockLayer.firstmod;
  }

  String _inferFallbackSysmodWebUrl(String canonicalId) {
    // System modules and OOBE run purely as native Dart APIs (no *.sys.mod web URL).
    return '';
  }

  Future<void> _persistCurrentWindowSize() async {
    try {
      Size? currentSize = await BodockNativeWindowLauncher.getNativeWindowSize();
      if (currentSize == null && mounted) {
        final view = WidgetsBinding.instance.platformDispatcher.implicitView;
        if (view != null && view.devicePixelRatio > 0) {
          currentSize = view.physicalSize / view.devicePixelRatio;
        }
      }
      if (currentSize == null ||
          currentSize.width <= 0 ||
          currentSize.height <= 0) {
        return;
      }

      final view = WidgetsBinding.instance.platformDispatcher.implicitView;
      final displayDpr = view?.display.devicePixelRatio ?? 0;
      final screenSize = (view == null || !displayDpr.isFinite || displayDpr <= 0)
          ? const Size(1920, 1080)
          : Size(
              view.display.size.width / displayDpr,
              view.display.size.height / displayDpr,
            );
      final clamped = clampBodockSubWindowSize(currentSize, screenSize);

      // Write ONLY to module-scoped `modwin_<id>_geometry_v1` key.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        widget.args.geometryPrefKey,
        jsonEncode(<String, double>{
          'width': clamped.width,
          'height': clamped.height,
        }),
      );
    } catch (err) {
      debugPrint('[BodockModuleSubWindowApp] suppressed error: $err');
    }
  }

  Future<void> _handleToggleMaximize() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final next = await BodockNativeWindowLauncher.toggleNativeWindowMaximize();
      if (mounted) {
        setState(() => _isMaximized = next);
      }
      return;
    }
    if (mounted) {
      setState(() => _isMaximized = !_isMaximized);
    }
  }

  Future<void> _handleClose({String reason = 'unknown'}) async {
    if (_closing) return;
    _closing = true;
    BodockTbpCloseDiag.log(
      'SubWindow._handleClose',
      'reason=$reason '
      'blocked=${BodockModalOverlayRegistry.instance.isEscapeBlocked} '
      'tbpClosedAt=${BodockModalOverlayRegistry.instance.tbpClosedAtEpochMs} '
      'frameGuard=$_overlayPopFrameGuard '
      'canPop=${_navigatorKey.currentState?.canPop() == true}',
    );
    await _persistCurrentWindowSize();
    final override = widget.onCloseOverride;
    if (override != null) {
      override();
      return;
    }
    try {
      await BodockNativeWindowLauncher.closeNativeWindow();
    } catch (err) {
      _closing = false;
      debugPrint('[BodockModuleSubWindowApp] close failed: $err');
    }
  }

  Map<String, dynamic> _buildInitialParams() {
    final params = <String, dynamic>{};
    final role = widget.args.role;
    if (role != null && role.isNotEmpty) {
      params['mode'] = role;
    }
    final url = widget.args.url;
    if (url != null && url.isNotEmpty) {
      params['url'] = url;
      params['title'] = _windowTitle;
      params['moduleId'] = widget.args.canonicalModuleId;
    }
    return params;
  }

  @override
  Widget build(BuildContext context) {
    final effectiveTheme = widget.theme ??
        bodockThemeData().copyWith(
          scaffoldBackgroundColor: BodockSurfaceTokens.bg,
        );

    return MaterialApp(
      navigatorKey: _navigatorKey,
      navigatorObservers: <NavigatorObserver>[_overlayObserver],
      title: _windowTitle,
      debugShowCheckedModeBanner: false,
      theme: effectiveTheme,
      onUnknownRoute: (settings) => MaterialPageRoute<void>(
        builder: (routeCtx) => Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('요청한 화면(${settings.name ?? ''})을 찾을 수 없습니다.'),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    final nav = Navigator.of(routeCtx);
                    if (nav.canPop()) {
                      nav.pop();
                    } else {
                      unawaited(_handleClose(reason: 'unknown_route'));
                    }
                  },
                  child: const Text('닫기'),
                ),
              ],
            ),
          ),
        ),
      ),
      home: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event.logicalKey != LogicalKeyboardKey.escape) {
              return KeyEventResult.ignored;
            }
            // Consume all Escape phases (KeyDown/Repeat/KeyUp) here.
            if (_shouldIgnoreEscapeForOverlay) {
              final reg = BodockModalOverlayRegistry.instance;
              BodockTbpCloseDiag.log(
                'SubWindow.onKeyEvent.blocked',
                'phase=${event.runtimeType} blocked=${reg.isEscapeBlocked} '
                'tbpGuard=${reg.isWithinTbpCloseGuard()} '
                'tbpClosedAt=${reg.tbpClosedAtEpochMs} '
                'frameGuard=$_overlayPopFrameGuard '
                'canPop=${_navigatorKey.currentState?.canPop() == true}',
              );
              reg.noteBlockedEscape();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent) {
              _handleEscapeClose();
            }
            return KeyEventResult.handled;
          },
          child: Scaffold(
            backgroundColor: BodockSurfaceTokens.bg,
            body: SafeArea(
              child: Column(
                children: [
                  BodockCustomTitleBar(
                    title: _windowTitle,
                    leading: BodockPluginLogo(
                      moduleId: _module?.id ?? widget.args.canonicalModuleId,
                      size: 20,
                    ),
                    isMaximized: _isMaximized,
                    onToggleMaximize: () =>
                        unawaited(_handleToggleMaximize()),
                    onClose: () {
                      final reg = BodockModalOverlayRegistry.instance;
                      if (reg.hasActiveOverlay || _overlayPopFrameGuard) {
                        BodockTbpCloseDiag.log(
                          'SubWindow.onClose.blocked',
                          'reason=titlebar_close hasActiveOverlay=${reg.hasActiveOverlay} '
                          'frameGuard=$_overlayPopFrameGuard',
                        );
                        return;
                      }
                      unawaited(_handleClose(reason: 'titlebar_close'));
                    },
                    onDragStart: _isMaximized
                        ? null
                        : () => unawaited(
                              BodockNativeWindowLauncher
                                  .startNativeWindowDrag(),
                            ),
                  ),
                  Expanded(
                    child: _loading || _module == null
                        ? const Center(
                            child: SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                              ),
                            ),
                          )
                        : KeyedSubtree(
                            key: const Key('bodock_sub_window_content'),
                            child: BodockModuleView(
                              manager: _manager,
                              module: _module!,
                              initialParams: _buildInitialParams(),
                              hideHeader: true,
                              onClose: () {
                                if (_shouldIgnoreEscapeForOverlay) {
                                  final reg = BodockModalOverlayRegistry.instance;
                                  BodockTbpCloseDiag.log(
                                    'SubWindow.onClose.blocked',
                                    'reason=module_on_close blocked=${reg.isEscapeBlocked} '
                                    'tbpGuard=${reg.isWithinTbpCloseGuard()} '
                                    'frameGuard=$_overlayPopFrameGuard',
                                  );
                                  return;
                                }
                                unawaited(_handleClose(reason: 'module_on_close'));
                              },
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
    );
  }
}

class _SubWindowOverlayObserver extends NavigatorObserver {
  _SubWindowOverlayObserver({required this.onOverlayPopped});

  final VoidCallback onOverlayPopped;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    onOverlayPopped();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    onOverlayPopped();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null) {
      onOverlayPopped();
    }
  }
}
