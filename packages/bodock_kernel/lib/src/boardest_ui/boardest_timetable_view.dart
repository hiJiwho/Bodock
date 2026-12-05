import 'dart:async';

import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

/// Boardest Dark Slate / Emerald Glassmorphism Palette
const Color _kBgDark = BodockColors.background;
const Color _kPanelEmerald = BodockColors.surface;
const Color _kTileEmerald = BodockColors.card;
const Color _kNextEmerald = BodockColors.elevated;
const Color _kActiveEmerald = Color(0xFF1D3566);
const Color _kAccentCyan = BodockColors.cyan;
const Color _kAccentTeal = BodockColors.primary;
const Color _kAccentMint = BodockColors.indigo;
const Color _kAccentAmber = BodockColors.warning;
const Color _kAccentCoral = BodockColors.danger;

class _TimetableEntry {
  const _TimetableEntry({
    required this.subject,
    required this.teacher,
    this.isChanged = false,
  });

  final String subject;
  final String teacher;
  final bool isChanged;

  Map<String, dynamic> toJson() => {
        'subject': subject,
        'teacher': teacher,
        if (isChanged) 'isChanged': true,
      };

  static _TimetableEntry fromJson(Map<String, dynamic> map) {
    final subject =
        (map['subject'] ?? map['name'] ?? map['ITRT_CNTNT'] ?? '')
            .toString()
            .trim();
    final teacher = (map['teacher'] ??
            map['teacherName'] ??
            map['classroom'] ??
            map['room'] ??
            '')
        .toString()
        .trim();
    final isChanged = map['isChanged'] == true;
    return _TimetableEntry(
      subject: subject,
      teacher: teacher,
      isChanged: isChanged,
    );
  }
}

const List<({int startMin, int endMin, String range})> _kPeriodTimes = [
  (startMin: 8 * 60 + 50, endMin: 9 * 60 + 35, range: '08:50~09:35'),
  (startMin: 9 * 60 + 45, endMin: 10 * 60 + 30, range: '09:45~10:30'),
  (startMin: 10 * 60 + 40, endMin: 11 * 60 + 25, range: '10:40~11:25'),
  (startMin: 11 * 60 + 35, endMin: 12 * 60 + 20, range: '11:35~12:20'),
  (startMin: 13 * 60 + 20, endMin: 14 * 60 + 5, range: '13:20~14:05'),
  (startMin: 14 * 60 + 15, endMin: 15 * 60, range: '14:15~15:00'),
  (startMin: 15 * 60 + 10, endMin: 15 * 60 + 55, range: '15:10~15:55'),
];

/// Ported Boardest Timetable Grid + Verbatim `BstTodayTimetablePanel` screen
/// supporting class / teacher / student modes and live Comcigan / NEIS sync.
class BoardestTimetableView extends StatefulWidget {
  const BoardestTimetableView({
    super.key,
    required this.manager,
    this.mode = 'class',
  });

  final BodockModuleManager manager;

  /// `'class'` (교실 시간표), `'teacher'` (교사용 담당 학급 시간표), `'student'` (학생용 우리 반 시간표)
  final String mode;

  @override
  State<BoardestTimetableView> createState() => _BoardestTimetableViewState();
}

class _BoardestTimetableViewState extends State<BoardestTimetableView> {
  static const List<String> _weekdays = ['월', '화', '수', '목', '금'];
  static const int _maxPeriods = 7;

  // grid[dayIndex 0..4][periodIndex 0..6]
  late List<List<_TimetableEntry>> _grid;
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _hasPersistedGrid = false;
  bool _showTodayPanel = true;
  String _sourceBadge = '로컬 저장';
  late DateTime _now;
  late int _selectedDayIdx;
  Timer? _tickTimer;

  String get _kvNamespace => 'boardest_timetable_${widget.mode}';
  static const String _kvKey = 'grid_v1';

  String get _modeTitle {
    switch (widget.mode) {
      case 'teacher':
        return '교사용 담당 학급 시간표';
      case 'student':
        return '학생용 우리 반 시간표';
      case 'class':
      default:
        return '교실 시간표';
    }
  }

