import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../evc/bodock_bdm_spec.dart';
import '../syscalls/bodock_syscalls.dart';

/// Standard error code returned when a module invokes a Bo-dock host-only API
/// while running inside a Standalone app.
const String kBodockHostApiUnavailableCode = 'E_HOST_API_UNAVAILABLE';

/// Standard user-facing Korean message returned when a host-only API is invoked
/// in Standalone mode.
const String kBodockHostApiUnavailableMessage =
    '이 기능은 Standalone 앱에서 사용할 수 없습니다.';

/// Host runtime mode distinguishing full Bo-dock shell hosting (`full`) from
/// a detached Standalone app host (`standalone`).
enum BodockHostMode {
  bodockHost,
  standalone;

  /// Wire identifier (`'full'` or `'standalone'`) used in bridge / SDK payloads.
  String get id => this == BodockHostMode.standalone ? 'standalone' : 'full';

  /// Default capability map exposed by `bridge.hostMode` and `window.BodockSDK`.
  Map<String, bool> get defaultCapabilities {
    if (this == BodockHostMode.standalone) {
      return const <String, bool>{
        'school': false,
        'neis': false,
        'timetable': false,
        'cloud': false,
        'drive': false,
        'rtdb': false,
        'auth': false,
        'store': false,
        'tbp': true,
        'pdf': true,
        'pptOverlay': true,
        'hwp': true,
        'kv': true,
        'storage': true,
        'theme': true,
        'toast': true,
      };
    }
    return const <String, bool>{
      'school': true,
      'neis': true,
      'timetable': true,
      'cloud': true,
      'drive': true,
      'rtdb': true,
      'auth': true,
      'store': true,
      'tbp': true,
      'pdf': true,
      'pptOverlay': true,
      'hwp': true,
      'kv': true,
      'storage': true,
      'theme': true,
      'toast': true,
    };
  }
}

/// Event emitted to host UI popup hooks when a module calls an unavailable
/// host-only API in Standalone mode.
class BodockHostUnavailableEvent {
  const BodockHostUnavailableEvent({
    required this.feature,
    this.method = '',
    this.hostMode = BodockHostMode.standalone,
    this.code = kBodockHostApiUnavailableCode,
    this.message = kBodockHostApiUnavailableMessage,
  });

  final String feature;
  final String method;
  final BodockHostMode hostMode;
  final String code;
  final String message;

  Map<String, dynamic> toEnvelope() => bodockHostApiUnavailableEnvelope(
        feature: feature,
        method: method,
        hostMode: hostMode,
        message: message,
      );
}

/// Popup / toast notification callback invoked when an unavailable host API is
/// requested in Standalone mode.
typedef BodockHostUnavailableCallback = void Function(
  BodockHostUnavailableEvent event,
);

/// Builds the canonical `E_HOST_API_UNAVAILABLE` error envelope returned for
/// host-only APIs in Standalone mode.
Map<String, dynamic> bodockHostApiUnavailableEnvelope({
  required String feature,
  String method = '',
  BodockHostMode hostMode = BodockHostMode.standalone,
  String message = kBodockHostApiUnavailableMessage,
}) {
  return <String, dynamic>{
    'ok': false,
    'code': kBodockHostApiUnavailableCode,
    'error': kBodockHostApiUnavailableCode,
    'feature': feature,
    if (method.isNotEmpty) 'method': method,
    'hostMode': hostMode.id,
    'message': message,
  };
}

/// Common School & NEIS host API shared by Bo-dock Host and Standalone Host.
abstract class BodockSchoolHostApi {
  Future<Map<String, dynamic>> getProfile([
    Map<String, dynamic> params = const {},
  ]);

  Future<Map<String, dynamic>> setProfile(Map<String, dynamic> params);

  Future<Map<String, dynamic>> lookupSchool(String schoolId);

  Future<Map<String, dynamic>> getBellSchedule([
    Map<String, dynamic> params = const {},
  ]);

