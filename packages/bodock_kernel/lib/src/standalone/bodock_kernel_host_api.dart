import '../runtime/bodock_module_manager.dart';
import '../services/bell_schedule_calculator.dart';
import '../services/document_tools_service.dart';
import 'bodock_host_api.dart';

/// Full Bo-dock Host implementation of [BodockHostApi] delegating all domain
/// calls to a live [BodockModuleManager] and its L0 [BodockSyscalls].
class BodockKernelHostApi implements BodockHostApi {
  BodockKernelHostApi(this.manager);

  final BodockModuleManager manager;

  late final _KernelSchoolHostApi _school = _KernelSchoolHostApi(manager);
  late final _KernelTimetableHostApi _timetable =
      _KernelTimetableHostApi(manager);
  late final _KernelCloudHostApi _cloud = _KernelCloudHostApi(manager);
  late final _KernelTbpHostApi _tbp = _KernelTbpHostApi(manager);
  late final _KernelPdfHostApi _pdf = _KernelPdfHostApi(manager);

  @override
  BodockHostMode get hostMode => BodockHostMode.bodockHost;

  @override
  BodockSchoolHostApi get school => _school;

  @override
  BodockTimetableHostApi get timetable => _timetable;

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
  ]) =>
      manager.syscalls.openModule(moduleId, params);

  @override
  Future<bool> openExternalUrl(String url) async {
    final handler = manager.syscalls.onOpenDeepLink;
    if (handler != null) {
      return handler(url);
    }
    return false;
  }

  @override
  bool supportsCapability(String capability) {
    final cap = capability.trim().toLowerCase();
    return cap.isNotEmpty;
  }

  @override
  void notifyHostUnavailable(BodockHostUnavailableEvent event) {}

  @override
  void dispose() {}
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{'ok': true, 'data': value};
}

List<Map<String, dynamic>> _asMapList(dynamic value) {
  if (value is List) {
    return value
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);
  }
  if (value is Map && value['files'] is List) {
    return (value['files'] as List)
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);
  }
  return const <Map<String, dynamic>>[];
}

class _KernelSchoolHostApi implements BodockSchoolHostApi {
  _KernelSchoolHostApi(this.manager);

  final BodockModuleManager manager;

