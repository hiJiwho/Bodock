import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../evc/bodock_bdm_spec.dart';
import '../models/bodock_module.dart';
import '../runtime/bodock_kernel_update_service.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_module_view.dart';
import '../theme/bodock_design_system.dart';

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
/// over the Bo-dock launcher workspace.
class BodockFloatingWindowController extends ChangeNotifier {
  final List<BodockFloatingWindowEntry> _windows = [];

  List<BodockFloatingWindowEntry> get windows => List.unmodifiable(_windows);

  bool get hasWindows => _windows.isNotEmpty;

  void openFloating({
    required BodockModuleManifest module,
    Map<String, dynamic> params = const {},
    Size initialSize = const Size(520, 440),
  }) {
    final existingIdx = _windows.indexWhere((w) => w.module.id == module.id);
    if (existingIdx >= 0) {
      final existing = _windows.removeAt(existingIdx);
      existing.minimized = false;
      _windows.add(existing);
      notifyListeners();
      return;
    }

    final cascade = (_windows.length % 5) * 28.0;
    _windows.add(
      BodockFloatingWindowEntry(
        id: '${module.id}_${DateTime.now().microsecondsSinceEpoch}',
        module: module,
        params: Map<String, dynamic>.from(params),
        offset: Offset(64 + cascade, 64 + cascade),
        size: initialSize,
      ),
    );
    notifyListeners();
  }

