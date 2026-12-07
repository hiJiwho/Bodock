import 'package:flutter/widgets.dart';

import 'bodock_ab_slot_store.dart';
import 'bodock_root_bridge.dart';

/// Result of executing a `.evc` module entry point.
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
/// on Web, Bo-dock runs modules via Layer 2 / built-in Web views).
class BodockEvcRuntime {
  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final String? masterKey;

  BodockEvcRuntime({
    required this.abStore,
    required this.bridge,
    this.masterKey,
  });

  void unload(String moduleId) {
    abStore.markIdle(moduleId);
  }

  Future<BodockEvcExecResult> executeFunction({
    required String moduleId,
    required String libraryUri,
    required String functionName,
    Map<String, Object?> arguments = const {},
  }) async {
    return const BodockEvcExecResult(
      ok: false,
      error: 'EVC bytecode runtime is only available on native platforms (Android/Windows/macOS/Linux).',
    );
  }

  Future<Widget?> buildModuleWidget({
    required String moduleId,
    required String libraryUri,
    String entryFunction = 'buildRoot',
    Map<String, Object?> arguments = const {},
  }) async =>
      null;
}
