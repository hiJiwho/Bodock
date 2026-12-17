import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../oobe/bodock_brand_identity.dart';
import '../oobe/bodock_oobe_bridge.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_module_view.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_oobe_fallback.dart';

/// Minimal Layer 0 bootstrap host:
///
/// 1. Loads brand identity from `hosting/bodock/brand/identity.json` (with
///    built-in offline fallback).
/// 2. Looks up the `oobe` system module (`https://oobe.sys.mod.bodock.753210.xyz`)
///    in the registry and mounts it via [BodockModuleView] when available.
/// 3. Falls back cleanly to [BodockOobeFallback] if the module is missing,
///    offline, or fails to load.
class BodockBootstrapHost extends StatefulWidget {
  const BodockBootstrapHost({
    super.key,
    required this.manager,
    required this.presetId,
    required this.title,
    required this.onReady,
    this.preferFallback = false,
  });

  final BodockModuleManager manager;
  final String presetId;
  final String title;
  final VoidCallback onReady;
  final bool preferFallback;

  @override
  State<BodockBootstrapHost> createState() => _BodockBootstrapHostState();
}

class _BodockBootstrapHostState extends State<BodockBootstrapHost> {
  BodockBrandIdentity _brand = BodockBrandIdentity.defaultIdentity;
  BodockModuleManifest? _oobeModule;
  bool _probing = true;
  bool _useFallback = false;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    try {
      await widget.manager.loadLocalState();
    } catch (_) {}

    // Fast boot: if OOBE is already done and required system modules exist,
    // delegate directly to BodockOobeFallback which runs the silent 5s sync.
    if (widget.manager.oobeCompleted &&
        widget.manager.hasAllRequiredSystemModules) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _useFallback = true;
      });
      return;
    }

    final brand = await BodockBrandIdentity.loadFromRemote(
      timeout: const Duration(seconds: 2),
    );
    if (!mounted) return;

    // Wire system-tier OOBE IPC bridge onto rootBridge when available.
    final rootBridge = (widget.manager.evcRuntime)?.bridge;
    if (rootBridge != null) {
      try {
        BodockKernelOobeBridge(
          manager: widget.manager,
          brandIdentity: brand,
        ).registerOn(rootBridge);
      } catch (_) {}
    }

    if (widget.preferFallback || widget.manager.oobeCompleted) {
      setState(() {
        _brand = brand;
        _probing = false;
        _useFallback = true;
      });
      return;
    }

    BodockModuleManifest? oobeMod;
    try {
      oobeMod = widget.manager.findModuleById(brand.oobeModuleId);
      if (oobeMod == null) {
        await widget.manager
            .fetchRegistry(force: false)
            .timeout(const Duration(seconds: 3));
        oobeMod = widget.manager.findModuleById(brand.oobeModuleId);
      }
    } catch (_) {
      oobeMod = null;
    }

    if (!mounted) return;

    final rt = widget.manager.evcRuntime;
    final hasInstalledBdm =
        rt != null && rt.resolveInstalledModuleId(brand.oobeModuleId) != null;
    final hasWebModule = oobeMod != null &&
        oobeMod.layer == BodockLayer.sysmod &&
        (oobeMod.webUrl?.trim().isNotEmpty ?? false);

    // Mount the `oobe` system module only if we can actually run it
    // (installed .BDM on native, or web module iframe on web). Otherwise
    // immediately present the offline-safe minimal fallback.
    final canMountOobe = oobeMod != null && (hasInstalledBdm || (kIsWeb && hasWebModule));

    setState(() {
      _brand = brand;
      _oobeModule = oobeMod;
      _probing = false;
      _useFallback = !canMountOobe;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_probing) {
      return ColoredBox(
        color: _brand.backgroundColor,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(
                strokeWidth: 2.5,
                color: _brand.accentColor,
              ),
              const SizedBox(height: 14),
              Text(
                '${_brand.appName} 시작 중…',
                style: const TextStyle(
                  color: BodockSurfaceTokens.textSecondary,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!_useFallback && _oobeModule != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          BodockModuleView(
            manager: widget.manager,
            module: _oobeModule!,
            hideHeader: true,
            onClose: () {
              if (mounted) {
                setState(() => _useFallback = true);
              }
            },
          ),
          Positioned(
            right: 16,
            bottom: 16,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                backgroundColor: BodockSurfaceTokens.surface.withValues(alpha: 0.9),
                foregroundColor: BodockSurfaceTokens.textSecondary,
                side: const BorderSide(color: BodockSurfaceTokens.outline),
              ),
              onPressed: () {
                if (mounted) {
                  setState(() => _useFallback = true);
                }
              },
              icon: const Icon(Icons.offline_bolt_outlined, size: 16),
              label: const Text('기본 설정 화면으로'),
            ),
          ),
        ],
      );
    }

    final effectiveTitle =
        widget.title.trim().isNotEmpty ? widget.title : _brand.appName;
    return BodockOobeFallback(
      manager: widget.manager,
      presetId: widget.presetId,
      title: effectiveTitle,
      brandIdentity: _brand,
      onReady: widget.onReady,
    );
  }
}
