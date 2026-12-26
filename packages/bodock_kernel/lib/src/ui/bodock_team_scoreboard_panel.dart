import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/bodock_accessibility_theme.dart';
import '../theme/bodock_design_system.dart';

/// SharedPreferences key used to persist classroom team scoreboard state.
const String kBodockScoreboardStateKey = 'bodock_scoreboard_state_v1';

/// Classroom team scoreboard panel with persistent scores, +/- controls,
/// confirmation-guarded reset, keyboard shortcuts (1-6 / Numpad1-6 +1, R reset),
/// >=48dp touch targets, and high-contrast / reduced-motion support (O-2).
class BodockTeamScoreboardPanel extends StatefulWidget {
  const BodockTeamScoreboardPanel({
    super.key,
    this.initialTeamCount = 4,
    this.persistState = true,
  });

  final int initialTeamCount;
  final bool persistState;

  @override
  State<BodockTeamScoreboardPanel> createState() =>
      _BodockTeamScoreboardPanelState();
}

class _BodockTeamScoreboardPanelState extends State<BodockTeamScoreboardPanel> {
  static const List<Color> _teamColors = <Color>[
    Color(0xFF3B82F6),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
    Color(0xFF8B5CF6),
    Color(0xFF06B6D4),
  ];

  late int _teamCount;
  late List<int> _scores;
  bool _userInteracted = false;

  @override
  void initState() {
    super.initState();
    _teamCount = widget.initialTeamCount.clamp(2, 6);
    _scores = List<int>.filled(_teamCount, 0);
    if (widget.persistState) {
      unawaited(_restoreState());
    }
  }

  Future<void> _restoreState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kBodockScoreboardStateKey);
      if (raw == null || raw.trim().isEmpty || !mounted || _userInteracted) {
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final rawCount = decoded['teamCount'];
      final savedCount = (rawCount is num && rawCount.isFinite) ? rawCount.toInt() : null;
      final rawScores = decoded['scores'];
      final nextCount = (savedCount != null && savedCount >= 2 && savedCount <= 6)
          ? savedCount
          : _teamCount;
      final parsedScores = rawScores is List
          ? rawScores
              .map((e) => (e is num && e.isFinite) ? e.toInt().clamp(0, 999) : 0)
              .toList()
          : null;
      if (!mounted || _userInteracted) return;
      setState(() {
        _teamCount = nextCount;
        if (parsedScores != null) {
          if (parsedScores.length >= nextCount) {
            _scores = parsedScores.take(nextCount).toList();
          } else {
            _scores = List<int>.generate(
              nextCount,
              (i) => i < parsedScores.length ? parsedScores[i] : 0,
            );
          }
        }
      });
    } catch (err) {
      debugPrint('[BodockTeamScoreboardPanel] suppressed error: $err');
    }
  }

  Future<void> _saveState() async {
    if (!widget.persistState) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        kBodockScoreboardStateKey,
        jsonEncode(<String, dynamic>{
          'teamCount': _teamCount,
          'scores': _scores,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (err) {
      debugPrint('[BodockTeamScoreboardPanel] suppressed error: $err');
    }
  }

  void _adjustScore(int index, int delta) {
    if (index < 0 || index >= _scores.length) return;
    _userInteracted = true;
    setState(() {
      _scores[index] = (_scores[index] + delta).clamp(0, 999);
    });
    unawaited(_saveState());
  }

  void _setTeamCount(int nextCount) {
    final clamped = nextCount.clamp(2, 6);
    if (clamped == _teamCount) return;
    _userInteracted = true;
    setState(() {
      _teamCount = clamped;
      _scores = List<int>.generate(
        clamped,
        (i) => i < _scores.length ? _scores[i] : 0,
      );
    });
    unawaited(_saveState());
  }

  Future<void> _confirmResetScores() async {
    final hasAnyScore = _scores.any((s) => s > 0);
    if (hasAnyScore) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('모둠 점수 초기화'),
          content: const Text('모든 모둠의 점수를 0점으로 초기화할까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('bodock_scoreboard_reset_confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('초기화'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _userInteracted = true;
    setState(() {
      _scores = List<int>.filled(_teamCount, 0);
    });
    unawaited(_saveState());
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = bodockHighContrastOf(context);
    return FocusTraversalGroup(
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.keyR): () =>
              unawaited(_confirmResetScores()),
          const SingleActivator(LogicalKeyboardKey.digit1): () =>
              _adjustScore(0, 1),
          const SingleActivator(LogicalKeyboardKey.digit2): () =>
              _adjustScore(1, 1),
          const SingleActivator(LogicalKeyboardKey.digit3): () =>
              _adjustScore(2, 1),
          const SingleActivator(LogicalKeyboardKey.digit4): () =>
              _adjustScore(3, 1),
          const SingleActivator(LogicalKeyboardKey.digit5): () =>
              _adjustScore(4, 1),
          const SingleActivator(LogicalKeyboardKey.digit6): () =>
              _adjustScore(5, 1),
          const SingleActivator(LogicalKeyboardKey.numpad1): () =>
              _adjustScore(0, 1),
          const SingleActivator(LogicalKeyboardKey.numpad2): () =>
              _adjustScore(1, 1),
          const SingleActivator(LogicalKeyboardKey.numpad3): () =>
              _adjustScore(2, 1),
          const SingleActivator(LogicalKeyboardKey.numpad4): () =>
              _adjustScore(3, 1),
          const SingleActivator(LogicalKeyboardKey.numpad5): () =>
              _adjustScore(4, 1),
          const SingleActivator(LogicalKeyboardKey.numpad6): () =>
              _adjustScore(5, 1),
        },
        child: Focus(
          autofocus: false,
          child: ListView(
            key: const Key('bodock_team_scoreboard_panel'),
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '모둠 점수판',
                      style: TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [2, 3, 4, 5, 6].map((count) {
                      return SizedBox(
                        height: 44,
                        child: ChoiceChip(
                          key: Key('bodock_scoreboard_teams_$count'),
                          label: Text('$count모둠'),
                          selected: _teamCount == count,
                          onSelected: (_) => _setTeamCount(count),
                        ),
                      );
                    }).toList(growable: false),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('bodock_scoreboard_reset_button'),
                    onPressed: () => unawaited(_confirmResetScores()),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('초기화'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: List<Widget>.generate(_teamCount, (index) {
                  final color = _teamColors[index % _teamColors.length];
                  final score = _scores[index];
                  return SizedBox(
                    width: 210,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.fromBorderSide(
                          bodockBorderSide(
                            context,
                            color.withValues(alpha: highContrast ? 1.0 : 0.45),
                          ),
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            '${index + 1}모둠',
                            style: TextStyle(
                              color: color,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '$score',
                            key: Key('bodock_scoreboard_score_$index'),
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontSize: 36,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              OutlinedButton(
                                key: Key('bodock_scoreboard_minus_$index'),
                                onPressed: () => _adjustScore(index, -1),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                child: const Text(
                                  '-1',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                              ),
                              const SizedBox(width: 10),
                              FilledButton(
                                key: Key('bodock_scoreboard_plus_$index'),
                                onPressed: () => _adjustScore(index, 1),
                                style: FilledButton.styleFrom(
                                  backgroundColor: color,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(48, 48),
                                ),
                                child: const Text(
                                  '+1',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
