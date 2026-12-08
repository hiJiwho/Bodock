import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../services/teacher_parity_service.dart';
import '../theme/bodock_design_system.dart';

/// Boardest Dark Slate / Emerald Glassmorphism Palette
const Color _kBgDark = BodockColors.background;
const Color _kPanelEmerald = BodockColors.surface;
const Color _kMealCardBg = BodockColors.card;
const Color _kTileEmerald = BodockColors.elevated;
const Color _kActiveEmerald = Color(0xFF1D3566);
const Color _kAccentCyan = BodockColors.cyan;
const Color _kAccentTeal = BodockColors.primary;
const Color _kAccentAmber = BodockColors.warning;
const Color _kAccentHighlight = Color(0xFFFBBF24);
const Color _kAccentOrange = BodockColors.orange;

const String _kAllergyKvNamespace = 'mod-meal';
const String _kAllergyKvKey = 'selected_allergies_v1';

const Map<int, String> _kAllergyFilterChips = {
  1: '1.난류',
  2: '2.우유',
  3: '3.메밀',
  4: '4.땅콩',
  5: '5.대두',
  6: '6.밀',
  7: '7.고등어',
  8: '8.게',
  9: '9.새우',
  10: '10.돼지고기',
  11: '11.복숭아',
  12: '12.토마토',
  13: '13.아황산류',
  14: '14.호두',
  15: '15.닭고기',
  16: '16.쇠고기',
  17: '17.오징어',
  18: '18.조개류',
  19: '19.잣',
};

const Map<int, String> _kAllAllergyNames = {
  1: '난류',
  2: '우유',
  3: '메밀',
  4: '땅콩',
  5: '대두',
  6: '밀',
  7: '고등어',
  8: '게',
  9: '새우',
  10: '돼지고기',
  11: '복숭아',
  12: '토마토',
  13: '아황산류',
  14: '호두',
  15: '닭고기',
  16: '쇠고기',
  17: '오징어',
  18: '조개류',
  19: '잣',
};

class _ParsedDish {
  const _ParsedDish({
    required this.raw,
    required this.name,
    required this.allergyCodes,
  });

  final String raw;
  final String name;
  final List<int> allergyCodes;

  static final RegExp _allergyRegex = RegExp(r'\(([0-9.,\s]+)\)');

  factory _ParsedDish.parse(String raw) {
    final codes = <int>[];
    for (final match in _allergyRegex.allMatches(raw)) {
      final group = match.group(1) ?? '';
      for (final token in group.split(RegExp(r'[.,\s]+'))) {
        final numVal = int.tryParse(token.trim());
        if (numVal != null &&
            numVal >= 1 &&
            numVal <= 19 &&
            !codes.contains(numVal)) {
          codes.add(numVal);
        }
      }
    }
    final cleanName = raw.replaceAll(_allergyRegex, '').trim();
    return _ParsedDish(
      raw: raw,
      name: cleanName.isNotEmpty ? cleanName : raw,
      allergyCodes: codes,
    );
  }

  static List<int> parseAllergenToken(dynamic entry) {
    if (entry == null) return const [];
    if (entry is num) {
      final numVal = entry.toInt();
      return (numVal >= 1 && numVal <= 19) ? [numVal] : const [];
    }
    final text = entry.toString().trim();
    if (text.isEmpty) return const [];

    final directNum = int.tryParse(text);
    if (directNum != null) {
      return (directNum >= 1 && directNum <= 19) ? [directNum] : const [];
    }

    final found = <int>{};
    for (final match in RegExp(r'\d+').allMatches(text)) {
      final n = int.tryParse(match.group(0) ?? '');
      if (n != null && n >= 1 && n <= 19) {
        found.add(n);
      }
    }

    final normalized = text.replaceAll(RegExp(r'\s+'), '');
    if (normalized.contains('난류') ||
        normalized.contains('계란') ||
        normalized.contains('달걀')) {
      found.add(1);
    }
    if (normalized.contains('우유') || normalized.contains('유제품')) {
      found.add(2);
    }
    if (normalized.contains('메밀')) {
      found.add(3);
    }
    if (normalized.contains('땅콩')) {
      found.add(4);
    }
    if (normalized.contains('대두') ||
        (normalized.contains('콩') && !normalized.contains('땅콩'))) {
      found.add(5);
    }
    if (normalized.contains('글루텐') ||
        normalized == '밀' ||
        normalized.contains('밀가루') ||
        (normalized.contains('밀') && !normalized.contains('메밀'))) {
      found.add(6);
    }
    if (normalized.contains('고등어')) {
      found.add(7);
    }
    if (normalized.contains('갑각')) {
      found.addAll(const [8, 9]);
    }
    if (normalized == '게' ||
        normalized.contains('꽃게') ||
        normalized.contains('대게') ||
        normalized.contains('게살')) {
      found.add(8);
    }
    if (normalized.contains('새우')) {
      found.add(9);
    }
    if (normalized.contains('돼지') || normalized.contains('돈육')) {
      found.add(10);
    }
    if (normalized.contains('복숭아')) {
      found.add(11);
    }
    if (normalized.contains('토마토')) {
      found.add(12);
    }
    if (normalized.contains('아황산')) {
      found.add(13);
    }
    if (normalized.contains('호두')) {
      found.add(14);
    }
    if (normalized.contains('닭') || normalized.contains('계육')) {
      found.add(15);
    }
    if (normalized.contains('쇠고기') ||
        normalized.contains('소고기') ||
        normalized.contains('우육')) {
      found.add(16);
    }
    if (normalized.contains('오징어')) {
      found.add(17);
    }
    if (normalized.contains('조개') ||
        normalized.contains('굴') ||
        normalized.contains('전복') ||
        normalized.contains('홍합') ||
        normalized.contains('바지락')) {
      found.add(18);
    }
    if (normalized.contains('잣')) {
      found.add(19);
    }

    final sorted = found.toList()..sort();
    return sorted;
  }