  Future<Map<String, dynamic>> getMeal([
    Map<String, dynamic> params = const {},
  ]);

  Future<Map<String, dynamic>> getMonthMeals([
    Map<String, dynamic> params = const {},
  ]);

  Future<Map<String, dynamic>> getSchedule([
    Map<String, dynamic> params = const {},
  ]);
}

/// Common Timetable host API shared by Bo-dock Host and Standalone Host.
abstract class BodockTimetableHostApi {
  Future<Map<String, dynamic>> getTimetable([
    Map<String, dynamic> params = const {},
  ]);

  Future<Map<String, dynamic>> getCurrentSlot([
    Map<String, dynamic> params = const {},
  ]);
}

/// Common Cloud / Drive / RTDB host API shared by Bo-dock Host and Standalone Host.
abstract class BodockCloudHostApi {
  Future<List<Map<String, dynamic>>> listFiles([
    Map<String, dynamic> params = const {},
  ]);

  Future<List<Map<String, dynamic>>> listTbpLinks();

  Future<Map<String, dynamic>> saveTbpLink(Map<String, dynamic> params);

  Future<Map<String, dynamic>> updateTbpLink(Map<String, dynamic> params);

  Future<Map<String, dynamic>> deleteTbpLink(Map<String, dynamic> params);

  Future<dynamic> rtdbGet(String path);

  Future<Map<String, dynamic>> rtdbSet(String path, dynamic value);
}

/// Common TBP (TextBook Pro) host API shared by Bo-dock Host and Standalone Host.
abstract class BodockTbpHostApi {
  Future<List<Map<String, dynamic>>> listTextbooks([
    Map<String, dynamic> params = const {},
  ]);

  Future<Map<String, dynamic>> openTextbook(Map<String, dynamic> params);
}

/// Common PDF Viewer & Annotation host API shared by Bo-dock Host and Standalone Host.
abstract class BodockPdfHostApi {
  Future<Map<String, dynamic>> openPdf(Map<String, dynamic> params);

  Future<Map<String, dynamic>> loadAnnotations(String pdfPath);

  Future<Map<String, dynamic>> saveAnnotations(
    String pdfPath,
    Map<String, dynamic> pages, {
    int currentPage = 1,
  });
}

/// Unified host capability contract implemented by both:
/// - [BodockKernelHostApi] (full Bo-dock OS host backed by `BodockModuleManager`)
/// - [BodockStandaloneHostApi] (detached Standalone host returning
///   `E_HOST_API_UNAVAILABLE` for host-only APIs while keeping local viewer APIs)
abstract class BodockHostApi {
  BodockHostMode get hostMode;

  BodockSchoolHostApi get school;

  BodockTimetableHostApi get timetable;

  BodockCloudHostApi get cloud;

  BodockTbpHostApi get tbp;

  BodockPdfHostApi get pdf;

  Future<void> openModule(
    String moduleId, [
    Map<String, dynamic> params = const {},
  ]);

  Future<bool> openExternalUrl(String url);

  bool supportsCapability(String capability);

  /// Optional notification hook invoked when a host-only API is unavailable.
  void notifyHostUnavailable(BodockHostUnavailableEvent event) {}

  void dispose() {}
}

/// Shared IPC router that binds any [BodockHostApi] (Bo-dock Host or Standalone
/// Host) to both [BodockRootBridge.onFallbackIpc] and [BodockSyscalls].
int _asPositiveInt(dynamic raw, int fallback) {
  final parsed = raw is num
      ? raw.toInt()
      : int.tryParse(raw?.toString().trim() ?? '');
  if (parsed == null || parsed < 1) return fallback;
  return parsed;
}

class BodockHostApiDispatcher {
  BodockHostApiDispatcher(this.hostApi);

  final BodockHostApi hostApi;

