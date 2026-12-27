import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) '../evc/bodock_evc_runtime_web.dart';

typedef BodockIpcHandler = FutureOr<dynamic> Function(
  String method,
  Map<String, dynamic> params,
);

/// Change event emitted whenever [BodockSyscalls.kvSet] or
/// [BodockSyscalls.kvRemove] mutates a namespaced KV key.
class BodockKvChange {
  const BodockKvChange({
    required this.namespace,
    required this.key,
    this.removed = false,
  });

  final String namespace;
  final String key;
  final bool removed;
}

/// BDK-R58-01: fixed, PII-free reason codes recorded when
/// [BodockSyscalls.ipcCall] rejects a Root-Bridge / `.sys.BDM` IPC result and
/// falls back to the built-in L0 handler.
///
/// A diagnostic row stores only the module id, the method name, and one of
/// these codes — never the response body, tokens, or user data.
class BodockSysBdmFallbackReason {
  BodockSysBdmFallbackReason._();

  /// Root-Bridge IPC handler threw before returning a result.
  static const String bridgeException = 'bridge_exception';

  /// `.sys.BDM` `handleIpc` execution threw (eval error, missing entry point).
  static const String moduleException = 'module_exception';

  /// `.sys.BDM` execution reported `ok:false` (e.g. load/decrypt failure, rollback).
  static const String moduleExecError = 'module_exec_error';

  /// `.sys.BDM` returned no value at all.
  static const String nullResult = 'null_result';

  /// `.sys.BDM` returned an unresolved `Future` (never awaited).
  static const String unawaitedFuture = 'unawaited_future';

  /// `.sys.BDM` returned an empty string.
  static const String emptyString = 'empty_string';

  /// `ok:false` / `ok:0` / `ok:"false"` envelope.
  static const String okFalse = 'ok_false';

  /// Explicit `stub:true` / `isStub:true` / `placeholder:true` flag.
  static const String stubFlag = 'stub_flag';

  /// Non-empty `error` field in an otherwise positive envelope.
  static const String errorEnvelope = 'error_envelope';

  /// `origin` is stub/mock/placeholder/demo.
  static const String stubOrigin = 'stub_origin';

  /// NEIS `resultCode` starting with `ERROR-`.
  static const String errorResultCode = 'error_result_code';

  /// Echo envelope whose keys are all generic (`ok`/`module`/`method`/...).
  static const String genericEcho = 'generic_echo';

  /// Bare `{ok:true, value:null}` empty placeholder.
  static const String nullPlaceholder = 'null_placeholder';

  /// Cloud-core response missing the domain field the method promises
  /// (`file` for saveTbpLink/updateTbpLink, `deletedId`/`removed` for deleteTbpLink).
  static const String missingDomainField = 'missing_domain_field';

  /// NEIS response marked `origin: offline|error|fallback` or with no origin —
  /// not a live NEIS/Comcigan answer.
  static const String neisOriginUntrusted = 'neis_origin_untrusted';

  /// NEIS response shape is valid but carries no meal/schedule payload
  /// (and is not an explicit `INFO-200` empty answer).
  static const String neisEmptyPayload = 'neis_empty_payload';

  /// NEIS response missing the required list/map fields for the method.
  static const String neisShapeInvalid = 'neis_shape_invalid';

  /// NEIS response was not a JSON object.
  static const String neisNonMap = 'neis_non_map';

  /// BDK-R59-01: Root-Bridge IPC handler did not return within
  /// [BodockSyscalls.evcIpcTimeout] (stuck bridge handler).
  static const String bridgeTimeout = 'bridge_timeout';

  /// BDK-R59-01: `.sys.BDM` `handleIpc` did not return within
  /// [BodockSyscalls.evcIpcTimeout] (stuck network call or unresolved Future
  /// inside the module).
  static const String moduleTimeout = 'module_timeout';

  /// BDK-R59-02: a strict-object P0 system module (`auth`, `school`,
  /// `timetable`) returned a non-object payload (bare string, list, number)
  /// instead of a JSON object envelope.
  static const String nonMapResponse = 'non_map_response';
}

/// BDK-R58-01: one aggregated row of `.sys.BDM` fallback diagnostics.
///
/// Deduplicated by (moduleId, method, reason); [count] accumulates repeats.
/// Contains no payload, token, email, or user data.
class BodockSysBdmFallbackEntry {
  const BodockSysBdmFallbackEntry({
    required this.moduleId,
    required this.method,
    required this.reason,
    required this.count,
    required this.firstSeenUtc,
    required this.lastSeenUtc,
  });

