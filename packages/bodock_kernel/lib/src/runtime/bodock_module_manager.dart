import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bodock_module.dart';
import '../syscalls/bodock_syscalls.dart';
import 'bodock_kernel_update_service.dart';

/// Result of looking up a school in Boardest Control Firestore (`control_configs/{schoolId}`)
/// and resolving its NEIS & Comcigan identifiers.
class BodockSchoolLookupResult {
  const BodockSchoolLookupResult({
    required this.found,
    required this.schoolId,
    this.schoolName = '',
    this.comciganCode = 0,
    this.atptCode = '',
    this.sdSchulCode = '',
    this.timeSettings = const {},
    this.error,
  });

  final bool found;
  final String schoolId;
  final String schoolName;
  final int comciganCode;
  final String atptCode;
  final String sdSchulCode;
  final Map<String, dynamic> timeSettings;
  final String? error;

  Map<String, dynamic> toJson() => {
        'found': found,
        'schoolId': schoolId,
        'schoolName': schoolName,
        'comciganCode': comciganCode,
        'atptCode': atptCode,
        'sdSchulCode': sdSchulCode,
        'timeSettings': timeSettings,
        if (error != null) 'error': error,
      };
}

/// Result of Teacher Google OAuth via `https://boardest-teacher-oauth.web.app`.
class BodockTeacherAuthResult {
  const BodockTeacherAuthResult({
    required this.success,
    this.token = '',
    this.email = '',
    this.teacherName = '',
    this.schoolId = '',
    this.schoolName = '',
    this.schoolLookup,
    this.error,
  });

  final bool success;
  final String token;
  final String email;
  final String teacherName;
  final String schoolId;
  final String schoolName;
  final BodockSchoolLookupResult? schoolLookup;
  final String? error;

  Map<String, dynamic> toJson() => {
        'success': success,
        'token': token,
        'email': email,
        'teacherName': teacherName,
        'schoolId': schoolId,
        'schoolName': schoolName,
        if (schoolLookup != null) 'schoolLookup': schoolLookup!.toJson(),
        if (error != null) 'error': error,
      };
}

/// Bo-dock Layer 0 Hot-Swap Module Manager.
/// Downloads, verifies (SHA-256), unpacks, and updates `.bodock` bundles
/// from both the Layer 1A system module registry (`https://bdo.web.app/sysmod/registry.json`)
/// and the public store registry (`https://hijiwho.github.io/Bodock-store/registry.json`)
/// without reinstalling the launcher or tools binary.
class BodockModuleManager extends ChangeNotifier {
  BodockModuleManager({
    this.registryUrl = 'https://hijiwho.github.io/Bodock-store/registry.json',
    this.sysmodRegistryUrl = 'https://bdo.web.app/sysmod/registry.json',
    BodockSyscalls? syscalls,
  }) : syscalls = syscalls ?? BodockSyscalls() {
    if (!kIsWeb && HttpOverrides.current == null) {
      installBodockHttpOverrides();
    }
    _registerBuiltInBridgeServices();
  }

  static const String _installedPrefKey = 'bodock_installed_modules_v1';
  static const String _customIconsPrefKey = 'bodock_custom_icons_v1';
  static const String _oobeProfilePrefKey = 'bodock_oobe_profile_v1';
  static const String _sysSchoolProfileKvKey = 'sys_school_profile_v1';
  static const String _cacheTodayTimetablePrefKey =
      'bodock_cache_today_timetable_v1';
  static const String _cacheTodayMealPrefKey = 'bodock_cache_today_meal_v1';
  static const String _cacheTomorrowMealPrefKey =
      'bodock_cache_tomorrow_meal_v1';

  static const String _firestoreControlConfigsBaseUrl =
      'https://firestore.googleapis.com/v1/projects/jiwhosboardest/databases/(default)/documents/control_configs';
  static const String _rtdbBaseUrl =
      'https://jiwhosboardest-default-rtdb.firebaseio.com';
  static const String _neisBaseUrl = 'https://open.neis.go.kr/hub';
  static const String _neisApiKey = '821179541cf54b6288d51741f30e1c90';
  static const String _comciganBaseUrl = 'https://comcigan.jiwho.workers.dev';
  static const String _teacherOAuthBaseUrl =
      'https://boardest-teacher-oauth.web.app';
  static const String _driveApiBase = 'https://www.googleapis.com/drive/v3';

  static const List<String> validRoles = ['teacher', 'student', 'class'];

  /// Mandatory Layer 1A System Modules downloaded automatically on first boot.
  static const List<String> requiredSystemModuleIds = [
    'sys-store',
    'sys-auth',
    'sys-rtdb',
    'sys-drive',
    'sys-neis',
    'sys-school',
    'sys-pdf',
    'sys-tbp',
    'sys-ppt-overlay',
    'second-layer',
  ];

  final String registryUrl;
  final String sysmodRegistryUrl;
  final BodockSyscalls syscalls;

  BodockRegistry? _registry;
  BodockRegistry? _sysmodRegistry;
  final Map<String, BodockModuleManifest> _installed = {};
  final Map<String, BodockModuleManifest> _availableUpdates = {};
  final Map<String, String> _customIconPaths = {};
  bool _bootstrapped = false;
  bool _pptOverlayActive = false;
  String _pptOverlayTarget = 'ppt';

  // Persisted Boardest-style OOBE / school & teacher profile state
  String _userRole = 'class';
  String _schoolId = '';
  String _schoolName = '';
  int _comciganCode = 0;
  String _atptCode = '';
  String _sdSchulCode = '';
  Map<String, dynamic> _timeSettings = {};
  int _grade = 1;
  int _classNo = 1;
  String _teacherDriveToken = '';
  String _teacherEmail = '';
  String _teacherName = '';
  bool _oobeCompleted = false;

  // Cached live school widget payloads (persisted in memory + SharedPreferences)
  Map<String, dynamic>? _cachedTodayTimetable;
  Map<String, dynamic>? _cachedTodayMeal;
  Map<String, dynamic>? _cachedTomorrowMeal;

  BodockRegistry? get registry => _registry;
  BodockRegistry? get sysmodRegistry => _sysmodRegistry;
  bool get bootstrapped => _bootstrapped;

  String get userRole => _userRole;
  String get schoolId => _schoolId;
  String get schoolName => _schoolName;
  int get comciganCode => _comciganCode;
  String get atptCode => _atptCode;
  String get sdSchulCode => _sdSchulCode;
  Map<String, dynamic> get timeSettings => Map.unmodifiable(_timeSettings);
  int get grade => _grade;
  int get classNo => _classNo;
  String get teacherDriveToken => _teacherDriveToken;
  String get teacherEmail => _teacherEmail;
  String get teacherName => _teacherName;
  bool get isTeacherSignedIn =>
      _teacherEmail.isNotEmpty || _teacherDriveToken.isNotEmpty;
  bool get oobeCompleted => _oobeCompleted;

  Map<String, dynamic>? get cachedTodayTimetable => _cachedTodayTimetable;
  Map<String, dynamic>? get cachedTodayMeal => _cachedTodayMeal;
  Map<String, dynamic>? get cachedTomorrowMeal => _cachedTomorrowMeal;

  static String roleLabel(String role) {
    switch (role) {
      case 'teacher':
        return '교사';
      case 'student':
        return '학생';
      case 'class':
      default:
        return '교실';
    }
  }

  static String roleAudienceLabel(String role) {
    switch (role) {
      case 'teacher':
        return '교사용';
      case 'student':
        return '학생용';
      case 'class':
      default:
        return '교실용';
    }
  }

  bool get hasAllRequiredSystemModules =>
      requiredSystemModuleIds.every(_installed.containsKey);

  List<BodockModuleManifest> get installedModules =>
      _installed.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  List<BodockModuleManifest> get installedFirstPartyApps => _installed.values
      .where((m) => m.layer == BodockLayer.firstmod)
      .toList()
    ..sort((a, b) => a.name.compareTo(b.name));

  /// Installed non-service modules (First-Party & Second-Party) matching [userRole].
  List<BodockModuleManifest> get installedAppsForCurrentRole => _installed.values
      .where((m) => !m.isService && m.supportsRole(_userRole))
      .toList()
    ..sort((a, b) => a.name.compareTo(b.name));

  List<BodockModuleManifest> get installedServices => _installed.values
      .where((m) => m.layer == BodockLayer.sysmod)
      .toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  /// Installed modules that have a newer version available in either registry.
  List<BodockModuleManifest> get availableUpdates =>
      _availableUpdates.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  BodockModuleManifest? getAvailableUpdate(String id) => _availableUpdates[id];

  /// Combined deduplicated catalog of both public store and system registries.
  List<BodockModuleManifest> get allCatalogModules {
    final map = <String, BodockModuleManifest>{};
    for (final m
        in _sysmodRegistry?.modules ?? const <BodockModuleManifest>[]) {
      map[m.id] = m;
    }
    for (final m in _registry?.modules ?? const <BodockModuleManifest>[]) {
      final existing = map[m.id];
      if (existing == null || isNewerVersion(m.version, existing.version)) {
        map[m.id] = m;
      }
    }
    final list = map.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    return list;
  }

  BodockModuleManifest? getInstalled(String id) => _installed[id];

  String? getCustomIconPath(String targetId) => _customIconPaths[targetId];

  Map<String, dynamic> _buildProfilePayload() => {
        'role': _userRole,
        'schoolId': _schoolId,
        'schoolName': _schoolName,
        'comciganCode': _comciganCode,
        'atptCode': _atptCode,
        'sdSchulCode': _sdSchulCode,
        'timeSettings': _timeSettings,
        'grade': _grade,
        'classNo': _classNo,
        'teacherDriveToken': _teacherDriveToken,
        'teacherEmail': _teacherEmail,
        'teacherName': _teacherName,
        'oobeCompleted': _oobeCompleted,
        'dedicatedRoom': false,
      };

