import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

const String _kRtdbBaseUrl =
    'https://jiwhosboardest-default-rtdb.firebaseio.com';

/// MealCallDock (`mod-mealcall-teacher`) — Teacher Real-Time Meal Call Console.
/// Supports cafeteria filtering (`전체`, `1급식실`, `2급식실`, `3급식실`), live online
/// classroom monitoring from RTDB `eat_calls.json`, 1-tap `전체 동시 호출`, and
/// individual `급식 호출` / `호출 취소` syncing to BOTH:
/// - `calls/$schoolId/$targetKey.json` (Bo-dock `EatDock`)
/// - `eat_calls/$docId.json` (Boardest compatibility)
class BodockMealCallTeacherView extends StatefulWidget {
  const BodockMealCallTeacherView({
    super.key,
    required this.manager,
    this.embedded = false,
  });

  final BodockModuleManager manager;
  final bool embedded;

  @override
  State<BodockMealCallTeacherView> createState() =>
      _BodockMealCallTeacherViewState();
}

class _BodockMealCallTeacherViewState extends State<BodockMealCallTeacherView> {
  final TextEditingController _messageCtrl = TextEditingController(
    text: '지금 급식실로 질서 있게 이동해 주세요!',
  );

  bool _allClasses = false;
  int _targetGrade = 1;
  int _targetClass = 1;
  int _selectedCafeteria = 0; // 0 = 전체, 1 = 1급식실, 2 = 2급식실, 3 = 3급식실
  bool _sending = false;
  bool _loadingRooms = false;
  final List<Map<String, dynamic>> _onlineClassrooms = [];
  final List<Map<String, dynamic>> _history = [];

  static const List<({int id, String label})> _cafeteriaFilters = [
    (id: 0, label: '전체'),
    (id: 1, label: '1급식실'),
    (id: 2, label: '2급식실'),
    (id: 3, label: '3급식실'),
  ];

  static const List<String> _presets = [
    '지금 급식실로 질서 있게 이동해 주세요!',
    '배식 시작되었습니다. 1열로 이동해 주세요.',
    '잔반 줄이기 캠페인! 먹을 만큼만 받아 주세요.',
    '배식 마감 10분 전입니다. 아직 식사 전인 학생은 이동해 주세요.',
  ];

  String get _effectiveSchoolId =>
      widget.manager.schoolId.trim().isNotEmpty
          ? widget.manager.schoolId.trim().toLowerCase()
          : 'demo';

  String get _senderName => widget.manager.teacherName.trim().isNotEmpty
      ? widget.manager.teacherName.trim()
      : '교사';

  List<Map<String, dynamic>> get _filteredOnlineClassrooms {
    if (_selectedCafeteria == 0) return _onlineClassrooms;
    return _onlineClassrooms.where((room) {
      final caf = _parseInt(room['cafeteria'] ?? room['cafeteriaNumber'], 1);
      return caf == _selectedCafeteria;
    }).toList();
  }

  int _parseInt(Object? raw, int fallback) {
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? fallback;
  }

  @override
  void initState() {
    super.initState();
    _targetGrade = widget.manager.grade;
    _targetClass = widget.manager.classNo;
    _loadHistory();
    _fetchOnlineClassrooms();
  }

