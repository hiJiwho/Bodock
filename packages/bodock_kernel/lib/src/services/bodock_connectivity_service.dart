import 'dart:async';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, VoidCallback, debugPrint, kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

/// Lightweight connectivity state tracked from real HTTP/RTDB/store outcomes
/// and a gentle capped-backoff probe when offline.
enum BodockConnectivityStatus {
  unknown,
  online,
  offline,
}

/// Lightweight online/offline tracker with zero heavy external dependencies.
///
/// Design:
/// - Driven primarily by real HTTP/RTDB/NEIS/store success & failure signals.
/// - Ignores auth/client HTTP errors (400/401/403/404/422) so permission
///   issues never masquerade as network loss.
/// - Runs a single capped-backoff periodic probe ONLY while offline
///   (15s -> 30s -> 60s), cancelled immediately upon recovery or [dispose].
/// - Invokes recovery listeners once when transitioning from offline -> online.
class BodockConnectivityService extends ChangeNotifier {
  BodockConnectivityService({
    DateTime Function()? clock,
    Future<bool> Function()? probeOverride,
    http.Client Function()? httpClientFactory,
    Duration probeTimeout = const Duration(seconds: 4),
    List<Duration>? backoffSchedule,
    this.failureThreshold = 2,
    this.enablePeriodicProbe = true,
  })  : _clock = clock ?? DateTime.now,
        _probeOverride = probeOverride,
        _httpClientFactory = httpClientFactory,
        _probeTimeout = probeTimeout,
        _backoffSchedule = backoffSchedule ??
            const <Duration>[
              Duration(seconds: 15),
              Duration(seconds: 30),
              Duration(seconds: 60),
            ];

  static final Uri _defaultProbeUri =
      Uri.parse('https://clients3.google.com/generate_204');

  final DateTime Function() _clock;
  final Future<bool> Function()? _probeOverride;
  final http.Client Function()? _httpClientFactory;
  final Duration _probeTimeout;
  final List<Duration> _backoffSchedule;

  /// Number of consecutive network failures before flipping to offline.
  final int failureThreshold;

  /// Whether to schedule a gentle backoff probe while offline.
  final bool enablePeriodicProbe;

  BodockConnectivityStatus _status = BodockConnectivityStatus.unknown;
  DateTime? _lastOnlineAt;
  DateTime? _lastOfflineAt;
  int _consecutiveFailures = 0;
  String? _lastSource;
  Timer? _probeTimer;
  int _backoffIndex = 0;
  Future<bool>? _inFlightCheck;
  bool _disposed = false;
  final List<VoidCallback> _onRecoveredListeners = <VoidCallback>[];

  BodockConnectivityStatus get status => _status;
  bool get isOffline => _status == BodockConnectivityStatus.offline;
  bool get isOnline => _status == BodockConnectivityStatus.online;
  DateTime? get lastOnlineAt => _lastOnlineAt;
  DateTime? get lastOfflineAt => _lastOfflineAt;
  int get consecutiveFailures => _consecutiveFailures;
  String? get lastSource => _lastSource;

  /// Registers a callback invoked whenever connectivity recovers
  /// (`offline -> online`).
  void addOnRecoveredListener(VoidCallback listener) {
    if (!_onRecoveredListeners.contains(listener)) {
      _onRecoveredListeners.add(listener);
    }
  }

  void removeOnRecoveredListener(VoidCallback listener) {
    _onRecoveredListeners.remove(listener);
  }

  /// Reports a successful network response from [source] (e.g. `'rtdb'`,
  /// `'neis'`, `'store'`, `'drive'`, `'probe'`).
  void reportSuccess({required String source}) {
    if (_disposed) return;
    final wasOffline = _status == BodockConnectivityStatus.offline;
    final changed = _status != BodockConnectivityStatus.online ||
        _consecutiveFailures != 0;
    _consecutiveFailures = 0;
    _backoffIndex = 0;
    _cancelProbeTimer();
    _lastOnlineAt = _clock();
    _lastSource = source;
    _status = BodockConnectivityStatus.online;

    if (changed) {
      notifyListeners();
    }
    if (wasOffline) {
      final listeners = List<VoidCallback>.from(_onRecoveredListeners);
      for (final cb in listeners) {
        try {
          cb();
        } catch (e, st) {
          debugPrint('[BodockConnectivity] onRecovered listener failed: $e\n$st');
        }
      }
    }
  }

  /// Reports a failed network attempt from [source].
  ///
  /// Non-connectivity HTTP errors (`400`, `401`, `403`, `404`, `422`) are
  /// ignored so auth/permission errors never trigger offline mode.
  void reportFailure({
    required String source,
    Object? error,
    int? statusCode,
    bool immediate = false,
  }) {
    if (_disposed) return;
    if (statusCode != null && isNonConnectivityHttpStatus(statusCode)) {
      return;
    }
    if (error != null && _looksLikeAuthError(error)) {
      return;
    }

    _consecutiveFailures += 1;
    _lastSource = source;

    final shouldFlipOffline =
        immediate || _consecutiveFailures >= failureThreshold;
    if (!shouldFlipOffline) return;

    final changed = _status != BodockConnectivityStatus.offline;
    _status = BodockConnectivityStatus.offline;
    _lastOfflineAt = _clock();
    _scheduleNextProbe();
    if (changed) {
      notifyListeners();
    }
  }

