import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../evc/bodock_bdm_spec.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import '../runtime/bodock_window_policy.dart';
import '../runtime/bodock_native_window_launcher_stub.dart'
    if (dart.library.io) '../runtime/bodock_native_window_launcher_io.dart';
import '../models/bodock_module.dart';
import '../models/bodock_native_modules.dart';
import '../runtime/bodock_kernel_update_service.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_module_view.dart';
import '../theme/bodock_accessibility_theme.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_custom_title_bar.dart';
import 'bodock_modal_overlay_registry.dart';

/// Descriptor for an active Boardest-style floating widget window.
class BodockFloatingWindowEntry {
  BodockFloatingWindowEntry({
    required this.id,
    required this.module,
    required this.params,
    required this.offset,
    required this.size,
    this.minimized = false,
  });

  final String id;
  final BodockModuleManifest module;
  final Map<String, dynamic> params;
  Offset offset;
  Size size;
  bool minimized;
}

/// Controller managing draggable, resizable Boardest-style floating widget windows
/// over the Bodock launcher workspace.
class BodockFloatingWindowController extends ChangeNotifier {
  final List<BodockFloatingWindowEntry> _windows = [];
  int _seq = 0;
  bool _disposed = false;

  List<BodockFloatingWindowEntry> get windows => List.unmodifiable(_windows);

  bool get hasWindows => _windows.isNotEmpty;

  @override
  void dispose() {
    _disposed = true;
    _windows.clear();
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void openFloating({
    required BodockModuleManifest module,
    Map<String, dynamic> params = const {},
    Size initialSize = const Size(520, 440),
  }) {
    if (_disposed) return;
    final existingIdx = _windows.indexWhere((w) => w.module.id == module.id);
    if (existingIdx >= 0) {
      final existing = _windows.removeAt(existingIdx);
      existing.minimized = false;
      _windows.add(existing);
      _safeNotify();
      return;
    }

    final safeW = initialSize.width.isFinite && initialSize.width > 0
        ? initialSize.width
        : 520.0;
    final safeH = initialSize.height.isFinite && initialSize.height > 0
        ? initialSize.height
        : 440.0;
    final cascade = (_windows.length % 5) * 28.0;
    _windows.add(
      BodockFloatingWindowEntry(
        id: '${module.id}_${++_seq}',
        module: module,
        params: Map<String, dynamic>.from(params),
        offset: Offset(64 + cascade, 64 + cascade),
        size: Size(safeW, safeH),
      ),
    );
    _safeNotify();
  }

  void bringToFront(String id) {
    if (_disposed) return;
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0 || idx == _windows.length - 1) return;
    final entry = _windows.removeAt(idx);
    _windows.add(entry);
    _safeNotify();
  }

  void moveWindow(String id, Offset delta, Size viewport) {
    if (_disposed) return;
    if (!delta.dx.isFinite ||
        !delta.dy.isFinite ||
        !viewport.width.isFinite ||
        !viewport.height.isFinite) {
      return;
    }
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    final entry = _windows[idx];
    final effectiveWidth = entry.minimized ? 260.0 : entry.size.width;
    final maxX = math.max(0.0, viewport.width - effectiveWidth);
    final maxY = math.max(0.0, viewport.height - 56);
    entry.offset = Offset(
      (entry.offset.dx + delta.dx).clamp(0.0, maxX),
      (entry.offset.dy + delta.dy).clamp(0.0, maxY),
    );
    _safeNotify();
  }

  void resizeWindow(String id, Offset delta, Size viewport) {
    if (_disposed) return;
    if (!delta.dx.isFinite ||
        !delta.dy.isFinite ||
        !viewport.width.isFinite ||
        !viewport.height.isFinite) {
      return;
    }
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    final entry = _windows[idx];
    final maxW = (viewport.width - 32).clamp(320.0, 1200.0);
    final maxH = (viewport.height - 48).clamp(240.0, 900.0);
    final nextW = (entry.size.width + delta.dx).clamp(320.0, maxW);
    final nextH = (entry.size.height + delta.dy).clamp(240.0, maxH);
    entry.size = Size(nextW, nextH);
    final maxX = math.max(0.0, viewport.width - nextW);
    final maxY = math.max(0.0, viewport.height - 56);
    entry.offset = Offset(
      entry.offset.dx.clamp(0.0, maxX),
      entry.offset.dy.clamp(0.0, maxY),
    );
    _safeNotify();
  }

