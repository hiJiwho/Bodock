import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/launcher_item.dart';
import '../services/bodock_customization_service.dart';
import '../services/platform_launcher_service.dart';
import '../services/wallpaper_luminance_service.dart';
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

  late final BodockModuleManager _manager;
  final BodockCustomizationService _customization =
      BodockCustomizationService();
  final PlatformLauncherService _launcherService = PlatformLauncherService();
  WallpaperAdaptiveStyle _wallpaperStyle = WallpaperAdaptiveStyle.darkDefault;
  bool _ready = false;
  bool _bootAutoStart = false;

  @override
  void initState() {
    super.initState();
    _manager = BodockModuleManager(
      syscalls: BodockSyscalls(onOpenModule: _openModuleById),
    );
    _loadCustomizationAndWallpaperStyle();
    _initPlatformPreferences();
    _checkKernelUpdate(silent: true);
  }

  Future<void> _loadCustomizationAndWallpaperStyle() async {
    await _customization.load();
    await _refreshWallpaperStyle(_customization.customWallpaperPath);
  }

  Future<void> _refreshWallpaperStyle(String? imagePath) async {
    final analyzed = await WallpaperLuminanceService.analyzeFile(imagePath);
    if (!mounted) return;
    setState(() {
      _wallpaperStyle = analyzed;
    });
  }

  Future<void> _initPlatformPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();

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
      builder: (ctx) {
        bool downloading = false;
        double progress = 0;
        String statusText = info.releaseNotes;
        return StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            title: Text('Bo-dock 커널 업데이트 (v${info.latestVersion})'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(statusText),
                if (downloading) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: progress > 0 ? progress : null),
                  const SizedBox(height: 6),
                  Text(
                    progress > 0
                        ? '다운로드 중 ${(progress * 100).round()}%...'
                        : '업데이트 패키지 준비 중...',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF22D3EE)),
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    '다운로드: ${info.downloadUrl}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF22D3EE)),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: downloading ? null : () => Navigator.pop(ctx),
                child: const Text('나중에'),
              ),
              FilledButton(
                onPressed: downloading
                    ? null
                    : () async {
                        setDlgState(() {
                          downloading = true;
                          progress = 0;
                        });
                        final ok = await BodockKernelUpdateService.downloadAndInstall(
                          info,
                          onProgress: (p) {
                            if (ctx.mounted) {
                              setDlgState(() => progress = p);
                            }
                          },
                        );
                        if (!ctx.mounted) return;
                        if (ok) {
                          Navigator.pop(ctx);
                        } else {
                          setDlgState(() {
                            downloading = false;
                            statusText = '자동 설치를 시작하지 못했습니다. 아래 주소에서 직접 설치해 주세요.';
                          });
                        }
                      },
                child: const Text('지금 업데이트'),
              ),
            ],
          ),
        );
      },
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
    if (mod.isUrlOnly && mod.url != null) {
      final secondLayer = _manager.getInstalled('second-layer');
      if (secondLayer == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('second-layer 시스템 모듈이 설치되어 있지 않아 스토어를 엽니다'),
          ),
        );
        _openStore();
        return;
      }
      _openModule(
        secondLayer,
        params: {
          ...params,
          'url': mod.url,
          'title': mod.name,
          'moduleId': mod.id,
        },
      );
      return;
    }
    _openModule(mod, params: params);
  }

  void _openModule(
    BodockModuleManifest module, {
    Map<String, dynamic> params = const {},
  }) {
    if (module.isUrlOnly && module.url != null) {
      final secondLayer = _manager.getInstalled('second-layer');
      if (secondLayer == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('second-layer 시스템 모듈이 설치되어 있지 않아 스토어를 엽니다'),
          ),
        );
        _openStore();
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BodockRfwView(
            manager: _manager,
            module: secondLayer,
            isWidgetMode: false,
            initialParams: {
              ...params,
              'url': module.url,
              'title': module.name,
              'moduleId': module.id,
            },
          ),
        ),
      );
      return;
    }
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
        builder: (storeCtx) => Scaffold(
          appBar: AppBar(
            leading: IconButton(
              key: const Key('bodock_store_back_button'),
              tooltip: '뒤로가기',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(storeCtx).pop(),
            ),
            title: const Text('Bo-dock 스토어'),
          ),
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
        title: const Text('학교 · 학급 설정 (NEIS · 학사 연동)'),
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

  Future<String?> _pickImagePathNativeOrDialog({
    required String dialogTitle,
    String? initialPath,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      return _launcherService.pickWallpaperImage();
    } else if (!kIsWeb && Platform.isWindows) {
      try {
        final result = await Process.run('powershell', [
          '-NoProfile',
          '-STA',
          '-Command',
          'Add-Type -AssemblyName System.Windows.Forms; '
              '\$d = New-Object System.Windows.Forms.OpenFileDialog; '
              '\$d.Filter = "Image Files (*.png;*.jpg;*.jpeg;*.webp;*.bmp)|*.png;*.jpg;*.jpeg;*.webp;*.bmp|All Files (*.*)|*.*"; '
              '\$d.Title = "$dialogTitle"; '
              'if (\$d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\$d.FileName) }',
        ]);
        if (result.exitCode == 0) {
          final path = result.stdout.toString().trim();
          return path.isEmpty ? null : path;
        }
      } catch (_) {
        // Fall back to path input dialog below.
      }
    } else if (!kIsWeb && Platform.isMacOS) {
      try {
        final result = await Process.run('osascript', [
          '-e',
          'POSIX path of (choose file of type {"public.image"} with prompt "$dialogTitle")',
        ]);
        if (result.exitCode == 0) {
          final path = result.stdout.toString().trim();
          return path.isEmpty ? null : path;
        }
        return null;
      } catch (_) {
        // Fall back to path input dialog below.
      }
    } else if (!kIsWeb && Platform.isLinux) {
      try {
        final result = await Process.run('zenity', [
          '--file-selection',
          '--title=$dialogTitle',
          '--file-filter=Image Files | *.png *.jpg *.jpeg *.webp *.bmp',
        ]);
        if (result.exitCode == 0) {
          final path = result.stdout.toString().trim();
          return path.isEmpty ? null : path;
        }
        return null;
      } catch (_) {
        // Fall back to path input dialog below.
      }
    }

    if (!mounted) return null;
    final ctrl = TextEditingController(text: initialPath ?? '');
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(dialogTitle),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: '이미지 파일 경로 (PNG/JPG/WEBP)',
            hintText: '예: C:\\Users\\...\\wallpaper.jpg',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('적용'),
          ),
        ],
      ),
    );
    if (picked == null || picked.trim().isEmpty) return null;
    return picked.trim();
  }

  Future<void> _openChangeWallpaperPicker() async {
    final picked = await _pickImagePathNativeOrDialog(
      dialogTitle: '배경화면 사진 선택',
      initialPath: _customization.customWallpaperPath,
    );
    if (picked == null || picked.isEmpty) return;
    await _customization.setCustomWallpaperPath(picked);
    await _refreshWallpaperStyle(picked);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('배경화면 사진이 변경되었습니다.')),
    );
  }

  Future<void> _restoreDefaultWallpaper() async {
    await _customization.setCustomWallpaperPath(null);
    await _refreshWallpaperStyle(null);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('기본 배경화면으로 복원되었습니다.')),
    );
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
        builder: (ctx, setDialogState) {
          final currentWallpaper = _customization.customWallpaperPath;
          final wallpaperSubtitle =
              currentWallpaper != null && currentWallpaper.isNotEmpty
                  ? '현재: ${currentWallpaper.split(RegExp(r'[/\\]')).last}'
                  : '내 기기의 원하는 사진으로 자유롭게 배경화면 변경';
          return AlertDialog(
            title: Row(
              children: [
                IconButton(
                  key: const Key('bodock_settings_back_button'),
                  tooltip: '뒤로가기',
                  icon: const Icon(
                    Icons.arrow_back_rounded,
                    color: Color(0xFF22D3EE),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                ),
                const SizedBox(width: 4),
                const Expanded(
                  child: Text('Bo-dock 설정'),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    leading: const Icon(
                      Icons.badge_outlined,
                      color: Color(0xFF22D3EE),
                    ),
                    title: const Text('역할 · 학교 다시 설정 (OOBE)'),
                    subtitle: Text(
                      '현재: ${BodockModuleManager.roleLabel(_manager.userRole)}${_manager.schoolId.isNotEmpty ? ' · ${_manager.schoolId}' : ' · 학교 ID 미설정'}',
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await _manager.resetOobe();
                      if (mounted) {
                        setState(() => _ready = false);
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.school, color: Color(0xFF818CF8)),
                    title: const Text('학교 · 학급 설정 (NEIS · 시간표 · 급식)'),
                    subtitle: const Text('학교명·학년·반을 저장하여 시간표·급식 위젯과 연동'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _openSchoolProfileDialog();
                    },
                  ),
                  ListTile(
                    leading:
                        const Icon(Icons.storefront, color: Color(0xFF22D3EE)),
                    title: const Text('Bo-dock 스토어 열기'),
                    subtitle: const Text('퍼스트·세컨드파티 모듈 설치 및 관리'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _openStore();
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.wallpaper_rounded,
                      color: Color(0xFF38BDF8),
                    ),
                    title: const Text('배경화면 사진 변경'),
                    subtitle: Text(wallpaperSubtitle),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await _openChangeWallpaperPicker();
                    },
                  ),
                  if (currentWallpaper != null && currentWallpaper.isNotEmpty)
                    ListTile(
                      leading: const Icon(
                        Icons.restore_rounded,
                        color: Color(0xFF94A3B8),
                      ),
                      title: const Text('기본 배경화면으로 복원'),
                      subtitle: const Text('사용자 지정 사진을 해제하고 기본 테마로 복귀'),
                      onTap: () async {
                        Navigator.pop(ctx);
                        await _restoreDefaultWallpaper();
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
                      leading: const Icon(Icons.home_rounded,
                          color: Color(0xFF3B82F6)),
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
                    subtitle: Text(
                      '등록된 사진 위젯: ${_customization.photoWidgetPaths.length}개',
                    ),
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
          );
        },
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
        colorValue: 0xFF3B82F6,
      ),
    ];
    for (final mod in _manager.installedAppsForCurrentRole) {
      final brand = BodockPluginBrand.of(mod.id, fallbackName: mod.name);
      items.add(
        LauncherItem(
          id: id--,
          title: bodockDisplayName(mod.id, fallback: mod.name),
          itemType: AospFavorites.itemTypeApplication,
          packageName: 'bodock.module.${mod.id}',
          url: 'bodock://${mod.id}',
          iconData: brand.icon,
          colorValue: brand.gradientStart.toARGB32(),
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
        presetId: _manager.userRole,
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
              bodockManager: _manager,
              wallpaperStyle: _wallpaperStyle,
              bodockModuleItems: _buildBodockDrawerItems(),
              customWallpaperPath: _customization.customWallpaperPath,
              onPickWallpaper: _openChangeWallpaperPicker,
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
