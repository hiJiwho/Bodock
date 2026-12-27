import 'dart:typed_data';
import 'dart:async';
import 'dart:convert';
import '../services/bodock_error_sanitizer.dart';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/bodock_safe_prefs.dart';

import 'bodock_bdm_spec.dart';
import '../runtime/bodock_domains.dart';
import '../services/bodock_url_policy.dart';
import 'bodock_module_crypto.dart';
import '../standalone/bodock_host_api.dart';

/// Operating mode of Bodock Root, cleanly separating Teacher vs Classroom environments.
enum BodockOperatingMode {
  classroom,
  teacher,
}

typedef BodockRootIpcHandler = FutureOr<String> Function(String payloadJson);
typedef BodockRootIpcFallback = FutureOr<String?> Function(
  String channel,
  String payloadJson,
);
typedef BodockEventCallback = void Function(String payloadJson);
typedef BodockOpenModuleAppCallback = FutureOr<void> Function(
  String moduleId,
  Map<String, dynamic> params,
);
typedef BodockWindowOverlayCallback = FutureOr<Map<String, dynamic>> Function(
  Map<String, dynamic> config,
);
typedef BodockLaunchProcessRunner = Future<Map<String, dynamic>> Function(
  String executable,
  List<String> arguments,
  String? workingDirectory,
  bool detached,
);

/// Thrown when a module violates the Bodock 4-tier permission policy.
class BodockPermissionException implements Exception {
  final BodockTier callerTier;
  final String callerModuleId;
  final String capability;
  final String message;

  const BodockPermissionException({
    required this.callerTier,
    required this.callerModuleId,
    required this.capability,
    required this.message,
  });

  @override
  String toString() =>
      'BodockPermissionException(tier=${callerTier.name}, module=$callerModuleId, capability=$capability): $message';
}

/// Strict 4-tier permission guard enforced by [BodockRootBridge].
///
/// - `system`: ALL APIs allowed.
/// - `first`:  `auth`, `cloud-core`, `class-messaging`, `school`, `neis`,
///   `timetable`, `pen-tools`, `pdf-viewer`, `tbp-viewer`, `files-core`,
///   `scheduler`, `webview`, `kv`, `net`, `toast`, `theme`, `crypto`, `zip`,
///   `openModuleApp`, `os.openUrl`, `os.clipboard`, `os.windowOverlay`, `event`
///   allowed. `os.launchProcess` and `os.loopbackServer` are BLOCKED (system-only).
/// - `second` & `third`: ONLY public APIs allowed (`school`, `neis`, `timetable`,
///   `pen-tools`, `pdf-viewer`, `kv` scoped to `moduleId`, `toast`, `theme`,
///   `openModuleApp` for own app). HARD BLOCK `auth`, `cloud-core`,
///   `class-messaging`, `os.launchProcess`, arbitrary `fs`, `net`, `zip`,
///   `os.loopbackServer`, `os.windowOverlay`.
class BodockPermissionGuard {
  BodockPermissionGuard._();

  static const Set<String> firstAllowedCapabilities = {
    'store',
    'auth',
    'cloud-core',
    'class-messaging',
    'assessment',
    'taskdock',
    'teacher',
    'teacher-hub',
    'school',
    'neis',
    'timetable',
    'pen-tools',
    'pdf-viewer',
    'tbp-viewer',
    'files-core',
    'scheduler',
    'webview',
    'kv',
    'storage',
    'net',
    'toast',
    'theme',
    'crypto',
    'zip',
    'event',
    'openModuleApp',
    'os.openUrl',
    'os.openDeepLink',
    'os.clipboard',
    'os.windowOverlay',
    'os.platform',
    'bridge.mode',
    'bridge.hostMode',
    'host',
    'pen',
    // Verified first-party IPC method capabilities (assessment, class-msg,
    // meal-call, meal, calendar, clock, noise, cloud, drive-manager, files,
    // memo, search, teacher-hub, otp-passkey)
    'getMessages',
    'sendMessage',
    'setMessages',
    'sendClassMessage',
    'sendMealCall',
    'cancelMealCall',
    'getMeal',
    'getMonthMeals',
    'getSchedule',
    'getTimetable',
    'getCurrentSlot',
    'getProfile',
    'getState',
    'listFiles',
    'listDir',
    'getSession',
    'setSession',
    'encodeOtp',
    'decodeOtp',
  };

  static const Set<String> externalAllowedCapabilities = {
    'school',
    'neis',
    'timetable',
    'pen-tools',
    'pdf-viewer',
    'kv',
    'storage',
    'toast',
    'theme',
    'openModuleApp',
    'os.openUrl',
    'os.openDeepLink',
    'os.platform',
    'bridge.mode',
    'bridge.hostMode',
    'host',
    'pen',
  };

  /// Additional capabilities granted to external second-party Flutter modules
  /// (`*.flutter.BDM`, `tier: second`) beyond [externalAllowedCapabilities].
  /// Third-party web modules (`tier: third`) remain strictly excluded.
  static const Set<String> secondExtraAllowedCapabilities = {
    'os.clipboard',
  };

  static const Set<String> systemOnlyCapabilities = {
    'os.launchProcess',
    'os.loopbackServer',
    'fs',
    'ipc.register',
    'office-overlay',
  };

  /// Maps an IPC channel (e.g. `sys-auth.getToken`, `cloud-core.listFiles`)
  /// or bridge action (e.g. `fs.readText`, `os.launchProcess`) to a canonical
  /// capability identifier.
  /// Normalizes an IPC channel string by trimming whitespace and converting
  /// Windows backslashes (`\`) into forward slashes (`/`).
  static String normalizeChannel(String channel) {
    return channel.trim().replaceAll('\\', '/');
  }