  void toggleMinimize(String id) {
    if (_disposed) return;
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    _windows[idx].minimized = !_windows[idx].minimized;
    _safeNotify();
  }

  void closeWindow(String id) {
    if (_disposed) return;
    final before = _windows.length;
    _windows.removeWhere((w) => w.id == id);
    if (_windows.length != before) {
      _safeNotify();
    }
  }

  void closeAll() {
    if (_disposed || _windows.isEmpty) return;
    _windows.clear();
    _safeNotify();
  }
}

/// Inherited scope exposing [BodockFloatingWindowController] to module modals & widgets.
class BodockFloatingWindowScope
    extends InheritedNotifier<BodockFloatingWindowController> {
  const BodockFloatingWindowScope({
    super.key,
    required BodockFloatingWindowController controller,
    required super.child,
  }) : super(notifier: controller);

  static BodockFloatingWindowController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<BodockFloatingWindowScope>()
        ?.notifier;
  }
}

/// Overlay host rendering active Boardest-style floating widget windows on top of [child].
class BodockFloatingWidgetHost extends StatelessWidget {
  const BodockFloatingWidgetHost({
    super.key,
    required this.manager,
    required this.controller,
    required this.child,
  });

  final BodockModuleManager manager;
  final BodockFloatingWindowController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return BodockFloatingWindowScope(
      controller: controller,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              if (!controller.hasWindows) return const SizedBox.shrink();
              final viewport = MediaQuery.sizeOf(context);
              return Stack(
                fit: StackFit.expand,
                children: [
                  for (final entry in controller.windows)
                    _FloatingModuleWindow(
                      key: ValueKey('floating_win_${entry.id}'),
                      entry: entry,
                      manager: manager,
                      controller: controller,
                      viewport: viewport,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _FloatingModuleWindow extends StatelessWidget {
  const _FloatingModuleWindow({
    super.key,
    required this.entry,
    required this.manager,
    required this.controller,
    required this.viewport,
  });

  final BodockFloatingWindowEntry entry;
  final BodockModuleManager manager;
  final BodockFloatingWindowController controller;
  final Size viewport;

  @override
  Widget build(BuildContext context) {
    final title = bodockDisplayName(entry.module.id, fallback: entry.module.name);
    final rawWidth = entry.minimized ? 260.0 : entry.size.width;
    final width = math.min(rawWidth, viewport.width);
    final height = entry.minimized ? 56.0 : math.min(entry.size.height, viewport.height);

    return Positioned(
      left: entry.offset.dx.clamp(0.0, math.max(0.0, viewport.width - width)),
      top: entry.offset.dy.clamp(0.0, math.max(0.0, viewport.height - 56)),
      width: width,
      height: height,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => controller.bringToFront(entry.id),
        child: Material(
          type: MaterialType.transparency,
          child: BodockModuleWindow(
            moduleId: entry.module.id,
            title: title,
            isMinimized: entry.minimized,
            headerHeight: 56,
            closeButtonSize: 56,
            resizeHandleSize: 12,
            borderRadius: 18,
            onClose: () => controller.closeWindow(entry.id),
            onToggleMinimize: () => controller.toggleMinimize(entry.id),
            onHeaderDrag: (delta) =>
                controller.moveWindow(entry.id, delta, viewport),
            onResizeDrag: (delta) =>
                controller.resizeWindow(entry.id, delta, viewport),
            body: Scaffold(
              backgroundColor: Colors.transparent,
              body: BodockModuleView(
                manager: manager,
                module: entry.module,
                initialParams: entry.params,
                hideHeader: true,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared draggable/resizable Bodock module window chrome reused by both
/// floating overlay windows and centered desktop in-app windows.
class BodockModuleWindow extends StatelessWidget {
  const BodockModuleWindow({
    super.key,
    required this.moduleId,
    required this.title,
    required this.body,
    required this.onClose,
    this.subtitle,
    this.onHeaderDrag,
    this.onResizeDrag,
    this.onToggleMaximize,
    this.isMaximized = false,
    this.onToggleMinimize,
    this.isMinimized = false,
    this.headerHeight = 56,
    this.closeButtonSize = 56,
    this.resizeHandleSize = 12,
    this.borderRadius = 16,
  });

  final String moduleId;
  final String title;
  final String? subtitle;
  final Widget body;
  final VoidCallback onClose;
  final void Function(Offset delta)? onHeaderDrag;
  final void Function(Offset delta)? onResizeDrag;
  final VoidCallback? onToggleMaximize;
  final bool isMaximized;
  final VoidCallback? onToggleMinimize;
  final bool isMinimized;
  final double headerHeight;
  final double closeButtonSize;
  final double resizeHandleSize;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = isMaximized ? 0.0 : borderRadius;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(radius),
            border: isMaximized
                ? null
                : Border.all(
                    color: BodockSurfaceTokens.outline,
                    width: 1.2,
                  ),
            boxShadow: isMaximized
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.52),
                      blurRadius: 30,
                      offset: const Offset(0, 14),
                    ),
                  ],
          ),
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => onHeaderDrag?.call(d.delta),
                child: Container(
                  height: headerHeight + 1.0,
                  decoration: const BoxDecoration(
                    color: BodockSurfaceTokens.surfaceAlt,
                    border: Border(
                      bottom: BorderSide(color: BodockSurfaceTokens.outline),
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(
                          left: 14,
                          right: closeButtonSize +
                              8 +
                              (onToggleMinimize != null ? 44 : 0) +
                              (onToggleMaximize != null ? 44 : 0) +
                              4,
                        ),
                        child: Row(
                          children: [
                            BodockPluginLogo(moduleId: moduleId, size: 26),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (subtitle != null &&
                                      subtitle!.isNotEmpty &&
                                      !isMinimized)
                                    Text(
                                      subtitle!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: BodockSurfaceTokens.textSecondary,
                                        fontSize: 11,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 8,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (onToggleMinimize != null)
                              SizedBox(
                                width: 44,
                                height: 44,
                                child: IconButton(
                                  tooltip: isMinimized ? '펼치기' : '최소화',
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  onPressed: onToggleMinimize,
                                  icon: Icon(
                                    isMinimized
                                        ? Icons.open_in_full_rounded
                                        : Icons.minimize_rounded,
                                    color: BodockSurfaceTokens.accent,
                                  ),
                                ),
                              ),
                            if (onToggleMaximize != null)
                              SizedBox(
                                width: 44,
                                height: 44,
                                child: IconButton(
                                  key: const Key('bodock_window_maximize_toggle'),
                                  tooltip: isMaximized ? '이전 크기로' : '최대화',
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  onPressed: onToggleMaximize,
                                  icon: Icon(
                                    isMaximized
                                        ? Icons.close_fullscreen_rounded
                                        : Icons.open_in_full_rounded,
                                    color: BodockSurfaceTokens.textSecondary,
                                  ),
                                ),
                              ),
                            SizedBox(
                              width: closeButtonSize,
                              height: closeButtonSize,
                              child: IconButton(
                                key: const Key('bodock_integrated_close_button'),
                                tooltip: '닫기 (Esc)',
                                iconSize: 22,
                                padding: EdgeInsets.zero,
                                onPressed: onClose,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: BodockSurfaceTokens.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!isMinimized)
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(child: body),
                      if (onResizeDrag != null && !isMaximized)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.resizeDownRight,
                            child: GestureDetector(
                              key: const Key('bodock_window_resize_handle'),
                              behavior: HitTestBehavior.opaque,
                              onPanUpdate: (d) {
                                final resize = onResizeDrag;
                                if (resize != null) resize(d.delta);
                              },
                              child: SizedBox(
                                width: resizeHandleSize,
                                height: resizeHandleSize,
                                child: const Icon(
                                  Icons.south_east_rounded,
                                  size: 11,
                                  color: BodockSurfaceTokens.accent,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopModuleWindowOverlay extends StatefulWidget {
  const _DesktopModuleWindowOverlay({
    required this.manager,
    required this.module,
    required this.params,
    required this.onClose,
  });

  final BodockModuleManager manager;
  final BodockModuleManifest module;
  final Map<String, dynamic> params;
  final VoidCallback onClose;

  @override
  State<_DesktopModuleWindowOverlay> createState() =>
      _DesktopModuleWindowOverlayState();
}

class _DesktopModuleWindowOverlayState
    extends State<_DesktopModuleWindowOverlay> {
  static const String _geometryPrefKey = 'bodock_module_window_geometry_v1';
  static const double _minWidth = 720;
  static const double _minHeight = 480;

  Size? _windowSize;
  Offset? _windowOffset;
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadGeometry());
  }

  double? _parseFiniteDouble(Object? value) {
    if (value is! num) return null;
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }

  Future<void> _loadGeometry() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_geometryPrefKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await prefs.remove(_geometryPrefKey);
        return;
      }
      final w = _parseFiniteDouble(decoded['width']);
      final h = _parseFiniteDouble(decoded['height']);
      final left = _parseFiniteDouble(decoded['left']);
      final top = _parseFiniteDouble(decoded['top']);
      if (w == null || h == null || w <= 0 || h <= 0) {
        await prefs.remove(_geometryPrefKey);
        return;
      }
      if (!mounted) return;
      setState(() {
        _windowSize = Size(w, h);
        if (left != null && top != null) {
          _windowOffset = Offset(left, top);
        }
      });
    } on FormatException catch (err) {
      debugPrint('[BodockModuleLauncher] invalid geometry JSON: $err');
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_geometryPrefKey);
      } catch (removeErr) {
        debugPrint('[BodockModuleLauncher] remove invalid geometry failed: $removeErr');
      }
    } catch (err) {
      debugPrint('[BodockModuleLauncher] loadGeometry failed: $err');
    }
  }

  Future<void> _saveGeometry({Size? sizeOverride, Offset? offsetOverride}) async {
    final size = sizeOverride ?? _windowSize;
    final offset = offsetOverride ?? _windowOffset;
    if (size == null ||
        !size.width.isFinite ||
        !size.height.isFinite ||
        size.width <= 0 ||
        size.height <= 0) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, double>{
        'width': size.width,
        'height': size.height,
        if (offset != null && offset.dx.isFinite && offset.dy.isFinite) ...{
          'left': offset.dx,
          'top': offset.dy,
        },
      };
      await prefs.setString(_geometryPrefKey, jsonEncode(payload));
    } catch (err) {
      debugPrint('[BodockModuleLauncher] saveGeometry failed: $err');
    }
  }

  Size _defaultSizeFor(Size viewport) {
    final maxW = viewport.width * 0.9;
    final maxH = viewport.height * 0.9;
    final targetW = math.min(1280.0, viewport.width * 0.82);
    final targetH = math.min(860.0, viewport.height * 0.82);
    final minW = math.min(_minWidth, maxW);
    final minH = math.min(_minHeight, maxH);
    return Size(
      targetW.clamp(minW, maxW),
      targetH.clamp(minH, maxH),
    );
  }

  Size _clampedSize(Size raw, Size viewport) {
    final safeViewW =
        viewport.width.isFinite && viewport.width > 0 ? viewport.width : 1280.0;
    final safeViewH =
        viewport.height.isFinite && viewport.height > 0 ? viewport.height : 800.0;
    final maxW = safeViewW * 0.9;
    final maxH = safeViewH * 0.9;
    final minW = math.min(_minWidth, maxW);
    final minH = math.min(_minHeight, maxH);
    final w = raw.width.isFinite && raw.width > 0 ? raw.width : maxW;
    final h = raw.height.isFinite && raw.height > 0 ? raw.height : maxH;
    return Size(
      w.clamp(minW, maxW),
      h.clamp(minH, maxH),
    );
  }

  Offset _clampedOffset(Offset raw, Size size, Size viewport) {
    final maxX = math.max(0.0, viewport.width - size.width);
    final maxY = math.max(0.0, viewport.height - size.height);
    final dx = raw.dx.isFinite ? raw.dx : 0.0;
    final dy = raw.dy.isFinite ? raw.dy : 0.0;
    return Offset(
      dx.clamp(0.0, maxX),
      dy.clamp(0.0, maxY),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final usableSize = Size(
      math.max(0.0, viewport.width - pad.left - pad.right),
      math.max(0.0, viewport.height - pad.top - pad.bottom),
    );
    final size = _maximized
        ? usableSize
        : _clampedSize(_windowSize ?? _defaultSizeFor(usableSize), usableSize);
    final centered = Offset(
      pad.left + math.max(0.0, (usableSize.width - size.width) / 2),
      pad.top + math.max(0.0, (usableSize.height - size.height) / 2),
    );
    final rawOffset = _maximized
        ? Offset(pad.left, pad.top)
        : (_windowOffset ?? centered);
    final offset = _maximized
        ? rawOffset
        : Offset(
            rawOffset.dx.clamp(pad.left, math.max(pad.left, viewport.width - pad.right - size.width)),
            rawOffset.dy.clamp(pad.top, math.max(pad.top, viewport.height - pad.bottom - size.height)),
          );

    final displayTitle = bodockDisplayName(
      widget.module.id,
      fallback: widget.module.name,
    );

    void handleOverlayEscape() {
      if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      widget.onClose();
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): handleOverlayEscape,
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            handleOverlayEscape();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black54),
              Positioned(
                left: offset.dx,
                top: offset.dy,
                width: size.width,
                height: size.height,
                child: BodockModuleWindow(
                  moduleId: widget.module.id,
                  title: displayTitle,
                  subtitle: widget.module.description.isNotEmpty
                      ? widget.module.description
                      : null,
                  isMaximized: _maximized,
                  headerHeight: 56,
                  closeButtonSize: 56,
                  resizeHandleSize: 12,
                  onClose: widget.onClose,
                  onToggleMaximize: () => setState(() {
                    _maximized = !_maximized;
                  }),
                  onHeaderDrag: _maximized
                      ? null
                      : (delta) {
                          final nextOffset = _clampedOffset(
                            offset + delta,
                            size,
                            viewport,
                          );
                          setState(() {
                            _windowSize = size;
                            _windowOffset = nextOffset;
                          });
                          unawaited(_saveGeometry(
                            sizeOverride: size,
                            offsetOverride: nextOffset,
                          ));
                        },
                  onResizeDrag: _maximized
                      ? null
                      : (delta) {
                          setState(() {
                            final next = _clampedSize(
                              Size(size.width + delta.dx, size.height + delta.dy),
                              viewport,
                            );
                            _windowSize = next;
                            _windowOffset = _clampedOffset(
                              offset,
                              next,
                              viewport,
                            );
                          });
                          unawaited(_saveGeometry());
                        },
                  body: ScaffoldMessenger(
                    child: Scaffold(
                      backgroundColor: BodockSurfaceTokens.bg,
                      body: BodockModuleView(
                        manager: widget.manager,
                        module: widget.module,
                        initialParams: widget.params,
                        hideHeader: true,
                        onClose: widget.onClose,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Glassmorphic centered popup modal exclusively for modules that explicitly
/// declare `presentation: "modal"`.
/// Automatically falls back to full-screen navigation on narrow screens (< 600px).
abstract final class BodockPopupModal {
  static Future<T?> show<T>(
    BuildContext context, {
    required Widget child,
    double maxWidth = 1280,
    double maxHeight = 900,
    bool barrierDismissible = true,
    VoidCallback? onPopOutFloating,
  }) {
    final screenSize = MediaQuery.sizeOf(context);
    if (screenSize.width < 600) {
      return Navigator.of(context, rootNavigator: true).push<T>(
        MaterialPageRoute<T>(
          builder: (_) => child,
        ),
      );
    }

    return showGeneralDialog<T>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: barrierDismissible,
      barrierLabel:
          Localizations.of<MaterialLocalizations>(context, MaterialLocalizations)
                  ?.modalBarrierDismissLabel ??
              '닫기',
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: bodockMotionDuration(context, const Duration(milliseconds: 180)),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(dialogContext);
        final resolvedWidth = maxWidth.clamp(
          320.0,
          (size.width - 32).clamp(320.0, double.infinity),
        );
        final resolvedHeight = maxHeight.clamp(
          320.0,
          (size.height - 40).clamp(320.0, double.infinity),
        );

        return SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: resolvedWidth,
                  maxHeight: resolvedHeight,
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                      child: Container(
                        decoration: BoxDecoration(
                          color: BodockColors.surface.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: BodockColors.cyan.withValues(alpha: 0.25),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.48),
                              blurRadius: 36,
                              offset: const Offset(0, 18),
                            ),
                            BoxShadow(
                              color: BodockColors.cyan.withValues(alpha: 0.08),
                              blurRadius: 24,
                              spreadRadius: -4,
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(23),
                          child: Column(
                            children: [
                              Container(
                                key: const Key('bodock_modal_header'),
                                height: 57,
                                padding: const EdgeInsets.only(left: 16, right: 8),
                                decoration: const BoxDecoration(
                                  color: BodockColors.surface,
                                  border: Border(
                                    bottom: BorderSide(
                                      color: BodockColors.border,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Spacer(),
                                    if (onPopOutFloating != null) ...[
                                      Tooltip(
                                        message: '플로팅 위젯 모드로 전환',
                                        child: Material(
                                          color: BodockColors.elevated,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: InkWell(
                                            key: const Key(
                                              'bodock_modal_float_toggle',
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            onTap: () {
                                              Navigator.of(dialogContext).pop();
                                              onPopOutFloating();
                                            },
                                            child: const Padding(
                                              padding: EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 7,
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons
                                                        .picture_in_picture_alt_rounded,
                                                    size: 15,
                                                    color: BodockColors.cyan,
                                                  ),
                                                  SizedBox(width: 4),
                                                  Text(
                                                    '플로팅',
                                                    style: TextStyle(
                                                      color: BodockColors.cyan,
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    SizedBox(
                                      width: 56,
                                      height: 56,
                                      child: Tooltip(
                                        message: '닫기',
                                        child: Material(
                                          color: BodockColors.elevated,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: InkWell(
                                            key: const Key(
                                              'bodock_modal_close_button',
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            onTap: () => Navigator.of(
                                              dialogContext,
                                            ).pop(),
                                            child: const Center(
                                              child: Icon(
                                                Icons.close_rounded,
                                                size: 20,
                                                color:
                                                    BodockColors.textPrimary,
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
                                  key: const Key('bodock_modal_content'),
                                  child: child,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder:
          (dialogContext, animation, secondaryAnimation, modalChild) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: modalChild,
          ),
        );
      },
    );
  }
}

/// Shared launcher dispatching Bodock modules to [BodockPopupModal],
/// [BodockFloatingWindowController], or full-screen [MaterialPageRoute].
abstract final class BodockModuleLauncher {
  /// Canonicalizes legacy duplicate module IDs via [BodockModuleIds.canonicalize]
  /// (preserving the `mod-board-tools` -> `mod-pendock` compatibility rule).
  static String normalizeModuleId(String rawId) {
    final trimmed = rawId.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed == 'mod-board-tools') return 'mod-pendock';
    return BodockModuleIds.canonicalize(trimmed);
  }

  @visibleForTesting
  static BodockWindowMode Function()? windowModeOverrideForTest;

  @visibleForTesting
  static bool Function({
    required String moduleId,
    required String title,
    required bool isSystemModule,
    VoidCallback? onClosed,
  })? webPopupOpenerOverrideForTest;

  static Future<bool> openById(
    BuildContext context,
    BodockModuleManager manager,
    String moduleId, {
    Map<String, dynamic> params = const {},
    required VoidCallback onOpenStore,
    bool forceFullScreen = false,
    bool openAsFloating = false,
    BodockModuleManifest? fallbackModule,
  }) async {
    final canonicalId = normalizeModuleId(moduleId);
    final isStore = canonicalId == 'store' || canonicalId == 'sys-store';

    final module = manager.findModuleById(canonicalId) ??
        manager.findModuleById(moduleId.trim()) ??
        fallbackModule ??
        (isStore
            ? BodockModuleManifest(
                id: 'sys-store',
                name: 'Bodock 스토어',
                version: BodockModuleManager.kBodockAppVersion,
                layer: BodockLayer.sysmod,
                entry: 'logic.js',
              )
            : null);

    if (module == null) {
      debugPrint(
        '[BodockModuleLauncher] openById: module not found for '
        '"$moduleId" (canonical="$canonicalId")',
      );
      if (context.mounted) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.showSnackBar(
          SnackBar(
            content: Text('모듈($canonicalId)이 설치되어 있지 않습니다. 스토어에서 설치해 주세요.'),
            backgroundColor: BodockColors.elevated,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      onOpenStore();
      return false;
    }

    await open(
      context,
      manager,
      module,
      params: params,
      onOpenStore: onOpenStore,
      forceFullScreen: forceFullScreen,
      openAsFloating: openAsFloating,
    );
    return true;
  }

  static Future<void> open(
    BuildContext context,
    BodockModuleManager manager,
    BodockModuleManifest module, {
    Map<String, dynamic> params = const {},
    required VoidCallback onOpenStore,
    bool forceFullScreen = false,
    bool openAsFloating = false,
  }) async {
    final canonicalId = normalizeModuleId(module.id);

    var targetModule =
        canonicalId == module.id ? module : (manager.findModuleById(canonicalId) ?? module);
    var resolvedParams = Map<String, dynamic>.from(params);

    if (targetModule.isUrlOnly) {
      resolvedParams = <String, dynamic>{
        ...resolvedParams,
        'url': resolvedParams['url'] ?? targetModule.url,
        'title': resolvedParams['title'] ?? targetModule.name,
        'moduleId': resolvedParams['moduleId'] ?? targetModule.id,
      };
      targetModule = manager.findModuleById('second-layer') ??
          BodockModuleManifest(
            id: 'second-layer',
            name: targetModule.name,
            version: kBodockAppVersion,
            layer: BodockLayer.sysmod,
            entry: 'logic.js',
          );
    }

    final floatingController = BodockFloatingWindowScope.maybeOf(context);
    if (openAsFloating && floatingController != null) {
      floatingController.openFloating(
        module: targetModule,
        params: resolvedParams,
      );
      return;
    }

    final windowMode = forceFullScreen
        ? BodockWindowMode.fullscreen
        : (windowModeOverrideForTest?.call() ?? resolveBodockWindowMode());

    if (windowMode == BodockWindowMode.webPopupWindow) {
      final isSysModule = targetModule.layer == BodockLayer.sysmod &&
          canonicalId != 'store' &&
          canonicalId != 'sys-store' &&
          !bodockIsNativeIntegratedModule(targetModule.id) &&
          !bodockIsNativeIntegratedModule(canonicalId);
      final displayTitle = bodockDisplayName(
        targetModule.id,
        fallback: targetModule.name,
      );
      final isAssessmentPopup =
          canonicalId == 'assessment' ||
          canonicalId == 'taskdock' ||
          targetModule.id == 'mod-assessment';
      final isMemoPopup =
          canonicalId == 'memo' || targetModule.id == 'mod-memo';
      final isCloudPopup =
          canonicalId == 'cloud' ||
          canonicalId == 'clouddock' ||
          targetModule.id == 'mod-cloud';
      // Must be called synchronously before any await to avoid popup blockers.
      final popupOpener =
          webPopupOpenerOverrideForTest ?? bodockWebOpenModulePopup;
      final opened = popupOpener(
        moduleId: canonicalId,
        title: displayTitle,
        isSystemModule: isSysModule,
        onClosed: isAssessmentPopup
            ? () => unawaited(
                  manager.reloadClassroomTasksFromStorage(syncRemote: true),
                )
            : (isMemoPopup
                ? () => unawaited(manager.reloadMemoStorageAndNotify())
                : (isCloudPopup
                    ? () => unawaited(manager.reloadCloudSessionFromStorage())
                    : null)),
      );
      if (opened) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('팝업이 차단되어 인앱 창으로 열었습니다'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }

    if (windowMode == BodockWindowMode.desktopWindow) {
      final displayTitle = bodockDisplayName(
        targetModule.id,
        fallback: targetModule.name,
      );
      BodockNativeWindowLaunchResult nativeResult;
      try {
        nativeResult = await BodockNativeWindowLauncher.launch(
          moduleId: canonicalId,
          role: manager.userRole,
          bare: true,
          title: displayTitle,
          url: resolvedParams['url']?.toString(),
        );
      } catch (e, st) {
        debugPrint(
          '[BodockModuleLauncher] OS 서브 창 실행 예외(module=$canonicalId): $e\n$st',
        );
        nativeResult = BodockNativeWindowLaunchResult(
          launched: false,
          error: e.toString(),
        );
      }
      if (nativeResult.launched) {
        debugPrint(
          '[BodockModuleLauncher] OS 서브 창 실행 성공: '
          'module=$canonicalId, pid=${nativeResult.pid}, args=${nativeResult.args}',
        );
        return;
      }
      debugPrint(
        '[BodockModuleLauncher] OS 서브 창 실행 실패(module=$canonicalId, '
        'error=${nativeResult.error ?? 'unknown'}), 인앱 창으로 폴백합니다.',
      );
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('별도 OS 창을 열지 못해 인앱 창으로 열었습니다'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      if (!context.mounted) return;
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierLabel: '모듈 창',
        barrierColor: Colors.transparent,
        transitionDuration: bodockMotionDuration(context, const Duration(milliseconds: 140)),
        pageBuilder: (dialogCtx, _, _) => _DesktopModuleWindowOverlay(
          manager: manager,
          module: targetModule,
          params: resolvedParams,
          onClose: () {
            final nav = Navigator.of(dialogCtx, rootNavigator: true);
            if (nav.canPop()) nav.pop();
          },
        ),
      );
      return;
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final useModal = !forceFullScreen &&
        targetModule.presentationMode == BodockPresentationMode.modal &&
        screenWidth >= 600;

    if (useModal) {
      await BodockPopupModal.show<void>(
        context,
        onPopOutFloating: floatingController == null
            ? null
            : () => floatingController.openFloating(
                  module: targetModule,
                  params: resolvedParams,
                ),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: BodockModuleView(
            manager: manager,
            module: targetModule,
            initialParams: resolvedParams,
            hideHeader: true,
            onClose: () {
              if (context.mounted) {
                Navigator.of(context, rootNavigator: true).maybePop();
              }
            },
          ),
        ),
      );
      return;
    }

    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) {
          void closeRoute() {
            final nav = Navigator.of(routeContext, rootNavigator: true);
            if (nav.canPop()) nav.pop();
          }

          final displayTitle = bodockDisplayName(
            targetModule.id,
            fallback: targetModule.name,
          );
          final subtitle = targetModule.description.isNotEmpty
              ? targetModule.description
              : 'Bodock 모듈';

          void handleRouteEscape() {
            if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return;
            final route = ModalRoute.of(routeContext);
            if (route != null && !route.isCurrent) return;
            closeRoute();
          }

          return CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.escape):
                  handleRouteEscape,
            },
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  handleRouteEscape();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Scaffold(
                backgroundColor: BodockSurfaceTokens.bg,
                body: SafeArea(
                  child: Column(
                    children: [
                      if (!kIsWeb)
                        BodockCustomTitleBar(
                          title: displayTitle,
                          subtitle: subtitle,
                          leading: BodockPluginLogo(
                            moduleId: targetModule.id,
                            size: 22,
                          ),
                          showMaximize: false,
                          onClose: closeRoute,
                        ),
                      Expanded(
                        child: BodockModuleView(
                          manager: manager,
                          module: targetModule,
                          initialParams: resolvedParams,
                          hideHeader: true,
                          onClose: closeRoute,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
