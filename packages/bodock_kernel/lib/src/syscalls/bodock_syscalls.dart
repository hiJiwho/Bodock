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
  }) : _evcRuntime = evcRuntime;

  final Future<void> Function(String moduleId, Map<String, dynamic> params)?
      onOpenModule;
  Future<bool> Function(String url, {String? fallbackUrl})? onOpenDeepLink;
  final Map<String, BodockIpcHandler> _ipcServices = {};
  final StreamController<BodockKvChange> _kvChangesController =
      StreamController<BodockKvChange>.broadcast();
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
            final raw = await rt.bridge.callIpc(channel, jsonEncode(params));
            final decoded = _tryDecodeJson(raw);
            if (_shouldFallbackFromSysBdmResult(cleanService, cleanMethod, decoded)) {
              debugPrint(
                '[BodockSyscalls] Bridge IPC "$channel" returned error/incomplete payload, falling back.',
              );
            } else {
              return decoded;
            }
          } catch (e) {
            debugPrint(
              '[BodockSyscalls] Bridge IPC "$channel" threw, falling back: $e',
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
          try {
            final invokeMethod = cleanMethod.isNotEmpty ? cleanMethod : method;
            final res = await rt.invokeModuleIpc(
              installedSysId,
              invokeMethod,
              params,
            );
            if (res.ok && res.value != null) {
              final val = res.value is String
                  ? _tryDecodeJson(res.value as String)
                  : res.value;
              if (_shouldFallbackFromSysBdmResult(
                cleanService,
                cleanMethod,
                val,
              )) {
                debugPrint(
                  '[BodockSyscalls] .sys.BDM "$installedSysId.$invokeMethod" returned '
                  'error/incomplete payload. Falling back to built-in.',
                );
              } else {
                return val;
              }
            }
            if (!res.ok) {
              debugPrint(
                '[BodockSyscalls] .sys.BDM "$installedSysId.$invokeMethod" failed '
                '(rolledBack=${res.rolledBack}): ${res.error}. Falling back to built-in.',
              );
            }
          } catch (e) {
            debugPrint(
              '[BodockSyscalls] .sys.BDM "$installedSysId.$method" threw, '
              'falling back to built-in: $e',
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

  /// Returns `true` when a `.sys.BDM` IPC result represents an error envelope,
  /// empty/unusable response, or unsupported method stub so `ipcCall` can fall
  /// back to the built-in L0 kernel handler.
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

  static bool _shouldFallbackFromSysBdmResult(
    String serviceId,
    String method,
    dynamic decoded,
  ) {
    if (decoded == null) return true;
    // BDK-R57C-01: an unawaited async result is never an authoritative answer.
    if (decoded is Future) return true;
    if (decoded is String && decoded.trim().isEmpty) return true;
    final isNeis = BodockModuleIds.aliasesFor(serviceId).contains('neis');

    if (decoded is Map) {
      if (_isFalsyOk(decoded['ok'])) return true;
      if (decoded['stub'] == true ||
          decoded['isStub'] == true ||
          decoded['placeholder'] == true) {
        return true;
      }
      final err = decoded['error'];
      if (err != null && err.toString().trim().isNotEmpty) return true;

      final origin = (decoded['origin'] ?? '').toString().trim().toLowerCase();
      if (_stubOrigins.contains(origin)) return true;

      final resultCode = (decoded['resultCode'] ?? decoded['code'] ?? '')
          .toString()
          .trim()
          .toUpperCase();
      if (resultCode.startsWith('ERROR-')) return true;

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
        return true;
      }

      final aliases = BodockModuleIds.aliasesFor(serviceId);
      final isCloud = aliases.contains('sys-drive') ||
          aliases.contains('sys-cloud') ||
          aliases.contains('cloud-core');
      if (isCloud &&
          (method == 'saveTbpLink' || method == 'updateTbpLink') &&
          decoded['file'] is! Map) {
        return true;
      }
      if (isCloud &&
          method == 'deleteTbpLink' &&
          decoded['deletedId'] == null &&
          decoded['removed'] != true) {
        return true;
      }

      if (isNeis && method == 'getMeal') {
        if (decoded.isEmpty) return true;
        if (origin == 'offline' ||
            origin == 'error' ||
            origin == 'fallback' ||
            origin.isEmpty) {
          return true;
        }
        final rawDishes = decoded['dishes'];
        final hasDishesList = rawDishes is List;
        final dishesEmpty = !hasDishesList || rawDishes.isEmpty;
        if (dishesEmpty && !(origin == 'neis' && resultCode == 'INFO-200')) {
          return true;
        }
        if (decoded.containsKey('nutritionItems') &&
            decoded['nutritionItems'] != null &&
            decoded['nutritionItems'] is! List) {
          return true;
        }
      }

      // Older `neis.sys.BDM` builds (including v2.0.0 stubs) may not implement
      // `getMonthMeals` or may return a stub/empty offline payload. Fall back
      // to the built-in L0 NEIS client so desktop monthly meal calendar
      // fetches real NEIS data.
      if (isNeis && method == 'getMonthMeals') {
        final hasMeals = decoded['meals'] is Map;
        final hasDays = decoded['days'] is List;
        if (!hasMeals && !hasDays) return true;
        final mealsMap = hasMeals ? (decoded['meals'] as Map) : const {};
        final daysList = hasDays ? (decoded['days'] as List) : const [];
        final mealsEmpty = mealsMap.isEmpty;
        final daysEmpty = daysList.isEmpty;
        if (mealsEmpty && daysEmpty) {
          // Only accept an empty month if explicitly marked as NEIS INFO-200.
          if (!(origin == 'neis' && resultCode == 'INFO-200')) {
            return true;
          }
        } else {
          final hasValidMealEntry =
              mealsMap.values.any((v) => v is Map && v.isNotEmpty) ||
              daysList.any((v) => v is Map && v.isNotEmpty);
          if (!hasValidMealEntry) return true;
        }
      }

      if (isNeis && method == 'getSchedule') {
        if (decoded['ok'] == false) return true;
        final rawEvents = decoded['events'];
        if (rawEvents is! List) return true;
        if (origin == 'offline' ||
            origin == 'error' ||
            origin == 'fallback' ||
            origin.isEmpty) {
          return true;
        }
        if (rawEvents.isEmpty && !(origin == 'neis' && resultCode == 'INFO-200')) {
          return true;
        }
      }

      // BDK-R57D-03: `neis.sys.BDM` v2.0.0 answers `getTimetable` with its echo
      // envelope (no `periods`/`days` list). Fall back to the built-in L0
      // Comcigan timetable handler for the same reason as `getSchedule`.
      if (isNeis && method == 'getTimetable') {
        if (decoded['ok'] == false) return true;
        final hasPeriods = decoded['periods'] is List;
        final hasDays = decoded['days'] is List;
        if (!hasPeriods && !hasDays) return true;
        if (origin == 'offline' ||
            origin == 'error' ||
            origin == 'fallback' ||
            origin.isEmpty) {
          return true;
        }
      }
    } else if (isNeis &&
        (method == 'getMonthMeals' ||
            method == 'getMeal' ||
            method == 'getNutrition' ||
            method == 'getSchedule' ||
            method == 'getTimetable')) {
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
