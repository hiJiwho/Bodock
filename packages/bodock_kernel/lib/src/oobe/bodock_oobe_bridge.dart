import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_root_bridge.dart';
import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import 'bodock_brand_identity.dart';

/// System-tier-only bridge contract exposed by the Layer 0 kernel to the
/// `oobe` system module (`https://oobe.sys.mod.bodock.753210.xyz`).
abstract interface class BodockOobeBridge {
  Future<Map<String, dynamic>> getBrandIdentity({
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  });

  List<Map<String, dynamic>> getRoles({
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  });

  Future<List<Map<String, dynamic>>> lookupSchools(
    String name, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  });

  Future<Map<String, dynamic>> installModules(
    List<String> ids, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  });

  Future<Map<String, dynamic>> finalizeProfile(
    String json, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  });

  Future<List<Map<String, dynamic>>> getCatalog(
    String role, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  });
}

/// Default kernel implementation of [BodockOobeBridge].
/// Strictly restricted to [BodockTier.system] callers.
class BodockKernelOobeBridge implements BodockOobeBridge {
  static int _asIntOr(dynamic value, int fallback) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  BodockKernelOobeBridge({
    required this.manager,
    this.brandIdentity = BodockBrandIdentity.defaultIdentity,
  });

  final BodockModuleManager manager;
  final BodockBrandIdentity brandIdentity;

  void _requireSystem(
    BodockTier callerTier,
    String callerModuleId,
    String operation,
  ) {
    if (callerTier == BodockTier.system) return;
    throw BodockPermissionException(
      callerTier: callerTier,
      callerModuleId: callerModuleId,
      capability: 'oobe.$operation',
      message:
          'OOBE bridge "$operation" is restricted to system tier (caller: ${callerTier.name}/$callerModuleId).',
    );
  }

  @override
  Future<Map<String, dynamic>> getBrandIdentity({
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  }) async {
    _requireSystem(callerTier, callerModuleId, 'getBrandIdentity');
    return brandIdentity.toJson();
  }

  @override
  List<Map<String, dynamic>> getRoles({
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  }) {
    _requireSystem(callerTier, callerModuleId, 'getRoles');
    return const [
      {'id': 'class', 'label': '교실 (전자칠판)', 'description': '학급·특별교실 공용 보드'},
      {'id': 'teacher', 'label': '교사', 'description': '수업·학급 관리 교사용 도구'},
      {'id': 'student', 'label': '학생', 'description': '학생 개인 학습 환경'},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> lookupSchools(
    String name, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  }) async {
    _requireSystem(callerTier, callerModuleId, 'lookupSchools');
    final results = await manager.lookupSchoolsByName(name);
    return results
        .map(
          (r) => {
            'schoolId': r.schoolId,
            'schoolName': r.schoolName,
            'atptCode': r.atptCode,
            'sdSchulCode': r.sdSchulCode,
            'comciganCode': r.comciganCode,
            'officeName': r.officeName,
          },
        )
        .toList();
  }

  @override
  Future<Map<String, dynamic>> installModules(
    List<String> ids, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  }) async {
    _requireSystem(callerTier, callerModuleId, 'installModules');
    final installed = <String>[];
    final failed = <Map<String, String>>[];
    for (final rawId in ids) {
      final id = rawId.trim();
      if (id.isEmpty) continue;
      final mod = manager.findModuleById(id);
      if (mod == null) {
        failed.add({'id': id, 'error': '모듈을 찾을 수 없습니다.'});
        continue;
      }
      try {
        await manager.installModule(mod);
        installed.add(mod.id);
      } catch (e) {
        failed.add({'id': id, 'error': e.toString()});
      }
    }
    return {
      'ok': failed.isEmpty,
      'installed': installed,
      'failed': failed,
    };
  }

