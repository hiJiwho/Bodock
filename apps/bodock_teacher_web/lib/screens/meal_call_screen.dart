import 'dart:convert';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 3: 급식 · 호출
/// - 오늘 급식 식단 · 알레르기 필터 (`BodockMealDishParser` / `BodockAllergenCatalog`)
/// - 메뉴 투표 (`BodockMealVoteService`)
/// - 1~3급식실 급식 호출 콘솔 (전체 동시 호출 + 개별 학급 호출/취소)
class MealCallScreen extends StatefulWidget {
  const MealCallScreen({
    super.key,
    required this.session,
    this.httpClient,
  });

  final TeacherSession session;
  final http.Client? httpClient;

  @override
  State<MealCallScreen> createState() => _MealCallScreenState();
}

class _MealCallScreenState extends State<MealCallScreen> {
  static const List<String> _rawTodayMenu = [
    '현미찹쌀밥',
    '돈육김치찌개(5.6.9.10)',
    '수제등심돈까스(1.2.5.6.10.12)',
    '오이부추무침(5.6.13)',
    '깍두기(9)',
    '샤인머스캣 요거트(2)',
  ];

  static const List<({int id, String label})> _cafeteriaFilters = [
    (id: 0, label: '전체'),
    (id: 1, label: '1급식실'),
    (id: 2, label: '2급식실'),
    (id: 3, label: '3급식실'),
  ];

  final TextEditingController _callMessageCtrl = TextEditingController(
    text: '지금 급식실로 질서 있게 이동해 주세요!',
  );

  late final List<BodockParsedDish> _parsedDishes;
  final Set<int> _selectedAllergens = {};
  Map<String, int> _votes = {};

  int _selectedCafeteria = 0;
  int _manualGrade = 2;
  int _manualClass = 3;
  bool _sendingCall = false;

  final List<Map<String, dynamic>> _rooms = [
    {'grade': 1, 'classNo': 1, 'cafeteria': 1, 'active': false},
    {'grade': 1, 'classNo': 2, 'cafeteria': 1, 'active': false},
    {'grade': 2, 'classNo': 1, 'cafeteria': 2, 'active': false},
    {'grade': 2, 'classNo': 3, 'cafeteria': 2, 'active': false},
    {'grade': 3, 'classNo': 1, 'cafeteria': 3, 'active': false},
    {'grade': 3, 'classNo': 2, 'cafeteria': 3, 'active': false},
  ];

  final List<String> _callLogs = [];

