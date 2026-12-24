import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../evc/bodock_ab_slot_store.dart';
import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) '../evc/bodock_evc_runtime_web.dart';
import '../evc/bodock_module_crypto.dart';
import '../evc/bodock_native_webview.dart';
import '../evc/bodock_root_bridge.dart';
import '../models/bodock_module.dart';
import '../syscalls/bodock_syscalls.dart';
import 'bodock_host_api.dart';
import 'bodock_standalone_host_api.dart';
import 'bodock_standalone_package.dart';
import 'bodock_standalone_policy.dart';

/// Result of mounting a `.BDM` package onto [BodockStandaloneHost].
class BodockStandaloneMountResult {
  const BodockStandaloneMountResult({
    required this.moduleId,
    required this.manifest,
    required this.modKind,
    required this.eligibility,
    required this.hostApi,
    required this.syscalls,
    required this.evcRuntime,
    this.webHtml,
    this.webUrl,
  });

  final String moduleId;
  final BodockModuleManifest manifest;
  final BodockModKind modKind;
  final BodockStandaloneEligibility eligibility;
  final BodockHostApi hostApi;
  final BodockSyscalls syscalls;
  final BodockEvcRuntime evcRuntime;
  final String? webHtml;
  final String? webUrl;

  bool get isWebModule => modKind == BodockModKind.web;
}

/// Self-contained Standalone Bo-dock Host Runtime that requires ONLY
/// `bodock_kernel` + a `.BDM` package (no Bo-dock Launcher, OOBE, Store,
/// Firebase RTDB, or Google Drive dependency).
class BodockStandaloneHost {
  BodockStandaloneHost({
    BodockHostApi? hostApi,
    BodockStandaloneHostConfig hostConfig = const BodockStandaloneHostConfig(),
    BodockAbSlotStore? abStore,
    this.masterKey,
    this.operatingMode = BodockOperatingMode.classroom,
  })  : _ownsHostApi = hostApi == null,
        hostApi = hostApi ?? BodockStandaloneHostApi(config: hostConfig),
        abStore = abStore ?? BodockAbSlotStore.web();

  final bool _ownsHostApi;
  final BodockHostApi hostApi;
  final BodockAbSlotStore abStore;
  final String? masterKey;
  final BodockOperatingMode operatingMode;

  late final BodockHostApiDispatcher dispatcher =
      BodockHostApiDispatcher(hostApi);

  BodockSyscalls? _syscalls;
  BodockRootBridge? _bridge;
  BodockEvcRuntime? _evcRuntime;
  bool _initialized = false;

  BodockSyscalls get syscalls {
    final s = _syscalls;
    if (s == null) {
      throw StateError('BodockStandaloneHost.init() must be called first.');
    }
    return s;
  }

  BodockRootBridge get bridge {
    final b = _bridge;
    if (b == null) {
      throw StateError('BodockStandaloneHost.init() must be called first.');
    }
    return b;
  }

  BodockEvcRuntime get evcRuntime {
    final rt = _evcRuntime;
    if (rt == null) {
      throw StateError('BodockStandaloneHost.init() must be called first.');
    }
    return rt;
  }

  bool get isInitialized => _initialized;

  /// Initializes the standalone slot store, root bridge, EVC runtime, and
  /// shared [BodockHostApiDispatcher] IPC services.
  Future<void> init() async {
    if (_initialized) return;
    await abStore.init();

    final syscalls = BodockSyscalls(
      onOpenModule: (moduleId, params) => hostApi.openModule(moduleId, params),
      onOpenDeepLink: (url, {fallbackUrl}) => hostApi.openExternalUrl(url),
    );
    dispatcher.registerOnSyscalls(syscalls);

    final bridge = BodockRootBridge(
      onOpenModuleApp: (moduleId, params) =>
          hostApi.openModule(moduleId, params),
      onFallbackIpc: dispatcher.handleBridgeIpc,
    );
    await bridge.init();
    await bridge.setMode(operatingMode);

    final runtime = BodockEvcRuntime(
      abStore: abStore,
      bridge: bridge,
      masterKey: masterKey,
    );
    syscalls.attachEvcRuntime(runtime);

    _syscalls = syscalls;
    _bridge = bridge;
    _evcRuntime = runtime;
    _initialized = true;
  }

