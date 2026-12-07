import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// Bo-dock Class Tools Modal (Timer, Random Picker, 4-op Calculator).
/// Accessible directly from the home bottom bar or floating tools trigger.
class BodockClassToolsModal extends StatefulWidget {
  final int initialTab; // 0: Timer, 1: Random Picker, 2: Calculator

  const BodockClassToolsModal({super.key, this.initialTab = 0});

  static Future<void> show(BuildContext context, {int initialTab = 0}) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: const Color(0xFF0F172A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: 460,
          height: 520,
          child: BodockClassToolsModal(initialTab: initialTab),
        ),
      ),
    );
  }

  @override
  State<BodockClassToolsModal> createState() => _BodockClassToolsModalState();
}

class _BodockClassToolsModalState extends State<BodockClassToolsModal> {
  late int _tabIndex;

  // Timer state
  int _timerSeconds = 0;
  bool _timerRunning = false;
  bool _timerFullscreen = false;
  Timer? _ticker;

  // Random picker state
  int _studentCount = 30;
  int? _pickedNumber;
  bool _rolling = false;
  Timer? _rollTimer;

  // 4-op Calculator state
  String _calcDisplay = '0';
  double? _calcFirst;
  String? _calcOp;
  bool _calcResetNext = false;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab.clamp(0, 2);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _rollTimer?.cancel();
    super.dispose();
  }

  void _addTimerMinutes(int minutes) {
    setState(() => _timerSeconds += minutes * 60);
  }

  void _toggleTimer() {
    if (_timerRunning) {
      _ticker?.cancel();
      setState(() => _timerRunning = false);
      return;
    }
    if (_timerSeconds <= 0) return;
    setState(() => _timerRunning = true);
    _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_timerSeconds <= 1) {
        t.cancel();
        setState(() {
          _timerSeconds = 0;
          _timerRunning = false;
        });
      } else {
        setState(() => _timerSeconds--);
      }
    });
  }

  void _resetTimer() {
    _ticker?.cancel();
    setState(() {
      _timerSeconds = 0;
      _timerRunning = false;
    });
  }

  String _formatTimer(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _startRandomDraw() {
    if (_rolling || _studentCount < 1) return;
    final rng = Random();
    var ticks = 0;
    setState(() => _rolling = true);
    _rollTimer?.cancel();
    _rollTimer = Timer.periodic(const Duration(milliseconds: 60), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      ticks++;
      setState(() {
        _pickedNumber = rng.nextInt(_studentCount) + 1;
        if (ticks >= 14) {
          _rolling = false;
          t.cancel();
        }
      });
    });
  }

  void _pressCalcKey(String key) {
    setState(() {
      if (key == 'C') {
        _calcDisplay = '0';
        _calcFirst = null;
        _calcOp = null;
        _calcResetNext = false;
        return;
      }
      if (key == '+' || key == '-' || key == '×' || key == '÷') {
        _calcFirst = double.tryParse(_calcDisplay) ?? 0;
        _calcOp = key;
        _calcResetNext = true;
        return;
      }
      if (key == '=') {
        if (_calcFirst == null || _calcOp == null) return;
        final second = double.tryParse(_calcDisplay) ?? 0;
        double res = 0;
        switch (_calcOp) {
          case '+':
            res = _calcFirst! + second;
          case '-':
            res = _calcFirst! - second;
          case '×':
            res = _calcFirst! * second;
          case '÷':
            res = second == 0 ? double.nan : _calcFirst! / second;
        }
        if (res.isNaN || res.isInfinite) {
          _calcDisplay = '오류';
        } else {
          _calcDisplay = res == res.roundToDouble()
              ? res.toInt().toString()
              : res.toStringAsFixed(4).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
        }
        _calcFirst = null;
        _calcOp = null;
        _calcResetNext = true;
        return;
      }
      if (_calcResetNext || _calcDisplay == '0' || _calcDisplay == '오류') {
        _calcDisplay = key == '.' ? '0.' : key;
        _calcResetNext = false;
      } else {
        if (key == '.' && _calcDisplay.contains('.')) return;
        _calcDisplay += key;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_timerFullscreen && _tabIndex == 0) {
      return Scaffold(
        backgroundColor: const Color(0xFF020617),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                _formatTimer(_timerSeconds),
                style: const TextStyle(
                  fontSize: 96,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                children: [
                  ElevatedButton(
                    onPressed: _toggleTimer,
                    child: Text(_timerRunning ? '일시정지' : '시작'),
                  ),
                  OutlinedButton(
                    onPressed: _resetTimer,
                    child: const Text('초기화'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _timerFullscreen = false),
                    child: const Text('전체화면 닫기'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                '수업 도구',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, color: Colors.white70),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('타이머'), icon: Icon(Icons.timer_outlined)),
              ButtonSegment(value: 1, label: Text('랜덤 뽑기'), icon: Icon(Icons.casino_outlined)),
              ButtonSegment(value: 2, label: Text('계산기'), icon: Icon(Icons.calculate_outlined)),
            ],
            selected: {_tabIndex},
            onSelectionChanged: (s) => setState(() => _tabIndex = s.first),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: switch (_tabIndex) {
              0 => _buildTimerTab(),
              1 => _buildRandomTab(),
              _ => _buildCalculatorTab(),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTimerTab() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          _formatTimer(_timerSeconds),
          style: const TextStyle(
            fontSize: 64,
            fontWeight: FontWeight.w800,
            color: Color(0xFF38BDF8),
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonal(onPressed: () => _addTimerMinutes(1), child: const Text('+1분')),
            FilledButton.tonal(onPressed: () => _addTimerMinutes(3), child: const Text('+3분')),
            FilledButton.tonal(onPressed: () => _addTimerMinutes(5), child: const Text('+5분')),
          ],
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 10,
          children: [
            FilledButton.icon(
              onPressed: _toggleTimer,
              icon: Icon(_timerRunning ? Icons.pause : Icons.play_arrow),
              label: Text(_timerRunning ? '일시정지' : '시작'),
            ),
            OutlinedButton.icon(
              onPressed: _resetTimer,
              icon: const Icon(Icons.refresh),
              label: const Text('초기화'),
            ),
            IconButton(
              tooltip: '전체화면',
              onPressed: () => setState(() => _timerFullscreen = true),
              icon: const Icon(Icons.fullscreen, color: Colors.white70),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRandomTab() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('학생 수', style: TextStyle(color: Colors.white70, fontSize: 15)),
            const SizedBox(width: 12),
            IconButton(
              onPressed: () => setState(() {
                if (_studentCount > 1) _studentCount--;
              }),
              icon: const Icon(Icons.remove_circle_outline, color: Colors.white70),
            ),
            Text(
              '$_studentCount명',
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
            ),
            IconButton(
              onPressed: () => setState(() {
                if (_studentCount < 60) _studentCount++;
              }),
              icon: const Icon(Icons.add_circle_outline, color: Colors.white70),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Container(
          width: 130,
          height: 130,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF1E293B),
            border: Border.all(color: const Color(0xFF38BDF8), width: 3),
          ),
          child: Text(
            _pickedNumber == null ? '?' : '$_pickedNumber',
            style: const TextStyle(
              fontSize: 48,
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _rolling ? null : _startRandomDraw,
          icon: const Icon(Icons.casino),
          label: Text(_rolling ? '추첨 중...' : '랜덤 뽑기'),
        ),
      ],
    );
  }

  Widget _buildCalculatorTab() {
    const keys = [
      ['7', '8', '9', '÷'],
      ['4', '5', '6', '×'],
      ['1', '2', '3', '-'],
      ['C', '0', '.', '+'],
    ];
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            _calcDisplay,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Column(
            children: [
              for (final row in keys)
                Expanded(
                  child: Row(
                    children: [
                      for (final k in row)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: ElevatedButton(
                              onPressed: () => _pressCalcKey(k),
                              child: Text(k, style: const TextStyle(fontSize: 18)),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton(
                  onPressed: () => _pressCalcKey('='),
                  child: const Text('=', style: TextStyle(fontSize: 20)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
