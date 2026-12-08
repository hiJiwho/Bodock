import 'package:flutter/widgets.dart';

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

/// Web stub for [BodockEvcRuntime] (flutter_eval targets native VM platforms;
/// on Web, Bo-dock runs modules via built-in Web views).
class BodockEvcRuntime {
  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final String? masterKey;

  final Map<String, BodockPenController> _penControllers = {};
  final Map<String, BodockNativeWebViewController> _webViewControllers = {};

  BodockEvcRuntime({
    required this.abStore,
    required this.bridge,
    this.masterKey,
  });

  String? resolveInstalledModuleId(String moduleId) {
    for (final candidate in BodockModuleIds.aliasesFor(moduleId)) {
      final rec = abStore.getRecord(candidate);
      if (rec != null && rec.enabled) return candidate;
    }
    return null;
  }

  BodockPenController penController(String controllerId) =>
      _penControllers.putIfAbsent(controllerId, BodockPenController.new);

  BodockNativeWebViewController webViewController(String controllerId) =>
      _webViewControllers.putIfAbsent(
        controllerId,
        BodockNativeWebViewController.new,
      );

  void unload(String moduleId) {
    for (final alias in BodockModuleIds.aliasesFor(moduleId)) {
      abStore.markIdle(alias);
    }
  }

  Future<BodockEvcExecResult> executeFunction({
    required String moduleId,
    required String libraryUri,
    required String functionName,
    Map<String, Object?> arguments = const {},
  }) async {
    return const BodockEvcExecResult(
      ok: false,
      error:
          'EVC bytecode runtime is only available on native platforms (Android/Windows/macOS/Linux).',
    );
  }

  Future<Widget?> buildModuleWidget({
    required String moduleId,
    required String libraryUri,
    String entryFunction = 'buildRoot',
    Map<String, Object?> arguments = const {},
  }) async =>
      null;

  Future<Widget?> buildModuleHomeWidget({
    required String moduleId,
    required String libraryUri,
    String entryFunction = 'buildWidget',
    int? spanX,
    int? spanY,
    Map<String, Object?> arguments = const {},
  }) async =>
      null;

  Future<BodockEvcExecResult> bootModule(
    String moduleId, {
    String? libraryUri,
  }) async =>
      const BodockEvcExecResult(
        ok: false,
        error: 'EVC bytecode runtime is not available on Web.',
      );

  Future<BodockEvcExecResult> invokeModuleIpc(
    String moduleId,
    String method,
    Map<String, dynamic> params, {
    String? libraryUri,
  }) async =>
      const BodockEvcExecResult(
        ok: false,
        error: 'EVC bytecode runtime is not available on Web.',
      );
}
