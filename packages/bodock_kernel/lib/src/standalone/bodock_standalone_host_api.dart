import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/bell_schedule_calculator.dart';
import '../services/bodock_tbp_link_service.dart';
import '../services/document_tools_service.dart';
import 'bodock_host_api.dart';

/// Configuration and optional overrides for [BodockStandaloneHostApi].
class BodockStandaloneHostConfig {
  const BodockStandaloneHostConfig({
    this.schoolProfile = const <String, dynamic>{},
    this.bellSchedule = const <String, dynamic>{},
    this.timetable = const <String, dynamic>{},
    this.meals = const <Map<String, dynamic>>[],
    this.scheduleEvents = const <Map<String, dynamic>>[],
    this.cloudFiles = const <Map<String, dynamic>>[],
    this.tbpLinks = const <BodockTbpLink>[],
    this.textbooks = const <Map<String, dynamic>>[],
    this.useInMemoryStorage = false,
    this.kvNamespace = 'bodock_standalone',
    this.onOpenTextbook,
    this.onOpenPdf,
    this.onOpenModule,
    this.onOpenExternalUrl,
  });

  final Map<String, dynamic> schoolProfile;
  final Map<String, dynamic> bellSchedule;
  final Map<String, dynamic> timetable;
  final List<Map<String, dynamic>> meals;
  final List<Map<String, dynamic>> scheduleEvents;
  final List<Map<String, dynamic>> cloudFiles;
  final List<BodockTbpLink> tbpLinks;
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
}

/// Standalone implementation of [BodockHostApi] that runs without Bo-dock
/// Launcher, OOBE, Store, Firebase RTDB, or Google Drive OAuth.
///
/// Provides structured local/offline fallback responses (`origin: 'standalone'`)
/// for school info, timetable, cloud files/links, TBP textbooks, and PDF
/// viewing/annotations so detached `.BDM` modules work out of the box.
class BodockStandaloneHostApi implements BodockHostApi {
  BodockStandaloneHostApi({
    BodockStandaloneHostConfig config = const BodockStandaloneHostConfig(),
  }) : _config = config {
    _profile.addAll({
      'role': 'class',
      'schoolId': 'standalone',
      'schoolName': 'Standalone 모드',
      'grade': 1,
      'classNo': 1,
      'origin': 'standalone',
      'standalone': true,
      ...config.schoolProfile,
    });
    _bellSchedule.addAll(config.bellSchedule);
    _timetable.addAll(config.timetable);
    _cloudFiles.addAll(
      config.cloudFiles.map((e) => Map<String, dynamic>.from(e)),
    );
    _tbpLinks.addAll(config.tbpLinks);
    _textbooks.addAll(
      config.textbooks.map((e) => Map<String, dynamic>.from(e)),
    );
  }

  final BodockStandaloneHostConfig _config;
  final Map<String, dynamic> _profile = <String, dynamic>{};
  final Map<String, dynamic> _bellSchedule = <String, dynamic>{};
  final Map<String, dynamic> _timetable = <String, dynamic>{};
  final List<Map<String, dynamic>> _cloudFiles = <Map<String, dynamic>>[];
  final List<BodockTbpLink> _tbpLinks = <BodockTbpLink>[];
  final List<Map<String, dynamic>> _textbooks = <Map<String, dynamic>>[];
  final Map<String, dynamic> _rtdbStore = <String, dynamic>{};
  final Map<String, Map<String, dynamic>> _pdfAnnotationsMemory =
      <String, Map<String, dynamic>>{};
  final Map<String, String> _memoryKv = <String, String>{};
  bool _profileHydrated = false;
  bool _tbpLinksHydrated = false;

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

  @override
  Future<bool> openExternalUrl(String url) async {
    final cb = _config.onOpenExternalUrl;
    if (cb != null) {
      return await cb(url);
    }
    return false;
  }

  @override
  bool supportsCapability(String capability) {
    final cap = capability.trim().toLowerCase();
    return const <String>{
      'school',
      'neis',
      'timetable',
      'cloud-core',
      'tbp-viewer',
      'pdf-viewer',
      'kv',
      'storage',
      'theme',
      'toast',
    }.contains(cap);
  }

  @override
  void dispose() {}

  String _prefKey(String suffix) => '${_config.kvNamespace}_$suffix';

