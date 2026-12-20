import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_noise_audio_stub.dart'
    if (dart.library.js_interop) 'bodock_noise_audio_web.dart';

class _NoisePreset {
  const _NoisePreset({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.thresholdDb,
  });

  final String id;
  final String label;
  final String subtitle;
  final double thresholdDb;
}

/// Native Flutter UI for NoiseDock (교실 소음 측정기).
class BodockNoiseMeterPanel extends StatefulWidget {
  const BodockNoiseMeterPanel({super.key});

  @override
  State<BodockNoiseMeterPanel> createState() => _BodockNoiseMeterPanelState();
}

class _BodockNoiseMeterPanelState extends State<BodockNoiseMeterPanel> {
  static const String _prefsKey = 'bodock_noise_meter_state_v1';

  static const List<_NoisePreset> _presets = <_NoisePreset>[
    _NoisePreset(
      id: 'quiet',
      label: '자습 · 시험',
      subtitle: '조용한 집중',
      thresholdDb: 45,
    ),
    _NoisePreset(
      id: 'normal',
      label: '일반 수업',
      subtitle: '보통 대화',
      thresholdDb: 65,
    ),
    _NoisePreset(
      id: 'present',
      label: '모둠 · 발표',
      subtitle: '활발한 토론',
      thresholdDb: 80,
    ),
  ];

  final BodockNoiseAudioMonitor _monitor = BodockNoiseAudioMonitor();
  bool _listening = false;
  double _currentDb = 30;
  double _peakDb = 30;
  double _thresholdDb = 65;
  int _overLimitCount = 0;
  bool _wasOverLimit = false;
  String? _statusNotice;
  List<String> _peakLog = <String>[];

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  @override
  void dispose() {
    unawaited(_monitor.stop());
    super.dispose();
  }

