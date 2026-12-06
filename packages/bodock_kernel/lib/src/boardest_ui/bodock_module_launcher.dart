import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_rfw_view.dart';
import '../theme/bodock_design_system.dart';

/// Glassmorphic centered popup modal for compact Bo-dock modules.
/// Automatically falls back to full-screen navigation on narrow screens (< 600px).
abstract final class BodockPopupModal {
  static Future<T?> show<T>(
    BuildContext context, {
    required Widget child,
    double maxWidth = 860,
    double maxHeight = 700,
    bool barrierDismissible = true,
  }) {
    final screenSize = MediaQuery.sizeOf(context);
    if (screenSize.width < 600) {
      return Navigator.of(context).push<T>(
        MaterialPageRoute<T>(
          builder: (_) => child,
        ),
      );
    }

    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final size = MediaQuery.sizeOf(dialogContext);
        final resolvedWidth =
            maxWidth.clamp(320.0, (size.width - 32).clamp(320.0, double.infinity));
        final resolvedHeight =
            maxHeight.clamp(320.0, (size.height - 40).clamp(320.0, double.infinity));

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
                          child: child,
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
      transitionBuilder: (dialogContext, animation, secondaryAnimation, modalChild) {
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

/// Shared launcher dispatching Bo-dock modules to either [BodockPopupModal]
/// or full-screen [MaterialPageRoute] based on [BodockModuleManifest.presentationMode].
abstract final class BodockModuleLauncher {
  static Future<void> openById(
    BuildContext context,
    BodockModuleManager manager,
    String moduleId, {
    Map<String, dynamic> params = const {},
    required VoidCallback onOpenStore,
    bool forceFullScreen = false,
  }) async {
    if (moduleId == 'sys-store') {
      onOpenStore();
      return;
    }

    BodockModuleManifest? module = manager.installedModules
        .where((m) => m.id == moduleId)
        .firstOrNull;

    if (module == null && moduleId == 'second-layer') {
      module = manager.allCatalogModules
              .where((m) => m.id == 'second-layer')
              .firstOrNull ??
          const BodockModuleManifest(
            id: 'second-layer',
            name: '웹 뷰어',
            version: '1.0.0',
            layer: BodockLayer.sysmod,
            entry: 'logic.js',
          );
    }

    if (module == null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(
        SnackBar(
          content: Text('모듈($moduleId)이 설치되어 있지 않습니다. 스토어에서 설치해 주세요.'),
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
    );
  }

  static Future<void> open(
    BuildContext context,
    BodockModuleManager manager,
    BodockModuleManifest module, {
    Map<String, dynamic> params = const {},
    required VoidCallback onOpenStore,
    bool forceFullScreen = false,
  }) async {
    if (module.id == 'sys-store') {
      onOpenStore();
      return;
    }

    var targetModule = module;
    var resolvedParams = Map<String, dynamic>.from(params);

    if (module.isUrlOnly) {
      resolvedParams = <String, dynamic>{
        ...resolvedParams,
        'url': resolvedParams['url'] ?? module.url,
        'title': resolvedParams['title'] ?? module.name,
        'moduleId': resolvedParams['moduleId'] ?? module.id,
      };
      targetModule = manager.installedModules
              .where((m) => m.id == 'second-layer')
              .firstOrNull ??
          manager.allCatalogModules
              .where((m) => m.id == 'second-layer')
              .firstOrNull ??
          BodockModuleManifest(
            id: 'second-layer',
            name: module.name,
            version: '1.0.0',
            layer: BodockLayer.sysmod,
            entry: 'logic.js',
          );
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final useModal = !forceFullScreen &&
        targetModule.presentationMode == BodockPresentationMode.modal &&
        screenWidth >= 600;

    if (useModal) {
      await BodockPopupModal.show<void>(
        context,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: BodockRfwView(
            manager: manager,
            module: targetModule,
            initialParams: resolvedParams,
          ),
        ),
      );
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: BodockColors.background,
          body: BodockRfwView(
            manager: manager,
            module: targetModule,
            initialParams: resolvedParams,
          ),
        ),
      ),
    );
  }
}