  String get _todayKey {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  List<Map<String, dynamic>> get _filteredRooms {
    if (_selectedCafeteria == 0) return _rooms;
    return _rooms
        .where((r) => (r['cafeteria'] as int) == _selectedCafeteria)
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _parsedDishes = BodockMealDishParser.parseList(_rawTodayMenu);
    _manualGrade = widget.session.homeroomGrade;
    _manualClass = widget.session.homeroomClass;
    _loadVotes();
  }

  @override
  void dispose() {
    _callMessageCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadVotes() async {
    final loaded = await BodockMealVoteService.loadVotesForDate(_todayKey);
    if (!mounted) return;
    setState(() => _votes = loaded);
  }

  Future<void> _voteDish(String dishName) async {
    final updated = await BodockMealVoteService.voteDish(
      dateKey: _todayKey,
      dishName: dishName,
      schoolCode: widget.session.enableRemoteSync
          ? widget.session.normalizedSchoolCode
          : null,
      idToken: widget.session.activeRtdbAuthToken,
      httpClient: widget.httpClient,
    );
    if (!mounted) return;
    setState(() => _votes = updated);
  }

  Future<void> _dispatchCall({
    required String targetKey,
    required String targetLabel,
    required int cafeteria,
    required bool active,
  }) async {
    final msg = _callMessageCtrl.text.trim().isEmpty
        ? '지금 급식실로 이동해 주세요!'
        : _callMessageCtrl.text.trim();
    if (_sendingCall) return;
    final schoolCode = widget.session.normalizedSchoolCode;
    if (widget.session.enableRemoteSync && schoolCode.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('학교 코드가 설정되지 않아 급식 호출을 전송할 수 없습니다.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    setState(() => _sendingCall = true);

    var synced = !widget.session.enableRemoteSync;
    int? lastStatus;
    if (widget.session.enableRemoteSync) {
      final client = widget.httpClient ?? http.Client();
      try {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final parts = targetKey.split(RegExp(r'[_-]'));
        final parsedGrade = parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 0) : 0;
        final parsedClass = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 0) : 0;
        final payload = <String, dynamic>{
          'schoolCode': schoolCode,
          'schoolId': schoolCode,
          'grade': parsedGrade,
          'classNum': parsedClass,
          'classNo': parsedClass,
          'target': targetKey,
          'targetLabel': targetLabel,
          'cafeteria': cafeteria,
          'mealMessage': active ? msg : '',
          'message': active ? msg : '',
          'active': active,
          'called': active,
          'cancelled': !active,
          'sender': widget.session.teacherName,
          'updatedAt': nowMs,
          if (active) 'calledAt': nowMs,
          if (active) 'lastCalledAt': nowMs,
          if (active) 'calledBy': widget.session.teacherName,
          if (!active) 'cancelledAt': nowMs,
          if (!active) 'cancelledBy': widget.session.teacherName,
        };
        // Use PATCH so classroom presence fields (isOnline, lastActive) are preserved.
        final resp = await widget.session.rtdbRequestWithRetry(
          client,
          method: 'PATCH',
          relativePath:
              'eat_calls/${Uri.encodeComponent('${schoolCode}_$targetKey')}.json',
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        );
        lastStatus = resp.statusCode;
        synced = resp.statusCode >= 200 && resp.statusCode < 300;

        // Broadcast calls (ALL / HALL_n) must also mirror to meal_calls/{school}/latest.json
        // so classroom pollers receive whole-school / cafeteria-hall alerts.
        if (targetKey == 'ALL' || targetKey.startsWith('HALL_')) {
          final broadcastResp = await widget.session.rtdbRequestWithRetry(
            client,
            method: 'PATCH',
            relativePath: 'meal_calls/${Uri.encodeComponent(schoolCode)}/latest.json',
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              ...payload,
              'sentAt': nowMs,
              'title': '$targetLabel 급식 호출',
            }),
          );
          final broadcastOk = broadcastResp.statusCode >= 200 &&
              broadcastResp.statusCode < 300;
          synced = synced && broadcastOk;
          if (!broadcastOk) lastStatus = broadcastResp.statusCode;
        }
      } catch (_) {
        synced = false;
      } finally {
        if (widget.httpClient == null) client.close();
      }
    }

    final now = DateTime.now();
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    if (!mounted) return;
    setState(() {
      _sendingCall = false;
      _callLogs.insert(
        0,
        '[$hhmm] $targetLabel ($cafeteria급식실) ${active ? '호출 전송' : '호출 취소'}${synced ? '' : ' [동기화 실패${lastStatus != null ? ' $lastStatus' : ''}]'}',
      );
      if (_callLogs.length > 15) _callLogs.removeLast();
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          synced
              ? (active
                  ? '$targetLabel 급식 호출을 전송했습니다.'
                  : '$targetLabel 급식 호출을 취소했습니다.')
              : '$targetLabel 급식 호출 RTDB 동기화 실패${lastStatus != null ? ' (HTTP $lastStatus)' : ' (네트워크/인증 확인)'}',
        ),
        backgroundColor: !synced
            ? BodockColors.warning
            : (active ? BodockColors.orange : BodockColors.primary),
        behavior: SnackBarBehavior.floating,
        action: !synced
            ? SnackBarAction(
                label: '재시도',
                textColor: Colors.white,
                onPressed: () => _dispatchCall(
                  targetKey: targetKey,
                  targetLabel: targetLabel,
                  cafeteria: cafeteria,
                  active: active,
                ),
              )
            : null,
      ),
    );
  }

  Future<void> _callAllFiltered() async {
    final targets = _filteredRooms;
    for (final room in targets) {
      room['active'] = true;
    }
    final caf = _selectedCafeteria == 0 ? 1 : _selectedCafeteria;
    final label = _selectedCafeteria == 0
        ? '전체 급식실 (${targets.length}개 학급)'
        : '$_selectedCafeteria급식실 (${targets.length}개 학급)';
    await _dispatchCall(
      targetKey: _selectedCafeteria == 0 ? 'ALL' : 'HALL_$_selectedCafeteria',
      targetLabel: label,
      cafeteria: caf,
      active: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConsolePageHeader(
            icon: Icons.restaurant_rounded,
            title: '급식 · 호출 콘솔',
            subtitle:
                '오늘 급식 식단 · 알레르기 필터 · 메뉴 투표 및 1~3급식실 실시간 배식 호출',
            accentColor: BodockColors.orange,
            trailing: ConsoleBadge(
              label: _todayKey,
              color: BodockColors.cyan,
            ),
          ),
          const SizedBox(height: 16),
          _buildMealAndVotingCard(),
          const SizedBox(height: 16),
          _buildMealCallConsoleCard(),
        ],
      ),
    );
  }

  Widget _buildMealAndVotingCard() {
    const quickAllergens = [1, 2, 5, 6, 9, 10, 12, 13];
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.lunch_dining_rounded,
                  color: BodockColors.warning, size: 20),
              SizedBox(width: 8),
              Text(
                '오늘 급식 식단 · 알레르기 · 메뉴 투표',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: quickAllergens.map((code) {
              final selected = _selectedAllergens.contains(code);
              final label = BodockAllergenCatalog.nameOf(code) ?? '$code';
              return FilterChip(
                selected: selected,
                onSelected: (v) {
                  setState(() {
                    if (v) {
                      _selectedAllergens.add(code);
                    } else {
                      _selectedAllergens.remove(code);
                    }
                  });
                },
                backgroundColor: BodockColors.card,
                selectedColor: BodockColors.danger.withValues(alpha: 0.24),
                side: BorderSide(
                  color: selected ? BodockColors.danger : BodockColors.border,
                ),
                label: Text(
                  '$code.$label',
                  style: TextStyle(
                    color: selected
                        ? BodockColors.danger
                        : BodockColors.textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          ..._parsedDishes.map((dish) {
            final flagged = dish.allergyCodes
                .any((c) => _selectedAllergens.contains(c));
            final voteCount = _votes[dish.name] ?? 0;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: flagged ? BodockColors.danger : BodockColors.border,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              dish.name,
                              style: const TextStyle(
                                color: BodockColors.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (flagged) ...[
                              const SizedBox(width: 8),
                              const ConsoleBadge(
                                label: '주의 알레르기',
                                color: BodockColors.danger,
                              ),
                            ],
                          ],
                        ),
                        if (dish.hasAllergens) ...[
                          const SizedBox(height: 3),
                          Text(
                            '알레르기: ${dish.allergyNames.join(', ')}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _voteDish(dish.name),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BodockColors.cyan,
                      side: BorderSide(
                        color: BodockColors.cyan.withValues(alpha: 0.45),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    icon: const Icon(Icons.thumb_up_alt_rounded, size: 14),
                    label: Text(
                      '투표 $voteCount',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildMealCallConsoleCard() {
    final rooms = _filteredRooms;
    return ConsoleCard(
      borderColor: BodockColors.orange.withValues(alpha: 0.42),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.campaign_rounded,
                  color: BodockColors.orange, size: 20),
              SizedBox(width: 8),
              Text(
                '1~3급식실 실시간 급식 호출 콘솔',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _callMessageCtrl,
            decoration: consoleInputDecoration(
              label: '호출 안내 문구',
              hint: '예: 지금 급식실로 질서 있게 이동해 주세요!',
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ..._cafeteriaFilters.map((f) {
                final selected = _selectedCafeteria == f.id;
                return ChoiceChip(
                  selected: selected,
                  onSelected: (_) =>
                      setState(() => _selectedCafeteria = f.id),
                  backgroundColor: BodockColors.card,
                  selectedColor: BodockColors.orange.withValues(alpha: 0.24),
                  side: BorderSide(
                    color:
                        selected ? BodockColors.orange : BodockColors.border,
                  ),
                  label: Text(
                    f.label,
                    style: TextStyle(
                      color: selected
                          ? BodockColors.orange
                          : BodockColors.textSecondary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                );
              }),
              FilledButton.icon(
                onPressed: _sendingCall ? null : _callAllFiltered,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.orange,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.notifications_active_rounded, size: 17),
                label: const Text(
                  '전체 동시 호출',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: rooms.map((room) {
              final g = room['grade'] as int;
              final c = room['classNo'] as int;
              final caf = room['cafeteria'] as int;
              final active = room['active'] == true;
              return Container(
                width: 210,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: active
                        ? BodockColors.orange
                        : BodockColors.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '$g학년 $c반',
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Spacer(),
                        ConsoleBadge(
                          label: '$caf급식실',
                          color: BodockColors.cyan,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: _sendingCall
                                ? null
                                : () {
                                    room['active'] = true;
                                    _dispatchCall(
                                      targetKey: '${g}_$c',
                                      targetLabel: '$g학년 $c반',
                                      cafeteria: caf,
                                      active: true,
                                    );
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: BodockColors.orange,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              minimumSize: const Size(0, 34),
                            ),
                            child: Text(
                              active ? '호출 중' : '호출',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          onPressed: _sendingCall
                              ? null
                              : () {
                                  room['active'] = false;
                                  _dispatchCall(
                                    targetKey: '${g}_$c',
                                    targetLabel: '$g학년 $c반',
                                    cafeteria: caf,
                                    active: false,
                                  );
                                },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: BodockColors.textSecondary,
                            side: const BorderSide(color: BodockColors.border),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            minimumSize: const Size(0, 34),
                          ),
                          child: const Text(
                            '취소',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConsoleNumberStepper(
                label: '학년',
                value: _manualGrade,
                min: 1,
                max: 6,
                onChanged: (v) => setState(() => _manualGrade = v),
              ),
              ConsoleNumberStepper(
                label: '반',
                value: _manualClass,
                min: 1,
                max: 15,
                onChanged: (v) => setState(() => _manualClass = v),
              ),
              FilledButton.icon(
                onPressed: _sendingCall
                    ? null
                    : () => _dispatchCall(
                          targetKey: '${_manualGrade}_$_manualClass',
                          targetLabel: '$_manualGrade학년 $_manualClass반',
                          cafeteria:
                              _selectedCafeteria == 0 ? 1 : _selectedCafeteria,
                          active: true,
                        ),
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.send_rounded, size: 16),
                label: const Text('직접 학급 호출'),
              ),
            ],
          ),
          if (_callLogs.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text(
              '최근 호출 기록',
              style: TextStyle(
                color: BodockColors.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            ..._callLogs.take(5).map(
                  (log) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      log,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
          ],
        ],
      ),
    );
  }
}
