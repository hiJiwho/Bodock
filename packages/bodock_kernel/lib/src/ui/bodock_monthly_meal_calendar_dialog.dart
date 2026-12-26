import 'dart:async';

import 'package:flutter/material.dart';

import '../services/bodock_error_sanitizer.dart';
import '../services/meal_dish_parser.dart';
import '../theme/bodock_design_system.dart';

/// One day of school meal data rendered inside
/// [BodockMonthlyMealCalendarDialog].
class BodockMonthMealDay {
  const BodockMonthMealDay({
    required this.ymd,
    required this.mealType,
    required this.calories,
    required this.dishes,
  });

  final String ymd;
  final String mealType;
  final String calories;
  final List<BodockParsedDish> dishes;

  bool get hasDishes => dishes.isNotEmpty;

  bool containsAllergy(int code) =>
      dishes.any((dish) => dish.allergyCodes.contains(code));
}

bool _looksLikeRawJsonDish(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  final isObject = trimmed.startsWith('{') && trimmed.endsWith('}');
  final isArray = trimmed.startsWith('[') && trimmed.endsWith(']');
  return isObject || isArray;
}

/// Parses the payload returned by `sys-neis` `getMonthMeals` into a map of
/// day-of-month -> [BodockMonthMealDay].
///
/// Supports both the `meals` (`ymd` keyed map) and sorted `days` list shapes
/// so cached or legacy payloads keep rendering. Entries for other months,
/// malformed dates, and raw JSON dish strings are discarded.
Map<int, BodockMonthMealDay> bodockParseMonthMealDays(
  Map<String, dynamic> payload, {
  required int year,
  required int month,
}) {
  final byYmd = <String, Map<String, dynamic>>{};

  final rawMeals = payload['meals'];
  if (rawMeals is Map) {
    rawMeals.forEach((key, value) {
      if (value is Map) {
        final map = Map<String, dynamic>.from(value);
        final ymdField = map['ymd']?.toString().trim() ?? '';
        final ymd = ymdField.isNotEmpty ? ymdField : key.toString().trim();
        if (ymd.length == 8) {
          byYmd[ymd] = map;
        }
      }
    });
  }

  final rawDays = payload['days'];
  if (rawDays is List) {
    for (final entry in rawDays) {
      if (entry is Map) {
        final map = Map<String, dynamic>.from(entry);
        final ymd = map['ymd']?.toString().trim() ?? '';
        if (ymd.length == 8) {
          byYmd.putIfAbsent(ymd, () => map);
        }
      }
    }
  }

  final prefix = '$year${month.toString().padLeft(2, '0')}';
  final maxDayInMonth = DateTime(year, month + 1, 0).day;
  final result = <int, BodockMonthMealDay>{};
  for (final entry in byYmd.entries) {
    final ymd = entry.key;
    if (!ymd.startsWith(prefix)) continue;
    final dayNum = int.tryParse(ymd.substring(6, 8));
    if (dayNum == null || dayNum < 1 || dayNum > maxDayInMonth) continue;

    final rawDishes = entry.value['dishes'];
    final parsedDishes = rawDishes is List
        ? BodockMealDishParser.parseList(rawDishes)
            .where(
              (dish) =>
                  !_looksLikeRawJsonDish(dish.raw) &&
                  !_looksLikeRawJsonDish(dish.name),
            )
            .toList()
        : const <BodockParsedDish>[];

    final rawMealType = entry.value['mealType']?.toString().trim() ?? '';
    final rawCalories = entry.value['calories']?.toString().trim() ?? '';
    result[dayNum] = BodockMonthMealDay(
      ymd: ymd,
      mealType: _looksLikeRawJsonDish(rawMealType) ? '' : rawMealType,
      calories: _looksLikeRawJsonDish(rawCalories) ? '' : rawCalories,
      dishes: parsedDishes,
    );
  }
  return result;
}