  String get _secondaryFieldLabel =>
      widget.mode == 'teacher' ? '담당 학급 (예: 2-3)' : '담당 교사 / 교실';

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _selectedDayIdx =
        (_now.weekday >= 1 && _now.weekday <= 5) ? _now.weekday - 1 : 0;
    _grid = _defaultGridForMode(widget.mode);
    _tickTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) {
        setState(() {
          _now = DateTime.now();
        });
      }
    });
    _initializeTimetable();
  }

  Future<void> _initializeTimetable() async {
    await _loadPersistedGrid();
    // Apply cached live timetable from manager immediately if available
    final cached = widget.manager.cachedTodayTimetable;
    if (cached != null && mounted) {
      final parsed = _parseWeeklyGrid(cached);
      if (parsed != null) {
        final origin = (cached['origin'] ?? '').toString();
        setState(() {
          _grid = parsed;
          _sourceBadge = _formatOriginBadge(origin);
        });
      }
    }
    if (mounted) {
      await _refreshFromNeis(showToast: false);
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  List<List<_TimetableEntry>> _defaultGridForMode(String mode) {
    if (mode == 'teacher') {
      return [
        const [
          _TimetableEntry(subject: '정보', teacher: '1-2'),
          _TimetableEntry(subject: '정보', teacher: '1-4'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '2-1'),
          _TimetableEntry(subject: '정보', teacher: '2-3'),
          _TimetableEntry(subject: '동아리', teacher: '컴퓨터실'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '2-2'),
          _TimetableEntry(subject: '정보', teacher: '2-4'),
          _TimetableEntry(subject: '정보', teacher: '1-1'),
          _TimetableEntry(subject: '공강', teacher: '수업준비'),
          _TimetableEntry(subject: '정보', teacher: '1-3'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '정보', teacher: '2-3'),
          _TimetableEntry(subject: '정보', teacher: '1-2'),
          _TimetableEntry(subject: '정보', teacher: '1-4'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '창체', teacher: '2-1'),
          _TimetableEntry(subject: '창체', teacher: '2-1'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '정보', teacher: '1-1'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '2-2'),
          _TimetableEntry(subject: '정보', teacher: '2-4'),
          _TimetableEntry(subject: '정보', teacher: '1-3'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
        const [
          _TimetableEntry(subject: '정보', teacher: '2-1'),
          _TimetableEntry(subject: '정보', teacher: '2-3'),
          _TimetableEntry(subject: '공강', teacher: '교무실'),
          _TimetableEntry(subject: '정보', teacher: '1-2'),
          _TimetableEntry(subject: '정보', teacher: '1-4'),
          _TimetableEntry(subject: '자치', teacher: '담임반'),
          _TimetableEntry(subject: '', teacher: ''),
        ],
      ];
    }

    return [
      const [
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '정보', teacher: '최교사'),
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '체육', teacher: '한교사'),
        _TimetableEntry(subject: '자율', teacher: '담임'),
      ],
      const [
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '사회', teacher: '윤교사'),
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '음악', teacher: '강교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '', teacher: ''),
      ],
      const [
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '역사', teacher: '조교사'),
        _TimetableEntry(subject: '미술', teacher: '서교사'),
        _TimetableEntry(subject: '동아리', teacher: '담당'),
        _TimetableEntry(subject: '', teacher: ''),
      ],
      const [
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '정보', teacher: '최교사'),
        _TimetableEntry(subject: '체육', teacher: '한교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '사회', teacher: '윤교사'),
        _TimetableEntry(subject: '진로', teacher: '오교사'),
      ],
      const [
        _TimetableEntry(subject: '과학', teacher: '정교사'),
        _TimetableEntry(subject: '국어', teacher: '김교사'),
        _TimetableEntry(subject: '역사', teacher: '조교사'),
        _TimetableEntry(subject: '영어', teacher: '박교사'),
        _TimetableEntry(subject: '수학', teacher: '이교사'),
        _TimetableEntry(subject: '창체', teacher: '담임'),
        _TimetableEntry(subject: '', teacher: ''),
      ],
    ];
  }

  Future<void> _loadPersistedGrid() async {
    try {
      final saved = await widget.manager.syscalls.kvGet(_kvNamespace, _kvKey);
      if (saved is Map && saved['days'] is List) {
        final days = saved['days'] as List;
        if (days.length == 5) {
          final parsed = <List<_TimetableEntry>>[];
          for (var d = 0; d < 5; d++) {
            final row = days[d];
            final entries = <_TimetableEntry>[];
            for (var p = 0; p < _maxPeriods; p++) {
              if (row is List && p < row.length && row[p] is Map) {
                entries.add(
                  _TimetableEntry.fromJson(
                    Map<String, dynamic>.from(row[p] as Map),
                  ),
                );
              } else {
                entries.add(const _TimetableEntry(subject: '', teacher: ''));
              }
            }
            parsed.add(entries);
          }
          if (mounted) {
            setState(() {
              _grid = parsed;
              _hasPersistedGrid = true;
              _sourceBadge = saved['origin']?.toString() ?? '사용자 편집';
              _isLoading = false;
            });
            return;
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _persistGrid({String origin = '사용자 편집'}) async {
    final payload = {
      'mode': widget.mode,
      'origin': origin,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'days': _grid
          .map((dayRow) => dayRow.map((entry) => entry.toJson()).toList())
          .toList(),
    };
    await widget.manager.syscalls.kvSet(_kvNamespace, _kvKey, payload);
  }

  int? _parseDayIndex(dynamic rawDay) {
    if (rawDay == null) return null;
    if (rawDay is num) {
      final v = rawDay.toInt();
      if (v >= 0 && v <= 4) return v;
      if (v >= 1 && v <= 5) return v - 1;
      return null;
    }
    final s = rawDay.toString().trim().toLowerCase();
    switch (s) {
      case '0':
      case '월':
      case '월요일':
      case 'mon':
      case 'monday':
        return 0;
      case '1':
      case '화':
      case '화요일':
      case 'tue':
      case 'tuesday':
        return 1;
      case '2':
      case '수':
      case '수요일':
      case 'wed':
      case 'wednesday':
        return 2;
      case '3':
      case '목':
      case '목요일':
      case 'thu':
      case 'thursday':
        return 3;
      case '4':
      case '금':
      case '금요일':
      case 'fri':
      case 'friday':
        return 4;
      default:
        return null;
    }
  }

  List<_TimetableEntry> _parseDayRow(List<dynamic> rawPeriods) {
    final entries = List<_TimetableEntry>.filled(
      _maxPeriods,
      const _TimetableEntry(subject: '', teacher: ''),
    );
    var hasExplicitPeriod = false;
    for (final item in rawPeriods) {
      if (item is Map && item['period'] is num) {
        hasExplicitPeriod = true;
        break;
      }
    }
    for (var i = 0; i < rawPeriods.length; i++) {
      final item = rawPeriods[i];
      if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        final pIdx = hasExplicitPeriod
            ? ((map['period'] as num?)?.toInt() ?? (i + 1)) - 1
            : i;
        if (pIdx >= 0 && pIdx < _maxPeriods) {
          entries[pIdx] = _TimetableEntry.fromJson(map);
        }
      } else if (item is String && i < _maxPeriods) {
        entries[i] = _TimetableEntry(subject: item.trim(), teacher: '');
      }
    }
    return entries;
  }

  List<List<_TimetableEntry>>? _parseWeeklyGrid(Map<String, dynamic> res) {
    final rawWeek =
        res['days'] ?? res['week'] ?? res['weekly'] ?? res['grid'] ?? res['timetable'];

    if (rawWeek is List && rawWeek.isNotEmpty) {
      if (rawWeek.length >= 5 && rawWeek.first is List) {
        final parsed = <List<_TimetableEntry>>[];
        for (var d = 0; d < 5; d++) {
          final dayRaw = rawWeek[d];
          if (dayRaw is List) {
            parsed.add(_parseDayRow(dayRaw));
          } else {
            parsed.add(
              List<_TimetableEntry>.filled(
                _maxPeriods,
                const _TimetableEntry(subject: '', teacher: ''),
              ),
            );
          }
        }
        return parsed;
      }
    } else if (rawWeek is Map && rawWeek.isNotEmpty) {
      final parsed = List<List<_TimetableEntry>>.generate(
        5,
        (d) => List<_TimetableEntry>.from(_grid[d]),
      );
      var matchedAny = false;
      rawWeek.forEach((key, value) {
        final dayIdx = _parseDayIndex(key);
        if (dayIdx != null && value is List) {
          parsed[dayIdx] = _parseDayRow(value);
          matchedAny = true;
        }
      });
      if (matchedAny) return parsed;
    }

    if (res['periods'] is List) {
      final periods = res['periods'] as List;
      if (periods.isEmpty) return null;

      final hasDayField = periods.any(
        (item) =>
            item is Map &&
            (item.containsKey('day') ||
                item.containsKey('dayIndex') ||
                item.containsKey('weekday')),
      );

      final parsed = List<List<_TimetableEntry>>.generate(
        5,
        (d) => List<_TimetableEntry>.from(_grid[d]),
      );

      if (hasDayField) {
        final clearedDays = <int>{};
        for (final item in periods) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            final dayIdx = _parseDayIndex(
              map['dayIndex'] ?? map['day'] ?? map['weekday'],
            );
            final pNum = (map['period'] as num?)?.toInt();
            if (dayIdx != null &&
                pNum != null &&
                pNum >= 1 &&
                pNum <= _maxPeriods) {
              if (clearedDays.add(dayIdx)) {
                parsed[dayIdx] = List<_TimetableEntry>.filled(
                  _maxPeriods,
                  const _TimetableEntry(subject: '', teacher: ''),
                );
              }
              parsed[dayIdx][pNum - 1] = _TimetableEntry.fromJson(map);
            }
          }
        }
        if (clearedDays.isNotEmpty) return parsed;
      } else {
        final targetDayIdx =
            (_now.weekday >= 1 && _now.weekday <= 5) ? _now.weekday - 1 : 0;
        final updatedDay = List<_TimetableEntry>.from(_grid[targetDayIdx]);
        var updatedAny = false;
        for (var i = 0; i < periods.length; i++) {
          final item = periods[i];
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            final pNum = (map['period'] as num?)?.toInt() ?? (i + 1);
            if (pNum >= 1 && pNum <= _maxPeriods) {
              updatedDay[pNum - 1] = _TimetableEntry.fromJson(map);
              updatedAny = true;
            }
          }
        }
        if (updatedAny) {
          parsed[targetDayIdx] = updatedDay;
          return parsed;
        }
      }
    }

    return null;
  }

  String _formatOriginBadge(String originRaw) {
    final lower = originRaw.toLowerCase();
    if (lower.contains('comcigan')) return '컴시간 LIVE';
    if (lower.contains('neis') && !lower.contains('fallback')) return 'NEIS LIVE';
    if (lower.contains('cache')) return '캐시 동기화';
    if (lower == 'fallback' || lower == 'default') return '기본 시간표';
    if (lower.isEmpty) return 'LIVE 동기화';
    return 'LIVE 동기화';
  }

  Future<void> _refreshFromNeis({bool showToast = true}) async {
    if (_isRefreshing) return;
    setState(() {
      _isRefreshing = true;
    });

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-neis',
        'getTimetable',
        {'mode': widget.mode},
      );

      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        final originRaw = (map['origin'] ?? map['source'] ?? '').toString();
        final isFallback = originRaw.toLowerCase() == 'fallback' ||
            originRaw.toLowerCase() == 'default';
        final parsedGrid = _parseWeeklyGrid(map);

        if (parsedGrid != null && mounted) {
          if (isFallback && _hasPersistedGrid && !showToast) {
            return;
          }

          final badge = _formatOriginBadge(originRaw);
          setState(() {
            _grid = parsedGrid;
            _sourceBadge = badge;
          });

          if (!isFallback || !_hasPersistedGrid) {
            await _persistGrid(origin: badge);
            _hasPersistedGrid = true;
          }

          if (showToast && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                backgroundColor: _kActiveEmerald,
                content: Text(
                  '실시간 시간표를 반영했습니다 ($badge)',
                  style: const TextStyle(
                    color: _kAccentCyan,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            );
          }
        }
      }
    } catch (e) {
      if (mounted && showToast) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: _kAccentAmber,
            content: Text(
              '시간표 새로고침 실패: $e',
              style: const TextStyle(
                color: _kBgDark,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshing = false;
        });
      }
    }
  }

  int? _currentPeriodNumber() {
    if (_now.weekday < 1 || _now.weekday > 5) return null;
    final mins = _now.hour * 60 + _now.minute;
    for (var i = 0; i < _kPeriodTimes.length; i++) {
      final slot = _kPeriodTimes[i];
      if (mins >= slot.startMin && mins < slot.endMin) {
        return i + 1;
      }
    }
    return null;
  }

  int? _nextPeriodNumber() {
    if (_now.weekday < 1 || _now.weekday > 5) return null;
    final mins = _now.hour * 60 + _now.minute;
    for (var i = 0; i < _kPeriodTimes.length; i++) {
      if (mins < _kPeriodTimes[i].startMin) {
        return i + 1;
      }
    }
    return null;
  }

  double _currentPeriodProgress(int periodNum) {
    final slot = _kPeriodTimes[(periodNum - 1).clamp(0, _kPeriodTimes.length - 1)];
    final nowSec = _now.hour * 3600 + _now.minute * 60 + _now.second;
    final startSec = slot.startMin * 60;
    final endSec = slot.endMin * 60;
    if (endSec <= startSec) return 0.0;
    return ((nowSec - startSec) / (endSec - startSec)).clamp(0.0, 1.0);
  }

  String _currentPeriodCountdown(int periodNum) {
    final slot = _kPeriodTimes[(periodNum - 1).clamp(0, _kPeriodTimes.length - 1)];
    final nowSec = _now.hour * 3600 + _now.minute * 60 + _now.second;
    final rem = (slot.endMin * 60 - nowSec).clamp(0, 3600);
    final m = rem ~/ 60;
    final s = (rem % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _editCell(int dayIndex, int periodIndex) async {
    final existing = _grid[dayIndex][periodIndex];
    final subjectCtrl = TextEditingController(text: existing.subject);
    final teacherCtrl = TextEditingController(text: existing.teacher);

    final result = await showDialog<_TimetableEntry?>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: _kPanelEmerald,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.25)),
          ),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: _kAccentCyan.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${_weekdays[dayIndex]} ${periodIndex + 1}교시',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kAccentCyan,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  '수업 편집',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: subjectCtrl,
                autofocus: true,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  labelText: '과목명',
                  labelStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.65)),
                  hintText: '예: 수학, 정보, 영어',
                  hintStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                  filled: true,
                  fillColor: _kTileEmerald,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: teacherCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: _secondaryFieldLabel,
                  labelStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.65)),
                  hintText: widget.mode == 'teacher' ? '예: 2-3' : '예: 김교사',
                  hintStyle:
                      TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                  filled: true,
                  fillColor: _kTileEmerald,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(
                ctx,
                const _TimetableEntry(subject: '', teacher: ''),
              ),
              child: const Text(
                '비우기',
                style: TextStyle(
                  color: _kAccentAmber,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                '취소',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kAccentCyan,
                foregroundColor: _kBgDark,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => Navigator.pop(
                ctx,
                _TimetableEntry(
                  subject: subjectCtrl.text.trim(),
                  teacher: teacherCtrl.text.trim(),
                ),
              ),
              child: const Text(
                '저장',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        );
      },
    );

    subjectCtrl.dispose();
    teacherCtrl.dispose();

    if (result != null && mounted) {
      setState(() {
        _grid[dayIndex][periodIndex] = result;
        _sourceBadge = '사용자 편집';
        _hasPersistedGrid = true;
      });
      await _persistGrid(origin: '사용자 편집');
    }
  }

  @override
  Widget build(BuildContext context) {
    final todayIdx =
        (_now.weekday >= 1 && _now.weekday <= 5) ? _now.weekday - 1 : -1;
    final currentPeriod = _currentPeriodNumber();
    final nextPeriod = _nextPeriodNumber();

    return Scaffold(
      backgroundColor: _kBgDark,
      appBar: AppBar(
        backgroundColor: _kPanelEmerald,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          tooltip: '뒤로가기',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            height: 1,
            color: _kAccentCyan.withValues(alpha: 0.18),
          ),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BodockPluginLogo(
              moduleId: 'mod-timetable',
              size: 32,
              showBadge: false,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                'TimetableDock · $_modeTitle',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: BodockColors.textPrimary,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: _isRefreshing
                  ? null
                  : () => _refreshFromNeis(showToast: true),
              icon: _isRefreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _kAccentCyan,
                      ),
                    )
                  : const Icon(
                      Icons.refresh_rounded,
                      size: 18,
                      color: _kAccentCyan,
                    ),
              label: const Text(
                '실시간 새로고침',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _kAccentCyan,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: _kActiveEmerald.withValues(alpha: 0.65),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.45)),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned(
            top: -120,
            right: -100,
            child: IgnorePointer(
              child: Container(
                width: 320,
                height: 320,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      _kAccentTeal.withValues(alpha: 0.12),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: _kAccentCyan),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                        child: _buildHeroCard(
                          todayIdx: todayIdx,
                          currentPeriod: currentPeriod,
                          nextPeriod: nextPeriod,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _buildViewToolbar(),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: _showTodayPanel
                            ? _buildTodayVerticalPanel(
                                todayIdx: todayIdx,
                                currentPeriod: currentPeriod,
                                nextPeriod: nextPeriod,
                              )
                            : _buildTimetableGrid(
                                todayIdx: todayIdx,
                                currentPeriod: currentPeriod,
                              ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewToolbar() {
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: _kPanelEmerald,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _kAccentCyan.withValues(alpha: 0.18)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildViewToggleChip(
                selected: _showTodayPanel,
                icon: Icons.view_agenda_rounded,
                label: '오늘의 시간표',
                onTap: () {
                  if (!_showTodayPanel) {
                    setState(() {
                      _showTodayPanel = true;
                    });
                  }
                },
              ),
              const SizedBox(width: 4),
              _buildViewToggleChip(
                selected: !_showTodayPanel,
                icon: Icons.grid_view_rounded,
                label: '주간 (월~금)',
                onTap: () {
                  if (_showTodayPanel) {
                    setState(() {
                      _showTodayPanel = false;
                    });
                  }
                },
              ),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isRefreshing) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: _kAccentCyan.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _kAccentCyan.withValues(alpha: 0.35)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 11,
                      height: 11,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: _kAccentCyan,
                      ),
                    ),
                    SizedBox(width: 6),
                    Text(
                      '동기화 중',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _kAccentCyan,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _kActiveEmerald.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kAccentCyan.withValues(alpha: 0.45)),
              ),
              child: Text(
                _sourceBadge,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: _kAccentCyan,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildViewToggleChip({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? _kActiveEmerald : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: selected
                ? Border.all(color: _kAccentCyan.withValues(alpha: 0.6))
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? _kAccentCyan : Colors.white60,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: selected ? _kAccentCyan : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCard({
    required int todayIdx,
    required int? currentPeriod,
    required int? nextPeriod,
  }) {
    final schoolTitle = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : (widget.manager.schoolId.isNotEmpty
            ? widget.manager.schoolId
            : 'Boardest 스마트 교실');
    final gradeClassBadge =
        '${widget.manager.grade}학년 ${widget.manager.classNo}반';

    _TimetableEntry? currentEntry;
    if (todayIdx >= 0 && currentPeriod != null) {
      currentEntry = _grid[todayIdx][currentPeriod - 1];
    }

    _TimetableEntry? nextEntry;
    if (todayIdx >= 0 && nextPeriod != null) {
      nextEntry = _grid[todayIdx][nextPeriod - 1];
    }

    final currentSubjectText =
        (currentEntry != null && currentEntry.subject.isNotEmpty)
            ? '$currentPeriod교시 · ${currentEntry.subject}'
            : (todayIdx < 0 ? '주말 · 월요일 시간표 미리보기' : '현재 정규 수업 없음');
    final currentSubText =
        (currentEntry != null && currentEntry.subject.isNotEmpty)
            ? '${currentEntry.teacher.isNotEmpty ? '${currentEntry.teacher} · ' : ''}${_kPeriodTimes[currentPeriod! - 1].range}'
            : (todayIdx < 0
                ? '월~금 실시간 시간표를 확인하고 탭하여 편집하세요'
                : '쉬는 시간 · 점심 시간 또는 방과 후입니다');

    final nextSubjectText =
        (nextEntry != null && nextEntry.subject.isNotEmpty)
            ? '$nextPeriod교시 · ${nextEntry.subject}'
            : '다음 정규 수업 없음';
    final nextSubText = (nextEntry != null && nextEntry.subject.isNotEmpty)
        ? '${nextEntry.teacher.isNotEmpty ? '${nextEntry.teacher} · ' : ''}${_kPeriodTimes[nextPeriod! - 1].range}'
        : '오늘 남은 교시가 없습니다';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _kPanelEmerald,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: _kAccentCyan.withValues(alpha: 0.18),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.school_rounded, size: 18, color: _kAccentCyan),
                  const SizedBox(width: 8),
                  Text(
                    schoolTitle,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                children: [
                  if (widget.manager.schoolKind.isNotEmpty)
                    _buildPill(widget.manager.schoolKind, _kAccentTeal),
                  _buildPill(gradeClassBadge, _kAccentCyan),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              final nowBox = _buildLessonHeroBox(
                label: '지금 수업',
                title: currentSubjectText,
                subtitle: currentSubText,
                accent: _kAccentCyan,
                bgColor: _kActiveEmerald.withValues(alpha: 0.5),
                icon: Icons.play_circle_fill_rounded,
              );
              final nextBox = _buildLessonHeroBox(
                label: '다음 수업',
                title: nextSubjectText,
                subtitle: nextSubText,
                accent: _kAccentTeal,
                bgColor: _kTileEmerald,
                icon: Icons.skip_next_rounded,
              );

              if (narrow) {
                return Column(
                  children: [
                    nowBox,
                    const SizedBox(height: 10),
                    nextBox,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: nowBox),
                  const SizedBox(width: 12),
                  Expanded(child: nextBox),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Widget _buildLessonHeroBox({
    required String label,
    required String title,
    required String subtitle,
    required Color accent,
    required Color bgColor,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.65),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Verbatim Boardest `BstTodayTimetablePanel` emerald vertical period cards.
  Widget _buildTodayVerticalPanel({
    required int todayIdx,
    required int? currentPeriod,
    required int? nextPeriod,
  }) {
    final dayIdx = _selectedDayIdx.clamp(0, 4);
    final isViewingToday = dayIdx == todayIdx;
    final dayEntries = _grid[dayIdx];
    final nowMins = _now.hour * 60 + _now.minute;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _kPanelEmerald,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: _kAccentCyan.withValues(alpha: 0.16),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.4),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Panel header matching `BstTodayTimetablePanel`
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: _kAccentCyan.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.dashboard_rounded,
                        color: _kAccentCyan,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              'Boardest',
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.3,
                              ),
                            ),
                            SizedBox(width: 5),
                            Text(
                              'by Jiwho',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: _kAccentCyan,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          isViewingToday
                              ? '오늘의 시간표 (${_weekdays[dayIdx]}요일)'
                              : (todayIdx < 0 && dayIdx == 0
                                  ? '월요일 시간표'
                                  : '${_weekdays[dayIdx]}요일 시간표'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(5, (idx) {
                    final selected = idx == dayIdx;
                    final isToday = idx == todayIdx;
                    return Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Material(
                        color: selected
                            ? _kAccentCyan
                            : (isToday
                                ? _kActiveEmerald
                                : _kTileEmerald),
                        borderRadius: BorderRadius.circular(9),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(9),
                          onTap: () {
                            setState(() {
                              _selectedDayIdx = idx;
                            });
                          },
                          child: Container(
                            width: 34,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: selected
                                    ? _kAccentCyan
                                    : (isToday
                                        ? _kAccentCyan.withValues(alpha: 0.55)
                                        : _kAccentTeal.withValues(alpha: 0.3)),
                              ),
                            ),
                            child: Text(
                              _weekdays[idx],
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: selected
                                    ? _kBgDark
                                    : (isToday ? _kAccentCyan : Colors.white70),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
            const SizedBox(height: 12),
            ...List.generate(_maxPeriods, (periodIdx) {
              final periodNum = periodIdx + 1;
              final entry = dayEntries[periodIdx];
              final slot = _kPeriodTimes[periodIdx];
              final isNow = isViewingToday && currentPeriod == periodNum;
              final isNext =
                  isViewingToday && currentPeriod == null && nextPeriod == periodNum;
              final isPast = isViewingToday && nowMins >= slot.endMin;
              final isEmpty = entry.subject.isEmpty;

              return Padding(
                padding: EdgeInsets.only(
                  bottom: periodIdx == _maxPeriods - 1 ? 0 : 9,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _editCell(dayIdx, periodIdx),
                    child: Container(
                      decoration: BoxDecoration(
                        color: isNow
                            ? _kActiveEmerald
                            : (isNext
                                ? _kNextEmerald
                                : _kTileEmerald.withValues(
                                    alpha: isPast ? 0.55 : 1.0,
                                  )),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isNow
                              ? _kAccentCyan
                              : (isNext
                                  ? _kAccentTeal.withValues(alpha: 0.75)
                                  : _kAccentTeal.withValues(alpha: 0.32)),
                          width: isNow ? 2.0 : 1.2,
                        ),
                        boxShadow: isNow
                            ? [
                                BoxShadow(
                                  color: _kAccentCyan.withValues(alpha: 0.35),
                                  blurRadius: 12,
                                  spreadRadius: 1,
                                ),
                              ]
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                      ),
                      child: Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                // Period badge pill (verbatim Boardest style)
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isNow
                                            ? _kAccentCyan
                                            : Colors.white12,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '$periodNum교시',
                                        style: TextStyle(
                                          color: isNow
                                              ? Colors.black
                                              : Colors.white70,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      slot.range,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: Colors.white.withValues(
                                          alpha: isPast ? 0.35 : 0.55,
                                        ),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: isEmpty
                                      ? Text(
                                          '수업 없음 (탭하여 입력)',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white
                                                .withValues(alpha: 0.28),
                                          ),
                                        )
                                      : Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                entry.subject,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 19,
                                                  fontWeight: FontWeight.w900,
                                                  color: entry.isChanged
                                                      ? _kAccentCoral
                                                      : (isNow
                                                          ? _kAccentCyan
                                                          : (isPast
                                                              ? Colors.white60
                                                              : Colors.white)),
                                                ),
                                              ),
                                            ),
                                            if (entry.teacher.isNotEmpty) ...[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 3,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: (isNow
                                                          ? _kAccentCyan
                                                          : _kAccentTeal)
                                                      .withValues(alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(7),
                                                ),
                                                child: Text(
                                                  entry.teacher,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: isNow
                                                        ? _kAccentCyan
                                                        : _kAccentMint,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                ),
                                const SizedBox(width: 8),
                                if (isNow)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          _kAccentCyan.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: _kAccentCyan,
                                        width: 0.9,
                                      ),
                                    ),
                                    child: Text(
                                      '${_currentPeriodCountdown(periodNum)} 남음',
                                      style: const TextStyle(
                                        color: _kAccentCyan,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  )
                                else if (isNext)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          _kAccentTeal.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      '다음 수업',
                                      style: TextStyle(
                                        color: _kAccentMint,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  )
                                else if (isPast)
                                  Text(
                                    '종료',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color:
                                          Colors.white.withValues(alpha: 0.35),
                                    ),
                                  )
                                else
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 16,
                                    color: Colors.white.withValues(alpha: 0.3),
                                  ),
                              ],
                            ),
                          ),
                          if (isNow)
                            Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              child: ClipRRect(
                                borderRadius: const BorderRadius.only(
                                  bottomLeft: Radius.circular(14),
                                  bottomRight: Radius.circular(14),
                                ),
                                child: LinearProgressIndicator(
                                  value: _currentPeriodProgress(periodNum),
                                  minHeight: 3.5,
                                  backgroundColor: Colors.white12,
                                  valueColor: const AlwaysStoppedAnimation(
                                    _kAccentCyan,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildTimetableGrid({
    required int todayIdx,
    required int? currentPeriod,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final tableWidth =
            constraints.maxWidth > 620 ? constraints.maxWidth : 620.0;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              width: tableWidth - 32,
              decoration: BoxDecoration(
                color: _kPanelEmerald,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _kAccentCyan.withValues(alpha: 0.18),
                  width: 1.2,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Table(
                  border: TableBorder.all(
                    color: _kAccentTeal.withValues(alpha: 0.16),
                    width: 1,
                  ),
                  columnWidths: const {
                    0: FixedColumnWidth(68),
                    1: FlexColumnWidth(),
                    2: FlexColumnWidth(),
                    3: FlexColumnWidth(),
                    4: FlexColumnWidth(),
                    5: FlexColumnWidth(),
                  },
                  children: [
                    // Header row (Mon - Fri)
                    TableRow(
                      decoration: const BoxDecoration(color: _kTileEmerald),
                      children: [
                        const SizedBox(
                          height: 46,
                          child: Center(
                            child: Text(
                              '교시',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white60,
                              ),
                            ),
                          ),
                        ),
                        ...List.generate(5, (dayIdx) {
                          final isToday = dayIdx == todayIdx;
                          return Container(
                            height: 46,
                            color: isToday
                                ? _kActiveEmerald
                                : Colors.transparent,
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${_weekdays[dayIdx]}요일',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: isToday
                                          ? _kAccentCyan
                                          : Colors.white,
                                    ),
                                  ),
                                  if (isToday) ...[
                                    const SizedBox(width: 5),
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: _kAccentCyan,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ),

                    // Period rows 1..7
                    ...List.generate(_maxPeriods, (periodIdx) {
                      final periodNum = periodIdx + 1;
                      final isCurrentRow = currentPeriod == periodNum;

                      return TableRow(
                        children: [
                          Container(
                            height: 76,
                            color: isCurrentRow
                                ? _kActiveEmerald.withValues(alpha: 0.65)
                                : _kPanelEmerald,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '$periodNum교시',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                    color: isCurrentRow
                                        ? _kAccentCyan
                                        : _kAccentTeal,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _kPeriodTimes[periodIdx].range.split('~').first,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.white.withValues(alpha: 0.5),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ...List.generate(5, (dayIdx) {
                            final entry = _grid[dayIdx][periodIdx];
                            final isCurrentCell =
                                dayIdx == todayIdx && isCurrentRow;
                            final isTodayCol = dayIdx == todayIdx;
                            final isEmpty = entry.subject.isEmpty;

                            return Material(
                              color: isCurrentCell
                                  ? _kActiveEmerald
                                  : (isTodayCol
                                      ? _kNextEmerald.withValues(alpha: 0.55)
                                      : Colors.transparent),
                              child: InkWell(
                                onTap: () => _editCell(dayIdx, periodIdx),
                                child: Container(
                                  height: 76,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 6,
                                  ),
                                  decoration: isCurrentCell
                                      ? BoxDecoration(
                                          border: Border.all(
                                            color: _kAccentCyan,
                                            width: 1.8,
                                          ),
                                        )
                                      : null,
                                  child: isEmpty
                                      ? Center(
                                          child: Text(
                                            '-',
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.2),
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        )
                                      : Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              entry.subject,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w900,
                                                color: entry.isChanged
                                                    ? _kAccentCoral
                                                    : (isCurrentCell
                                                        ? _kAccentCyan
                                                        : Colors.white),
                                              ),
                                            ),
                                            if (entry.teacher.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                entry.teacher,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: isCurrentCell
                                                      ? _kAccentMint
                                                      : _kAccentTeal,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                ),
                              ),
                            );
                          }),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