  /// Validates standalone eligibility and mounts a `.BDM` package from
  /// [source] into this standalone host runtime.
  ///
  /// Throws [BodockStandaloneUnsupportedModuleException] when [source] targets
  /// a host-dependent system module (e.g. `auth`, `store`, `school`, `neis`).
  Future<BodockStandaloneMountResult> mountBdm(
    BodockStandaloneBdmSource source, {
    AssetBundle? assetBundle,
  }) async {
    await init();

    final manifest = source.resolveManifest();
    final eligibility = BodockStandalonePolicy.evaluate(manifest);
    if (!eligibility.eligible) {
      throw BodockStandaloneUnsupportedModuleException(
        moduleId: manifest.id,
        eligibility: eligibility,
      );
    }

    final rawBytes = await source.loadBytes(bundle: assetBundle);
    if (rawBytes.isEmpty) {
      throw StateError('BDM payload is empty for module "${manifest.id}".');
    }

    final canonicalId = eligibility.canonicalId;
    final effectiveMasterKey = source.masterKey ?? masterKey;
    final modKind = _resolveModKind(manifest, source);

    if (modKind == BodockModKind.web) {
      final webPayload = _extractWebBdmPayload(
        rawBytes,
        moduleId: canonicalId,
        encrypted: source.encrypted,
        masterKey: effectiveMasterKey,
        fallbackUrl: manifest.url,
      );
      return BodockStandaloneMountResult(
        moduleId: canonicalId,
        manifest: manifest,
        modKind: modKind,
        eligibility: eligibility,
        hostApi: hostApi,
        syscalls: syscalls,
        evcRuntime: evcRuntime,
        webHtml: webPayload.html,
        webUrl: webPayload.url,
      );
    }

    // Detachable viewer modules (e.g. tbp-viewer, pdf-viewer) run under `first`
    // tier in standalone mode so BodockPermissionGuard grants them full
    // first-party host API access (school/timetable/cloud/tbp/pdf) without
    // requiring privileged OS-only syscalls.
    final effectiveTier = manifest.resolvedTier == BodockTier.system
        ? BodockTier.first
        : manifest.resolvedTier;

    final Uint8List encryptedBytes;
    if (source.encrypted && _looksLikeBdecEnvelope(rawBytes)) {
      encryptedBytes = rawBytes;
    } else {
      encryptedBytes = BodockModuleCrypto.encrypt(
        plaintext: rawBytes,
        moduleId: canonicalId,
        masterKey: effectiveMasterKey,
      );
    }

    final updated = await abStore.silentAbUpdate(
      moduleId: canonicalId,
      tier: effectiveTier.name,
      version: manifest.version,
      encryptedBytes: encryptedBytes,
      masterKey: effectiveMasterKey,
      skipIfInUse: false,
    );
    if (!updated) {
      throw StateError('Failed to stage .BDM module "$canonicalId" in slot store.');
    }

    return BodockStandaloneMountResult(
      moduleId: canonicalId,
      manifest: manifest,
      modKind: modKind,
      eligibility: eligibility,
      hostApi: hostApi,
      syscalls: syscalls,
      evcRuntime: evcRuntime,
    );
  }