  Future<void> _persistProfile() async {
    final payload = _buildProfilePayload();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_oobeProfilePrefKey, jsonEncode(payload));
    await syscalls.kvSet('sys-school', _sysSchoolProfileKvKey, payload);
  }

  /// Looks up a school in Boardest Control Firestore (`control_configs/{schoolId}`),
  /// resolves NEIS office/school codes (`atptCode`, `sdSchulCode`), and persists the profile.
  Future<BodockSchoolLookupResult> lookupSchoolById(String schoolId) async {
    final normalizedId = schoolId.trim().toLowerCase();
    if (normalizedId.isEmpty) {
      return const BodockSchoolLookupResult(
        found: false,
        schoolId: '',
        error: '학교 ID를 입력해 주세요.',
      );
    }

    try {
      final firestoreUri = Uri.parse(
        '$_firestoreControlConfigsBaseUrl/${Uri.encodeComponent(normalizedId)}',
      );
      final resp = await bodockHttpGet(
        firestoreUri,
        timeout: const Duration(seconds: 12),
      );

      if (resp.statusCode == 404) {
        return BodockSchoolLookupResult(
          found: false,
          schoolId: normalizedId,
          error: 'Boardest Control에 등록되지 않은 학교 ID입니다 ($normalizedId).',
        );
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return BodockSchoolLookupResult(
          found: false,
          schoolId: normalizedId,
          error: '학교 서버 조회 실패 (HTTP ${resp.statusCode})',
        );
      }

      final doc = jsonDecode(resp.body) as Map<String, dynamic>;
      final fields = doc['fields'] as Map<String, dynamic>? ?? const {};

      final schoolName =
          (_extractFirestoreValue(fields['schoolName'])?.toString() ?? '')
              .trim();
      var parsedComcigan = _parseIntValue(
        _extractFirestoreValue(fields['comciganCode']),
      );

      final rawTimeSettings = _extractFirestoreValue(fields['timeSettings']);
      final timeSettings = <String, dynamic>{};
      if (rawTimeSettings is Map) {
        for (final key in const [
          'lessonDuration',
          'breakDuration',
          'lunchDuration',
          'lunchAfterPeriod',
          'firstPeriodStart',
        ]) {
          if (rawTimeSettings.containsKey(key) &&
              rawTimeSettings[key] != null) {
            timeSettings[key] = rawTimeSettings[key];
          }
        }
      }

      // Resolve NEIS atptCode & sdSchulCode from schoolName
      var resolvedAtpt = '';
      var resolvedSdSchul = '';
      if (schoolName.isNotEmpty) {
        final neisCodes = await _resolveNeisSchoolCodes(schoolName);
        if (neisCodes != null) {
          resolvedAtpt = neisCodes.$1;
          resolvedSdSchul = neisCodes.$2;
        }
        if (parsedComcigan == 0) {
          final searchedCode = await _searchComciganSchoolCode(schoolName);
          if (searchedCode > 0) {
            parsedComcigan = searchedCode;
          }
        }
      }

      _schoolId = normalizedId;
      if (schoolName.isNotEmpty) _schoolName = schoolName;
      _comciganCode = parsedComcigan;
      _atptCode = resolvedAtpt;
      _sdSchulCode = resolvedSdSchul;
      _timeSettings = timeSettings;

      await _persistProfile();
      notifyListeners();

      return BodockSchoolLookupResult(
        found: true,
        schoolId: normalizedId,
        schoolName: _schoolName,
        comciganCode: _comciganCode,
        atptCode: _atptCode,
        sdSchulCode: _sdSchulCode,
        timeSettings: Map<String, dynamic>.from(_timeSettings),
      );
    } catch (e) {
      return BodockSchoolLookupResult(
        found: false,
        schoolId: normalizedId,
        error: '학교 정보 조회 중 네트워크 오류가 발생했습니다: $e',
      );
    }
  }

  /// Resolves NEIS `ATPT_OFCDC_SC_CODE` and `SD_SCHUL_CODE` for [schoolName].
  Future<(String, String)?> _resolveNeisSchoolCodes(String schoolName) async {
    final trimmed = schoolName.trim();
    if (trimmed.isEmpty) return null;
    try {
      final uri = Uri.parse(
        '$_neisBaseUrl/schoolInfo?KEY=$_neisApiKey&Type=json&pIndex=1&pSize=5'
        '&SCHUL_NM=${Uri.encodeQueryComponent(trimmed)}',
      );
      final resp = await bodockHttpGet(uri, timeout: const Duration(seconds: 10));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final schoolInfo = decoded['schoolInfo'] as List<dynamic>?;
      if (schoolInfo == null || schoolInfo.length < 2) return null;
      final rows =
          (schoolInfo[1] as Map<String, dynamic>)['row'] as List<dynamic>?;
      if (rows == null || rows.isEmpty) return null;

      // Prefer exact name match if multiple schools are returned.
      Map<String, dynamic>? chosen;
      for (final r in rows.whereType<Map<String, dynamic>>()) {
        if ((r['SCHUL_NM']?.toString().trim() ?? '') == trimmed) {
          chosen = r;
          break;
        }
      }
      chosen ??= rows.first as Map<String, dynamic>;

      final atpt = chosen['ATPT_OFCDC_SC_CODE']?.toString().trim() ?? '';
      final sdSchul = chosen['SD_SCHUL_CODE']?.toString().trim() ?? '';
      if (atpt.isEmpty || sdSchul.isEmpty) return null;
      return (atpt, sdSchul);
    } catch (_) {
      return null;
    }
  }

  /// Searches Comcigan worker for a school code given [schoolName].
  Future<int> _searchComciganSchoolCode(String schoolName) async {
    final trimmed = schoolName.trim();
    if (trimmed.isEmpty) return 0;
    try {
      final uri = Uri.parse(
        '$_comciganBaseUrl/api/comcigan/search?school=${Uri.encodeQueryComponent(trimmed)}',
      );
      final resp = await bodockHttpGet(uri, timeout: const Duration(seconds: 10));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return 0;
      final decoded = jsonDecode(resp.body);

      List<dynamic> candidates = const [];
      if (decoded is List) {
        candidates = decoded;
      } else if (decoded is Map<String, dynamic>) {
        final rawList = decoded['schools'] ??
            decoded['results'] ??
            decoded['학교검색'] ??
            decoded['data'];
        if (rawList is List) {
          candidates = rawList;
        } else if (decoded['code'] != null) {
          return _parseIntValue(decoded['code']);
        }
      }

      for (final item in candidates) {
        if (item is Map) {
          final code = _parseIntValue(item['code'] ?? item['schoolCode'] ?? item['id']);
          if (code > 0) return code;
        } else if (item is List && item.length >= 4) {
          final code = _parseIntValue(item[3]);
          if (code > 0) return code;
        }
      }
    } catch (_) {}
    return 0;
  }

  /// Launches Boardest Teacher Google OAuth (`https://boardest-teacher-oauth.web.app`)
  /// with a local loopback callback server (`127.0.0.1:1217`, fallback ephemeral port),
  /// persists teacher credentials, and auto-runs [lookupSchoolById] when `schoolId` is returned.
  Future<BodockTeacherAuthResult> startTeacherGoogleLogin({
    Duration timeout = const Duration(minutes: 3),
  }) async {
    if (kIsWeb) {
      return const BodockTeacherAuthResult(
        success: false,
        error: '웹 환경에서는 로컬 OAuth 콜백 서버를 사용할 수 없습니다.',
      );
    }

    HttpServer? server;
    try {
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 1217);
      } catch (_) {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      }

      final authUrl = '$_teacherOAuthBaseUrl/?target=win&port=${server.port}';
      final launched = await _launchExternalBrowser(authUrl);
      if (!launched) {
        return const BodockTeacherAuthResult(
          success: false,
          error: '외부 브라우저를 실행할 수 없습니다.',
        );
      }

      final completer = Completer<BodockTeacherAuthResult>();
      final sub = server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (path != '/oauth-callback' && !path.endsWith('/oauth-callback')) {
          req.response
            ..statusCode = HttpStatus.notFound
            ..headers.contentType = ContentType.text
            ..write('Bo-dock OAuth listener active.');
          await req.response.close();
          return;
        }

        final q = req.uri.queryParameters;
        final authStatus = (q['auth'] ?? '').trim().toLowerCase();
        final token = (q['token'] ?? q['access_token'] ?? '').trim();
        final email = (q['email'] ?? '').trim();
        final teacherName = (q['teacherName'] ?? q['name'] ?? '').trim();
        final schoolId = (q['schoolId'] ?? '').trim().toLowerCase();
        final schoolName = (q['schoolName'] ?? '').trim();

        final ok = authStatus == 'success' ||
            (authStatus.isEmpty && (token.isNotEmpty || email.isNotEmpty));

        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(_buildOAuthCallbackHtml(
            success: ok,
            teacherName: teacherName.isNotEmpty ? teacherName : email,
            schoolName: schoolName.isNotEmpty ? schoolName : schoolId,
          ));
        await req.response.close();

        if (!completer.isCompleted) {
          if (ok) {
            completer.complete(
              BodockTeacherAuthResult(
                success: true,
                token: token,
                email: email,
                teacherName: teacherName,
                schoolId: schoolId,
                schoolName: schoolName,
              ),
            );
          } else {
            completer.complete(
              BodockTeacherAuthResult(
                success: false,
                error: q['error'] ?? '교사 Google 로그인이 취소되었거나 실패했습니다.',
              ),
            );
          }
        }
      });

      BodockTeacherAuthResult result;
      try {
        result = await completer.future.timeout(timeout);
      } on TimeoutException {
        result = const BodockTeacherAuthResult(
          success: false,
          error: 'Google 로그인 응답 시간이 초과되었습니다. 다시 시도해 주세요.',
        );
      } finally {
        await sub.cancel();
      }

      if (!result.success) {
        return result;
      }

      _userRole = 'teacher';
      _teacherDriveToken = result.token;
      _teacherEmail = result.email;
      _teacherName = result.teacherName;
      if (result.schoolId.isNotEmpty) _schoolId = result.schoolId;
      if (result.schoolName.isNotEmpty) _schoolName = result.schoolName;

      await syscalls.kvSet('sys-auth', 'session_v1', {
        'accessToken': _teacherDriveToken,
        'email': _teacherEmail,
        'teacherName': _teacherName,
        'schoolId': _schoolId,
        'schoolName': _schoolName,
        'provider': 'boardest-teacher-oauth',
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      });

      BodockSchoolLookupResult? lookup;
      if (result.schoolId.isNotEmpty) {
        lookup = await lookupSchoolById(result.schoolId);
        if (_schoolName.isEmpty && result.schoolName.isNotEmpty) {
          _schoolName = result.schoolName;
        }
      }

      await _persistProfile();
      notifyListeners();

      return BodockTeacherAuthResult(
        success: true,
        token: _teacherDriveToken,
        email: _teacherEmail,
        teacherName: _teacherName,
        schoolId: _schoolId,
        schoolName: _schoolName,
        schoolLookup: lookup,
      );
    } catch (e) {
      return BodockTeacherAuthResult(
        success: false,
        error: '교사 Google 로그인 중 오류가 발생했습니다: $e',
      );
    } finally {
      try {
        await server?.close(force: true);
      } catch (_) {}
    }
  }

  static Future<bool> _launchExternalBrowser(String url) async {
    try {
      if (Platform.isWindows) {
        try {
          await Process.start(
            'msedge',
            [url],
            runInShell: true,
            mode: ProcessStartMode.detached,
          );
          return true;
        } catch (_) {
          await Process.start(
            'cmd',
            ['/c', 'start', '', url],
            runInShell: true,
            mode: ProcessStartMode.detached,
          );
          return true;
        }
      }
      if (Platform.isMacOS) {
        await Process.start('open', [url], mode: ProcessStartMode.detached);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
        return true;
      }
    } catch (_) {}
    return false;
  }

  static String _buildOAuthCallbackHtml({
    required bool success,
    required String teacherName,
    required String schoolName,
  }) {
    final safeTeacher = const HtmlEscape().convert(teacherName);
    final safeSchool = const HtmlEscape().convert(schoolName);
    final title = success ? 'Boardest 교사 로그인 완료' : '로그인 실패';
    final desc = success
        ? '${safeTeacher.isNotEmpty ? '$safeTeacher 선생님, ' : ''}Bo-dock 연결이 완료되었습니다'
            '${safeSchool.isNotEmpty ? ' ($safeSchool)' : ''}. 이 창을 닫고 Bo-dock으로 돌아가세요.'
        : '교사 계정 인증에 실패했습니다. Bo-dock 앱에서 다시 시도해 주세요.';
    return '''
<!doctype html>
<html lang="ko">
<head>
  <meta charset="utf-8" />
  <title>$title</title>
  <style>
    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #090d16; color: #f8fafc; display: flex; align-items: center; justify-content: center; min-height: 100vh; margin: 0; }
    .card { background: #111827; border: 1px solid #1f2937; border-radius: 16px; padding: 32px; max-width: 440px; text-align: center; }
    h1 { color: ${success ? '#00f5d4' : '#f87171'}; font-size: 20px; margin: 0 0 12px; }
    p { color: #cbd5e1; font-size: 14px; line-height: 1.6; margin: 0; }
  </style>
</head>
<body>
  <div class="card">
    <h1>$title</h1>
    <p>$desc</p>
  </div>
</body>
</html>
''';
  }

  /// Convenience helper for Home Widgets to fetch & cache today/tomorrow NEIS meal.
  Future<Map<String, dynamic>> fetchMeal({int offsetDays = 0, String? ymd}) async {
    final res = await syscalls.ipcCall('sys-neis', 'getMeal', {
      'offsetDays': offsetDays,
      'ymd': ?ymd,
    });
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Convenience helper for Home Widgets to fetch & cache Comcigan timetable.
  Future<Map<String, dynamic>> fetchTimetable({
    int? grade,
    int? classNo,
    int offset = 0,
    int? weekday,
  }) async {
    final res = await syscalls.ipcCall('sys-neis', 'getTimetable', {
      'grade': ?grade,
      'classNo': ?classNo,
      'offset': offset,
      'weekday': ?weekday,
    });
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Refreshes today's timetable, today's meal, and tomorrow's meal caches in parallel.
  Future<void> refreshSchoolWidgets() async {
    await Future.wait([
      fetchTimetable(),
      fetchMeal(offsetDays: 0),
      fetchMeal(offsetDays: 1),
    ]);
  }

  /// Saves the Boardest-style OOBE profile to SharedPreferences (`bodock_oobe_profile_v1`)
  /// and syncs it with the `sys-school` IPC service.
  Future<void> saveOobeProfile({
    required String role,
    required String schoolId,
    String schoolName = '',
    int grade = 1,
    int classNo = 1,
    int? comciganCode,
    String? atptCode,
    String? sdSchulCode,
    Map<String, dynamic>? timeSettings,
    String? teacherDriveToken,
    String? teacherEmail,
    String? teacherName,
  }) async {
    _userRole = validRoles.contains(role) ? role : 'class';
    _schoolId = schoolId.trim().toLowerCase();
    if (schoolName.trim().isNotEmpty || _schoolName.isEmpty) {
      _schoolName = schoolName.trim();
    }
    _grade = grade < 1 ? 1 : grade;
    _classNo = classNo < 1 ? 1 : classNo;
    if (comciganCode != null) _comciganCode = comciganCode;
    if (atptCode != null) _atptCode = atptCode.trim();
    if (sdSchulCode != null) _sdSchulCode = sdSchulCode.trim();
    if (timeSettings != null) _timeSettings = Map<String, dynamic>.from(timeSettings);
    if (teacherDriveToken != null) _teacherDriveToken = teacherDriveToken.trim();
    if (teacherEmail != null) _teacherEmail = teacherEmail.trim();
    if (teacherName != null) _teacherName = teacherName.trim();
    _oobeCompleted = true;

    await _persistProfile();
    notifyListeners();
  }

  /// Resets the persisted OOBE profile so the OOBE wizard runs again on next boot.
  Future<void> resetOobe() async {
    _userRole = 'class';
    _schoolId = '';
    _schoolName = '';
    _comciganCode = 0;
    _atptCode = '';
    _sdSchulCode = '';
    _timeSettings = {};
    _grade = 1;
    _classNo = 1;
    _teacherDriveToken = '';
    _teacherEmail = '';
    _teacherName = '';
    _oobeCompleted = false;
    _cachedTodayTimetable = null;
    _cachedTodayMeal = null;
    _cachedTomorrowMeal = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_oobeProfilePrefKey);
    await prefs.remove(_cacheTodayTimetablePrefKey);
    await prefs.remove(_cacheTodayMealPrefKey);
    await prefs.remove(_cacheTomorrowMealPrefKey);
    await syscalls.kvRemove('sys-school', _sysSchoolProfileKvKey);
    await syscalls.kvRemove('sys-auth', 'session_v1');
    notifyListeners();
  }

  /// Semantic version comparison: returns `true` iff [remote] is strictly newer than [local].
  static bool isNewerVersion(String remote, String local) {
    final rem = _parseSemver(remote);
    final loc = _parseSemver(local);

    final maxLen =
        rem.core.length > loc.core.length ? rem.core.length : loc.core.length;
    for (var i = 0; i < maxLen; i++) {
      final r = i < rem.core.length ? rem.core[i] : 0;
      final l = i < loc.core.length ? loc.core[i] : 0;
      if (r != l) return r > l;
    }

    // Release version (no pre-release tag) is newer than pre-release of same core.
    if (rem.preRelease == null && loc.preRelease != null) return true;
    if (rem.preRelease != null && loc.preRelease == null) return false;
    if (rem.preRelease != null && loc.preRelease != null) {
      final cmp = rem.preRelease!.compareTo(loc.preRelease!);
      if (cmp != 0) return cmp > 0;
    }

    // Compare optional numeric build metadata (e.g. 1.0.0+2 > 1.0.0+1).
    if (rem.buildNumber != null && loc.buildNumber != null) {
      return rem.buildNumber! > loc.buildNumber!;
    }
    return false;
  }

  static _ParsedSemver _parseSemver(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    int? buildNum;
    final plusIdx = cleaned.indexOf('+');
    if (plusIdx != -1) {
      buildNum = int.tryParse(cleaned.substring(plusIdx + 1).trim());
      cleaned = cleaned.substring(0, plusIdx);
    }
    String? preRelease;
    final dashIdx = cleaned.indexOf('-');
    if (dashIdx != -1) {
      preRelease = cleaned.substring(dashIdx + 1).trim();
      cleaned = cleaned.substring(0, dashIdx);
    }
    final core = cleaned
        .split('.')
        .map((part) => int.tryParse(part.trim()) ?? 0)
        .toList();
    while (core.length < 3) {
      core.add(0);
    }
    return _ParsedSemver(core, preRelease, buildNum);
  }

  Future<void> setCustomIconPath(String targetId, String? filePath) async {
    if (filePath == null || filePath.isEmpty) {
      _customIconPaths.remove(targetId);
    } else {
      _customIconPaths[targetId] = filePath;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_customIconsPrefKey, jsonEncode(_customIconPaths));
    notifyListeners();
  }

  Future<void> loadLocalState() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_installedPrefKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final m in BodockModuleManifest.decodeList(raw)) {
          _installed[m.id] = m;
        }
      } catch (_) {}
    }
    final rawIcons = prefs.getString(_customIconsPrefKey);
    if (rawIcons != null && rawIcons.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawIcons) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          if (v is String) _customIconPaths[k] = v;
        });
      } catch (_) {}
    }
    final rawOobe = prefs.getString(_oobeProfilePrefKey);
    if (rawOobe != null && rawOobe.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawOobe) as Map<String, dynamic>;
        final role = decoded['role']?.toString() ?? 'class';
        _userRole = validRoles.contains(role) ? role : 'class';
        _schoolId = decoded['schoolId']?.toString() ?? '';
        _schoolName = decoded['schoolName']?.toString() ?? '';
        _comciganCode = _parseIntValue(decoded['comciganCode']);
        _atptCode = decoded['atptCode']?.toString() ?? '';
        _sdSchulCode = decoded['sdSchulCode']?.toString() ?? '';
        if (decoded['timeSettings'] is Map) {
          _timeSettings = Map<String, dynamic>.from(
            decoded['timeSettings'] as Map,
          );
        }
        _grade = (decoded['grade'] as num?)?.toInt() ?? 1;
        _classNo = (decoded['classNo'] as num?)?.toInt() ?? 1;
        _teacherDriveToken = decoded['teacherDriveToken']?.toString() ?? '';
        _teacherEmail = decoded['teacherEmail']?.toString() ?? '';
        _teacherName = decoded['teacherName']?.toString() ?? '';
        _oobeCompleted = decoded['oobeCompleted'] == true;
        await syscalls.kvSet(
          'sys-school',
          _sysSchoolProfileKvKey,
          _buildProfilePayload(),
        );
      } catch (_) {}
    }

    _cachedTodayTimetable =
        _decodeCachedMap(prefs.getString(_cacheTodayTimetablePrefKey));
    _cachedTodayMeal =
        _decodeCachedMap(prefs.getString(_cacheTodayMealPrefKey));
    _cachedTomorrowMeal =
        _decodeCachedMap(prefs.getString(_cacheTomorrowMealPrefKey));

    _registerBuiltInBridgeServices();
    notifyListeners();
  }

  Map<String, dynamic>? _decodeCachedMap(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  void _registerBuiltInBridgeServices() {
    // 1. sys-store
    syscalls.registerService('sys-store', (method, params) async {
      switch (method) {
        case 'listCatalog':
          final reg = await fetchRegistry(force: params['force'] == true);
          return reg.modules.map((m) {
            final cur = _installed[m.id];
            return {
              ...m.toJson(),
              'installed': cur != null,
              if (cur != null) 'installedVersion': cur.version,
              'hasUpdate': cur != null && isNewerVersion(m.version, cur.version),
            };
          }).toList();
        case 'checkUpdates':
          final updates = await checkAllUpdates();
          return {
            'count': updates.length,
            'updates': updates.map((m) => m.toJson()).toList(),
          };
        case 'installModule':
          final id = params['id'] as String?;
          if (id == null || id.isEmpty) throw ArgumentError('id is required');
          final installed = await installById(id);
          return {'ok': true, 'id': installed.id, 'version': installed.version};
        case 'updateModule':
          final id = params['id'] as String?;
          if (id == null || id.isEmpty) throw ArgumentError('id is required');
          final target = _availableUpdates[id] ??
              allCatalogModules.where((m) => m.id == id).firstOrNull;
          if (target == null) {
            throw StateError('Update target not found: $id');
          }
          await updateModule(target);
          return {'ok': true, 'id': target.id, 'version': target.version};
        case 'updateAll':
          final count = await updateAllModules();
          return {'ok': true, 'updatedCount': count};
        case 'uninstallModule':
          final id = params['id'] as String?;
          if (id == null || id.isEmpty) throw ArgumentError('id is required');
          await uninstallModule(id);
          return {'ok': true, 'id': id};
        case 'listInstalled':
          return installedModules.map((m) => m.toJson()).toList();
        default:
          return {'ok': true, 'service': 'sys-store', 'method': method};
      }
    });

    // 2. sys-neis (Real live NEIS Meal + Comcigan Timetable with clean offline fallback)
    syscalls.registerService('sys-neis', (method, params) async {
      switch (method) {
        case 'getMeal':
          return _handleGetMeal(params);
        case 'getTimetable':
          return _handleGetTimetable(params);
        case 'getSchedule':
          return {
            'events': [
              {'dDay': 'D-3', 'title': '정보 알고리즘 수행평가'},
              {'dDay': 'D-7', 'title': '과학 실험 보고서 제출'},
            ],
          };
        default:
          return {'ok': true, 'service': 'sys-neis', 'method': method};
      }
    });

    // 3. sys-auth
    syscalls.registerService('sys-auth', (method, params) async {
      const shuffleMap = [
        ['Y1', 'X1', 'X2', 'Y2', 'X3', 'X4'],
        ['X1', 'Y1', 'X2', 'X3', 'Y2', 'X4'],
        ['X1', 'X2', 'Y1', 'X3', 'X4', 'Y2'],
        ['Y1', 'X1', 'X2', 'X3', 'Y2', 'X4'],
        ['X1', 'Y1', 'X2', 'X3', 'X4', 'Y2'],
      ];

      switch (method) {
        case 'getSession':
          final session = await syscalls.kvGet('sys-auth', 'session_v1');
          return {
            'authenticated': session != null || isTeacherSignedIn,
            'session': session ??
                (isTeacherSignedIn
                    ? {
                        'accessToken': _teacherDriveToken,
                        'email': _teacherEmail,
                        'teacherName': _teacherName,
                        'schoolId': _schoolId,
                        'schoolName': _schoolName,
                      }
                    : null),
          };
        case 'setSession':
          await syscalls.kvSet('sys-auth', 'session_v1', params);
          return {'ok': true, 'authenticated': true};
        case 'startTeacherGoogleLogin':
          final auth = await startTeacherGoogleLogin();
          return auth.toJson();
        case 'logout':
          _teacherDriveToken = '';
          _teacherEmail = '';
          _teacherName = '';
          await syscalls.kvRemove('sys-auth', 'session_v1');
          await _persistProfile();
          notifyListeners();
          return {'ok': true, 'authenticated': false};
        case 'encodeOtp':
          final rawCid = (params['cloudId'] ?? '07').toString().padLeft(2, '0');
          final cid = rawCid.substring(rawCid.length - 2);
          final rawTotp = (params['totp'] ?? '4821').toString().padLeft(4, '0');
          final totp = rawTotp.substring(rawTotp.length - 4);
          final m = DateTime.now().minute % 5;
          final tokens = {
            'Y1': cid[0],
            'Y2': cid[1],
            'X1': totp[0],
            'X2': totp[1],
            'X3': totp[2],
            'X4': totp[3],
          };
          final code = shuffleMap[m].map((k) => tokens[k]).join();
          return {'code': code, 'minuteBucket': m};
        case 'decodeOtp':
          final code = (params['code'] ?? '').toString().trim();
          if (code.length != 6) {
            throw ArgumentError('OTP must be 6 digits');
          }
          final offset = (params['minuteOffset'] as num?)?.toInt() ?? 0;
          final targetTime = DateTime.now().add(Duration(minutes: offset));
          final m = ((targetTime.minute % 5) + 5) % 5;
          final order = shuffleMap[m];
          final extracted = <String, String>{};
          for (var i = 0; i < 6; i++) {
            extracted[order[i]] = code[i];
          }
          return {
            'cloudId': '${extracted['Y1']}${extracted['Y2']}',
            'totp':
                '${extracted['X1']}${extracted['X2']}${extracted['X3']}${extracted['X4']}',
            'minuteBucket': m,
          };
        case 'createQrPairSession':
          final sid =
              'qr_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
          final pairData = {
            'sessionId': sid,
            'pairUrl': '$_teacherOAuthBaseUrl/pair?sid=$sid',
            'status': 'pending',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
          };
          await syscalls.kvSet('sys-auth', 'qr_$sid', pairData);
          return pairData;
        case 'pollQrPairSession':
          final sid = params['sessionId']?.toString() ?? '';
          final saved = await syscalls.kvGet('sys-auth', 'qr_$sid');
          return saved ?? {'sessionId': sid, 'status': 'pending'};
        default:
          return {'authenticated': isTeacherSignedIn, 'service': 'sys-auth'};
      }
    });

    // 4. sys-rtdb
    syscalls.registerService('sys-rtdb', (method, params) async {
      String rtdbUrl(String path) {
        final clean = path.replaceAll(RegExp(r'^/+|/+$'), '');
        return '$_rtdbBaseUrl/$clean.json';
      }

      switch (method) {
        case 'get':
          final path = params['path']?.toString() ?? '';
          final cacheKey = 'rtdb_cache_$path';
          try {
            final resp = await syscalls.netFetch(rtdbUrl(path), method: 'GET');
            final status = resp['status'] as int? ?? 500;
            if (status >= 200 && status < 300) {
              final body = resp['body'] as String? ?? '';
              final data = body.isNotEmpty ? jsonDecode(body) : null;
              await syscalls.kvSet('sys-rtdb', cacheKey, {
                'ts': DateTime.now().millisecondsSinceEpoch,
                'data': data,
              });
              return data;
            }
          } catch (_) {}
          final cached = await syscalls.kvGet('sys-rtdb', cacheKey);
          return cached is Map ? cached['data'] : null;
        case 'set':
          final path = params['path']?.toString() ?? '';
          final value = params['value'];
          await syscalls.kvSet('sys-rtdb', 'rtdb_cache_$path', {
            'ts': DateTime.now().millisecondsSinceEpoch,
            'data': value,
          });
          try {
            final resp = await syscalls.netFetch(
              rtdbUrl(path),
              method: 'PUT',
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(value),
            );
            final status = resp['status'] as int? ?? 500;
            return {'ok': status >= 200 && status < 300, 'status': status};
          } catch (e) {
            return {'ok': true, 'offlineCached': true, 'error': e.toString()};
          }
        case 'patch':
          final path = params['path']?.toString() ?? '';
          final value = params['value'];
          try {
            final resp = await syscalls.netFetch(
              rtdbUrl(path),
              method: 'PATCH',
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(value),
            );
            final status = resp['status'] as int? ?? 500;
            return {'ok': status >= 200 && status < 300, 'status': status};
          } catch (e) {
            return {'ok': true, 'offlineCached': true, 'error': e.toString()};
          }
        case 'remove':
          final path = params['path']?.toString() ?? '';
          await syscalls.kvRemove('sys-rtdb', 'rtdb_cache_$path');
          try {
            final resp =
                await syscalls.netFetch(rtdbUrl(path), method: 'DELETE');
            final status = resp['status'] as int? ?? 500;
            return {'ok': status >= 200 && status < 300, 'status': status};
          } catch (e) {
            return {'ok': true, 'offlineCached': true, 'error': e.toString()};
          }
        case 'checkInClassroomOnce':
          final school = params['schoolCode']?.toString() ??
              (_schoolId.isNotEmpty ? _schoolId : 'demo');
          final classId = params['classId']?.toString() ?? '$_grade-$_classNo';
          final payload = {
            'classId': classId,
            'registeredAt': DateTime.now().millisecondsSinceEpoch,
            'status': 'online',
          };
          return await syscalls.ipcCall('sys-rtdb', 'set', {
            'path': 'classrooms/$school/$classId',
            'value': payload,
          });
        case 'listOnlineClassrooms':
          final school = params['schoolCode']?.toString() ??
              (_schoolId.isNotEmpty ? _schoolId : 'demo');
          final raw = await syscalls.ipcCall(
            'sys-rtdb',
            'get',
            {'path': 'classrooms/$school'},
          );
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          const ttlMs = 24 * 60 * 60 * 1000;
          final online = <Map<String, dynamic>>[];
          if (raw is Map) {
            raw.forEach((k, v) {
              if (v is Map) {
                final ts = (v['registeredAt'] as num?)?.toInt() ?? 0;
                if (nowMs - ts <= ttlMs) {
                  online.add({
                    'classId': k.toString(),
                    ...v.map((ek, ev) => MapEntry(ek.toString(), ev)),
                  });
                }
              }
            });
          }
          return {'schoolCode': school, 'online': online};
        case 'sendMealCall':
          final school = params['schoolCode']?.toString() ??
              (_schoolId.isNotEmpty ? _schoolId : 'demo');
          final payload = {
            'targetClass': params['targetClass'] ?? 'ALL',
            'message': params['message'] ?? '급식실로 이동해 주세요!',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
          };
          return await syscalls.ipcCall('sys-rtdb', 'set', {
            'path': 'meal_calls/$school/latest',
            'value': payload,
          });
        case 'sendClassMessage':
          final school = params['schoolCode']?.toString() ??
              (_schoolId.isNotEmpty ? _schoolId : 'demo');
          final targetClass = params['targetClass']?.toString() ?? 'ALL';
          final payload = {
            'targetClass': targetClass,
            'message': params['message'] ?? '',
            'sender': params['sender'] ?? '교사',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
          };
          return await syscalls.ipcCall('sys-rtdb', 'set', {
            'path': 'messages/$school/$targetClass/latest',
            'value': payload,
          });
        default:
          return {'ok': true, 'service': 'sys-rtdb', 'method': method};
      }
    });

    // 5. sys-drive
    syscalls.registerService('sys-drive', (method, params) async {
      const standardFolders = ['bst-save', 'bst-pen', 'bst-textbookpro'];
      final sessionRes = await syscalls.ipcCall('sys-auth', 'getSession', {});
      final session = sessionRes is Map ? sessionRes['session'] : null;
      final sessionToken =
          session is Map ? session['accessToken']?.toString() : null;
      final accessToken = (sessionToken != null && sessionToken.isNotEmpty)
          ? sessionToken
          : (_teacherDriveToken.isNotEmpty ? _teacherDriveToken : null);

      switch (method) {
        case 'ensureStandardFolders':
          if (accessToken != null && accessToken.isNotEmpty) {
            try {
              final ensured = <Map<String, dynamic>>[];
              for (final name in standardFolders) {
                final q = Uri.encodeComponent(
                  "name='$name' and mimeType='application/vnd.google-apps.folder' and trashed=false",
                );
                final resp = await syscalls.netFetch(
                  '$_driveApiBase/files?q=$q&fields=files(id,name)',
                  headers: {'Authorization': 'Bearer $accessToken'},
                );
                if (resp['status'] == 200) {
                  final decoded = jsonDecode(resp['body'] as String)
                      as Map<String, dynamic>;
                  final files = decoded['files'] as List<dynamic>? ?? const [];
                  if (files.isNotEmpty) {
                    ensured.add(files.first as Map<String, dynamic>);
                    continue;
                  }
                }
                ensured.add({'id': 'local_$name', 'name': name});
              }
              return {'ok': true, 'folders': ensured, 'origin': 'drive'};
            } catch (_) {}
          }
          return {
            'ok': true,
            'folders': standardFolders
                .map((name) => {'id': 'local_$name', 'name': name})
                .toList(),
            'origin': 'local-fallback',
          };
        case 'listFiles':
          final folder = params['folder']?.toString() ?? 'bst-save';
          if (accessToken != null && accessToken.isNotEmpty) {
            try {
              final q = Uri.encodeComponent('trashed=false');
              final resp = await syscalls.netFetch(
                '$_driveApiBase/files?q=$q&pageSize=20&fields=files(id,name,mimeType,modifiedTime)',
                headers: {'Authorization': 'Bearer $accessToken'},
              );
              if (resp['status'] == 200) {
                final decoded =
                    jsonDecode(resp['body'] as String) as Map<String, dynamic>;
                return {
                  'ok': true,
                  'folder': folder,
                  'files': decoded['files'] ?? const [],
                  'origin': 'drive',
                };
              }
            } catch (_) {}
          }
          final fallbackFiles = folder == 'bst-textbookpro'
              ? [
                  {
                    'id': 'tbp_math_1',
                    'name': '중학 수학 1 (스마트 교과서).tbp',
                    'mimeType': 'application/vnd.bodock.tbp',
                  },
                  {
                    'id': 'tbp_science_1',
                    'name': '통합과학 실험 가이드.tbp',
                    'mimeType': 'application/vnd.bodock.tbp',
                  },
                ]
              : [
                  {
                    'id': 'sample_lesson_pdf',
                    'name': '오늘의 수업 자료.pdf',
                    'mimeType': 'application/pdf',
                  },
                  {
                    'id': 'sample_canva_bst',
                    'name': '단원 정리 교안.canva.bst',
                    'mimeType': 'application/json',
                  },
                ];
          return {
            'ok': true,
            'folder': folder,
            'files': fallbackFiles,
            'origin': 'local-fallback',
          };
        case 'createMirroredFolder':
          final name = params['name']?.toString() ?? 'untitled';
          return {
            'ok': true,
            'id': 'mirror_${name.hashCode.abs()}',
            'name': name,
            'parent': params['parent'] ?? 'bst-pen',
          };
        default:
          return {'ok': true, 'service': 'sys-drive', 'method': method};
      }
    });

    // 6. sys-school (synced with persisted OOBE profile & Boardest Control lookup)
    syscalls.registerService('sys-school', (method, params) async {
      switch (method) {
        case 'lookupSchool':
          final id = params['schoolId']?.toString() ?? _schoolId;
          final res = await lookupSchoolById(id);
          return res.toJson();
        case 'getProfile':
          final saved =
              await syscalls.kvGet('sys-school', _sysSchoolProfileKvKey);
          if (saved is Map<String, dynamic>) {
            return {
              ..._buildProfilePayload(),
              ...saved,
              'schoolName': (saved['schoolName']?.toString().isNotEmpty ?? false)
                  ? saved['schoolName']
                  : (_schoolName.isNotEmpty ? _schoolName : 'Bo-dock 스마트 스쿨'),
            };
          }
          return {
            ..._buildProfilePayload(),
            'schoolName':
                _schoolName.isNotEmpty ? _schoolName : 'Bo-dock 스마트 스쿨',
          };
        case 'setProfile':
          final roleRaw = params['role']?.toString();
          if (roleRaw != null && validRoles.contains(roleRaw)) {
            _userRole = roleRaw;
          }
          if (params['schoolId'] != null) {
            _schoolId = params['schoolId'].toString().trim().toLowerCase();
          }
          if (params['schoolName'] != null) {
            _schoolName = params['schoolName'].toString().trim();
          }
          if (params['comciganCode'] != null) {
            _comciganCode = _parseIntValue(params['comciganCode']);
          }
          if (params['atptCode'] != null) {
            _atptCode = params['atptCode'].toString().trim();
          }
          if (params['sdSchulCode'] != null) {
            _sdSchulCode = params['sdSchulCode'].toString().trim();
          }
          if (params['timeSettings'] is Map) {
            _timeSettings =
                Map<String, dynamic>.from(params['timeSettings'] as Map);
          }
          if (params['grade'] is num) {
            _grade = (params['grade'] as num).toInt();
          }
          if (params['classNo'] is num) {
            _classNo = (params['classNo'] as num).toInt();
          }
          if (params['teacherDriveToken'] != null) {
            _teacherDriveToken = params['teacherDriveToken'].toString().trim();
          }
          if (params['teacherEmail'] != null) {
            _teacherEmail = params['teacherEmail'].toString().trim();
          }
          if (params['teacherName'] != null) {
            _teacherName = params['teacherName'].toString().trim();
          }
          if (params['oobeCompleted'] is bool) {
            _oobeCompleted = params['oobeCompleted'] as bool;
          }
          final merged = {
            ..._buildProfilePayload(),
            ...params,
            ..._buildProfilePayload(),
          };
          await syscalls.kvSet('sys-school', _sysSchoolProfileKvKey, merged);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_oobeProfilePrefKey, jsonEncode(merged));
          notifyListeners();
          return {'ok': true, 'profile': merged};
        default:
          return {'ok': true, 'service': 'sys-school', 'method': method};
      }
    });

    // 7. sys-pdf
    syscalls.registerService('sys-pdf', (method, params) async {
      switch (method) {
        case 'openPdf':
          await syscalls.openModule('second-layer', {
            'url': params['url']?.toString() ?? 'https://bdo.web.app/pdf-pen/',
            'title': params['title']?.toString() ?? 'PDF · 판서 뷰어',
            'moduleId': 'pdf-pen',
            if (params['fileId'] != null) 'fileId': params['fileId'],
          });
          return {'ok': true, 'engine': 'sys-pdf'};
        default:
          return {'ok': true, 'ready': true, 'engine': 'sys-pdf'};
      }
    });

    // 8. sys-tbp
    syscalls.registerService('sys-tbp', (method, params) async {
      switch (method) {
        case 'listTextbooks':
          return await syscalls.ipcCall(
            'sys-drive',
            'listFiles',
            {'folder': 'bst-textbookpro'},
          );
        case 'openTextbook':
          final textbookId = params['id']?.toString() ?? 'tbp_math_1';
          final title = params['title']?.toString() ?? 'TextBook Pro 스마트 교과서';
          final url =
              params['url']?.toString() ?? 'https://bdo.web.app/textbookpro/';
          await syscalls.openModule('second-layer', {
            'url': url,
            'title': title,
            'moduleId': 'sys-tbp',
            'textbookId': textbookId,
          });
          return {'ok': true, 'textbookId': textbookId, 'engine': 'sys-tbp'};
        default:
          return {'ok': true, 'engine': 'sys-tbp', 'method': method};
      }
    });

    // 9. sys-ppt-overlay
    syscalls.registerService('sys-ppt-overlay', (method, params) async {
      switch (method) {
        case 'startOverlay':
          _pptOverlayActive = true;
          _pptOverlayTarget = params['type']?.toString() ?? 'ppt';
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
        case 'stopOverlay':
          _pptOverlayActive = false;
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
        case 'toggleOverlay':
          _pptOverlayActive = !_pptOverlayActive;
          if (params['type'] != null) {
            _pptOverlayTarget = params['type'].toString();
          }
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
        default:
          return {
            'ok': true,
            'target': _pptOverlayTarget,
            'overlayActive': _pptOverlayActive,
          };
      }
    });
  }

  Future<Map<String, dynamic>> _handleGetMeal(
    Map<String, dynamic> params,
  ) async {
    final now = DateTime.now();
    final offsetDays = (params['offsetDays'] as num?)?.toInt() ?? 0;
    final targetDate = now.add(Duration(days: offsetDays));
    final todayYmd = _formatYmd(now);
    final tomorrowYmd = _formatYmd(now.add(const Duration(days: 1)));
    final ymd = (params['ymd']?.toString().trim().isNotEmpty ?? false)
        ? params['ymd'].toString().trim()
        : _formatYmd(targetDate);

    var officeCode =
        (params['atptCode'] ?? params['officeCode'])?.toString().trim() ?? '';
    var schoolCode =
        (params['sdSchulCode'] ?? params['schoolCode'])?.toString().trim() ??
            '';

    if (officeCode.isEmpty) officeCode = _atptCode;
    if (schoolCode.isEmpty) schoolCode = _sdSchulCode;

    if ((officeCode.isEmpty || schoolCode.isEmpty) && _schoolName.isNotEmpty) {
      final resolved = await _resolveNeisSchoolCodes(_schoolName);
      if (resolved != null) {
        officeCode = resolved.$1;
        schoolCode = resolved.$2;
        _atptCode = officeCode;
        _sdSchulCode = schoolCode;
        await _persistProfile();
      }
    }

    final cacheKey =
        'neis_meal_${officeCode.isNotEmpty ? officeCode : 'demo'}_${schoolCode.isNotEmpty ? schoolCode : 'demo'}_$ymd';

    if (officeCode.isNotEmpty && schoolCode.isNotEmpty) {
      try {
        final apiKey = (params['apiKey']?.toString().trim().isNotEmpty ?? false)
            ? params['apiKey'].toString().trim()
            : _neisApiKey;
        final uri = Uri.parse(
          '$_neisBaseUrl/mealServiceDietInfo?KEY=${Uri.encodeQueryComponent(apiKey)}'
          '&Type=json&ATPT_OFCDC_SC_CODE=${Uri.encodeQueryComponent(officeCode)}'
          '&SD_SCHUL_CODE=${Uri.encodeQueryComponent(schoolCode)}'
          '&MLSV_YMD=${Uri.encodeQueryComponent(ymd)}&MMEAL_SC_CODE=2',
        );
        final resp =
            await bodockHttpGet(uri, timeout: const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
          final info = decoded['mealServiceDietInfo'] as List<dynamic>?;
          if (info != null && info.length > 1) {
            final rows =
                (info[1] as Map<String, dynamic>)['row'] as List<dynamic>?;
            if (rows != null && rows.isNotEmpty) {
              final row = rows.first as Map<String, dynamic>;
              final dishes = (row['DDISH_NM']?.toString() ?? '')
                  .split(RegExp(r'<br\s*/?>', caseSensitive: false))
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .toList();
              final result = <String, dynamic>{
                'ymd': ymd,
                'offsetDays': offsetDays,
                'schoolName': _schoolName,
                'dishes': dishes,
                'calories': row['CAL_INFO']?.toString().trim() ?? '',
                'origin': 'neis',
                'updatedAt': DateTime.now().millisecondsSinceEpoch,
              };
              await syscalls.kvSet('sys-neis', cacheKey, result);
              await _storeMealCache(result, ymd, todayYmd, tomorrowYmd);
              return result;
            }
          }
        }
      } catch (_) {}
    }

    final cached = await syscalls.kvGet('sys-neis', cacheKey);
    if (cached is Map<String, dynamic>) {
      await _storeMealCache(cached, ymd, todayYmd, tomorrowYmd);
      return cached;
    }

    final fallback = <String, dynamic>{
      'ymd': ymd,
      'offsetDays': offsetDays,
      'schoolName': _schoolName,
      'dishes': const [
        '현미밥',
        '쇠고기미역국 (5.6.16)',
        '돈육김치볶음 (5.6.9.10)',
        '계란말이 (1)',
        '배추김치 (9)',
        '제철과일',
      ],
      'calories': '785.4 Kcal',
      'origin': 'fallback',
    };
    return fallback;
  }

  Future<void> _storeMealCache(
    Map<String, dynamic> result,
    String ymd,
    String todayYmd,
    String tomorrowYmd,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    var changed = false;
    if (ymd == todayYmd) {
      _cachedTodayMeal = result;
      await prefs.setString(_cacheTodayMealPrefKey, jsonEncode(result));
      changed = true;
    } else if (ymd == tomorrowYmd) {
      _cachedTomorrowMeal = result;
      await prefs.setString(_cacheTomorrowMealPrefKey, jsonEncode(result));
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<Map<String, dynamic>> _handleGetTimetable(
    Map<String, dynamic> params,
  ) async {
    final grade = (params['grade'] as num?)?.toInt() ?? _grade;
    final classNo = (params['classNo'] as num?)?.toInt() ?? _classNo;
    final offset = (params['offset'] as num?)?.toInt() ?? 0;
    final rawWeekday =
        (params['weekday'] as num?)?.toInt() ?? DateTime.now().weekday;
    final weekday = rawWeekday.clamp(1, 5);

    var code = (params['comciganCode'] as num?)?.toInt() ?? _comciganCode;
    if (code == 0 && _schoolName.isNotEmpty) {
      code = await _searchComciganSchoolCode(_schoolName);
      if (code > 0) {
        _comciganCode = code;
        await _persistProfile();
      }
    }

    final cacheKey = 'neis_tt_${code}_${grade}_${classNo}_d$weekday';

    if (code > 0) {
      try {
        final uri = Uri.parse(
          '$_comciganBaseUrl/api/comcigan/lookup?code=$code&offset=$offset',
        );
        final resp =
            await bodockHttpGet(uri, timeout: const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final decoded = jsonDecode(resp.body);
          final periods = _parseComciganTimetable(
            decoded,
            grade: grade,
            classNo: classNo,
            weekday: weekday,
          );
          if (periods.isNotEmpty) {
            final result = <String, dynamic>{
              'grade': grade,
              'classNo': classNo,
              'weekday': weekday,
              'comciganCode': code,
              'schoolName': _schoolName,
              'periods': periods,
              'origin': 'comcigan',
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
            };
            await syscalls.kvSet('sys-neis', cacheKey, result);
            _cachedTodayTimetable = result;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(
              _cacheTodayTimetablePrefKey,
              jsonEncode(result),
            );
            notifyListeners();
            return result;
          }
        }
      } catch (_) {}
    }

    final cached = await syscalls.kvGet('sys-neis', cacheKey);
    if (cached is Map<String, dynamic>) {
      _cachedTodayTimetable = cached;
      notifyListeners();
      return cached;
    }

    return {
      'grade': grade,
      'classNo': classNo,
      'weekday': weekday,
      'comciganCode': code,
      'periods': const [
        {'period': 1, 'subject': '국어', 'teacher': '김교사'},
        {'period': 2, 'subject': '수학', 'teacher': '이교사'},
        {'period': 3, 'subject': '영어', 'teacher': '박교사'},
        {'period': 4, 'subject': '정보', 'teacher': '최교사'},
        {'period': 5, 'subject': '과학', 'teacher': '정교사'},
        {'period': 6, 'subject': '체육', 'teacher': '한교사'},
      ],
      'origin': 'fallback',
    };
  }

  /// Parses Comcigan worker `__parsed__` structures or raw Comcigan numeric arrays
  /// into normalized `[{period, subject, teacher}]` entries for [grade], [classNo], [weekday] (1=Mon..5=Fri).
  List<Map<String, dynamic>> _parseComciganTimetable(
    dynamic decoded, {
    required int grade,
    required int classNo,
    required int weekday,
  }) {
    if (decoded is! Map<String, dynamic>) return const [];

    // 1. Worker `__parsed__` format (supports map or list nesting)
    final parsed = decoded['__parsed__'];
    if (parsed != null) {
      final fromParsed = _extractFromParsedComcigan(
        parsed,
        grade: grade,
        classNo: classNo,
        weekday: weekday,
      );
      if (fromParsed.isNotEmpty) return fromParsed;
    }

    // 2. Raw Comcigan arrays (`자료492` subjects, `자료446` teachers, `자료147` / `자료481` grid)
    final subjects = (decoded['자료492'] as List<dynamic>? ?? const [])
        .map((e) => e?.toString() ?? '')
        .toList();
    final teachers = (decoded['자료446'] as List<dynamic>? ?? const [])
        .map((e) => e?.toString() ?? '')
        .toList();
    final grid = decoded['자료147'] ?? decoded['자료481'];
    final sep = _parseIntValue(decoded['분리']);
    final divisor = sep >= 100 ? sep : 100;

    if (grid is List &&
        grade < grid.length &&
        grid[grade] is List) {
      final gradeList = grid[grade] as List<dynamic>;
      if (classNo < gradeList.length && gradeList[classNo] is List) {
        final classList = gradeList[classNo] as List<dynamic>;
        if (weekday < classList.length && classList[weekday] is List) {
          final dayList = classList[weekday] as List<dynamic>;
          final periods = <Map<String, dynamic>>[];
          for (var p = 1; p < dayList.length; p++) {
            final code = _parseIntValue(dayList[p]);
            if (code <= 0) continue;
            final teacherIdx = code ~/ divisor;
            final subjectIdx = code % divisor;
            final subject = (subjectIdx > 0 && subjectIdx < subjects.length)
                ? subjects[subjectIdx].trim()
                : '';
            final teacher = (teacherIdx > 0 && teacherIdx < teachers.length)
                ? teachers[teacherIdx].trim()
                : '';
            if (subject.isNotEmpty) {
              periods.add({
                'period': p,
                'subject': subject,
                'teacher': teacher,
              });
            }
          }
          return periods;
        }
      }
    }

    return const [];
  }

  List<Map<String, dynamic>> _extractFromParsedComcigan(
    dynamic parsed, {
    required int grade,
    required int classNo,
    required int weekday,
  }) {
    final dayNames = const ['', '월', '화', '수', '목', '금'];
    final dayName = weekday >= 1 && weekday <= 5 ? dayNames[weekday] : '월';

    dynamic node = parsed;
    if (node is Map && node['timetable'] != null) {
      node = node['timetable'];
    }

    dynamic gradeNode;
    if (node is Map) {
      gradeNode = node['$grade'] ?? node[grade];
    } else if (node is List) {
      gradeNode = grade < node.length
          ? node[grade]
          : (grade - 1 >= 0 && grade - 1 < node.length ? node[grade - 1] : null);
    }
    if (gradeNode == null) return const [];

    dynamic classNode;
    if (gradeNode is Map) {
      classNode = gradeNode['$classNo'] ?? gradeNode[classNo];
    } else if (gradeNode is List) {
      classNode = classNo < gradeNode.length
          ? gradeNode[classNo]
          : (classNo - 1 >= 0 && classNo - 1 < gradeNode.length
              ? gradeNode[classNo - 1]
              : null);
    }
    if (classNode == null) return const [];

    dynamic dayNode;
    if (classNode is Map) {
      dayNode = classNode['$weekday'] ??
          classNode[weekday] ??
          classNode['${weekday - 1}'] ??
          classNode[dayName];
    } else if (classNode is List) {
      // Handle 1-indexed (len >= 6) or 0-indexed (len == 5) weekday arrays.
      if (classNode.length == 5) {
        dayNode = classNode[weekday - 1];
      } else if (weekday < classNode.length) {
        dayNode = classNode[weekday];
      } else if (weekday - 1 < classNode.length) {
        dayNode = classNode[weekday - 1];
      }
    }
    if (dayNode is! List) return const [];

    final periods = <Map<String, dynamic>>[];
    for (var i = 0; i < dayNode.length; i++) {
      final entry = dayNode[i];
      if (entry == null) continue;
      if (entry is Map) {
        final subject = (entry['subject'] ?? entry['교과'] ?? entry['name'] ?? '')
            .toString()
            .trim();
        if (subject.isEmpty) continue;
        final teacher =
            (entry['teacher'] ?? entry['교사'] ?? '').toString().trim();
        final period = _parseIntValue(entry['period'] ?? entry['교시']);
        periods.add({
          'period': period > 0 ? period : (i + 1),
          'subject': subject,
          'teacher': teacher,
        });
      } else if (entry is String && entry.trim().isNotEmpty) {
        periods.add({
          'period': i + 1,
          'subject': entry.trim(),
          'teacher': '',
        });
      }
    }
    return periods;
  }

  static dynamic _extractFirestoreValue(dynamic field) {
    if (field is! Map) return null;
    if (field.containsKey('stringValue')) return field['stringValue'];
    if (field.containsKey('integerValue')) {
      return int.tryParse(field['integerValue'].toString()) ??
          field['integerValue'];
    }
    if (field.containsKey('doubleValue')) {
      return double.tryParse(field['doubleValue'].toString()) ??
          field['doubleValue'];
    }
    if (field.containsKey('booleanValue')) return field['booleanValue'];
    if (field.containsKey('mapValue')) {
      final mapFields =
          (field['mapValue'] as Map?)?['fields'] as Map<String, dynamic>?;
      if (mapFields == null) return <String, dynamic>{};
      return mapFields.map(
        (k, v) => MapEntry(k, _extractFirestoreValue(v)),
      );
    }
    if (field.containsKey('arrayValue')) {
      final values =
          (field['arrayValue'] as Map?)?['values'] as List<dynamic>? ??
              const [];
      return values.map(_extractFirestoreValue).toList();
    }
    return null;
  }

  static int _parseIntValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 0;
    return 0;
  }

  static String _formatYmd(DateTime dt) =>
      '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}';

  /// Fetches the Layer 1A System Module registry (`https://bdo.web.app/sysmod/registry.json`).
  Future<BodockRegistry> fetchSysmodRegistry({bool force = false}) async {
    if (_sysmodRegistry != null && !force) return _sysmodRegistry!;
    final resp = await bodockHttpGet(
      Uri.parse(sysmodRegistryUrl),
      timeout: const Duration(seconds: 12),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Failed to load sysmod registry (${resp.statusCode})',
        uri: Uri.parse(sysmodRegistryUrl),
      );
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    _sysmodRegistry = BodockRegistry.fromJson(decoded);
    notifyListeners();
    return _sysmodRegistry!;
  }

  /// Fetches the public Bo-dock Store registry (`https://hijiwho.github.io/Bodock-store/registry.json`).
  Future<BodockRegistry> fetchRegistry({bool force = false}) async {
    if (_registry != null && !force) return _registry!;
    final resp = await bodockHttpGet(
      Uri.parse(registryUrl),
      timeout: const Duration(seconds: 12),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Failed to load registry (${resp.statusCode})',
        uri: Uri.parse(registryUrl),
      );
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    _registry = BodockRegistry.fromJson(decoded);
    notifyListeners();
    return _registry!;
  }

  /// Downloads and installs all missing required Layer 1A system modules
  /// from [sysmodRegistryUrl] (`https://bdo.web.app/sysmod/registry.json`).
  /// Reports per-module progress via [onProgress] and throws on network failure.
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {
    onProgress?.call('시스템 모듈 레지스트리 연결 중 (bdo.web.app)...', 0.05, 0,
        requiredSystemModuleIds.length);
    final sysReg = await fetchSysmodRegistry(force: true);

    final remoteById = <String, BodockModuleManifest>{
      for (final m in sysReg.modules) m.id: m,
    };

    // Order required system modules first, followed by any additional sysmod entries.
    final orderedTargets = <BodockModuleManifest>[];
    for (final reqId in requiredSystemModuleIds) {
      final mod = remoteById[reqId];
      if (mod != null) orderedTargets.add(mod);
    }
    for (final mod in sysReg.modules) {
      if (!requiredSystemModuleIds.contains(mod.id) &&
          mod.layer == BodockLayer.sysmod) {
        orderedTargets.add(mod);
      }
    }

    final toInstall = <BodockModuleManifest>[];
    for (final remote in orderedTargets) {
      final current = _installed[remote.id];
      if (current == null) {
        toInstall.add(remote);
      } else if (isNewerVersion(remote.version, current.version)) {
        _availableUpdates[remote.id] = remote;
      }
    }

    final total = toInstall.length;
    if (total == 0) {
      onProgress?.call(
        '필수 시스템 모듈 확인 완료 (${orderedTargets.length}개 탑재됨)',
        1.0,
        orderedTargets.length,
        orderedTargets.length,
      );
      notifyListeners();
      return;
    }

    for (var i = 0; i < total; i++) {
      final mod = toInstall[i];
      final progress = 0.1 + (0.85 * (i / total));
      onProgress?.call(
        '시스템 모듈 설치 중: ${mod.name} (${i + 1}/$total)',
        progress,
        i,
        total,
      );
      await installModule(mod);
      _availableUpdates.remove(mod.id);
    }

    onProgress?.call(
      'Layer 1A 시스템 모듈 설치 완료 ($total/$total)',
      1.0,
      total,
      total,
    );
    notifyListeners();
  }

  /// Checks BOTH [sysmodRegistryUrl] and [registryUrl] for newer versions of
  /// all currently installed modules (System + First-Party + Second-Party).
  Future<List<BodockModuleManifest>> checkAllUpdates() async {
    Object? sysErr;
    Object? storeErr;

    BodockRegistry? sysReg;
    BodockRegistry? storeReg;

    await Future.wait([
      () async {
        try {
          sysReg = await fetchSysmodRegistry(force: true);
        } catch (e) {
          sysErr = e;
        }
      }(),
      () async {
        try {
          storeReg = await fetchRegistry(force: true);
        } catch (e) {
          storeErr = e;
        }
      }(),
    ]);

    if (sysReg == null && storeReg == null) {
      throw sysErr ?? storeErr ?? StateError('레지스트리 서버에 연결할 수 없습니다.');
    }

    final combinedRemote = <String, BodockModuleManifest>{};
    for (final m in sysReg?.modules ?? const <BodockModuleManifest>[]) {
      combinedRemote[m.id] = m;
    }
    for (final m in storeReg?.modules ?? const <BodockModuleManifest>[]) {
      final prev = combinedRemote[m.id];
      if (prev == null || isNewerVersion(m.version, prev.version)) {
        combinedRemote[m.id] = m;
      }
    }

    _availableUpdates.clear();
    for (final entry in _installed.entries) {
      final remote = combinedRemote[entry.key];
      if (remote != null &&
          isNewerVersion(remote.version, entry.value.version)) {
        _availableUpdates[entry.key] = remote;
      }
    }

    notifyListeners();
    return availableUpdates;
  }

  /// Updates a single module to the given remote [mod] manifest and clears it
  /// from [availableUpdates].
  Future<void> updateModule(BodockModuleManifest mod) async {
    await installModule(mod);
    _availableUpdates.remove(mod.id);
    notifyListeners();
  }

  /// Updates all modules currently listed in [availableUpdates].
  /// Returns the number of modules successfully updated.
  Future<int> updateAllModules() async {
    final pending = List<BodockModuleManifest>.from(availableUpdates);
    var updatedCount = 0;
    for (final mod in pending) {
      try {
        await updateModule(mod);
        updatedCount++;
      } catch (_) {
        // Continue updating remaining modules if one fails.
      }
    }
    notifyListeners();
    return updatedCount;
  }

  Future<Directory> _modulesRootDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}bodock_modules');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Installs a module:
  /// - For 2nd-party URL-only modules (when `downloadUrl` is empty or `url` is set),
  ///   registers directly in `_installed` without requiring a `.bodock` zip download.
  /// - Otherwise downloads, verifies SHA-256, and unpacks the `.bodock` zip bundle.
  Future<BodockModuleManifest> installModule(
    BodockModuleManifest manifest,
  ) async {
    final downloadUrl = manifest.downloadUrl;
    final hasDownloadUrl = downloadUrl != null && downloadUrl.isNotEmpty;
    final hasWebUrl = manifest.url != null && manifest.url!.isNotEmpty;

    if (!hasDownloadUrl || hasWebUrl) {
      if (!hasWebUrl && !hasDownloadUrl) {
        throw StateError('Module ${manifest.id} has no downloadUrl or url');
      }
      _installed[manifest.id] = manifest;
      _availableUpdates.remove(manifest.id);
      await _persistInstalled();
      notifyListeners();
      return manifest;
    }

    final resp = await bodockHttpGet(
      Uri.parse(downloadUrl),
      timeout: const Duration(seconds: 20),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Failed to download ${manifest.id} (${resp.statusCode})',
        uri: Uri.parse(downloadUrl),
      );
    }

    final bytes = resp.bodyBytes;
    if (manifest.sha256 != null && manifest.sha256!.isNotEmpty) {
      final digest = sha256.convert(bytes).toString();
      if (digest != manifest.sha256) {
        throw StateError(
          'SHA-256 mismatch for ${manifest.id}: expected ${manifest.sha256}, got $digest',
        );
      }
    }

    final root = await _modulesRootDir();
    final modDir =
        Directory('${root.path}${Platform.pathSeparator}${manifest.id}');
    if (await modDir.exists()) {
      await modDir.delete(recursive: true);
    }
    await modDir.create(recursive: true);

    final archive = ZipDecoder().decodeBytes(bytes);
    for (final file in archive) {
      final outPath = '${modDir.path}${Platform.pathSeparator}${file.name}';
      if (file.isFile) {
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(file.content as List<int>);
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }

    final installed = manifest.copyWith(localPath: modDir.path);
    _installed[installed.id] = installed;
    _availableUpdates.remove(installed.id);
    await _persistInstalled();
    notifyListeners();
    return installed;
  }

  Future<BodockModuleManifest> installById(String id) async {
    final reg = await fetchRegistry();
    final fromStore = reg.modules.where((m) => m.id == id).firstOrNull;
    if (fromStore != null) {
      return installModule(fromStore);
    }
    final sysReg = await fetchSysmodRegistry();
    final fromSys = sysReg.modules.where((m) => m.id == id).firstOrNull;
    if (fromSys != null) {
      return installModule(fromSys);
    }
    throw StateError('Module not found in registries: $id');
  }

  Future<void> uninstallModule(String id) async {
    final existing = _installed[id];
    if (existing != null && existing.isService) {
      throw StateError('시스템 모듈($id)은 제거할 수 없습니다. 스토어에서 업데이트만 가능합니다.');
    }
    _installed.remove(id);
    _availableUpdates.remove(id);
    if (existing?.localPath != null) {
      final dir = Directory(existing!.localPath!);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
    await _persistInstalled();
    notifyListeners();
  }

  /// First-boot L0 bootstrap: installs required Layer 1A system modules first,
  /// then installs missing modules in the given preset (`class`, `teacher`, `student`).
  Future<void> bootstrapPreset(
    String presetId, {
    void Function(String status, double progress)? onProgress,
  }) async {
    await loadLocalState();
    try {
      await installRequiredSystemModules(
        onProgress: (status, p, _, _) => onProgress?.call(status, p * 0.45),
      );

      onProgress?.call('Bo-dock 스토어 레지스트리 연결 중...', 0.5);
      final reg = await fetchRegistry(force: true);
      final preset = reg.presets[presetId];
      final targetIds = preset?.modules ?? reg.modules.map((m) => m.id).toList();
      final total = targetIds.length;
      for (var i = 0; i < total; i++) {
        final id = targetIds[i];
        final remote = reg.modules.where((m) => m.id == id).firstOrNull;
        if (remote == null) continue;
        final current = _installed[id];
        final needsInstall =
            current == null || isNewerVersion(remote.version, current.version);
        if (needsInstall) {
          onProgress?.call(
            '모듈 설치 중: ${remote.name} (${i + 1}/$total)',
            0.5 + (0.45 * (i / (total == 0 ? 1 : total))),
          );
          await installModule(remote);
        }
      }
      onProgress?.call('Bo-dock 모듈 구성 완료!', 1.0);
    } catch (e) {
      // Offline-first: proceed with cached local modules if network is unavailable.
      onProgress?.call('오프라인 캐시 모드로 시작합니다.', 1.0);
    } finally {
      _bootstrapped = true;
      notifyListeners();
    }
  }

  Future<String?> readModuleFile(String moduleId, String relativePath) async {
    final mod = _installed[moduleId];
    if (mod?.localPath == null) return null;
    final f = File('${mod!.localPath}${Platform.pathSeparator}$relativePath');
    if (!await f.exists()) return null;
    return f.readAsString();
  }

  Future<void> _persistInstalled() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _installedPrefKey,
      BodockModuleManifest.encodeList(_installed.values.toList()),
    );
  }
}

class _ParsedSemver {
  const _ParsedSemver(this.core, this.preRelease, this.buildNumber);

  final List<int> core;
  final String? preRelease;
  final int? buildNumber;
}