  /// Registers L0 syscall service handlers on [syscalls] backed by [hostApi].
  ///
  /// In [BodockHostMode.standalone], host-dependent services (`sys-school`,
  /// `sys-neis`, `sys-timetable`, `sys-drive`, `sys-rtdb`) are NOT registered;
  /// only local viewer services (`sys-tbp`, `sys-pdf`) are registered.
  void registerOnSyscalls(BodockSyscalls syscalls) {
    if (hostApi.hostMode != BodockHostMode.standalone) {
      syscalls.registerService('sys-school', (method, params) {
        return dispatch('school', method, params);
      });
      syscalls.registerService('sys-neis', (method, params) {
        return dispatch('neis', method, params);
      });
      syscalls.registerService('sys-timetable', (method, params) {
        return dispatch('timetable', method, params);
      });
      syscalls.registerService('sys-drive', (method, params) {
        return dispatch('cloud-core', method, params);
      });
      syscalls.registerService('sys-rtdb', (method, params) {
        return dispatch('rtdb', method, params);
      });
    }
    syscalls.registerService('sys-tbp', (method, params) {
      return dispatch('tbp-viewer', method, params);
    });
    syscalls.registerService('sys-pdf', (method, params) {
      return dispatch('pdf-viewer', method, params);
    });
  }