  Future<void> _loadState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (!mounted) return;
      setState(() {
        final savedThreshold = (decoded['thresholdDb'] as num?)?.toDouble();
        if (savedThreshold != null) {
          _thresholdDb = savedThreshold.clamp(30.0, 100.0);
        }
        final savedLog = decoded['peakLog'];
        if (savedLog is List) {
          _peakLog = savedLog
              .map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .take(8)
              .toList();
        }
      });
    } catch (_) {}
  }

  Future<void> _saveState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(<String, dynamic>{
          'thresholdDb': _thresholdDb,
          'peakLog': _peakLog.take(8).toList(),
        }),
      );
    } catch (_) {}
  }

  Future<void> _toggleListening() async {
    if (_listening) {
      await _monitor.stop();
      if (!mounted) return;
      setState(() {
        _listening = false;
        _wasOverLimit = false;
      });
      return;
    }

    setState(() {
      _statusNotice = null;
    });
    final err = await _monitor.start(_onDecibelSample);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _listening = false;
        _statusNotice = err;
      });
      return;
    }
    setState(() {
      _listening = true;
      _statusNotice = null;
    });
  }

  void _onDecibelSample(double db) {
    if (!mounted) return;
    final over = db >= _thresholdDb;
    setState(() {
      _currentDb = db;
      if (db > _peakDb) {
        _peakDb = db;
      }
      if (over && !_wasOverLimit) {
        _overLimitCount++;
        final now = DateTime.now();
        final hh = now.hour.toString().padLeft(2, '0');
        final mm = now.minute.toString().padLeft(2, '0');
        final ss = now.second.toString().padLeft(2, '0');
        _peakLog = <String>[
          '$hh:$mm:$ss · ${db.round()} dB (기준 ${_thresholdDb.round()} dB 초과)',
          ..._peakLog,
        ].take(8).toList();
        unawaited(_saveState());
      }
      _wasOverLimit = over;
    });
  }

  void _setThreshold(double value) {
    setState(() {
      _thresholdDb = value.clamp(30.0, 100.0);
    });
    unawaited(_saveState());
  }

  void _resetStats() {
    setState(() {
      _peakDb = _currentDb;
      _overLimitCount = 0;
      _peakLog = <String>[];
    });
    unawaited(_saveState());
  }

  Color _levelColor(double db) {
    if (db >= _thresholdDb) return BodockSurfaceTokens.danger;
    if (db >= _thresholdDb - 10) return BodockSurfaceTokens.warning;
    return const Color(0xFF10B981);
  }

  String _levelLabel(double db) {
    if (!_listening) return '측정 대기 중';
    if (db >= _thresholdDb) return '소음 기준 초과!';
    if (db >= _thresholdDb - 10) return '주의 단계';
    return '쾌적한 교실';
  }

  @override
  Widget build(BuildContext context) {
    final color = _levelColor(_currentDb);
    final isOver = _listening && _currentDb >= _thresholdDb;
    final gaugeRatio = ((_currentDb - 20.0) / 90.0).clamp(0.0, 1.0);
    final thresholdRatio = ((_thresholdDb - 20.0) / 90.0).clamp(0.0, 1.0);

    return ListView(
      key: const Key('bodock_noise_meter_panel'),
      padding: const EdgeInsets.only(top: 24, bottom: 28),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isOver
                  ? BodockSurfaceTokens.danger.withValues(alpha: 0.75)
                  : BodockSurfaceTokens.outline,
              width: isOver ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.graphic_eq_rounded, color: color),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '교실 소음 측정기',
                          style: BodockTextStyles.title,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _levelLabel(_currentDb),
                          key: const Key('bodock_noise_status_label'),
                          style: TextStyle(
                            color: color,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    key: const Key('bodock_noise_toggle_button'),
                    onPressed: _toggleListening,
                    style: FilledButton.styleFrom(
                      backgroundColor: _listening
                          ? BodockSurfaceTokens.danger
                          : BodockSurfaceTokens.accent,
                      foregroundColor: Colors.white,
                    ),
                    icon: Icon(
                      _listening
                          ? Icons.stop_rounded
                          : Icons.mic_rounded,
                      size: 18,
                    ),
                    label: Text(_listening ? '측정 중지' : '측정 시작'),
                  ),
                ],
              ),
              if (_statusNotice != null) ...[
                const SizedBox(height: 14),
                Container(
                  key: const Key('bodock_noise_notice_banner'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BodockSurfaceTokens.warning.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color:
                          BodockSurfaceTokens.warning.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 18,
                        color: BodockSurfaceTokens.warning,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusNotice!,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textPrimary,
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Center(
                child: Column(
                  children: [
                    RichText(
                      key: const Key('bodock_noise_db_readout'),
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: _currentDb.round().toString(),
                            style: TextStyle(
                              color: color,
                              fontSize: 56,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -1.5,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const TextSpan(
                            text: ' dB',
                            style: TextStyle(
                              color: BodockSurfaceTokens.textSecondary,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '경고 기준 ${_thresholdDb.round()} dB · 최고 ${_peakDb.round()} dB · 초과 $_overLimitCount회',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              // Decibel bar gauge with threshold marker
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  return SizedBox(
                    height: 22,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          height: 14,
                          decoration: BoxDecoration(
                            color: BodockSurfaceTokens.surfaceAlt,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: BodockSurfaceTokens.outline,
                            ),
                          ),
                        ),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 110),
                          height: 14,
                          width: width * gaugeRatio,
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        Positioned(
                          left: (width * thresholdRatio - 1.5)
                              .clamp(0.0, width - 3.0),
                          top: 0,
                          bottom: 0,
                          child: Container(
                            width: 3,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 6),
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '20 dB (고요)',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                  Text(
                    '65 dB (보통)',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                  Text(
                    '110 dB (매우 큼)',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    '경고 임계치 프리셋',
                    style: BodockTextStyles.sectionTitle,
                  ),
                  TextButton.icon(
                    key: const Key('bodock_noise_reset_button'),
                    onPressed: _resetStats,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('기록 초기화'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in _presets)
                    ChoiceChip(
                      key: Key('bodock_noise_preset_${preset.id}'),
                      label: Text(
                        '${preset.label} (${preset.thresholdDb.round()} dB)',
                      ),
                      selected:
                          (_thresholdDb - preset.thresholdDb).abs() < 0.5,
                      onSelected: (_) => _setThreshold(preset.thresholdDb),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text(
                    '세부 임계치',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      key: const Key('bodock_noise_threshold_slider'),
                      value: _thresholdDb,
                      min: 30,
                      max: 100,
                      divisions: 14,
                      label: '${_thresholdDb.round()} dB',
                      onChanged: _setThreshold,
                    ),
                  ),
                  SizedBox(
                    width: 56,
                    child: Text(
                      '${_thresholdDb.round()} dB',
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              if (_peakLog.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  '최근 기준 초과 기록',
                  style: TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                for (final entry in _peakLog)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• $entry',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
