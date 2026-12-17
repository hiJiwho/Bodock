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
        final bgValue = _readInt(r, s, c, 1, fallback: 0x00000000);
        final ctrl = evc.penController(controllerId);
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
        final initialUrl = _readString(r, s, c, 1);
        final initialHtml = _readString(r, s, c, 2);
        final jsChannel = _readString(
          r,
          s,
          c,
          3,
          fallback: 'BodockNativeChannel',
        );
        final ctrl = evc.webViewController(controllerId);
        return $Widget.wrap(
          BodockNativeWebView(
            controller: ctrl,
            initialUrl: initialUrl.isEmpty ? null : initialUrl,
            initialHtml: initialHtml.isEmpty ? null : initialHtml,
            jsChannelName:
                jsChannel.isEmpty ? 'BodockNativeChannel' : jsChannel,
            onJsMessage: (msg) {
              b.emitEvent('root.webviewMessage.$controllerId', msg);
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
    } catch (_) {}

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
    }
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
      return BodockEvcExecResult(ok: true, value: unwrapped);
    } catch (e) {
      unload(resolvedId);
      final rolled = await abStore.rollback(resolvedId);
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
            return BodockEvcExecResult(
              ok: true,
              value: unwrapped,
              rolledBack: true,
            );
          }
        } catch (_) {}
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
    if (!res.ok && arguments.isNotEmpty) {
      // Fallback to zero-arg buildRoot() when module doesn't accept params.
      final retry = await executeFunction(
        moduleId: moduleId,
        libraryUri: libraryUri,
        functionName: entryFunction,
      );
      if (retry.ok && retry.value is Widget) {
        return retry.value as Widget;
      }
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
  Future<BodockEvcExecResult> invokeModuleIpc(
    String moduleId,
    String method,
    Map<String, dynamic> params, {
    String? libraryUri,
  }) async {
    final resolvedId = resolveInstalledModuleId(moduleId) ?? moduleId;
    final pkgName = resolvedId.replaceAll('-', '_');
    return executeFunction(
      moduleId: resolvedId,
      libraryUri: libraryUri ?? 'package:$pkgName/main.dart',
      functionName: 'handleIpc',
      arguments: {
        'method': method,
        'payloadJson': jsonEncode(params),
      },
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
      return _handlePenAction(action, payloadJson);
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
      return _handlePenAction(action, payloadJson);
    }
    if (action.startsWith('webview.')) {
      BodockPermissionGuard.enforce(
        callerTier: callerTier,
        callerModuleId: callerModuleId,
        capability: 'webview',
      );
      return _handleWebViewAction(action, payloadJson);
    }
    return bridge.invokeBridge(
      action,
      payloadJson,
      callerTier: callerTier,
      callerModuleId: callerModuleId,
    );
  }

  String _handlePenAction(String action, String payloadJson) {
    try {
      final params = payloadJson.trim().isEmpty
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(payloadJson) as Map);
      final id = params['controllerId']?.toString() ?? 'default';
      final ctrl = penController(id);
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
      return jsonEncode({'ok': false, 'error': e.toString()});
    }
  }

  Future<String> _handleWebViewAction(String action, String payloadJson) async {
    try {
      final params = payloadJson.trim().isEmpty
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(payloadJson) as Map);
      final id = params['controllerId']?.toString() ?? 'default';
      final ctrl = webViewController(id);
      switch (action) {
        case 'webview.loadUrl':
          await ctrl.loadUrl(params['url']?.toString() ?? '');
          return jsonEncode({'ok': true});
        case 'webview.loadHtml':
          await ctrl.loadHtmlString(
            params['html']?.toString() ?? '',
            baseUrl: params['baseUrl']?.toString(),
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