  static _ParsedDish? fromDynamic(dynamic item) {
    if (item == null) return null;
    if (item is String) {
      final trimmed = item.trim();
      if (trimmed.isEmpty) return null;
      return _ParsedDish.parse(trimmed);
    }
    if (item is Map) {
      final map = Map<String, dynamic>.from(item);
      final rawText =
          (map['raw'] ?? map['name'] ?? map['dish'] ?? '').toString().trim();
      if (rawText.isEmpty) return null;
      final parsed = _ParsedDish.parse(rawText);
      final extraCodes = <int>[...parsed.allergyCodes];
      final rawAllergies = map['allergies'] ?? map['allergyCodes'];
      if (rawAllergies is List) {
        for (final entry in rawAllergies) {
          for (final code in parseAllergenToken(entry)) {
            if (!extraCodes.contains(code)) {
              extraCodes.add(code);
            }
          }
        }
      } else if (rawAllergies is String && rawAllergies.trim().isNotEmpty) {
        for (final token in rawAllergies.split(RegExp(r'[,/·\s]+'))) {
          for (final code in parseAllergenToken(token)) {
            if (!extraCodes.contains(code)) {
              extraCodes.add(code);
            }
          }
        }
      }
      extraCodes.sort();
      return _ParsedDish(
        raw: parsed.raw,
        name: parsed.name,
        allergyCodes: extraCodes,
      );
    }
    final text = item.toString().trim();
    if (text.isEmpty) return null;
    return _ParsedDish.parse(text);
  }

  String get allergySummary {
    if (allergyCodes.isEmpty) return '알레르기 해당 사항 없음 (안전)';
    return allergyCodes
        .map((c) => '$c.${_kAllAllergyNames[c] ?? '기타'}')
        .join(', ');
  }
}

class _MealDayData {
  const _MealDayData({
    required this.dateLabel,
    required this.calories,
    required this.dishes,
    required this.origin,
    this.dateKey = '',
    this.emptyMessage,
  });

  final String dateLabel;
  final String calories;
  final List<_ParsedDish> dishes;
  final String origin;
  final String dateKey;
  final String? emptyMessage;
}

/// Ported Boardest Dual Meal Card (`BstDualMealCard`) screen with automatic
/// live NEIS loading (Today + Tomorrow + Kcal + allergy badges + weekend/holiday
/// `dateLabel`), Allergy Filter Chips, and Live RTDB Meal Call Banner.
DateTime _kstNow() => DateTime.now().toUtc().add(const Duration(hours: 9));

class BoardestMealView extends StatefulWidget {
  const BoardestMealView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BoardestMealView> createState() => _BoardestMealViewState();
}

class _BoardestMealViewState extends State<BoardestMealView> {
  final Set<int> _selectedAllergies = {};
  final Set<String> _pinnedDishes = {};
  final Map<String, Map<String, int>> _votesByDate = {};
  final Set<String> _votedDishKeys = {};

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isLoadingCall = false;
  String _resolvedSchoolName = '';

  late _MealDayData _todayMeal;
  late _MealDayData _tomorrowMeal;

  Map<String, dynamic>? _latestMealCall;

  @override
  void initState() {
    super.initState();
    final now = _kstNow();
    _todayMeal = widget.manager.cachedTodayMeal != null
        ? _parseMealResponse(
            widget.manager.cachedTodayMeal,
            prefix: '오늘 점심',
            fallbackDate: now,
            fallbackData: _fallbackTodayMeal(now),
            isTomorrow: false,
          )
        : _fallbackTodayMeal(now);
    _tomorrowMeal = widget.manager.cachedTomorrowMeal != null
        ? _parseMealResponse(
            widget.manager.cachedTomorrowMeal,
            prefix: '내일 점심',
            fallbackDate: now.add(const Duration(days: 1)),
            fallbackData: _fallbackTomorrowMeal(now.add(const Duration(days: 1))),
            isTomorrow: true,
          )
        : _fallbackTomorrowMeal(now.add(const Duration(days: 1)));
    _loadAllData();
  }

  String _formatDateLabel(String prefix, DateTime d) {
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    return '$prefix (${d.month}/${d.day} ${weekdays[d.weekday - 1]})';
  }

  String _formatDateKey(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  DateTime? _tryParseYmd(String? ymd) {
    if (ymd == null) return null;
    final digits = ymd.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length != 8) return null;
    final year = int.tryParse(digits.substring(0, 4));
    final month = int.tryParse(digits.substring(4, 6));
    final day = int.tryParse(digits.substring(6, 8));
    if (year == null || month == null || day == null) return null;
    return DateTime(year, month, day);
  }

  String _normalizeCalories(dynamic rawCal, {required String fallback}) {
    final text = rawCal?.toString().trim() ?? '';
    if (text.isEmpty) return fallback;
    if (text.toLowerCase().contains('kcal')) return text;
    return '$text Kcal';
  }

  _MealDayData _fallbackTodayMeal(DateTime date) {
    return _MealDayData(
      dateLabel: _formatDateLabel('오늘 점심', date),
      dateKey: _formatDateKey(date),
      calories: '785.4 Kcal',
      origin: '기본 식단',
      dishes: const [
        '현미밥',
        '쇠고기미역국 (5.6.16)',
        '돈육김치볶음 (5.6.9.10)',
        '계란말이 (1)',
        '배추김치 (9)',
        '제철과일',
      ].map(_ParsedDish.parse).toList(),
    );
  }

  _MealDayData _fallbackTomorrowMeal(DateTime date) {
    return _MealDayData(
      dateLabel: _formatDateLabel('내일 점심', date),
      dateKey: _formatDateKey(date),
      calories: '742.0 Kcal',
      origin: '기본 식단',
      dishes: const [
        '기장밥',
        '어묵국 (1.5.6)',
        '치즈돈까스 (1.2.5.6.10)',
        '새우튀김샐러드 (1.5.6.9)',
        '깍두기 (9)',
        '요구르트 (2)',
      ].map(_ParsedDish.parse).toList(),
    );
  }

