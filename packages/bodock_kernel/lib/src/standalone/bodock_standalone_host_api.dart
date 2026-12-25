import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/document_tools_service.dart';
import 'bodock_host_api.dart';

/// Configuration and optional local viewer callbacks for [BodockStandaloneHostApi].
class BodockStandaloneHostConfig {
  const BodockStandaloneHostConfig({
    this.textbooks = const <Map<String, dynamic>>[],
    this.useInMemoryStorage = false,
    this.kvNamespace = 'bodock_standalone',
    this.onOpenTextbook,
    this.onOpenPdf,
    this.onOpenModule,
    this.onOpenExternalUrl,
    this.onHostUnavailable,
  });

  final List<Map<String, dynamic>> textbooks;
  final bool useInMemoryStorage;
  final String kvNamespace;
  final FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> params)?
      onOpenTextbook;
  final FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> params)?
      onOpenPdf;
  final FutureOr<void> Function(String moduleId, Map<String, dynamic> params)?
      onOpenModule;
  final FutureOr<bool> Function(String url)? onOpenExternalUrl;

  /// Popup / notification hook invoked whenever a detached module calls a
  /// Bo-dock host-only API (school, NEIS, timetable, cloud/Drive, RTDB) while
  /// running in Standalone mode.
  final BodockHostUnavailableCallback? onHostUnavailable;
}

/// Standalone implementation of [BodockHostApi] that runs without Bo-dock
/// Launcher, OOBE, Store, Firebase RTDB, or Google Drive OAuth.
///
/// Host-dependent APIs (`school`, `neis`, `timetable`, `cloud`, `drive`, `rtdb`)
/// return the canonical `E_HOST_API_UNAVAILABLE` error envelope and trigger
/// [BodockStandaloneHostConfig.onHostUnavailable] instead of fabricating dummy
/// data. Local viewer APIs (`tbp`, `pdf`, sidecar annotations) remain functional.
class BodockStandaloneHostApi implements BodockHostApi {
  BodockStandaloneHostApi({
    BodockStandaloneHostConfig config = const BodockStandaloneHostConfig(),
  }) : _config = config {
    _textbooks.addAll(
      config.textbooks.map((e) => Map<String, dynamic>.from(e)),
    );
  }

  final BodockStandaloneHostConfig _config;
  final List<Map<String, dynamic>> _textbooks = <Map<String, dynamic>>[];
  final Map<String, Map<String, dynamic>> _pdfAnnotationsMemory =
      <String, Map<String, dynamic>>{};

  late final _StandaloneSchoolHostApi _school = _StandaloneSchoolHostApi(this);
  late final _StandaloneTimetableHostApi _timetableApi =
      _StandaloneTimetableHostApi(this);
  late final _StandaloneCloudHostApi _cloud = _StandaloneCloudHostApi(this);
  late final _StandaloneTbpHostApi _tbp = _StandaloneTbpHostApi(this);
  late final _StandalonePdfHostApi _pdf = _StandalonePdfHostApi(this);

  @override
  BodockHostMode get hostMode => BodockHostMode.standalone;

  @override
  BodockSchoolHostApi get school => _school;

  @override
  BodockTimetableHostApi get timetable => _timetableApi;

  @override
  BodockCloudHostApi get cloud => _cloud;

  @override
  BodockTbpHostApi get tbp => _tbp;

  @override
  BodockPdfHostApi get pdf => _pdf;

  @override
  Future<void> openModule(
    String moduleId, [
    Map<String, dynamic> params = const {},
  ]) async {
    final cb = _config.onOpenModule;
    if (cb != null) {
      await cb(moduleId, params);
    }
  }

  static bool _isSafeExternalHttpUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed)) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') &&
        uri.host.trim().isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    final trimmed = url.trim();
    if (!_isSafeExternalHttpUrl(trimmed)) return false;
    final cb = _config.onOpenExternalUrl;
    if (cb != null) {
      return await cb(trimmed);
    }
    return false;
  }

  @override
  bool supportsCapability(String capability) {
    final cap = capability.trim().toLowerCase();
    return const <String>{
      'tbp',
      'tbp-viewer',
      'sys-tbp',
      'pdf',
      'pdf-viewer',
      'sys-pdf',
      'ppt-overlay',
      'sys-ppt-overlay',
      'hwp',
      'sys-hwp',
      'kv',
      'storage',
      'theme',
      'toast',
      'host',
      'bridge.hostmode',
    }.contains(cap);
  }

  @override
  void notifyHostUnavailable(BodockHostUnavailableEvent event) {
    _config.onHostUnavailable?.call(event);
  }

  /// Emits [onHostUnavailable] and returns the standard `E_HOST_API_UNAVAILABLE`
  /// envelope for [feature].
  Map<String, dynamic> unavailable(String feature, {String method = ''}) {
    final event = BodockHostUnavailableEvent(
      feature: feature,
      method: method,
      hostMode: BodockHostMode.standalone,
    );
    notifyHostUnavailable(event);
    return event.toEnvelope();
  }

  @override
  void dispose() {}
}