  final String moduleId;
  final String method;
  final String reason;
  final int count;
  final String firstSeenUtc;
  final String lastSeenUtc;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'moduleId': moduleId,
        'method': method,
        'reason': reason,
        'count': count,
        'firstSeenUtc': firstSeenUtc,
        'lastSeenUtc': lastSeenUtc,
      };
}

class _BodockSysBdmFallbackAccumulator {
  _BodockSysBdmFallbackAccumulator({
    required this.moduleId,
    required this.method,
    required this.reason,
    required this.firstSeenUtc,
  }) : lastSeenUtc = firstSeenUtc;

  final String moduleId;
  final String method;
  final String reason;
  final String firstSeenUtc;
  String lastSeenUtc;
  int count = 1;
}

/// Bodock Layer 0 Primitive Syscalls:
///   1. sys.net (CORS-free HTTP fetch)
///   2. sys.fs  (Sandboxed KV storage)
///   3. sys.os  (Module launch / OS integration hook)
///   4. sys.ipc (Inter-module service call bus — checks installed `.sys.BDM`
///      runtime handlers first with automatic rollback & fallback to built-ins)
class BodockSyscalls {
  BodockSyscalls({
    this.onOpenModule,
    this.onOpenDeepLink,
    BodockEvcRuntime? evcRuntime,
    DateTime Function()? utcNow,
    Duration? evcIpcTimeout,
  })  : _evcRuntime = evcRuntime,
        _utcNow = utcNow ?? _systemUtcNow,
        evcIpcTimeout = evcIpcTimeout ?? defaultEvcIpcTimeout;

  static DateTime _systemUtcNow() => DateTime.now().toUtc();

  /// BDK-R59-01: default upper bound for a single Root-Bridge / `.sys.BDM`
  /// IPC call before [ipcCall] records a timeout reason and falls back to the
  /// built-in L0 handler. Generous enough for the P0 module contract's
  /// 15-second HTTP timeout plus one retry.
  static const Duration defaultEvcIpcTimeout = Duration(seconds: 30);

  /// BDK-R59-01: per-call Root-Bridge / `.sys.BDM` IPC timeout budget.
  final Duration evcIpcTimeout;

  /// BDK-R58-01: upper bound on distinct (moduleId, method, reason) diagnostic
  /// rows kept in memory so a misbehaving module cannot grow the table without
  /// limit. Events beyond the bound only increment [sysBdmFallbackDroppedCount].
  static const int maxSysBdmFallbackDiagnosticRows = 64;

  final Future<void> Function(String moduleId, Map<String, dynamic> params)?
      onOpenModule;
  Future<bool> Function(String url, {String? fallbackUrl})? onOpenDeepLink;
  final Map<String, BodockIpcHandler> _ipcServices = {};
  final StreamController<BodockKvChange> _kvChangesController =
      StreamController<BodockKvChange>.broadcast();
  final Map<String, _BodockSysBdmFallbackAccumulator> _sysBdmFallbackDiag = {};
  int _sysBdmFallbackTotalCount = 0;
  int _sysBdmFallbackDroppedCount = 0;
  final DateTime Function() _utcNow;
  BodockEvcRuntime? _evcRuntime;

  BodockEvcRuntime? get evcRuntime => _evcRuntime;

  void attachEvcRuntime(BodockEvcRuntime? runtime) {
    _evcRuntime = runtime;
  }

  /// Broadcasts an out-of-process KV mutation (e.g. after a desktop sub-window
  /// or web popup closes and `SharedPreferences.reload()` refreshes disk state)
  /// so in-process home widgets like MemoDock re-read immediately.
  void notifyKvExternalChange(String namespace, String key) {
    if (!_kvChangesController.isClosed) {
      _kvChangesController.add(
        BodockKvChange(namespace: namespace, key: key, removed: false),
      );
    }
  }

  // --- sys.ipc fallback diagnostics (BDK-R58-01) ---

  /// Total number of Root-Bridge / `.sys.BDM` IPC results rejected in favour of
  /// the built-in L0 handler since creation or the last
  /// [resetSysBdmFallbackDiagnostics].
  int get sysBdmFallbackTotalCount => _sysBdmFallbackTotalCount;

  /// Number of fallback events that were counted but not added as a new row
  /// because [maxSysBdmFallbackDiagnosticRows] was already reached.
  int get sysBdmFallbackDroppedCount => _sysBdmFallbackDroppedCount;

