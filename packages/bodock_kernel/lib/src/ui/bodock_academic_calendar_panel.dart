import 'dart:async';
import 'package:flutter/material.dart';
import '../runtime/bodock_module_manager.dart';
import '../services/bodock_connectivity_service.dart';
import '../services/bodock_error_sanitizer.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_integrated_module_view.dart';

class BodockAcademicEvent {
  const BodockAcademicEvent({
    required this.ymd,
    required this.date,
    required this.dDay,
    required this.title,
    required this.content,
    required this.eventType,
  });

  final String ymd;
  final String date;
  final String dDay;
  final String title;
  final String content;
  final String eventType;

  int? get dayOfMonth {
    final normalized = ymd.replaceAll('-', '');
    if (!RegExp(r'^\d{8}$').hasMatch(normalized)) return null;
    final y = int.tryParse(normalized.substring(0, 4));
    final m = int.tryParse(normalized.substring(4, 6));
    final d = int.tryParse(normalized.substring(6, 8));
    if (y == null || m == null || d == null) return null;
    final dt = DateTime(y, m, d);
    if (dt.year != y || dt.month != m || dt.day != d) return null;
    return d;
  }

  bool get isHoliday =>
      eventType.contains('휴업') ||
      eventType.contains('공휴') ||
      title.contains('휴업') ||
      title.contains('방학');
}

/// Native Flutter UI for 학사일정 (`calendar`).
class BodockAcademicCalendarPanel extends StatefulWidget {
  const BodockAcademicCalendarPanel({
    super.key,
    required this.manager,
    this.initialDate,
  });

  final BodockModuleManager manager;
  final DateTime? initialDate;

  @override
  State<BodockAcademicCalendarPanel> createState() =>
      _BodockAcademicCalendarPanelState();
}

