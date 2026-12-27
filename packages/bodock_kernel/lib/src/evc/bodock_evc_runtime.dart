import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_eval/dart_eval_bridge.dart';
import 'package:dart_eval/stdlib/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_eval/widgets.dart';

import 'bodock_ab_slot_store.dart';
import 'bodock_bdm_spec.dart';
import 'bodock_native_pen_engine.dart';
import 'bodock_native_webview.dart';
import 'bodock_root_bridge.dart';
import '../services/bodock_error_sanitizer.dart';

/// Result of executing a `.BDM` / `.evc` module entry point.
class BodockEvcExecResult {
  final bool ok;
  final dynamic value;
  final bool rolledBack;
  final String? error;

  const BodockEvcExecResult({
    required this.ok,
    this.value,
    this.rolledBack = false,
    this.error,
  });
}

/// `dart_eval` plugin exposing Root L0 syscalls ([BodockRootBridge]),
/// [BodockNativePenEngine], [BodockNativeWebView], and cross-module widget
/// embedding (`bodockEmbedModule`) to `.sys.BDM` and `.flutter.BDM` modules
/// under library URI `package:bodock_root/bridge.dart`.
///
/// Caller [callerModuleId] and [callerTier] are bound at runtime instantiation
/// so guest bytecode cannot spoof its identity or escalate privileges.
class BodockEvalPlugin implements EvalPlugin {
  static const String libraryUri = 'package:bodock_root/bridge.dart';

  static const BridgeTypeSpec _widgetTypeSpec = BridgeTypeSpec(
    'package:flutter/src/widgets/framework.dart',
    'Widget',
  );

  final BodockRootBridge? bridge;
  final BodockEvcRuntime? evcRuntime;
  final String callerModuleId;
  final BodockTier callerTier;

  const BodockEvalPlugin({
    required this.bridge,
    required this.evcRuntime,
    required this.callerModuleId,
    required this.callerTier,
  });

  /// Compile-time only plugin instance for `Compiler()..addPlugin(...)`.
  const BodockEvalPlugin.compileOnly()
      : bridge = null,
        evcRuntime = null,
        callerModuleId = 'compiler',
        callerTier = BodockTier.first;

  @override
  String get identifier => 'package:bodock_root';

