import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/boardest_theme.dart';

/// Full-screen classroom display viewer opened from TeacherDock -> `교실 화면 열기`.
/// Displays school/class identity, live digital clock & bell period, today's
/// timetable, today's meal, and supports ESC / close button exit.
class ClassroomDisplayScreen extends StatefulWidget {
  const ClassroomDisplayScreen({
    super.key,
    required this.manager,
    this.nowOverride,
  });

  final BodockModuleManager manager;
  final DateTime? nowOverride;

  @override
  State<ClassroomDisplayScreen> createState() => _ClassroomDisplayScreenState();
}

class _ClassroomDisplayScreenState extends State<ClassroomDisplayScreen> {
  late DateTime _now;
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    _now = widget.nowOverride ?? DateTime.now();
    if (widget.nowOverride == null) {
      _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _now = DateTime.now());
      });
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  void _close() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final mgr = widget.manager;
    final schoolName = mgr.schoolName.trim().isNotEmpty
        ? mgr.schoolName.trim()
        : '학교 미설정';
    final classBadge = (mgr.grade > 0 && mgr.classNo > 0)
        ? '${mgr.grade}학년 ${mgr.classNo}반'
        : '학급 미설정';

    final bellSettings = BodockTimeSettings.fromJson(mgr.timeSettings);
    final liveBell = BodockBellScheduleCalculator.evaluateNow(_now, bellSettings);

    final rawPeriods = mgr.cachedTodayTimetable?['periods'];
    final periods = rawPeriods is List
        ? rawPeriods.whereType<Map>().toList()
        : const <Map>[];

    final rawMeal = mgr.cachedTodayMeal;
    final rawDishes = rawMeal?['dishes'];
    final dishes = rawDishes is List
        ? rawDishes.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];

    final hh = _two(_now.hour);
    final mm = _two(_now.minute);
    final ss = _two(_now.second);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _close,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: const Key('bodock_classroom_display_screen'),
          backgroundColor: BoardestTokens.bg,
          appBar: AppBar(
            backgroundColor: BoardestTokens.navBg,
            title: Text('교실 화면 · $schoolName ($classBadge)'),
            actions: [
              IconButton(
                key: const Key('classroom_display_close_button'),
                tooltip: '닫기 (ESC)',
                icon: const Icon(Icons.close_rounded),
                onPressed: _close,
              ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // 1. Live Clock & Period Hero Card
                BoardestCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        '$schoolName · $classBadge',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: BodockColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '$hh:$mm:$ss',
                        key: const Key('classroom_display_clock_text'),
                        style: const TextStyle(
                          fontSize: 56,
                          fontWeight: FontWeight.w900,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Chip(
                        avatar: const Icon(Icons.schedule_rounded, size: 16),
                        label: Text(
                          liveBell.label,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 2. Today's Timetable Card
                BoardestCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.calendar_view_day_rounded, color: BoardestTokens.accent),
                          SizedBox(width: 8),
                          Text(
                            '오늘 시간표',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (periods.isEmpty)
                        const Text(
                          '표시할 실시간 시간표가 없습니다.',
                          style: TextStyle(color: BodockColors.textSecondary, fontSize: 14),
                        )
                      else
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final p in periods)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: BoardestTokens.navBg,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '${p['period'] ?? ''}교시 · ${p['subject'] ?? ''}',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 3. Today's Meal Card
                BoardestCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.restaurant_rounded, color: BoardestTokens.accent),
                          SizedBox(width: 8),
                          Text(
                            '오늘 급식',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (dishes.isEmpty)
                        const Text(
                          '등록된 급식 정보가 없습니다.',
                          style: TextStyle(color: BodockColors.textSecondary, fontSize: 14),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final dish in dishes)
                              Chip(
                                label: Text(
                                  dish,
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
