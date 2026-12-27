import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/bodock_error_sanitizer.dart';
import '../theme/bodock_accessibility_theme.dart';
import '../theme/bodock_design_system.dart';

/// SharedPreferences key used to persist RandomDock roster, history, and groups.
const String kBodockRandomDockStateKey = 'bodock_randomdock_state_v1';

enum _RandomPanelMode { picker, groups, dice }

/// Boardest-parity RandomDock panel supporting:
/// 1. Student number / roster picker (range or saved student names, pick count,
///    exclude-picked toggle, persisted history, reset)
/// 2. Group assignment (2~5 groups, reshuffle, uses saved roster or 1..N)
/// 3. Classroom dice (1~3 dice with sum display)
class BodockRandomDicePanel extends StatefulWidget {
  const BodockRandomDicePanel({
    super.key,
    this.persistState = true,
  });

  final bool persistState;

  @override
  State<BodockRandomDicePanel> createState() => _BodockRandomDicePanelState();
}

class _BodockRandomDicePanelState extends State<BodockRandomDicePanel> {
  final Random _rng = Random();
  final TextEditingController _rosterController = TextEditingController();
  bool _userInteracted = false;

  _RandomPanelMode _mode = _RandomPanelMode.picker;

  // Student roster state
  List<String> _roster = <String>[];
  bool _showRosterEditor = false;

  // Student number / name picker state
  final int _minNumber = 1;
  int _maxNumber = 30;
  int _pickCount = 1;
  bool _excludePicked = true;
  List<String> _currentPicks = const <String>[];
  final List<String> _pickHistory = <String>[];
  int _pickEpoch = 0;

  // Group assignment state (2~5 groups)
  int _groupCount = 4;
  List<List<String>> _groups = const <List<String>>[];
  int _groupEpoch = 0;

  // Classroom dice state
  int _diceCount = 1;
  List<int> _diceValues = const <int>[1];
  int _diceEpoch = 0;

