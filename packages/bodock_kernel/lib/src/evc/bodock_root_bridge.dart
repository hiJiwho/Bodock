import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'bodock_module_crypto.dart';

/// Operating mode of Bo-dock Root, cleanly separating Teacher vs Classroom environments.
enum BodockOperatingMode {
  classroom,
  teacher,
}

typedef BodockRootIpcHandler = FutureOr<String> Function(String payloadJson);
typedef BodockEventCallback = void Function(String payloadJson);

/// Domain-agnostic Root (L0) Syscall & Callback Bus.
///
/// Contains ZERO domain knowledge (no NEIS URLs, no Google Drive endpoints,
/// no TBP schema). System modules (`.evc`) register IPC handlers and event/HTTP
/// callbacks here on boot, and First-Party modules invoke them through this bus.
class BodockRootBridge {
  static const String _modePrefKey = 'bodock_operating_mode_v2';
  static const String defaultStoreRegistryUrl =
      'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/registry.json';

  final http.Client _httpClient;
  final Map<String, BodockRootIpcHandler> _ipcHandlers = {};
  final Map<String, List<BodockEventCallback>> _eventListeners = {};
  final Map<int, HttpServer> _loopbackServers = {};

  BodockOperatingMode _mode = BodockOperatingMode.classroom;

  BodockRootBridge({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  BodockOperatingMode get mode => _mode;

  String get modeName =>
      _mode == BodockOperatingMode.teacher ? 'teacher' : 'classroom';

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_modePrefKey);
      if (saved == 'teacher') {
        _mode = BodockOperatingMode.teacher;
      } else {
        _mode = BodockOperatingMode.classroom;
      }
    } catch (_) {}
  }

  Future<void> setMode(BodockOperatingMode next) async {
    _mode = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_modePrefKey, modeName);
    } catch (_) {}
    emitEvent('root.modeChanged', jsonEncode({'mode': modeName}));
  }

  // ---------------------------------------------------------------------------
  // IPC & Callback Bus (System modules register handlers & callbacks here)
  // ---------------------------------------------------------------------------

  void registerIpc(String channel, BodockRootIpcHandler handler) {
    _ipcHandlers[channel] = handler;
  }

  void unregisterIpc(String channel) {
    _ipcHandlers.remove(channel);
  }

  bool hasIpc(String channel) => _ipcHandlers.containsKey(channel);

  Future<String> callIpc(String channel, [String payloadJson = '{}']) async {
    final handler = _ipcHandlers[channel];
    if (handler == null) {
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
  // Generic OS / Net / KV / Crypto Syscalls (Domain-agnostic)
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> netFetch({
    required String method,
    required String url,
    Map<String, String>? headers,
    String? body,
    int timeoutSeconds = 15,
  }) async {
    try {
      final uri = Uri.parse(url);
      final req = http.Request(method.toUpperCase(), uri);
      if (headers != null) req.headers.addAll(headers);
      if (body != null && body.isNotEmpty) req.body = body;
      final streamed = await _httpClient
          .send(req)
          .timeout(Duration(seconds: timeoutSeconds));
      final resp = await http.Response.fromStream(streamed);
      return {
        'ok': resp.statusCode >= 200 && resp.statusCode < 300,
        'status': resp.statusCode,
        'headers': resp.headers,
        'body': resp.body,
      };
    } catch (e) {
      return {'ok': false, 'status': 0, 'error': e.toString(), 'body': ''};
    }
  }

  Future<String?> kvGet(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('bodock_evc_kv_$key');
  }

  Future<void> kvSet(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bodock_evc_kv_$key', value);
  }

  Future<void> kvRemove(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('bodock_evc_kv_$key');
  }

  String sha256Text(String text) =>
      BodockModuleCrypto.sha256Hex(Uint8List.fromList(utf8.encode(text)));

  String platformName() {
    if (kIsWeb) return 'web';
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    if (Platform.isIOS) return 'ios';
    return 'unknown';
  }

  /// Starts a local loopback HTTP callback server on 127.0.0.1 and forwards
  /// incoming requests (e.g. OAuth redirects) to [onCallback] as JSON.
  Future<int> startLoopbackCallbackServer({
    int port = 0,
    required void Function(Map<String, dynamic> request) onCallback,
    String htmlResponse =
        '<html><body><h3>Bo-dock authentication received. You may close this tab.</h3></body></html>',
  }) async {
    if (kIsWeb) return 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final actualPort = server.port;
    _loopbackServers[actualPort] = server;
    unawaited(() async {
      await for (final req in server) {
        final query = Map<String, String>.from(req.uri.queryParameters);
        onCallback({
          'method': req.method,
          'path': req.uri.path,
          'query': query,
          'url': req.uri.toString(),
        });
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(htmlResponse);
        await req.response.close();
      }
    }());
    return actualPort;
  }

  Future<void> stopLoopbackCallbackServer(int port) async {
    final server = _loopbackServers.remove(port);
    await server?.close(force: true);
  }

  Future<void> dispose() async {
    for (final s in _loopbackServers.values) {
      await s.close(force: true);
    }
    _loopbackServers.clear();
  }
}
