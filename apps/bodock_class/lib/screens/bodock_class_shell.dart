import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/launcher_item.dart';
import '../services/bodock_customization_service.dart';
import '../services/platform_launcher_service.dart';
import '../services/windows_desktop_shell_service.dart';
import 'home_screen.dart';

/// Top-level Bo-dock Launcher shell:
/// - Bootstraps Layer 1A System Modules + Layer 1B First-Party Modules
/// - Hosts the AOSP Launcher3 HomeScreen with ZERO floating top-right buttons
/// - Exposes Bo-dock Store, Bo-dock Modules (in native All Apps Drawer),
///   and Bo-dock Settings (via native Home Screen long-press menu).
class BodockClassShell extends StatefulWidget {
  const BodockClassShell({super.key});

  @override
  State<BodockClassShell> createState() => _BodockClassShellState();
}

class _BodockClassShellState extends State<BodockClassShell> {
  static const String _prefWinAutoStartConfigured =
      'bodock_win_boot_autostart_configured_v1';
  static const String _prefWinAutoStartEnabled =
      'bodock_win_boot_autostart_enabled_v1';
  static const String _prefOobeRole = 'bodock_oobe_role_v1';
  static const String _prefOobeSchoolId = 'bodock_oobe_school_id_v1';

  late final BodockModuleManager _manager;
  final BodockCustomizationService _customization =
      BodockCustomizationService();
  final PlatformLauncherService _launcherService = PlatformLauncherService();
  bool _ready = false;
  bool _bootAutoStart = false;
  String _oobeRole = 'classroom';
  String _oobeSchoolId = '';

  @override
  void initState() {
    super.initState();
    _manager = BodockModuleManager(
      syscalls: BodockSyscalls(onOpenModule: _openModuleById),
    );
    _customization.load();
    _initPlatformPreferences();
    _checkKernelUpdate(silent: true);
  }

  Future<void> _initPlatformPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedRole = prefs.getString(_prefOobeRole);
      final savedSchoolId = prefs.getString(_prefOobeSchoolId);

      var autoStart = false;
      if (!kIsWeb && Platform.isWindows) {
        final configured = prefs.getBool(_prefWinAutoStartConfigured) ?? false;
        if (!configured) {
          await WindowsDesktopShellService.setBootAutoStart(true);
          await prefs.setBool(_prefWinAutoStartConfigured, true);
          await prefs.setBool(_prefWinAutoStartEnabled, true);
          autoStart = true;
        } else {
          autoStart = prefs.getBool(_prefWinAutoStartEnabled) ?? true;
        }
      }