  @override
  Future<Map<String, dynamic>> finalizeProfile(
    String json, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  }) async {
    _requireSystem(callerTier, callerModuleId, 'finalizeProfile');
    dynamic decoded;
    try {
      decoded = jsonDecode(json);
    } catch (e) {
      debugPrint('[BodockOobeBridge] finalizeProfile invalid JSON: $e');
      return {'ok': false, 'error': 'Invalid profile JSON'};
    }
    if (decoded is! Map) {
      return {'ok': false, 'error': 'Invalid profile JSON'};
    }
    final role = decoded['role']?.toString().trim().isNotEmpty == true
        ? decoded['role'].toString().trim()
        : 'class';
    final schoolId = decoded['schoolId']?.toString().trim() ?? '';
    final schoolName = decoded['schoolName']?.toString().trim() ?? '';
    // BDK-R48-X10: OOBE profile JSON may come from an external file — parse
    // numbers defensively instead of throwing TypeError on string values.
    final grade = _asIntOr(decoded['grade'], 1);
    final classNo = _asIntOr(decoded['classNo'], 1);
    final atptCode = decoded['atptCode']?.toString().trim() ?? '';
    final sdSchulCode = decoded['sdSchulCode']?.toString().trim() ?? '';
    final comciganCode = _asIntOr(decoded['comciganCode'], 0);
    final dedicatedRoom = decoded['dedicatedRoom'] == true;
    final roomId = decoded['roomId']?.toString().trim() ?? '';
    final cafeteriaNum = decoded['cafeteriaNum']?.toString().trim() ?? '1';

    await manager.saveOobeProfile(
      role: role,
      schoolId: schoolId,
      schoolName: schoolName,
      grade: grade,
      classNo: classNo,
      atptCode: atptCode,
      sdSchulCode: sdSchulCode,
      comciganCode: comciganCode,
      dedicatedRoom: dedicatedRoom,
      roomId: roomId,
      cafeteriaNum: cafeteriaNum,
    );
    return {'ok': true};
  }

  @override
  Future<List<Map<String, dynamic>>> getCatalog(
    String role, {
    BodockTier callerTier = BodockTier.system,
    String callerModuleId = 'oobe',
  }) async {
    _requireSystem(callerTier, callerModuleId, 'getCatalog');
    await manager.fetchRegistry(force: false);
    final mods = manager.allCatalogModules.where((m) {
      final canonical = BodockModuleIds.canonicalize(m.id);
      return m.layer == BodockLayer.firstmod &&
          !BodockModuleManager.hiddenStudentModuleIds.contains(m.id) &&
          !BodockModuleManager.hiddenLegacyModuleIds.contains(m.id) &&
          !BodockModuleManager.hiddenStudentModuleIds.contains(canonical) &&
          !BodockModuleManager.hiddenLegacyModuleIds.contains(canonical) &&
          m.supportsRole(role);
    });
    return mods
        .map(
          (m) => {
            'id': m.id,
            'name': m.name,
            'description': m.description,
            'version': m.version,
            'url': m.url,
            'webUrl': m.webUrl,
          },
        )
        .toList();
  }

  /// Registers all `oobe.*` IPC channels on [rootBridge] (system tier only).
  void registerOn(BodockRootBridge rootBridge) {
    rootBridge.registerIpc(
      'oobe.getBrandIdentity',
      (_) async => jsonEncode(await getBrandIdentity()),
    );
    rootBridge.registerIpc(
      'oobe.getRoles',
      (_) => jsonEncode(getRoles()),
    );
    rootBridge.registerIpc(
      'oobe.lookupSchools',
      (payload) async {
        final decoded = jsonDecode(payload);
        final name = decoded is Map ? (decoded['name']?.toString() ?? '') : '';
        return jsonEncode(await lookupSchools(name));
      },
    );
    rootBridge.registerIpc(
      'oobe.installModules',
      (payload) async {
        final decoded = jsonDecode(payload);
        final rawIds = decoded is Map && decoded['ids'] is List
            ? (decoded['ids'] as List).map((e) => e.toString()).toList()
            : <String>[];
        return jsonEncode(await installModules(rawIds));
      },
    );
    rootBridge.registerIpc(
      'oobe.finalizeProfile',
      (payload) async => jsonEncode(await finalizeProfile(payload)),
    );
    rootBridge.registerIpc(
      'oobe.getCatalog',
      (payload) async {
        final decoded = jsonDecode(payload);
        final role =
            decoded is Map ? (decoded['role']?.toString() ?? 'class') : 'class';
        return jsonEncode(await getCatalog(role));
      },
    );
  }
}
