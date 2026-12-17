import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_module_view.dart';
import '../runtime/bodock_native_window_launcher_stub.dart'
    if (dart.library.io) '../runtime/bodock_native_window_launcher_io.dart';
import '../runtime/bodock_sub_window_args.dart';
import '../theme/bodock_design_system.dart';

/// Lightweight standalone shell for rendering a single Bo-dock module in its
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
  String _windowTitle = 'Bo-dock';
  bool _loading = true;
  bool _closing = false;
  Timer? _resizeDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsManager = widget.manager == null;
    _manager = widget.manager ?? BodockModuleManager();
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

  Future<void> _bootstrapSubWindow() async {
    await _manager.loadLocalStateForSubWindow(roleOverride: widget.args.role);

    final canonicalId = widget.args.canonicalModuleId;
    var resolved = _manager.findModuleById(canonicalId);

    if (resolved == null && widget.args.url != null) {
      resolved = BodockModuleManifest(
        id: 'second-layer',
        name: widget.args.title ?? canonicalId,
        version: BodockModuleManager.kBodockAppVersion,
        layer: BodockLayer.sysmod,
        entry: 'logic.js',
        url: widget.args.url!,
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
    await _restoreSavedWindowSize();

    if (!mounted) return;
    setState(() {
      _module = resolved;
      _windowTitle = displayTitle;
      _loading = false;
    });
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
    if (_inferFallbackLayer(canonicalId) != BodockLayer.sysmod) return '';
    if (canonicalId == 'second-layer') return '';
    return appendBodockEmbedParam('https://$canonicalId.sys.mod.bodock.753210.xyz');
  }

  Future<void> _restoreSavedWindowSize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(widget.args.geometryPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final w = (decoded['width'] as num?)?.toDouble();
      final h = (decoded['height'] as num?)?.toDouble();
      if (w == null || h == null || w <= 0 || h <= 0) return;

      final view = WidgetsBinding.instance.platformDispatcher.implicitView;
      final screenSize = view == null
          ? const Size(1920, 1080)
          : Size(
              view.display.size.width / view.display.devicePixelRatio,
              view.display.size.height / view.display.devicePixelRatio,
            );
      final clamped = clampBodockSubWindowSize(Size(w, h), screenSize);
      await BodockNativeWindowLauncher.setNativeWindowSize(
        width: clamped.width,
        height: clamped.height,
      );
    } catch (_) {}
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
      final screenSize = view == null
          ? const Size(1920, 1080)
          : Size(
              view.display.size.width / view.display.devicePixelRatio,
              view.display.size.height / view.display.devicePixelRatio,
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
    } catch (_) {}
  }

  Future<void> _handleClose() async {
    if (_closing) return;
    _closing = true;
    await _persistCurrentWindowSize();
    final override = widget.onCloseOverride;
    if (override != null) {
      override();
      return;
    }
    await BodockNativeWindowLauncher.closeCurrentNativeWindow();
  }

  Map<String, dynamic> _buildInitialParams() {
    final params = <String, dynamic>{};
    if (widget.args.role != null && widget.args.role!.isNotEmpty) {
      params['mode'] = widget.args.role;
    }
    if (widget.args.url != null && widget.args.url!.isNotEmpty) {
      params['url'] = widget.args.url;
      params['title'] = _windowTitle;
      params['moduleId'] = widget.args.canonicalModuleId;
    }
    return params;
  }

  @override
  Widget build(BuildContext context) {
    final effectiveTheme = widget.theme ??
        ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          scaffoldBackgroundColor: BodockSurfaceTokens.bg,
        );

    return MaterialApp(
      title: _windowTitle,
      debugShowCheckedModeBanner: false,
      theme: effectiveTheme,
      home: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () {
            unawaited(_handleClose());
          },
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              unawaited(_handleClose());
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            backgroundColor: BodockSurfaceTokens.bg,
            body: SafeArea(
              child: _loading || _module == null
                  ? const Center(
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    )
                  : Column(
                      children: [
                        Container(
                          key: const Key('bodock_sub_window_header'),
                          height: 52,
                          padding: const EdgeInsets.only(left: 16, right: 8),
                          decoration: const BoxDecoration(
                            color: BodockSurfaceTokens.surface,
                            border: Border(
                              bottom: BorderSide(
                                color: BodockSurfaceTokens.outline,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _windowTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: BodockSurfaceTokens.textPrimary,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 48,
                                height: 40,
                                child: Tooltip(
                                  message: '닫기 (Esc)',
                                  child: Material(
                                    color: BodockColors.elevated,
                                    borderRadius: BorderRadius.circular(10),
                                    child: InkWell(
                                      key: const Key(
                                        'bodock_integrated_close_button',
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () => unawaited(_handleClose()),
                                      child: const Center(
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 20,
                                          color: BodockSurfaceTokens.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: KeyedSubtree(
                            key: const Key('bodock_sub_window_content'),
                            child: BodockModuleView(
                              manager: _manager,
                              module: _module!,
                              initialParams: _buildInitialParams(),
                              hideHeader: true,
                              onClose: () => unawaited(_handleClose()),
                            ),
                          ),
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
