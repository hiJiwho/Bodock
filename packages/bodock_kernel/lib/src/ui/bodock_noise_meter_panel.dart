import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import '../theme/bodock_accessibility_theme.dart';
import '../theme/bodock_design_system.dart';
import '../services/bodock_error_sanitizer.dart';
import 'bodock_noise_audio_stub.dart'
    if (dart.library.js_interop) 'bodock_noise_audio_web.dart';

/// SharedPreferences key used to persist classroom noise meter state.
const String kBodockNoiseMeterStateKey = 'bodock_noise_meter_state_v1';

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
  const BodockNoiseMeterPanel({
    super.key,
    this.monitor,
  });

  final BodockNoiseAudioMonitorPort? monitor;

  @override
  State<BodockNoiseMeterPanel> createState() => _BodockNoiseMeterPanelState();
}

class _BodockNoiseMeterPanelState extends State<BodockNoiseMeterPanel> {
  static const String _prefsKey = kBodockNoiseMeterStateKey;

  /// BDK-R54-01: persisted noise state may contain numeric strings or corrupt
  /// values (legacy versions / manual edits). Parse defensively so one bad
  /// field never throws out of the restore and drops every other field.
  static double? _asDoubleValue(dynamic raw) {
    if (raw is num) return raw.isFinite ? raw.toDouble() : null;
    if (raw is String) {
      final parsed = double.tryParse(raw.trim());
      return (parsed != null && parsed.isFinite) ? parsed : null;
    }
    return null;
  }

  static int? _asIntValue(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.isFinite ? raw.toInt() : null;
    if (raw is String) {
      final trimmed = raw.trim();
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return asInt;
      final asDouble = double.tryParse(trimmed);
      return (asDouble != null && asDouble.isFinite) ? asDouble.toInt() : null;
    }
    return null;
  }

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

  late final BodockNoiseAudioMonitorPort _monitor =
      widget.monitor ?? BodockNoiseAudioMonitor();
  bool _listening = false;
  bool _busy = false;
  double _currentDb = 30;
  double _peakDb = 30;
  double _thresholdDb = 65;
  int _overLimitCount = 0;
  bool _wasOverLimit = false;
  String? _statusNotice;
  List<String> _peakLog = <String>[];
  bool _userInteracted = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  @override
  void dispose() {
    unawaited(_safeStop());
    super.dispose();
  }

  Future<void> _safeStop() async {
    try {
      await _monitor.stop();
    } catch (err) {
      debugPrint('[BodockNoiseMeterPanel] stop failed: $err');
    }
  }

