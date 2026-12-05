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
/// from https://bodock.web.app/registry.json and https://bdo.web.app/modules/
/// without reinstalling the launcher or tools binary.
class BodockModuleManager extends ChangeNotifier {
  BodockModuleManager({
    this.registryUrl = 'https://hijiwho.github.io/Bodock-store/registry.json',
    this.sysmodRegistryUrl = 'https://bdo.web.app/sysmod/registry.json',
    BodockSyscalls? syscalls,
  }) : syscalls = syscalls ?? BodockSyscalls();

  static const String _installedPrefKey = 'bodock_installed_modules_v1';
  static const String _customIconsPrefKey = 'bodock_custom_icons_v1';

  final String registryUrl;
  final String sysmodRegistryUrl;
  final BodockSyscalls syscalls;

  BodockRegistry? _registry;
  final Map<String, BodockModuleManifest> _installed = {};
  final Map<String, String> _customIconPaths = {};
  bool _bootstrapped = false;

  BodockRegistry? get registry => _registry;
  bool get bootstrapped => _bootstrapped;

  List<BodockModuleManifest> get installedModules =>
      _installed.values.toList()..sort((a, b) => a.id.compareTo(b.id));

  List<BodockModuleManifest> get installedFirstPartyApps => _installed.values
      .where((m) => m.layer == BodockLayer.firstmod)
      .toList()
    ..sort((a, b) => a.name.compareTo(b.name));

  List<BodockModuleManifest> get installedServices => _installed.values
      .where((m) => m.layer == BodockLayer.sysmod)
      .toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  BodockModuleManifest? getInstalled(String id) => _installed[id];

  String? getCustomIconPath(String targetId) => _customIconPaths[targetId];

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
    _registerBuiltInBridgeServices();
    notifyListeners();
  }

  void _registerBuiltInBridgeServices() {
    syscalls.registerService('sys-store', (method, params) async {
      if (method == 'listCatalog') {
        final reg = await fetchRegistry(force: params['force'] == true);
        return reg.modules.map((m) => m.toJson()).toList();
      }
      if (method == 'installModule') {
        final id = params['id'] as String?;
        if (id == null) throw ArgumentError('id is required');
        await installById(id);
        return {'ok': true, 'id': id};
      }
      throw UnsupportedError('sys-store.$method');
    });

    syscalls.registerService('sys-neis', (method, params) async {
      if (method == 'getMeal') {
        return {
          'dishes': [
            '현미밥',
            '쇠고기미역국 (5.6.16)',
            '돈육김치볶음 (5.6.9.10)',
            '계란말이 (1)',
            '배추김치 (9)',
            '제철과일',
          ],
          'calories': '785.4 Kcal',
        };
      }
      if (method == 'getTimetable') {
        return {
          'periods': [
            {'period': 1, 'subject': '국어'},
            {'period': 2, 'subject': '수학'},
            {'period': 3, 'subject': '영어'},
            {'period': 4, 'subject': '정보'},
            {'period': 5, 'subject': '과학'},
            {'period': 6, 'subject': '체육'},
          ],
        };
      }
      return {};
    });

    syscalls.registerService('sys-auth', (method, params) async {
      if (method == 'encodeOtp') {
        final cid = (params['cloudId'] ?? '07').toString().padLeft(2, '0');
        final totp = (params['totp'] ?? '4821').toString().padLeft(4, '0');
        final m = DateTime.now().minute % 5;
        final tokens = {
          'Y1': cid[0],
          'Y2': cid[1],
          'X1': totp[0],
          'X2': totp[1],
          'X3': totp[2],
          'X4': totp[3],
        };
        const map = [
          ['Y1', 'X1', 'X2', 'Y2', 'X3', 'X4'],
          ['X1', 'Y1', 'X2', 'X3', 'Y2', 'X4'],
          ['X1', 'X2', 'Y1', 'X3', 'X4', 'Y2'],
          ['Y1', 'X1', 'X2', 'X3', 'Y2', 'X4'],
          ['X1', 'Y1', 'X2', 'X3', 'X4', 'Y2'],
        ];
        final code = map[m].map((k) => tokens[k]).join();
        return {'code': code};
      }
      return {'authenticated': false};
    });

    syscalls.registerService('sys-rtdb', (method, params) async {
      if (method == 'sendMealCall') {
        final school = params['schoolCode'] ?? 'demo';
        final url =
            'https://jiwhosboardest-default-rtdb.firebaseio.com/meal_calls/$school/latest.json';
        return await syscalls.netFetch(
          url,
          method: 'PUT',
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'targetClass': params['targetClass'] ?? 'ALL',
            'message': params['message'] ?? '급식실로 이동해 주세요!',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
          }),
        );
      }
      return {'ok': true};
    });
  }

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

  Future<Directory> _modulesRootDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}bodock_modules');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Downloads, verifies SHA-256, and unpacks a `.bodock` zip bundle into local storage.
  Future<BodockModuleManifest> installModule(BodockModuleManifest manifest) async {
    final url = manifest.downloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError('Module ${manifest.id} has no downloadUrl');
    }
    final resp =
        await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Failed to download ${manifest.id} (${resp.statusCode})',
        uri: Uri.parse(url),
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
    await _persistInstalled();
    notifyListeners();
    return installed;
  }

  Future<BodockModuleManifest> installById(String id) async {
    final reg = await fetchRegistry();
    final target = reg.modules.firstWhere(
      (m) => m.id == id,
      orElse: () => throw StateError('Module not found in registry: $id'),
    );
    return installModule(target);
  }

  Future<void> uninstallModule(String id) async {
    final existing = _installed.remove(id);
    if (existing?.localPath != null) {
      final dir = Directory(existing!.localPath!);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
    await _persistInstalled();
    notifyListeners();
  }

  /// First-boot L0 bootstrap: installs missing modules in the given preset (`class`, `teacher`, `student`)
  /// and silently updates any installed modules with newer versions in the registry.
  Future<void> bootstrapPreset(
    String presetId, {
    void Function(String status, double progress)? onProgress,
  }) async {
    await loadLocalState();
    try {
      onProgress?.call('Bo-dock 레지스트리 연결 중 (bodock.web.app)...', 0.1);
      final reg = await fetchRegistry(force: true);
      final preset = reg.presets[presetId];
      final targetIds = preset?.modules ?? reg.modules.map((m) => m.id).toList();
      final total = targetIds.length;
      for (var i = 0; i < total; i++) {
        final id = targetIds[i];
        final remote = reg.modules.where((m) => m.id == id).firstOrNull;
        if (remote == null) continue;
        final current = _installed[id];
        final needsInstall = current == null || current.version != remote.version;
        if (needsInstall) {
          onProgress?.call(
            '모듈 설치 중: ${remote.name} (${i + 1}/$total)',
            0.15 + (0.8 * (i / (total == 0 ? 1 : total))),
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