  @override
  void configureForCompile(BridgeDeclarationRegistry registry) {
    final stringType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.string));
    final intType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.int));
    final boolType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.bool));
    final futureStringType = BridgeTypeAnnotation(
      BridgeTypeRef(CoreTypes.future, [stringType]),
    );
    final widgetType = BridgeTypeAnnotation(BridgeTypeRef(_widgetTypeSpec));

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockCall',
        BridgeFunctionDef(
          returns: futureStringType,
          params: [
            BridgeParameter('action', stringType, false),
            BridgeParameter('payloadJson', stringType, false),
          ],
        ),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockCallSync',
        BridgeFunctionDef(
          returns: stringType,
          params: [
            BridgeParameter('action', stringType, false),
            BridgeParameter('payloadJson', stringType, false),
          ],
        ),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockModuleId',
        BridgeFunctionDef(returns: stringType, params: const []),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockModuleTier',
        BridgeFunctionDef(returns: stringType, params: const []),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockNativePenCanvas',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('controllerId', stringType, false),
            BridgeParameter('backgroundColorValue', intType, false),
          ],
        ),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockNativeWebView',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('controllerId', stringType, false),
            BridgeParameter('initialUrl', stringType, false),
            BridgeParameter('initialHtml', stringType, false),
            BridgeParameter('jsChannelName', stringType, false),
          ],
        ),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockEmbedModule',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('targetModuleId', stringType, false),
            BridgeParameter('widgetMode', boolType, false),
            BridgeParameter('paramsJson', stringType, false),
          ],
        ),
      ),
    );

    final doubleType = BridgeTypeAnnotation(BridgeTypeRef(CoreTypes.double));

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockContainer',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('colorValue', intType, false),
            BridgeParameter('padding', doubleType, false),
            BridgeParameter('borderRadius', doubleType, false),
            BridgeParameter('child', widgetType, false),
          ],
        ),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockIcon',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('codePoint', intType, false),
            BridgeParameter('size', doubleType, false),
            BridgeParameter('colorValue', intType, false),
          ],
        ),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockMaterial',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('colorValue', intType, false),
            BridgeParameter('elevation', doubleType, false),
            BridgeParameter('borderRadius', doubleType, false),
            BridgeParameter('child', widgetType, false),
          ],
        ),
      ),
    );

    registry.defineBridgeTopLevelFunction(
      BridgeFunctionDeclaration(
        libraryUri,
        'bodockStyledText',
        BridgeFunctionDef(
          returns: widgetType,
          params: [
            BridgeParameter('text', stringType, false),
            BridgeParameter('fontSize', doubleType, false),
            BridgeParameter('colorValue', intType, false),
            BridgeParameter('bold', boolType, false),
          ],
        ),
      ),
    );
  }

  @override
  void configureForRuntime(Runtime runtime) {
    final b = bridge;
    final evc = evcRuntime;
    if (b == null || evc == null) return;

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockCall',
      (rt, r, s, c) {
        final action = _readString(r, s, c, 0);
        final payload = _readString(r, s, c, 1, fallback: '{}');
        final future = evc._dispatchBridgeAsync(
          action: action,
          payloadJson: payload,
          callerTier: callerTier,
          callerModuleId: callerModuleId,
        );
        return $Future.wrap(future.then((res) => $String(res)));
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockCallSync',
      (rt, r, s, c) {
        final action = _readString(r, s, c, 0);
        final payload = _readString(r, s, c, 1, fallback: '{}');
        final res = evc._dispatchBridgeSync(
          action: action,
          payloadJson: payload,
          callerTier: callerTier,
          callerModuleId: callerModuleId,
        );
        return $String(res);
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockModuleId',
      (rt, r, s, c) => $String(callerModuleId),
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockModuleTier',
      (rt, r, s, c) => $String(callerTier.name),
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockNativePenCanvas',
      (rt, r, s, c) {
        final controllerId = _readString(r, s, c, 0, fallback: 'default');
        final scopedId = BodockEvcRuntime.namespaceControllerId(
          callerModuleId,
          controllerId,
        );
        final bgValue = _readInt(r, s, c, 1, fallback: 0x00000000);
        final ctrl = evc.penController(scopedId);
        return $Widget.wrap(
          BodockNativePenEngine(
            controller: ctrl,
            backgroundColor: Color(bgValue),
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockNativeWebView',
      (rt, r, s, c) {
        // NativeWebView direct mounting is restricted to system/first modules
        // (external modules run inside webview.sys.BDM).
        BodockPermissionGuard.enforce(
          callerTier: callerTier,
          callerModuleId: callerModuleId,
          capability: 'webview',
        );
        final controllerId = _readString(r, s, c, 0, fallback: 'default');
        final scopedId = BodockEvcRuntime.namespaceControllerId(
          callerModuleId,
          controllerId,
        );
        final rawInitialUrl = _readString(r, s, c, 1).trim();
        final initialUri = rawInitialUrl.isEmpty ? null : Uri.tryParse(rawInitialUrl);
        final isSafeInitialUrl = initialUri != null &&
            (rawInitialUrl == 'about:blank' ||
                ((initialUri.scheme == 'http' || initialUri.scheme == 'https') &&
                    initialUri.host.isNotEmpty &&
                    initialUri.userInfo.isEmpty));
        final initialUrl = isSafeInitialUrl ? rawInitialUrl : '';
        final initialHtml = _readString(r, s, c, 2);
        final jsChannel = _readString(
          r,
          s,
          c,
          3,
          fallback: 'BodockNativeChannel',
        );
        final ctrl = evc.webViewController(scopedId);
        return $Widget.wrap(
          BodockNativeWebView(
            controller: ctrl,
            initialUrl: initialUrl.isEmpty ? null : initialUrl,
            initialHtml: initialHtml.isEmpty ? null : initialHtml,
            jsChannelName:
                jsChannel.isEmpty ? 'BodockNativeChannel' : jsChannel,
            onJsMessage: (msg) {
              b.emitEvent('root.webviewMessage.$scopedId', msg);
            },
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockEmbedModule',
      (rt, r, s, c) {
        final targetModuleId = _readString(r, s, c, 0);
        final widgetMode = _readBool(r, s, c, 1, fallback: false);
        final paramsJson = _readString(r, s, c, 2, fallback: '{}');
        // Enforce tier permission on the target module capability.
        BodockPermissionGuard.enforce(
          callerTier: callerTier,
          callerModuleId: callerModuleId,
          capability: BodockPermissionGuard.capabilityForChannel(targetModuleId),
        );
        return $Widget.wrap(
          _BodockEmbeddedModuleHost(
            runtime: evc,
            targetModuleId: targetModuleId,
            widgetMode: widgetMode,
            paramsJson: paramsJson,
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockContainer',
      (rt, r, s, c) {
        final colorValue = _readInt(r, s, c, 0, fallback: 0x00000000);
        final padding = _readDouble(r, s, c, 1, fallback: 0.0);
        final borderRadius = _readDouble(r, s, c, 2, fallback: 0.0);
        final child = _readWidget(r, s, c, 3);
        return $Widget.wrap(
          Container(
            padding: padding > 0 ? EdgeInsets.all(padding) : null,
            decoration: BoxDecoration(
              color: Color(colorValue),
              borderRadius: borderRadius > 0
                  ? BorderRadius.circular(borderRadius)
                  : null,
            ),
            child: child,
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockIcon',
      (rt, r, s, c) {
        final codePoint = _readInt(r, s, c, 0, fallback: 0xe88a);
        final size = _readDouble(r, s, c, 1, fallback: 24.0);
        final colorValue = _readInt(r, s, c, 2, fallback: 0xFFFFFFFF);
        return $Widget.wrap(
          Icon(
            _resolveConstIconData(codePoint),
            size: size,
            color: Color(colorValue),
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockMaterial',
      (rt, r, s, c) {
        final colorValue = _readInt(r, s, c, 0, fallback: 0xFF141824);
        final elevation = _readDouble(r, s, c, 1, fallback: 0.0);
        final borderRadius = _readDouble(r, s, c, 2, fallback: 0.0);
        final child = _readWidget(r, s, c, 3);
        return $Widget.wrap(
          Material(
            color: Color(colorValue),
            elevation: elevation,
            borderRadius: borderRadius > 0
                ? BorderRadius.circular(borderRadius)
                : null,
            child: child,
          ),
        );
      },
    );

    runtime.registerBridgeFuncRegisters(
      libraryUri,
      'bodockStyledText',
      (rt, r, s, c) {
        final text = _readString(r, s, c, 0);
        final fontSize = _readDouble(r, s, c, 1, fallback: 14.0);
        final colorValue = _readInt(r, s, c, 2, fallback: 0xFFFFFFFF);
        final bold = _readBool(r, s, c, 3);
        return $Widget.wrap(
          Text(
            text,
            style: TextStyle(
              fontSize: fontSize,
              color: Color(colorValue),
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        );
      },
    );
  }

  static Object? _argAt(Object? r, Object? s, Object? c, int index) {
    Object? raw;
    if (index == 0) {
      raw = r;
    } else if (index == 1) {
      raw = s;
    } else if (c is List && (index - 2) < c.length) {
      raw = c[index - 2];
    }
    return raw is $Value ? raw.$value : raw;
  }

  static String _readString(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    String fallback = '',
  }) {
    final val = _argAt(r, s, c, index);
    return val?.toString() ?? fallback;
  }

  static int _readInt(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    int fallback = 0,
  }) {
    final val = _argAt(r, s, c, index);
    if (val is int) return val;
    if (val is num) return val.toInt();
    return fallback;
  }

  static bool _readBool(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    bool fallback = false,
  }) {
    final val = _argAt(r, s, c, index);
    if (val is bool) return val;
    return fallback;
  }

  static double _readDouble(
    Object? r,
    Object? s,
    Object? c,
    int index, {
    double fallback = 0.0,
  }) {
    final val = _argAt(r, s, c, index);
    if (val is num) return val.toDouble();
    return fallback;
  }

  static Widget _readWidget(
    Object? r,
    Object? s,
    Object? c,
    int index,
  ) {
    final val = _argAt(r, s, c, index);
    if (val is Widget) return val;
    return const SizedBox.shrink();
  }

  static const Map<int, IconData> _constIcons = <int, IconData>{
    0xe88a: Icons.home,
    0xe1b1: Icons.widgets,
    0xe8b5: Icons.schedule,
    0xe878: Icons.event,
    0xe56c: Icons.restaurant,
    0xe2c7: Icons.folder,
    0xe3c9: Icons.edit,
    0xe8b8: Icons.settings,
    0xe5d5: Icons.refresh,
    0xe5cd: Icons.close,
    0xe5ca: Icons.check,
    0xe000: Icons.error_outline,
    0xe88e: Icons.info_outline,
    0xe0be: Icons.mail_outline,
    0xe7f4: Icons.notifications,
    0xe80c: Icons.school,
    0xe145: Icons.add,
    0xe872: Icons.delete_outline,
    0xe2c4: Icons.download,
    0xe89e: Icons.open_in_new,
  };

  static IconData _resolveConstIconData(int codePoint) =>
      _constIcons[codePoint] ?? Icons.widgets;
}

class _BodockEmbeddedModuleHost extends StatefulWidget {
  const _BodockEmbeddedModuleHost({
    required this.runtime,
    required this.targetModuleId,
    required this.widgetMode,
    required this.paramsJson,
  });

  final BodockEvcRuntime runtime;
  final String targetModuleId;
  final bool widgetMode;
  final String paramsJson;

  @override
  State<_BodockEmbeddedModuleHost> createState() =>
      _BodockEmbeddedModuleHostState();
}

class _BodockEmbeddedModuleHostState extends State<_BodockEmbeddedModuleHost> {
  Widget? _child;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final resolvedId = widget.runtime.resolveInstalledModuleId(
      widget.targetModuleId,
    );
    if (resolvedId == null) return;
    final pkgName = resolvedId.replaceAll('-', '_');
    final libUri = 'package:$pkgName/main.dart';
    Map<String, Object?> args = const {};
    try {
      final decoded = jsonDecode(widget.paramsJson);
      if (decoded is Map) {
        args = decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (e) {
      debugPrint(
        '[BodockEvcRuntime] Invalid paramsJson for $resolvedId: $e',
      );
    }

    final built = widget.widgetMode
        ? await widget.runtime.buildModuleHomeWidget(
            moduleId: resolvedId,
            libraryUri: libUri,
            arguments: args,
          )
        : await widget.runtime.buildModuleWidget(
            moduleId: resolvedId,
            libraryUri: libUri,
            arguments: args,
          );
    if (mounted && built != null) {
      setState(() => _child = built);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _child ?? const SizedBox.shrink();
  }
}

/// Root (L0) `.BDM` / `.evc` bytecode runtime backed by [BodockAbSlotStore],
/// authenticated decryption ([BodockModuleCrypto]), and [BodockEvalPlugin].
///
/// Automatically rolls back to the previous A/B slot if the newly activated
/// module fails to decrypt, load, or execute.
class BodockEvcRuntime {
  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final String? masterKey;

  final Map<String, Runtime> _loadedRuntimes = {};
  final Map<String, BodockPenController> _penControllers = {};
  final Map<String, BodockNativeWebViewController> _webViewControllers = {};
  final Map<String, String> _lastErrors = {};

  /// Returns the most recent runtime execution error recorded for [moduleId].
  String? lastErrorFor(String moduleId) {
    for (final alias in BodockModuleIds.aliasesFor(moduleId)) {
      final err = _lastErrors[alias];
      if (err != null && err.isNotEmpty) return err;
    }
    return _lastErrors[moduleId];
  }

  BodockEvcRuntime({
    required this.abStore,
    required this.bridge,
    this.masterKey,
  });

  /// Resolves [moduleId] against [abStore] using canonical and legacy aliases.
  String? resolveInstalledModuleId(String moduleId) {
    for (final candidate in BodockModuleIds.aliasesFor(moduleId)) {
      final rec = abStore.getRecord(candidate);
      if (rec != null && rec.enabled) return candidate;
    }
    return null;
  }

  /// BDK-R42-01: Async disk/storage verification that [moduleId]'s active A/B
  /// slot file actually exists, not only its `ab_index.json` metadata entry.
  Future<bool> hasRunnableSlotOnDisk(String moduleId) async {
    final resolved = resolveInstalledModuleId(moduleId);
    if (resolved == null) return false;
    return abStore.hasValidActiveSlotFile(resolved);
  }

  /// Namespaces a module-supplied controller ID by [callerModuleId] so two
  /// modules sharing the same ID (e.g. `'default'`) cannot collide on managed
  /// controllers or `root.webviewMessage.*` events.
  static String namespaceControllerId(
    String callerModuleId,
    String controllerId,
  ) {
    final safeModule =
        callerModuleId.trim().isEmpty ? 'unknown' : callerModuleId.trim();
    final safeId =
        controllerId.trim().isEmpty ? 'default' : controllerId.trim();
    final prefix = '$safeModule::';
    return safeId.startsWith(prefix) ? safeId : '$prefix$safeId';
  }

  /// Gets or creates a managed [BodockPenController] shared with EVC modules.
  BodockPenController penController(String controllerId) =>
      _penControllers.putIfAbsent(controllerId, BodockPenController.new);

  /// Gets or creates a managed [BodockNativeWebViewController] shared with EVC modules.
  BodockNativeWebViewController webViewController(String controllerId) =>
      _webViewControllers.putIfAbsent(
        controllerId,
        BodockNativeWebViewController.new,
      );

  /// Unloads a cached module runtime (e.g. before a silent A/B swap).
  void unload(String moduleId) {
    for (final alias in BodockModuleIds.aliasesFor(moduleId)) {
      _loadedRuntimes.remove(alias);
      abStore.markIdle(alias);
      final prefix = '$alias::';
      final wvKeys = _webViewControllers.keys
          .where((k) => k.startsWith(prefix))
          .toList(growable: false);
      for (final k in wvKeys) {
        _webViewControllers.remove(k)?.dispose();
      }
      final penKeys = _penControllers.keys
          .where((k) => k.startsWith(prefix))
          .toList(growable: false);
      for (final k in penKeys) {
        _penControllers.remove(k)?.dispose();
      }
    }
  }

  /// Disposes all managed WebView and pen controllers held by this runtime.
  void dispose() {
    for (final ctrl in _webViewControllers.values) {
      ctrl.dispose();
    }
    _webViewControllers.clear();
    for (final ctrl in _penControllers.values) {
      ctrl.dispose();
    }
    _penControllers.clear();
    _loadedRuntimes.clear();
  }

  /// Loads and caches the active slot `.BDM` runtime for [moduleId].
  /// If loading fails and a previous A/B slot exists, rolls back automatically.
  Future<Runtime?> loadModule(String moduleId) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    if (_loadedRuntimes.containsKey(resolvedId)) {
      return _loadedRuntimes[resolvedId];
    }

    final rec = abStore.getRecord(resolvedId);
    final tier = BodockTier.fromString(rec?.tier);

    try {
      final bytes = await abStore.readActiveBytecode(
        resolvedId,
        masterKey: masterKey,
      );
      if (bytes == null || bytes.isEmpty) return null;
      final rt = _instantiateRuntime(
        bytes,
        moduleId: resolvedId,
        tier: tier,
      );
      _loadedRuntimes[resolvedId] = rt;
      abStore.markInUse(resolvedId);
      return rt;
    } catch (e) {
      debugPrint('[BodockEvcRuntime] Load failed for $resolvedId: $e');
      final rolled = await abStore.rollback(resolvedId);
      if (rolled) {
        final fallbackBytes = await abStore.readActiveBytecode(
          resolvedId,
          masterKey: masterKey,
        );
        if (fallbackBytes != null && fallbackBytes.isNotEmpty) {
          final rt = _instantiateRuntime(
            fallbackBytes,
            moduleId: resolvedId,
            tier: tier,
          );
          _loadedRuntimes[resolvedId] = rt;
          abStore.markInUse(resolvedId);
          return rt;
        }
      }
      rethrow;
    }
  }

  /// Executes a top-level function inside a loaded `.BDM` / `.evc` module.
  Future<BodockEvcExecResult> executeFunction({
    required String moduleId,
    required String libraryUri,
    required String functionName,
    Map<String, Object?> arguments = const {},
    bool allowRollback = true,
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    try {
      final rt = await loadModule(resolvedId);
      if (rt == null) {
        return BodockEvcExecResult(
          ok: false,
          error: 'Module "$resolvedId" is not installed or disabled.',
        );
      }
      final result = rt.executeLib(
        libraryUri,
        functionName,
        arguments: arguments,
      );
      final unwrapped = result is $Value ? result.$value : result;
      _lastErrors.remove(resolvedId);
      return BodockEvcExecResult(ok: true, value: unwrapped);
    } catch (e, st) {
      final errMsg = '$e';
      _lastErrors[resolvedId] = errMsg;
      debugPrint(
        '[BodockEvcRuntime] executeFunction($resolvedId::$functionName) failed: $errMsg\n$st',
      );
      unload(resolvedId);
      final rolled = allowRollback ? await abStore.rollback(resolvedId) : false;
      if (rolled) {
        try {
          final rt = await loadModule(resolvedId);
          if (rt != null) {
            final result = rt.executeLib(
              libraryUri,
              functionName,
              arguments: arguments,
            );
            final unwrapped = result is $Value ? result.$value : result;
            _lastErrors.remove(resolvedId);
            return BodockEvcExecResult(
              ok: true,
              value: unwrapped,
              rolledBack: true,
            );
          }
        } catch (rollbackErr, rollbackSt) {
          debugPrint(
            '[BodockEvcRuntime] Rollback executeFunction($resolvedId::$functionName) failed: $rollbackErr\n$rollbackSt',
          );
        }
      }
      return BodockEvcExecResult(
        ok: false,
        rolledBack: rolled,
        error: e.toString(),
      );
    }
  }

  /// Renders a full-screen Flutter [Widget] returned by `buildRoot()` inside a `.BDM` module.
  Future<Widget?> buildModuleWidget({
    required String moduleId,
    required String libraryUri,
    String entryFunction = 'buildRoot',
    Map<String, Object?> arguments = const {},
  }) async {
    final res = await executeFunction(
      moduleId: moduleId,
      libraryUri: libraryUri,
      functionName: entryFunction,
      arguments: arguments,
    );
    if (res.ok && res.value is Widget) {
      return res.value as Widget;
    }
    String? err = res.error;
    if (!res.ok && arguments.isNotEmpty) {
      // Fallback to zero-arg buildRoot() when module doesn't accept params.
      // Disable rollback on retry so we never ping-pong back to a broken slot.
      final retry = await executeFunction(
        moduleId: moduleId,
        libraryUri: libraryUri,
        functionName: entryFunction,
        allowRollback: false,
      );
      if (retry.ok && retry.value is Widget) {
        return retry.value as Widget;
      }
      err = retry.error ?? err;
    }
    if (err != null && err.isNotEmpty) {
      final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
      _lastErrors[resolvedId] = err;
      debugPrint(
        '[BodockEvcRuntime] buildModuleWidget($resolvedId::$entryFunction) failed: $err',
      );
    }
    return null;
  }

  /// Renders a home-screen [Widget] returned by `buildWidget()` inside a
  /// `first` or `second` tier `.flutter.BDM` module.
  ///
  /// Strictly rejects `system` tier modules (system widgets are forbidden).
  Future<Widget?> buildModuleHomeWidget({
    required String moduleId,
    required String libraryUri,
    String entryFunction = 'buildWidget',
    int? spanX,
    int? spanY,
    Map<String, Object?> arguments = const {},
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final rec = abStore.getRecord(resolvedId);
    if (rec != null && BodockTier.fromString(rec.tier) == BodockTier.system) {
      return null;
    }

    final mergedArgs = <String, Object?>{
      if (spanX != null) 'spanX': spanX,
      if (spanY != null) 'spanY': spanY,
      ...arguments,
    };

    if (mergedArgs.isNotEmpty) {
      final res = await executeFunction(
        moduleId: resolvedId,
        libraryUri: libraryUri,
        functionName: entryFunction,
        arguments: mergedArgs,
      );
      if (res.ok && res.value is Widget) {
        return res.value as Widget;
      }
    }

    // Fallback to zero-arg `buildWidget()`.
    final fallback = await executeFunction(
      moduleId: resolvedId,
      libraryUri: libraryUri,
      functionName: entryFunction,
    );
    if (fallback.ok && fallback.value is Widget) {
      return fallback.value as Widget;
    }
    final err = fallback.error;
    if (err != null && err.isNotEmpty) {
      _lastErrors[resolvedId] = err;
      debugPrint(
        '[BodockEvcRuntime] buildModuleHomeWidget($resolvedId::$entryFunction) failed: $err',
      );
    }
    return null;
  }

  /// Invokes `onBoot()` on an installed `.sys.BDM` module (no-op if absent).
  Future<BodockEvcExecResult> bootModule(
    String moduleId, {
    String? libraryUri,
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final pkgName = resolvedId.replaceAll('-', '_');
    return executeFunction(
      moduleId: resolvedId,
      libraryUri: libraryUri ?? 'package:$pkgName/main.dart',
      functionName: 'onBoot',
    );
  }

  /// Invokes `handleIpc(method, payloadJson)` inside an installed `.sys.BDM` module.
  ///
  /// BDK-R57C-01: an `async` `handleIpc` returns a [Future] and compiled
  /// dart_eval string results arrive as `$String` (`$Value`) wrappers. Await and
  /// unwrap them here so [BodockSyscalls.ipcCall] can inspect a plain
  /// `String`/`Map`/`List` result (e.g. JSON-decode it and reject stub echoes).
  Future<BodockEvcExecResult> invokeModuleIpc(
    String moduleId,
    String method,
    Map<String, dynamic> params, {
    String? libraryUri,
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final pkgName = resolvedId.replaceAll('-', '_');
    final res = await executeFunction(
      moduleId: resolvedId,
      libraryUri: libraryUri ?? 'package:$pkgName/main.dart',
      functionName: 'handleIpc',
      arguments: {
        'method': method,
        'payloadJson': jsonEncode(params),
      },
    );
    if (!res.ok) return res;
    var value = res.value;
    if (value is Future) value = await value;
    if (value is $Value) value = value.$value;
    return BodockEvcExecResult(
      ok: true,
      value: value,
      rolledBack: res.rolledBack,
    );
  }

  Runtime _instantiateRuntime(
    Uint8List bytecode, {
    required String moduleId,
    required BodockTier tier,
  }) {
    final rt = Runtime(bytecode.buffer);
    rt.addPlugin(flutterEvalPlugin);
    rt.addPlugin(
      BodockEvalPlugin(
        bridge: bridge,
        evcRuntime: this,
        callerModuleId: moduleId,
        callerTier: tier,
      ),
    );
    return rt;
  }

  String _dispatchBridgeSync({
    required String action,
    required String payloadJson,
    required BodockTier callerTier,
    required String callerModuleId,
  }) {
    if (action.startsWith('pen.')) {
      return _handlePenAction(
        action,
        payloadJson,
        callerModuleId: callerModuleId,
      );
    }
    return bridge.invokeBridgeSync(
      action,
      payloadJson,
      callerTier: callerTier,
      callerModuleId: callerModuleId,
    );
  }

  Future<String> _dispatchBridgeAsync({
    required String action,
    required String payloadJson,
    required BodockTier callerTier,
    required String callerModuleId,
  }) async {
    if (action.startsWith('pen.')) {
      return _handlePenAction(
        action,
        payloadJson,
        callerModuleId: callerModuleId,
      );
    }
    if (action.startsWith('webview.')) {
      BodockPermissionGuard.enforce(
        callerTier: callerTier,
        callerModuleId: callerModuleId,
        capability: 'webview',
      );
      return _handleWebViewAction(
        action,
        payloadJson,
        callerModuleId: callerModuleId,
      );
    }
    return bridge.invokeBridge(
      action,
      payloadJson,
      callerTier: callerTier,
      callerModuleId: callerModuleId,
    );
  }

  String _handlePenAction(
    String action,
    String payloadJson, {
    required String callerModuleId,
  }) {
    try {
      final params = payloadJson.trim().isEmpty
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(payloadJson) as Map);
      final id = params['controllerId']?.toString() ?? 'default';
      final ctrl = penController(namespaceControllerId(callerModuleId, id));
      switch (action) {
        case 'pen.setColor':
          ctrl.colorValue = (params['colorValue'] as num?)?.toInt() ?? ctrl.colorValue;
          return jsonEncode({'ok': true});
        case 'pen.setWidth':
          ctrl.strokeWidth =
              (params['strokeWidth'] as num?)?.toDouble() ?? ctrl.strokeWidth;
          return jsonEncode({'ok': true});
        case 'pen.setEraser':
          ctrl.eraserMode = params['eraserMode'] == true;
          return jsonEncode({'ok': true});
        case 'pen.setPassThrough':
          ctrl.passThrough = params['passThrough'] == true;
          return jsonEncode({'ok': true});
        case 'pen.undo':
          ctrl.undo();
          return jsonEncode({'ok': true, 'canUndo': ctrl.canUndo});
        case 'pen.redo':
          ctrl.redo();
          return jsonEncode({'ok': true, 'canRedo': ctrl.canRedo});
        case 'pen.clear':
          ctrl.clear();
          return jsonEncode({'ok': true});
        case 'pen.exportJson':
          return jsonEncode({'ok': true, 'json': ctrl.exportJson()});
        case 'pen.importJson':
          ctrl.importJson(params['json']?.toString() ?? '[]');
          return jsonEncode({'ok': true});
        default:
          return jsonEncode({'ok': false, 'error': 'Unknown pen action: $action'});
      }
    } catch (e) {
      return jsonEncode({
        'ok': false,
        'error': BodockErrorSanitizer.sanitize(e),
      });
    }
  }

  Future<String> _handleWebViewAction(
    String action,
    String payloadJson, {
    required String callerModuleId,
  }) async {
    try {
      final params = payloadJson.trim().isEmpty
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(payloadJson) as Map);
      final id = params['controllerId']?.toString() ?? 'default';
      final ctrl = webViewController(namespaceControllerId(callerModuleId, id));
      switch (action) {
        case 'webview.loadUrl':
          final targetUrl = (params['url']?.toString() ?? '').trim();
          final parsedTarget = Uri.tryParse(targetUrl);
          final targetScheme = parsedTarget?.scheme.toLowerCase() ?? '';
          final isAllowedHttp =
              (targetScheme == 'http' || targetScheme == 'https') &&
                  parsedTarget != null &&
                  parsedTarget.host.trim().isNotEmpty &&
                  parsedTarget.userInfo.isEmpty;
          final isAboutBlank = targetUrl.toLowerCase() == 'about:blank';
          if (!isAllowedHttp && !isAboutBlank) {
            return jsonEncode({
              'ok': false,
              'error': 'Disallowed webview.loadUrl scheme',
            });
          }
          await ctrl.loadUrl(targetUrl);
          return jsonEncode({'ok': true});
        case 'webview.loadHtml':
          final rawBaseUrl = params['baseUrl']?.toString().trim();
          if (rawBaseUrl != null && rawBaseUrl.isNotEmpty) {
            final parsedBase = Uri.tryParse(rawBaseUrl);
            final baseScheme = parsedBase?.scheme.toLowerCase() ?? '';
            final validBase = parsedBase != null &&
                (baseScheme == 'http' || baseScheme == 'https') &&
                parsedBase.host.isNotEmpty &&
                parsedBase.userInfo.isEmpty;
            if (!validBase) {
              return jsonEncode({
                'ok': false,
                'error': 'Disallowed webview.loadHtml baseUrl',
              });
            }
          }
          await ctrl.loadHtmlString(
            params['html']?.toString() ?? '',
            baseUrl: (rawBaseUrl != null && rawBaseUrl.isNotEmpty)
                ? rawBaseUrl
                : null,
          );
          return jsonEncode({'ok': true});
        case 'webview.evalJs':
          final result =
              await ctrl.evaluateJavascript(params['script']?.toString() ?? '');
          return jsonEncode({'ok': true, 'result': result});
        case 'webview.reload':
          await ctrl.reload();
          return jsonEncode({'ok': true});
        case 'webview.goBack':
          await ctrl.goBack();
          return jsonEncode({'ok': true});
        default:
          return jsonEncode({
            'ok': false,
            'error': 'Unknown webview action: $action',
          });
      }
    } catch (e) {
      return jsonEncode({'ok': false, 'error': e.toString()});
    }
  }

  /// Convenience helper to wrap a Dart String for `dart_eval` argument passing.
  static $String wrapString(String value) => $String(value);
}