class _StandaloneSchoolHostApi implements BodockSchoolHostApi {
  _StandaloneSchoolHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<Map<String, dynamic>> getProfile([
    Map<String, dynamic> params = const {},
  ]) async =>
      _host.unavailable('school.getProfile', method: 'getProfile');

  @override
  Future<Map<String, dynamic>> setProfile(Map<String, dynamic> params) async =>
      _host.unavailable('school.setProfile', method: 'setProfile');

  @override
  Future<Map<String, dynamic>> lookupSchool(String schoolId) async =>
      _host.unavailable('school.lookupSchool', method: 'lookupSchool');

  @override
  Future<Map<String, dynamic>> getBellSchedule([
    Map<String, dynamic> params = const {},
  ]) async =>
      _host.unavailable('school.getBellSchedule', method: 'getBellSchedule');

  @override
  Future<Map<String, dynamic>> getMeal([
    Map<String, dynamic> params = const {},
  ]) async =>
      _host.unavailable('neis.getMeal', method: 'getMeal');

  @override
  Future<Map<String, dynamic>> getMonthMeals([
    Map<String, dynamic> params = const {},
  ]) async =>
      _host.unavailable('neis.getMonthMeals', method: 'getMonthMeals');

  @override
  Future<Map<String, dynamic>> getSchedule([
    Map<String, dynamic> params = const {},
  ]) async =>
      _host.unavailable('neis.getSchedule', method: 'getSchedule');
}

class _StandaloneTimetableHostApi implements BodockTimetableHostApi {
  _StandaloneTimetableHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<Map<String, dynamic>> getTimetable([
    Map<String, dynamic> params = const {},
  ]) async =>
      _host.unavailable('timetable.getTimetable', method: 'getTimetable');

  @override
  Future<Map<String, dynamic>> getCurrentSlot([
    Map<String, dynamic> params = const {},
  ]) async =>
      _host.unavailable('timetable.getCurrentSlot', method: 'getCurrentSlot');
}

class _StandaloneCloudHostApi implements BodockCloudHostApi {
  _StandaloneCloudHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<List<Map<String, dynamic>>> listFiles([
    Map<String, dynamic> params = const {},
  ]) async {
    _host.unavailable('cloud.listFiles', method: 'listFiles');
    return const <Map<String, dynamic>>[];
  }

  @override
  Future<List<Map<String, dynamic>>> listTbpLinks() async {
    _host.unavailable('cloud.listTbpLinks', method: 'listTbpLinks');
    return const <Map<String, dynamic>>[];
  }

  @override
  Future<Map<String, dynamic>> saveTbpLink(Map<String, dynamic> params) async =>
      _host.unavailable('cloud.saveTbpLink', method: 'saveTbpLink');

  @override
  Future<Map<String, dynamic>> updateTbpLink(
    Map<String, dynamic> params,
  ) async =>
      _host.unavailable('cloud.updateTbpLink', method: 'updateTbpLink');

  @override
  Future<Map<String, dynamic>> deleteTbpLink(
    Map<String, dynamic> params,
  ) async =>
      _host.unavailable('cloud.deleteTbpLink', method: 'deleteTbpLink');

  @override
  Future<dynamic> rtdbGet(String path) async =>
      _host.unavailable('rtdb.get', method: 'get');

  @override
  Future<Map<String, dynamic>> rtdbSet(String path, dynamic value) async =>
      _host.unavailable('rtdb.set', method: 'set');
}

class _StandaloneTbpHostApi implements BodockTbpHostApi {
  _StandaloneTbpHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<List<Map<String, dynamic>>> listTextbooks([
    Map<String, dynamic> params = const {},
  ]) async {
    return _host._textbooks
        .map((e) => Map<String, dynamic>.from(e))
        .toList(growable: false);
  }

  @override
  Future<Map<String, dynamic>> openTextbook(
    Map<String, dynamic> params,
  ) async {
    final cb = _host._config.onOpenTextbook;
    if (cb != null) {
      final res = await cb(params);
      return {
        'hostMode': BodockHostMode.standalone.id,
        'engine': 'standalone-tbp',
        ...res,
      };
    }
    return {
      'ok': true,
      'hostMode': BodockHostMode.standalone.id,
      'engine': 'standalone-tbp',
      'textbookId': params['id']?.toString() ?? '',
      'title': params['title']?.toString() ?? 'TextBook Pro',
      if (params['path'] != null) 'path': params['path'],
      if (params['url'] != null) 'url': params['url'],
    };
  }
}