/// Monthly school meal calendar dialog for EatDock.
///
/// Opens from the EatDock header ("월간 달력") and reads month data through
/// [onFetchMonth] (wired to `BodockModuleManager.fetchMonthMeals` /
/// `sys-neis.getMonthMeals`). Uses the active Bo-dock surface tokens, supports
/// month navigation, a statutory 19-allergen highlight filter, and a per-day
/// detail bottom sheet.
class BodockMonthlyMealCalendarDialog extends StatefulWidget {
  const BodockMonthlyMealCalendarDialog({
    super.key,
    required this.initialDate,
    required this.onFetchMonth,
    this.today,
    this.schoolName = '',
  });

  /// Year/month shown when the dialog opens (also defaults [today]).
  final DateTime initialDate;

  /// Fixed "today" override (tests / deterministic `nowIso`); defaults to
  /// [initialDate] when omitted.
  final DateTime? today;

  final String schoolName;

  /// Loads `getMonthMeals` payload for the requested calendar month.
  final Future<Map<String, dynamic>> Function(int year, int month) onFetchMonth;

  static Future<void> show(
    BuildContext context, {
    required DateTime initialDate,
    required Future<Map<String, dynamic>> Function(int year, int month)
        onFetchMonth,
    DateTime? today,
    String schoolName = '',
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => BodockMonthlyMealCalendarDialog(
        initialDate: initialDate,
        today: today,
        schoolName: schoolName,
        onFetchMonth: onFetchMonth,
      ),
    );
  }

  @override
  State<BodockMonthlyMealCalendarDialog> createState() =>
      _BodockMonthlyMealCalendarDialogState();
}

