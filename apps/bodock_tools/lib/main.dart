import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';

import 'services/module_shortcut_service.dart';

String? _parseModuleArg(List<String> args) {
  for (final arg in args) {
    if (arg.startsWith('--module=')) {
      return arg.substring('--module='.length).trim();
    }
  }
  return null;
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  installBodockHttpOverrides();
  runApp(BodockToolsApp(initialModuleId: _parseModuleArg(args)));
}

class BodockToolsApp extends StatelessWidget {
  const BodockToolsApp({super.key, this.initialModuleId});

  final String? initialModuleId;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bo-dock Tools',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF00F5D4),
        scaffoldBackgroundColor: const Color(0xFF090D16),
      ),
      home: BodockToolsHome(initialModuleId: initialModuleId),
    );
  }
}

class BodockToolsHome extends StatefulWidget {
  const BodockToolsHome({super.key, this.initialModuleId});

  final String? initialModuleId;

  @override
  State<BodockToolsHome> createState() => _BodockToolsHomeState();
}

class _BodockToolsHomeState extends State<BodockToolsHome> {
  late final BodockModuleManager _manager;
  bool _ready = false;
  String? _launchTargetId;
  int _navIndex = 0;

  @override
  void initState() {
    super.initState();
    _launchTargetId = widget.initialModuleId;
    _manager = BodockModuleManager(
      syscalls: BodockSyscalls(onOpenModule: _openModuleById),
    );
    _checkDeepLink();
    _checkKernelUpdate(silent: true);
  }

  Future<void> _checkKernelUpdate({bool silent = false}) async {
    final info = await BodockKernelUpdateService.checkForUpdate(
      edition: 'tools',
    );
    if (!mounted) return;
    if (info == null) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '최신 Bo-dock Tools 커널(v${BodockKernelUpdateService.currentVersion})을 사용 중입니다.',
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
                    style: const TextStyle(fontSize: 12, color: Colors.tealAccent),
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    '다운로드: ${info.downloadUrl}',
                    style: const TextStyle(fontSize: 12, color: Colors.tealAccent),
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

  Future<void> _checkDeepLink() async {
    final fromAndroid = await ModuleShortcutService.getInitialModuleDeepLink();
    if (fromAndroid != null && fromAndroid.isNotEmpty && mounted) {
      setState(() => _launchTargetId = fromAndroid);
    }
  }

  Future<void> _openModuleById(
    String moduleId,
    Map<String, dynamic> params,
  ) async {
    if (!mounted) return;
    if (moduleId == 'sys-store') {
      setState(() => _navIndex = 0);
      return;
    }
    final mod = _manager.getInstalled(moduleId);
    if (mod == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('모듈이 설치되어 있지 않아 스토어를 엽니다'),
        ),
      );
      setState(() => _navIndex = 0);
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
        setState(() => _navIndex = 0);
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

  Future<void> _onModuleInstalled(BodockModuleManifest module) async {
    if (module.isService) return;
    await ModuleShortcutService.createModuleShortcut(
      moduleId: module.id,
      label: module.name,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return BodockBootstrapScreen(
        manager: _manager,
        presetId: _manager.userRole,
        title: 'Bo-dock Tools',
        onReady: () {
          setState(() => _ready = true);
          if (_launchTargetId != null) {
            final target = _manager.getInstalled(_launchTargetId!);
            if (target != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _openModule(target);
              });
            }
          }
        },
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bo-dock Tools'),
        actions: [
          AnimatedBuilder(
            animation: _manager,
            builder: (context, _) {
              final roleText =
                  BodockModuleManager.roleAudienceLabel(_manager.userRole);
              final schoolId = _manager.schoolId;
              final label =
                  schoolId.isNotEmpty ? '$roleText · $schoolId' : roleText;
              return Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00F5D4).withAlpha(28),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFF00F5D4).withAlpha(110),
                    ),
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Color(0xFF00F5D4),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: '역할 · 학교 재설정 (OOBE)',
            icon: const Icon(Icons.manage_accounts_outlined),
            onPressed: () async {
              await _manager.resetOobe();
              if (mounted) {
                setState(() => _ready = false);
              }
            },
          ),
          IconButton(
            tooltip: '커널 업데이트 확인',
            icon: const Icon(Icons.system_update_alt),
            onPressed: () => _checkKernelUpdate(silent: false),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _navIndex == 0
          ? BodockStoreView(
              manager: _manager,
              onOpenModule: _openModule,
              onModuleInstalled: _onModuleInstalled,
            )
          : _buildInstalledHub(),
      bottomNavigationBar: AnimatedBuilder(
        animation: _manager,
        builder: (context, _) {
          final updates = _manager.availableUpdates;
          final hasUpdates = updates.isNotEmpty;
          final badgeLabel = Text('${updates.length}');
          return NavigationBar(
            selectedIndex: _navIndex,
            onDestinationSelected: (i) => setState(() => _navIndex = i),
            destinations: [
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: hasUpdates,
                  label: badgeLabel,
                  child: const Icon(Icons.storefront_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: hasUpdates,
                  label: badgeLabel,
                  child: const Icon(Icons.storefront),
                ),
                label: '모듈 스토어',
              ),
              const NavigationDestination(
                icon: Icon(Icons.apps_outlined),
                selectedIcon: Icon(Icons.apps),
                label: '설치된 모듈',
              ),
            ],
          );
        },
      ),
    );
  }

  IconData _iconForModule(BodockModuleManifest mod) {
    if (mod.id == 'second-youtube') return Icons.play_circle_outline;
    if (mod.isUrlOnly) return Icons.public;
    return switch (mod.id) {
      'mod-clock' => Icons.schedule,
      'mod-timetable' => Icons.calendar_view_week,
      'mod-meal' => Icons.restaurant,
      'mod-cloud' => Icons.cloud,
      'mod-assessment' => Icons.assignment,
      'mod-teacher' => Icons.school,
      'mod-student' => Icons.backpack,
      'mod-board-tools' => Icons.draw,
      _ => Icons.extension,
    };
  }

  Widget _buildInstalledHub() {
    return AnimatedBuilder(
      animation: _manager,
      builder: (context, _) {
        final apps = _manager.installedAppsForCurrentRole;
        if (apps.isEmpty) {
          return const Center(child: Text('설치된 모듈이 없습니다. 스토어에서 설치해 주세요.'));
        }
        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 180,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.0,
          ),
          itemCount: apps.length,
          itemBuilder: (context, index) {
            final mod = apps[index];
            return Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _openModule(mod),
                onLongPress: () async {
                  final ok = await ModuleShortcutService.createModuleShortcut(
                    moduleId: mod.id,
                    label: mod.name,
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? '${mod.name} 바로가기가 생성되었습니다.'
                              : '이 플랫폼에서는 바로가기 생성을 지원하지 않습니다.',
                        ),
                      ),
                    );
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: mod.isUrlOnly
                            ? const Color(0xFF0EA5E9)
                            : const Color(0xFF00C2A8),
                        child: Icon(
                          _iconForModule(mod),
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        mod.name,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'v${mod.version}',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.white54),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