  @override
  void dispose() {
    _messageCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final saved = await widget.manager.syscalls
          .kvGet('mod-mealcall-teacher', 'history_v1');
      if (saved is List && mounted) {
        setState(() {
          _history
            ..clear()
            ..addAll(
              saved.whereType<Map>().map(
                    (e) => e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
            );
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchOnlineClassrooms() async {
    if (mounted) setState(() => _loadingRooms = true);
    final rooms = <Map<String, dynamic>>[];

    try {
      final resp = await http
          .get(Uri.parse('$_kRtdbBaseUrl/eat_calls.json'))
          .timeout(const Duration(seconds: 7));
      if (resp.statusCode == 200 &&
          resp.body.isNotEmpty &&
          resp.body != 'null') {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (value is Map) {
              final map = value.map((k, v) => MapEntry(k.toString(), v));
              final roomSchool =
                  (map['schoolId'] ?? map['schoolCode'] ?? '')
                      .toString()
                      .trim()
                      .toLowerCase();
              final matchesSchool = roomSchool.isEmpty ||
                  roomSchool == _effectiveSchoolId ||
                  _effectiveSchoolId == 'demo';
              if (matchesSchool) {
                final grade = _parseInt(map['grade'], 1);
                final classNo =
                    _parseInt(map['classNo'] ?? map['classNum'], 1);
                final cafeteria = _parseInt(
                  map['cafeteria'] ?? map['cafeteriaNumber'] ?? map['hall'],
                  1,
                );
                final active = map['active'] == true ||
                    map['called'] == true ||
                    map['status']?.toString() == 'calling';
                rooms.add({
                  'docId': key.toString(),
                  'schoolId': roomSchool.isNotEmpty
                      ? roomSchool
                      : _effectiveSchoolId,
                  'grade': grade,
                  'classNo': classNo,
                  'label': '$grade학년 $classNo반',
                  'cafeteria': cafeteria.clamp(1, 3),
                  'active': active,
                  'message': map['message']?.toString() ?? '',
                  'timeLabel': map['timeLabel']?.toString() ?? '',
                  'online': map['online'] != false,
                });
              }
            }
          });
        }
      }
    } catch (_) {}

    // Also merge rooms checked in via sys-rtdb if not already in eat_calls
    try {
      final res = await widget.manager.syscalls
          .ipcCall('sys-rtdb', 'listOnlineClassrooms', {});
      if (res is Map && res['online'] is List) {
        final seen = rooms
            .map((r) => '${r['grade']}_${r['classNo']}')
            .toSet();
        for (final item in res['online'] as List) {
          if (item is Map) {
            final classId = item['classId']?.toString() ?? '';
            final parts = classId.split(RegExp(r'[-_]'));
            if (parts.length >= 2) {
              final g = _parseInt(parts[0], 1);
              final c = _parseInt(parts[1], 1);
              if (seen.add('${g}_$c')) {
                rooms.add({
                  'docId': '${_effectiveSchoolId}_${g}_$c',
                  'schoolId': _effectiveSchoolId,
                  'grade': g,
                  'classNo': c,
                  'label': '$g학년 $c반',
                  'cafeteria': _parseInt(item['cafeteria'], 1).clamp(1, 3),
                  'active': false,
                  'message': '',
                  'timeLabel': '',
                  'online': true,
                });
              }
            }
          }
        }
      }
    } catch (_) {}

    rooms.sort((a, b) {
      final gCmp = _parseInt(a['grade'], 0).compareTo(_parseInt(b['grade'], 0));
      if (gCmp != 0) return gCmp;
      return _parseInt(a['classNo'], 0).compareTo(_parseInt(b['classNo'], 0));
    });

    if (!mounted) return;
    setState(() {
      _onlineClassrooms
        ..clear()
        ..addAll(rooms);
      _loadingRooms = false;
    });
  }

  Future<bool> _writeDualMealCall({
    required String targetKey,
    required String docId,
    required String targetLabel,
    required int grade,
    required int classNo,
    required int cafeteria,
    required String message,
    required bool active,
  }) async {
    final now = DateTime.now();
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final payload = <String, dynamic>{
      'schoolId': _effectiveSchoolId,
      'target': targetKey,
      'targetLabel': targetLabel,
      'grade': grade,
      'classNo': classNo,
      'classNum': classNo,
      'cafeteria': cafeteria,
      'cafeteriaNumber': cafeteria,
      'message': active ? message : '',
      'sender': _senderName,
      'sentAt': now.millisecondsSinceEpoch,
      'updatedAt': now.millisecondsSinceEpoch,
      'timeLabel': hhmm,
      'active': active,
      'called': active,
      'status': active ? 'calling' : 'idle',
      'online': true,
    };

    var callsOk = false;
    var eatCallsOk = false;

    try {
      final callsUri = Uri.parse(
        '$_kRtdbBaseUrl/calls/${Uri.encodeComponent(_effectiveSchoolId)}/$targetKey.json',
      );
      final resp = await http
          .put(
            callsUri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 7));
      callsOk = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {}

    try {
      final eatCallsUri = Uri.parse(
        '$_kRtdbBaseUrl/eat_calls/${Uri.encodeComponent(docId)}.json',
      );
      final resp = await http
          .put(
            eatCallsUri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 7));
      eatCallsOk = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {}

    if (active) {
      try {
        await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'schoolCode': _effectiveSchoolId,
          'targetClass': targetKey == 'ALL' ? 'ALL' : '$grade-$classNo',
          'message': message,
        });
      } catch (_) {}
    }

    final record = {
      ...payload,
      'action': active ? '호출' : '취소',
      'synced': callsOk || eatCallsOk,
    };

    if (mounted) {
      setState(() {
        _history.insert(0, record);
        if (_history.length > 20) _history.removeLast();
      });
    }
    await widget.manager.syscalls
        .kvSet('mod-mealcall-teacher', 'history_v1', _history);

    return callsOk || eatCallsOk;
  }

  Future<void> _sendMealCall({bool cancel = false}) async {
    final msg = _messageCtrl.text.trim().isEmpty
        ? '지금 급식실로 이동해 주세요!'
        : _messageCtrl.text.trim();

    setState(() => _sending = true);
    final targetKey = _allClasses ? 'ALL' : '${_targetGrade}_$_targetClass';
    final docId = _allClasses
        ? '${_effectiveSchoolId}_ALL'
        : '${_effectiveSchoolId}_${_targetGrade}_$_targetClass';
    final targetLabel =
        _allClasses ? '전체 학급' : '$_targetGrade학년 $_targetClass반';
    final caf = _selectedCafeteria == 0 ? 1 : _selectedCafeteria;

    final synced = await _writeDualMealCall(
      targetKey: targetKey,
      docId: docId,
      targetLabel: targetLabel,
      grade: _allClasses ? 0 : _targetGrade,
      classNo: _allClasses ? 0 : _targetClass,
      cafeteria: caf,
      message: msg,
      active: !cancel,
    );

    if (!mounted) return;
    setState(() => _sending = false);
    _showSnack(
      cancel
          ? '$targetLabel 급식 호출이 취소되었습니다.'
          : (synced
              ? '$targetLabel 급식 호출 실시간 전송 완료!'
              : '$targetLabel 급식 호출 로컬 기록 완료 (오프라인)'),
      cancel
          ? BodockColors.textSecondary
          : (synced ? BodockColors.orange : BodockColors.primary),
    );
    await _fetchOnlineClassrooms();
  }