  static String capabilityForChannel(String channel) {
    final normalized = normalizeChannel(channel);
    if (normalized.isEmpty) return '';
    // Windows drive paths (e.g. C:\Users\jiwho\x.txt) and POSIX absolute paths
    // always map to the `fs` capability (strictly system-only).
    if (RegExp(r'^[a-zA-Z]:/').hasMatch(normalized) ||
        normalized.startsWith('/')) {
      final hasNonSlash = normalized.replaceAll('/', '').isNotEmpty;
      return hasNonSlash ? 'fs' : '';
    }
    final cleaned = normalized.replaceFirst(RegExp(r'^/+'), '');
    if (cleaned.isEmpty) return '';
    final dotIdx = cleaned.indexOf('.');
    final slashIdx = cleaned.indexOf('/');
    int sepIdx = -1;
    if (dotIdx > 0 && slashIdx > 0) {
      sepIdx = dotIdx < slashIdx ? dotIdx : slashIdx;
    } else if (dotIdx > 0) {
      sepIdx = dotIdx;
    } else if (slashIdx > 0) {
      sepIdx = slashIdx;
    }
    final prefix = sepIdx > 0 ? cleaned.substring(0, sepIdx) : cleaned;
    final lowerPrefix = prefix.toLowerCase();

    if (lowerPrefix == 'os' || lowerPrefix == 'ipc') {
      return cleaned;
    }
    if (lowerPrefix == 'fs' ||
        lowerPrefix == 'net' ||
        lowerPrefix == 'kv' ||
        lowerPrefix == 'storage' ||
        lowerPrefix == 'zip' ||
        lowerPrefix == 'crypto' ||
        lowerPrefix == 'toast' ||
        lowerPrefix == 'theme' ||
        lowerPrefix == 'event' ||
        lowerPrefix == 'pen') {
      return lowerPrefix;
    }
    if (lowerPrefix == 'comcigan' ||
        lowerPrefix == 'timetabledock' ||
        lowerPrefix == 'mod-timetable') {
      return 'timetable';
    }
    if (lowerPrefix == 'drive' || lowerPrefix == 'rtdb') return 'cloud-core';
    if (lowerPrefix == 'messaging' ||
        lowerPrefix == 'eat_calls' ||
        lowerPrefix == 'eat_call' ||
        lowerPrefix == 'eat-call' ||
        lowerPrefix == 'eatcall' ||
        lowerPrefix == 'meal_calls' ||
        lowerPrefix == 'meal_call' ||
        lowerPrefix == 'meal-call' ||
        lowerPrefix == 'mealcall' ||
        lowerPrefix == 'mealcalldock' ||
        lowerPrefix == 'mod-mealcall-teacher' ||
        lowerPrefix == 'mod-msgdock-teacher' ||
        lowerPrefix == 'class-msg' ||
        lowerPrefix == 'msgdock') {
      return 'class-messaging';
    }
    if (lowerPrefix == 'meal' ||
        lowerPrefix == 'eat' ||
        lowerPrefix == 'eatdock' ||
        lowerPrefix == 'mod-meal') {
      return 'neis';
    }
    if (lowerPrefix == 'teacher' ||
        lowerPrefix == 'teacherdock' ||
        lowerPrefix == 'teacher-hub' ||
        lowerPrefix == 'mod-teacher') {
      return 'teacher-hub';
    }
    if (lowerPrefix == 'pendock' ||
        lowerPrefix == 'pen-dock' ||
        lowerPrefix == 'boardest' ||
        lowerPrefix == 'whiteboard' ||
        lowerPrefix == 'mod-pendock' ||
        lowerPrefix == 'mod-board-tools') {
      return 'pen-tools';
    }
    if (lowerPrefix == 'pdf' ||
        lowerPrefix == 'sys-pdf' ||
        lowerPrefix == 'pdf-viewer') {
      return 'pdf-viewer';
    }
    if (lowerPrefix == 'tbp' ||
        lowerPrefix == 'sys-tbp' ||
        lowerPrefix == 'tbp-viewer') {
      return 'tbp-viewer';
    }
    // Map bare first-party IPC method names to their owning system capability
    // (preserving strict blocking for second/third tiers via externalAllowedCapabilities).
    switch (lowerPrefix) {
      case 'getmessages':
      case 'sendmessage':
      case 'setmessages':
      case 'sendclassmessage':
      case 'sendmealcall':
        return 'class-messaging';
      case 'getmeal':
      case 'getmonthmeals':
      case 'getschedule':
        return 'neis';
      case 'gettimetable':
        return 'timetable';
      case 'getcurrentslot':
        return 'scheduler';
      case 'getprofile':
        return 'school';
      case 'getstate':
      case 'listfiles':
        return 'cloud-core';
      case 'listdir':
        return 'files-core';
      case 'getsession':
      case 'setsession':
      case 'encodeotp':
      case 'decodeotp':
        return 'auth';
    }
    return BodockModuleIds.canonicalize(prefix);
  }

  /// Returns `true` if [callerTier] is permitted to invoke [capability].
  static bool isAllowed(BodockTier callerTier, String capability) {
    if (callerTier == BodockTier.system) return true;
    final cap = capabilityForChannel(capability);
    if (cap.isEmpty) return false;
    if (systemOnlyCapabilities.contains(cap)) return false;

    if (callerTier == BodockTier.first) {
      return firstAllowedCapabilities.contains(cap);
    }

    if (callerTier == BodockTier.second &&
        secondExtraAllowedCapabilities.contains(cap)) {
      return true;
    }

    // third tier (and remaining second tier): strictly public allowlist only
    return externalAllowedCapabilities.contains(cap);
  }

  /// Throws [BodockPermissionException] if [callerTier] is not allowed to
  /// invoke [capability].
  static void enforce({
    required BodockTier callerTier,
    required String callerModuleId,
    required String capability,
  }) {
    if (isAllowed(callerTier, capability)) return;
    throw BodockPermissionException(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: capability,
      message:
          'Tier "${callerTier.name}" module "$callerModuleId" is not permitted to access "$capability".',
    );
  }
}

/// Domain-agnostic Root (L0) Syscall & Callback Bus with strict 4-tier security.
///
/// Contains ZERO domain knowledge (no NEIS URLs, no Google Drive endpoints,
/// no TBP schema). System modules (`*.sys.BDM`) register IPC handlers and
/// callbacks here on boot, and First/Second/Third-party modules invoke them
/// through this bus under [BodockPermissionGuard].
class BodockRootBridge {
  static const String _modePrefKey = 'bodock_operating_mode_v2';
  static const String defaultStoreRegistryUrl =
      'https://raw.githubusercontent.com/hiJiwho/Bodock/main/hosting/bodock/store/registry.json';
  static const String fallbackStoreRegistryUrl =
      'https://hijiwho.github.io/Bodock-store/registry.json';

  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final Map<String, BodockRootIpcHandler> _ipcHandlers = {};
  final Map<String, List<BodockEventCallback>> _eventListeners = {};
  final Map<int, HttpServer> _loopbackServers = {};
  final Map<int, String> _loopbackNonces = {};

  BodockOperatingMode _mode = BodockOperatingMode.classroom;
  String _clipboardFallback = '';
  Map<String, dynamic> _windowOverlayState = const {
    'enabled': false,
    'opacity': 1.0,
    'alwaysOnTop': false,
    'passThrough': false,
  };

  /// Optional host hooks (wired by BodockModuleManager / Root Shell / tests).
  BodockOpenModuleAppCallback? onOpenModuleApp;
  BodockRootIpcFallback? onFallbackIpc;
  BodockWindowOverlayCallback? onWindowOverlay;
  BodockLaunchProcessRunner? onLaunchProcess;
  Future<bool> Function(String url)? onOpenUrl;
  Future<bool> Function(String url, {String? fallbackUrl})? onOpenDeepLink;
  void Function(String message, String level)? onToast;