  void bringToFront(String id) {
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0 || idx == _windows.length - 1) return;
    final entry = _windows.removeAt(idx);
    _windows.add(entry);
    notifyListeners();
  }

  void moveWindow(String id, Offset delta, Size viewport) {
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    final entry = _windows[idx];
    final maxX = (viewport.width - 140).clamp(0.0, double.infinity);
    final maxY = (viewport.height - 64).clamp(0.0, double.infinity);
    entry.offset = Offset(
      (entry.offset.dx + delta.dx).clamp(0.0, maxX),
      (entry.offset.dy + delta.dy).clamp(0.0, maxY),
    );
    notifyListeners();
  }

  void resizeWindow(String id, Offset delta, Size viewport) {
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    final entry = _windows[idx];
    final nextW = (entry.size.width + delta.dx)
        .clamp(320.0, (viewport.width - 32).clamp(320.0, 1200.0));
    final nextH = (entry.size.height + delta.dy)
        .clamp(240.0, (viewport.height - 48).clamp(240.0, 900.0));
    entry.size = Size(nextW, nextH);
    notifyListeners();
  }

  void toggleMinimize(String id) {
    final idx = _windows.indexWhere((w) => w.id == id);
    if (idx < 0) return;
    _windows[idx].minimized = !_windows[idx].minimized;
    notifyListeners();
  }

  void closeWindow(String id) {
    _windows.removeWhere((w) => w.id == id);
    notifyListeners();
  }

  void closeAll() {
    if (_windows.isEmpty) return;
    _windows.clear();
    notifyListeners();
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
    final width = entry.minimized ? 260.0 : entry.size.width;
    final height = entry.minimized ? 46.0 : entry.size.height;

    return Positioned(
      left: entry.offset.dx.clamp(0.0, (viewport.width - 120).clamp(0.0, double.infinity)),
      top: entry.offset.dy.clamp(0.0, (viewport.height - 56).clamp(0.0, double.infinity)),
      width: width,
      height: height,
      child: GestureDetector(
        onTapDown: (_) => controller.bringToFront(entry.id),
        child: Material(
          type: MaterialType.transparency,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                decoration: BoxDecoration(
                  color: BodockColors.surface.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: BodockColors.cyan.withValues(alpha: 0.35),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.52),
                      blurRadius: 28,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) =>
                          controller.moveWindow(entry.id, d.delta, viewport),
                      child: Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: BodockColors.elevated.withValues(alpha: 0.92),
                          border: Border(
                            bottom: BorderSide(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            BodockPluginLogo(moduleId: entry.module.id, size: 22),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: entry.minimized ? '펼치기' : '최소화',
                              visualDensity: VisualDensity.compact,
                              iconSize: 16,
                              onPressed: () => controller.toggleMinimize(entry.id),
                              icon: Icon(
                                entry.minimized
                                    ? Icons.open_in_full_rounded
                                    : Icons.minimize_rounded,
                                color: BodockColors.cyan,
                              ),
                            ),
                            IconButton(
                              tooltip: '닫기',
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              onPressed: () => controller.closeWindow(entry.id),
                              icon: const Icon(
                                Icons.close_rounded,
                                color: BodockColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!entry.minimized)
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Scaffold(
                                backgroundColor: Colors.transparent,
                                body: BodockModuleView(
                                  manager: manager,
                                  module: entry.module,
                                  initialParams: entry.params,
                                  hideHeader: true,
                                ),
                              ),
                            ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onPanUpdate: (d) => controller.resizeWindow(
                                  entry.id,
                                  d.delta,
                                  viewport,
                                ),
                                child: const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    size: 14,
                                    color: BodockColors.cyan,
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
      transitionDuration: const Duration(milliseconds: 180),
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
                          child: Stack(
                            children: [
                              Positioned.fill(child: child),
                              if (onPopOutFloating != null)
                                Positioned(
                                  top: 10,
                                  right: 54,
                                  child: Tooltip(
                                    message: '플로팅 위젯 모드로 전환',
                                    child: Material(
                                      color: BodockColors.elevated
                                          .withValues(alpha: 0.88),
                                      borderRadius: BorderRadius.circular(10),
                                      child: InkWell(
                                        key: const Key(
                                          'bodock_modal_float_toggle',
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                        onTap: () {
                                          Navigator.of(dialogContext).pop();
                                          onPopOutFloating();
                                        },
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 6,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.picture_in_picture_alt_rounded,
                                                size: 15,
                                                color: BodockColors.cyan,
                                              ),
                                              SizedBox(width: 4),
                                              Text(
                                                '플로팅',
                                                style: TextStyle(
                                                  color: BodockColors.cyan,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                top: 10,
                                right: 10,
                                child: Tooltip(
                                  message: '닫기',
                                  child: Material(
                                    color: BodockColors.elevated
                                        .withValues(alpha: 0.88),
                                    borderRadius: BorderRadius.circular(10),
                                    child: InkWell(
                                      key: const Key(
                                        'bodock_modal_close_button',
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () =>
                                          Navigator.of(dialogContext).pop(),
                                      child: const Padding(
                                        padding: EdgeInsets.all(6),
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: BodockColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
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

/// Shared launcher dispatching Bo-dock modules to [BodockPopupModal],
/// [BodockFloatingWindowController], or full-screen [MaterialPageRoute].
abstract final class BodockModuleLauncher {
  /// Canonicalizes legacy duplicate module IDs via [BodockModuleIds.canonicalize]
  /// (preserving the `mod-board-tools` -> `mod-pendock` compatibility rule).
  static String normalizeModuleId(String rawId) {
    final trimmed = rawId.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed == 'mod-board-tools') return 'mod-pendock';
    return BodockModuleIds.canonicalize(trimmed);
  }

  static Future<void> openById(
    BuildContext context,
    BodockModuleManager manager,
    String moduleId, {
    Map<String, dynamic> params = const {},
    required VoidCallback onOpenStore,
    bool forceFullScreen = false,
    bool openAsFloating = false,
  }) async {
    final canonicalId = normalizeModuleId(moduleId);
    if (canonicalId == 'store' || canonicalId == 'sys-store') {
      onOpenStore();
      return;
    }

    final module = manager.findModuleById(canonicalId);

    if (module == null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(
        SnackBar(
          content: Text('모듈($canonicalId)이 설치되어 있지 않습니다. 스토어에서 설치해 주세요.'),
          backgroundColor: BodockColors.elevated,
          behavior: SnackBarBehavior.floating,
        ),
      );
      onOpenStore();
      return;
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
    if (canonicalId == 'store' || canonicalId == 'sys-store') {
      onOpenStore();
      return;
    }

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
            onClose: () => Navigator.of(context, rootNavigator: true).maybePop(),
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
              : 'Bo-dock 모듈';

          return CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.escape): closeRoute,
            },
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  closeRoute();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Scaffold(
                backgroundColor: BodockSurfaceTokens.bg,
                body: SafeArea(
                  child: Column(
                    children: [
                      Container(
                        height: 56,
                        padding: const EdgeInsets.only(left: 16, right: 4),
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
                            BodockPluginLogo(
                              moduleId: targetModule.id,
                              size: 32,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textPrimary,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textSecondary,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 56,
                              height: 56,
                              child: IconButton(
                                key: const Key('bodock_integrated_close_button'),
                                tooltip: '닫기 (Esc)',
                                iconSize: 22,
                                padding: EdgeInsets.zero,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: BodockSurfaceTokens.textPrimary,
                                ),
                                onPressed: closeRoute,
                              ),
                            ),
                          ],
                        ),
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