  _MealDayData _parseMealResponse(
    dynamic raw, {
    required String prefix,
    required DateTime fallbackDate,
    required _MealDayData fallbackData,
    required bool isTomorrow,
  }) {
    if (raw is! Map) return fallbackData;
    final map = Map<String, dynamic>.from(raw);

    final respSchool = map['schoolName']?.toString().trim() ?? '';
    if (respSchool.isNotEmpty) {
      _resolvedSchoolName = respSchool;
    }

    final originRaw =
        (map['origin'] ?? map['source'] ?? '').toString().toLowerCase();
    final isFallback = originRaw == 'fallback' || originRaw == 'default';
    final isLive =
        (originRaw.contains('neis') && !isFallback) || originRaw == 'live';
    final isCached = originRaw.contains('cache');

    final parsedDate =
        _tryParseYmd((map['ymd'] ?? map['date'])?.toString()) ?? fallbackDate;
    final serverDateLabel = map['dateLabel']?.toString().trim() ?? '';
    final dateLabel = serverDateLabel.isNotEmpty
        ? serverDateLabel
        : _formatDateLabel(prefix, parsedDate);

    final rawList = map['dishes'] ?? map['menu'] ?? map['items'];
    final dishes = <_ParsedDish>[];
    if (rawList is List) {
      for (final entry in rawList) {
        final parsed = _ParsedDish.fromDynamic(entry);
        if (parsed != null) dishes.add(parsed);
      }
    }

    if (isTomorrow && isFallback) {
      return _fallbackTomorrowMeal(parsedDate);
    }

    if (dishes.isEmpty) {
      if (isLive || isCached || originRaw == 'empty' || originRaw == 'none') {
        return _MealDayData(
          dateLabel: dateLabel,
          dateKey: _formatDateKey(parsedDate),
          calories: _normalizeCalories(
            map['calories'] ?? map['calInfo'] ?? map['kcal'],
            fallback: '- Kcal',
          ),
          dishes: const [],
          origin: isLive ? 'NEIS LIVE' : (isCached ? 'NEIS 캐시' : 'NEIS 미운영'),
          emptyMessage: map['message']?.toString().trim().isNotEmpty == true
              ? map['message'].toString().trim()
              : '등록된 급식 정보가 없습니다 (주말·휴일 또는 미운영)',
        );
      }
      return fallbackData;
    }

    final originBadge = isLive
        ? 'NEIS LIVE'
        : (isCached ? 'NEIS 캐시' : (isFallback ? '기본 식단' : 'NEIS'));

    return _MealDayData(
      dateLabel: dateLabel,
      dateKey: _formatDateKey(parsedDate),
      calories: _normalizeCalories(
        map['calories'] ?? map['calInfo'] ?? map['kcal'],
        fallback: isFallback ? fallbackData.calories : '열량 정보 없음',
      ),
      dishes: dishes,
      origin: originBadge,
    );
  }

  Future<void> _restoreSelectedAllergies() async {
    try {
      final saved = await widget.manager.syscalls.kvGet(
        _kAllergyKvNamespace,
        _kAllergyKvKey,
      );
      final restored = <int>{};
      final rawList = saved is List
          ? saved
          : (saved is Map && saved['codes'] is List
              ? saved['codes'] as List
              : null);
      if (rawList != null) {
        for (final item in rawList) {
          restored.addAll(_ParsedDish.parseAllergenToken(item));
        }
      }
      if (mounted && restored.isNotEmpty) {
        setState(() {
          _selectedAllergies
            ..clear()
            ..addAll(restored);
        });
      }
    } catch (_) {}
  }

  Future<void> _persistSelectedAllergies() async {
    final sorted = _selectedAllergies.toList()..sort();
    try {
      await widget.manager.syscalls.kvSet(
        _kAllergyKvNamespace,
        _kAllergyKvKey,
        sorted,
      );
    } catch (_) {}
  }

  Future<void> _loadMealVotes() async {
    final keys = <String>{
      if (_todayMeal.dateKey.isNotEmpty) _todayMeal.dateKey,
      if (_tomorrowMeal.dateKey.isNotEmpty) _tomorrowMeal.dateKey,
    };
    if (keys.isEmpty) return;
    final loaded = <String, Map<String, int>>{};
    for (final k in keys) {
      loaded[k] = await BodockMealVoteService.loadVotesForDate(k);
    }
    if (!mounted) return;
    setState(() {
      _votesByDate.addAll(loaded);
    });
  }

  Future<void> _voteForDish(String dateKey, String dishName) async {
    final effectiveKey = dateKey.isNotEmpty
        ? dateKey
        : _formatDateKey(_kstNow());
    final updated = await BodockMealVoteService.voteDish(
      dateKey: effectiveKey,
      dishName: dishName,
      schoolCode: widget.manager.schoolCode,
    );
    if (!mounted) return;
    setState(() {
      _votesByDate[effectiveKey] = updated;
      _votedDishKeys.add('$effectiveKey::$dishName');
    });
  }