  @visibleForTesting
  Future<Process> Function(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    ProcessStartMode mode,
  })? processStarterOverride;

  final BodockHostMode hostMode;
  final String kernelVersion;
  final Map<String, bool> capabilities;

  BodockRootBridge({
    http.Client? httpClient,
    this.hostMode = BodockHostMode.bodockHost,
    this.kernelVersion = '0.9.8',
    Map<String, bool>? capabilities,
    this.onOpenModuleApp,
    this.onFallbackIpc,
    this.onWindowOverlay,
    this.onLaunchProcess,
    this.onOpenUrl,
    this.onOpenDeepLink,
    this.onToast,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null,
        capabilities = Map<String, bool>.unmodifiable(
          capabilities ?? hostMode.defaultCapabilities,
        );

  BodockOperatingMode get mode => _mode;

  String get modeName =>
      _mode == BodockOperatingMode.teacher ? 'teacher' : 'classroom';

  Map<String, dynamic> get windowOverlayState =>
      Map<String, dynamic>.unmodifiable(_windowOverlayState);

  Future<void> init() async {
    try {
      final prefs = await BodockSafePrefsGuard.safeGetInstance();
      final saved = prefs?.getString(_modePrefKey);
      if (saved == 'teacher') {
        _mode = BodockOperatingMode.teacher;
      } else {
        _mode = BodockOperatingMode.classroom;
      }
    } catch (e) {
      debugPrint('[BodockRootBridge] Failed to load operating mode: $e');
    }
  }

  Future<void> setMode(BodockOperatingMode next) async {
    _mode = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_modePrefKey, modeName);
    } catch (e) {
      debugPrint('[BodockRootBridge] Failed to persist operating mode: $e');
    }
    emitEvent('root.modeChanged', jsonEncode({'mode': modeName}));
  }

  // ---------------------------------------------------------------------------
  // IPC & Event Bus (System modules register handlers & callbacks here)
  // ---------------------------------------------------------------------------

  void registerIpc(
    String channel,
    BodockRootIpcHandler handler, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'ipc.register',
    );
    _ipcHandlers[channel] = handler;
  }

  void unregisterIpc(String channel) {
    _ipcHandlers.remove(channel);
  }

  bool hasIpc(String channel) => _ipcHandlers.containsKey(channel);

  List<String> get registeredIpcChannels => _ipcHandlers.keys.toList()..sort();

  Future<String> callIpc(
    String channel, [
    String payloadJson = '{}',
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  ]) async {
    final normalizedChannel = BodockPermissionGuard.normalizeChannel(channel);
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: normalizedChannel.isEmpty ? channel : normalizedChannel,
    );

    final dotChannel = normalizedChannel
        .replaceAll(RegExp(r'/+'), '.')
        .replaceAll(RegExp(r'\.{2,}'), '.');
    final handler = _ipcHandlers[channel] ??
        _ipcHandlers[normalizedChannel] ??
        _ipcHandlers[dotChannel];
    if (handler == null) {
      if (onFallbackIpc != null) {
        try {
          final fallbackRes = await onFallbackIpc!(
            dotChannel.isEmpty ? channel : dotChannel,
            payloadJson,
          );
          if (fallbackRes != null) return fallbackRes;
        } catch (e) {
          return jsonEncode({'ok': false, 'error': e.toString()});
        }
      }
      return jsonEncode({
        'ok': false,
        'error': 'IPC channel not registered: $channel',
      });
    }
    try {
      return await handler(payloadJson);
    } catch (e) {
      return jsonEncode({'ok': false, 'error': e.toString()});
    }
  }

  void onEvent(String eventName, BodockEventCallback callback) {
    _eventListeners.putIfAbsent(eventName, () => []).add(callback);
  }

  void offEvent(String eventName, BodockEventCallback callback) {
    _eventListeners[eventName]?.remove(callback);
  }

  void emitEvent(String eventName, [String payloadJson = '{}']) {
    final listeners = _eventListeners[eventName];
    if (listeners == null || listeners.isEmpty) return;
    for (final cb in List<BodockEventCallback>.from(listeners)) {
      try {
        cb(payloadJson);
      } catch (e) {
        debugPrint('[BodockRootBridge] Event listener error on $eventName: $e');
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Network Syscall
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> netFetch({
    required String method,
    required String url,
    Map<String, String>? headers,
    String? body,
    int timeoutSeconds = 15,
    bool returnBase64 = false,
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'net',
    );
    const maxResponseBytes = 16 * 1024 * 1024;
    try {
      final uri = Uri.tryParse(url.trim());
      final scheme = uri?.scheme.toLowerCase() ?? '';
      if (uri == null ||
          (scheme != 'http' && scheme != 'https') ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        return {
          'ok': false,
          'status': 0,
          'error': 'Invalid or unsupported URL',
          'body': '',
        };
      }
      final safeTimeout = Duration(seconds: timeoutSeconds.clamp(1, 120));
      final deadline = DateTime.now().add(safeTimeout);
      const maxRedirects = 5;
      var currentUri = uri;
      var currentMethod = method.toUpperCase();
      final currentHeaders = <String, String>{...?headers};
      String? currentBody = (body != null && body.isNotEmpty) ? body : null;
      http.StreamedResponse? streamed;
      for (var hop = 0; hop <= maxRedirects; hop++) {
        final hopRemaining = deadline.difference(DateTime.now());
        if (hopRemaining <= Duration.zero) {
          throw TimeoutException('Request timed out');
        }
        final req = http.Request(currentMethod, currentUri)
          ..followRedirects = false
          ..maxRedirects = 0;
        req.headers.addAll(currentHeaders);
        if (currentBody != null) req.body = currentBody;
        final candidate = await _httpClient.send(req).timeout(hopRemaining);
        String? loc;
        for (final entry in candidate.headers.entries) {
          if (entry.key.toLowerCase() == 'location') {
            loc = entry.value.trim();
            break;
          }
        }
        const redirectStatuses = {301, 302, 303, 307, 308};
        if (redirectStatuses.contains(candidate.statusCode) &&
            loc != null &&
            loc.isNotEmpty) {
          final sub = candidate.stream.listen((_) {}, onError: (_) {});
          unawaited(sub.cancel().catchError((_) {}));
          if (hop == maxRedirects) {
            return {
              'ok': false,
              'status': 0,
              'error': 'Too many redirects',
              'body': '',
            };
          }
          if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(loc)) {
            return {
              'ok': false,
              'status': 0,
              'error': 'Disallowed redirect target',
              'body': '',
            };
          }
          final Uri nextUri;
          try {
            nextUri = currentUri.resolve(loc);
          } on FormatException {
            return {
              'ok': false,
              'status': 0,
              'error': 'Disallowed redirect target',
              'body': '',
            };
          }
          final nextScheme = nextUri.scheme.toLowerCase();
          if ((nextScheme != 'http' && nextScheme != 'https') ||
              (currentUri.scheme.toLowerCase() == 'https' &&
                  nextScheme != 'https') ||
              nextUri.host.isEmpty ||
              nextUri.userInfo.isNotEmpty) {
            return {
              'ok': false,
              'status': 0,
              'error': 'Disallowed redirect target',
              'body': '',
            };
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
        streamed = candidate;
        break;
      }
      if (streamed == null) {
        return {
          'ok': false,
          'status': 0,
          'error': 'No response received',
          'body': '',
        };
      }
      final declared = streamed.contentLength;
      if (declared != null && declared > maxResponseBytes) {
        final sub = streamed.stream.listen((_) {}, onError: (_) {});
        unawaited(sub.cancel().catchError((_) {}));
        return {
          'ok': false,
          'status': 0,
          'error': 'Response exceeds maximum allowed size ($maxResponseBytes bytes)',
          'body': '',
        };
      }
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        final sub = streamed.stream.listen((_) {}, onError: (_) {});
        unawaited(sub.cancel().catchError((_) {}));
        throw TimeoutException('Request timed out');
      }
      final bodyBytes = await _readBoundedResponseStream(
        streamed.stream,
        maxBytes: maxResponseBytes,
        timeout: remaining,
      );
      return {
        'ok': streamed.statusCode >= 200 && streamed.statusCode < 300,
        'status': streamed.statusCode,
        'headers': streamed.headers,
        'body': returnBase64
            ? base64Encode(bodyBytes)
            : utf8.decode(bodyBytes, allowMalformed: true),
        if (returnBase64) 'isBase64': true,
      };
    } catch (e) {
      return {
        'ok': false,
        'status': 0,
        'error': BodockErrorSanitizer.sanitize(e),
        'body': '',
      };
    }
  }


  static Future<Uint8List> _readBoundedResponseStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    required Duration timeout,
  }) {
    final completer = Completer<Uint8List>();
    final builder = BytesBuilder(copy: false);
    var total = 0;
    StreamSubscription<List<int>>? sub;
    Timer? timer;

    void finishError(Object error) {
      if (completer.isCompleted) return;
      timer?.cancel();
      unawaited(sub?.cancel());
      completer.completeError(error);
    }

    timer = Timer(timeout, () {
      finishError(TimeoutException('Network response timed out', timeout));
    });
    sub = stream.listen(
      (chunk) {
        total += chunk.length;
        if (total > maxBytes) {
          finishError(
            FormatException('Response exceeds maximum allowed size ($maxBytes bytes)'),
          );
          return;
        }
        builder.add(chunk);
      },
      onError: finishError,
      onDone: () {
        if (completer.isCompleted) return;
        timer?.cancel();
        completer.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  // ---------------------------------------------------------------------------
  // Key-Value Storage (Automatically scoped to moduleId for external tiers)
  // ---------------------------------------------------------------------------

  String _scopedKvKey(String key, BodockTier tier, String moduleId) {
    if (tier.isExternal) {
      final safeMod = moduleId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      return 'bodock_evc_kv_mod_${safeMod}_$key';
    }
    return 'bodock_evc_kv_$key';
  }

  Future<String?> kvGet(
    String key, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'kv',
    );
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_scopedKvKey(key, callerTier, callerModuleId));
  }

  Future<void> kvSet(
    String key,
    String value, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'kv',
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scopedKvKey(key, callerTier, callerModuleId), value);
  }

  Future<void> kvRemove(
    String key, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'kv',
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_scopedKvKey(key, callerTier, callerModuleId));
  }

  // ---------------------------------------------------------------------------
  // Filesystem Syscalls (Strictly System-only — blocked for external tiers)
  // ---------------------------------------------------------------------------

  Future<bool> fsExists(
    String path, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'fs',
    );
    if (kIsWeb) return false;
    final type = await FileSystemEntity.type(path);
    return type != FileSystemEntityType.notFound;
  }

  Future<List<Map<String, dynamic>>> fsList(
    String dirPath, {
    bool recursive = false,
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'fs',
    );
    if (kIsWeb) return const [];
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const [];
    final items = <Map<String, dynamic>>[];
    await for (final entity in dir.list(recursive: recursive, followLinks: false)) {
      try {
        final stat = await entity.stat();
        final isDir = stat.type == FileSystemEntityType.directory;
        final name = entity.path.split(Platform.pathSeparator).last;
        items.add({
          'path': entity.path,
          'name': name,
          'isDir': isDir,
          'size': isDir ? 0 : stat.size,
          'modifiedMs': stat.modified.millisecondsSinceEpoch,
        });
      } catch (e) {
        debugPrint('[BodockRootBridge] Skipping unreadable dir entry ${entity.path}: $e');
      }
    }
    return items;
  }

  Future<String?> fsReadText(
    String path, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'fs',
    );
    if (kIsWeb) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  Future<bool> fsWriteText(
    String path,
    String content, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'fs',
    );
    if (kIsWeb) return false;
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return true;
  }

  Future<Uint8List?> fsReadBytes(
    String path, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'fs',
    );
    if (kIsWeb) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  Future<bool> fsWriteBytes(
    String path,
    Uint8List bytes, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'fs',
    );
    if (kIsWeb) return false;
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return true;
  }

  // ---------------------------------------------------------------------------
  // ZIP Syscalls
  // ---------------------------------------------------------------------------

  Future<Map<String, Uint8List>> zipExtract(
    Uint8List zipBytes, {
    String? destDir,
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: destDir != null ? 'fs' : 'zip',
    );
    const maxEntries = 2048;
    const maxTotalBytes = 64 * 1024 * 1024;
    _preflightRootZip(
      zipBytes,
      maxEntries: maxEntries,
      maxTotalBytes: maxTotalBytes,
    );
    final archive = ZipDecoder().decodeBytes(zipBytes);
    if (archive.length > maxEntries) {
      throw FormatException('ZIP entry count exceeds limit ($maxEntries)');
    }
    final extracted = <String, Uint8List>{};
    String? canonicalDest;
    if (destDir != null && !kIsWeb) {
      final dir = Directory(destDir);
      await dir.create(recursive: true);
      canonicalDest = dir.resolveSymbolicLinksSync();
    }

    var totalBytes = 0;
    for (final entry in archive) {
      final normalized = _validateRootZipEntryPath(entry.name);
      if (entry.isFile) {
        final data = Uint8List.fromList(entry.content as List<int>);
        totalBytes += data.length;
        if (totalBytes > maxTotalBytes) {
          throw FormatException('ZIP extracted size exceeds limit ($maxTotalBytes bytes)');
        }
        extracted[normalized] = data;
        if (canonicalDest != null) {
          final outPath =
              '$canonicalDest${Platform.pathSeparator}${normalized.replaceAll('/', Platform.pathSeparator)}';
          final resolvedOut = File(outPath).absolute.path;
          final rootPrefix = canonicalDest.endsWith(Platform.pathSeparator)
              ? canonicalDest
              : '$canonicalDest${Platform.pathSeparator}';
          if (!resolvedOut.startsWith(rootPrefix)) {
            throw FormatException('ZIP entry escapes destination: ${entry.name}');
          }
          if (FileSystemEntity.isLinkSync(resolvedOut)) {
            throw FormatException('Refusing to overwrite symlink: ${entry.name}');
          }
          final outFile = File(resolvedOut);
          await outFile.parent.create(recursive: true);
          final resolvedParent = outFile.parent.resolveSymbolicLinksSync();
          final resolvedParentWithSep =
              resolvedParent.endsWith(Platform.pathSeparator)
                  ? resolvedParent
                  : '$resolvedParent${Platform.pathSeparator}';
          if (!resolvedParentWithSep.startsWith(rootPrefix)) {
            throw FormatException(
              'ZIP entry parent escapes destination via symlink: ${entry.name}',
            );
          }
          await outFile.writeAsBytes(data, flush: true);
        }
      }
    }
    return extracted;
  }

  Uint8List zipCreate(
    Map<String, Uint8List> files, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'zip',
    );
    const maxEntries = 2048;
    const maxTotalBytes = 64 * 1024 * 1024;
    if (files.length > maxEntries) {
      throw FormatException('ZIP entry count exceeds limit ($maxEntries)');
    }
    var totalBytes = 0;
    final archive = Archive();
    for (final entry in files.entries) {
      final safeName = _validateRootZipEntryPath(entry.key);
      totalBytes += entry.value.length;
      if (totalBytes > maxTotalBytes) {
        throw FormatException('ZIP total size exceeds limit ($maxTotalBytes bytes)');
      }
      archive.addFile(ArchiveFile(safeName, entry.value.length, entry.value));
    }
    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  static final RegExp _windowsReservedNameRe = RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$',
    caseSensitive: false,
  );

  static String _validateRootZipEntryPath(String rawName) {
    final normalized = rawName.replaceAll('\\', '/');
    final segments = normalized.split('/');
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        normalized.contains('\u0000') ||
        segments.any((s) => s == '..' || s.contains(':')) ||
        RegExp(r'^[a-zA-Z]:').hasMatch(normalized)) {
      throw FormatException('Unsafe ZIP entry path: $rawName');
    }
    for (final seg in segments) {
      final trimmedSeg = seg.replaceFirst(RegExp(r'[. ]+$'), '');
      if (trimmedSeg.isNotEmpty && _windowsReservedNameRe.hasMatch(trimmedSeg)) {
        throw FormatException('Windows reserved ZIP entry path rejected: $rawName');
      }
    }
    return normalized;
  }

  static void _preflightRootZip(
    Uint8List bytes, {
    required int maxEntries,
    required int maxTotalBytes,
  }) {
    if (bytes.length < 22) {
      throw const FormatException('Invalid ZIP: missing EOCD');
    }
    final view = ByteData.sublistView(bytes);
    final minOff = bytes.length > 65557 ? bytes.length - 65557 : 0;
    var eocd = -1;
    for (var i = bytes.length - 22; i >= minOff; i--) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4B &&
          bytes[i + 2] == 0x05 &&
          bytes[i + 3] == 0x06) {
        final commentLen = view.getUint16(i + 20, Endian.little);
        if (i + 22 + commentLen == bytes.length) {
          eocd = i;
          break;
        }
      }
    }
    if (eocd < 0) {
      throw const FormatException('Invalid ZIP: EOCD signature not found');
    }
    final totalEntries = view.getUint16(eocd + 10, Endian.little);
    final cdSize = view.getUint32(eocd + 12, Endian.little);
    final cdOffset = view.getUint32(eocd + 16, Endian.little);
    if (totalEntries == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
      throw const FormatException('ZIP64 archives are not supported');
    }
    if (totalEntries > maxEntries) {
      throw FormatException('ZIP entry count exceeds limit ($maxEntries)');
    }
    if (cdOffset + cdSize > eocd) {
      throw const FormatException('Invalid ZIP central directory bounds');
    }
    var pos = cdOffset;
    final cdEnd = cdOffset + cdSize;
    var totalUncompressed = 0;
    var parsed = 0;
    while (pos + 46 <= cdEnd) {
      if (bytes[pos] != 0x50 ||
          bytes[pos + 1] != 0x4B ||
          bytes[pos + 2] != 0x01 ||
          bytes[pos + 3] != 0x02) {
        throw const FormatException('Invalid ZIP central directory entry');
      }
      final uncompressed = view.getUint32(pos + 24, Endian.little);
      final nameLen = view.getUint16(pos + 28, Endian.little);
      final extraLen = view.getUint16(pos + 30, Endian.little);
      final commentLen = view.getUint16(pos + 32, Endian.little);
      final extAttr = view.getUint32(pos + 38, Endian.little);
      if (((extAttr >> 16) & 0xF000) == 0xA000) {
        throw const FormatException('ZIP symlink entries are not allowed');
      }
      if (uncompressed == 0xFFFFFFFF) {
        throw const FormatException('ZIP64 entry size is not supported');
      }
      totalUncompressed += uncompressed;
      if (totalUncompressed > maxTotalBytes) {
        throw FormatException('ZIP uncompressed size exceeds limit ($maxTotalBytes bytes)');
      }
      if (pos + 46 + nameLen + extraLen + commentLen > cdEnd) {
        throw const FormatException('Truncated ZIP central directory entry');
      }
      if (nameLen > 0) {
        final rawEntryName = utf8.decode(
          Uint8List.sublistView(bytes, pos + 46, pos + 46 + nameLen),
          allowMalformed: true,
        );
        _validateRootZipEntryPath(rawEntryName);
      }
      parsed++;
      if (parsed > maxEntries) {
        throw FormatException('ZIP entry count exceeds limit ($maxEntries)');
      }
      pos += 46 + nameLen + extraLen + commentLen;
    }
    if (parsed != totalEntries) {
      throw const FormatException('ZIP central directory entry count mismatch');
    }
  }

  // ---------------------------------------------------------------------------
  // Crypto Syscalls (SHA-256, HMAC-SHA256, RFC 6238 TOTP)
  // ---------------------------------------------------------------------------

  String sha256Text(String text) =>
      BodockModuleCrypto.sha256Hex(Uint8List.fromList(utf8.encode(text)));

  String sha256Bytes(Uint8List bytes) => BodockModuleCrypto.sha256Hex(bytes);

  String hmacSha256(Uint8List key, Uint8List data) {
    final mac = crypto_pkg.Hmac(crypto_pkg.sha256, key);
    return mac.convert(data).toString();
  }

  String hmacSha256Text(String key, String message) => hmacSha256(
        Uint8List.fromList(utf8.encode(key)),
        Uint8List.fromList(utf8.encode(message)),
      );

  /// Generates an RFC 6238 TOTP code using HMAC-SHA1 and Base32 [secretBase32].
  String totpGenerate(
    String secretBase32, {
    int? timestampSeconds,
    int digits = 6,
    int periodSeconds = 30,
  }) {
    final key = _decodeBase32(secretBase32);
    final nowSec =
        timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final counter = nowSec ~/ periodSeconds;
    final msg = Uint8List(8);
    var c = counter;
    for (var i = 7; i >= 0; i--) {
      msg[i] = c & 0xff;
      c >>= 8;
    }
    final digest = crypto_pkg.Hmac(crypto_pkg.sha1, key).convert(msg).bytes;
    final offset = digest[digest.length - 1] & 0x0f;
    final binary = ((digest[offset] & 0x7f) << 24) |
        ((digest[offset + 1] & 0xff) << 16) |
        ((digest[offset + 2] & 0xff) << 8) |
        (digest[offset + 3] & 0xff);
    final mod = math.pow(10, digits).toInt();
    return (binary % mod).toString().padLeft(digits, '0');
  }

  /// Verifies an RFC 6238 TOTP [code] within +/- [window] time steps.
  bool totpVerify(
    String secretBase32,
    String code, {
    int? timestampSeconds,
    int window = 1,
    int digits = 6,
    int periodSeconds = 30,
  }) {
    final normalized = code.trim();
    if (normalized.length != digits) return false;
    final nowSec =
        timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    for (var step = -window; step <= window; step++) {
      final candidate = totpGenerate(
        secretBase32,
        timestampSeconds: nowSec + (step * periodSeconds),
        digits: digits,
        periodSeconds: periodSeconds,
      );
      if (candidate == normalized) return true;
    }
    return false;
  }

  static Uint8List _decodeBase32(String input) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final clean = input.toUpperCase().replaceAll(RegExp(r'[^A-Z2-7]'), '');
    final out = <int>[];
    var buffer = 0;
    var bitsLeft = 0;
    for (var i = 0; i < clean.length; i++) {
      final val = alphabet.indexOf(clean[i]);
      if (val < 0) continue;
      buffer = (buffer << 5) | val;
      bitsLeft += 5;
      if (bitsLeft >= 8) {
        bitsLeft -= 8;
        out.add((buffer >> bitsLeft) & 0xff);
      }
    }
    return Uint8List.fromList(out);
  }

  // ---------------------------------------------------------------------------
  // OS Syscalls (Launch Process, Open URL, Clipboard, Loopback, Window Overlay)
  // ---------------------------------------------------------------------------

  String platformName() {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    if (Platform.isIOS) return 'ios';
    return 'unknown';
  }

  /// Launches a native OS process (e.g. PowerPoint / HWP EXE on Windows).
  /// **STRICTLY SYSTEM-ONLY.** Blocked for `first`, `second`, and `third` tiers.
  Future<Map<String, dynamic>> osLaunchProcess(
    String executable, {
    List<String> arguments = const [],
    String? workingDirectory,
    bool detached = true,
    Duration timeout = const Duration(seconds: 30),
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'os.launchProcess',
    );
    if (onLaunchProcess != null) {
      return onLaunchProcess!(executable, arguments, workingDirectory, detached);
    }
    if (kIsWeb) {
      return {'ok': false, 'error': 'Process launch is not supported on Web.'};
    }
    final starter = processStarterOverride ?? Process.start;
    try {
      if (detached) {
        final proc = await starter(
          executable,
          arguments,
          workingDirectory: workingDirectory,
          mode: ProcessStartMode.detached,
        );
        return {'ok': true, 'pid': proc.pid};
      }
      final proc = await starter(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        mode: ProcessStartMode.normal,
      );
      final stdoutFuture = proc.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final stderrFuture = proc.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      try {
        final exitCode = await proc.exitCode.timeout(timeout);
        final stdoutStr = await stdoutFuture.timeout(
          const Duration(seconds: 2),
          onTimeout: () => '',
        );
        final stderrStr = await stderrFuture.timeout(
          const Duration(seconds: 2),
          onTimeout: () => '',
        );
        return {
          'ok': exitCode == 0,
          'exitCode': exitCode,
          'stdout': stdoutStr,
          'stderr': stderrStr,
        };
      } on TimeoutException {
        try {
          proc.kill(ProcessSignal.sigkill);
        } catch (e) {
          debugPrint('[BodockRootBridge] Failed to sigkill timed-out process: $e');
        }
        unawaited(stdoutFuture.catchError((_) => ''));
        unawaited(stderrFuture.catchError((_) => ''));
        return {
          'ok': false,
          'timedOut': true,
          'error': 'Process timed out after ${timeout.inMilliseconds}ms',
        };
      }
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  Future<bool> osOpenUrl(
    String url, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'os.openUrl',
    );
    final sanitized = BodockUrlPolicy.sanitizeExternalUrl(url);
    if (sanitized == null) {
      return false;
    }
    if (BodockUrlPolicy.isDeepLinkUrl(sanitized) && onOpenDeepLink != null) {
      return onOpenDeepLink!(sanitized);
    }
    if (onOpenUrl != null) {
      return onOpenUrl!(sanitized);
    }
    if (kIsWeb) return false;
    try {
      if (Platform.isMacOS) {
        await Process.start('open', [sanitized], mode: ProcessStartMode.detached);
        return true;
      }
      if (Platform.isWindows) {
        await Process.start(
          'rundll32.exe',
          ['url.dll,FileProtocolHandler', sanitized],
          runInShell: false,
          mode: ProcessStartMode.detached,
        );
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [sanitized], mode: ProcessStartMode.detached);
        return true;
      }
    } catch (e) {
      debugPrint('[BodockRootBridge] osOpenUrl failed: $e');
    }
    return false;
  }

  Future<bool> osOpenDeepLink(
    String url, {
    String? fallbackUrl,
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'os.openDeepLink',
    );
    final sanitizedPrimary = BodockUrlPolicy.sanitizeExternalUrl(url);
    final sanitizedFallback = fallbackUrl == null
        ? null
        : BodockUrlPolicy.sanitizeExternalUrl(fallbackUrl);
    if (sanitizedPrimary != null &&
        BodockUrlPolicy.isDeepLinkUrl(sanitizedPrimary) &&
        onOpenDeepLink != null) {
      final handled = await onOpenDeepLink!(
        sanitizedPrimary,
        fallbackUrl: sanitizedFallback,
      );
      if (handled) return true;
      if (sanitizedFallback != null) {
        return osOpenUrl(
          sanitizedFallback,
          callerTier: callerTier,
          callerModuleId: callerModuleId,
        );
      }
      return false;
    }
    final resolved = BodockUrlPolicy.resolveDeepLinkUrl(
      url,
      fallbackUrl: fallbackUrl,
    );
    if (resolved == null) return false;
    return osOpenUrl(
      resolved,
      callerTier: callerTier,
      callerModuleId: callerModuleId,
    );
  }

  Future<String> osClipboardGet({
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'os.clipboard',
    );
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      return data?.text ?? _clipboardFallback;
    } catch (_) {
      return _clipboardFallback;
    }
  }

  Future<void> osClipboardSet(
    String text, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'os.clipboard',
    );
    _clipboardFallback = text;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (e) {
      debugPrint('[BodockRootBridge] osClipboardSet failed: $e');
    }
  }

  /// Configures transparent always-on-top window overlay (e.g. for office-overlay).
  Future<Map<String, dynamic>> osWindowOverlay({
    required bool enabled,
    double? opacity,
    bool? alwaysOnTop,
    bool? passThrough,
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'os.windowOverlay',
    );
    final next = <String, dynamic>{
      'enabled': enabled,
      'opacity': opacity ?? (_windowOverlayState['opacity'] ?? 1.0),
      'alwaysOnTop': alwaysOnTop ?? enabled,
      'passThrough': passThrough ?? false,
    };
    _windowOverlayState = next;
    Map<String, dynamic> result = {'ok': true, ...next};
    if (onWindowOverlay != null) {
      result = await onWindowOverlay!(next);
    }
    emitEvent('root.windowOverlayChanged', jsonEncode(result));
    return result;
  }

  /// Opens a module's full-screen / modal app view (used by home screen widgets
  /// across `first`, `second`, and `third` tiers on tap).
  Future<Map<String, dynamic>> openModuleApp(
    String moduleId, {
    Map<String, dynamic> params = const {},
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'openModuleApp',
    );
    // External tiers may only open their own app module.
    if (callerTier.isExternal &&
        BodockModuleIds.canonicalize(moduleId) !=
            BodockModuleIds.canonicalize(callerModuleId)) {
      throw BodockPermissionException(
        callerTier: callerTier,
        callerModuleId: callerModuleId,
        capability: 'openModuleApp',
        message:
            'External module "$callerModuleId" may only open its own app (attempted "$moduleId").',
      );
    }
    if (onOpenModuleApp != null) {
      await onOpenModuleApp!(moduleId, params);
    }
    emitEvent(
      'root.openModuleApp',
      jsonEncode({'moduleId': moduleId, 'params': params}),
    );
    return {'ok': true, 'moduleId': moduleId};
  }

  void showToast(
    String message, {
    String level = 'info',
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'toast',
    );
    onToast?.call(message, level);
    emitEvent(
      'root.toast',
      jsonEncode({'message': message, 'level': level, 'from': callerModuleId}),
    );
  }

  Map<String, dynamic> getTheme({
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'theme',
    );
    return const {
      'mode': 'dark',
      'background': '#0B1020',
      'surface': '#111827',
      'card': '#161F33',
      'elevated': '#1E293B',
      'primary': '#3B82F6',
      'cyan': '#00F5D4',
      'textPrimary': '#F8FAFC',
      'textSecondary': '#94A3B8',
      'border': '#273449',
    };
  }

  /// Generates a 128-bit CSPRNG hex nonce for loopback callback path binding.
  static String generateLoopbackNonce() {
    final rng = math.Random.secure();
    final sb = StringBuffer();
    for (var i = 0; i < 16; i++) {
      sb.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// Timing-safe string equality check for loopback nonces / OAuth states.
  static bool constantTimeEquals(String a, String b) {
    final ab = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ab.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ab.length; i++) {
      diff |= ab[i] ^ bb[i];
    }
    return diff == 0;
  }

  /// BDK-R57B-08: bridge params arrive as JSON from JS modules, so numeric
  /// fields may be strings. Parse defensively instead of raw-casting.
  static double? _parseNullableDoubleValue(dynamic value) {
    if (value is num) return value.isFinite ? value.toDouble() : null;
    if (value is String) {
      final parsed = double.tryParse(value.trim());
      return (parsed != null && parsed.isFinite) ? parsed : null;
    }
    return null;
  }

  static bool? _parseNullableBoolValue(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    return null;
  }

  /// Returns the active 128-bit hex nonce for a bound loopback [port].
  String? loopbackNonceForPort(int port) => _loopbackNonces[port];

  /// Returns the exact callback URL (`http://127.0.0.1:<port>/callback/<nonce>`).
  String? loopbackCallbackUrlForPort(int port) {
    final nonce = _loopbackNonces[port];
    if (nonce == null || nonce.isEmpty || port <= 0) return null;
    return 'http://127.0.0.1:$port/callback/$nonce';
  }

  /// Starts a local loopback HTTP callback server and returns `{ok, port, nonce, callbackUrl}`.
  Future<Map<String, dynamic>> startLoopbackCallbackSession({
    int port = 0,
    required void Function(Map<String, dynamic> request) onCallback,
    String htmlResponse =
        '<html><head><meta charset="utf-8"></head><body><h3>Bodock 인증이 완료되었습니다. 이 탭을 닫아도 됩니다.</h3></body></html>',
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    final actualPort = await startLoopbackCallbackServer(
      port: port,
      onCallback: onCallback,
      htmlResponse: htmlResponse,
      callerTier: callerTier,
      callerModuleId: callerModuleId,
    );
    final nonce = actualPort > 0 ? (_loopbackNonces[actualPort] ?? '') : '';
    final callbackUrl = actualPort > 0 && nonce.isNotEmpty
        ? 'http://127.0.0.1:$actualPort/callback/$nonce'
        : '';
    return {
      'ok': actualPort > 0,
      'port': actualPort,
      'nonce': nonce,
      'callbackUrl': callbackUrl,
    };
  }

  /// Starts a local loopback HTTP callback server on 127.0.0.1 and forwards
  /// incoming requests (e.g. OAuth redirects) matching `/callback/<nonce>` to
  /// [onCallback] as JSON.
  Future<int> startLoopbackCallbackServer({
    int port = 0,
    required void Function(Map<String, dynamic> request) onCallback,
    String htmlResponse =
        '<html><head><meta charset="utf-8"></head><body><h3>Bodock 인증이 완료되었습니다. 이 탭을 닫아도 됩니다.</h3></body></html>',
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'root',
  }) async {
    BodockPermissionGuard.enforce(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'os.loopbackServer',
    );
    if (kIsWeb) return 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final actualPort = server.port;
    final nonce = generateLoopbackNonce();
    _loopbackServers[actualPort] = server;
    _loopbackNonces[actualPort] = nonce;
    unawaited(() async {
      const loopbackCsp =
          "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'";
      const callbackPrefix = '/callback/';
      try {
        await for (final req in server) {
          try {
            final host = (req.headers.value(HttpHeaders.hostHeader) ?? '').trim().toLowerCase();
            final validHost = host == '127.0.0.1:$actualPort' || host == 'localhost:$actualPort';
            final origin = (req.headers.value('origin') ?? '').trim().toLowerCase();
            final portalOrigin = BodockDomains.loginPortalBaseUrl.trim().toLowerCase();
            final badOrigin = origin.isNotEmpty &&
                (origin == 'null' ||
                    (origin != 'http://127.0.0.1:$actualPort' &&
                        origin != 'http://localhost:$actualPort' &&
                        origin != portalOrigin));
            final secFetchSite =
                (req.headers.value('sec-fetch-site') ?? '').trim().toLowerCase();
            final secFetchMode =
                (req.headers.value('sec-fetch-mode') ?? '').trim().toLowerCase();
            final badSecFetch = secFetchSite == 'cross-site' ||
                (secFetchMode == 'navigate' &&
                    secFetchSite.isNotEmpty &&
                    secFetchSite != 'same-origin' &&
                    secFetchSite != 'none');
            if (!validHost || badOrigin || badSecFetch) {
              debugPrint(
                '[BodockRootBridge] loopback rejected request '
                '(validHost=$validHost, badOrigin=$badOrigin, badSecFetch=$badSecFetch)',
              );
              req.response
                ..statusCode = HttpStatus.forbidden
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store')
                ..headers.set('Content-Security-Policy', loopbackCsp);
              await req.response.close();
              continue;
            }
            if (req.method.toUpperCase() != 'GET') {
              req.response
                ..statusCode = HttpStatus.methodNotAllowed
                ..headers.set('Allow', 'GET')
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store')
                ..headers.set('Content-Security-Policy', loopbackCsp);
              await req.response.close();
              continue;
            }
            if (req.uri.path == '/favicon.ico') {
              req.response
                ..statusCode = HttpStatus.noContent
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store');
              await req.response.close();
              continue;
            }
            final path = req.uri.path;
            final candidateNonce = path.startsWith(callbackPrefix)
                ? path.substring(callbackPrefix.length)
                : '';
            final validNonce = candidateNonce.isNotEmpty &&
                !candidateNonce.contains('/') &&
                constantTimeEquals(candidateNonce, nonce);
            if (!validNonce) {
              debugPrint(
                '[BodockRootBridge] loopback rejected invalid path/nonce',
              );
              req.response
                ..statusCode = HttpStatus.forbidden
                ..headers.set('X-Content-Type-Options', 'nosniff')
                ..headers.set('Cache-Control', 'no-store')
                ..headers.set('Content-Security-Policy', loopbackCsp);
              await req.response.close();
              continue;
            }
            final query = Map<String, String>.from(req.uri.queryParameters);
            onCallback({
              'method': req.method,
              'path': req.uri.path,
              'query': query,
              'url': req.uri.toString(),
            });
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.set('X-Content-Type-Options', 'nosniff')
              ..headers.set('Cache-Control', 'no-store')
              ..headers.set('Content-Security-Policy', loopbackCsp)
              ..headers.contentType = ContentType.html
              ..write(htmlResponse);
            await req.response.close();
          } catch (e) {
            debugPrint(
              '[BodockRootBridge] loopback callback error: ${BodockErrorSanitizer.sanitize(e)}',
            );
            try {
              req.response.statusCode = HttpStatus.internalServerError;
              await req.response.close();
            } catch (closeErr) {
              debugPrint(
                '[BodockRootBridge] loopback response close failed: ${BodockErrorSanitizer.sanitize(closeErr)}',
              );
            }
          }
        }
      } catch (e) {
        debugPrint(
          '[BodockRootBridge] loopback server stream error: ${BodockErrorSanitizer.sanitize(e)}',
        );
      } finally {
        if (identical(_loopbackServers[actualPort], server)) {
          _loopbackServers.remove(actualPort);
          _loopbackNonces.remove(actualPort);
        }
      }
    }());
    return actualPort;
  }

  Future<void> stopLoopbackCallbackServer(int port) async {
    final server = _loopbackServers.remove(port);
    _loopbackNonces.remove(port);
    await server?.close(force: true);
  }

  // ---------------------------------------------------------------------------
  // Unified JSON Bridge Dispatcher (used by BodockEvalPlugin / dart_eval)
  // ---------------------------------------------------------------------------

  /// Synchronous JSON bridge dispatch for pure/fast syscalls inside EVC modules.
  String invokeBridgeSync(
    String action,
    String payloadJson, {
    required BodockTier callerTier,
    required String callerModuleId,
  }) {
    try {
      final params = _decodeJsonMap(payloadJson);
      switch (action) {
        case 'bridge.mode':
          return jsonEncode({'ok': true, 'mode': modeName});
        case 'bridge.hostMode':
          return jsonEncode({
            'ok': true,
            'hostMode': hostMode.id,
            'kernelVersion': kernelVersion,
            'capabilities': capabilities,
          });
        case 'os.platform':
          return jsonEncode({'ok': true, 'platform': platformName()});
        case 'theme.get':
          return jsonEncode({
            'ok': true,
            'theme': getTheme(
              callerTier: callerTier,
              callerModuleId: callerModuleId,
            ),
          });
        case 'toast.show':
          showToast(
            params['message']?.toString() ?? '',
            level: params['level']?.toString() ?? 'info',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true});
        case 'clipboard.write':
        case 'os.clipboardSet':
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'os.clipboard',
          );
          unawaited(
            osClipboardSet(
              params['text']?.toString() ?? '',
              callerTier: callerTier,
              callerModuleId: callerModuleId,
            ),
          );
          return jsonEncode({'ok': true});
        case 'module.open':
          final targetId =
              params['moduleId']?.toString() ?? callerModuleId;
          final appParams = params['params'] is Map
              ? Map<String, dynamic>.from(params['params'] as Map)
              : const <String, dynamic>{};
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'openModuleApp',
          );
          if (callerTier.isExternal &&
              BodockModuleIds.canonicalize(targetId) !=
                  BodockModuleIds.canonicalize(callerModuleId)) {
            return jsonEncode({
              'ok': false,
              'error': 'External modules may only open their own app.',
            });
          }
          unawaited(
            openModuleApp(
              targetId,
              params: appParams,
              callerTier: callerTier,
              callerModuleId: callerModuleId,
            ),
          );
          return jsonEncode({'ok': true, 'moduleId': targetId});
        case 'crypto.sha256':
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'crypto',
          );
          return jsonEncode({
            'ok': true,
            'hash': sha256Text(params['text']?.toString() ?? ''),
          });
        case 'crypto.hmacSha256':
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'crypto',
          );
          return jsonEncode({
            'ok': true,
            'hash': hmacSha256Text(
              params['key']?.toString() ?? '',
              params['message']?.toString() ?? '',
            ),
          });
        case 'crypto.totpGenerate':
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'crypto',
          );
          return jsonEncode({
            'ok': true,
            'code': totpGenerate(
              params['secret']?.toString() ?? '',
              timestampSeconds: (params['timestampSeconds'] as num?)?.toInt(),
              digits: (params['digits'] as num?)?.toInt() ?? 6,
              periodSeconds: (params['periodSeconds'] as num?)?.toInt() ?? 30,
            ),
          });
        case 'crypto.totpVerify':
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'crypto',
          );
          return jsonEncode({
            'ok': true,
            'valid': totpVerify(
              params['secret']?.toString() ?? '',
              params['code']?.toString() ?? '',
              timestampSeconds: (params['timestampSeconds'] as num?)?.toInt(),
              window: (params['window'] as num?)?.toInt() ?? 1,
              digits: (params['digits'] as num?)?.toInt() ?? 6,
              periodSeconds: (params['periodSeconds'] as num?)?.toInt() ?? 30,
            ),
          });
        case 'event.emit':
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'event',
          );
          emitEvent(
            params['event']?.toString() ?? '',
            params['payload'] is String
                ? params['payload'] as String
                : jsonEncode(params['payload'] ?? const {}),
          );
          return jsonEncode({'ok': true});
        default:
          return jsonEncode({
            'ok': false,
            'error': 'Unknown sync bridge action: $action',
          });
      }
    } catch (e) {
      return jsonEncode({'ok': false, 'error': e.toString()});
    }
  }

  /// Asynchronous JSON bridge dispatch for all Root syscalls inside EVC modules.
  Future<String> invokeBridge(
    String action,
    String payloadJson, {
    required BodockTier callerTier,
    required String callerModuleId,
  }) async {
    try {
      final params = _decodeJsonMap(payloadJson);
      switch (action) {
        case 'net.fetch':
          final headersRaw = params['headers'];
          final headers = headersRaw is Map
              ? headersRaw.map((k, v) => MapEntry(k.toString(), v.toString()))
              : null;
          final res = await netFetch(
            method: params['method']?.toString() ?? 'GET',
            url: params['url']?.toString() ?? '',
            headers: headers,
            body: params['body']?.toString(),
            timeoutSeconds: (params['timeoutSeconds'] as num?)?.toInt() ?? 15,
            returnBase64: params['returnBase64'] == true,
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode(res);

        case 'kv.get':
          final val = await kvGet(
            params['key']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true, 'value': val});

        case 'kv.set':
          await kvSet(
            params['key']?.toString() ?? '',
            params['value']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true});

        case 'kv.remove':
          await kvRemove(
            params['key']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true});

        case 'fs.exists':
          final exists = await fsExists(
            params['path']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true, 'exists': exists});

        case 'fs.list':
          final items = await fsList(
            params['path']?.toString() ?? '',
            recursive: params['recursive'] == true,
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true, 'items': items});

        case 'fs.readText':
          final text = await fsReadText(
            params['path']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': text != null, 'text': text});

        case 'fs.writeText':
          final written = await fsWriteText(
            params['path']?.toString() ?? '',
            params['content']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': written});

        case 'fs.readBytes':
          final bytes = await fsReadBytes(
            params['path']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({
            'ok': bytes != null,
            'base64': bytes == null ? null : base64Encode(bytes),
          });

        case 'fs.writeBytes':
          final b64 = params['base64']?.toString() ?? '';
          final written = await fsWriteBytes(
            params['path']?.toString() ?? '',
            base64Decode(b64),
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': written});

        case 'zip.extract':
          final zipBytes = base64Decode(params['base64']?.toString() ?? '');
          final extracted = await zipExtract(
            zipBytes,
            destDir: params['destDir']?.toString(),
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({
            'ok': true,
            'files': extracted.map((k, v) => MapEntry(k, base64Encode(v))),
          });

        case 'zip.create':
          final rawFiles = params['files'] as Map? ?? const {};
          final files = <String, Uint8List>{};
          rawFiles.forEach((k, v) {
            files[k.toString()] = base64Decode(v.toString());
          });
          final out = zipCreate(
            files,
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true, 'base64': base64Encode(out)});

        case 'os.launchProcess':
          final args = (params['arguments'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const <String>[];
          final res = await osLaunchProcess(
            params['executable']?.toString() ?? '',
            arguments: args,
            workingDirectory: params['workingDirectory']?.toString(),
            detached: params['detached'] != false,
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode(res);

        case 'os.openUrl':
          final opened = await osOpenUrl(
            params['url']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': opened});

        case 'os.clipboardGet':
          final text = await osClipboardGet(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true, 'text': text});

        case 'os.clipboardSet':
          await osClipboardSet(
            params['text']?.toString() ?? '',
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode({'ok': true});

        case 'os.windowOverlay':
          final res = await osWindowOverlay(
            enabled: params['enabled'] == true,
            opacity: _parseNullableDoubleValue(params['opacity']),
            alwaysOnTop: _parseNullableBoolValue(params['alwaysOnTop']),
            passThrough: _parseNullableBoolValue(params['passThrough']),
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode(res);

        case 'os.loopbackStart':
          final eventChannel =
              params['eventName']?.toString() ?? 'root.loopbackCallback';
          final session = await startLoopbackCallbackSession(
            port: (params['port'] as num?)?.toInt() ?? 0,
            htmlResponse: params['htmlResponse']?.toString() ??
                '<html><head><meta charset="utf-8"></head><body><h3>Bodock 인증이 완료되었습니다.</h3></body></html>',
            onCallback: (req) => emitEvent(eventChannel, jsonEncode(req)),
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode(session);

        case 'os.loopbackStop':
          BodockPermissionGuard.enforce(
            callerTier: callerTier,
            callerModuleId: callerModuleId,
            capability: 'os.loopbackServer',
          );
          await stopLoopbackCallbackServer(
            (params['port'] as num?)?.toInt() ?? 0,
          );
          return jsonEncode({'ok': true});

        case 'app.open':
        case 'module.open':
        case 'openModuleApp':
          final targetId =
              params['moduleId']?.toString() ?? callerModuleId;
          final appParams = params['params'] is Map
              ? Map<String, dynamic>.from(params['params'] as Map)
              : const <String, dynamic>{};
          final res = await openModuleApp(
            targetId,
            params: appParams,
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
          return jsonEncode(res);

        case 'ipc.call':
          final explicitChannel = (params['channel'] ?? '').toString().trim();
          final rawService =
              (params['service'] ?? params['target'] ?? '').toString().trim();
          final rawMethod = (params['method'] ?? '').toString().trim();
          final cleanService = BodockPermissionGuard.normalizeChannel(rawService)
              .replaceAll(RegExp(r'^[/\.]+|[/\.]+$'), '');
          final cleanMethod = BodockPermissionGuard.normalizeChannel(rawMethod)
              .replaceAll(RegExp(r'^[/\.]+|[/\.]+$'), '');
          final rawChannel = explicitChannel.isNotEmpty
              ? explicitChannel
              : (cleanService.isNotEmpty && cleanMethod.isNotEmpty)
                  ? '$cleanService.$cleanMethod'
                  : (cleanService.isNotEmpty
                      ? cleanService
                      : (cleanMethod.isNotEmpty
                          ? cleanMethod
                          : (rawService.isNotEmpty ? rawService : rawMethod)));
          final channel = BodockPermissionGuard.normalizeChannel(rawChannel);
          final rawPayload = params.containsKey('payload')
              ? params['payload']
              : (params.containsKey('params') ? params['params'] : const {});
          final ipcPayload = rawPayload is String
              ? rawPayload
              : jsonEncode(rawPayload ?? const {});
          // Codock's generated Flutter code routes kv.* through _bodockIpcCall
          // (ipc.call); forward directly to the built-in KV handlers.
          if (channel == 'kv.get' ||
              channel == 'kv.set' ||
              channel == 'kv.remove') {
            return await invokeBridge(
              channel,
              ipcPayload,
              callerTier: callerTier,
              callerModuleId: callerModuleId,
            );
          }
          return await callIpc(
            channel.isEmpty ? rawChannel : channel,
            ipcPayload,
            callerTier,
            callerModuleId,
          );

        default:
          // Fall through to synchronous bridge actions.
          return invokeBridgeSync(
            action,
            payloadJson,
            callerTier: callerTier,
            callerModuleId: callerModuleId,
          );
      }
    } catch (e) {
      return jsonEncode({'ok': false, 'error': e.toString()});
    }
  }

  static Map<String, dynamic> _decodeJsonMap(String raw) {
    if (raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      debugPrint('[BodockRootBridge] Failed to decode bridge params JSON: $e');
    }
    return const {};
  }

  Future<void> dispose() async {
    for (final s in _loopbackServers.values) {
      await s.close(force: true);
    }
    _loopbackServers.clear();
    _loopbackNonces.clear();
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }
}
