import 'dart:math';

import 'package:flutter/material.dart';

import '../theme/bodock_design_system.dart';

/// Boardest-parity RandomDock panel supporting both:
/// 1. Student number picker (range, pick count, exclude-picked toggle, history, reset)
/// 2. Classroom dice (1~3 dice with sum display)
class BodockRandomDicePanel extends StatefulWidget {
  const BodockRandomDicePanel({super.key});

  @override
  State<BodockRandomDicePanel> createState() => _BodockRandomDicePanelState();
}

class _BodockRandomDicePanelState extends State<BodockRandomDicePanel> {
  final Random _rng = Random();

  bool _diceMode = false;

  // Student number picker state
  int _minNumber = 1;
  int _maxNumber = 30;
  int _pickCount = 1;
  bool _excludePicked = true;
  List<int> _currentPicks = const <int>[];
  final List<int> _pickHistory = <int>[];
  int _pickEpoch = 0;

  // Classroom dice state
  int _diceCount = 1;
  List<int> _diceValues = const <int>[1];
  int _diceEpoch = 0;

  List<int> get _availablePool {
    final pool = <int>[];
    for (var n = _minNumber; n <= _maxNumber; n++) {
      if (!_excludePicked || !_pickHistory.contains(n)) {
        pool.add(n);
      }
    }
    return pool;
  }

  void _pickNumbers() {
    final pool = _availablePool;
    if (pool.isEmpty) return;
    pool.shuffle(_rng);
    final count = _pickCount.clamp(1, pool.length);
    final picked = pool.take(count).toList()..sort();
    setState(() {
      _currentPicks = picked;
      _pickEpoch++;
      for (final n in picked.reversed) {
        if (_excludePicked) {
          _pickHistory.remove(n);
        }
        _pickHistory.insert(0, n);
      }
      if (_pickHistory.length > 40) {
        _pickHistory.removeRange(40, _pickHistory.length);
      }
    });
  }

  void _resetPicker() {
    setState(() {
      _currentPicks = const <int>[];
      _pickHistory.clear();
      _pickEpoch++;
    });
  }

  void _rollDice() {
    setState(() {
      _diceValues = List<int>.generate(_diceCount, (_) => _rng.nextInt(6) + 1);
      _diceEpoch++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final totalRange = (_maxNumber - _minNumber + 1).clamp(1, 200);
    final remaining = _availablePool.length;
    final diceSum = _diceValues.fold<int>(0, (sum, v) => sum + v);

    return ListView(
      key: const Key('bodock_random_root'),
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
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
                            '랜덤 번호 추첨 · 수업 주사위',
                            style: TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              key: const Key('bodock_random_mode_picker'),
                              label: const Text('번호 추첨'),
                              selected: !_diceMode,
                              onSelected: (_) =>
                                  setState(() => _diceMode = false),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 44,
                            child: ChoiceChip(
                              key: const Key('bodock_random_mode_dice'),
                              label: const Text('수업 주사위'),
                              selected: _diceMode,
                              onSelected: (_) =>
                                  setState(() => _diceMode = true),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  if (!_diceMode) ...[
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
                        duration: const Duration(milliseconds: 220),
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
                                  for (final n in _currentPicks)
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
                                        '$n번',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color:
                                              BodockSurfaceTokens.textPrimary,
                                          fontSize: 44,
                                          fontWeight: FontWeight.w900,
                                          fontFeatures: [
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
                        // Range selector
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
                                  setState(() {
                                    _maxNumber = v;
                                    _pickHistory.removeWhere((x) => x > v);
                                  });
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
                                  onSelected: (_) =>
                                      setState(() => _pickCount = count),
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
                                  '이미 뽑힌 번호 제외',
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
                            onChanged: (v) =>
                                setState(() => _excludePicked = v),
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
                                : _resetPicker,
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
                            '추첨 기록 (${_pickHistory.length})',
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
                          for (final n in _pickHistory)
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
                                '$n번',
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
                                setState(() {
                                  _diceCount = count;
                                  _diceValues = List<int>.filled(count, 1);
                                });
                              },
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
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
