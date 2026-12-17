import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/bodock_module.dart';
import '../oobe/bodock_brand_identity.dart';
import '../oobe/bodock_oobe_bridge.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_module_view.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_oobe_fallback.dart';

/// Probe callback verifying that a remote web OOBE endpoint responds with 2xx/3xx.
typedef BodockOobeUrlProber = Future<bool> Function(Uri url);

/// Minimal Layer 0 bootstrap host:
///
/// 1. Loads brand identity from `hosting/bodock/brand/identity.json` (with
///    built-in offline fallback).
/// 2. Looks up the `oobe` system module (`https://oobe.sys.mod.bodock.753210.xyz`)
///    in the registry.
/// 3. Immediately enters [BodockOobeFallback] without mounting any iframe if
///    `oobe` is missing, marked `pending: true`, unreachable, returns HTTP 4xx/5xx,
///    or times out.
/// 4. When mounting `oobe`, separates the fallback/close bar from
///    [BodockModuleView] in a `Column` so platform views (`HtmlElementView`)
///    never intercept clicks on the fallback button.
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
  BodockModuleManifest? _oobeModule;
  bool _probing = true;
  bool _useFallback = false;

  bool get _isWeb => widget.isWebOverride ?? kIsWeb;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  static Future<bool> _defaultProbeWebUrl(Uri url) async {
    try {
      final resp = await http.get(url).timeout(const Duration(seconds: 5));
      return resp.statusCode >= 200 && resp.statusCode < 400;
    } catch (_) {
      return false;
    }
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

    final brand = widget.brandIdentityOverride ??
        await BodockBrandIdentity.loadFromRemote(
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

    BodockModuleManifest? oobeMod = widget.oobeModuleOverride;
    if (oobeMod == null) {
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
    }

    if (!mounted) return;

    // Never mount or probe an OOBE module that is missing or marked `pending: true`.
    if (oobeMod == null || oobeMod.isPending) {
      setState(() {
        _brand = brand;
        _oobeModule = null;
        _probing = false;
        _useFallback = true;
      });
      return;
    }

    final rt = widget.manager.evcRuntime;
    final hasInstalledBdm =
        rt != null && rt.resolveInstalledModuleId(brand.oobeModuleId) != null;
    final rawWebUrl = oobeMod.webUrl?.trim() ?? '';
    final hasWebModule =
        oobeMod.layer == BodockLayer.sysmod && rawWebUrl.isNotEmpty;

    var canMountOobe = hasInstalledBdm;
    if (!canMountOobe && _isWeb && hasWebModule) {
      final probeUri = Uri.tryParse(oobeMod.resolveWebModuleUrl());
      if (probeUri != null) {
        final prober = widget.oobeUrlProber ?? _defaultProbeWebUrl;
        try {
          canMountOobe = await prober(probeUri).timeout(
            const Duration(seconds: 6),
            onTimeout: () => false,
          );
        } catch (_) {
          canMountOobe = false;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _brand = brand;
      _oobeModule = canMountOobe ? oobeMod : null;
      _probing = false;
      _useFallback = !canMountOobe;
    });
  }

  void _enterFallback() {
    if (!mounted) return;
    setState(() {
      _oobeModule = null;
      _useFallback = true;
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
      // Strictly separate the fallback action bar from BodockModuleView in a
      // Column so a web HtmlElementView iframe can never overlap or swallow
      // pointer events targeting the fallback button.
      return ColoredBox(
        color: _brand.backgroundColor,
        child: SafeArea(
          child: Column(
            children: [
              Container(
                key: const Key('bodock_oobe_host_bar'),
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: const BoxDecoration(
                  color: BodockSurfaceTokens.surface,
                  border: Border(
                    bottom: BorderSide(color: BodockSurfaceTokens.outline),
                  ),
                ),
                child: Row(
                  children: [
                    Text(
                      _brand.appName,
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      key: const Key('bodock_oobe_fallback_button'),
                      style: TextButton.styleFrom(
                        backgroundColor: BodockSurfaceTokens.accentSoft,
                        foregroundColor: BodockSurfaceTokens.textPrimary,
                        side: const BorderSide(
                          color: BodockSurfaceTokens.outline,
                        ),
                      ),
                      onPressed: _enterFallback,
                      icon: const Icon(Icons.offline_bolt_outlined, size: 16),
                      label: const Text('기본 설정 화면으로'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: BodockModuleView(
                  key: const Key('bodock_oobe_module_view'),
                  manager: widget.manager,
                  module: _oobeModule!,
                  hideHeader: true,
                  onClose: _enterFallback,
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