  Future<void> _callAllFilteredRooms() async {
    final msg = _messageCtrl.text.trim().isEmpty
        ? '지금 급식실로 질서 있게 이동해 주세요!'
        : _messageCtrl.text.trim();
    setState(() => _sending = true);

    final rooms = _filteredOnlineClassrooms;
    final cafLabel = _selectedCafeteria == 0
        ? '전체'
        : '$_selectedCafeteria급식실';

    if (rooms.isEmpty) {
      await _writeDualMealCall(
        targetKey: 'ALL',
        docId: '${_effectiveSchoolId}_ALL',
        targetLabel: '$cafLabel 전체 학급',
        grade: 0,
        classNo: 0,
        cafeteria: _selectedCafeteria == 0 ? 1 : _selectedCafeteria,
        message: msg,
        active: true,
      );
    } else {
      await Future.wait(
        rooms.map((room) {
          final g = _parseInt(room['grade'], 1);
          final c = _parseInt(room['classNo'], 1);
          final caf = _parseInt(room['cafeteria'], 1);
          final docId =
              room['docId']?.toString() ?? '${_effectiveSchoolId}_${g}_$c';
          return _writeDualMealCall(
            targetKey: '${g}_$c',
            docId: docId,
            targetLabel: '$g학년 $c반',
            grade: g,
            classNo: c,
            cafeteria: caf,
            message: msg,
            active: true,
          );
        }),
      );
    }

    if (!mounted) return;
    setState(() => _sending = false);
    _showSnack(
      '$cafLabel 전체 동시 급식 호출 전송 완료! (${rooms.isEmpty ? '전체' : '${rooms.length}개 교실'})',
      BodockColors.orange,
    );
    await _fetchOnlineClassrooms();
  }