  /// BDK-R51-04 [X24]: tolerant integer reader for persisted picker state.
  /// Accepts int, finite double, or numeric string so one legacy/wrong-typed
  /// field can never abort the whole restore with a TypeError.
  static int? _asIntValue(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.isFinite ? raw.toInt() : null;
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.persistState) {
      unawaited(_restoreState());
    }
  }

  @override
  void dispose() {
    _rosterController.dispose();
    super.dispose();
  }

  List<String> get _allCandidates {
    if (_roster.isNotEmpty) {
      return List<String>.generate(
        _roster.length,
        (i) => '${i + 1}번 ${_roster[i]}',
      );
    }
    return List<String>.generate(
      (_maxNumber - _minNumber + 1).clamp(1, 200),
      (i) => '${_minNumber + i}번',
    );
  }

  List<String> get _availablePool {
    final all = _allCandidates;
    if (!_excludePicked) return List<String>.from(all);
    final pickedSet = _pickHistory.toSet();
    return all.where((item) => !pickedSet.contains(item)).toList();
  }

  Future<void> _restoreState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kBodockRandomDockStateKey);
      if (raw == null || raw.trim().isEmpty || !mounted || _userInteracted) {
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      final restoredRoster = decoded['roster'] is List
          ? (decoded['roster'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : <String>[];
      final restoredHistory = decoded['pickHistory'] is List
          ? (decoded['pickHistory'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .take(40)
              .toList()
          : <String>[];
      final restoredGroups = <List<String>>[];
      if (decoded['groups'] is List) {
        for (final g in decoded['groups'] as List) {
          if (g is List) {
            restoredGroups.add(
              g
                  .map((e) => e.toString().trim())
                  .where((e) => e.isNotEmpty)
                  .toList(),
            );
          }
        }
      }

      if (!mounted || _userInteracted) return;
      setState(() {
        _roster = restoredRoster;
        _rosterController.text = restoredRoster.join('\n');
        final savedMax = _asIntValue(decoded['maxNumber']);
        if (savedMax != null &&
            const [15, 20, 25, 30, 35, 40, 45, 50].contains(savedMax)) {
          _maxNumber = savedMax;
        }
        final savedPickCount = _asIntValue(decoded['pickCount']);
        if (savedPickCount != null &&
            const [1, 2, 3, 5].contains(savedPickCount)) {
          _pickCount = savedPickCount;
        }
        if (decoded['excludePicked'] is bool) {
          _excludePicked = decoded['excludePicked'] as bool;
        }
        _pickHistory
          ..clear()
          ..addAll(restoredHistory);
        final savedGroupCount = _asIntValue(decoded['groupCount']);
        if (savedGroupCount != null && savedGroupCount >= 2 && savedGroupCount <= 5) {
          _groupCount = savedGroupCount;
        }
        _groups = restoredGroups;
        final savedDiceCount = _asIntValue(decoded['diceCount']);
        if (savedDiceCount != null && savedDiceCount >= 1 && savedDiceCount <= 3) {
          _diceCount = savedDiceCount;
          _diceValues = List<int>.filled(savedDiceCount, 1);
        }
        if (decoded['currentPicks'] is List) {
          _currentPicks = (decoded['currentPicks'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
        } else if (_pickHistory.isNotEmpty) {
          _currentPicks = <String>[_pickHistory.first];
        }
        if (decoded['diceValues'] is List) {
          final parsedDice = (decoded['diceValues'] as List)
              .map((e) => e is num ? e.toInt() : 1)
              .map((v) => v.clamp(1, 6))
              .toList();
          if (parsedDice.length == _diceCount) {
            _diceValues = parsedDice;
          }
        }

      });
    } catch (e) {
      debugPrint(
        '[BodockRandomDicePanel] restore state failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  Future<void> _saveState() async {
    if (!widget.persistState) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        'roster': _roster,
        'maxNumber': _maxNumber,
        'pickCount': _pickCount,
        'excludePicked': _excludePicked,
        'currentPicks': _currentPicks,
        'pickHistory': _pickHistory,
        'groupCount': _groupCount,
        'groups': _groups,
        'diceCount': _diceCount,
        'diceValues': _diceValues,
        'mode': _mode.name,
      };
      await prefs.setString(kBodockRandomDockStateKey, jsonEncode(payload));
    } catch (e) {
      debugPrint(
        '[BodockRandomDicePanel] save state failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  void _saveRosterFromInput() {
    _userInteracted = true;
    final parsed = _rosterController.text
        .split(RegExp(r'[\n,]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    setState(() {
      _roster = parsed;
      _currentPicks = const <String>[];
      _pickHistory.clear();
      _groups = const <List<String>>[];
      _showRosterEditor = false;
    });
    unawaited(_saveState());
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          parsed.isEmpty
              ? '학생 명단을 비웠습니다 (번호 범위 모드).'
              : '학생 명단 ${parsed.length}명을 저장했습니다.',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _confirmClearRoster() async {
    if (_roster.isNotEmpty || _rosterController.text.trim().isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('학생 명단 비우기'),
          content: const Text('저장된 학생 명단과 뽑기 기록을 모두 지울까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('bodock_random_clear_roster_confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('비우기'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _clearRoster();
  }

  void _clearRoster() {
    _userInteracted = true;
    _rosterController.clear();
    setState(() {
      _roster = <String>[];
      _currentPicks = const <String>[];
      _pickHistory.clear();
      _groups = const <List<String>>[];
    });
    unawaited(_saveState());
  }

  void _pickNumbers() {
    final pool = _availablePool;
    if (pool.isEmpty) return;
    _userInteracted = true;
    pool.shuffle(_rng);
    final count = _pickCount.clamp(1, pool.length);
    final picked = pool.take(count).toList();
    setState(() {
      _currentPicks = picked;
      _pickEpoch++;
      for (final item in picked.reversed) {
        if (_excludePicked) {
          _pickHistory.remove(item);
        }
        _pickHistory.insert(0, item);
      }
      if (_pickHistory.length > 40) {
        _pickHistory.removeRange(40, _pickHistory.length);
      }
    });
    unawaited(_saveState());
  }

  Future<void> _confirmResetPicker() async {
    if (_pickHistory.isNotEmpty || _currentPicks.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('뽑기 기록 초기화'),
          content: const Text('최근 뽑기 결과와 제외 기록을 모두 초기화할까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('bodock_random_reset_confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('초기화'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _resetPicker();
  }

  void _resetPicker() {
    _userInteracted = true;
    setState(() {
      _currentPicks = const <String>[];
      _pickHistory.clear();
      _pickEpoch++;
    });
    unawaited(_saveState());
  }

  void _shuffleGroups() {
    final members = _allCandidates;
    if (members.isEmpty) return;
    _userInteracted = true;
    final shuffled = List<String>.from(members)..shuffle(_rng);
    final count = _groupCount.clamp(2, 5);
    final buckets = List<List<String>>.generate(count, (_) => <String>[]);
    for (var i = 0; i < shuffled.length; i++) {
      buckets[i % count].add(shuffled[i]);
    }
    setState(() {
      _groups = buckets;
      _groupEpoch++;
    });
    unawaited(_saveState());
  }

  void _rollDice() {
    _userInteracted = true;
    setState(() {
      _diceValues = List<int>.generate(_diceCount, (_) => _rng.nextInt(6) + 1);
      _diceEpoch++;
    });
    unawaited(_saveState());
  }

  Widget _buildRosterEditorCard() {
    return Container(
      key: const Key('bodock_random_roster_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BodockSurfaceTokens.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockSurfaceTokens.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.groups_rounded,
                size: 16,
                color: BodockSurfaceTokens.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _roster.isNotEmpty
                      ? '학생 명단 (${_roster.length}명 저장됨)'
                      : '학생 명단 (미설정 · 번호 범위 사용 중)',
                  style: const TextStyle(
                    color: BodockSurfaceTokens.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                key: const Key('bodock_random_roster_toggle'),
                onPressed: () =>
                    setState(() => _showRosterEditor = !_showRosterEditor),
                style: TextButton.styleFrom(
                  foregroundColor: BodockSurfaceTokens.accent,
                  minimumSize: const Size(48, 48),
                ),
                icon: Icon(
                  _showRosterEditor
                      ? Icons.expand_less_rounded
                      : Icons.edit_note_rounded,
                  size: 18,
                ),
                label: Text(_showRosterEditor ? '접기' : '명단 편집'),
              ),
            ],
          ),
          if (_showRosterEditor) ...[
            const SizedBox(height: 10),
            TextField(
              key: const Key('bodock_random_roster_input'),
              controller: _rosterController,
              maxLines: 4,
              minLines: 3,
              style: const TextStyle(
                color: BodockSurfaceTokens.textPrimary,
                fontSize: 13.5,
              ),
              decoration: const InputDecoration(
                hintText: '학생 이름을 줄바꿈 또는 쉼표(,)로 구분해 입력하세요\n예: 김민준, 이서연, 박도윤',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                if (_roster.isNotEmpty)
                  OutlinedButton(
                    key: const Key('bodock_random_roster_clear'),
                    onPressed: () => unawaited(_confirmClearRoster()),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BodockSurfaceTokens.danger,
                      side: BorderSide(
                        color: BodockSurfaceTokens.danger.withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Text('명단 비우기'),
                  ),
                FilledButton.icon(
                  key: const Key('bodock_random_roster_save'),
                  onPressed: _saveRosterFromInput,
                  style: FilledButton.styleFrom(
                    backgroundColor: BodockSurfaceTokens.accent,
                    foregroundColor: BodockSurfaceTokens.onAccent,
                  ),
                  icon: const Icon(Icons.save_rounded, size: 16),
                  label: const Text('명단 저장'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalRange = _allCandidates.length;
    final remaining = _availablePool.length;
    final diceSum = _diceValues.fold<int>(0, (sum, v) => sum + v);

    return ListView(
      key: const Key('bodock_random_root'),
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: BodockSurfaceTokens.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: BodockSurfaceTokens.outline),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header + mode toggle
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.casino_rounded,
                            color: BodockSurfaceTokens.accent,
                            size: 22,
                          ),
                          SizedBox(width: 8),
                          Text(
                            '랜덤 뽑기 · 모둠 편성 · 주사위',
                            style: TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              key: const Key('bodock_random_mode_picker'),
                              label: const Text('번호 추첨'),
                              selected: _mode == _RandomPanelMode.picker,
                              onSelected: (_) => setState(
                                () => _mode = _RandomPanelMode.picker,
                              ),
                            ),
                          ),
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              key: const Key('bodock_random_mode_groups'),
                              label: const Text('모둠 편성'),
                              selected: _mode == _RandomPanelMode.groups,
                              onSelected: (_) => setState(
                                () => _mode = _RandomPanelMode.groups,
                              ),
                            ),
                          ),
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              key: const Key('bodock_random_mode_dice'),
                              label: const Text('수업 주사위'),
                              selected: _mode == _RandomPanelMode.dice,
                              onSelected: (_) => setState(
                                () => _mode = _RandomPanelMode.dice,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  if (_mode == _RandomPanelMode.picker ||
                      _mode == _RandomPanelMode.groups) ...[
                    _buildRosterEditorCard(),
                    const SizedBox(height: 16),
                  ],

                  if (_mode == _RandomPanelMode.picker) ...[
                    // Big result showcase
                    Container(
                      key: const Key('bodock_random_result_box'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 28,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.surfaceAlt,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _currentPicks.isNotEmpty
                              ? BodockSurfaceTokens.accent
                                  .withValues(alpha: 0.55)
                              : BodockSurfaceTokens.outline,
                          width: 1.4,
                        ),
                      ),
                      child: AnimatedSwitcher(
                        duration: bodockMotionDuration(context, const Duration(milliseconds: 220)),
                        child: _currentPicks.isEmpty
                            ? const Column(
                                key: ValueKey('empty_pick'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '—',
                                    style: TextStyle(
                                      color: BodockSurfaceTokens.accent,
                                      fontSize: 64,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  SizedBox(height: 6),
                                  Text(
                                    '아래 추첨하기 버튼을 눌러 발표자를 뽑아보세요',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: BodockSurfaceTokens.textSecondary,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              )
                            : Wrap(
                                key: ValueKey('pick_$_pickEpoch'),
                                spacing: 14,
                                runSpacing: 14,
                                alignment: WrapAlignment.center,
                                children: [
                                  for (final item in _currentPicks)
                                    Container(
                                      constraints: const BoxConstraints(
                                        minWidth: 108,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 20,
                                        vertical: 14,
                                      ),
                                      decoration: BoxDecoration(
                                        color: BodockSurfaceTokens.accent
                                            .withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: BodockSurfaceTokens.accent,
                                          width: 1.8,
                                        ),
                                      ),
                                      child: Text(
                                        item,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color:
                                              BodockSurfaceTokens.textPrimary,
                                          fontSize:
                                              _roster.isNotEmpty ? 30 : 44,
                                          fontWeight: FontWeight.w900,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Range, Count & Exclude Controls
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (_roster.isEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: BodockSurfaceTokens.surfaceAlt,
                              borderRadius: BorderRadius.circular(12),
                              border:
                                  Border.all(color: BodockSurfaceTokens.outline),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  '번호 범위',
                                  style: TextStyle(
                                    color: BodockSurfaceTokens.textSecondary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                const Text(
                                  '1 ~',
                                  style: TextStyle(
                                    color: BodockSurfaceTokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                DropdownButton<int>(
                                  key: const Key('bodock_random_max_dropdown'),
                                  value: _maxNumber,
                                  underline: const SizedBox.shrink(),
                                  dropdownColor: BodockSurfaceTokens.surface,
                                  items: const [15, 20, 25, 30, 35, 40, 45, 50]
                                      .map(
                                        (n) => DropdownMenuItem<int>(
                                          value: n,
                                          child: Text('$n번'),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) {
                                    if (v == null) return;
                                    _userInteracted = true;
                                    setState(() {
                                      _maxNumber = v;
                                      final validSet = _allCandidates.toSet();
                                      _pickHistory.removeWhere(
                                        (x) => !validSet.contains(x),
                                      );
                                    });
                                    unawaited(_saveState());
                                  },
                                ),
                              ],
                            ),
                          ),

                        // Pick count selector
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text(
                              '추첨 인원',
                              style: TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            for (final count in const [1, 2, 3, 5])
                              SizedBox(
                                height: 44,
                                child: ChoiceChip(
                                  key: Key('bodock_random_count_$count'),
                                  label: Text('$count명'),
                                  selected: _pickCount == count,
                                  onSelected: (_) {
                                    _userInteracted = true;
                                    setState(() => _pickCount = count);
                                    unawaited(_saveState());
                                  },
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Exclude-picked toggle & remaining counter
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.surfaceAlt,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: BodockSurfaceTokens.outline),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '이미 뽑힌 대상 제외',
                                  style: TextStyle(
                                    color: BodockSurfaceTokens.textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  _excludePicked
                                      ? '남은 인원 $remaining명 / 전체 $totalRange명'
                                      : '중복 허용 · 전체 $totalRange명 대상',
                                  style: const TextStyle(
                                    color: BodockSurfaceTokens.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            key: const Key('bodock_random_exclude_toggle'),
                            value: _excludePicked,
                            activeThumbColor: BodockSurfaceTokens.accent,
                            onChanged: (v) {
                              _userInteracted = true;
                              setState(() => _excludePicked = v);
                              unawaited(_saveState());
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Action buttons (>= 48px height)
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        SizedBox(
                          height: 50,
                          child: FilledButton.icon(
                            key: const Key('bodock_random_pick_button'),
                            onPressed: remaining > 0 ? _pickNumbers : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: BodockSurfaceTokens.accent,
                              foregroundColor: BodockSurfaceTokens.onAccent,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 28),
                            ),
                            icon: const Icon(Icons.casino_rounded),
                            label: Text(
                              remaining > 0 ? '추첨하기' : '모두 추첨 완료',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 50,
                          child: OutlinedButton.icon(
                            key: const Key('bodock_random_reset_button'),
                            onPressed: (_currentPicks.isEmpty &&
                                    _pickHistory.isEmpty)
                                ? null
                                : () => unawaited(_confirmResetPicker()),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: BodockSurfaceTokens.textPrimary,
                              side: const BorderSide(
                                color: BodockSurfaceTokens.outline,
                              ),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                            ),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('초기화'),
                          ),
                        ),
                      ],
                    ),

                    if (_pickHistory.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Icon(
                            Icons.history_rounded,
                            size: 16,
                            color: BodockSurfaceTokens.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '추첨 기록 (${_pickHistory.length}) · 자동 저장',
                            key: const Key('bodock_random_history_header'),
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final item in _pickHistory)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: BodockSurfaceTokens.surfaceAlt,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: BodockSurfaceTokens.outline,
                                ),
                              ),
                              child: Text(
                                item,
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ] else if (_mode == _RandomPanelMode.groups) ...[
                    // Group Assignment Mode (2~5 groups, reshuffle)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          '모둠 수',
                          style: TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        for (final count in const [2, 3, 4, 5])
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              key: Key('bodock_random_group_count_$count'),
                              label: Text('$count모둠'),
                              selected: _groupCount == count,
                              onSelected: (_) {
                                _userInteracted = true;
                                setState(() => _groupCount = count);
                                unawaited(_saveState());
                              },
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: SizedBox(
                        height: 50,
                        child: FilledButton.icon(
                          key: const Key('bodock_random_group_shuffle_button'),
                          onPressed: _shuffleGroups,
                          style: FilledButton.styleFrom(
                            backgroundColor: BodockSurfaceTokens.accent,
                            foregroundColor: BodockSurfaceTokens.onAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 26),
                          ),
                          icon: const Icon(Icons.shuffle_rounded),
                          label: Text(
                            _groups.isEmpty ? '모둠 편성하기' : '다시 섞기',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (_groups.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: BodockSurfaceTokens.outline),
                        ),
                        child: Text(
                          '전체 $totalRange명을 $_groupCount개 모둠으로 무작위 편성합니다.\n위의 "모둠 편성하기" 버튼을 눌러주세요.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 13.5,
                            height: 1.5,
                          ),
                        ),
                      )
                    else
                      AnimatedSwitcher(
                        duration: bodockMotionDuration(context, const Duration(milliseconds: 220)),
                        child: Wrap(
                          key: ValueKey('groups_$_groupEpoch'),
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            for (var i = 0; i < _groups.length; i++)
                              Container(
                                key: Key('bodock_random_group_card_${i + 1}'),
                                width: 220,
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: BodockSurfaceTokens.surfaceAlt,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: BodockSurfaceTokens.accent
                                        .withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          '${i + 1}모둠',
                                          style: const TextStyle(
                                            color: BodockSurfaceTokens.accent,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        Text(
                                          '${_groups[i].length}명',
                                          style: const TextStyle(
                                            color: BodockSurfaceTokens
                                                .textSecondary,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final member in _groups[i])
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color:
                                                  BodockSurfaceTokens.surface,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color:
                                                    BodockSurfaceTokens.outline,
                                              ),
                                            ),
                                            child: Text(
                                              member,
                                              style: const TextStyle(
                                                color: BodockSurfaceTokens
                                                    .textPrimary,
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                              ),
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
                  ] else ...[
                    // Classroom Dice Mode (Boardest ClassroomDiceModal parity)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final count in const [1, 2, 3])
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              key: Key('bodock_dice_count_$count'),
                              label: Text('주사위 $count개'),
                              selected: _diceCount == count,
                              onSelected: (_) {
                                _userInteracted = true;
                                setState(() {
                                  _diceCount = count;
                                  _diceValues = List<int>.filled(count, 1);
                                });
                                unawaited(_saveState());
                              },
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    AnimatedSwitcher(
                      duration: bodockMotionDuration(context, const Duration(milliseconds: 200)),
                      child: Wrap(
                        key: ValueKey('dice_$_diceEpoch'),
                        spacing: 16,
                        runSpacing: 16,
                        alignment: WrapAlignment.center,
                        children: [
                          for (final val in _diceValues)
                            Container(
                              width: 100,
                              height: 100,
                              decoration: BoxDecoration(
                                color: BodockSurfaceTokens.surfaceAlt,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: BodockSurfaceTokens.accent
                                      .withValues(alpha: 0.65),
                                  width: 2,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '$val',
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textPrimary,
                                  fontSize: 48,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_diceCount > 1)
                      Center(
                        child: Text(
                          '합계: $diceSum',
                          style: const TextStyle(
                            color: BodockSurfaceTokens.accent,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    const SizedBox(height: 20),
                    Center(
                      child: SizedBox(
                        height: 50,
                        child: FilledButton.icon(
                          key: const Key('bodock_dice_roll_button'),
                          onPressed: _rollDice,
                          style: FilledButton.styleFrom(
                            backgroundColor: BodockSurfaceTokens.accent,
                            foregroundColor: BodockSurfaceTokens.onAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                          ),
                          icon: const Icon(Icons.casino_rounded),
                          label: const Text(
                            '주사위 던지기',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
