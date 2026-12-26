import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/boardest_theme.dart';
import '../../utils/responsive.dart';
import '../common/rtdb_payloads.dart';

/// 학생 홈 — Boardest student style: banner + latest class message / eat call / shared TaskDock.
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
  List<Map<String, dynamic>> _tasks = const <Map<String, dynamic>>[];
  int _lastTasksVersion = -1;
  bool _refreshing = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    widget.manager.addListener(_onManagerUpdated);
    _tasks = widget.manager.classroomTasks;
    _lastTasksVersion = widget.manager.classroomTasksVersion;
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
  }

  @override
  void didUpdateWidget(covariant StudentHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager.removeListener(_onManagerUpdated);
      widget.manager.addListener(_onManagerUpdated);
      _tasks = widget.manager.classroomTasks;
      _lastTasksVersion = widget.manager.classroomTasksVersion;
      _refresh();
    }
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerUpdated);
    _poll?.cancel();
    super.dispose();
  }

  void _onManagerUpdated() {
    if (!mounted) return;
    final ver = widget.manager.classroomTasksVersion;
    if (ver != _lastTasksVersion) {
      _lastTasksVersion = ver;
      setState(() {
        _tasks = widget.manager.classroomTasks;
      });
    }
  }

  Future<Map<String, dynamic>?> _get(String path) async {
    try {
      final r = await widget.manager.syscalls
          .ipcCall('sys-rtdb', 'get', {'path': path});
      final v = r is Map && r.containsKey('value') ? r['value'] : r;
      return v is Map ? Map<String, dynamic>.from(v) : null;
    } catch (err) {
      debugPrint('[StudentHome] _get($path) failed: $err');
      return null;
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final m = widget.manager;
      final loadedTasks = await m.loadClassroomTasks(syncRemote: true);
      if (m.isRtdbAuthBlocked) {
        _poll?.cancel();
        _poll = null;
        if (mounted) {
          setState(() {
            _tasks = loadedTasks;
            _lastTasksVersion = m.classroomTasksVersion;
          });
        }
        return;
      }
      final s = RtdbPayloads.school(m);
      final results = await Future.wait<Map<String, dynamic>?>([
        _get('messages/$s/${m.grade}-${m.classNo}/latest'),
        _get('messages/$s/ALL/latest'),
        _get('eat_calls/${s}_${m.grade}_${m.classNo}'),
      ]);
      final classMsg = results[0];
      final allMsg = results[1];
      Map<String, dynamic>? msg;
      if (classMsg != null && allMsg != null) {
        final classTs = (classMsg['sentAt'] as num?)?.toInt() ??
            (classMsg['timestamp'] as num?)?.toInt() ??
            0;
        final allTs = (allMsg['sentAt'] as num?)?.toInt() ??
            (allMsg['timestamp'] as num?)?.toInt() ??
            0;
        msg = allTs >= classTs ? allMsg : classMsg;
      } else {
        msg = classMsg ?? allMsg;
      }
      final eat = results[2];
      if (m.isRtdbAuthBlocked) {
        _poll?.cancel();
        _poll = null;
      }
      if (!mounted) return;
      setState(() {
        if (msg != null || !m.isOffline) _message = msg;
        if (eat != null || !m.isOffline) _eat = eat;
        _tasks = loadedTasks;
        _lastTasksVersion = m.classroomTasksVersion;
      });
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _toggleTaskDone(Map<String, dynamic> task) async {
    final targetId = (task['id'] ?? '').toString();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final updated = _tasks.map((item) {
      final copy = Map<String, dynamic>.from(item);
      if ((copy['id'] ?? '').toString() == targetId) {
        copy['done'] = !(copy['done'] == true);
        copy['updatedAt'] = nowMs;
      }
      return copy;
    }).toList();
    setState(() {
      _tasks = updated;
    });
    await widget.manager.saveClassroomTasks(updated);
  }

  Widget _buildTasksCard() {
    final now = DateTime.now();
    final sorted = List<Map<String, dynamic>>.from(_tasks)
      ..sort((a, b) {
        final aDone = a['done'] == true ? 1 : 0;
        final bDone = b['done'] == true ? 1 : 0;
        if (aDone != bDone) return aDone.compareTo(bDone);
        return BodockTaskQuickParser.compareByImminence(a, b, now: now);
      });
    final activeCount = sorted.where((e) => e['done'] != true).length;
    final visible = sorted.take(5).toList();

    return BoardestCard(
      key: const Key('student_home_taskdock_card'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.task_alt_rounded,
                    color: BoardestTokens.accent, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '학급 할 일 (TaskDock)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                Text(
                  activeCount > 0 ? '$activeCount건 진행 중' : '할 일 없음',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ],
            ),
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  '등록된 학급 할 일이 없습니다.',
                  style: TextStyle(fontSize: 13, color: Colors.white60),
                ),
              )
            else ...[
              const SizedBox(height: 8),
              for (final task in visible)
                InkWell(
                  key: Key('student_home_task_${task['id'] ?? ''}'),
                  onTap: () => unawaited(_toggleTaskDone(task)),
                  borderRadius: BorderRadius.circular(8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: kMinTouchTarget),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                      children: [
                        Icon(
                          task['done'] == true
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 18,
                          color: task['done'] == true
                              ? Colors.greenAccent
                              : BoardestTokens.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            (task['title'] ?? task['name'] ?? '').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              decoration: task['done'] == true
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                              color: task['done'] == true
                                  ? Colors.white54
                                  : Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 96),
                          child: Text(
                            () {
                              if (task['done'] == true) return '완료';
                              final live =
                                  BodockTaskQuickParser.computeDdayForItem(
                                task,
                                now: now,
                              ).label;
                              if (live.isNotEmpty) return live;
                              return (task['subject'] ?? '').toString();
                            }(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: BoardestTokens.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    ),
                  ),
                ),
            ],
          ],
        ),
    );
  }

  Widget _home() {
    final m = widget.manager;
    return RefreshIndicator(
      onRefresh: _refresh,
      color: BoardestTokens.accent,
      backgroundColor: BoardestTokens.card,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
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
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.restaurant_rounded,
                color: BoardestTokens.secondary),
            title: const Text('급식 호출'),
            subtitle: Text(_eat?['text']?.toString() ?? '호출 없음'),
          ),
        ),
        const SizedBox(height: 12),
        BoardestCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.mark_chat_unread_rounded,
                color: BoardestTokens.accent),
            title: const Text('학급 쪽지'),
            subtitle: Text(_message?['text']?.toString() ?? '새 쪽지 없음'),
          ),
        ),
        const SizedBox(height: 12),
        _buildTasksCard(),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _home(),
      Center(
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, kMinTouchTarget),
          ),
          onPressed: widget.onOpenStore,
          icon: const Icon(Icons.storefront_rounded),
          label: const Text('스토어 열기'),
        ),
      ),
      Center(
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, kMinTouchTarget),
          ),
          onPressed: widget.onOpenSettings,
          icon: const Icon(Icons.settings_rounded),
          label: const Text('설정'),
        ),
      ),
    ];
    return Scaffold(
      appBar: AppBar(
          title: const Text('Bodock 학생'),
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
