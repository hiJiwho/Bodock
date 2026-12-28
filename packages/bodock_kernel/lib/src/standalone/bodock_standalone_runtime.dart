import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../evc/bodock_ab_slot_store.dart';
import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) '../evc/bodock_evc_runtime_web.dart';
import '../evc/bodock_module_crypto.dart';
import '../evc/bodock_native_webview.dart';
import '../evc/bodock_root_bridge.dart';
import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import '../runtime/bodock_module_view.dart';
import '../runtime/bodock_web_widget_bridge_helpers.dart';
import '../syscalls/bodock_syscalls.dart';
import 'bodock_bdm_package_reader.dart';
import 'bodock_host_api.dart';
import 'bodock_standalone_file_stub.dart'
    if (dart.library.io) 'bodock_standalone_file_io.dart';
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
    this.mainDartSource,
    this.fromZip = false,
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
  final String? mainDartSource;
  final bool fromZip;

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
    this.supportDirPathProvider,
    this.masterKey,
    this.operatingMode = BodockOperatingMode.classroom,
  })  : _ownsHostApi = hostApi == null,
        _useInMemoryStorage = hostConfig.useInMemoryStorage,
        hostApi = hostApi ?? BodockStandaloneHostApi(config: hostConfig),
        _abStore = abStore;

  final bool _ownsHostApi;
  final bool _useInMemoryStorage;
  final BodockHostApi hostApi;
  final Future<String> Function()? supportDirPathProvider;
  final String? masterKey;
  final BodockOperatingMode operatingMode;

  BodockAbSlotStore? _abStore;

  BodockAbSlotStore get abStore {
    final store = _abStore;
    if (store == null) {
      throw StateError('BodockStandaloneHost.init() must be called first.');
    }
    return store;
  }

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
    final store = _abStore ??= (kIsWeb || _useInMemoryStorage)
        ? BodockAbSlotStore.web()
        : await bodockCreateDefaultStandaloneAbSlotStore(
            supportDirPathProvider: supportDirPathProvider,
          );
    await store.init();

    final syscalls = BodockSyscalls(
      onOpenModule: (moduleId, params) => hostApi.openModule(moduleId, params),
      onOpenDeepLink: (url, {fallbackUrl}) => hostApi.openExternalUrl(url),
    );
    dispatcher.registerOnSyscalls(syscalls);

    final bridge = BodockRootBridge(
      hostMode: hostApi.hostMode,
      kernelVersion: BodockModuleManager.kernelVersion,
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

  /// Parses a local `.flutter.BDM` or `.web.BDM` ZIP package from [bytes],
  /// validates standalone eligibility, wraps `module.evc` with
  /// [BodockModuleCrypto], and stages it into the A/B slot store.
  Future<BodockStandaloneMountResult> stageLocalBdmBytes(
    Uint8List bytes, {
    String? fileName,
    String? moduleIdHint,
    String? masterKey,
  }) async {
    await init();
    final effectiveMasterKey = masterKey ?? this.masterKey;
    final parsed = BodockBdmPackageReader.readZipBytes(
      bytes,
      fileName: fileName,
      moduleIdHint: moduleIdHint,
      masterKey: effectiveMasterKey,
    );
    return _mountParsedPackage(
      parsed,
      effectiveMasterKey: effectiveMasterKey,
    );
  }

  /// Reads a local `.flutter.BDM` or `.web.BDM` ZIP file at [filePath],
  /// wraps `module.evc` with [BodockModuleCrypto], and stages it into the
  /// A/B slot store.
  Future<BodockStandaloneMountResult> stageLocalBdmFile(
    String filePath, {
    String? moduleIdHint,
    String? masterKey,
  }) async {
    final trimmed = filePath.trim();
    final bytes = await bodockReadLocalBdmFileBytes(trimmed);
    return stageLocalBdmBytes(
      bytes,
      fileName: trimmed,
      moduleIdHint: moduleIdHint,
      masterKey: masterKey,
    );
  }

  /// Fetches a remote `.flutter.BDM` or `.web.BDM` package from an HTTPS
  /// (or localhost dev HTTP) [url], validates size/MIME/ZIP magic, and stages
  /// it into this standalone host runtime.
  Future<BodockStandaloneMountResult> stageRemoteBdmUrl(
    String url, {
    String? moduleIdHint,
    String? masterKey,
    http.Client? httpClient,
    Future<Uint8List> Function(Uri uri)? urlLoader,
    Uri? baseUri,
    int maxRemoteBytes = kBodockMaxRemoteBdmBytes,
    bool scrubQueryAfterFetch = true,
  }) async {
    final source = BodockStandaloneBdmSource.url(
      url,
      moduleId: moduleIdHint,
      masterKey: masterKey,
      httpClient: httpClient,
      urlLoader: urlLoader,
      maxRemoteBytes: maxRemoteBytes,
      scrubQueryAfterFetch: scrubQueryAfterFetch,
    );
    await init();
    final rawBytes = await source.loadBytes(baseUri: baseUri);
    return stageLocalBdmBytes(
      rawBytes,
      fileName: source.fileName ?? source.url,
      moduleIdHint: moduleIdHint,
      masterKey: masterKey,
    );
  }

  /// Validates standalone eligibility and mounts a `.BDM` package from
  /// [source] into this standalone host runtime.
  ///
  /// Automatically parses ZIP-packaged `.flutter.BDM` / `.web.BDM` archives
  /// via [BodockBdmPackageReader] when [source] contains ZIP bytes, and also
  /// supports raw EVC / BDEC payloads.
  ///
  /// Throws [BodockStandaloneUnsupportedModuleException] when [source] targets
  /// a host-dependent system module (e.g. `auth`, `store`, `school`, `neis`).
  Future<BodockStandaloneMountResult> mountBdm(
    BodockStandaloneBdmSource source, {
    AssetBundle? assetBundle,
  }) async {
    await init();

    final rawBytes = await source.loadBytes(bundle: assetBundle);
    if (rawBytes.isEmpty) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.emptyPayload,
        message: 'BDM 패키지 데이터가 비어 있습니다.',
      );
    }

    final effectiveMasterKey = source.masterKey ?? masterKey;

    if (BodockBdmPackageReader.looksLikeZip(rawBytes)) {
      final parsed = BodockBdmPackageReader.readZipBytes(
        rawBytes,
        fileName: source.fileName ?? source.filePath ?? source.assetPath ?? source.url,
        moduleIdHint: source.moduleId ?? source.manifest?.id,
        masterKey: effectiveMasterKey,
      );
      return _mountParsedPackage(
        parsed,
        effectiveMasterKey: effectiveMasterKey,
      );
    }

    final manifest = source.resolveManifest();
    final eligibility = BodockStandalonePolicy.evaluate(manifest);
    if (!eligibility.eligible) {
      throw BodockStandaloneUnsupportedModuleException(
        moduleId: manifest.id,
        eligibility: eligibility,
      );
    }

    final canonicalId = eligibility.canonicalId;
    final modKind = _resolveModKind(manifest, source);

    if (modKind == BodockModKind.web) {
      final webPayload = _extractWebBdmPayload(
        rawBytes,
        moduleId: canonicalId,
        encrypted: source.encrypted,
        masterKey: effectiveMasterKey,
        fallbackUrl: manifest.url,
      );
      final validatedUrl = BodockBdmPackageReader.validateManifestUrl(
        webPayload.url,
      );
      final injectedHtml = _injectStandalonePrelude(
        webPayload.html,
        moduleId: canonicalId,
      );
      return BodockStandaloneMountResult(
        moduleId: canonicalId,
        manifest: manifest,
        modKind: modKind,
        eligibility: eligibility,
        hostApi: hostApi,
        syscalls: syscalls,
        evcRuntime: evcRuntime,
        webHtml: injectedHtml,
        webUrl: validatedUrl,
      );
    }

    // If an encrypted BDEC envelope wraps a ZIP archive, unwrap and stage as ZIP.
    if (source.encrypted && BodockBdmPackageReader.looksLikeBdec(rawBytes)) {
      final decrypted = BodockModuleCrypto.decrypt(
        envelope: rawBytes,
        moduleId: canonicalId,
        masterKey: effectiveMasterKey,
      );
      if (BodockBdmPackageReader.looksLikeZip(decrypted)) {
        final parsed = BodockBdmPackageReader.readZipBytes(
          decrypted,
          fileName: source.fileName ?? source.filePath ?? source.assetPath ?? source.url,
          moduleIdHint: canonicalId,
          masterKey: effectiveMasterKey,
        );
        return _mountParsedPackage(
          parsed,
          effectiveMasterKey: effectiveMasterKey,
        );
      }
    }

    // Detachable viewer modules (e.g. tbp-viewer, pdf-viewer) run under `first`
    // tier in standalone mode so BodockPermissionGuard grants them full
    // first-party local capabilities without requiring privileged OS syscalls.
    final effectiveTier = manifest.resolvedTier == BodockTier.system
        ? BodockTier.first
        : manifest.resolvedTier;

    final Uint8List encryptedBytes;
    if (source.encrypted && BodockBdmPackageReader.looksLikeBdec(rawBytes)) {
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
      throw StateError(
        'Failed to stage .BDM module "$canonicalId" in slot store.',
      );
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

  Future<BodockStandaloneMountResult> _mountParsedPackage(
    BodockParsedBdmPackage parsed, {
    required String? effectiveMasterKey,
  }) async {
    final manifest = parsed.manifest;
    final eligibility = BodockStandalonePolicy.evaluate(manifest);
    if (!eligibility.eligible) {
      throw BodockStandaloneUnsupportedModuleException(
        moduleId: manifest.id,
        eligibility: eligibility,
      );
    }

    final canonicalId = eligibility.canonicalId;

    if (parsed.isWebModule) {
      final injectedHtml = _injectStandalonePrelude(
        parsed.webHtml,
        moduleId: canonicalId,
      );
      return BodockStandaloneMountResult(
        moduleId: canonicalId,
        manifest: manifest,
        modKind: parsed.modKind,
        eligibility: eligibility,
        hostApi: hostApi,
        syscalls: syscalls,
        evcRuntime: evcRuntime,
        webHtml: injectedHtml,
        webUrl: parsed.webUrl,
        fromZip: parsed.fromZip,
      );
    }

    final evcBytes = parsed.evcBytes;
    if (evcBytes == null || evcBytes.isEmpty) {
      throw const BodockBdmPackageException(
        code: BodockBdmPackageErrorCodes.missingEvc,
        message: 'Flutter BDM ZIP 패키지 안에 module.evc가 없습니다.',
      );
    }

    final effectiveTier = manifest.resolvedTier == BodockTier.system
        ? BodockTier.first
        : manifest.resolvedTier;

    final encryptedBytes = BodockBdmPackageReader.looksLikeBdec(evcBytes)
        ? evcBytes
        : BodockModuleCrypto.encrypt(
            plaintext: evcBytes,
            moduleId: canonicalId,
            masterKey: effectiveMasterKey,
          );

    final updated = await abStore.silentAbUpdate(
      moduleId: canonicalId,
      tier: effectiveTier.name,
      version: manifest.version,
      encryptedBytes: encryptedBytes,
      masterKey: effectiveMasterKey,
      skipIfInUse: false,
    );
    if (!updated) {
      throw StateError(
        'Failed to stage .BDM module "$canonicalId" in slot store.',
      );
    }

    return BodockStandaloneMountResult(
      moduleId: canonicalId,
      manifest: manifest,
      modKind: parsed.modKind,
      eligibility: eligibility,
      hostApi: hostApi,
      syscalls: syscalls,
      evcRuntime: evcRuntime,
      mainDartSource: parsed.mainDartSource,
      fromZip: parsed.fromZip,
    );
  }

  String? _injectStandalonePrelude(String? html, {required String moduleId}) {
    if (html == null || html.trim().isEmpty) return html;
    if (html.contains('data-bodock-bridge-prelude=')) return html;
    return bodockInjectWebWidgetHtmlPrelude(
      html: html,
      moduleId: moduleId,
      isWidgetMode: false,
      hostMode: hostApi.hostMode,
    );
  }

  /// Builds the root Flutter [Widget] for a mounted `.BDM` module.
  Future<Widget?> buildModuleWidget(
    BodockStandaloneMountResult mount, {
    String entryFunction = 'buildRoot',
    Map<String, Object?> arguments = const {},
    Widget Function(String? html, String? url, String moduleId)? onOpenWebView,
    bool? isWebOverride,
  }) async {
    if (mount.isWebModule) {
      final effectiveHtml = _injectStandalonePrelude(
        mount.webHtml,
        moduleId: mount.moduleId,
      );
      if (onOpenWebView != null) {
        return onOpenWebView(effectiveHtml, mount.webUrl, mount.moduleId);
      }
      final hasHtml = effectiveHtml != null && effectiveHtml.isNotEmpty;
      final hasUrl = mount.webUrl != null && mount.webUrl!.isNotEmpty;
      if (!hasHtml && !hasUrl) {
        return null;
      }
      final isWeb = isWebOverride ?? kIsWeb;
      if (isWeb) {
        if (hasHtml) {
          return KeyedSubtree(
            key: ValueKey('bodock_standalone_web_iframe_${mount.moduleId}'),
            child: bodockWebEmbedHtml(
              effectiveHtml,
              mount.moduleId,
              isWidgetMode: false,
              hostMode: hostApi.hostMode,
            ),
          );
        }
        return KeyedSubtree(
          key: ValueKey('bodock_standalone_web_iframe_${mount.moduleId}'),
          child: bodockWebEmbedIframe(
            mount.webUrl!,
            mount.moduleId,
            appendEmbed: false,
            sandboxed: true,
          ),
        );
      }
      final standaloneShim = BodockDesktopWebWidgetHost.buildBridgeShimScript(
        moduleId: mount.moduleId,
        isWidgetMode: false,
        hostMode: hostApi.hostMode,
      );
      return BodockNativeWebView(
        key: ValueKey('bodock_standalone_webview_${mount.moduleId}'),
        initialDocumentScripts: <String>[standaloneShim],
        initialHtml: effectiveHtml,
        initialUrl: hasHtml ? null : mount.webUrl,
        baseUrl: mount.webUrl,
      );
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

  static ({String? html, String? url}) _extractWebBdmPayload(
    Uint8List rawBytes, {
    required String moduleId,
    required bool encrypted,
    String? masterKey,
    String? fallbackUrl,
  }) {
    Uint8List payload = rawBytes;
    if (encrypted && BodockBdmPackageReader.looksLikeBdec(rawBytes)) {
      payload = BodockModuleCrypto.decrypt(
        envelope: rawBytes,
        moduleId: moduleId,
        masterKey: masterKey,
      );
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
      } catch (e) {
        debugPrint('[BodockStandaloneRuntime] External open error: $e');
      }
    }
    if (text.startsWith('http://') || text.startsWith('https://')) {
      return (html: null, url: text);
    }
    return (html: text.isNotEmpty ? text : null, url: fallbackUrl);
  }
}