  /// Handles `BodockRootBridge.onFallbackIpc(channel, payloadJson)` calls from
  /// `.BDM` modules using a single shared schema across Bo-dock and Standalone hosts.
  Future<String?> handleBridgeIpc(String channel, String payloadJson) async {
    final trimmed = channel.trim();
    if (trimmed.isEmpty) return null;

    Map<String, dynamic> params = const {};
    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is Map) {
        final normalized = <String, dynamic>{};
        for (final entry in decoded.entries) {
          final key = entry.key?.toString() ?? '';
          if (key.isNotEmpty) normalized[key] = entry.value;
        }
        params = normalized;
      }
    } catch (e) {
      debugPrint('[BodockHostApi] Failed to decode IPC payload JSON: $e');
    }

    final dotIdx = trimmed.indexOf('.');
    final service = dotIdx > 0 ? trimmed.substring(0, dotIdx) : trimmed;
    final method = dotIdx > 0 ? trimmed.substring(dotIdx + 1) : '';

    dynamic result;
    try {
      result = await dispatch(service, method, params);
    } catch (e) {
      debugPrint('[BodockHostApi] IPC dispatch failed for $trimmed: $e');
      return jsonEncode({
        'ok': false,
        'hostMode': hostApi.hostMode.id,
        'error': 'ipc_dispatch_failed',
        'message': '호스트 IPC 처리 중 오류가 발생했습니다.',
      });
    }
    if (result == null) return null;

    if (result is Map<String, dynamic> && result['ok'] == false) {
      return jsonEncode({
        'hostMode': hostApi.hostMode.id,
        ...result,
      });
    }

    if (service.toLowerCase() == 'cloud-core' && method == 'listFiles') {
      final list = result is List ? result : const <dynamic>[];
      return jsonEncode({
        'ok': true,
        'hostMode': hostApi.hostMode.id,
        'files': list,
        'data': list,
      });
    }
    if (result is Map<String, dynamic>) {
      return jsonEncode({
        'ok': result['ok'] ?? true,
        'hostMode': hostApi.hostMode.id,
        'data': result,
        ...result,
      });
    }
    return jsonEncode({
      'ok': true,
      'hostMode': hostApi.hostMode.id,
      'data': result,
    });
  }

  /// Dispatches a `(service, method, params)` call to the matching [BodockHostApi]
  /// domain, returning `null` if the service is not handled by this dispatcher.
  Future<dynamic> dispatch(
    String service,
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    final normalizedService = _normalizeService(service);
    switch (normalizedService) {
      case 'host':
        return _dispatchHost(method, params);
      case 'school':
        return _dispatchSchool(method, params);
      case 'neis':
        return _dispatchNeis(method, params);
      case 'timetable':
        return _dispatchTimetable(method, params);
      case 'cloud-core':
        return _dispatchCloud(method, params);
      case 'rtdb':
        return _dispatchRtdb(method, params);
      case 'tbp-viewer':
        return _dispatchTbp(method, params);
      case 'pdf-viewer':
        return _dispatchPdf(method, params);
      default:
        return null;
    }
  }

  Map<String, dynamic> _unavailable(String feature, String method) {
    final event = BodockHostUnavailableEvent(
      feature: feature,
      method: method,
      hostMode: hostApi.hostMode,
    );
    hostApi.notifyHostUnavailable(event);
    return event.toEnvelope();
  }

  String _normalizeService(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'host' || lower == 'bodock-host') return 'host';
    if (lower == 'rtdb' || lower == 'sys-rtdb') return 'rtdb';
    if (lower == 'tbp' || lower == 'sys-tbp' || lower == 'tbp-viewer') {
      return 'tbp-viewer';
    }
    if (lower == 'pdf' || lower == 'sys-pdf' || lower == 'pdf-viewer') {
      return 'pdf-viewer';
    }
    if (lower == 'comcigan' ||
        lower == 'sys-comcigan' ||
        lower == 'timetable' ||
        lower == 'sys-timetable') {
      return 'timetable';
    }
    if (lower == 'drive' ||
        lower == 'sys-drive' ||
        lower == 'sys-cloud' ||
        lower == 'cloud-core') {
      return 'cloud-core';
    }
    final canonical = BodockModuleIds.canonicalize(lower).toLowerCase();
    return canonical;
  }

  Future<Map<String, dynamic>> _dispatchHost(
    String method,
    Map<String, dynamic> params,
  ) async {
    switch (method) {
      case 'getMode':
      case 'getInfo':
        return {
          'ok': true,
          'hostMode': hostApi.hostMode.id,
          'standalone': hostApi.hostMode == BodockHostMode.standalone,
          'capabilities': {
            'school': hostApi.supportsCapability('school'),
            'neis': hostApi.supportsCapability('neis'),
            'timetable': hostApi.supportsCapability('timetable'),
            'cloud': hostApi.supportsCapability('cloud-core'),
            'tbp': hostApi.supportsCapability('tbp-viewer'),
            'pdf': hostApi.supportsCapability('pdf-viewer'),
          },
        };
      case 'supportsCapability':
        final cap = params['capability']?.toString() ?? '';
        return {
          'ok': true,
          'capability': cap,
          'supported': hostApi.supportsCapability(cap),
        };
      default:
        return {
          'ok': true,
          'hostMode': hostApi.hostMode.id,
          'method': method,
        };
    }
  }

  Future<Map<String, dynamic>> _dispatchSchool(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (!hostApi.supportsCapability('school')) {
      return _unavailable(
        method.isEmpty ? 'school' : 'school.$method',
        method,
      );
    }
    switch (method) {
      case 'getProfile':
        return hostApi.school.getProfile(params);
      case 'setProfile':
        return hostApi.school.setProfile(params);
      case 'lookupSchool':
        return hostApi.school.lookupSchool(
          params['schoolId']?.toString() ?? '',
        );
      case 'getBellSchedule':
        return hostApi.school.getBellSchedule(params);
      default:
        return {
          'ok': true,
          'service': 'school',
          'method': method,
          'hostMode': hostApi.hostMode.id,
        };
    }
  }

  Future<Map<String, dynamic>> _dispatchNeis(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (!hostApi.supportsCapability('neis')) {
      return _unavailable(
        method.isEmpty ? 'neis' : 'neis.$method',
        method,
      );
    }
    switch (method) {
      case 'getMeal':
        return hostApi.school.getMeal(params);
      case 'getMonthMeals':
        return hostApi.school.getMonthMeals(params);
      case 'getTimetable':
        return hostApi.timetable.getTimetable(params);
      case 'getSchedule':
        return hostApi.school.getSchedule(params);
      default:
        return {
          'ok': true,
          'service': 'neis',
          'method': method,
          'hostMode': hostApi.hostMode.id,
        };
    }
  }

  Future<Map<String, dynamic>> _dispatchTimetable(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (!hostApi.supportsCapability('timetable')) {
      return _unavailable(
        method.isEmpty ? 'timetable' : 'timetable.$method',
        method,
      );
    }
    switch (method) {
      case 'getTimetable':
        return hostApi.timetable.getTimetable(params);
      case 'getCurrentSlot':
        return hostApi.timetable.getCurrentSlot(params);
      default:
        return {
          'ok': true,
          'service': 'timetable',
          'method': method,
          'hostMode': hostApi.hostMode.id,
        };
    }
  }

  Future<dynamic> _dispatchCloud(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (!hostApi.supportsCapability('cloud-core')) {
      return _unavailable(
        method.isEmpty ? 'cloud' : 'cloud.$method',
        method,
      );
    }
    switch (method) {
      case 'listFiles':
        return hostApi.cloud.listFiles(params);
      case 'listTbpLinks':
        return hostApi.cloud.listTbpLinks();
      case 'saveTbpLink':
        return hostApi.cloud.saveTbpLink(params);
      case 'updateTbpLink':
        return hostApi.cloud.updateTbpLink(params);
      case 'deleteTbpLink':
        return hostApi.cloud.deleteTbpLink(params);
      case 'get':
        return hostApi.cloud.rtdbGet(params['path']?.toString() ?? '');
      case 'set':
        return hostApi.cloud.rtdbSet(
          params['path']?.toString() ?? '',
          params['value'],
        );
      default:
        return {
          'ok': true,
          'service': 'cloud-core',
          'method': method,
          'hostMode': hostApi.hostMode.id,
        };
    }
  }

  Future<dynamic> _dispatchRtdb(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (!hostApi.supportsCapability('rtdb')) {
      return _unavailable(
        method.isEmpty ? 'rtdb' : 'rtdb.$method',
        method,
      );
    }
    switch (method) {
      case 'get':
        return hostApi.cloud.rtdbGet(params['path']?.toString() ?? '');
      case 'set':
        return hostApi.cloud.rtdbSet(
          params['path']?.toString() ?? '',
          params['value'],
        );
      default:
        return {
          'ok': true,
          'service': 'rtdb',
          'method': method,
          'hostMode': hostApi.hostMode.id,
        };
    }
  }

  Future<dynamic> _dispatchTbp(
    String method,
    Map<String, dynamic> params,
  ) async {
    switch (method) {
      case 'listTextbooks':
        return hostApi.tbp.listTextbooks(params);
      case 'openTextbook':
        return hostApi.tbp.openTextbook(params);
      default:
        return {
          'ok': true,
          'service': 'tbp-viewer',
          'method': method,
          'hostMode': hostApi.hostMode.id,
        };
    }
  }

  Future<Map<String, dynamic>> _dispatchPdf(
    String method,
    Map<String, dynamic> params,
  ) async {
    switch (method) {
      case 'openPdf':
        return hostApi.pdf.openPdf(params);
      case 'loadAnnotations':
        return hostApi.pdf.loadAnnotations(
          params['pdfPath']?.toString() ?? params['path']?.toString() ?? '',
        );
      case 'saveAnnotations':
        final rawPages = params['pages'];
        final pages = <String, dynamic>{};
        if (rawPages is Map) {
          for (final entry in rawPages.entries) {
            final key = entry.key?.toString() ?? '';
            if (key.isNotEmpty) pages[key] = entry.value;
          }
        }
        return hostApi.pdf.saveAnnotations(
          params['pdfPath']?.toString() ?? params['path']?.toString() ?? '',
          pages,
          currentPage: _asPositiveInt(params['currentPage'], 1),
        );
      default:
        return {
          'ok': true,
          'ready': true,
          'service': 'pdf-viewer',
          'method': method,
          'hostMode': hostApi.hostMode.id,
        };
    }
  }
}
