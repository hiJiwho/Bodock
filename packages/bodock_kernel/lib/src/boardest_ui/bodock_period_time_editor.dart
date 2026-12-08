import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Represents a single period's start/end time in minutes from midnight and optional subject.
class BodockPeriodTimeSlot {
  final int period;
  final int startMin;
  final int endMin;
  final String subject;

  const BodockPeriodTimeSlot({
    required this.period,
    required this.startMin,
    required this.endMin,
    this.subject = '',
  });

  String get startLabel => formatMinutes(startMin);
  String get endLabel => formatMinutes(endMin);
  String get rangeLabel => '$startLabel - $endLabel';

  static String formatMinutes(int mins) {
    final h = (mins ~/ 60).clamp(0, 23).toString().padLeft(2, '0');
    final m = (mins % 60).clamp(0, 59).toString().padLeft(2, '0');
    return '$h:$m';
  }

  static int? parseMinutes(String text) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text.trim());
    if (m == null) return null;
    final hh = int.tryParse(m.group(1)!);
    final mm = int.tryParse(m.group(2)!);
    if (hh == null || mm == null || hh < 0 || hh > 23 || mm < 0 || mm > 59) {
      return null;
    }
    return hh * 60 + mm;
  }

  Map<String, dynamic> toJson() => {
        'period': period,
        'startMin': startMin,
        'endMin': endMin,
        if (subject.isNotEmpty) 'subject': subject,
      };

  factory BodockPeriodTimeSlot.fromJson(Map<String, dynamic> json) {
    return BodockPeriodTimeSlot(
      period: (json['period'] as num?)?.toInt() ?? 1,
      startMin: (json['startMin'] as num?)?.toInt() ?? 530,
      endMin: (json['endMin'] as num?)?.toInt() ?? 580,
      subject: (json['subject'] ?? '').toString(),
    );
  }
}

/// Persists custom per-period start/end times for TimetableDock.
class BodockPeriodTimeStore {
  static const String _prefKey = 'bodock_period_times_v1';

  static List<BodockPeriodTimeSlot> defaults({int periodCount = 7}) {
    // Default Korean secondary school schedule starting at 08:50 (50m class + 10m break, lunch after 4th)
    const starts = [530, 590, 650, 710, 810, 870, 930, 990];
    return List.generate(periodCount, (i) {
      final s = i < starts.length ? starts[i] : 530 + i * 60;
      return BodockPeriodTimeSlot(period: i + 1, startMin: s, endMin: s + 50);
    });
  }

  static Future<List<BodockPeriodTimeSlot>> load({int periodCount = 7}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return defaults(periodCount: periodCount);
      final decoded = jsonDecode(raw);
      if (decoded is List && decoded.isNotEmpty) {
        return decoded
            .whereType<Map>()
            .map((m) => BodockPeriodTimeSlot.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
    } catch (_) {}
    return defaults(periodCount: periodCount);
  }

  static Future<void> save(List<BodockPeriodTimeSlot> slots) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefKey,
      jsonEncode(slots.map((s) => s.toJson()).toList(growable: false)),
    );
  }
}

/// Dialog for editing per-period start/end times (HH:MM) in TimetableDock.
class BodockPeriodTimeEditorDialog extends StatefulWidget {
  final List<BodockPeriodTimeSlot> initialSlots;

  const BodockPeriodTimeEditorDialog({
    super.key,
    required this.initialSlots,
  });

  @override
  State<BodockPeriodTimeEditorDialog> createState() =>
      _BodockPeriodTimeEditorDialogState();
}

class _BodockPeriodTimeEditorDialogState
    extends State<BodockPeriodTimeEditorDialog> {
  late List<TextEditingController> _startCtrls;
  late List<TextEditingController> _endCtrls;
  late List<TextEditingController> _subjectCtrls;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startCtrls = widget.initialSlots
        .map((s) => TextEditingController(text: s.startLabel))
        .toList();
    _endCtrls = widget.initialSlots
        .map((s) => TextEditingController(text: s.endLabel))
        .toList();
    _subjectCtrls = widget.initialSlots
        .map((s) => TextEditingController(text: s.subject))
        .toList();
  }

  @override
  void dispose() {
    for (final c in [..._startCtrls, ..._endCtrls, ..._subjectCtrls]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final next = <BodockPeriodTimeSlot>[];
    for (var i = 0; i < _startCtrls.length; i++) {
      final s = BodockPeriodTimeSlot.parseMinutes(_startCtrls[i].text);
      final e = BodockPeriodTimeSlot.parseMinutes(_endCtrls[i].text);
      if (s == null || e == null || e <= s) {
        setState(() => _error = '${i + 1}교시 시간 형식(HH:MM) 또는 범위를 확인해 주세요.');
        return;
      }
      next.add(BodockPeriodTimeSlot(
        period: i + 1,
        startMin: s,
        endMin: e,
        subject: _subjectCtrls[i].text.trim(),
      ));
    }
    await BodockPeriodTimeStore.save(next);
    if (mounted) Navigator.of(context).pop(next);
  }

  @override
  Widget build(BuildContext context) {
    return Localizations(
      locale: const Locale('en'),
      delegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: Theme(
        data: ThemeData.dark(useMaterial3: true),
        child: AlertDialog(
          backgroundColor: const Color(0xFF0F172A),
          title: const Text(
            '교시별 시작·종료 시간 및 과목 편집',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  for (var i = 0; i < _startCtrls.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 48,
                            child: Text(
                              '${i + 1}교시',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 96,
                            child: TextField(
                              controller: _startCtrls[i],
                              style: const TextStyle(color: Colors.white),
                              decoration: const InputDecoration(
                                isDense: true,
                                labelText: '시작',
                                labelStyle: TextStyle(color: Colors.white54),
                              ),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6),
                            child: Text('~', style: TextStyle(color: Colors.white54)),
                          ),
                          SizedBox(
                            width: 96,
                            child: TextField(
                              controller: _endCtrls[i],
                              style: const TextStyle(color: Colors.white),
                              decoration: const InputDecoration(
                                isDense: true,
                                labelText: '종료',
                                labelStyle: TextStyle(color: Colors.white54),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _subjectCtrls[i],
                              style: const TextStyle(color: Colors.white),
                              decoration: const InputDecoration(
                                isDense: true,
                                labelText: '과목',
                                hintText: '과목명',
                                labelStyle: TextStyle(color: Colors.white54),
                                hintStyle: TextStyle(color: Colors.white30),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: _save,
              child: const Text('저장'),
            ),
          ],
        ),
      ),
    );
  }
}
