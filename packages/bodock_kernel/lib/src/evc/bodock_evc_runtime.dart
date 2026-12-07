import 'dart:typed_data';

import 'package:dart_eval/dart_eval_bridge.dart';
import 'package:dart_eval/stdlib/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_eval/flutter_eval.dart';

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

/// Root (L0) `.evc` bytecode runtime backed by [BodockAbSlotStore] and
/// authenticated decryption ([BodockModuleCrypto]).
///
/// Automatically rolls back to the previous A/B slot if the newly activated
/// module fails to decrypt, load, or execute.
class BodockEvcRuntime {
  final BodockAbSlotStore abStore;
  final BodockRootBridge bridge;
  final String? masterKey;

  final Map<String, Runtime> _loadedRuntimes = {};

  BodockEvcRuntime({
    required this.abStore,
    required this.bridge,
    this.masterKey,
  });

  /// Unloads a cached module runtime (e.g. before a silent A/B swap).
  void unload(String moduleId) {
    _loadedRuntimes.remove(moduleId);
    abStore.markIdle(moduleId);
  }

  /// Loads and caches the active slot `.evc` runtime for [moduleId].
  /// If loading fails and a previous A/B slot exists, rolls back automatically.
  Future<Runtime?> loadModule(String moduleId) async {
    if (_loadedRuntimes.containsKey(moduleId)) {
      return _loadedRuntimes[moduleId];
    }

    try {
      final bytes = await abStore.readActiveBytecode(
        moduleId,
        masterKey: masterKey,
      );
      if (bytes == null || bytes.isEmpty) return null;
      final rt = _instantiateRuntime(bytes);
      _loadedRuntimes[moduleId] = rt;
      abStore.markInUse(moduleId);
      return rt;
    } catch (e) {
      debugPrint('[BodockEvcRuntime] Load failed for $moduleId: $e');
      final rolled = await abStore.rollback(moduleId);
      if (rolled) {
        final fallbackBytes = await abStore.readActiveBytecode(
          moduleId,
          masterKey: masterKey,
        );
        if (fallbackBytes != null && fallbackBytes.isNotEmpty) {
          final rt = _instantiateRuntime(fallbackBytes);
          _loadedRuntimes[moduleId] = rt;
          abStore.markInUse(moduleId);
          return rt;
        }
      }
      rethrow;
    }
  }

  /// Executes a top-level function inside a loaded `.evc` module.
  Future<BodockEvcExecResult> executeFunction({
    required String moduleId,
    required String libraryUri,
    required String functionName,
    Map<String, Object?> arguments = const {},
  }) async {
    try {
      final rt = await loadModule(moduleId);
      if (rt == null) {
        return BodockEvcExecResult(
          ok: false,
          error: 'Module "$moduleId" is not installed or disabled.',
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
      unload(moduleId);
      final rolled = await abStore.rollback(moduleId);
      if (rolled) {
        try {
          final rt = await loadModule(moduleId);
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

  /// Renders a Flutter [Widget] returned by `buildRoot()` inside a `.evc` module.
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
    return null;
  }

  Runtime _instantiateRuntime(Uint8List bytecode) {
    final rt = Runtime(bytecode.buffer);
    rt.addPlugin(flutterEvalPlugin);
    return rt;
  }

  /// Convenience helper to wrap a Dart String for `dart_eval` argument passing.
  static $String wrapString(String value) => $String(value);
}