  /// Builds the root Flutter [Widget] for a mounted `.BDM` module.
  Future<Widget?> buildModuleWidget(
    BodockStandaloneMountResult mount, {
    String entryFunction = 'buildRoot',
    Map<String, Object?> arguments = const {},
    Widget Function(String? html, String? url, String moduleId)? onOpenWebView,
  }) async {
    if (mount.isWebModule) {
      if (onOpenWebView != null) {
        return onOpenWebView(mount.webHtml, mount.webUrl, mount.moduleId);
      }
      if (!kIsWeb &&
          ((mount.webHtml != null && mount.webHtml!.isNotEmpty) ||
              (mount.webUrl != null && mount.webUrl!.isNotEmpty))) {
        return BodockNativeWebView(
          key: ValueKey('bodock_standalone_webview_${mount.moduleId}'),
          initialHtml: mount.webHtml,
          initialUrl: (mount.webHtml == null || mount.webHtml!.isEmpty)
              ? mount.webUrl
              : null,
          baseUrl: mount.webUrl,
        );
      }
      return null;
    }

    final pkgName = mount.moduleId.replaceAll('-', '_');
    final libraryUri =
        (mount.manifest.entryLibrary != null &&
                mount.manifest.entryLibrary!.trim().isNotEmpty)
            ? mount.manifest.entryLibrary!.trim()
            : 'package:$pkgName/main.dart';

    return evcRuntime.buildModuleWidget(
      moduleId: mount.moduleId,
      libraryUri: libraryUri,
      entryFunction: entryFunction,
      arguments: {
        'standalone': true,
        'hostMode': hostApi.hostMode.id,
        ...arguments,
      },
    );
  }

  void dispose() {
    _syscalls?.dispose();
    if (_ownsHostApi) {
      hostApi.dispose();
    }
  }

  static BodockModKind _resolveModKind(
    BodockModuleManifest manifest,
    BodockStandaloneBdmSource source,
  ) {
    final fromName = source.fileName != null
        ? BodockModKind.parseFileName(source.fileName!)
        : null;
    if (fromName != null) return fromName;
    if (manifest.format != null &&
        manifest.format!.toLowerCase().contains('web')) {
      return BodockModKind.web;
    }
    if (manifest.resolvedTier == BodockTier.third) {
      return BodockModKind.web;
    }
    return BodockModKind.flutter;
  }

  static bool _looksLikeBdecEnvelope(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x42 && // B
        bytes[1] == 0x44 && // D
        bytes[2] == 0x45 && // E
        bytes[3] == 0x43; // C
  }

  static bool _looksLikeZip(Uint8List bytes) {
    return bytes.length >= 4 &&
        bytes[0] == 0x50 && // P
        bytes[1] == 0x4B && // K
        bytes[2] == 0x03 &&
        bytes[3] == 0x04;
  }

  static ({String? html, String? url}) _extractWebBdmPayload(
    Uint8List rawBytes, {
    required String moduleId,
    required bool encrypted,
    String? masterKey,
    String? fallbackUrl,
  }) {
    Uint8List payload = rawBytes;
    if (encrypted && _looksLikeBdecEnvelope(rawBytes)) {
      payload = BodockModuleCrypto.decrypt(
        envelope: rawBytes,
        moduleId: moduleId,
        masterKey: masterKey,
      );
    }

    if (_looksLikeZip(payload)) {
      final archive = ZipDecoder().decodeBytes(payload);
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final lower = file.name.toLowerCase();
        if (lower == 'index.html' || lower.endsWith('/index.html')) {
          final html = utf8.decode(
            file.content as List<int>,
            allowMalformed: true,
          );
          return (html: html, url: fallbackUrl);
        }
      }
    }

    final text = utf8.decode(payload, allowMalformed: true).trim();
    if (text.startsWith('{')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          final html = decoded['html']?.toString();
          final url = decoded['url']?.toString() ?? fallbackUrl;
          return (
            html: (html != null && html.trim().isNotEmpty) ? html : null,
            url: (url != null && url.trim().isNotEmpty) ? url : null,
          );
        }
      } catch (_) {}
    }
    if (text.startsWith('http://') || text.startsWith('https://')) {
      return (html: null, url: text);
    }
    return (html: text.isNotEmpty ? text : null, url: fallbackUrl);
  }
}