  /// Deduplicated fallback diagnostics: one row per unique
  /// (moduleId, method, reason) with an aggregated [BodockSysBdmFallbackEntry.count].
  /// Rows carry no response body, token, or user data.
  List<BodockSysBdmFallbackEntry> get sysBdmFallbackDiagnostics {
    final rows = _sysBdmFallbackDiag.values
        .map(
          (a) => BodockSysBdmFallbackEntry(
            moduleId: a.moduleId,
            method: a.method,
            reason: a.reason,
            count: a.count,
            firstSeenUtc: a.firstSeenUtc,
            lastSeenUtc: a.lastSeenUtc,
          ),
        )
        .toList(growable: false);
    rows.sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      if (byCount != 0) return byCount;
      final byModule = a.moduleId.compareTo(b.moduleId);
      if (byModule != 0) return byModule;
      final byMethod = a.method.compareTo(b.method);
      if (byMethod != 0) return byMethod;
      return a.reason.compareTo(b.reason);
    });
    return rows;
  }

  /// JSON-friendly snapshot of the fallback diagnostics table, safe to attach
  /// to a support report (module id, method, reason, count, UTC timestamps).
  Map<String, dynamic> sysBdmFallbackDiagnosticsSnapshot() => <String, dynamic>{
        'total': _sysBdmFallbackTotalCount,
        'dropped': _sysBdmFallbackDroppedCount,
        'rows': [for (final row in sysBdmFallbackDiagnostics) row.toJson()],
      };

  /// Clears the fallback diagnostics table (counters included).
  void resetSysBdmFallbackDiagnostics() {
    _sysBdmFallbackDiag.clear();
    _sysBdmFallbackTotalCount = 0;
    _sysBdmFallbackDroppedCount = 0;
  }

  static String _diagToken(String raw, {int maxLength = 64}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'unknown';
    return trimmed.length <= maxLength
        ? trimmed
        : trimmed.substring(0, maxLength);
  }

  /// BDK-R58-01: records one rejected `.sys.BDM` / Bridge result. Returns `true`
  /// only the first time this (moduleId, method, reason) row is seen, so the
  /// caller can emit a single debug line instead of one per repeated call.
  bool _recordSysBdmFallback({
    required String moduleId,
    required String method,
    required String reason,
  }) {
    _sysBdmFallbackTotalCount++;
    final cleanModule = _diagToken(moduleId);
    final cleanMethod = _diagToken(method);
    final cleanReason = _diagToken(reason);
    final key = '$cleanModule\u0000$cleanMethod\u0000$cleanReason';
    final nowIso = _utcNow().toUtc().toIso8601String();
    final existing = _sysBdmFallbackDiag[key];
    if (existing != null) {
      existing.count++;
      existing.lastSeenUtc = nowIso;
      return false;
    }
    if (_sysBdmFallbackDiag.length >= maxSysBdmFallbackDiagnosticRows) {
      _sysBdmFallbackDroppedCount++;
      return false;
    }
    _sysBdmFallbackDiag[key] = _BodockSysBdmFallbackAccumulator(
      moduleId: cleanModule,
      method: cleanMethod,
      reason: cleanReason,
      firstSeenUtc: nowIso,
    );
    return true;
  }

  void _logSysBdmFallback({
    required String source,
    required String moduleId,
    required String method,
    required String reason,
  }) {
    final isFirst = _recordSysBdmFallback(
      moduleId: moduleId,
      method: method,
      reason: reason,
    );
    if (isFirst) {
      debugPrint(
        '[BodockSyscalls] $source rejected ($reason), falling back to built-in L0 '
        '[module=$moduleId method=$method].',
      );
    }
  }

  // --- 4. sys.ipc ---
  void registerService(String serviceId, BodockIpcHandler handler) {
    _ipcServices[serviceId] = handler;
  }

  bool hasService(String serviceId) {
    for (final alias in BodockModuleIds.aliasesFor(serviceId)) {
      if (_ipcServices.containsKey(alias)) return true;
    }
    return false;
  }

  List<String> get registeredServices => _ipcServices.keys.toList()..sort();

  Future<dynamic> ipcCall(
    String serviceId,
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    final rt = _evcRuntime;
    if (rt != null) {
      // Priority 1: Live handler registered on BodockRootBridge by a booted .sys.BDM
      final cleanService = serviceId
          .trim()
          .replaceAll('\\', '/')
          .replaceAll(RegExp(r'^[/\.]+|[/\.]+$'), '');
      final cleanMethod = method
          .trim()
          .replaceAll('\\', '/')
          .replaceAll(RegExp(r'^[/\.]+|[/\.]+$'), '')
          .replaceAll(RegExp(r'/+'), '.');
      if (cleanService.isNotEmpty && cleanMethod.isNotEmpty) {
        for (final alias in BodockModuleIds.aliasesFor(cleanService)) {
          final channel = '$alias.$cleanMethod';
          if (rt.bridge.hasIpc(channel)) {
            try {
              // BDK-R59-01: bound a stuck bridge handler so the P0 call still
              // falls through to the built-in L0 handler.
              final raw = await rt.bridge
                  .callIpc(channel, jsonEncode(params))
                  .timeout(evcIpcTimeout);
              final decoded = _tryDecodeJson(raw);
              final reason =
                  _sysBdmFallbackReason(cleanService, cleanMethod, decoded);
              if (reason != null) {
                _logSysBdmFallback(
                  source: 'Bridge IPC "$channel"',
                  moduleId: alias,
                  method: cleanMethod,
                  reason: reason,
                );
              } else {
                return decoded;
              }
            } on TimeoutException {
              _logSysBdmFallback(
                source: 'Bridge IPC "$channel"',
                moduleId: alias,
                method: cleanMethod,
                reason: BodockSysBdmFallbackReason.bridgeTimeout,
              );
            } catch (_) {
              // BDK-R58-01: never record or print the exception text — it may
              // echo request payloads or tokens. The reason code is enough.
              _logSysBdmFallback(
                source: 'Bridge IPC "$channel"',
                moduleId: alias,
                method: cleanMethod,
                reason: BodockSysBdmFallbackReason.bridgeException,
              );
            }
          }
        }
      }

      // Priority 2: Installed .sys.BDM module `handleIpc(method, payloadJson)`
      // (BodockEvcRuntime automatically rolls back A/B slots on failure).
      final installedSysId = rt.resolveInstalledModuleId(serviceId);
      if (installedSysId != null) {
        final rec = rt.abStore.getRecord(installedSysId);
        if (rec != null &&
            BodockTier.fromString(rec.tier) == BodockTier.system) {
          final invokeMethod = cleanMethod.isNotEmpty ? cleanMethod : method;
          final source = '.sys.BDM "$installedSysId.$invokeMethod"';
          try {
            // BDK-R59-01: a `.sys.BDM` `handleIpc` that never completes (e.g.
            // a network call without a timeout, or an unresolved Future) must
            // not hang the P0 call forever — time out and use built-in L0.
            final res = await rt
                .invokeModuleIpc(
                  installedSysId,
                  invokeMethod,
                  params,
                )
                .timeout(evcIpcTimeout);
            if (!res.ok) {
              _logSysBdmFallback(
                source: '$source${res.rolledBack ? ' (rolledBack)' : ''}',
                moduleId: installedSysId,
                method: invokeMethod,
                reason: BodockSysBdmFallbackReason.moduleExecError,
              );
            } else if (res.value == null) {
              _logSysBdmFallback(
                source: source,
                moduleId: installedSysId,
                method: invokeMethod,
                reason: BodockSysBdmFallbackReason.nullResult,
              );
            } else {
              final val = res.value is String
                  ? _tryDecodeJson(res.value as String)
                  : res.value;
              final reason =
                  _sysBdmFallbackReason(cleanService, cleanMethod, val);
              if (reason != null) {
                _logSysBdmFallback(
                  source: source,
                  moduleId: installedSysId,
                  method: invokeMethod,
                  reason: reason,
                );
              } else {
                return val;
              }
            }
          } on TimeoutException {
            _logSysBdmFallback(
              source: source,
              moduleId: installedSysId,
              method: invokeMethod,
              reason: BodockSysBdmFallbackReason.moduleTimeout,
            );
          } catch (_) {
            // BDK-R58-01: exception text can embed payload data; log the code only.
            _logSysBdmFallback(
              source: source,
              moduleId: installedSysId,
              method: invokeMethod,
              reason: BodockSysBdmFallbackReason.moduleException,
            );
          }
        }
      }
    }

    // Priority 3: Built-in L0 fallback handler (supports canonical & legacy IDs)
    for (final alias in BodockModuleIds.aliasesFor(serviceId)) {
      final handler = _ipcServices[alias];
      if (handler != null) {
        return await handler(method, params);
      }
    }

    throw StateError('Bodock IPC service not registered: $serviceId');
  }

  /// Classifies a `.sys.BDM` / Root-Bridge IPC result.
  ///
  /// Returns `null` when a real domain answer should be adopted; otherwise a
  /// [BodockSysBdmFallbackReason] code so `ipcCall` can record *why* it fell
  /// back to the built-in L0 kernel handler (BDK-R58-01).
  static String? _sysBdmFallbackReason(
    String serviceId,
    String method,
    dynamic decoded,
  ) {
    if (decoded == null) return BodockSysBdmFallbackReason.nullResult;
    // BDK-R57C-01: an unawaited async result is never an authoritative answer.
    if (decoded is Future) return BodockSysBdmFallbackReason.unawaitedFuture;
    if (decoded is String && decoded.trim().isEmpty) {
      return BodockSysBdmFallbackReason.emptyString;
    }
    final isNeis = BodockModuleIds.aliasesFor(serviceId).contains('neis');
    final canonicalService =
        BodockModuleIds.canonicalize(serviceId).toLowerCase();

    if (decoded is Map) {
      if (_isFalsyOk(decoded['ok'])) return BodockSysBdmFallbackReason.okFalse;
      if (decoded['stub'] == true ||
          decoded['isStub'] == true ||
          decoded['placeholder'] == true) {
        return BodockSysBdmFallbackReason.stubFlag;
      }
      final err = decoded['error'];
      if (err != null && err.toString().trim().isNotEmpty) {
        return BodockSysBdmFallbackReason.errorEnvelope;
      }

      final origin = (decoded['origin'] ?? '').toString().trim().toLowerCase();
      if (_stubOrigins.contains(origin)) {
        return BodockSysBdmFallbackReason.stubOrigin;
      }

      final resultCode = (decoded['resultCode'] ?? decoded['code'] ?? '')
          .toString()
          .trim()
          .toUpperCase();
      if (resultCode.startsWith('ERROR-')) {
        return BodockSysBdmFallbackReason.errorResultCode;
      }

      // Reject generic echo stubs like `{ok: true, service: 'sys-cloud', method: '...'}`
      // or the store `cloud-core.sys.BDM` stub `{ok: true, module: 'cloud-core', method: '...'}`
      // (BDK-R57C-02) that carry no domain payload keys so built-in L0 handlers still execute.
      // BDK-R57D-01: store `neis.sys.BDM` echoes add `kstDate` (and `timetable`
      // adds `kstWeekday`), so those metadata keys stay inside the generic set.
      // BDK-R57D-02: KV-backed store stubs answer with an empty placeholder
      // `{ok: true, value: null}`; treat a null `value` as non-domain metadata.
      if (decoded.isNotEmpty &&
          decoded.keys.every(
            (k) =>
                _genericStubEnvelopeKeys.contains(k.toString()) ||
                (k.toString() == _emptyPlaceholderValueKey &&
                    decoded[k] == null),
          )) {
        final hasNullValuePlaceholder = decoded.keys.any(
          (k) =>
              k.toString() == _emptyPlaceholderValueKey && decoded[k] == null,
        );
        return hasNullValuePlaceholder
            ? BodockSysBdmFallbackReason.nullPlaceholder
            : BodockSysBdmFallbackReason.genericEcho;
      }

      final aliases = BodockModuleIds.aliasesFor(serviceId);
      final isCloud = aliases.contains('sys-drive') ||
          aliases.contains('sys-cloud') ||
          aliases.contains('cloud-core');
      if (isCloud &&
          (method == 'saveTbpLink' || method == 'updateTbpLink') &&
          decoded['file'] is! Map) {
        return BodockSysBdmFallbackReason.missingDomainField;
      }
      if (isCloud &&
          method == 'deleteTbpLink' &&
          decoded['deletedId'] == null &&
          decoded['removed'] != true) {
        return BodockSysBdmFallbackReason.missingDomainField;
      }

      if (isNeis && method == 'getMeal') {
        if (decoded.isEmpty) return BodockSysBdmFallbackReason.neisEmptyPayload;
        if (origin == 'offline' ||
            origin == 'error' ||
            origin == 'fallback' ||
            origin.isEmpty) {
          return BodockSysBdmFallbackReason.neisOriginUntrusted;
        }
        final rawDishes = decoded['dishes'];
        final hasDishesList = rawDishes is List;
        final dishesEmpty = !hasDishesList || rawDishes.isEmpty;
        if (dishesEmpty && !(origin == 'neis' && resultCode == 'INFO-200')) {
          return BodockSysBdmFallbackReason.neisEmptyPayload;
        }
        if (decoded.containsKey('nutritionItems') &&
            decoded['nutritionItems'] != null &&
            decoded['nutritionItems'] is! List) {
          return BodockSysBdmFallbackReason.neisShapeInvalid;
        }
      }

      // Older `neis.sys.BDM` builds (including v2.0.0 stubs) may not implement
      // `getMonthMeals` or may return a stub/empty offline payload. Fall back
      // to the built-in L0 NEIS client so desktop monthly meal calendar
      // fetches real NEIS data.
      if (isNeis && method == 'getMonthMeals') {
        final hasMeals = decoded['meals'] is Map;
        final hasDays = decoded['days'] is List;
        if (!hasMeals && !hasDays) {
          return BodockSysBdmFallbackReason.neisShapeInvalid;
        }
        final mealsMap = hasMeals ? (decoded['meals'] as Map) : const {};
        final daysList = hasDays ? (decoded['days'] as List) : const [];
        final mealsEmpty = mealsMap.isEmpty;
        final daysEmpty = daysList.isEmpty;
        if (mealsEmpty && daysEmpty) {
          // Only accept an empty month if explicitly marked as NEIS INFO-200.
          if (!(origin == 'neis' && resultCode == 'INFO-200')) {
            return BodockSysBdmFallbackReason.neisEmptyPayload;
          }
        } else {
          final hasValidMealEntry =
              mealsMap.values.any((v) => v is Map && v.isNotEmpty) ||
              daysList.any((v) => v is Map && v.isNotEmpty);
          if (!hasValidMealEntry) {
            return BodockSysBdmFallbackReason.neisEmptyPayload;
          }
        }
      }

      if (isNeis && method == 'getSchedule') {
        if (decoded['ok'] == false) return BodockSysBdmFallbackReason.okFalse;
        final rawEvents = decoded['events'];
        if (rawEvents is! List) {
          return BodockSysBdmFallbackReason.neisShapeInvalid;
        }
        if (origin == 'offline' ||
            origin == 'error' ||
            origin == 'fallback' ||
            origin.isEmpty) {
          return BodockSysBdmFallbackReason.neisOriginUntrusted;
        }
        if (rawEvents.isEmpty && !(origin == 'neis' && resultCode == 'INFO-200')) {
          return BodockSysBdmFallbackReason.neisEmptyPayload;
        }
      }

      // BDK-R57D-03: `neis.sys.BDM` v2.0.0 answers `getTimetable` with its echo
      // envelope (no `periods`/`days` list). Fall back to the built-in L0
      // Comcigan timetable handler for the same reason as `getSchedule`.
      if (isNeis && method == 'getTimetable') {
        if (decoded['ok'] == false) return BodockSysBdmFallbackReason.okFalse;
        final hasPeriods = decoded['periods'] is List;
        final hasDays = decoded['days'] is List;
        if (!hasPeriods && !hasDays) {
          return BodockSysBdmFallbackReason.neisShapeInvalid;
        }
        if (origin == 'offline' ||
            origin == 'error' ||
            origin == 'fallback' ||
            origin.isEmpty) {
          return BodockSysBdmFallbackReason.neisOriginUntrusted;
        }
      }
    } else if (isNeis &&
        (method == 'getMonthMeals' ||
            method == 'getMeal' ||
            method == 'getNutrition' ||
            method == 'getSchedule' ||
            method == 'getTimetable')) {
      return BodockSysBdmFallbackReason.neisNonMap;
    } else if (_strictMapResponseModules.contains(canonicalService)) {
      // BDK-R59-02: `auth`/`school`/`timetable` methods always answer a JSON
      // object. A bare string/list/number (e.g. a raw error string or `[1,2]`)
      // is a broken contract and must not be adopted in place of L0.
      return BodockSysBdmFallbackReason.nonMapResponse;
    }
    return null;
  }

  /// BDK-R59-02: P0 system modules whose every IPC method returns a JSON object
  /// envelope. `cloud-core` (`sys-rtdb.get`) is intentionally excluded because
  /// raw RTDB values may be lists or primitives.
  static const Set<String> _strictMapResponseModules = <String>{
    'auth',
    'school',
    'timetable',
  };

  /// `origin` values that mark a response as a stub/mock payload.
  static const Set<String> _stubOrigins = <String>{
    'stub',
    'mock',
    'placeholder',
    'demo',
  };

  static const Set<String> _genericStubEnvelopeKeys = <String>{
    'ok',
    'service',
    'module',
    'method',
    'version',
    'message',
    'origin',
    'stub',
    'isStub',
    'placeholder',
    // BDK-R57D-01: the store `neis`/`timetable` stubs append Korean-date
    // metadata to their echo envelope (`kstDate`/`kstWeekday`).
    'kstDate',
    'kstWeekday',
  };

  /// BDK-R57D-02: a payload key that, when its value is `null`, carries no
  /// domain data (`{ok: true, value: null}` empty placeholder from KV-backed
  /// store stubs).
  static const String _emptyPlaceholderValueKey = 'value';

  static bool _isFalsyOk(dynamic okValue) {
    if (okValue == false || okValue == 0) return true;
    if (okValue is String && okValue.trim().toLowerCase() == 'false') {
      return true;
    }
    return false;
  }

  static dynamic _tryDecodeJson(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return raw;
    try {
      return jsonDecode(trimmed);
    } catch (_) {
      return raw;
    }
  }

  /// Optional HTTP client override for deterministic mock testing of `netFetch`.
  http.Client? httpClientOverride;

  /// Optional factory used by `netFetch` when [httpClientOverride] is `null`.
  @visibleForTesting
  http.Client Function()? ephemeralHttpClientFactory;

  static const int _maxNetFetchBytes = 10 * 1024 * 1024;
  static const int _maxNetFetchRedirects = 5;
  static const Set<int> _redirectStatusCodes = {301, 302, 303, 307, 308};

  static String? _headerIgnoreCase(Map<String, String> headers, String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) return entry.value;
    }
    return null;
  }

  Future<List<int>> _readBoundedNetFetchStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    required DateTime deadline,
  }) async {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      final sub = stream.listen((_) {}, onError: (_) {});
      unawaited(sub.cancel().catchError((_) {}));
      throw TimeoutException('netFetch timed out');
    }
    final completer = Completer<List<int>>();
    final builder = BytesBuilder(copy: false);
    late final StreamSubscription<List<int>> sub;
    final timer = Timer(remaining, () {
      if (!completer.isCompleted) {
        completer.completeError(TimeoutException('netFetch timed out'));
        unawaited(sub.cancel().catchError((_) {}));
      }
    });
    sub = stream.listen(
      (chunk) {
        if (builder.length + chunk.length > maxBytes) {
          timer.cancel();
          if (!completer.isCompleted) {
            completer.completeError(
              StateError('Response exceeds maximum allowed size ($maxBytes bytes)'),
            );
          }
          unawaited(sub.cancel().catchError((_) {}));
          return;
        }
        builder.add(chunk);
      },
      onDone: () {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      onError: (Object err, StackTrace st) {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  // --- 1. sys.net ---
  Future<Map<String, dynamic>> netFetch(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 15),
    int maxBytes = _maxNetFetchBytes,
  }) async {
    final initialUri = Uri.tryParse(url);
    if (maxBytes <= 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'Must be positive');
    }
    if (initialUri == null ||
        !initialUri.hasScheme ||
        (initialUri.scheme != 'http' && initialUri.scheme != 'https') ||
        initialUri.host.isEmpty ||
        initialUri.userInfo.isNotEmpty) {
      throw ArgumentError.value(url, 'url', 'Only http/https URLs with a valid host are allowed');
    }
    final deadline = DateTime.now().add(timeout);
    var currentUri = initialUri;
    var currentMethod = method.toUpperCase();
    var currentBody = body;
    final currentHeaders = Map<String, String>.from(headers ?? const {});
    final injectedClient = httpClientOverride;
    final ownedClient = injectedClient == null
        ? (ephemeralHttpClientFactory?.call() ?? http.Client())
        : null;
    final effectiveClient = injectedClient ?? ownedClient!;
    try {
      http.StreamedResponse? finalStreamed;
      for (var hop = 0; hop <= _maxNetFetchRedirects; hop++) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          throw TimeoutException('netFetch timed out');
        }
        final req = http.Request(currentMethod, currentUri)
          ..followRedirects = false
          ..headers.addAll(currentHeaders);
        if (currentBody != null &&
            currentMethod != 'GET' &&
            currentMethod != 'HEAD') {
          req.body = currentBody;
        }
        final candidate = await effectiveClient.send(req).timeout(remaining);
        final loc = _headerIgnoreCase(candidate.headers, 'location')?.trim();
        final isRedirect =
            _redirectStatusCodes.contains(candidate.statusCode) &&
            loc != null &&
            loc.isNotEmpty;
        if (isRedirect) {
          final sub = candidate.stream.listen((_) {}, onError: (_) {});
          unawaited(sub.cancel().catchError((_) {}));
          if (hop == _maxNetFetchRedirects) {
            throw StateError('Too many redirects');
          }
          if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(loc)) {
            throw StateError('Disallowed redirect target');
          }
          final Uri nextUri;
          try {
            nextUri = currentUri.resolve(loc);
          } on FormatException {
            throw StateError('Disallowed redirect target');
          }
          final nextScheme = nextUri.scheme.toLowerCase();
          if ((nextScheme != 'https' && nextScheme != 'http') ||
              (currentUri.scheme.toLowerCase() == 'https' &&
                  nextScheme != 'https') ||
              nextUri.host.isEmpty ||
              nextUri.userInfo.isNotEmpty) {
            throw StateError('Disallowed redirect target');
          }
          final sameOrigin =
              nextScheme == currentUri.scheme.toLowerCase() &&
              nextUri.host.toLowerCase() == currentUri.host.toLowerCase() &&
              nextUri.port == currentUri.port;
          if (!sameOrigin) {
            currentHeaders.removeWhere((k, _) {
              final kl = k.toLowerCase();
              return kl == 'authorization' ||
                  kl == 'cookie' ||
                  kl == 'proxy-authorization' ||
                  kl == 'host';
            });
          }
          if ((candidate.statusCode == 303 && currentMethod != 'HEAD') ||
              ((candidate.statusCode == 301 || candidate.statusCode == 302) &&
                  currentMethod == 'POST')) {
            currentMethod = 'GET';
            currentBody = null;
            currentHeaders.removeWhere((k, _) {
              final kl = k.toLowerCase();
              return kl == 'content-type' ||
                  kl == 'content-length' ||
                  kl == 'content-encoding' ||
                  kl == 'content-language' ||
                  kl == 'content-location';
            });
          }
          currentUri = nextUri;
          continue;
        }
        finalStreamed = candidate;
        break;
      }
      final resp = finalStreamed!;
      final declared = resp.contentLength;
      if (declared != null && declared > maxBytes) {
        final sub = resp.stream.listen((_) {}, onError: (_) {});
        unawaited(sub.cancel().catchError((_) {}));
        throw StateError('Response exceeds maximum allowed size ($maxBytes bytes)');
      }
      final bodyBytes = await _readBoundedNetFetchStream(
        resp.stream,
        maxBytes: maxBytes,
        deadline: deadline,
      );
      return {
        'status': resp.statusCode,
        'headers': resp.headers,
        'body': utf8.decode(bodyBytes, allowMalformed: true),
      };
    } finally {
      ownedClient?.close();
    }
  }

  // --- 2. sys.fs (KV) ---
  /// Broadcast stream of local KV writes/removals for reactive UI updates.
  Stream<BodockKvChange> get kvChanges => _kvChangesController.stream;

  /// Reloads SharedPreferences from underlying storage (e.g. localStorage
  /// updated by another browser popup/tab on Flutter Web).
  Future<void> reloadStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
    } catch (e) {
      debugPrint('[BodockSyscalls] reloadStorage failed: $e');
    }
  }

  Future<dynamic> kvGet(String namespace, String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('bodock_kv_${namespace}_$key');
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  Future<void> kvSet(String namespace, String key, dynamic value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bodock_kv_${namespace}_$key', jsonEncode(value));
    if (!_kvChangesController.isClosed) {
      _kvChangesController.add(
        BodockKvChange(namespace: namespace, key: key),
      );
    }
  }

  Future<void> kvRemove(String namespace, String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('bodock_kv_${namespace}_$key');
    if (!_kvChangesController.isClosed) {
      _kvChangesController.add(
        BodockKvChange(namespace: namespace, key: key, removed: true),
      );
    }
  }

  Future<void> kvClear(String namespace) async {
    final prefs = await SharedPreferences.getInstance();
    final prefix = 'bodock_kv_${namespace}_';
    final keysToRemove = prefs
        .getKeys()
        .where((k) => k.startsWith(prefix))
        .toList(growable: false);
    for (final fullKey in keysToRemove) {
      await prefs.remove(fullKey);
      if (!_kvChangesController.isClosed) {
        _kvChangesController.add(
          BodockKvChange(
            namespace: namespace,
            key: fullKey.substring(prefix.length),
            removed: true,
          ),
        );
      }
    }
  }

  // --- 3. sys.os ---
  Future<void> openModule(
    String moduleId, [
    Map<String, dynamic> params = const {},
  ]) async {
    if (onOpenModule != null) {
      await onOpenModule!(moduleId, params);
    }
  }

  /// Releases resources owned by this syscalls instance (idempotent).
  void dispose() {
    if (!_kvChangesController.isClosed) {
      _kvChangesController.close();
    }
  }
}
