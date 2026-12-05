import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';

/// Boardest Dark Palette
const Color _kBgDark = Color(0xFF0F0E17);
const Color _kSurfaceDark = Color(0xFF16161A);
const Color _kElevatedDark = Color(0xFF1E2030);
const Color _kAccentCyan = Color(0xFF00F5D4);
const Color _kAccentPurple = Color(0xFF7F5AF0);
const Color _kAccentAmber = Color(0xFFFF8906);
const Color _kAccentGreen = Color(0xFF2CB67D);

const Map<int, String> _kAllergyFilterChips = {
  1: '1.난류',
  2: '2.우유',
  5: '5.대두',
  6: '6.밀',
  9: '9.새우',
  10: '10.돼지고기',
  16: '16.쇠고기',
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

  static final RegExp _allergyRegex = RegExp(r'\(([0-9.\s]+)\)');

  factory _ParsedDish.parse(String raw) {
    final codes = <int>[];
    for (final match in _allergyRegex.allMatches(raw)) {
      final group = match.group(1) ?? '';
      for (final token in group.split('.')) {
        final numVal = int.tryParse(token.trim());
        if (numVal != null && numVal >= 1 && numVal <= 19 && !codes.contains(numVal)) {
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

  String get allergySummary {
    if (allergyCodes.isEmpty) return '알레르기 유발물질 표시 없음';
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
  });

  final String dateLabel;
  final String calories;
  final List<_ParsedDish> dishes;
  final String origin;
}

/// Ported Boardest Dual Meal Card screen with Allergy Filter Chips,
/// Live RTDB Meal Call Banner, and NEIS Meal Refresh.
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

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isLoadingCall = false;

  late _MealDayData _todayMeal;
  late _MealDayData _tomorrowMeal;

  Map<String, dynamic>? _latestMealCall;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _todayMeal = _fallbackTodayMeal(now);
    _tomorrowMeal = _fallbackTomorrowMeal(now.add(const Duration(days: 1)));
    _loadAllData();
  }

  String _formatYmd(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  String _formatDateLabel(String prefix, DateTime d) {
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    return '$prefix (${d.month}/${d.day} ${weekdays[d.weekday - 1]})';
  }

  _MealDayData _fallbackTodayMeal(DateTime date) {
    return _MealDayData(
      dateLabel: _formatDateLabel('오늘 급식', date),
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
      dateLabel: _formatDateLabel('내일 급식', date),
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

  Future<void> _loadAllData() async {
    await Future.wait([
      _refreshMealsFromNeis(showToast: false),
      _refreshRtdbMealCall(),
    ]);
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

    final today = DateTime.now();
    final tomorrow = today.add(const Duration(days: 1));

    try {
      final results = await Future.wait([
        widget.manager.syscalls.ipcCall('sys-neis', 'getMeal', {
          'ymd': _formatYmd(today),
          if (widget.manager.schoolId.isNotEmpty)
            'schoolCode': widget.manager.schoolId,
        }),
        widget.manager.syscalls.ipcCall('sys-neis', 'getMeal', {
          'ymd': _formatYmd(tomorrow),
          if (widget.manager.schoolId.isNotEmpty)
            'schoolCode': widget.manager.schoolId,
        }),
      ]);

      final todayRes = results[0];
      final tomorrowRes = results[1];

      if (mounted) {
        setState(() {
          if (todayRes is Map && todayRes['dishes'] is List) {
            final dishStrings = (todayRes['dishes'] as List)
                .map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList();
            if (dishStrings.isNotEmpty) {
              _todayMeal = _MealDayData(
                dateLabel: _formatDateLabel('오늘 급식', today),
                calories: todayRes['calories']?.toString().isNotEmpty == true
                    ? todayRes['calories'].toString()
                    : '785.4 Kcal',
                dishes: dishStrings.map(_ParsedDish.parse).toList(),
                origin: todayRes['origin']?.toString() == 'neis'
                    ? 'NEIS'
                    : 'NEIS 기본',
              );
            }
          }

          if (tomorrowRes is Map && tomorrowRes['dishes'] is List) {
            final dishStrings = (tomorrowRes['dishes'] as List)
                .map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList();
            if (dishStrings.isNotEmpty &&
                tomorrowRes['origin']?.toString() == 'neis') {
              _tomorrowMeal = _MealDayData(
                dateLabel: _formatDateLabel('내일 급식', tomorrow),
                calories: tomorrowRes['calories']?.toString().isNotEmpty == true
                    ? tomorrowRes['calories'].toString()
                    : '742.0 Kcal',
                dishes: dishStrings.map(_ParsedDish.parse).toList(),
                origin: 'NEIS',
              );
            } else {
              _tomorrowMeal = _fallbackTomorrowMeal(tomorrow);
            }
          }
        });

        if (showToast) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: _kElevatedDark,
              content: Text(
                'NEIS 급식 식단표를 새로고침했습니다 (${_todayMeal.origin})',
                style: const TextStyle(color: Colors.white),
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted && showToast) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: _kAccentAmber,
            content: Text(
              'NEIS 급식 새로고침 실패: $e',
              style: const TextStyle(color: _kBgDark, fontWeight: FontWeight.w700),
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

    final schoolKey = widget.manager.schoolId.isNotEmpty
        ? widget.manager.schoolId
        : 'demo';

    try {
      final raw = await widget.manager.syscalls.ipcCall(
        'sys-rtdb',
        'get',
        {'path': 'meal_calls/$schoolKey/latest'},
      );
      if (mounted) {
        setState(() {
          _latestMealCall =
              raw is Map ? Map<String, dynamic>.from(raw) : null;
        });
      }
    } catch (_) {
      // Keep previous or null state gracefully when offline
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: _kElevatedDark,
            content: Text(
              'RTDB 급식 호출 전송 완료 ($targetClass반)',
              style: const TextStyle(color: _kAccentGreen, fontWeight: FontWeight.w700),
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
      backgroundColor: _kSurfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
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
                  color: _kElevatedDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: dish.allergyCodes.isNotEmpty
                        ? _kAccentAmber.withValues(alpha: 0.45)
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
                              ? _kAccentAmber
                              : _kAccentGreen,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '알레르기 유발물질 정보',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: dish.allergyCodes.isNotEmpty
                                ? _kAccentAmber
                                : _kAccentGreen,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      dish.allergySummary,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: Colors.white,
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
                  isPinned ? Icons.highlight_off_rounded : Icons.border_color_rounded,
                  color: _kAccentCyan,
                ),
                label: Text(
                  isPinned ? '형광펜 표시 해제' : '형광펜으로 강조하기',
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

  @override
  Widget build(BuildContext context) {
    final schoolTitle = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : (widget.manager.schoolId.isNotEmpty
            ? widget.manager.schoolId
            : 'Bo-dock 스마트 스쿨');

    return Scaffold(
      backgroundColor: _kBgDark,
      appBar: AppBar(
        backgroundColor: _kSurfaceDark,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.restaurant_menu_rounded, color: _kAccentCyan, size: 21),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                '급식 식단표 · $schoolTitle',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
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
                  : const Icon(Icons.refresh_rounded, size: 18, color: _kAccentCyan),
              label: const Text(
                'NEIS 급식 새로고침',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _kAccentCyan,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: _kAccentCyan.withValues(alpha: 0.12),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: _kAccentCyan.withValues(alpha: 0.35)),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(
                child: CircularProgressIndicator(color: _kAccentCyan),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildRtdbMealCallBanner(),
                    const SizedBox(height: 14),
                    _buildAllergyFilterBar(),
                    const SizedBox(height: 16),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= 720;
                        if (isWide) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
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
                                  accent: _kAccentPurple,
                                ),
                              ),
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildMealDayCard(
                              data: _todayMeal,
                              accent: _kAccentCyan,
                            ),
                            const SizedBox(height: 14),
                            _buildMealDayCard(
                              data: _tomorrowMeal,
                              accent: _kAccentPurple,
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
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
    final accent = hasCall ? _kAccentAmber : _kAccentGreen;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: hasCall
            ? _kAccentAmber.withValues(alpha: 0.14)
            : _kSurfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accent.withValues(alpha: hasCall ? 0.65 : 0.35),
          width: 1.3,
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
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
                  ],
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
                      color: _kAccentGreen,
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
        color: _kSurfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.warning_amber_rounded, size: 16, color: _kAccentAmber),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '알레르기 필터 (선택 시 해당 메뉴 주황색 강조)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              if (_selectedAllergies.isNotEmpty)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _selectedAllergies.clear();
                    });
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    '선택 해제',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _kAccentAmber,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _kAllergyFilterChips.entries.map((entry) {
              final selected = _selectedAllergies.contains(entry.key);
              return FilterChip(
                label: Text(
                  entry.value,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: selected ? _kBgDark : Colors.white,
                  ),
                ),
                selected: selected,
                selectedColor: _kAccentAmber,
                checkmarkColor: _kBgDark,
                backgroundColor: _kElevatedDark,
                side: BorderSide(
                  color: selected
                      ? _kAccentAmber
                      : Colors.white.withValues(alpha: 0.12),
                ),
                onSelected: (isSelected) {
                  setState(() {
                    if (isSelected) {
                      _selectedAllergies.add(entry.key);
                    } else {
                      _selectedAllergies.remove(entry.key);
                    }
                  });
                },
              );
            }).toList(),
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

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _kSurfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: matchingCount > 0
              ? _kAccentAmber.withValues(alpha: 0.55)
              : Colors.white.withValues(alpha: 0.08),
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
          // Card header: Date + Kcal pill
          Row(
            children: [
              Container(
                width: 4,
                height: 22,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  data.dateLabel,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: accent.withValues(alpha: 0.4)),
                ),
                child: Text(
                  data.calories,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),

          if (matchingCount > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: _kAccentAmber.withValues(alpha: 0.15),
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

          const SizedBox(height: 12),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
          const SizedBox(height: 10),

          // Dish list
          ...data.dishes.map((dish) {
            final matchedCodes = dish.allergyCodes
                .where(_selectedAllergies.contains)
                .toList();
            final isAllergyMatch = matchedCodes.isNotEmpty;
            final isPinned = _pinnedDishes.contains(dish.name);

            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: isAllergyMatch
                    ? _kAccentAmber.withValues(alpha: 0.18)
                    : (isPinned
                        ? _kAccentCyan.withValues(alpha: 0.14)
                        : _kElevatedDark.withValues(alpha: 0.7)),
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _showDishDetailSheet(dish),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isAllergyMatch
                            ? _kAccentAmber
                            : (isPinned
                                ? _kAccentCyan.withValues(alpha: 0.6)
                                : Colors.white.withValues(alpha: 0.05)),
                        width: isAllergyMatch ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        if (isAllergyMatch) ...[
                          const Icon(
                            Icons.warning_amber_rounded,
                            size: 17,
                            color: _kAccentAmber,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            dish.name,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: isAllergyMatch
                                  ? _kAccentAmber
                                  : (isPinned ? _kAccentCyan : Colors.white),
                            ),
                          ),
                        ),
                        if (dish.allergyCodes.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: dish.allergyCodes.take(4).map((code) {
                              final codeMatched = _selectedAllergies.contains(code);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: codeMatched
                                      ? _kAccentAmber
                                      : _kAccentAmber.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: _kAccentAmber.withValues(alpha: 0.5),
                                    width: 0.8,
                                  ),
                                ),
                                child: Text(
                                  '$code',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: codeMatched ? _kBgDark : _kAccentAmber,
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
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
