import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/boardest_theme.dart';
import 'broadcast_panel.dart';
import 'cloud_notes_panel.dart';
import 'cockpit_panel.dart';

/// Unified teacher tools (migrated from bodock_class / boteach).
/// Cockpit · Broadcast · Store/Modules · Settings, Boardest-style bottom nav.
class TeacherHome extends StatefulWidget {
  const TeacherHome({
    super.key,
    required this.manager,
    required this.onOpenStore,
    required this.onOpenSettings,
    required this.onOpenClassScreen,
  });
  final BodockModuleManager manager;
  final VoidCallback onOpenStore;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenClassScreen;

  @override
  State<TeacherHome> createState() => _TeacherHomeState();
}

class _TeacherHomeState extends State<TeacherHome> {
  int _tab = 0;

  Widget _actions() => ListView(padding: const EdgeInsets.all(16), children: [
        for (final e in [
          (const Key('teacher_home_open_store_tile'), Icons.storefront_rounded, '스토어 / 모듈 실행', widget.onOpenStore),
          (const Key('teacher_home_open_class_screen_tile'), Icons.tv_rounded, '교실 화면 열기', widget.onOpenClassScreen),
          (const Key('teacher_home_open_settings_tile'), Icons.settings_rounded, '설정', widget.onOpenSettings),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: BoardestCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: e.$1,
                leading: Icon(e.$2, color: BoardestTokens.accent),
                title: Text(e.$3),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: e.$4,
              ),
            ),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final pages = [
      CockpitPanel(manager: widget.manager),
      BroadcastPanel(manager: widget.manager),
      CloudNotesPanel(manager: widget.manager),
      _actions(),
    ];
    return Scaffold(
      appBar: AppBar(
          title: const Text('교사 도구'),
          backgroundColor: BoardestTokens.navBg),
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_rounded), label: '콕핏'),
          NavigationDestination(icon: Icon(Icons.campaign_rounded), label: '방송'),
          NavigationDestination(icon: Icon(Icons.cloud_done_rounded), label: '노트'),
          NavigationDestination(icon: Icon(Icons.apps_rounded), label: '도구'),
        ],
      ),
    );
  }
}
