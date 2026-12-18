import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/boardest_theme.dart';
import '../common/rtdb_payloads.dart';

/// 학생 홈 — Boardest student style: banner + latest class message / eat call.
class StudentHome extends StatefulWidget {
  const StudentHome({
    super.key,
    required this.manager,
    required this.onOpenStore,
    required this.onOpenSettings,
  });
  final BodockModuleManager manager;
  final VoidCallback onOpenStore;
  final VoidCallback onOpenSettings;

  @override
  State<StudentHome> createState() => _StudentHomeState();
}

class _StudentHomeState extends State<StudentHome> {
  int _tab = 0;
  Map<String, dynamic>? _message;
  Map<String, dynamic>? _eat;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _get(String path) async {
    try {
      final r = await widget.manager.syscalls
          .ipcCall('sys-rtdb', 'get', {'path': path});
      final v = r is Map && r.containsKey('value') ? r['value'] : r;
      return v is Map ? Map<String, dynamic>.from(v) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _refresh() async {
    final m = widget.manager;
    if (m.isRtdbAuthBlocked) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    final s = RtdbPayloads.school(m);
    final msg = await _get('messages/$s/${m.grade}-${m.classNo}/latest');
    final eat = await _get('eat_calls/${s}_${m.grade}_${m.classNo}');
    if (m.isRtdbAuthBlocked) {
      _poll?.cancel();
      _poll = null;
    }
    if (!mounted) return;
    setState(() {
      _message = msg;
      _eat = eat;
    });
  }

  Widget _home() {
    final m = widget.manager;
    return RefreshIndicator(
      onRefresh: _refresh,
      color: BoardestTokens.accent,
      backgroundColor: BoardestTokens.card,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF16233B), Color(0xFF0E1726)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white10),
          ),
          child: Text('${m.schoolName}\n${m.grade}학년 ${m.classNo}반',
              style:
                  const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(height: 12),
        BoardestCard(
          child: ListTile(
            leading: const Icon(Icons.restaurant_rounded,
                color: BoardestTokens.secondary),
            title: const Text('급식 호출'),
            subtitle: Text(_eat?['text']?.toString() ?? '호출 없음'),
          ),
        ),
        const SizedBox(height: 12),
        BoardestCard(
          child: ListTile(
            leading: const Icon(Icons.mark_chat_unread_rounded,
                color: BoardestTokens.accent),
            title: const Text('학급 쪽지'),
            subtitle: Text(_message?['text']?.toString() ?? '새 쪽지 없음'),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _home(),
      Center(
        child: FilledButton.icon(
          onPressed: widget.onOpenStore,
          icon: const Icon(Icons.storefront_rounded),
          label: const Text('스토어 열기'),
        ),
      ),
      Center(
        child: FilledButton.icon(
          onPressed: widget.onOpenSettings,
          icon: const Icon(Icons.settings_rounded),
          label: const Text('설정'),
        ),
      ),
    ];
    return Scaffold(
      appBar: AppBar(
          title: const Text('Bo-dock 학생'),
          backgroundColor: BoardestTokens.navBg),
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_rounded), label: '홈'),
          NavigationDestination(icon: Icon(Icons.apps_rounded), label: '앱'),
          NavigationDestination(icon: Icon(Icons.settings_rounded), label: '설정'),
        ],
      ),
    );
  }
}