  Future<void> _loadState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (!mounted || _userInteracted) return;
      setState(() {
        final savedThreshold = _asDoubleValue(decoded['thresholdDb']);
        if (savedThreshold != null && savedThreshold.isFinite) {
          _thresholdDb = savedThreshold.clamp(30.0, 100.0);
        }
        final savedPeak = _asDoubleValue(decoded['peakDb']);
        if (savedPeak != null && savedPeak.isFinite) {
          _peakDb = savedPeak.clamp(25.0, 110.0);
        }
        final savedOver = _asIntValue(decoded['overLimitCount']);
        if (savedOver != null && savedOver >= 0) {
          _overLimitCount = savedOver;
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
    } catch (err) {
      debugPrint(
        '[BodockNoiseMeterPanel] restore state failed: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
  }

  Future<void> _saveState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(<String, dynamic>{
          'thresholdDb': _thresholdDb,
          'peakDb': _peakDb,
          'overLimitCount': _overLimitCount,
          'peakLog': _peakLog.take(8).toList(),
        }),
      );
    } catch (err) {
      debugPrint(
        '[BodockNoiseMeterPanel] save state failed: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
  }

  void _onMonitorError(String message) {
    if (!mounted) return;
    setState(() {
      _listening = false;
      _wasOverLimit = false;
      _statusNotice = message;
    });
    unawaited(_safeStop());
  }

  Future<void> _toggleListening() async {
    if (_busy) return;
    if (_listening) {
      _busy = true;
      try {
        await _monitor.stop();
        if (!mounted) return;
        setState(() {
          _listening = false;
          _wasOverLimit = false;
        });
      } catch (err) {
        debugPrint('[BodockNoiseMeterPanel] stop error: $err');
        if (!mounted) return;
        setState(() {
          _listening = false;
          _wasOverLimit = false;
          _statusNotice = '마이크 측정을 중지하는 중 오류가 발생했습니다. 다시 시도해 주세요.';
        });
      } finally {
        _busy = false;
      }
      return;
    }

    _busy = true;
    if (mounted) {
      setState(() {
        _statusNotice = null;
      });
    }
    try {
      final err = await _monitor.start(
        _onDecibelSample,
        onError: _onMonitorError,
      );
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
    } catch (err) {
      debugPrint('[BodockNoiseMeterPanel] start error: $err');
      unawaited(_safeStop());
      if (!mounted) return;
      setState(() {
        _listening = false;
        _wasOverLimit = false;
        _statusNotice = '마이크 측정을 시작하지 못했습니다. 장치 연결 및 권한을 확인해 주세요.';
      });
    } finally {
      _busy = false;
    }
  }

  void _onDecibelSample(double db) {
    if (!mounted || !db.isFinite) return;
    final clampedDb = db.clamp(20.0, 120.0).toDouble();
    final over = clampedDb >= _thresholdDb;
    setState(() {
      _currentDb = clampedDb;
      if (clampedDb > _peakDb) {
        _peakDb = clampedDb;
      }
      if (over && !_wasOverLimit) {
        _overLimitCount++;
        final now = DateTime.now();
        final hh = now.hour.toString().padLeft(2, '0');
        final mm = now.minute.toString().padLeft(2, '0');
        final ss = now.second.toString().padLeft(2, '0');
        _peakLog = <String>[
          '$hh:$mm:$ss · ${clampedDb.round()} dB (기준 ${_thresholdDb.round()} dB 초과)',
          ..._peakLog,
        ].take(8).toList();
        unawaited(_saveState());
      }
      _wasOverLimit = over;
    });
  }

  void _setThreshold(double value) {
    if (!value.isFinite) return;
    _userInteracted = true;
    setState(() {
      _thresholdDb = value.clamp(30.0, 100.0).toDouble();
    });
    unawaited(_saveState());
  }

  Future<void> _confirmResetStats() async {
    if (_peakLog.isNotEmpty || _overLimitCount > 0 || _peakDb > 30) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('소음 기록 초기화'),
          content: const Text('최고 소음과 기준 초과 기록을 모두 초기화할까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('bodock_noise_reset_confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('초기화'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _resetStats();
  }

  void _resetStats() {
    _userInteracted = true;
    setState(() {
      _peakDb = _currentDb;
      _overLimitCount = 0;
      _peakLog = <String>[];
    });
    unawaited(_saveState());
  }

  void _simulateDb(double db) {
    _userInteracted = true;
    _onDecibelSample(db);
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

    return FocusTraversalGroup(
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.space): () => unawaited(_toggleListening()),
          const SingleActivator(LogicalKeyboardKey.keyR): () => unawaited(_confirmResetStats()),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _setThreshold(_thresholdDb + 5),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _setThreshold(_thresholdDb - 5),
          const SingleActivator(LogicalKeyboardKey.digit1): () => _setThreshold(_presets[0].thresholdDb),
          const SingleActivator(LogicalKeyboardKey.digit2): () => _setThreshold(_presets[1].thresholdDb),
          const SingleActivator(LogicalKeyboardKey.digit3): () => _setThreshold(_presets[2].thresholdDb),
        },
        child: Focus(
          autofocus: false,
          child: ListView(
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
                          _statusNotice ?? '',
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
                const SizedBox(height: 10),
                Container(
                  key: const Key('bodock_noise_fallback_panel'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BodockSurfaceTokens.surfaceAlt,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.fromBorderSide(
                      bodockBorderSide(context, BodockSurfaceTokens.outline),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '마이크 없음 · 무음 환경 폴백 안내',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        kIsWeb
                            ? '마이크 권한이 없거나 무음 장치일 때는 브라우저 마이크 권한을 허용하거나 아래 테스트 버튼으로 소음 알림을 시연할 수 있습니다.'
                            : '마이크 권한이 없거나 무음 장치일 때는 운영체제(Windows/앱)의 마이크 권한과 입력 장치를 확인하거나 아래 테스트 버튼으로 소음 알림을 시연할 수 있습니다.',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            key: const Key('bodock_noise_sim_quiet'),
                            onPressed: () => _simulateDb(40),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 44),
                            ),
                            child: const Text('조용 40dB'),
                          ),
                          OutlinedButton(
                            key: const Key('bodock_noise_sim_warn'),
                            onPressed: () => _simulateDb((_thresholdDb - 5).clamp(30, 100)),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 44),
                            ),
                            child: const Text('주의 테스트'),
                          ),
                          FilledButton(
                            key: const Key('bodock_noise_sim_over'),
                            onPressed: () => _simulateDb((_thresholdDb + 8).clamp(35, 105)),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 44),
                            ),
                            child: const Text('초과 테스트'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('bodock_noise_retry_mic'),
                            onPressed: _toggleListening,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 44),
                            ),
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('다시 시도'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Center(
                child: Column(
                  children: [
                    Semantics(
                      liveRegion: true,
                      label: '현재 소음 ${_currentDb.round()} 데시벨, 경고 기준 ${_thresholdDb.round()} 데시벨',
                      child: RichText(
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
                          duration: bodockMotionDuration(context, const Duration(milliseconds: 110)),
                          height: 14,
                          width: width * gaugeRatio,
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        if (width >= 4.0)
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
                  Flexible(
                    child: Text(
                      '20 dB (고요)',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      '65 dB (보통)',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      '110 dB (매우 큼)',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 11,
                      ),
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
                  const Expanded(
                    child: Text(
                      '경고 임계치 프리셋',
                      overflow: TextOverflow.ellipsis,
                      style: BodockTextStyles.sectionTitle,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('bodock_noise_reset_button'),
                    onPressed: () => unawaited(_confirmResetStats()),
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
          ),
        ),
      ),
    );
  }
}