  Future<String?> _kvRead(String suffix) async {
    final key = _prefKey(suffix);
    if (_config.useInMemoryStorage) {
      return _memoryKv[key];
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key);
    } catch (_) {
      return _memoryKv[key];
    }
  }

  Future<void> _kvWrite(String suffix, String value) async {
    final key = _prefKey(suffix);
    _memoryKv[key] = value;
    if (_config.useInMemoryStorage) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {}
  }

  Future<void> _ensureProfileHydrated() async {
    if (_profileHydrated) return;
    _profileHydrated = true;
    final raw = await _kvRead('school_profile_v1');
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _profile.addAll(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  Future<void> _ensureTbpLinksHydrated() async {
    if (_tbpLinksHydrated) return;
    _tbpLinksHydrated = true;
    final raw = await _kvRead('tbp_links_v1');
    if (raw == null || raw.isEmpty) return;
    final restored = BodockTbpLink.decodeList(raw);
    final existingIds = _tbpLinks.map((e) => e.id).toSet();
    for (final item in restored) {
      if (existingIds.add(item.id)) {
        _tbpLinks.add(item);
      }
    }
  }

  Future<void> _persistTbpLinks() async {
    await _kvWrite('tbp_links_v1', BodockTbpLink.encodeList(_tbpLinks));
  }
}

class _StandaloneSchoolHostApi implements BodockSchoolHostApi {
  _StandaloneSchoolHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<Map<String, dynamic>> getProfile([
    Map<String, dynamic> params = const {},
  ]) async {
    await _host._ensureProfileHydrated();
    return {
      ..._host._profile,
      'origin': 'standalone',
      'standalone': true,
    };
  }

  @override
  Future<Map<String, dynamic>> setProfile(Map<String, dynamic> params) async {
    await _host._ensureProfileHydrated();
    _host._profile.addAll(params);
    if (params['timeSettings'] is Map) {
      _host._bellSchedule
        ..clear()
        ..addAll(Map<String, dynamic>.from(params['timeSettings'] as Map));
    } else if (params['bellSchedule'] is Map) {
      _host._bellSchedule
        ..clear()
        ..addAll(Map<String, dynamic>.from(params['bellSchedule'] as Map));
    }
    _host._profile['origin'] = 'standalone';
    _host._profile['standalone'] = true;
    await _host._kvWrite('school_profile_v1', jsonEncode(_host._profile));
    return {
      'ok': true,
      'origin': 'standalone',
      'profile': Map<String, dynamic>.from(_host._profile),
    };
  }

  @override
  Future<Map<String, dynamic>> lookupSchool(String schoolId) async {
    await _host._ensureProfileHydrated();
    final target = schoolId.trim().toLowerCase();
    final currentId =
        (_host._profile['schoolId'] ?? '').toString().trim().toLowerCase();
    final matched = target.isEmpty || target == currentId;
    return {
      'ok': true,
      'found': matched,
      'origin': 'standalone',
      'standalone': true,
      'schoolId': matched ? currentId : target,
      'schoolName':
          matched ? (_host._profile['schoolName'] ?? 'Standalone 모드') : '',
      'timeSettings': Map<String, dynamic>.from(_host._bellSchedule),
    };
  }

  @override
  Future<Map<String, dynamic>> getBellSchedule([
    Map<String, dynamic> params = const {},
  ]) async {
    await _host._ensureProfileHydrated();
    return {
      'ok': true,
      'origin': 'standalone',
      'standalone': true,
      'schoolId': _host._profile['schoolId'] ?? 'standalone',
      'schoolName': _host._profile['schoolName'] ?? 'Standalone 모드',
      'timeSettings': Map<String, dynamic>.from(_host._bellSchedule),
      'bellSchedule': Map<String, dynamic>.from(_host._bellSchedule),
    };
  }

  @override
  Future<Map<String, dynamic>> getMeal([
    Map<String, dynamic> params = const {},
  ]) async {
    final targetDate = params['date']?.toString().trim() ?? '';
    for (final meal in _host._config.meals) {
      if (targetDate.isEmpty || meal['date']?.toString() == targetDate) {
        return {
          'ok': true,
          'origin': 'standalone',
          'standalone': true,
          ...meal,
        };
      }
    }
    return {
      'ok': true,
      'origin': 'standalone',
      'standalone': true,
      'date': targetDate,
      'dishes': const <String>[],
      'message': 'Standalone 모드에서는 급식 정보를 로컬 폴백으로 제공합니다.',
    };
  }

  @override
  Future<Map<String, dynamic>> getMonthMeals([
    Map<String, dynamic> params = const {},
  ]) async {
    final mealsByDate = <String, dynamic>{};
    for (final meal in _host._config.meals) {
      final date = meal['date']?.toString() ?? '';
      if (date.isNotEmpty) {
        mealsByDate[date] = meal;
      }
    }
    return {
      'ok': true,
      'origin': 'standalone',
      'standalone': true,
      'meals': mealsByDate,
      'days': _host._config.meals,
    };
  }

  @override
  Future<Map<String, dynamic>> getSchedule([
    Map<String, dynamic> params = const {},
  ]) async {
    return {
      'ok': true,
      'origin': 'standalone',
      'standalone': true,
      'events': _host._config.scheduleEvents,
    };
  }
}

class _StandaloneTimetableHostApi implements BodockTimetableHostApi {
  _StandaloneTimetableHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<Map<String, dynamic>> getTimetable([
    Map<String, dynamic> params = const {},
  ]) async {
    await _host._ensureProfileHydrated();
    final grade =
        (params['grade'] as num?)?.toInt() ??
        (_host._profile['grade'] as num?)?.toInt() ??
        1;
    final classNo =
        (params['classNo'] as num?)?.toInt() ??
        (_host._profile['classNo'] as num?)?.toInt() ??
        1;
    return {
      'ok': true,
      'origin': 'standalone',
      'standalone': true,
      'grade': grade,
      'classNo': classNo,
      'days': _host._timetable['days'] ?? const <dynamic>[],
      'periods': _host._timetable['periods'] ?? const <dynamic>[],
      ..._host._timetable,
    };
  }

  @override
  Future<Map<String, dynamic>> getCurrentSlot([
    Map<String, dynamic> params = const {},
  ]) async {
    final now = DateTime.now();
    final state = BodockBellScheduleCalculator.evaluateNow(
      now,
      BodockTimeSettings.fromJson(_host._bellSchedule),
    );
    return {
      'ok': true,
      'origin': 'standalone',
      'standalone': true,
      'status': state.status,
      'label': state.label,
      'period': state.period,
      'nextPeriod': state.nextSlot?.period,
      'remainingSeconds': state.remainingSeconds,
      'now': now.toIso8601String(),
    };
  }
}

class _StandaloneCloudHostApi implements BodockCloudHostApi {
  _StandaloneCloudHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<List<Map<String, dynamic>>> listFiles([
    Map<String, dynamic> params = const {},
  ]) async {
    await _host._ensureTbpLinksHydrated();
    final folder = params['folder']?.toString().trim().toLowerCase() ?? '';
    if (folder == 'bst-textbookpro') {
      return [
        ..._host._tbpLinks.map((e) => e.toFileEntry()),
        ..._host._cloudFiles.where(
          (f) => (f['folder'] ?? '').toString().toLowerCase() == folder,
        ),
      ];
    }
    if (folder.isNotEmpty) {
      return _host._cloudFiles
          .where((f) => (f['folder'] ?? '').toString().toLowerCase() == folder)
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: false);
    }
    return _host._cloudFiles
        .map((e) => Map<String, dynamic>.from(e))
        .toList(growable: false);
  }

  @override
  Future<List<Map<String, dynamic>>> listTbpLinks() async {
    await _host._ensureTbpLinksHydrated();
    return _host._tbpLinks
        .map((e) => e.toFileEntry())
        .toList(growable: false);
  }

  @override
  Future<Map<String, dynamic>> saveTbpLink(Map<String, dynamic> params) async {
    await _host._ensureTbpLinksHydrated();
    final title = (params['title'] ?? params['name'] ?? '').toString().trim();
    final url = (params['url'] ?? '').toString().trim();
    if (title.isEmpty || url.isEmpty) {
      return {
        'ok': false,
        'origin': 'standalone',
        'error': 'title and url are required',
      };
    }
    final id = (params['id']?.toString().trim().isNotEmpty == true)
        ? params['id'].toString().trim()
        : 'standalone_tbp_${DateTime.now().microsecondsSinceEpoch}';
    final link = BodockTbpLink(
      id: id,
      title: title,
      url: url,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      localPath: params['localPath']?.toString().trim(),
      pageTurnMode: params['pageTurnMode']?.toString().trim(),
    );
    _host._tbpLinks.removeWhere((e) => e.id == id);
    _host._tbpLinks.add(link);
    await _host._persistTbpLinks();
    return {
      'ok': true,
      'origin': 'standalone',
      'file': link.toFileEntry(),
    };
  }

  @override
  Future<Map<String, dynamic>> updateTbpLink(
    Map<String, dynamic> params,
  ) async {
    await _host._ensureTbpLinksHydrated();
    final id = params['id']?.toString().trim() ?? '';
    final idx = _host._tbpLinks.indexWhere((e) => e.id == id);
    if (idx < 0) {
      return {
        'ok': false,
        'origin': 'standalone',
        'error': 'TBP link not found: $id',
      };
    }
    final prev = _host._tbpLinks[idx];
    final updated = BodockTbpLink(
      id: prev.id,
      title: params['title']?.toString().trim().isNotEmpty == true
          ? params['title'].toString().trim()
          : prev.title,
      url: params['url']?.toString().trim().isNotEmpty == true
          ? params['url'].toString().trim()
          : prev.url,
      createdAtMs: prev.createdAtMs,
      localPath: params['localPath']?.toString().trim() ?? prev.localPath,
      pageTurnMode:
          params['pageTurnMode']?.toString().trim() ?? prev.pageTurnMode,
    );
    _host._tbpLinks[idx] = updated;
    await _host._persistTbpLinks();
    return {
      'ok': true,
      'origin': 'standalone',
      'file': updated.toFileEntry(),
    };
  }

  @override
  Future<Map<String, dynamic>> deleteTbpLink(
    Map<String, dynamic> params,
  ) async {
    await _host._ensureTbpLinksHydrated();
    final id = params['id']?.toString().trim() ?? '';
    final before = _host._tbpLinks.length;
    _host._tbpLinks.removeWhere((e) => e.id == id);
    final removed = _host._tbpLinks.length != before;
    if (removed) {
      await _host._persistTbpLinks();
    }
    return {
      'ok': removed,
      'origin': 'standalone',
      'deletedId': removed ? id : null,
      'removed': removed,
    };
  }

  @override
  Future<dynamic> rtdbGet(String path) async {
    final clean = path.trim();
    if (_host._rtdbStore.containsKey(clean)) {
      return _host._rtdbStore[clean];
    }
    final raw = await _host._kvRead('rtdb_$clean');
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  @override
  Future<Map<String, dynamic>> rtdbSet(String path, dynamic value) async {
    final clean = path.trim();
    _host._rtdbStore[clean] = value;
    await _host._kvWrite('rtdb_$clean', jsonEncode(value));
    return {
      'ok': true,
      'origin': 'standalone',
      'path': clean,
    };
  }
}

class _StandaloneTbpHostApi implements BodockTbpHostApi {
  _StandaloneTbpHostApi(this._host);

  final BodockStandaloneHostApi _host;

  @override
  Future<List<Map<String, dynamic>>> listTextbooks([
    Map<String, dynamic> params = const {},
  ]) async {
    await _host._ensureTbpLinksHydrated();
    return <Map<String, dynamic>>[
      ..._host._textbooks.map((e) => Map<String, dynamic>.from(e)),
      ..._host._tbpLinks.map((e) => e.toFileEntry()),
    ];
  }

  @override
  Future<Map<String, dynamic>> openTextbook(
    Map<String, dynamic> params,
  ) async {
    final cb = _host._config.onOpenTextbook;
    if (cb != null) {
      final res = await cb(params);
      return {
        'origin': 'standalone',
        'engine': 'standalone-tbp',
        ...res,
      };
    }
    return {
      'ok': true,
      'origin': 'standalone',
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
        'origin': 'standalone',
        'engine': 'standalone-pdf',
        ...res,
      };
    }
    return {
      'ok': true,
      'origin': 'standalone',
      'engine': 'standalone-pdf',
      'title': params['title']?.toString() ?? 'PDF 뷰어',
      if (params['path'] != null) 'path': params['path'],
      if (params['url'] != null) 'url': params['url'],
    };
  }

  @override
  Future<Map<String, dynamic>> loadAnnotations(String pdfPath) async {
    final clean = pdfPath.trim();
    if (clean.isEmpty) {
      return {
        'ok': true,
        'origin': 'standalone',
        'pages': const <String, dynamic>{},
      };
    }
    final mem = _host._pdfAnnotationsMemory[clean];
    if (mem != null) {
      return {
        'ok': true,
        'origin': 'standalone',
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
          'origin': 'standalone',
          'pdfPath': clean,
          'pages': pages,
        };
      } catch (_) {}
    }
    return {
      'ok': true,
      'origin': 'standalone',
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
    if (clean.isEmpty) {
      return {
        'ok': false,
        'origin': 'standalone',
        'error': 'pdfPath is required',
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
      } catch (_) {}
    }
    return {
      'ok': true,
      'origin': 'standalone',
      'pdfPath': clean,
      'currentPage': currentPage,
    };
  }
}