class _BodockMonthlyMealCalendarDialogState
    extends State<BodockMonthlyMealCalendarDialog> {
  static const List<String> _weekdays = <String>[
    '일',
    '월',
    '화',
    '수',
    '목',
    '금',
    '토',
  ];

  late int _year;
  late int _month;
  bool _loading = true;
  String? _error;
  Map<int, BodockMonthMealDay> _days = const <int, BodockMonthMealDay>{};
  final Map<String, Map<int, BodockMonthMealDay>> _monthCache =
      <String, Map<int, BodockMonthMealDay>>{};
  int? _allergyFilter;
  int _fetchSeq = 0;

  DateTime get _today => widget.today ?? widget.initialDate;

  @override
  void initState() {
    super.initState();
    _year = widget.initialDate.year;
    _month = widget.initialDate.month;
    unawaited(_fetchMonthFromApi(_year, _month));
  }

  static bool _isFailurePayload(
    Map<String, dynamic> payload,
    Map<int, BodockMonthMealDay> parsed,
  ) {
    if (payload.isEmpty) return true;
    if (payload['ok'] == false) return true;
    if (payload['stub'] == true || payload['isStub'] == true) return true;
    final rawError = payload['error']?.toString().trim() ?? '';
    if (rawError.isNotEmpty) return true;
    final origin = (payload['origin'] ?? '').toString().trim().toLowerCase();
    if (origin == 'stub' || origin == 'mock' || origin == 'placeholder') {
      return true;
    }
    if (parsed.isEmpty && (origin == 'offline' || origin == 'error')) {
      return true;
    }
    return false;
  }

  static String _friendlyErrorMessage(Map<String, dynamic> payload) {
    final raw = payload['error']?.toString().trim() ?? '';
    final lower = raw.toLowerCase();
    final looksTechnical = lower.contains('exception') ||
        lower.contains('error:') ||
        lower.contains('http://') ||
        lower.contains('https://');
    if (raw.isNotEmpty &&
        raw.length <= 120 &&
        !_looksLikeRawJsonDish(raw) &&
        !looksTechnical) {
      return raw;
    }
    return '월간 급식 정보를 불러오지 못했습니다.';
  }

  Future<void> _fetchMonthFromApi(int year, int month) async {
    final seq = ++_fetchSeq;
    try {
      final payload = await widget.onFetchMonth(year, month);
      if (!mounted || seq != _fetchSeq) return;
      final parsed = bodockParseMonthMealDays(
        payload,
        year: year,
        month: month,
      );
      if (_isFailurePayload(payload, parsed)) {
        final message = _friendlyErrorMessage(payload);
        setState(() {
          if (_year == year && _month == month) {
            _days = const <int, BodockMonthMealDay>{};
            _loading = false;
            _error = message;
          }
        });
        return;
      }
      _monthCache['$year-$month'] = parsed;
      setState(() {
        if (_year == year && _month == month) {
          _days = parsed;
          _loading = false;
          _error = null;
        }
      });
    } catch (e) {
      debugPrint(
        '[BodockMonthlyMealCalendarDialog] month fetch failed ($year-$month): ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (!mounted || seq != _fetchSeq) return;
      setState(() {
        if (_year == year && _month == month) {
          _days = const <int, BodockMonthMealDay>{};
          _loading = false;
          _error = '월간 급식 정보를 불러오지 못했습니다.';
        }
      });
    }
  }

  void _changeMonth(int year, int month) {
    final cached = _monthCache['$year-$month'];
    setState(() {
      _year = year;
      _month = month;
      if (cached != null) {
        _days = cached;
        _loading = false;
        _error = null;
      } else {
        _days = const <int, BodockMonthMealDay>{};
        _loading = true;
        _error = null;
      }
    });
    if (cached != null) {
      _fetchSeq++;
    } else {
      unawaited(_fetchMonthFromApi(year, month));
    }
  }

  void _goPrevMonth() {
    final year = _month == 1 ? _year - 1 : _year;
    final month = _month == 1 ? 12 : _month - 1;
    _changeMonth(year, month);
  }

  void _goNextMonth() {
    final year = _month == 12 ? _year + 1 : _year;
    final month = _month == 12 ? 1 : _month + 1;
    _changeMonth(year, month);
  }

  void _goToday() {
    final today = _today;
    if (_year == today.year && _month == today.month) return;
    _changeMonth(today.year, today.month);
  }

  void _retry() {
    setState(() {
      _loading = true;
      _error = null;
      _days = const <int, BodockMonthMealDay>{};
    });
    unawaited(_fetchMonthFromApi(_year, _month));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 640;
    final school = widget.schoolName.trim();
    final title = school.isNotEmpty ? '$school 월간 급식 달력' : '월간 급식 달력';

    return Theme(
      data: bodockThemeData(),
      child: Dialog(
        key: const Key('bodock_month_calendar_dialog'),
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 24,
          vertical: compact ? 12 : 20,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 1050,
            maxHeight: size.height * (compact ? 0.92 : 0.88),
          ),
          child: Container(
            decoration: BoxDecoration(
              color: BodockSurfaceTokens.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: BodockSurfaceTokens.accent.withValues(alpha: 0.3),
                width: 1.2,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x99000000),
                  blurRadius: 30,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _buildHeader(context, title, compact),
                _buildAllergyFilterBar(),
                _buildWeekdayHeader(),
                Expanded(child: _buildCalendarArea(compact)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, String title, bool compact) {
    final navControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const Key('bodock_month_calendar_refresh'),
          tooltip: '새로고침',
          onPressed: _loading ? null : _retry,
          icon: const Icon(
            Icons.refresh_rounded,
            color: BodockSurfaceTokens.textPrimary,
            size: 20,
          ),
        ),
        IconButton(
          key: const Key('bodock_month_calendar_prev_month'),
          tooltip: '이전 달',
          onPressed: _goPrevMonth,
          icon: const Icon(
            Icons.chevron_left_rounded,
            color: BodockSurfaceTokens.textPrimary,
            size: 26,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: BodockSurfaceTokens.accent.withValues(alpha: 0.35),
            ),
          ),
          child: Text(
            '$_year년 $_month월',
            key: const Key('bodock_month_calendar_month_label'),
            style: const TextStyle(
              color: BodockSurfaceTokens.accent,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        IconButton(
          key: const Key('bodock_month_calendar_next_month'),
          tooltip: '다음 달',
          onPressed: _goNextMonth,
          icon: const Icon(
            Icons.chevron_right_rounded,
            color: BodockSurfaceTokens.textPrimary,
            size: 26,
          ),
        ),
        TextButton(
          key: const Key('bodock_month_calendar_today_button'),
          onPressed: _goToday,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 10),
          ),
          child: const Text(
            '이번 달',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );

    final titleRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.calendar_month_rounded,
          color: BodockSurfaceTokens.accent,
          size: 22,
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: BodockSurfaceTokens.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );

    final closeButton = IconButton(
      key: const Key('bodock_month_calendar_close'),
      tooltip: '닫기',
      onPressed: () => Navigator.of(context).pop(),
      icon: const Icon(
        Icons.close_rounded,
        color: BodockSurfaceTokens.textSecondary,
        size: 22,
      ),
    );

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 18,
        vertical: compact ? 8 : 12,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        border: Border(
          bottom: BorderSide(color: BodockSurfaceTokens.outline),
        ),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: titleRow),
                    closeButton,
                  ],
                ),
                const SizedBox(height: 2),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: navControls,
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: titleRow),
                navControls,
                closeButton,
              ],
            ),
    );
  }

  Widget _buildAllergyFilterBar() {
    final entries = BodockAllergenCatalog.names.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.015),
        border: Border(
          bottom: BorderSide(
            color: BodockSurfaceTokens.outline.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const Text(
              '알레르기 강조',
              style: TextStyle(
                fontSize: 11.5,
                color: BodockSurfaceTokens.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 8),
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  key: Key('bodock_month_calendar_allergy_${entry.key}'),
                  label: Text(
                    '${entry.value}(${entry.key})',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: _allergyFilter == entry.key
                          ? BodockSurfaceTokens.onAccent
                          : BodockSurfaceTokens.textPrimary,
                    ),
                  ),
                  selected: _allergyFilter == entry.key,
                  selectedColor: BodockSurfaceTokens.warning,
                  backgroundColor: Colors.white.withValues(alpha: 0.05),
                  side: BorderSide(
                    color: _allergyFilter == entry.key
                        ? BodockSurfaceTokens.warning
                        : BodockSurfaceTokens.outline,
                  ),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (selected) => setState(() {
                    _allergyFilter = selected ? entry.key : null;
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWeekdayHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      color: Colors.white.withValues(alpha: 0.03),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Text(
                _weekdays[i],
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: i == 0
                      ? BodockSurfaceTokens.danger
                      : (i == 6
                          ? BodockColors.primary
                          : BodockSurfaceTokens.textSecondary),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCalendarArea(bool compact) {
    if (_loading) {
      return const Center(
        key: Key('bodock_month_calendar_loading'),
        child: CircularProgressIndicator(strokeWidth: 2.5),
      );
    }
    if (_error != null) {
      return Center(
        key: const Key('bodock_month_calendar_error'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                size: 32,
                color: BodockSurfaceTokens.textSecondary,
              ),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: BodockSurfaceTokens.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('bodock_month_calendar_retry_button'),
                onPressed: _retry,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('다시 불러오기'),
              ),
            ],
          ),
        ),
      );
    }

    final firstWeekday = DateTime(_year, _month, 1).weekday % 7;
    final daysInMonth = DateTime(_year, _month + 1, 0).day;
    final totalCells = firstWeekday + daysInMonth;
    final rows = (totalCells / 7).ceil();
    final today = _today;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isCompactGrid = width < 540;
        final childAspectRatio = width >= 760
            ? 1.25
            : (width >= 540 ? 0.95 : 0.78);
        return Column(
          children: [
            Expanded(
              child: GridView.builder(
                key: const Key('bodock_month_calendar_grid'),
                padding: const EdgeInsets.all(8),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  childAspectRatio: childAspectRatio,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                ),
                itemCount: rows * 7,
                itemBuilder: (context, index) {
                  final dayNum = index - firstWeekday + 1;
                  if (dayNum < 1 || dayNum > daysInMonth) {
                    return const SizedBox.shrink();
                  }
                  return _buildDayCell(
                    context: context,
                    dayNum: dayNum,
                    compact: isCompactGrid,
                    today: today,
                  );
                },
              ),
            ),
            Padding(
              key: _days.isEmpty
                  ? const Key('bodock_month_calendar_empty')
                  : const Key('bodock_month_calendar_hint'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                _days.isEmpty
                    ? '$_month월에 등록된 급식 식단이 없습니다.'
                    : '날짜를 누르면 그날의 급식 상세를 볼 수 있습니다.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: BodockSurfaceTokens.textSecondary,
                  fontSize: 11.5,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDayCell({
    required BuildContext context,
    required int dayNum,
    required bool compact,
    required DateTime today,
  }) {
    final dayMeal = _days[dayNum];
    final hasMeal = dayMeal != null && dayMeal.hasDishes;
    final isToday =
        _year == today.year && _month == today.month && dayNum == today.day;
    final weekday = DateTime(_year, _month, dayNum).weekday % 7;
    final isSunday = weekday == 0;
    final isSaturday = weekday == 6;
    final isWeekend = isSunday || isSaturday;
    final filter = _allergyFilter;
    final allergyMatch =
        filter != null && dayMeal != null && dayMeal.containsAllergy(filter);

    final Color bgColor;
    if (allergyMatch) {
      bgColor = BodockSurfaceTokens.warning.withValues(alpha: 0.18);
    } else if (isToday) {
      bgColor = BodockSurfaceTokens.accent.withValues(alpha: 0.10);
    } else if (isWeekend) {
      bgColor = Colors.white.withValues(alpha: 0.015);
    } else {
      bgColor = Colors.white.withValues(alpha: 0.035);
    }

    final BorderSide borderSide;
    if (allergyMatch) {
      borderSide = const BorderSide(
        color: BodockSurfaceTokens.warning,
        width: 1.5,
      );
    } else if (isToday) {
      borderSide = const BorderSide(
        color: BodockSurfaceTokens.accent,
        width: 1.6,
      );
    } else {
      borderSide = BorderSide(
        color: BodockSurfaceTokens.outline.withValues(alpha: 0.7),
      );
    }

    final dayNumColor = isToday
        ? BodockSurfaceTokens.accent
        : (allergyMatch
            ? BodockSurfaceTokens.warning
            : (isSunday
                ? BodockSurfaceTokens.danger
                : (isSaturday
                    ? BodockColors.primary
                    : BodockSurfaceTokens.textPrimary)));

    return Material(
      key: Key('bodock_month_calendar_day_$dayNum'),
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: borderSide,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: hasMeal ? () => _showDayDetail(context, dayNum, dayMeal) : null,
        child: Padding(
          padding: EdgeInsets.all(compact ? 4 : 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '$dayNum',
                    style: TextStyle(
                      fontSize: compact ? 11 : 12,
                      fontWeight: (isToday || allergyMatch)
                          ? FontWeight.w900
                          : FontWeight.w700,
                      color: dayNumColor,
                    ),
                  ),
                  if (allergyMatch) ...[
                    const SizedBox(width: 3),
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 12,
                      color: BodockSurfaceTokens.warning,
                    ),
                  ],
                  const Spacer(),
                  if (isToday && !compact)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.accent,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        '오늘',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          color: BodockSurfaceTokens.onAccent,
                        ),
                      ),
                    )
                  else if (isToday && compact)
                    Container(
                      width: 5,
                      height: 5,
                      decoration: const BoxDecoration(
                        color: BodockSurfaceTokens.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  if (!isToday &&
                      !compact &&
                      hasMeal &&
                      dayMeal.calories.isNotEmpty)
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          _shortCalories(dayMeal.calories),
                          maxLines: 1,
                          softWrap: false,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            fontSize: 9.5,
                            color: BodockSurfaceTokens.textSecondary
                                .withValues(alpha: 0.85),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: compact ? 2 : 3),
              Expanded(
                child: hasMeal
                    ? (compact
                        ? Center(
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: allergyMatch
                                    ? BodockSurfaceTokens.warning
                                    : BodockSurfaceTokens.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                          )
                        : _buildDishPreview(dayMeal, isToday, filter))
                    : (isWeekend
                        ? const SizedBox.shrink()
                        : Center(
                            child: Text(
                              '급식 없음',
                              style: TextStyle(
                                fontSize: compact ? 8 : 10,
                                color: BodockSurfaceTokens.textSecondary
                                    .withValues(alpha: 0.72),
                              ),
                            ),
                          )),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _shortCalories(String calories) {
    final normalized = calories.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return '';
    return normalized.replaceAll(RegExp(r'\s*kcal', caseSensitive: false), ' kcal');
  }

  Widget _buildDishPreview(
    BodockMonthMealDay day,
    bool isToday,
    int? filter,
  ) {
    final count = day.dishes.length > 4 ? 4 : day.dishes.length;
    return ListView.builder(
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: count,
      itemBuilder: (_, index) {
        final dish = day.dishes[index];
        final match = filter != null && dish.allergyCodes.contains(filter);
        return Container(
          margin: const EdgeInsets.only(bottom: 1),
          padding: match
              ? const EdgeInsets.symmetric(horizontal: 3, vertical: 1)
              : EdgeInsets.zero,
          decoration: match
              ? BoxDecoration(
                  color: BodockSurfaceTokens.warning.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(3),
                )
              : null,
          child: Text(
            dish.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              height: 1.25,
              fontWeight: match ? FontWeight.w800 : FontWeight.w500,
              color: match
                  ? BodockSurfaceTokens.onAccent
                  : (isToday
                      ? BodockSurfaceTokens.textPrimary
                      : BodockSurfaceTokens.textSecondary),
            ),
          ),
        );
      },
    );
  }

  void _showDayDetail(
    BuildContext context,
    int dayNum,
    BodockMonthMealDay day,
  ) {
    final filter = _allergyFilter;
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: BodockSurfaceTokens.surface,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (sheetContext) {
          final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.72;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Padding(
                key: const Key('bodock_month_calendar_day_detail'),
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.restaurant_menu_rounded,
                          color: BodockSurfaceTokens.accent,
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$_month월 $dayNum일 급식 상세',
                            key: const Key(
                              'bodock_month_calendar_day_detail_title',
                            ),
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (day.calories.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: BodockSurfaceTokens.accent
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              day.calories,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (day.mealType.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        day.mealType,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final dish in day.dishes)
                              Builder(
                                builder: (_) {
                                  final match = filter != null &&
                                      dish.allergyCodes.contains(filter);
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 9,
                                    ),
                                    decoration: BoxDecoration(
                                      color: match
                                          ? BodockSurfaceTokens.warning
                                              .withValues(alpha: 0.18)
                                          : BodockSurfaceTokens.surfaceAlt,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: match
                                            ? BodockSurfaceTokens.warning
                                            : BodockSurfaceTokens.outline,
                                        width: match ? 1.5 : 1,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            dish.name,
                                            style: const TextStyle(
                                              color: BodockSurfaceTokens
                                                  .textPrimary,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        if (dish.hasAllergens)
                                          Flexible(
                                            child: Text(
                                              dish.allergyCodes
                                                  .map(
                                                    (code) =>
                                                        BodockAllergenCatalog
                                                            .nameOf(code) ??
                                                        '$code',
                                                  )
                                                  .join(', '),
                                              textAlign: TextAlign.end,
                                              style: const TextStyle(
                                                color: BodockSurfaceTokens
                                                    .textSecondary,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        key: const Key(
                          'bodock_month_calendar_day_detail_close',
                        ),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        child: const Text('닫기'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