  @override
  Future<Map<String, dynamic>> getProfile([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMap(await manager.syscalls.ipcCall('sys-school', 'getProfile', params));

  @override
  Future<Map<String, dynamic>> setProfile(Map<String, dynamic> params) async =>
      _asMap(await manager.syscalls.ipcCall('sys-school', 'setProfile', params));

  @override
  Future<Map<String, dynamic>> lookupSchool(String schoolId) async => _asMap(
        await manager.syscalls.ipcCall(
          'sys-school',
          'lookupSchool',
          {'schoolId': schoolId},
        ),
      );

  @override
  Future<Map<String, dynamic>> getBellSchedule([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMap(
        await manager.syscalls.ipcCall('sys-school', 'getBellSchedule', params),
      );

  @override
  Future<Map<String, dynamic>> getMeal([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMap(await manager.syscalls.ipcCall('sys-neis', 'getMeal', params));

  @override
  Future<Map<String, dynamic>> getMonthMeals([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMap(
        await manager.syscalls.ipcCall('sys-neis', 'getMonthMeals', params),
      );

  @override
  Future<Map<String, dynamic>> getSchedule([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMap(
        await manager.syscalls.ipcCall('sys-neis', 'getSchedule', params),
      );
}

class _KernelTimetableHostApi implements BodockTimetableHostApi {
  _KernelTimetableHostApi(this.manager);

  final BodockModuleManager manager;

  @override
  Future<Map<String, dynamic>> getTimetable([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMap(
        await manager.syscalls.ipcCall('sys-neis', 'getTimetable', params),
      );

  @override
  Future<Map<String, dynamic>> getCurrentSlot([
    Map<String, dynamic> params = const {},
  ]) async {
    final bell = await manager.syscalls.ipcCall('sys-school', 'getBellSchedule');
    final bellMap = _asMap(bell);
    final rawSettings = bellMap['timeSettings'];
    final settings = rawSettings is Map
        ? Map<String, dynamic>.from(rawSettings)
        : const <String, dynamic>{};
    final now = DateTime.now();
    final state = BodockBellScheduleCalculator.evaluateNow(
      now,
      BodockTimeSettings.fromJson(settings),
    );
    return {
      'ok': true,
      'origin': 'bodock',
      'status': state.status,
      'label': state.label,
      'period': state.period,
      'nextPeriod': state.nextSlot?.period,
      'remainingSeconds': state.remainingSeconds,
      'now': now.toIso8601String(),
    };
  }
}

class _KernelCloudHostApi implements BodockCloudHostApi {
  _KernelCloudHostApi(this.manager);

  final BodockModuleManager manager;

  @override
  Future<List<Map<String, dynamic>>> listFiles([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMapList(
        await manager.syscalls.ipcCall('sys-drive', 'listFiles', params),
      );

  @override
  Future<List<Map<String, dynamic>>> listTbpLinks() async => _asMapList(
        await manager.syscalls.ipcCall(
          'sys-drive',
          'listFiles',
          const {'folder': 'bst-textbookpro'},
        ),
      );

  @override
  Future<Map<String, dynamic>> saveTbpLink(Map<String, dynamic> params) async =>
      _asMap(
        await manager.syscalls.ipcCall('sys-drive', 'saveTbpLink', params),
      );

  @override
  Future<Map<String, dynamic>> updateTbpLink(
    Map<String, dynamic> params,
  ) async =>
      _asMap(
        await manager.syscalls.ipcCall('sys-drive', 'updateTbpLink', params),
      );

  @override
  Future<Map<String, dynamic>> deleteTbpLink(
    Map<String, dynamic> params,
  ) async =>
      _asMap(
        await manager.syscalls.ipcCall('sys-drive', 'deleteTbpLink', params),
      );

  @override
  Future<dynamic> rtdbGet(String path) =>
      manager.syscalls.ipcCall('sys-rtdb', 'get', {'path': path});

  @override
  Future<Map<String, dynamic>> rtdbSet(String path, dynamic value) async =>
      _asMap(
        await manager.syscalls.ipcCall(
          'sys-rtdb',
          'set',
          {'path': path, 'value': value},
        ),
      );
}

class _KernelTbpHostApi implements BodockTbpHostApi {
  _KernelTbpHostApi(this.manager);

  final BodockModuleManager manager;

  @override
  Future<List<Map<String, dynamic>>> listTextbooks([
    Map<String, dynamic> params = const {},
  ]) async =>
      _asMapList(
        await manager.syscalls.ipcCall('sys-tbp', 'listTextbooks', params),
      );

  @override
  Future<Map<String, dynamic>> openTextbook(
    Map<String, dynamic> params,
  ) async =>
      _asMap(await manager.syscalls.ipcCall('sys-tbp', 'openTextbook', params));
}

class _KernelPdfHostApi implements BodockPdfHostApi {
  _KernelPdfHostApi(this.manager);

  final BodockModuleManager manager;

  @override
  Future<Map<String, dynamic>> openPdf(Map<String, dynamic> params) async =>
      _asMap(await manager.syscalls.ipcCall('sys-pdf', 'openPdf', params));

  @override
  Future<Map<String, dynamic>> loadAnnotations(String pdfPath) async {
    if (pdfPath.trim().isEmpty) {
      return {'ok': true, 'pages': const <String, dynamic>{}};
    }
    final loaded = await BodockPdfAnnotatorService.loadSidecar(pdfPath);
    final pages = <String, dynamic>{
      for (final entry in loaded.entries)
        '${entry.key}': entry.value.map((s) => s.toJson()).toList(),
    };
    return {'ok': true, 'pdfPath': pdfPath, 'pages': pages};
  }

  @override
  Future<Map<String, dynamic>> saveAnnotations(
    String pdfPath,
    Map<String, dynamic> pages, {
    int currentPage = 1,
  }) async {
    if (pdfPath.trim().isEmpty) {
      return {'ok': false, 'error': 'pdfPath is required'};
    }
    final parsed = <int, List<BodockPdfStroke>>{};
    for (final entry in pages.entries) {
      final pageNum = int.tryParse(entry.key);
      if (pageNum == null) continue;
      final rawList = entry.value is List ? entry.value as List : const [];
      parsed[pageNum] = rawList
          .whereType<Map>()
          .map((m) => BodockPdfStroke.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    }
    await BodockPdfAnnotatorService.saveSidecar(
      pdfPath: pdfPath,
      pageStrokes: parsed,
      currentPage: currentPage,
    );
    return {'ok': true, 'pdfPath': pdfPath, 'currentPage': currentPage};
  }
}
