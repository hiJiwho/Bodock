import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

typedef BodockIpcHandler = FutureOr<dynamic> Function(
  String method,
  Map<String, dynamic> params,
);

/// Bo-dock Layer 0 Primitive Syscalls:
///   1. sys.net (CORS-free HTTP fetch)
///   2. sys.fs  (Sandboxed KV storage)
///   3. sys.os  (Module launch / OS integration hook)
///   4. sys.ipc (Inter-module service call bus)
class BodockSyscalls {
  BodockSyscalls({this.onOpenModule});

  final Future<void> Function(String moduleId, Map<String, dynamic> params)?
      onOpenModule;
  final Map<String, BodockIpcHandler> _ipcServices = {};

  // --- 4. sys.ipc ---
  void registerService(String serviceId, BodockIpcHandler handler) {
    _ipcServices[serviceId] = handler;
  }

  bool hasService(String serviceId) => _ipcServices.containsKey(serviceId);

  List<String> get registeredServices => _ipcServices.keys.toList()..sort();

  Future<dynamic> ipcCall(
    String serviceId,
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    final handler = _ipcServices[serviceId];
    if (handler == null) {
      throw StateError('Bo-dock IPC service not registered: $serviceId');
    }
    return await handler(method, params);
  }

  // --- 1. sys.net ---
  Future<Map<String, dynamic>> netFetch(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
  }) async {
    final uri = Uri.parse(url);
    final req = http.Request(method.toUpperCase(), uri);
    if (headers != null) req.headers.addAll(headers);
    if (body != null) req.body = body;
    final streamed = await req.send().timeout(const Duration(seconds: 15));
    final resp = await http.Response.fromStream(streamed);
    return {
      'status': resp.statusCode,
      'headers': resp.headers,
      'body': resp.body,
    };
  }

  // --- 2. sys.fs (KV) ---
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
  }

  Future<void> kvRemove(String namespace, String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('bodock_kv_${namespace}_$key');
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
}