  /// Immediately runs a single lightweight connectivity check (single-flight).
  Future<bool> checkNow() {
    if (_disposed) return Future<bool>.value(false);
    final existing = _inFlightCheck;
    if (existing != null) return existing;
    if (kIsWeb && _probeOverride == null) {
      // On web, cross-origin HEAD probes are blocked by CORS; do not force
      // offline state on manual retry — rely on actual HTTP/RTDB signals.
      return Future<bool>.value(!isOffline);
    }
    final future = _executeCheckNow();
    _inFlightCheck = future;
    return future.whenComplete(() {
      if (identical(_inFlightCheck, future)) {
        _inFlightCheck = null;
      }
    });
  }

  Future<bool> _executeCheckNow() async {
    try {
      final ok = await _runProbe();
      if (_disposed) return false;
      if (ok) {
        reportSuccess(source: 'probe');
        return true;
      }
      reportFailure(source: 'probe', immediate: true);
      return false;
    } catch (e) {
      if (!_disposed) {
        reportFailure(source: 'probe', error: e, immediate: true);
      }
      return false;
    }
  }

  Future<bool> _runProbe() async {
    if (_probeOverride != null) {
      return _probeOverride();
    }
    if (kIsWeb) {
      // Avoid cross-origin CORS errors on web; rely on real HTTP/RTDB signals
      // unless a probe override is injected.
      return false;
    }
    final client = _httpClientFactory?.call() ?? http.Client();
    try {
      final response = await client
          .head(_defaultProbeUri)
          .timeout(_probeTimeout);
      return response.statusCode >= 200 && response.statusCode < 400;
    } catch (e) {
      debugPrint('[BodockConnectivity] probe failed: $e');
      return false;
    } finally {
      client.close();
    }
  }

  void _scheduleNextProbe() {
    if (!enablePeriodicProbe || _disposed || _backoffSchedule.isEmpty) return;
    if (_probeTimer?.isActive == true) return;
    final idx = _backoffIndex.clamp(0, _backoffSchedule.length - 1);
    final delay = _backoffSchedule[idx];
    if (_backoffIndex < _backoffSchedule.length - 1) {
      _backoffIndex += 1;
    }
    _probeTimer = Timer(delay, () {
      _probeTimer = null;
      if (_disposed || !isOffline) return;
      unawaited(checkNow());
    });
  }

  void _cancelProbeTimer() {
    _probeTimer?.cancel();
    _probeTimer = null;
  }

  /// Directly sets connectivity status in tests.
  @visibleForTesting
  void setStatusForTest(
    BodockConnectivityStatus next, {
    String source = 'test',
  }) {
    if (_disposed) return;
    if (next == BodockConnectivityStatus.online) {
      reportSuccess(source: source);
      return;
    }
    if (next == BodockConnectivityStatus.offline) {
      final changed = _status != BodockConnectivityStatus.offline;
      _status = BodockConnectivityStatus.offline;
      _consecutiveFailures = failureThreshold;
      _lastOfflineAt = _clock();
      _lastSource = source;
      if (changed) notifyListeners();
      return;
    }
    _cancelProbeTimer();
    _consecutiveFailures = 0;
    _status = BodockConnectivityStatus.unknown;
    _lastSource = source;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelProbeTimer();
    _onRecoveredListeners.clear();
    super.dispose();
  }

  static bool isNonConnectivityHttpStatus(int statusCode) =>
      statusCode == 400 ||
      statusCode == 401 ||
      statusCode == 403 ||
      statusCode == 404 ||
      statusCode == 422;

  static bool _looksLikeAuthError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('401') ||
        msg.contains('403') ||
        msg.contains('auth-expired') ||
        msg.contains('unauthorized') ||
        msg.contains('permission_denied');
  }

  /// Parses an ISO-8601 string, epoch milliseconds, or [DateTime] into local
  /// [DateTime]. Returns `null` if unavailable or malformed.
  static DateTime? parseCacheTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();
    if (raw is int && raw > 0) {
      return DateTime.fromMillisecondsSinceEpoch(raw).toLocal();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(raw.trim());
      if (parsed != null) return parsed.toLocal();
      final asInt = int.tryParse(raw.trim());
      if (asInt != null && asInt > 0) {
        return DateTime.fromMillisecondsSinceEpoch(asInt).toLocal();
      }
    }
    return null;
  }

  /// Extracts a cache timestamp from a payload map checking common keys.
  static DateTime? extractCacheTimestamp(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    for (final key in const <String>[
      'cachedAt',
      'updatedAt',
      'fetchedAt',
      'timestamp',
      'savedAt',
      'ts',
    ]) {
      final dt = parseCacheTimestamp(payload[key]);
      if (dt != null) return dt;
    }
    return null;
  }

  /// Formats [dt] as zero-padded `HH:MM`.
  static String formatHHMM(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  /// Formats a user-facing cache badge label such as `'캐시 데이터 · 09:30 기준'`.
  static String formatCacheLabel(DateTime? cachedAt) {
    if (cachedAt == null) return '캐시 데이터';
    return '캐시 데이터 · ${formatHHMM(cachedAt)} 기준';
  }

  /// Standard global offline banner label.
  static const String offlineBannerLabel = '오프라인 · 로컬 캐시 사용 중';

  /// Standard empty-state message when offline with no cached data.
  static const String offlineNoCacheLabel = '오프라인 · 네트워크 연결 후 다시 시도';
}