class _StandalonePdfHostApi implements BodockPdfHostApi {
  _StandalonePdfHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<Map<String, dynamic>> openPdf(Map<String, dynamic> params) async {
    final cb = _host._config.onOpenPdf;
    if (cb != null) {
      final res = await cb(params);
      return {
        'hostMode': BodockHostMode.standalone.id,
        'engine': 'standalone-pdf',
        ...res,
      };
    }
    return {
      'ok': true,
      'hostMode': BodockHostMode.standalone.id,
      'engine': 'standalone-pdf',
      'title': params['title']?.toString() ?? 'PDF 뷰어',
      if (params['path'] != null) 'path': params['path'],
      if (params['url'] != null) 'url': params['url'],
    };
  }

  static const int _maxAnnotationJsonBytes = 4 * 1024 * 1024;

  static bool _isValidPdfAnnotationPath(String path) {
    if (path.isEmpty || RegExp(r'[\x00-\x1F\x7F]').hasMatch(path)) {
      return false;
    }
    return path.toLowerCase().endsWith('.pdf');
  }

  @override
  Future<Map<String, dynamic>> loadAnnotations(String pdfPath) async {
    final clean = pdfPath.trim();
    if (clean.isEmpty) {
      return {
        'ok': true,
        'hostMode': BodockHostMode.standalone.id,
        'pages': const <String, dynamic>{},
      };
    }
    if (!_isValidPdfAnnotationPath(clean)) {
      return {
        'ok': false,
        'hostMode': BodockHostMode.standalone.id,
        'error': 'Invalid PDF path',
        'pages': const <String, dynamic>{},
      };
    }
    final mem = _host._pdfAnnotationsMemory[clean];
    if (mem != null) {
      return {
        'ok': true,
        'hostMode': BodockHostMode.standalone.id,
        'pdfPath': clean,
        'pages': mem,
      };
    }
    if (!kIsWeb && !_host._config.useInMemoryStorage) {
      try {
        final loaded = await BodockPdfAnnotatorService.loadSidecar(clean);
        final pages = <String, dynamic>{
          for (final entry in loaded.entries)
            '${entry.key}': entry.value.map((s) => s.toJson()).toList(),
        };
        return {
          'ok': true,
          'hostMode': BodockHostMode.standalone.id,
          'pdfPath': clean,
          'pages': pages,
        };
      } catch (e) {
        debugPrint('[BodockStandaloneHostApi] loadSidecar error: $e');
      }
    }
    return {
      'ok': true,
      'hostMode': BodockHostMode.standalone.id,
      'pdfPath': clean,
      'pages': const <String, dynamic>{},
    };
  }

  @override
  Future<Map<String, dynamic>> saveAnnotations(
    String pdfPath,
    Map<String, dynamic> pages, {
    int currentPage = 1,
  }) async {
    final clean = pdfPath.trim();
    if (clean.isEmpty || !_isValidPdfAnnotationPath(clean)) {
      return {
        'ok': false,
        'hostMode': BodockHostMode.standalone.id,
        'error': 'Valid .pdf path is required',
      };
    }
    if (utf8.encode(jsonEncode(pages)).length > _maxAnnotationJsonBytes) {
      return {
        'ok': false,
        'hostMode': BodockHostMode.standalone.id,
        'error': 'Annotation payload exceeds size limit',
      };
    }
    _host._pdfAnnotationsMemory[clean] = Map<String, dynamic>.from(pages);
    if (!kIsWeb && !_host._config.useInMemoryStorage) {
      try {
        final parsed = <int, List<BodockPdfStroke>>{};
        for (final entry in pages.entries) {
          final pageNum = int.tryParse(entry.key);
          if (pageNum == null) continue;
          final rawList = entry.value is List ? entry.value as List : const [];
          parsed[pageNum] = rawList
              .whereType<Map>()
              .map(
                (m) => BodockPdfStroke.fromJson(Map<String, dynamic>.from(m)),
              )
              .toList();
        }
        await BodockPdfAnnotatorService.saveSidecar(
          pdfPath: clean,
          pageStrokes: parsed,
          currentPage: currentPage,
        );
      } catch (e) {
        debugPrint('[BodockStandaloneHostApi] saveSidecar error: $e');
      }
    }
    return {
      'ok': true,
      'hostMode': BodockHostMode.standalone.id,
      'pdfPath': clean,
      'currentPage': currentPage,
    };
  }
}