  Future<void> _toggleRoomCall(Map<String, dynamic> room, bool call) async {
    final g = _parseInt(room['grade'], 1);
    final c = _parseInt(room['classNo'], 1);
    final caf = _parseInt(room['cafeteria'], 1);
    final docId = room['docId']?.toString() ?? '${_effectiveSchoolId}_${g}_$c';
    final msg = _messageCtrl.text.trim().isEmpty
        ? '지금 급식실로 이동해 주세요!'
        : _messageCtrl.text.trim();

    setState(() => _sending = true);
    await _writeDualMealCall(
      targetKey: '${g}_$c',
      docId: docId,
      targetLabel: '$g학년 $c반',
      grade: g,
      classNo: c,
      cafeteria: caf,
      message: msg,
      active: call,
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      room['active'] = call;
    });
    _showSnack(
      call ? '$g학년 $c반 급식 호출을 전송했습니다.' : '$g학년 $c반 급식 호출을 취소했습니다.',
      call ? BodockColors.orange : BodockColors.primary,
    );
  }

  void _showSnack(String message, Color bg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: bg,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targetPath = _allClasses
        ? 'calls/$_effectiveSchoolId/ALL.json + eat_calls/${_effectiveSchoolId}_ALL.json'
        : 'calls/$_effectiveSchoolId/${_targetGrade}_$_targetClass.json + eat_calls/${_effectiveSchoolId}_${_targetGrade}_$_targetClass.json';

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embedded) ...[
          BodockModuleHeader(
            moduleId: 'mod-mealcall-teacher',
            title: 'MealCallDock',
            subtitle:
                '교사용 급식 호출 · RTDB 실시간 EatDock / Boardest 통합 연동 ($_effectiveSchoolId)',
          ),
          const SizedBox(height: 16),
        ],
        _buildCafeteriaAndOnlineCard(),
        const SizedBox(height: 16),
        _buildManualCallCard(targetPath),
        const SizedBox(height: 16),
        _buildHistoryCard(),
      ],
    );

    if (widget.embedded) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: body,
      );
    }

    return Container(
      color: BodockColors.background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: body,
      ),
    );
  }

  Widget _buildCafeteriaAndOnlineCard() {
    final rooms = _filteredOnlineClassrooms;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: BodockColors.orange.withValues(alpha: 0.42),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sensors_rounded,
                  color: BodockColors.orange, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '온라인 교실 급식 호출 보드 (${rooms.length}개 교실)',
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                onPressed: _loadingRooms ? null : _fetchOnlineClassrooms,
                tooltip: '온라인 교실 새로고침',
                icon: _loadingRooms
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: BodockColors.cyan,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded,
                        color: BodockColors.cyan, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ..._cafeteriaFilters.map((f) {
                final selected = _selectedCafeteria == f.id;
                return ChoiceChip(
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedCafeteria = f.id),
                  backgroundColor: BodockColors.card,
                  selectedColor: BodockColors.orange.withValues(alpha: 0.25),
                  side: BorderSide(
                    color: selected ? BodockColors.orange : BodockColors.border,
                  ),
                  label: Text(
                    f.label,
                    style: TextStyle(
                      color: selected
                          ? BodockColors.orange
                          : BodockColors.textSecondary,
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                    ),
                  ),
                );
              }),
              const SizedBox(width: 4),
              FilledButton.icon(
                onPressed: _sending ? null : _callAllFilteredRooms,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.orange,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.campaign_rounded, size: 17),
                label: const Text(
                  '전체 동시 호출',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_loadingRooms && rooms.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: CircularProgressIndicator(color: BodockColors.cyan),
              ),
            )
          else if (rooms.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: BodockColors.border),
              ),
              child: const Text(
                'RTDB eat_calls에 연결된 온라인 교실이 없습니다. 아래에서 학년·반을 직접 지정해 호출할 수 있습니다.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: rooms.map((room) {
                final isCalling = room['active'] == true;
                final caf = _parseInt(room['cafeteria'], 1);
                return Container(
                  width: 210,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BodockColors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isCalling
                          ? BodockColors.orange
                          : BodockColors.success.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.circle,
                            size: 9,
                            color: isCalling
                                ? BodockColors.orange
                                : BodockColors.success,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              room['label']?.toString() ?? '',
                              style: const TextStyle(
                                color: BodockColors.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: BodockColors.surface,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '$caf급식실',
                              style: const TextStyle(
                                color: BodockColors.cyan,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: _sending
                                  ? null
                                  : () => _toggleRoomCall(room, true),
                              style: FilledButton.styleFrom(
                                backgroundColor: isCalling
                                    ? BodockColors.orange.withValues(alpha: 0.25)
                                    : BodockColors.orange,
                                foregroundColor: isCalling
                                    ? BodockColors.orange
                                    : Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                minimumSize: const Size(0, 34),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: Text(
                                isCalling ? '호출 중' : '급식 호출',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: _sending
                                ? null
                                : () => _toggleRoomCall(room, false),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: BodockColors.textSecondary,
                              side: const BorderSide(color: BodockColors.border),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              minimumSize: const Size(0, 34),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: const Text(
                              '호출 취소',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildManualCallCard(String targetPath) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: BodockColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '직접 학급 지정 호출 / 취소',
            style: TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                selected: _allClasses,
                onSelected: (v) => setState(() => _allClasses = v),
                backgroundColor: BodockColors.card,
                selectedColor: BodockColors.orange.withValues(alpha: 0.25),
                side: BorderSide(
                  color:
                      _allClasses ? BodockColors.orange : BodockColors.border,
                ),
                label: Text(
                  '전체 학급 호출',
                  style: TextStyle(
                    color: _allClasses
                        ? BodockColors.orange
                        : BodockColors.textSecondary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (!_allClasses) ...[
                _numberStepper(
                  label: '학년',
                  value: _targetGrade,
                  min: 1,
                  max: 6,
                  onChanged: (v) => setState(() => _targetGrade = v),
                ),
                _numberStepper(
                  label: '반',
                  value: _targetClass,
                  min: 1,
                  max: 15,
                  onChanged: (v) => setState(() => _targetClass = v),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            '호출 안내 문구',
            style: TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _presets.map((preset) {
              return ActionChip(
                backgroundColor: BodockColors.card,
                side: const BorderSide(color: BodockColors.border),
                label: Text(
                  preset,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 12,
                  ),
                ),
                onPressed: () => setState(() => _messageCtrl.text = preset),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _messageCtrl,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: BodockColors.background,
              hintText: '교실 전자칠판 EatDock에 표시할 급식 호출 문구...',
              hintStyle: const TextStyle(color: BodockColors.textSecondary),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: BodockColors.border),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'RTDB 이중 동기화: /$targetPath',
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 11,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  onPressed: _sending ? null : () => _sendMealCall(cancel: false),
                  style: FilledButton.styleFrom(
                    backgroundColor: BodockColors.orange,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.campaign_rounded),
                  label: Text(
                    _allClasses
                        ? '전체 학급 급식 호출'
                        : '$_targetGrade학년 $_targetClass반 급식 호출',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 1,
                child: OutlinedButton.icon(
                  onPressed: _sending ? null : () => _sendMealCall(cancel: true),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BodockColors.textSecondary,
                    side: const BorderSide(color: BodockColors.border),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.cancel_outlined, size: 18),
                  label: const Text(
                    '호출 취소',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '최근 급식 호출 기록 (${_history.length}건)',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          if (_history.isEmpty)
            const Text(
              '아직 전송된 급식 호출 기록이 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12.5),
            )
          else
            ..._history.map((item) {
              final synced = item['synced'] == true;
              final action = item['action']?.toString() ?? '호출';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BodockColors.border),
                ),
                child: Row(
                  children: [
                    Icon(
                      synced
                          ? Icons.cloud_done_rounded
                          : Icons.schedule_rounded,
                      size: 18,
                      color:
                          synced ? BodockColors.success : BodockColors.warning,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '[$action · ${item['targetLabel'] ?? item['target']}] ${(item['message']?.toString().isNotEmpty ?? false) ? item['message'] : '호출 해제됨'}',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${item['timeLabel'] ?? ''} · ${item['sender'] ?? '교사'}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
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

  Widget _numberStepper({
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
          Text(
            '$value',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// MsgDock (`mod-msgdock-teacher`) — Teacher Instant Classroom Notes & Announcements.
/// Includes 6 Boardest quick-phrase ActionChips, priority toggle (`일반`/`긴급`),
/// and unified RTDB write to `messages/$schoolId/$targetKey.json` + `sys-rtdb:sendClassMessage`.
class BodockMsgDockTeacherView extends StatefulWidget {
  const BodockMsgDockTeacherView({
    super.key,
    required this.manager,
    this.embedded = false,
  });

  final BodockModuleManager manager;
  final bool embedded;

  @override
  State<BodockMsgDockTeacherView> createState() =>
      _BodockMsgDockTeacherViewState();
}

class _BodockMsgDockTeacherViewState extends State<BodockMsgDockTeacherView> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();

  bool _allClasses = false;
  int _targetGrade = 1;
  int _targetClass = 1;
  String _priority = 'normal'; // 'normal' (일반) | 'urgent' (긴급)
  bool _sending = false;
  final List<Map<String, dynamic>> _sentHistory = [];

  static const List<String> _boardestQuickPhrases = [
    '🏃 지금 교무실로 오세요.',
    '🏐 체육관으로 이동하세요.',
    '📋 조례/종례 준비하세요.',
    '🍽️ 급식실로 이동하세요.',
    '🧹 교실 정리 정돈 해주세요.',
    '📢 안내방송에 집중하세요.',
  ];

  String get _effectiveSchoolId =>
      widget.manager.schoolId.trim().isNotEmpty
          ? widget.manager.schoolId.trim().toLowerCase()
          : 'demo';

  @override
  void initState() {
    super.initState();
    _targetGrade = widget.manager.grade;
    _targetClass = widget.manager.classNo;
    _loadSentHistory();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSentHistory() async {
    try {
      final saved = await widget.manager.syscalls
          .kvGet('mod-msgdock-teacher', 'history_v1');
      if (saved is List && mounted) {
        setState(() {
          _sentHistory
            ..clear()
            ..addAll(
              saved.whereType<Map>().map(
                    (e) => e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
            );
        });
      }
    } catch (_) {}
  }

  Future<void> _sendMessage() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty && body.isEmpty) return;

    setState(() => _sending = true);
    final now = DateTime.now();
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final targetKey = _allClasses ? 'ALL' : '${_targetGrade}_$_targetClass';
    final targetLabel =
        _allClasses ? '전체 학급' : '$_targetGrade학년 $_targetClass반';
    final sender = widget.manager.teacherName.isNotEmpty
        ? widget.manager.teacherName
        : '교사';

    final payload = <String, dynamic>{
      'id': 'msg_${now.millisecondsSinceEpoch}',
      'schoolId': _effectiveSchoolId,
      'target': targetKey,
      'targetLabel': targetLabel,
      'title': title.isNotEmpty ? title : '교실 안내 쪽지',
      'body': body,
      'message': body.isNotEmpty ? body : title,
      'priority': _priority,
      'priorityLabel': _priority == 'urgent' ? '긴급' : '일반',
      'sender': sender,
      'sentAt': now.millisecondsSinceEpoch,
      'timeLabel': hhmm,
    };

    var rtdbSynced = false;
    try {
      final endpoint = Uri.parse(
        '$_kRtdbBaseUrl/messages/${Uri.encodeComponent(_effectiveSchoolId)}/$targetKey.json',
      );
      final resp = await http
          .post(
            endpoint,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 8));
      rtdbSynced = resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      rtdbSynced = false;
    }

    try {
      await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
        'schoolCode': _effectiveSchoolId,
        'targetClass': _allClasses ? 'ALL' : '$_targetGrade-$_targetClass',
        'message':
            '[${payload['priorityLabel']}] ${payload['title']}${body.isNotEmpty ? ' — $body' : ''}',
        'sender': sender,
        'priority': _priority,
      });
    } catch (_) {}

    final record = {
      ...payload,
      'synced': rtdbSynced,
    };

    if (!mounted) return;
    setState(() {
      _sending = false;
      _sentHistory.insert(0, record);
      if (_sentHistory.length > 20) _sentHistory.removeLast();
      _titleCtrl.clear();
      _bodyCtrl.clear();
    });
    await widget.manager.syscalls
        .kvSet('mod-msgdock-teacher', 'history_v1', _sentHistory);

    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          rtdbSynced
              ? '$targetLabel 교실 쪽지 실시간 전송 완료! ($hhmm)'
              : '$targetLabel 교실 쪽지 로컬 저장 완료 (오프라인)',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor:
            _priority == 'urgent' ? BodockColors.danger : BodockColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targetPath = _allClasses
        ? 'messages/$_effectiveSchoolId/ALL.json'
        : 'messages/$_effectiveSchoolId/${_targetGrade}_$_targetClass.json';

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embedded) ...[
          BodockModuleHeader(
            moduleId: 'mod-msgdock-teacher',
            title: 'MsgDock',
            subtitle:
                '교사용 교실 쪽지 · 긴급/일반 알림 실시간 전송 ($_effectiveSchoolId)',
          ),
          const SizedBox(height: 16),
        ],
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: BodockColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: BodockColors.primary.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    selected: _allClasses,
                    onSelected: (v) => setState(() => _allClasses = v),
                    backgroundColor: BodockColors.card,
                    selectedColor:
                        BodockColors.primary.withValues(alpha: 0.25),
                    side: BorderSide(
                      color:
                          _allClasses ? BodockColors.cyan : BodockColors.border,
                    ),
                    label: Text(
                      '전체 학급',
                      style: TextStyle(
                        color: _allClasses
                            ? BodockColors.cyan
                            : BodockColors.textSecondary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (!_allClasses) ...[
                    _stepper('학년', _targetGrade, 1, 6,
                        (v) => setState(() => _targetGrade = v)),
                    _stepper('반', _targetClass, 1, 15,
                        (v) => setState(() => _targetClass = v)),
                  ],
                  ChoiceChip(
                    selected: _priority == 'normal',
                    onSelected: (_) => setState(() => _priority = 'normal'),
                    backgroundColor: BodockColors.card,
                    selectedColor: BodockColors.cyan.withValues(alpha: 0.22),
                    side: BorderSide(
                      color: _priority == 'normal'
                          ? BodockColors.cyan
                          : BodockColors.border,
                    ),
                    label: Text(
                      '일반',
                      style: TextStyle(
                        color: _priority == 'normal'
                            ? BodockColors.cyan
                            : BodockColors.textSecondary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  ChoiceChip(
                    selected: _priority == 'urgent',
                    onSelected: (_) => setState(() => _priority = 'urgent'),
                    backgroundColor: BodockColors.card,
                    selectedColor: BodockColors.danger.withValues(alpha: 0.24),
                    side: BorderSide(
                      color: _priority == 'urgent'
                          ? BodockColors.danger
                          : BodockColors.border,
                    ),
                    label: Text(
                      '긴급',
                      style: TextStyle(
                        color: _priority == 'urgent'
                            ? BodockColors.danger
                            : BodockColors.textSecondary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'Boardest 빠른 문구',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _boardestQuickPhrases.map((phrase) {
                  return ActionChip(
                    backgroundColor: BodockColors.card,
                    side: const BorderSide(color: BodockColors.border),
                    label: Text(
                      phrase,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: () {
                      setState(() {
                        if (_titleCtrl.text.trim().isEmpty) {
                          _titleCtrl.text = '교실 안내';
                        }
                        _bodyCtrl.text = phrase;
                      });
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _titleCtrl,
                style: const TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: BodockColors.background,
                  hintText: '쪽지 제목 (예: 4교시 이동수업 안내)',
                  hintStyle: const TextStyle(color: BodockColors.textSecondary),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: BodockColors.border),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _bodyCtrl,
                maxLines: 3,
                style: const TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 13.5,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: BodockColors.background,
                  hintText: '교실 화면에 표시할 상세 내용을 입력하세요...',
                  hintStyle: const TextStyle(color: BodockColors.textSecondary),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: BodockColors.border),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'RTDB 경로: /$targetPath + sys-rtdb:sendClassMessage',
                style: const TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _sending ? null : _sendMessage,
                  style: FilledButton.styleFrom(
                    backgroundColor: _priority == 'urgent'
                        ? BodockColors.danger
                        : BodockColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.send_rounded),
                  label: Text(
                    _priority == 'urgent' ? '긴급 교실 쪽지 전송' : '교실 쪽지 전송',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildSentHistory(),
      ],
    );

    if (widget.embedded) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: content,
      );
    }

    return Container(
      color: BodockColors.background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: content,
      ),
    );
  }

  Widget _buildSentHistory() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '전송한 쪽지 내역 (${_sentHistory.length}건)',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          if (_sentHistory.isEmpty)
            const Text(
              '아직 전송한 교실 쪽지가 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12.5),
            )
          else
            ..._sentHistory.map((item) {
              final isUrgent = item['priority'] == 'urgent';
              final badgeColor =
                  isUrgent ? BodockColors.danger : BodockColors.cyan;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isUrgent
                        ? BodockColors.danger.withValues(alpha: 0.45)
                        : BodockColors.border,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isUrgent ? '긴급' : '일반',
                            style: TextStyle(
                              color: badgeColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item['title']?.toString() ?? '',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          '${item['targetLabel'] ?? ''} · ${item['timeLabel'] ?? ''}',
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                    if ((item['body']?.toString() ?? '').isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        item['body'].toString(),
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 13,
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

  Widget _stepper(
    String label,
    int value,
    int min,
    int max,
    ValueChanged<int> onChanged,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
          Text(
            '$value',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// TaskDock (`mod-assessment-teacher`) — Teacher Assessment & Class Notice Manager.
/// Syncs assessments and notices to KV store (`boardest_assessments`) and live Firebase
/// RTDB (`assessments/$schoolId/${grade}_$classNo.json`).
class BodockAssessmentTeacherView extends StatefulWidget {
  const BodockAssessmentTeacherView({
    super.key,
    required this.manager,
    this.embedded = false,
  });

  final BodockModuleManager manager;
  final bool embedded;

  @override
  State<BodockAssessmentTeacherView> createState() =>
      _BodockAssessmentTeacherViewState();
}

class _BodockAssessmentTeacherViewState
    extends State<BodockAssessmentTeacherView> {
  static const String _kvNamespace = 'boardest_assessments';
  static const String _itemsKey = 'items';
  static const String _noticesKey = 'notices';

  final TextEditingController _subjectCtrl = TextEditingController(text: '정보');
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _rangeCtrl = TextEditingController();
  final TextEditingController _noticeCtrl = TextEditingController();

  int _targetGrade = 1;
  int _targetClass = 1;
  DateTime _dueDate = DateTime.now().add(const Duration(days: 5));
  bool _loading = true;
  bool _saving = false;
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _notices = [];

  String get _effectiveSchoolId =>
      widget.manager.schoolId.trim().isNotEmpty
          ? widget.manager.schoolId.trim().toLowerCase()
          : 'demo';

  Uri _assessmentsRtdbUri() => Uri.parse(
        '$_kRtdbBaseUrl/assessments/${Uri.encodeComponent(_effectiveSchoolId)}/${_targetGrade}_$_targetClass.json',
      );

  @override
  void initState() {
    super.initState();
    _targetGrade = widget.manager.grade;
    _targetClass = widget.manager.classNo;
    _loadData();
  }

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _titleCtrl.dispose();
    _rangeCtrl.dispose();
    _noticeCtrl.dispose();
    super.dispose();
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  int _daysUntil(String dateStr) {
    final parsed = DateTime.tryParse(dateStr);
    if (parsed == null) return 0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(parsed.year, parsed.month, parsed.day);
    return due.difference(today).inDays;
  }

  String _dDayLabel(int diff) {
    if (diff == 0) return 'D-Day';
    if (diff > 0) return 'D-$diff';
    return 'D+${diff.abs()}';
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _loading = true);
    final parsedItems = <Map<String, dynamic>>[];
    final parsedNotices = <Map<String, dynamic>>[];

    try {
      final rawItems =
          await widget.manager.syscalls.kvGet(_kvNamespace, _itemsKey);
      if (rawItems is List) {
        for (final entry in rawItems) {
          if (entry is Map) {
            parsedItems.add(entry.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }
      final rawNotices =
          await widget.manager.syscalls.kvGet(_kvNamespace, _noticesKey);
      if (rawNotices is List) {
        for (final entry in rawNotices) {
          if (entry is Map) {
            parsedNotices.add(entry.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }
    } catch (_) {}

    try {
      final resp = await http
          .get(_assessmentsRtdbUri())
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200 &&
          resp.body.isNotEmpty &&
          resp.body != 'null') {
        final decoded = jsonDecode(resp.body);
        final remoteItems = decoded is Map ? decoded['items'] : decoded;
        if (remoteItems is List) {
          final seen = parsedItems.map((e) => e['id']?.toString()).toSet();
          for (final entry in remoteItems) {
            if (entry is Map) {
              final map = entry.map((k, v) => MapEntry(k.toString(), v));
              final id = map['id']?.toString();
              if (id == null || seen.add(id)) {
                parsedItems.insert(0, map);
              }
            }
          }
        }
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _items = parsedItems;
      _notices = parsedNotices;
      _loading = false;
    });
  }

  Future<bool> _syncAssessments() async {
    await widget.manager.syscalls.kvSet(_kvNamespace, _itemsKey, _items);
    try {
      final resp = await http
          .put(
            _assessmentsRtdbUri(),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'items': _items,
              'notices': _notices,
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
              'schoolId': _effectiveSchoolId,
              'grade': _targetGrade,
              'classNo': _targetClass,
            }),
          )
          .timeout(const Duration(seconds: 6));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate,
      firstDate: DateTime.now().subtract(const Duration(days: 7)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _dueDate = picked);
    }
  }

  Future<void> _addAssessment() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) return;
    setState(() => _saving = true);

    final newItem = <String, dynamic>{
      'id': 'as_${DateTime.now().millisecondsSinceEpoch}',
      'subject':
          _subjectCtrl.text.trim().isEmpty ? '공통' : _subjectCtrl.text.trim(),
      'title': title,
      'range': _rangeCtrl.text.trim(),
      'dueDate': _formatDate(_dueDate),
      'grade': _targetGrade,
      'classNo': _targetClass,
      'completed': false,
    };

    setState(() {
      _items.insert(0, newItem);
      _titleCtrl.clear();
      _rangeCtrl.clear();
    });

    final synced = await _syncAssessments();
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          synced
              ? '$_targetGrade-$_targetClass반 수행평가 등록 및 RTDB 동기화 완료!'
              : '수행평가가 로컬에 저장되었습니다.',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
        backgroundColor: synced ? BodockColors.pink : BodockColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _addNotice() async {
    final text = _noticeCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() => _saving = true);
    final notice = <String, dynamic>{
      'id': 'notice_${DateTime.now().millisecondsSinceEpoch}',
      'text': text,
      'date': _formatDate(DateTime.now()),
      'author': widget.manager.teacherName.isNotEmpty
          ? widget.manager.teacherName
          : '담임 교사',
    };
    setState(() {
      _notices.insert(0, notice);
      _noticeCtrl.clear();
    });
    await widget.manager.syscalls.kvSet(_kvNamespace, _noticesKey, _notices);
    await _syncAssessments();
    if (!mounted) return;
    setState(() => _saving = false);
  }

  Future<void> _deleteAssessment(int index) async {
    setState(() => _items.removeAt(index));
    await _syncAssessments();
  }

  Future<void> _deleteNotice(int index) async {
    setState(() => _notices.removeAt(index));
    await widget.manager.syscalls.kvSet(_kvNamespace, _noticesKey, _notices);
    await _syncAssessments();
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embedded) ...[
          BodockModuleHeader(
            moduleId: 'mod-assessment-teacher',
            title: 'TaskDock · 교사',
            subtitle:
                '수행평가 출제 · 학급 공지 RTDB 동기화 ($_effectiveSchoolId)',
          ),
          const SizedBox(height: 16),
        ],
        _buildAssessmentComposer(),
        const SizedBox(height: 16),
        _buildAssessmentList(),
        const SizedBox(height: 16),
        _buildNoticeSection(),
      ],
    );

    if (widget.embedded) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: content,
      );
    }

    return Container(
      color: BodockColors.background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: content,
      ),
    );
  }

  Widget _buildAssessmentComposer() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.pink.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.assignment_add,
                  color: BodockColors.pink, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '수행평가 출제 & 학급 동기화',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                onPressed: _loadData,
                tooltip: '새로고침',
                icon: const Icon(Icons.refresh_rounded,
                    color: BodockColors.cyan, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _miniStepper('학년', _targetGrade, 1, 6, (v) {
                setState(() => _targetGrade = v);
                _loadData();
              }),
              _miniStepper('반', _targetClass, 1, 15, (v) {
                setState(() => _targetClass = v);
                _loadData();
              }),
              OutlinedButton.icon(
                onPressed: _pickDueDate,
                style: OutlinedButton.styleFrom(
                  foregroundColor: BodockColors.cyan,
                  side: BorderSide(
                    color: BodockColors.cyan.withValues(alpha: 0.5),
                  ),
                ),
                icon: const Icon(Icons.calendar_today_rounded, size: 15),
                label: Text('마감일: ${_formatDate(_dueDate)}'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _subjectCtrl,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: BodockColors.background,
                    hintText: '과목',
                    hintStyle:
                        const TextStyle(color: BodockColors.textSecondary),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: BodockColors.border),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _titleCtrl,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: BodockColors.background,
                    hintText: '수행평가 제목 (예: 알고리즘 순서도 작성)',
                    hintStyle:
                        const TextStyle(color: BodockColors.textSecondary),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: BodockColors.border),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _rangeCtrl,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 13.5,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: BodockColors.background,
              hintText: '평가 범위 · 준비물 · 유의사항',
              hintStyle: const TextStyle(color: BodockColors.textSecondary),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: BodockColors.border),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _saving ? null : _addAssessment,
              style: FilledButton.styleFrom(
                backgroundColor: BodockColors.pink,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.add_task_rounded, size: 18),
              label: Text(
                '$_targetGrade학년 $_targetClass반 수행평가 등록',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssessmentList() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '등록된 수행평가 (${_items.length}건)',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(color: BodockColors.cyan),
              ),
            )
          else if (_items.isEmpty)
            const Text(
              '등록된 수행평가가 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12.5),
            )
          else
            ...List.generate(_items.length, (i) {
              final item = _items[i];
              final dueStr = item['dueDate']?.toString() ?? '';
              final diff = _daysUntil(dueStr);
              final badgeColor = diff <= 3
                  ? BodockColors.warning
                  : BodockColors.cyan;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BodockColors.border),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _dDayLabel(diff),
                        style: TextStyle(
                          color: badgeColor,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '[${item['subject'] ?? '공통'}] ${item['title'] ?? ''}',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if ((item['range']?.toString() ?? '').isNotEmpty)
                            Text(
                              item['range'].toString(),
                              style: const TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => _deleteAssessment(i),
                      icon: const Icon(Icons.delete_outline_rounded,
                          color: BodockColors.danger, size: 18),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildNoticeSection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.campaign_rounded, color: BodockColors.indigo, size: 20),
              SizedBox(width: 8),
              Text(
                '학급 알림장 · 공지사항',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _noticeCtrl,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: BodockColors.background,
                    hintText: '학급 공지사항 입력...',
                    hintStyle:
                        const TextStyle(color: BodockColors.textSecondary),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: BodockColors.border),
                    ),
                  ),
                  onSubmitted: (_) => _addNotice(),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: _saving ? null : _addNotice,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.indigo,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  '공지 등록',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_notices.isEmpty)
            const Text(
              '등록된 학급 공지가 없습니다.',
              style: TextStyle(color: BodockColors.textSecondary, fontSize: 12.5),
            )
          else
            ...List.generate(_notices.length, (i) {
              final n = _notices[i];
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BodockColors.border),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.push_pin_rounded,
                        color: BodockColors.indigo, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            n['text']?.toString() ?? '',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${n['date'] ?? ''} · ${n['author'] ?? '교사'}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => _deleteNotice(i),
                      icon: const Icon(Icons.close_rounded,
                          color: BodockColors.textSecondary, size: 16),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _miniStepper(
    String label,
    int value,
    int min,
    int max,
    ValueChanged<int> onChanged,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
          Text(
            '$value',
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          IconButton(
            onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            color: BodockColors.cyan,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