      if (!mounted) return;
      setState(() {
        _bootAutoStart = autoStart;
        if (savedRole != null && savedRole.isNotEmpty) {
          _oobeRole = savedRole;
        }
        if (savedSchoolId != null) {
          _oobeSchoolId = savedSchoolId;
        }
      });
    } catch (_) {
      // Ignore preference load failures in headless tests.
    }
  }

  Future<void> _checkKernelUpdate({bool silent = false}) async {
    final info = await BodockKernelUpdateService.checkForUpdate(
      edition: 'launcher',
    );
    if (!mounted) return;
    if (info == null) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '최신 Bo-dock 커널(v${BodockKernelUpdateService.currentVersion})을 사용 중입니다.',
            ),
          ),
        );
      }
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Bo-dock 커널 업데이트 (v${info.latestVersion})'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(info.releaseNotes),
            const SizedBox(height: 12),
            SelectableText(
              '다운로드: ${info.downloadUrl}',
              style: const TextStyle(fontSize: 12, color: Colors.tealAccent),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('나중에'),
          ),
        ],
      ),
    );
  }

  Future<void> _openModuleById(
    String moduleId,
    Map<String, dynamic> params,
  ) async {
    if (!mounted) return;
    if (moduleId == 'sys-store') {
      _openStore();
      return;
    }
    final mod = _manager.getInstalled(moduleId);
    if (mod == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('모듈이 설치되어 있지 않아 스토어를 엽니다'),
        ),
      );
      _openStore();
      return;
    }
    _openModule(mod, params: params);
  }

  void _openModule(
    BodockModuleManifest module, {
    Map<String, dynamic> params = const {},
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BodockRfwView(
          manager: _manager,
          module: module,
          isWidgetMode: false,
          initialParams: params,
        ),
      ),
    );
  }

  void _openStore() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Bo-dock 스토어')),
          body: BodockStoreView(
            manager: _manager,
            onOpenModule: _openModule,
          ),
        ),
      ),
    );
  }

  Future<Map<String, dynamic>> _loadSchoolProfileMap() async {
    try {
      if (_manager.syscalls.hasService('sys-school')) {
        final existing =
            await _manager.syscalls.ipcCall('sys-school', 'getProfile', {});
        if (existing is Map) {
          return Map<String, dynamic>.from(existing);
        }
      }
    } catch (_) {
      // Fall back to empty map.
    }
    return <String, dynamic>{};
  }

  String _roleLabel(String role) {
    return switch (role) {
      'teacher' => '교사',
      'student' => '학생',
      _ => '교실',
    };
  }

  Future<void> _openBoardestOobeDialog() async {
    final map = await _loadSchoolProfileMap();
    final prefs = await SharedPreferences.getInstance();
    var selectedRole =
        prefs.getString(_prefOobeRole) ?? (map['role']?.toString() ?? _oobeRole);
    if (selectedRole != 'teacher' &&
        selectedRole != 'student' &&
        selectedRole != 'classroom') {
      selectedRole = 'classroom';
    }
    final schoolIdCtrl = TextEditingController(
      text: prefs.getString(_prefOobeSchoolId) ??
          (map['schoolId'] ?? map['schoolCode'] ?? _oobeSchoolId).toString(),
    );
    final schoolNameCtrl = TextEditingController(
      text: (map['schoolName'] ?? '').toString(),
    );
    final gradeCtrl = TextEditingController(
      text: (map['grade'] ?? '1').toString(),
    );
    final classCtrl = TextEditingController(
      text: (map['classNo'] ?? '1').toString(),
    );
    if (!mounted) return;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('역할 · 학교 설정 (Boardest OOBE)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '사용 역할을 선택하고 학교 ID를 입력해 주세요.',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in const [
                      ('teacher', '교사', Icons.school_rounded),
                      ('student', '학생', Icons.backpack_rounded),
                      ('classroom', '교실', Icons.tv_rounded),
                    ])
                      ChoiceChip(
                        avatar: Icon(entry.$3, size: 16),
                        label: Text(entry.$2),
                        selected: selectedRole == entry.$1,
                        onSelected: (_) {
                          setDialogState(() => selectedRole = entry.$1);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: schoolIdCtrl,
                  decoration: const InputDecoration(
                    labelText: '학교 ID / NEIS 학교코드',
                    hintText: '예: B10-7010057 또는 학교 ID',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: schoolNameCtrl,
                  decoration: const InputDecoration(
                    labelText: '학교명 (선택)',
                    hintText: '예: 서울고등학교',
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: gradeCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '학년'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: classCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '반'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('적용'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) {
      final schoolId = schoolIdCtrl.text.trim();
      final schoolName = schoolNameCtrl.text.trim();
      final grade = int.tryParse(gradeCtrl.text.trim()) ?? 1;
      final classNo = int.tryParse(classCtrl.text.trim()) ?? 1;

      await prefs.setString(_prefOobeRole, selectedRole);
      await prefs.setString(_prefOobeSchoolId, schoolId);
      await _manager.syscalls.kvSet('sys-school', 'oobe', {
        'role': selectedRole,
        'schoolId': schoolId,
        'schoolName': schoolName,
        'grade': grade,
        'classNo': classNo,
      });
      if (_manager.syscalls.hasService('sys-school')) {
        try {
          await _manager.syscalls.ipcCall('sys-school', 'setProfile', {
            'role': selectedRole,
            'schoolId': schoolId,
            'schoolName': schoolName,
            'schoolCode': schoolId,
            'grade': grade,
            'classNo': classNo,
          });
        } catch (_) {
          // Ignore if sys-school rejects optional fields.
        }
      }
      if (mounted) {
        setState(() {
          _oobeRole = selectedRole;
          _oobeSchoolId = schoolId;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'OOBE 설정 저장 완료 (${_roleLabel(selectedRole)}${schoolId.isNotEmpty ? ' · $schoolId' : ''})',
            ),
          ),
        );
      }
    }
  }

  Future<void> _openSchoolProfileDialog() async {
    final map = await _loadSchoolProfileMap();
    final schoolCtrl =
        TextEditingController(text: (map['schoolName'] ?? '').toString());
    final codeCtrl =
        TextEditingController(text: (map['schoolCode'] ?? '').toString());
    final gradeCtrl =
        TextEditingController(text: (map['grade'] ?? '1').toString());
    final classCtrl =
        TextEditingController(text: (map['classNo'] ?? '1').toString());
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('학교 · 학급 설정 (Boardest 연동)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: schoolCtrl,
              decoration: const InputDecoration(labelText: '학교명 (예: 서울고등학교)'),
            ),
            TextField(
              controller: codeCtrl,
              decoration: const InputDecoration(labelText: 'NEIS 학교코드 (선택)'),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: gradeCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '학년'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: classCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '반'),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('저장'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await _manager.syscalls.ipcCall('sys-school', 'setProfile', {
        'schoolName': schoolCtrl.text.trim(),
        'schoolCode': codeCtrl.text.trim(),
        'grade': int.tryParse(gradeCtrl.text.trim()) ?? 1,
        'classNo': int.tryParse(classCtrl.text.trim()) ?? 1,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('학교 · 학급 설정이 저장되었습니다.')),
        );
      }
    }
  }

  Future<void> _openCustomPhotoWidgetDialog() async {
    final ctrl = TextEditingController();
    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('홈 화면 사진 위젯 추가'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: '이미지 파일 경로 (PNG/JPG)',
            hintText: '예: C:\\Users\\...\\photo.jpg',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('추가'),
          ),
        ],
      ),
    );
    if (added == true && ctrl.text.trim().isNotEmpty) {
      await _customization.addPhotoWidget(ctrl.text.trim());
    }
  }

  Future<void> _openBodockSettings() async {
    final isWindows = !kIsWeb && Platform.isWindows;
    final isAndroid = !kIsWeb && Platform.isAndroid;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Bo-dock 설정'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.badge_outlined,
                    color: Color(0xFF00F5D4),
                  ),
                  title: const Text('역할 · 학교 다시 설정 (OOBE)'),
                  subtitle: Text(
                    '현재: ${_roleLabel(_oobeRole)}${_oobeSchoolId.isNotEmpty ? ' · $_oobeSchoolId' : ' · 학교 ID 미설정'}',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openBoardestOobeDialog();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.school, color: Color(0xFF6366F1)),
                  title: const Text('학교 · 학급 설정 (NEIS · 시간표 · 급식)'),
                  subtitle: const Text('Boardest와 동일하게 학교명·학년·반을 영구 저장'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openSchoolProfileDialog();
                  },
                ),
                ListTile(
                  leading:
                      const Icon(Icons.storefront, color: Color(0xFF00F5D4)),
                  title: const Text('Bo-dock 스토어 열기'),
                  subtitle: const Text('퍼스트·세컨드파티 모듈 설치 및 관리'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openStore();
                  },
                ),
                if (isWindows)
                  SwitchListTile(
                    title: const Text('Windows 부팅 시 바탕화면 장악'),
                    subtitle: const Text('부팅 시 Bo-dock 자동 실행'),
                    value: _bootAutoStart,
                    onChanged: (v) async {
                      await WindowsDesktopShellService.setBootAutoStart(v);
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(_prefWinAutoStartConfigured, true);
                      await prefs.setBool(_prefWinAutoStartEnabled, v);
                      if (mounted) {
                        setState(() => _bootAutoStart = v);
                      }
                      setDialogState(() {});
                    },
                  ),
                if (isAndroid)
                  ListTile(
                    leading: const Icon(Icons.home_rounded, color: Color(0xFF34D399)),
                    title: const Text('기본 홈 화면 앱으로 설정'),
                    subtitle: const Text('Android 기본 홈 앱 설정 열기'),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await _launcherService.openHomeSettings();
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.photo_library),
                  title: const Text('커스텀 사진 위젯 추가'),
                  subtitle:
                      Text('등록된 사진 위젯: ${_customization.photoWidgetPaths.length}개'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openCustomPhotoWidgetDialog();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.system_update_alt),
                  title: const Text('Bo-dock 커널 업데이트 확인'),
                  subtitle: const Text(
                    '현재 버전: v${BodockKernelUpdateService.currentVersion} (b${BodockKernelUpdateService.currentBuildNumber})',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _checkKernelUpdate(silent: false);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('닫기'),
            ),
          ],
        ),
      ),
    );
  }

  List<LauncherItem> _buildBodockDrawerItems() {
    var id = -9000;
    final items = <LauncherItem>[
      LauncherItem(
        id: id--,
        title: 'Bo-dock 스토어',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'bodock.module.sys-store',
        url: 'bodock://sys-store',
        iconData: Icons.storefront_rounded,
        colorValue: 0xFF00C2A8,
      ),
    ];
    for (final mod in _manager.installedFirstPartyApps) {
      items.add(
        LauncherItem(
          id: id--,
          title: mod.name,
          itemType: AospFavorites.itemTypeApplication,
          packageName: 'bodock.module.${mod.id}',
          url: 'bodock://${mod.id}',
          iconData: Icons.extension_rounded,
          colorValue: 0xFF6366F1,
        ),
      );
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return BodockBootstrapScreen(
        manager: _manager,
        presetId: 'class',
        title: 'Bo-dock',
        onReady: () => setState(() => _ready = true),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([_manager, _customization]),
      builder: (context, _) {
        final photos = _customization.photoWidgetPaths
            .where((p) => _customization.fileExists(p))
            .toList();
        return Stack(
          children: [
            HomeScreen(
              bodockModuleItems: _buildBodockDrawerItems(),
              onOpenBodockSettings: _openBodockSettings,
              onOpenBodockStore: _openStore,
              onOpenBodockModule: (moduleId) =>
                  _openModuleById(moduleId, const {}),
            ),
            if (photos.isNotEmpty)
              Positioned(
                top: 24,
                right: 16,
                child: Column(
                  children: [
                    for (final path in photos)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.file(
                            File(path),
                            width: 140,
                            height: 100,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
