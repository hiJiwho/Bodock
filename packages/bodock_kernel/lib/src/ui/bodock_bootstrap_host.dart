import 'dart:async';

import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../oobe/bodock_brand_identity.dart';
import '../oobe/bodock_oobe_bridge.dart';
import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_oobe_fallback.dart';

/// Retained for API backward compatibility; OOBE runs natively in Flutter only
/// and no longer probes remote `oobe.sys.mod.bodock.753210.xyz` URLs.
typedef BodockOobeUrlProber = Future<bool> Function(Uri url);

/// Minimal Layer 0 bootstrap host:
///
/// 1. Loads local state and brand identity from `hosting/bodock/brand/identity.json`
///    (with built-in offline fallback).
/// 2. Wires the system-tier [BodockKernelOobeBridge] onto `rootBridge` when available.
/// 3. Always renders OOBE natively in Flutter via [BodockOobeFallback] without
///    probing or mounting any remote `oobe.sys.mod.bodock.753210.xyz` iframe.
class BodockBootstrapHost extends StatefulWidget {
  const BodockBootstrapHost({
    super.key,
    required this.manager,
    required this.presetId,
    required this.title,
    required this.onReady,
    this.preferFallback = false,
    this.oobeUrlProber,
    @visibleForTesting this.isWebOverride,
    @visibleForTesting this.oobeModuleOverride,
    @visibleForTesting this.brandIdentityOverride,
  });

  final BodockModuleManager manager;
  final String presetId;
  final String title;
  final VoidCallback onReady;
  final bool preferFallback;
  final BodockOobeUrlProber? oobeUrlProber;
  final bool? isWebOverride;
  final BodockModuleManifest? oobeModuleOverride;
  final BodockBrandIdentity? brandIdentityOverride;

  @override
  State<BodockBootstrapHost> createState() => _BodockBootstrapHostState();
}

class _BodockBootstrapHostState extends State<BodockBootstrapHost> {
  BodockBrandIdentity _brand = BodockBrandIdentity.defaultIdentity;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    final brand = widget.brandIdentityOverride ??
        await BodockBrandIdentity.loadFromRemote(
          timeout: const Duration(seconds: 2),
        );
    if (!mounted) return;

    final rootBridge = widget.manager.evcRuntime?.bridge;
    if (rootBridge != null) {
      try {
        BodockKernelOobeBridge(
          manager: widget.manager,
          brandIdentity: brand,
        ).registerOn(rootBridge);
      } catch (err) {
        debugPrint('[BodockBootstrapHost] suppressed error: $err');
      }
    }

    if (!mounted) return;
    setState(() {
      _brand = brand;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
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
