import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../services/bodock_customization_service.dart';
import '../services/windows_desktop_shell_service.dart';
import '../widgets/bodock_drawer_sheet.dart';
import 'home_screen.dart';

/// Top-level Bo-dock Launcher shell:
/// 1. Bootstraps Layer 1A (Bodock-sysmod) + Layer 1B (Bodock-firstmod) on launch
/// 2. Hosts the verbatim AOSP Launcher3 HomeScreen (grid, dock, folders, system apps)
/// 3. Provides quick dock overlay for Bo-dock Modules/System Apps Drawer, Store,
///    Custom Photo Widgets, and Windows Boot Desktop Takeover settings.
class BodockClassShell extends StatefulWidget {
  const BodockClassShell({super.key});

  @override
  State<BodockClassShell> createState() => _BodockClassShellState();
}

class _BodockClassShellState extends State<BodockClassShell> {
  late final BodockModuleManager _manager;
  final BodockCustomizationService _customization = BodockCustomizationService();
  List<WindowsSystemAppEntry> _windowsApps = const [];
  bool _ready = false;
  bool _bootAutoStart = false;

  @override
  void initState() {
    super.initState();
    _manager = BodockModuleManager(
      syscalls: BodockSyscalls(onOpenModule: _openModuleById),
    );
    _customization.load();
    _loadWindowsApps();
  }

  Future<void> _loadWindowsApps() async {
    final apps = await WindowsDesktopShellService.scanInstalledApps();
    if (mounted) setState(() => _windowsApps = apps);
  }

  Future<void> _openModuleById(
    String moduleId,
    Map<String, dynamic> params,
  ) async {
    final mod = _manager.getInstalled(moduleId);
    if (mod == null || !mounted) return;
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
          appBar: AppBar(title: const Text('Bo-dock 모듈 스토어')),
          body: BodockStoreView(
            manager: _manager,
            onOpenModule: _openModule,
          ),
        ),
      ),
    );
  }

  void _openSeparatedDrawer() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BodockDrawerSheet(
        manager: _manager,
        customization: _customization,
        systemApps: _windowsApps,
        onOpenModule: _openModule,
        onOpenStore: _openStore,
      ),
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
            hintText: '예: C:\\Users\\...\\class_photo.jpg',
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

  Future<void> _openShellSettings() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Bo-dock Launcher 시스템 설정'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                title: const Text('Windows 부팅 시 바탕화면 장악'),
                subtitle: const Text('부팅 시 자동 실행 및 전체화면 런처 모드'),
                value: _bootAutoStart,
                onChanged: (v) async {
                  await WindowsDesktopShellService.setBootAutoStart(v);
                  setState(() => _bootAutoStart = v);
                  setDialogState(() {});
                },
              ),
              const ListTile(
                leading: Icon(Icons.android),
                title: Text('Android 홈 화면 앱'),
                subtitle: Text('AndroidManifest에 HOME 런처로 등록됨'),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: const Text('커스텀 사진 위젯 추가'),
                subtitle: Text('등록된 사진 위젯: ${_customization.photoWidgetPaths.length}개'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openCustomPhotoWidgetDialog();
                },
              ),
            ],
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

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return BodockBootstrapScreen(
        manager: _manager,
        presetId: 'class',
        title: 'Bo-dock Launcher',
        onReady: () => setState(() => _ready = true),
      );
    }

    return Stack(
      children: [
        const HomeScreen(),
        // Live custom photo widgets strip (if any added by user)
        AnimatedBuilder(
          animation: _customization,
          builder: (context, _) {
            final photos = _customization.photoWidgetPaths
                .where((p) => _customization.fileExists(p))
                .toList();
            if (photos.isEmpty) return const SizedBox.shrink();
            return Positioned(
              top: 56,
              right: 16,
              child: Column(
                children: [
                  for (var i = 0; i < photos.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.file(
                          File(photos[i]),
                          width: 140,
                          height: 100,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        // Floating Bo-dock Quick Pill (Module/System Drawer, Store, Shell Settings)
        Positioned(
          top: 12,
          right: 16,
          child: SafeArea(
            child: Material(
              color: const Color(0xCC0F172A),
              borderRadius: BorderRadius.circular(24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Bo-dock 모듈 / 시스템 앱 서랍',
                      icon: const Icon(Icons.grid_view_rounded,
                          color: Color(0xFF00F5D4)),
                      onPressed: _openSeparatedDrawer,
                    ),
                    IconButton(
                      tooltip: 'Bo-dock 스토어',
                      icon: const Icon(Icons.storefront, color: Colors.white),
                      onPressed: _openStore,
                    ),
                    IconButton(
                      tooltip: 'Bo-dock 시스템 설정 (사진 위젯 / 바탕화면 장악)',
                      icon: const Icon(Icons.tune, color: Colors.white70),
                      onPressed: _openShellSettings,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