  Future<void> _loadAllData() async {
    await Future.wait([
      _restoreSelectedAllergies(),
      _refreshMealsFromNeis(showToast: false),
      _refreshRtdbMealCall(),
    ]);
    await _loadMealVotes();
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _refreshMealsFromNeis({bool showToast = true}) async {
    if (_isRefreshing) return;
    setState(() {
      _isRefreshing = true;
    });

    final today = _kstNow();
    final tomorrow = today.add(const Duration(days: 1));

    try {
      final results = await Future.wait([
        widget.manager.syscalls.ipcCall('sys-neis', 'getMeal', {'offsetDays': 0}),
        widget.manager.syscalls.ipcCall('sys-neis', 'getMeal', {'offsetDays': 1}),
      ]);

      final todayRes = results[0];
      var tomorrowRes = results[1];

      // Weekend / holiday duplicate-day guard: if Today and Tomorrow resolved to
      // the same NEIS date (e.g. Saturday & Sunday both resolving to Monday),
      // advance offsetDays (2, 3, 4) so the two cards never show identical menus.
      final todayYmd =
          todayRes is Map ? (todayRes['ymd'] ?? todayRes['date'])?.toString().trim() ?? '' : '';
      var tomorrowYmd = tomorrowRes is Map
          ? (tomorrowRes['ymd'] ?? tomorrowRes['date'])?.toString().trim() ?? ''
          : '';
      if (todayYmd.isNotEmpty && tomorrowYmd == todayYmd) {
        for (final nextOffset in const [2, 3, 4]) {
          try {
            final candidate = await widget.manager.syscalls.ipcCall(
              'sys-neis',
              'getMeal',
              {'offsetDays': nextOffset},
            );
            final candidateYmd = candidate is Map
                ? (candidate['ymd'] ?? candidate['date'])?.toString().trim() ?? ''
                : '';
            if (candidateYmd.isNotEmpty && candidateYmd != todayYmd) {
              tomorrowRes = candidate;
              tomorrowYmd = candidateYmd;
              break;
            }
          } catch (_) {}
        }
      }

      if (mounted) {
        setState(() {
          _todayMeal = _parseMealResponse(
            todayRes,
            prefix: '오늘 점심',
            fallbackDate: today,
            fallbackData: _fallbackTodayMeal(today),
            isTomorrow: false,
          );
          _tomorrowMeal = _parseMealResponse(
            tomorrowRes,
            prefix: '내일 점심',
            fallbackDate: tomorrow,
            fallbackData: _fallbackTomorrowMeal(tomorrow),
            isTomorrow: true,
          );
        });

        if (showToast) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              backgroundColor: _kActiveEmerald,
              content: Text(
                'NEIS 급식 식단표를 새로고침했습니다 (${_todayMeal.origin})',
                style: const TextStyle(
                  color: _kAccentCyan,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted && showToast) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            backgroundColor: _kAccentAmber,
            content: Text(
              'NEIS 급식 새로고침 실패: $e',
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

  Future<void> _refreshRtdbMealCall() async {
    if (_isLoadingCall) return;
    setState(() {
      _isLoadingCall = true;
    });

    final schoolKey =
        widget.manager.schoolId.isNotEmpty ? widget.manager.schoolId : 'demo';

    try {
      final raw = await widget.manager.syscalls.ipcCall(
        'sys-rtdb',
        'get',
        {'path': 'meal_calls/$schoolKey/latest'},
      );
      if (mounted) {
        setState(() {
          _latestMealCall = raw is Map ? Map<String, dynamic>.from(raw) : null;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingCall = false;
        });
      }
    }
  }

  Future<void> _sendQuickMealCall() async {
    final targetClass = '${widget.manager.grade}-${widget.manager.classNo}';
    try {
      await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
        'targetClass': targetClass,
        'message': '$targetClass반 지금 급식실로 이동해 주세요!',
      });
      await _refreshRtdbMealCall();
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            backgroundColor: _kActiveEmerald,
            content: Text(
              'RTDB 급식 호출 전송 완료 ($targetClass반)',
              style: const TextStyle(
                color: _kAccentCyan,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
    } catch (_) {}
  }

  void _showDishDetailSheet(_ParsedDish dish) {
    final isPinned = _pinnedDishes.contains(dish.name);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF162032),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      dish.name,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white54),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: dish.allergyCodes.isNotEmpty
                        ? _kAccentOrange.withValues(alpha: 0.45)
                        : Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          dish.allergyCodes.isNotEmpty
                              ? Icons.warning_amber_rounded
                              : Icons.verified_rounded,
                          size: 16,
                          color: dish.allergyCodes.isNotEmpty
                              ? _kAccentOrange
                              : _kAccentCyan,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '알레르기 유발물질 정보',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: dish.allergyCodes.isNotEmpty
                                ? _kAccentOrange
                                : _kAccentCyan,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      dish.allergySummary,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: Color(0xFFE2E8F0),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    if (isPinned) {
                      _pinnedDishes.remove(dish.name);
                    } else {
                      _pinnedDishes.add(dish.name);
                    }
                  });
                  Navigator.pop(ctx);
                },
                icon: Icon(
                  isPinned
                      ? Icons.highlight_off_rounded
                      : Icons.border_color_rounded,
                  color: _kAccentCyan,
                ),
                label: Text(
                  isPinned ? '형광펜 해제' : '형광펜 표시',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: _kAccentCyan),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String get _displaySchoolName {
    if (widget.manager.schoolName.isNotEmpty) return widget.manager.schoolName;
    if (widget.manager.schoolId.isNotEmpty) return widget.manager.schoolId;
    if (_resolvedSchoolName.isNotEmpty) return _resolvedSchoolName;
    return 'Boardest 스마트 스쿨';
  }

  void _openMonthlyCalendarDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => _MonthlyMealCalendarDialog(
        manager: widget.manager,
        selectedAllergies: Set<int>.from(_selectedAllergies),
        schoolName: _displaySchoolName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final schoolTitle = _displaySchoolName;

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
              moduleId: 'mod-meal',
              size: 32,
              showBadge: false,
            ),
            const SizedBox(width: 10),
            const Text(
              'EatDock · 급식',
              style: TextStyle(
                fontSize: 17.5,
                fontWeight: FontWeight.w800,
                color: BodockColors.textPrimary,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _kActiveEmerald.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kAccentCyan.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.school_rounded,
                        size: 14, color: _kAccentCyan),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        schoolTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _openMonthlyCalendarDialog,
              style: TextButton.styleFrom(
                backgroundColor: _kActiveEmerald.withValues(alpha: 0.65),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: _kAccentTeal.withValues(alpha: 0.5)),
                ),
              ),
              child: const Text(
                '📆 월간 식단표',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              onPressed: _isRefreshing
                  ? null
                  : () {
                      _refreshMealsFromNeis(showToast: true);
                      _refreshRtdbMealCall();
                    },
              icon: _isRefreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _kAccentCyan,
                      ),
                    )
                  : const Icon(Icons.refresh_rounded,
                      size: 18, color: _kAccentCyan),
              label: const Text(
                'NEIS 새로고침',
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
                      _kAccentCyan.withValues(alpha: 0.09),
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
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildSchoolHeaderStrip(schoolTitle),
                        const SizedBox(height: 12),
                        _buildRtdbMealCallBanner(),
                        const SizedBox(height: 14),
                        _buildAllergyFilterBar(),
                        const SizedBox(height: 16),
                        // Verbatim Boardest `BstDualMealCard` dark slate/emerald container
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [_kMealCardBg, _kPanelEmerald],
                            ),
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
                              const Padding(
                                padding: EdgeInsets.only(bottom: 12),
                                child: Text(
                                  '🍱 급식 식단표 (메뉴 탭 시 알레르기 정보 & 형광펜)',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                              ),
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final isWide = constraints.maxWidth >= 700;
                                  if (isWide) {
                                    return Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: _buildMealDayCard(
                                            data: _todayMeal,
                                            accent: _kAccentCyan,
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: _buildMealDayCard(
                                            data: _tomorrowMeal,
                                            accent: _kAccentTeal,
                                          ),
                                        ),
                                      ],
                                    );
                                  }
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _buildMealDayCard(
                                        data: _todayMeal,
                                        accent: _kAccentCyan,
                                      ),
                                      const SizedBox(height: 14),
                                      _buildMealDayCard(
                                        data: _tomorrowMeal,
                                        accent: _kAccentTeal,
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSchoolHeaderStrip(String schoolTitle) {
    final gradeClass = '${widget.manager.grade}학년 ${widget.manager.classNo}반';
    final isLive = _todayMeal.origin.contains('NEIS');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: _kPanelEmerald,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _kAccentCyan.withValues(alpha: 0.16)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.school_rounded, size: 17, color: _kAccentCyan),
              const SizedBox(width: 8),
              Text(
                schoolTitle,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              if (widget.manager.schoolKind.isNotEmpty) ...[
                const SizedBox(width: 8),
                _buildBadgePill(widget.manager.schoolKind, _kAccentTeal),
              ],
            ],
          ),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildBadgePill(gradeClass, _kAccentCyan),
              _buildBadgePill(
                _todayMeal.origin,
                isLive ? _kAccentCyan : _kAccentAmber,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBadgePill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Widget _buildRtdbMealCallBanner() {
    final hasCall = _latestMealCall != null &&
        (_latestMealCall!['message']?.toString().isNotEmpty ?? false);
    final targetClass = _latestMealCall?['targetClass']?.toString() ?? 'ALL';
    final message = hasCall
        ? _latestMealCall!['message'].toString()
        : '실시간 RTDB 급식 호출 대기 중입니다. 호출이 도착하면 여기에 표시됩니다.';
    final accent = hasCall ? _kAccentAmber : _kAccentTeal;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: hasCall
            ? _kAccentAmber.withValues(alpha: 0.14)
            : _kPanelEmerald,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accent.withValues(alpha: hasCall ? 0.65 : 0.3),
          width: 1.2,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              hasCall
                  ? Icons.notifications_active_rounded
                  : Icons.cell_tower_rounded,
              color: accent,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    hasCall ? 'LIVE 급식 호출 · $targetClass' : 'RTDB 급식 호출 배너',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (widget.manager.userRole == 'teacher')
            IconButton(
              tooltip: '우리 반 급식 호출 보내기',
              onPressed: _sendQuickMealCall,
              icon: const Icon(Icons.campaign_rounded, color: _kAccentAmber),
            ),
          IconButton(
            tooltip: '호출 상태 새로고침',
            onPressed: _isLoadingCall ? null : _refreshRtdbMealCall,
            icon: _isLoadingCall
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _kAccentCyan,
                    ),
                  )
                : Icon(Icons.sync_rounded, color: accent),
          ),
        ],
      ),
    );
  }

  Widget _buildAllergyFilterBar() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kPanelEmerald,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _kAccentCyan.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded,
                  size: 16, color: _kAccentAmber),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '알레르기 필터 19종 (선택 시 해당 메뉴 강조 · 자동 저장)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              if (_selectedAllergies.isNotEmpty)
                _buildBadgePill(
                  '${_selectedAllergies.length}개 선택됨',
                  _kAccentAmber,
                ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (_selectedAllergies.isNotEmpty) ...[
                  ActionChip(
                    avatar: const Icon(
                      Icons.restart_alt_rounded,
                      size: 15,
                      color: _kBgDark,
                    ),
                    label: const Text(
                      '초기화',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: _kBgDark,
                      ),
                    ),
                    backgroundColor: _kAccentAmber,
                    side: const BorderSide(color: _kAccentAmber),
                    onPressed: () {
                      setState(() {
                        _selectedAllergies.clear();
                      });
                      _persistSelectedAllergies();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                ..._kAllergyFilterChips.entries.map((entry) {
                  final selected = _selectedAllergies.contains(entry.key);
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text(
                        entry.value,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: selected ? _kBgDark : Colors.white,
                        ),
                      ),
                      selected: selected,
                      selectedColor: _kAccentCyan,
                      checkmarkColor: _kBgDark,
                      backgroundColor: _kTileEmerald,
                      side: BorderSide(
                        color: selected
                            ? _kAccentCyan
                            : _kAccentTeal.withValues(alpha: 0.3),
                      ),
                      onSelected: (isSelected) {
                        setState(() {
                          if (isSelected) {
                            _selectedAllergies.add(entry.key);
                          } else {
                            _selectedAllergies.remove(entry.key);
                          }
                        });
                        _persistSelectedAllergies();
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMealDayCard({
    required _MealDayData data,
    required Color accent,
  }) {
    final matchingCount = data.dishes
        .where((d) => d.allergyCodes.any(_selectedAllergies.contains))
        .length;
    final isLive = data.origin.contains('NEIS');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: matchingCount > 0
              ? _kAccentAmber.withValues(alpha: 0.55)
              : _kAccentTeal.withValues(alpha: 0.22),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  data.dateLabel,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _buildBadgePill(
                data.origin,
                isLive ? _kAccentCyan : Colors.white60,
              ),
              const SizedBox(width: 6),
              Text(
                data.calories,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF94A3B8),
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (matchingCount > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: _kAccentAmber.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kAccentAmber.withValues(alpha: 0.5)),
              ),
              child: Text(
                '⚠️ 선택한 알레르기 성분이 포함된 메뉴 $matchingCount개',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: _kAccentAmber,
                ),
              ),
            ),
          ],
          const Divider(height: 18, color: Colors.white12),
          if (data.dishes.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 26),
              decoration: BoxDecoration(
                color: _kTileEmerald.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Icon(
                    Icons.no_meals_rounded,
                    size: 28,
                    color: Colors.white.withValues(alpha: 0.35),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    data.emptyMessage ?? '등록된 급식 정보가 없습니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            )
          else
            ...data.dishes.map((dish) {
              final matchedCodes = dish.allergyCodes
                  .where(_selectedAllergies.contains)
                  .toList();
              final isAllergyMatch = matchedCodes.isNotEmpty;
              final isPinned = _pinnedDishes.contains(dish.name);

              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: isAllergyMatch
                      ? _kAccentAmber.withValues(alpha: 0.18)
                      : (isPinned
                          ? _kAccentHighlight.withValues(alpha: 0.22)
                          : Colors.transparent),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _showDishDetailSheet(dish),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: isAllergyMatch
                            ? Border.all(color: _kAccentAmber, width: 1.4)
                            : (isPinned
                                ? Border.all(
                                    color: _kAccentHighlight,
                                    width: 1.2,
                                  )
                                : Border.all(
                                    color: Colors.white.withValues(alpha: 0.04),
                                  )),
                      ),
                      child: Row(
                        children: [
                          if (isAllergyMatch) ...[
                            const Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: _kAccentAmber,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              dish.name,
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: isAllergyMatch
                                    ? _kAccentAmber
                                    : (isPinned
                                        ? _kAccentHighlight
                                        : const Color(0xFFF1F5F9)),
                              ),
                            ),
                          ),
                          if (dish.allergyCodes.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                alignment: WrapAlignment.end,
                                children: dish.allergyCodes.map((code) {
                                  final codeMatched =
                                      _selectedAllergies.contains(code);
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: codeMatched
                                          ? _kAccentAmber
                                          : Colors.amber
                                              .withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: Colors.amber
                                            .withValues(alpha: 0.45),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Text(
                                      '$code',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: codeMatched
                                            ? _kBgDark
                                            : _kAccentAmber,
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          Builder(
                            builder: (context) {
                              final voteCount =
                                  _votesByDate[data.dateKey]?[dish.name] ?? 0;
                              final isVoted = voteCount > 0 ||
                                  _votedDishKeys
                                      .contains('${data.dateKey}::${dish.name}');
                              return Tooltip(
                                message: '메뉴 투표하기',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () =>
                                      _voteForDish(data.dateKey, dish.name),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isVoted
                                          ? BodockColors.pink
                                              .withValues(alpha: 0.2)
                                          : Colors.white
                                              .withValues(alpha: 0.06),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: isVoted
                                            ? BodockColors.pink
                                                .withValues(alpha: 0.6)
                                            : Colors.white
                                                .withValues(alpha: 0.12),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          isVoted
                                              ? Icons.favorite_rounded
                                              : Icons.favorite_border_rounded,
                                          size: 14,
                                          color: isVoted
                                              ? BodockColors.pink
                                              : Colors.white60,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          '$voteCount',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: isVoted
                                                ? BodockColors.pink
                                                : Colors.white70,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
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
    );
  }
}
class _MonthlyMealCalendarDialog extends StatefulWidget {
  const _MonthlyMealCalendarDialog({
    required this.manager,
    required this.selectedAllergies,
    required this.schoolName,
  });

  final BodockModuleManager manager;
  final Set<int> selectedAllergies;
  final String schoolName;

  @override
  State<_MonthlyMealCalendarDialog> createState() =>
      _MonthlyMealCalendarDialogState();
}

class _MonthlyMealCalendarDialogState
    extends State<_MonthlyMealCalendarDialog> {
  static const List<String> _kWeekdays = ['일', '월', '화', '수', '목', '금', '토'];

  late int _year;
  late int _month;
  bool _isLoading = true;
  bool _isOfflineFallback = false;
  String? _statusMessage;
  Map<String, _MealDayData> _mealsByYmd = {};
  String? _selectedYmd;

  @override
  void initState() {
    super.initState();
    final now = _kstNow();
    _year = now.year;
    _month = now.month;
    _selectedYmd = _formatYmd(now);
    _fetchMonthMeals(_year, _month);
  }

  String _formatYmd(DateTime d) {
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}$m$day';
  }

  String _formatYmdParts(int year, int month, int day) {
    return '$year${month.toString().padLeft(2, '0')}${day.toString().padLeft(2, '0')}';
  }

  DateTime? _tryParseYmd(String? raw) {
    if (raw == null) return null;
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length != 8) return null;
    final y = int.tryParse(digits.substring(0, 4));
    final m = int.tryParse(digits.substring(4, 6));
    final d = int.tryParse(digits.substring(6, 8));
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  String _normalizeCalories(dynamic rawCal) {
    final text = rawCal?.toString().trim() ?? '';
    if (text.isEmpty) return '열량 정보 없음';
    if (text.toLowerCase().contains('kcal')) return text;
    return '$text Kcal';
  }

  _MealDayData? _parseDayEntry(String ymd, dynamic rawEntry) {
    if (rawEntry is! Map) return null;
    final map = Map<String, dynamic>.from(rawEntry);
    final dishes = <_ParsedDish>[];

    final rawList = map['dishes'] ?? map['menu'] ?? map['items'];
    if (rawList is List) {
      for (final item in rawList) {
        final parsed = _ParsedDish.fromDynamic(item);
        if (parsed != null) dishes.add(parsed);
      }
    } else if (map['DDISH_NM'] != null) {
      final rawStr = map['DDISH_NM'].toString();
      for (final line in rawStr.split(RegExp(r'<br\s*/?>', caseSensitive: false))) {
        final parsed = _ParsedDish.fromDynamic(line);
        if (parsed != null) dishes.add(parsed);
      }
    }

    if (dishes.isEmpty) return null;

    final parsedDate = _tryParseYmd(ymd);
    final weekdayStr = parsedDate != null
        ? _kWeekdays[parsedDate.weekday % 7]
        : '';
    final dateLabel = map['dateLabel']?.toString().trim().isNotEmpty == true
        ? map['dateLabel'].toString().trim()
        : (parsedDate != null
            ? '${parsedDate.month}월 ${parsedDate.day}일 ($weekdayStr) 점심'
            : ymd);
    final originRaw =
        (map['origin'] ?? map['source'] ?? 'neis').toString().toLowerCase();
    final origin = originRaw.contains('cache')
        ? 'NEIS 캐시'
        : (originRaw == 'fallback' || originRaw == 'default'
            ? '기본 식단'
            : 'NEIS LIVE');

    return _MealDayData(
      dateLabel: dateLabel,
      calories: _normalizeCalories(
        map['calories'] ?? map['calInfo'] ?? map['CAL_INFO'] ?? map['kcal'],
      ),
      dishes: dishes,
      origin: origin,
    );
  }

  Map<String, _MealDayData> _extractMonthMeals(
    dynamic raw,
    int targetYear,
    int targetMonth,
  ) {
    final result = <String, _MealDayData>{};
    final monthPrefix =
        '$targetYear${targetMonth.toString().padLeft(2, '0')}';

    void addIfValid(String? rawKey, dynamic entry) {
      String? ymd;
      if (rawKey != null) {
        final digits = rawKey.replaceAll(RegExp(r'[^0-9]'), '');
        if (digits.length == 8) {
          ymd = digits;
        } else {
          final dayNum = int.tryParse(digits);
          if (dayNum != null && dayNum >= 1 && dayNum <= 31) {
            ymd = _formatYmdParts(targetYear, targetMonth, dayNum);
          }
        }
      }
      if (ymd == null && entry is Map) {
        final candidate =
            (entry['ymd'] ?? entry['MLSV_YMD'] ?? entry['date'])?.toString();
        if (candidate != null) {
          final digits = candidate.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits.length == 8) ymd = digits;
        } else if (entry['day'] != null) {
          final dayNum = int.tryParse(entry['day'].toString());
          if (dayNum != null && dayNum >= 1 && dayNum <= 31) {
            ymd = _formatYmdParts(targetYear, targetMonth, dayNum);
          }
        }
      }
      if (ymd == null || !ymd.startsWith(monthPrefix)) return;
      final parsed = _parseDayEntry(ymd, entry);
      if (parsed != null) {
        result[ymd] = parsed;
      }
    }

    if (raw is List) {
      for (final item in raw) {
        addIfValid(null, item);
      }
      return result;
    }

    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final container =
          map['days'] ?? map['meals'] ?? map['items'] ?? map['rows'];
      if (container is Map) {
        container.forEach((k, v) => addIfValid(k.toString(), v));
      } else if (container is List) {
        for (final item in container) {
          addIfValid(null, item);
        }
      } else {
        map.forEach((k, v) {
          if (v is Map) {
            addIfValid(k, v);
          }
        });
      }
    }
    return result;
  }

  void _mergeCachedFallbackMeals(
    Map<String, _MealDayData> target,
    int year,
    int month,
  ) {
    final monthPrefix = '$year${month.toString().padLeft(2, '0')}';
    for (final cached in [
      widget.manager.cachedTodayMeal,
      widget.manager.cachedTomorrowMeal,
    ]) {
      if (cached != null) {
        final rawYmd =
            (cached['ymd'] ?? cached['date'])
                    ?.toString()
                    .replaceAll(RegExp(r'[^0-9]'), '') ??
                '';
        if (rawYmd.length == 8 &&
            rawYmd.startsWith(monthPrefix) &&
            !target.containsKey(rawYmd)) {
          final parsed = _parseDayEntry(rawYmd, cached);
          if (parsed != null) {
            target[rawYmd] = parsed;
          }
        }
      }
    }
  }

  Future<void> _fetchMonthMeals(int year, int month) async {
    setState(() {
      _isLoading = true;
      _isOfflineFallback = false;
      _statusMessage = null;
    });

    final parsedMeals = <String, _MealDayData>{};
    var offlineOrEmpty = false;
    String? notice;

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-neis',
        'getMonthMeals',
        {'year': year, 'month': month},
      );
      parsedMeals.addAll(_extractMonthMeals(res, year, month));
      if (parsedMeals.isEmpty) {
        offlineOrEmpty = true;
        _mergeCachedFallbackMeals(parsedMeals, year, month);
        notice = parsedMeals.isNotEmpty
            ? '월간 식단표 전체 데이터를 가져오지 못해 캐시된 급식만 표시합니다.'
            : '$year년 $month월 등록된 급식 데이터가 없거나 오프라인 상태입니다.';
      }
    } catch (_) {
      offlineOrEmpty = true;
      _mergeCachedFallbackMeals(parsedMeals, year, month);
      notice = parsedMeals.isNotEmpty
          ? '오프라인 모드 · 로컬에 캐시된 급식만 표시합니다.'
          : '월간 식단표를 불러올 수 없습니다 (오프라인 또는 NEIS 미연결).';
    }

    if (!mounted) return;
    final now = _kstNow();
    final todayYmd = _formatYmd(now);
    final monthPrefix = '$year${month.toString().padLeft(2, '0')}';
    String? nextSelected = _selectedYmd;
    if (nextSelected == null || !nextSelected.startsWith(monthPrefix)) {
      if (now.year == year && now.month == month) {
        nextSelected = todayYmd;
      } else if (parsedMeals.isNotEmpty) {
        final sortedKeys = parsedMeals.keys.toList()..sort();
        nextSelected = sortedKeys.first;
      } else {
        nextSelected = _formatYmdParts(year, month, 1);
      }
    }

    setState(() {
      _mealsByYmd = parsedMeals;
      _selectedYmd = nextSelected;
      _isOfflineFallback = offlineOrEmpty;
      _statusMessage = notice;
      _isLoading = false;
    });
  }

  void _changeMonth(int delta) {
    final next = DateTime(_year, _month + delta, 1);
    setState(() {
      _year = next.year;
      _month = next.month;
      _selectedYmd = null;
    });
    _fetchMonthMeals(_year, _month);
  }

  void _jumpToToday() {
    final now = _kstNow();
    setState(() {
      _year = now.year;
      _month = now.month;
      _selectedYmd = _formatYmd(now);
    });
    _fetchMonthMeals(_year, _month);
  }

  int _allergenMatchCount(_MealDayData? meal) {
    if (meal == null || widget.selectedAllergies.isEmpty) return 0;
    return meal.dishes
        .where((d) => d.allergyCodes.any(widget.selectedAllergies.contains))
        .length;
  }

  @override
  Widget build(BuildContext context) {
    final now = _kstNow();
    final todayYmd = _formatYmd(now);
    final firstDay = DateTime(_year, _month, 1);
    final leadingBlanks = firstDay.weekday % 7; // Sun=0 .. Sat=6
    final daysInMonth = DateTime(_year, _month + 1, 0).day;
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;
    final selectedMeal =
        _selectedYmd != null ? _mealsByYmd[_selectedYmd!] : null;

    return Dialog(
      backgroundColor: _kPanelEmerald,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: _kAccentCyan.withValues(alpha: 0.28),
          width: 1.2,
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 740,
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Dialog Header
              Row(
                children: [
                  const Text(
                    '📆 월간 식단표',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _kActiveEmerald.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _kAccentCyan.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        widget.schoolName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _kAccentCyan,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '닫기',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Month Navigation Bar
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _kMealCardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _kAccentTeal.withValues(alpha: 0.22),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '이전 달',
                      onPressed: _isLoading ? null : () => _changeMonth(-1),
                      icon: const Icon(
                        Icons.chevron_left_rounded,
                        color: _kAccentCyan,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '$_year년 $_month월',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _isLoading ? null : _jumpToToday,
                      style: TextButton.styleFrom(
                        backgroundColor: _kActiveEmerald.withValues(alpha: 0.7),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: _kAccentCyan.withValues(alpha: 0.4),
                          ),
                        ),
                      ),
                      child: const Text(
                        '오늘',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: _kAccentCyan,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: '다음 달',
                      onPressed: _isLoading ? null : () => _changeMonth(1),
                      icon: const Icon(
                        Icons.chevron_right_rounded,
                        color: _kAccentCyan,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.selectedAllergies.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 14,
                      color: _kAccentAmber,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '선택한 알레르기(${widget.selectedAllergies.map((c) => _kAllAllergyNames[c] ?? '$c').join(', ')}) 포함 날짜가 주황색으로 강조됩니다.',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: _kAccentAmber,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: _isOfflineFallback
                        ? _kAccentAmber.withValues(alpha: 0.12)
                        : _kTileEmerald.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _isOfflineFallback
                          ? _kAccentAmber.withValues(alpha: 0.4)
                          : Colors.white12,
                    ),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _isOfflineFallback
                          ? _kAccentAmber
                          : const Color(0xFFCBD5E1),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Weekday headers (Sun..Sat)
                      Row(
                        children: List.generate(7, (idx) {
                          final color = idx == 0
                              ? const Color(0xFFF87171)
                              : (idx == 6
                                  ? const Color(0xFF38BDF8)
                                  : const Color(0xFF94A3B8));
                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                _kWeekdays[idx],
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: color,
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                      if (_isLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 42),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: _kAccentCyan,
                            ),
                          ),
                        )
                      else
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: totalCells,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 7,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6,
                            childAspectRatio: 1.05,
                          ),
                          itemBuilder: (context, index) {
                            final dayNum = index - leadingBlanks + 1;
                            if (dayNum < 1 || dayNum > daysInMonth) {
                              return const SizedBox.shrink();
                            }
                            final ymd = _formatYmdParts(_year, _month, dayNum);
                            final meal = _mealsByYmd[ymd];
                            final hasMeal = meal != null && meal.dishes.isNotEmpty;
                            final allergyMatches = _allergenMatchCount(meal);
                            final isToday = ymd == todayYmd;
                            final isSelected = ymd == _selectedYmd;
                            final col = index % 7;
                            final dayTextColor = col == 0
                                ? const Color(0xFFF87171)
                                : (col == 6
                                    ? const Color(0xFF38BDF8)
                                    : Colors.white);

                            return Material(
                              color: isSelected
                                  ? _kActiveEmerald
                                  : (allergyMatches > 0
                                      ? _kAccentAmber.withValues(alpha: 0.16)
                                      : (hasMeal
                                          ? _kTileEmerald.withValues(alpha: 0.75)
                                          : _kMealCardBg.withValues(alpha: 0.6))),
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () {
                                  setState(() {
                                    _selectedYmd = ymd;
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isSelected
                                          ? _kAccentCyan
                                          : (allergyMatches > 0
                                              ? _kAccentAmber
                                              : (isToday
                                                  ? _kAccentCyan
                                                      .withValues(alpha: 0.55)
                                                  : Colors.white
                                                      .withValues(alpha: 0.06))),
                                      width: isSelected || allergyMatches > 0
                                          ? 1.5
                                          : 1,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            '$dayNum',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: isToday || isSelected
                                                  ? FontWeight.w900
                                                  : FontWeight.w700,
                                              color: isToday
                                                  ? _kAccentCyan
                                                  : dayTextColor,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          if (allergyMatches > 0)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 4,
                                                vertical: 1,
                                              ),
                                              decoration: BoxDecoration(
                                                color: _kAccentAmber,
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                '$allergyMatches',
                                                style: const TextStyle(
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.w900,
                                                  color: _kBgDark,
                                                ),
                                              ),
                                            )
                                          else if (hasMeal)
                                            Container(
                                              width: 6,
                                              height: 6,
                                              decoration: const BoxDecoration(
                                                color: _kAccentCyan,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (hasMeal) ...[
                                        const Spacer(),
                                        Text(
                                          meal.dishes.first.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                            color: allergyMatches > 0
                                                ? _kAccentAmber
                                                : const Color(0xFFCBD5E1),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      const SizedBox(height: 14),
                      // Selected Day Full Menu & Calories Panel
                      _buildSelectedDayDetail(selectedMeal),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedDayDetail(_MealDayData? meal) {
    final parsed = _tryParseYmd(_selectedYmd);
    final headerTitle = meal?.dateLabel ??
        (parsed != null
            ? '${parsed.month}월 ${parsed.day}일 (${_kWeekdays[parsed.weekday % 7]}) 급식'
            : '선택한 날짜 급식');
    final allergyCount = _allergenMatchCount(meal);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kMealCardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: allergyCount > 0
              ? _kAccentAmber.withValues(alpha: 0.55)
              : _kAccentCyan.withValues(alpha: 0.2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  headerTitle,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                    color: _kAccentCyan,
                  ),
                ),
              ),
              if (meal != null) ...[
                const SizedBox(width: 8),
                Text(
                  meal.calories,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF94A3B8),
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          if (allergyCount > 0) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: _kAccentAmber.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _kAccentAmber.withValues(alpha: 0.5)),
              ),
              child: Text(
                '⚠️ 선택한 알레르기 성분이 포함된 메뉴 $allergyCount개',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: _kAccentAmber,
                ),
              ),
            ),
          ],
          const Divider(height: 16, color: Colors.white12),
          if (meal == null || meal.dishes.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(
                children: [
                  Icon(
                    Icons.no_meals_rounded,
                    size: 24,
                    color: Colors.white.withValues(alpha: 0.35),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '등록된 급식 정보가 없습니다 (주말·휴일 또는 미운영)',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                ],
              ),
            )
          else
            ...meal.dishes.map((dish) {
              final isMatch =
                  dish.allergyCodes.any(widget.selectedAllergies.contains);
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: isMatch
                      ? _kAccentAmber.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isMatch
                        ? _kAccentAmber
                        : Colors.white.withValues(alpha: 0.05),
                  ),
                ),
                child: Row(
                  children: [
                    if (isMatch) ...[
                      const Icon(
                        Icons.warning_amber_rounded,
                        size: 15,
                        color: _kAccentAmber,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        dish.name,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: isMatch
                              ? _kAccentAmber
                              : const Color(0xFFF1F5F9),
                        ),
                      ),
                    ),
                    if (dish.allergyCodes.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          alignment: WrapAlignment.end,
                          children: dish.allergyCodes.map((code) {
                            final codeMatched =
                                widget.selectedAllergies.contains(code);
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: codeMatched
                                    ? _kAccentAmber
                                    : Colors.amber.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: Colors.amber.withValues(alpha: 0.45),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                '$code',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color:
                                      codeMatched ? _kBgDark : _kAccentAmber,
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
