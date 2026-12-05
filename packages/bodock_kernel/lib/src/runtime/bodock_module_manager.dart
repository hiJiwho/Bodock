import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bodock_module.dart';
import '../syscalls/bodock_syscalls.dart';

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
    _registerBuiltInBridgeServices();
  }

  static const String _installedPrefKey = 'bodock_installed_modules_v1';
  static const String _customIconsPrefKey = 'bodock_custom_icons_v1';
  static const String _oobeProfilePrefKey = 'bodock_oobe_profile_v1';
  static const String _sysSchoolProfileKvKey = 'sys_school_profile_v1';
  static const String _rtdbBaseUrl =
      'https://jiwhosboardest-default-rtdb.firebaseio.com';
  static const String _neisBaseUrl = 'https://open.neis.go.kr/hub';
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

  // Persisted Boardest-style OOBE / school profile state
  String _userRole = 'class';
  String _schoolId = '';
  String _schoolName = '';
  int _grade = 1;
  int _classNo = 1;
  bool _oobeCompleted = false;

  BodockRegistry? get registry => _registry;
  BodockRegistry? get sysmodRegistry => _sysmodRegistry;
  bool get bootstrapped => _bootstrapped;

  String get userRole => _userRole;
  String get schoolId => _schoolId;
  String get schoolName => _schoolName;
  int get grade => _grade;
  int get classNo => _classNo;
  bool get oobeCompleted => _oobeCompleted;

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
    for (final m in _sysmodRegistry?.modules ?? const <BodockModuleManifest>[]) {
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
        'grade': _grade,
        'classNo': _classNo,
        'oobeCompleted': _oobeCompleted,
        'dedicatedRoom': false,
      };

  /// Saves the Boardest-style OOBE profile to SharedPreferences (`bodock_oobe_profile_v1`)
  /// and syncs it with the `sys-school` IPC service.
  Future<void> saveOobeProfile({
    required String role,
    required String schoolId,
    String schoolName = '',
    int grade = 1,
    int classNo = 1,
  }) async {
    _userRole = validRoles.contains(role) ? role : 'class';
    _schoolId = schoolId.trim();
    _schoolName = schoolName.trim();
    _grade = grade < 1 ? 1 : grade;
    _classNo = classNo < 1 ? 1 : classNo;
    _oobeCompleted = true;

    final payload = _buildProfilePayload();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_oobeProfilePrefKey, jsonEncode(payload));
    await syscalls.kvSet('sys-school', _sysSchoolProfileKvKey, payload);
    notifyListeners();
  }

  /// Resets the persisted OOBE profile so the OOBE wizard runs again on next boot.
  Future<void> resetOobe() async {
    _userRole = 'class';
    _schoolId = '';
    _schoolName = '';
    _grade = 1;
    _classNo = 1;
    _oobeCompleted = false;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_oobeProfilePrefKey);
    await syscalls.kvRemove('sys-school', _sysSchoolProfileKvKey);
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
        _grade = (decoded['grade'] as num?)?.toInt() ?? 1;
        _classNo = (decoded['classNo'] as num?)?.toInt() ?? 1;
        _oobeCompleted = decoded['oobeCompleted'] == true;
        await syscalls.kvSet(
          'sys-school',
          _sysSchoolProfileKvKey,
          _buildProfilePayload(),
        );
      } catch (_) {}
    }
    _registerBuiltInBridgeServices();
    notifyListeners();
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

    // 2. sys-neis
    syscalls.registerService('sys-neis', (method, params) async {
      switch (method) {
        case 'getMeal':
          final now = DateTime.now();
          final ymd = (params['ymd'] as String?) ??
              '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
          final officeCode = params['officeCode']?.toString();
          final schoolCode = params['schoolCode']?.toString();
          final cacheKey =
              'neis_meal_${officeCode ?? 'demo'}_${schoolCode ?? 'demo'}_$ymd';

          if (officeCode != null &&
              officeCode.isNotEmpty &&
              schoolCode != null &&
              schoolCode.isNotEmpty) {
            try {
              final apiKey = params['apiKey']?.toString();
              final keyParam = apiKey != null && apiKey.isNotEmpty
                  ? '&KEY=${Uri.encodeComponent(apiKey)}'
                  : '';
              final url =
                  '$_neisBaseUrl/mealServiceDietInfo?Type=json$keyParam&ATPT_OFCDC_SC_CODE=$officeCode&SD_SCHUL_CODE=$schoolCode&MLSV_YMD=$ymd';
              final resp = await syscalls.netFetch(url, method: 'GET');
              if (resp['status'] == 200) {
                final decoded =
                    jsonDecode(resp['body'] as String) as Map<String, dynamic>;
                final info = decoded['mealServiceDietInfo'] as List<dynamic>?;
                if (info != null && info.length > 1) {
                  final rows = (info[1] as Map<String, dynamic>)['row']
                      as List<dynamic>?;
                  if (rows != null && rows.isNotEmpty) {
                    final row = rows.first as Map<String, dynamic>;
                    final dishes = (row['DDISH_NM']?.toString() ?? '')
                        .split('<br/>')
                        .map((s) => s.trim())
                        .where((s) => s.isNotEmpty)
                        .toList();
                    final result = {
                      'ymd': ymd,
                      'dishes': dishes,
                      'calories': row['CAL_INFO']?.toString() ?? '',
                      'origin': 'neis',
                    };
                    await syscalls.kvSet('sys-neis', cacheKey, result);
                    return result;
                  }
                }
              }
            } catch (_) {}
          }

          final cached = await syscalls.kvGet('sys-neis', cacheKey);
          if (cached is Map<String, dynamic>) return cached;
          return {
            'ymd': ymd,
            'dishes': [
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
        case 'getTimetable':
          final grade = params['grade'] ?? _grade;
          final classNo = params['classNo'] ?? _classNo;
          final cacheKey = 'neis_tt_${grade}_$classNo';
          final cached = await syscalls.kvGet('sys-neis', cacheKey);
          if (cached is Map<String, dynamic>) return cached;
          return {
            'grade': grade,
            'classNo': classNo,
            'periods': [
              {'period': 1, 'subject': '국어', 'teacher': '김교사'},
              {'period': 2, 'subject': '수학', 'teacher': '이교사'},
              {'period': 3, 'subject': '영어', 'teacher': '박교사'},
              {'period': 4, 'subject': '정보', 'teacher': '최교사'},
              {'period': 5, 'subject': '과학', 'teacher': '정교사'},
              {'period': 6, 'subject': '체육', 'teacher': '한교사'},
            ],
            'origin': 'fallback',
          };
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
            'authenticated': session != null,
            'session': session,
          };
        case 'setSession':
          await syscalls.kvSet('sys-auth', 'session_v1', params);
          return {'ok': true, 'authenticated': true};
        case 'logout':
          await syscalls.kvRemove('sys-auth', 'session_v1');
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
          final targetTime =
              DateTime.now().add(Duration(minutes: offset));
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
            'pairUrl': 'https://boardest-teacher-oauth.web.app/pair?sid=$sid',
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
          return {'authenticated': false, 'service': 'sys-auth'};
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
      final accessToken =
          session is Map ? session['accessToken']?.toString() : null;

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
                  final decoded =
                      jsonDecode(resp['body'] as String) as Map<String, dynamic>;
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
              final q = Uri.encodeComponent("trashed=false");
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

    // 6. sys-school (synced with persisted OOBE profile)
    syscalls.registerService('sys-school', (method, params) async {
      switch (method) {
        case 'getProfile':
          final saved =
              await syscalls.kvGet('sys-school', _sysSchoolProfileKvKey);
          if (saved is Map<String, dynamic>) {
            return {
              'role': saved['role'] ?? _userRole,
              'schoolId': saved['schoolId'] ?? _schoolId,
              'schoolName': (saved['schoolName']?.toString().isNotEmpty ?? false)
                  ? saved['schoolName']
                  : (_schoolName.isNotEmpty ? _schoolName : 'Bo-dock 스마트 스쿨'),
              'grade': saved['grade'] ?? _grade,
              'classNo': saved['classNo'] ?? _classNo,
              'oobeCompleted': saved['oobeCompleted'] ?? _oobeCompleted,
              'dedicatedRoom': saved['dedicatedRoom'] ?? false,
            };
          }
          return {
            'role': _userRole,
            'schoolId': _schoolId,
            'schoolName':
                _schoolName.isNotEmpty ? _schoolName : 'Bo-dock 스마트 스쿨',
            'grade': _grade,
            'classNo': _classNo,
            'oobeCompleted': _oobeCompleted,
            'dedicatedRoom': false,
          };
        case 'setProfile':
          final roleRaw = params['role']?.toString();
          if (roleRaw != null && validRoles.contains(roleRaw)) {
            _userRole = roleRaw;
          }
          if (params['schoolId'] != null) {
            _schoolId = params['schoolId'].toString().trim();
          }
          if (params['schoolName'] != null) {
            _schoolName = params['schoolName'].toString().trim();
          }
          if (params['grade'] is num) {
            _grade = (params['grade'] as num).toInt();
          }
          if (params['classNo'] is num) {
            _classNo = (params['classNo'] as num).toInt();
          }
          if (params['oobeCompleted'] is bool) {
            _oobeCompleted = params['oobeCompleted'] as bool;
          }
          final merged = {
            ..._buildProfilePayload(),
            ...params,
            'role': _userRole,
            'schoolId': _schoolId,
            'schoolName': _schoolName,
            'grade': _grade,
            'classNo': _classNo,
            'oobeCompleted': _oobeCompleted,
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

  /// Fetches the Layer 1A System Module registry (`https://bdo.web.app/sysmod/registry.json`).
  Future<BodockRegistry> fetchSysmodRegistry({bool force = false}) async {
    if (_sysmodRegistry != null && !force) return _sysmodRegistry!;
    final resp = await http
        .get(Uri.parse(sysmodRegistryUrl))
        .timeout(const Duration(seconds: 12));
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
    final resp = await http
        .get(Uri.parse(registryUrl))
        .timeout(const Duration(seconds: 12));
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
      if (remote != null && isNewerVersion(remote.version, entry.value.version)) {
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
  Future<BodockModuleManifest> installModule(BodockModuleManifest manifest) async {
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

    final resp = await http
        .get(Uri.parse(downloadUrl))
        .timeout(const Duration(seconds: 20));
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
    final modDir = Directory('${root.path}${Platform.pathSeparator}${manifest.id}');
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