class _BodockAcademicCalendarPanelState
    extends State<BodockAcademicCalendarPanel> {
  late int _year;
  late int _month;
  int? _selectedDay;
  bool _showAllMonth = false;
  bool _loading = false;
  String? _error;
  String _origin = '';
  DateTime? _cachedAt;
  String _schoolName = '';
  int _fetchSeq = 0;

  final Map<String, List<BodockAcademicEvent>> _monthCache =
      <String, List<BodockAcademicEvent>>{};

  bool _wasOffline = false;

  @override
  void initState() {
    super.initState();
    final base = widget.initialDate ?? DateTime.now();
    _year = base.year;
    _month = base.month;
    _selectedDay = base.day;
    _schoolName = widget.manager.schoolName;
    _wasOffline = widget.manager.isOffline;
    widget.manager.addListener(_onManagerChanged);
    unawaited(_loadMonth(_year, _month));
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChanged);
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    final nowOffline = widget.manager.isOffline;
    if (_wasOffline && !nowOffline) {
      _wasOffline = false;
      unawaited(_loadMonth(_year, _month, force: true));
      return;
    }
    if (_wasOffline != nowOffline) {
      _wasOffline = nowOffline;
      setState(() {});
    }
  }

  String _monthKey(int y, int m) => '$y-${m.toString().padLeft(2, '0')}';

  Future<void> _loadMonth(int year, int month, {bool force = false}) async {
    final key = _monthKey(year, month);
    if (!force && _monthCache.containsKey(key)) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = null;
        });
      }
      return;
    }

    final seq = ++_fetchSeq;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    final lastDay = DateTime(year, month + 1, 0).day;
    final fromYmd =
        '$year${month.toString().padLeft(2, '0')}01';
    final toYmd =
        '$year${month.toString().padLeft(2, '0')}${lastDay.toString().padLeft(2, '0')}';

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-neis',
        'getSchedule',
        <String, dynamic>{'fromYmd': fromYmd, 'toYmd': toYmd},
      );
      if (!mounted || seq != _fetchSeq) return;
      final events = <BodockAcademicEvent>[];
      var origin = '';
      var schoolName = widget.manager.schoolName;
      String? responseError;
      if (res is Map) {
        origin = (res['origin'] ?? '').toString().trim();
        if (res['ok'] == false || origin == 'error') {
          final rawErr = res['error']?.toString().trim() ?? '';
          responseError = rawErr.isNotEmpty
              ? rawErr
              : '학사일정을 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.';
        }
        final sn = bodockSanitizeDisplayText(
          res['schoolName']?.toString(),
          fallback: '',
        );
        if (sn.isNotEmpty) schoolName = sn;
        final rawList = res['events'];
        if (rawList is List) {
          for (final item in rawList) {
            if (item is! Map) continue;
            final title = bodockSanitizeDisplayText(
              item['title']?.toString(),
              fallback: '',
            );
            if (title.isEmpty || bodockLooksLikeRawJson(title)) continue;
            final content = bodockSanitizeDisplayText(
              item['content']?.toString(),
              fallback: '',
            );
            final ymd = (item['ymd'] ?? '').toString().trim();
            final date = (item['date'] ?? '').toString().trim();
            final dDay = (item['dDay'] ?? '').toString().trim();
            final eventType = bodockSanitizeDisplayText(
              item['eventType']?.toString(),
              fallback: '',
            );
            events.add(
              BodockAcademicEvent(
                ymd: ymd,
                date: date,
                dDay: dDay,
                title: title,
                content: content,
                eventType: eventType,
              ),
            );
          }
        }
      }
      DateTime? cachedAt;
      if (res is Map) {
        cachedAt = BodockConnectivityService.extractCacheTimestamp(
          Map<String, dynamic>.from(res),
        );
      }
      final isOfflineEmpty =
          events.isEmpty &&
          (origin == 'offline' ||
              origin == 'error' ||
              responseError != null ||
              widget.manager.isOffline);
      if (!isOfflineEmpty) {
        _monthCache[key] = events;
      }
      setState(() {
        _origin = origin;
        _cachedAt = cachedAt;
        _schoolName = schoolName;
        _loading = false;
        _error = events.isEmpty ? responseError : null;
      });
    } catch (e) {
      debugPrint(
        '[BodockAcademicCalendarPanel] month load failed ($year-$month): ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (!mounted || seq != _fetchSeq) return;
      setState(() {
        _loading = false;
        _error = '학사일정을 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.';
      });
    }
  }

  void _stepMonth(int delta) {
    final next = DateTime(_year, _month + delta, 1);
    setState(() {
      _year = next.year;
      _month = next.month;
      _selectedDay = null;
    });
    unawaited(_loadMonth(_year, _month));
  }

  void _goToday() {
    final now = widget.initialDate ?? DateTime.now();
    setState(() {
      _year = now.year;
      _month = now.month;
      _selectedDay = now.day;
      _showAllMonth = false;
    });
    unawaited(_loadMonth(_year, _month));
  }

  @override
  Widget build(BuildContext context) {
    final key = _monthKey(_year, _month);
    final events = _monthCache[key] ?? const <BodockAcademicEvent>[];
    final byDay = <int, List<BodockAcademicEvent>>{};
    for (final ev in events) {
      final d = ev.dayOfMonth;
      if (d != null) {
        byDay.putIfAbsent(d, () => <BodockAcademicEvent>[]).add(ev);
      }
    }

    final visibleEvents = (_showAllMonth || _selectedDay == null)
        ? events
        : (byDay[_selectedDay!] ?? const <BodockAcademicEvent>[]);

    final today = widget.initialDate ?? DateTime.now();
    final firstWeekday = DateTime(_year, _month, 1).weekday % 7; // Sun=0..Sat=6
    final daysInMonth = DateTime(_year, _month + 1, 0).day;
    final totalCells = ((firstWeekday + daysInMonth + 6) ~/ 7) * 7;

    return ListView(
      key: const Key('bodock_academic_calendar_panel'),
      padding: const EdgeInsets.only(top: 24, bottom: 28),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const Key('bodock_calendar_prev_month'),
                        tooltip: '이전 달',
                        onPressed: () => _stepMonth(-1),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Text(
                        '$_year년 $_month월',
                        key: const Key('bodock_calendar_month_title'),
                        style: BodockTextStyles.title,
                      ),
                      IconButton(
                        key: const Key('bodock_calendar_next_month'),
                        tooltip: '다음 달',
                        onPressed: () => _stepMonth(1),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_schoolName.isNotEmpty)
                        Text(
                          _schoolName,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (_origin == 'offline' || widget.manager.isOffline)
                        Container(
                          key: const Key('bodock_calendar_offline_badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: BodockSurfaceTokens.surfaceAlt,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: BodockSurfaceTokens.outline,
                            ),
                          ),
                          child: Text(
                            (_monthCache[_monthKey(_year, _month)]?.isNotEmpty ??
                                    false)
                                ? BodockConnectivityService.formatCacheLabel(
                                    _cachedAt,
                                  )
                                : BodockConnectivityService.offlineNoCacheLabel,
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      OutlinedButton(
                        key: const Key('bodock_calendar_today_button'),
                        onPressed: _goToday,
                        child: const Text('오늘'),
                      ),
                      IconButton(
                        key: const Key('bodock_calendar_refresh_button'),
                        tooltip: '새로고침',
                        onPressed: _loading
                            ? null
                            : () => _loadMonth(_year, _month, force: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Weekday header
              const Row(
                children: [
                  _WeekdayLabel('일', color: BodockSurfaceTokens.danger),
                  _WeekdayLabel('월'),
                  _WeekdayLabel('화'),
                  _WeekdayLabel('수'),
                  _WeekdayLabel('목'),
                  _WeekdayLabel('금'),
                  _WeekdayLabel('토', color: Color(0xFF60A5FA)),
                ],
              ),
              const SizedBox(height: 6),
              if (_loading && events.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                    childAspectRatio: 1.15,
                  ),
                  itemCount: totalCells,
                  itemBuilder: (context, index) {
                    final dayNum = index - firstWeekday + 1;
                    if (dayNum < 1 || dayNum > daysInMonth) {
                      return const SizedBox.shrink();
                    }
                    final dayEvents = byDay[dayNum] ?? const <BodockAcademicEvent>[];
                    final isToday = _year == today.year &&
                        _month == today.month &&
                        dayNum == today.day;
                    final isSelected = _selectedDay == dayNum && !_showAllMonth;
                    final weekdayCol = index % 7;
                    final dayColor = weekdayCol == 0
                        ? BodockSurfaceTokens.danger
                        : (weekdayCol == 6
                            ? const Color(0xFF60A5FA)
                            : BodockSurfaceTokens.textPrimary);

                    return InkWell(
                      key: Key('bodock_calendar_day_$dayNum'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        setState(() {
                          _selectedDay = dayNum;
                          _showAllMonth = false;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? BodockSurfaceTokens.accentSoft
                              : BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected
                                ? BodockSurfaceTokens.accent
                                : (isToday
                                    ? BodockSurfaceTokens.accent
                                        .withValues(alpha: 0.55)
                                    : BodockSurfaceTokens.outline),
                            width: isSelected || isToday ? 1.5 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$dayNum',
                              style: TextStyle(
                                color: dayColor,
                                fontSize: 12,
                                fontWeight: isToday || isSelected
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            if (dayEvents.isNotEmpty)
                              Wrap(
                                spacing: 3,
                                runSpacing: 2,
                                children: [
                                  for (final ev in dayEvents.take(3))
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        color: ev.isHoliday
                                            ? BodockSurfaceTokens.danger
                                            : BodockSurfaceTokens.accent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _showAllMonth || _selectedDay == null
                        ? '$_month월 전체 학사일정 (${events.length})'
                        : '$_month월 $_selectedDay일 학사일정 (${visibleEvents.length})',
                    style: BodockTextStyles.sectionTitle,
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('선택 날짜'),
                        selected: !_showAllMonth,
                        onSelected: (_) =>
                            setState(() => _showAllMonth = false),
                      ),
                      ChoiceChip(
                        key: const Key('bodock_calendar_show_all_chip'),
                        label: const Text('이번 달 전체'),
                        selected: _showAllMonth,
                        onSelected: (_) => setState(() => _showAllMonth = true),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_error != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.danger,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _loadMonth(_year, _month, force: true),
                      child: const Text('다시 시도'),
                    ),
                  ],
                )
              else if (visibleEvents.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    '등록된 학사일정이 없습니다.',
                    key: Key('bodock_calendar_empty_state'),
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                )
              else
                Column(
                  children: [
                    for (final ev in visibleEvents)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: (ev.isHoliday
                                        ? BodockSurfaceTokens.danger
                                        : BodockSurfaceTokens.accent)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                ev.dDay.isNotEmpty ? ev.dDay : ev.date,
                                style: TextStyle(
                                  color: ev.isHoliday
                                      ? BodockSurfaceTokens.danger
                                      : BodockSurfaceTokens.accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ev.title,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textPrimary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (ev.date.isNotEmpty ||
                                      ev.eventType.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        [
                                          if (ev.date.isNotEmpty) ev.date,
                                          if (ev.eventType.isNotEmpty)
                                            ev.eventType,
                                        ].join(' · '),
                                        style: const TextStyle(
                                          color:
                                              BodockSurfaceTokens.textSecondary,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ),
                                  if (ev.content.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        ev.content,
                                        style: const TextStyle(
                                          color:
                                              BodockSurfaceTokens.textSecondary,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WeekdayLabel extends StatelessWidget {
  const _WeekdayLabel(this.label, {this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: Text(
          label,
          style: TextStyle(
            color: color ?? BodockSurfaceTokens.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
