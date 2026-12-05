import 'dart:async';

import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

const Color _bgDark = BodockColors.background;
const Color _surfaceDark = BodockColors.surface;
const Color _cardDark = BodockColors.card;
const Color _cyan = BodockColors.cyan;
const Color _purple = BodockColors.primary;
const Color _orange = BodockColors.warning;
const Color _green = BodockColors.success;

/// Boardest Teacher Control Portal:
/// Online classroom monitor (24h Zero-Waste), 6-digit Stegano OTP generator,
/// one-tap school-wide meal call (`sys-rtdb`), and class message sender.
class BoardestTeacherView extends StatefulWidget {
  const BoardestTeacherView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BoardestTeacherView> createState() => _BoardestTeacherViewState();
}

class _BoardestTeacherViewState extends State<BoardestTeacherView> {
  final TextEditingController _msgCtrl = TextEditingController();
  late final TextEditingController _schoolIdCtrl;
  late final TextEditingController _firstStartCtrl;
  late final TextEditingController _lessonMinCtrl;
  late final TextEditingController _breakMinCtrl;
  late final TextEditingController _lunchMinCtrl;

  int _activeTab = 0; // 0 = 교실 관제 & OTP, 1 = 학교 관리 도구 (School Management Plugin)
  bool _loadingRooms = true;
  List<Map<String, dynamic>> _onlineRooms = [];
  String _selectedTargetClass = 'ALL';
  String? _otpCode;
  int _otpBucket = 0;
  String? _lastMealCallTime;
  final List<String> _recentSentMessages = [];

  // School Management Plugin state
  bool _lookingUpSchool = false;
  bool _refreshingSchoolData = false;
  bool _savingSchoolConfig = false;
  String? _schoolLookupStatus;
  int _cfgGrade = 1;
  int _cfgClassNo = 1;
  int _lunchAfterPeriod = 4;

  static const List<String> _targetClasses = [
    'ALL',
    '1-1',
    '1-2',
    '2-1',
    '2-2',
    '3-1',
  ];

  @override
  void initState() {
    super.initState();
    final ts = widget.manager.timeSettings;
    _schoolIdCtrl = TextEditingController(text: widget.manager.schoolId);
    _firstStartCtrl = TextEditingController(
      text: ts['firstPeriodStart']?.toString() ?? '08:50',
    );
    _lessonMinCtrl = TextEditingController(
      text: (ts['lessonDuration'] ?? 45).toString(),
    );
    _breakMinCtrl = TextEditingController(
      text: (ts['breakDuration'] ?? 10).toString(),
    );
    _lunchMinCtrl = TextEditingController(
      text: (ts['lunchDuration'] ?? 60).toString(),
    );
    _lunchAfterPeriod =
        (ts['lunchAfterPeriod'] as num?)?.toInt() ?? 4;
    _cfgGrade = widget.manager.grade;
    _cfgClassNo = widget.manager.classNo;
    _refreshOnlineClassrooms();
    _generateOtp();
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _schoolIdCtrl.dispose();
    _firstStartCtrl.dispose();
    _lessonMinCtrl.dispose();
    _breakMinCtrl.dispose();
    _lunchMinCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshOnlineClassrooms() async {
    setState(() => _loadingRooms = true);
    try {
      final res = await widget.manager.syscalls
          .ipcCall('sys-rtdb', 'listOnlineClassrooms', {});
      final list = <Map<String, dynamic>>[];
      if (res is Map && res['online'] is List) {
        for (final item in res['online'] as List) {
          if (item is Map) {
            list.add(item.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _onlineRooms = list;
        _loadingRooms = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingRooms = false);
    }
  }

  Future<void> _checkInMyRoom() async {
    final classId = '${widget.manager.grade}-${widget.manager.classNo}';
    await widget.manager.syscalls.ipcCall(
      'sys-rtdb',
      'checkInClassroomOnce',
      {'classId': classId},
    );
    await _refreshOnlineClassrooms();
    if (mounted) _toast('$classId 교실이 온라인으로 체크인되었습니다.', _green);
  }

  Future<void> _generateOtp() async {
    try {
      final now = DateTime.now();
      final totp = ((now.minute * 173 + now.second * 41 + 1111) % 9000 + 1000)
          .toString();
      final res =
          await widget.manager.syscalls.ipcCall('sys-auth', 'encodeOtp', {
        'cloudId': '${widget.manager.classNo}'.padLeft(2, '0'),
        'totp': totp,
      });
      if (!mounted) return;
      if (res is Map) {
        setState(() {
          _otpCode = res['code']?.toString();
          _otpBucket = (res['minuteBucket'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  Future<void> _sendSchoolWideMealCall() async {
    await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
      'targetClass': 'ALL',
      'message': '전 학급 급식실로 질서 있게 이동해 주세요!',
    });
    final now = DateTime.now();
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    if (!mounted) return;
    setState(() => _lastMealCallTime = hhmm);
    _toast('전 학급 급식 호출이 전송되었습니다! ($hhmm)', _orange);
  }

  Future<void> _sendClassMessage() async {
    final msg = _msgCtrl.text.trim();
    if (msg.isEmpty) return;
    await widget.manager.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
      'targetClass': _selectedTargetClass,
      'message': msg,
      'sender': '교사',
    });
    if (!mounted) return;
    setState(() {
      _recentSentMessages.insert(
        0,
        '[${_selectedTargetClass == 'ALL' ? '전 학급' : '$_selectedTargetClass반'}] $msg',
      );
      if (_recentSentMessages.length > 5) _recentSentMessages.removeLast();
      _msgCtrl.clear();
    });
    _toast('학급 쪽지가 전송되었습니다.', _cyan);
  }

  Future<void> _lookupSchoolId() async {
    final id = _schoolIdCtrl.text.trim();
    if (id.isEmpty) {
      setState(() => _schoolLookupStatus = '학교 ID를 입력해 주세요.');
      return;
    }
    setState(() {
      _lookingUpSchool = true;
      _schoolLookupStatus = 'Boardest Control & NEIS 학교 정보 조회 중...';
    });
    final result = await widget.manager.lookupSchoolById(id);
    if (!mounted) return;
    setState(() {
      _lookingUpSchool = false;
      if (result.found) {
        _schoolLookupStatus =
            '연동 완료: ${result.schoolName} (NEIS ${result.atptCode}/${result.sdSchulCode}, 컴시간 ${result.comciganCode})';
        final ts = result.timeSettings;
        if (ts['firstPeriodStart'] != null) {
          _firstStartCtrl.text = ts['firstPeriodStart'].toString();
        }
        if (ts['lessonDuration'] != null) {
          _lessonMinCtrl.text = ts['lessonDuration'].toString();
        }
        if (ts['breakDuration'] != null) {
          _breakMinCtrl.text = ts['breakDuration'].toString();
        }
        if (ts['lunchDuration'] != null) {
          _lunchMinCtrl.text = ts['lunchDuration'].toString();
        }
        if (ts['lunchAfterPeriod'] is num) {
          _lunchAfterPeriod = (ts['lunchAfterPeriod'] as num).toInt();
        }
      } else {
        _schoolLookupStatus = result.error ?? '학교 정보를 찾을 수 없습니다.';
      }
    });
    _toast(
      result.found
          ? '${result.schoolName} 학교 정보가 연동되었습니다.'
          : (result.error ?? '학교 조회 실패'),
      result.found ? _green : _orange,
    );
  }

  Future<void> _refreshNeisAndComcigan() async {
    setState(() => _refreshingSchoolData = true);
    try {
      await widget.manager.refreshSchoolWidgets();
      if (!mounted) return;
      _toast('NEIS 급식 및 컴시간 시간표가 최신 데이터로 갱신되었습니다.', _cyan);
    } catch (e) {
      if (!mounted) return;
      _toast('새로고침 오류: $e', _orange);
    } finally {
      if (mounted) setState(() => _refreshingSchoolData = false);
    }
  }

  Future<void> _saveSchoolManagementSettings() async {
    setState(() => _savingSchoolConfig = true);
    try {
      final lessonDur = int.tryParse(_lessonMinCtrl.text.trim()) ?? 45;
      final breakDur = int.tryParse(_breakMinCtrl.text.trim()) ?? 10;
      final lunchDur = int.tryParse(_lunchMinCtrl.text.trim()) ?? 60;
      final firstStart = _firstStartCtrl.text.trim().isNotEmpty
          ? _firstStartCtrl.text.trim()
          : '08:50';

      await widget.manager.syscalls.ipcCall('sys-school', 'setProfile', {
        'grade': _cfgGrade,
        'classNo': _cfgClassNo,
        'timeSettings': {
          'firstPeriodStart': firstStart,
          'lessonDuration': lessonDur.clamp(25, 70),
          'breakDuration': breakDur.clamp(5, 30),
          'lunchDuration': lunchDur.clamp(30, 90),
          'lunchAfterPeriod': _lunchAfterPeriod,
        },
      });
      if (!mounted) return;
      _toast('학급($_cfgGrade-$_cfgClassNo) 및 시정표 설정이 저장되었습니다.', _green);
    } catch (e) {
      if (!mounted) return;
      _toast('설정 저장 오류: $e', _orange);
    } finally {
      if (mounted) setState(() => _savingSchoolConfig = false);
    }
  }

  void _toast(String text, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          text,
          style:
              const TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _bgDark,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTeacherHeader(),
            const SizedBox(height: 14),
            _buildTeacherPluginTabs(),
            const SizedBox(height: 16),
            if (_activeTab == 0) ...[
              _buildOnlineRoomsSection(),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, constraints) {
                  final stacked = constraints.maxWidth < 700;
                  final otpCard = _buildOtpGeneratorCard();
                  final mealCard = _buildMealCallCard();
                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        otpCard,
                        const SizedBox(height: 14),
                        mealCard,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: otpCard),
                      const SizedBox(width: 16),
                      Expanded(child: mealCard),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              _buildClassMessageCard(),
            ] else
              _buildSchoolManagementPluginTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildTeacherPluginTabs() {
    const tabs = [
      (label: '교실 관제 & OTP', icon: Icons.dashboard_customize_rounded),
      (label: '학교 관리 도구 (플러그인)', icon: Icons.account_balance_rounded),
    ];
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        children: List.generate(tabs.length, (i) {
          final active = _activeTab == i;
          return Expanded(
            child: InkWell(
              onTap: () => setState(() => _activeTab = i),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                decoration: BoxDecoration(
                  color: active
                      ? BodockColors.primary.withValues(alpha: 0.22)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: active
                        ? BodockColors.cyan.withValues(alpha: 0.6)
                        : Colors.transparent,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      tabs[i].icon,
                      size: 18,
                      color: active ? BodockColors.cyan : BodockColors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        tabs[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? BodockColors.textPrimary : BodockColors.textSecondary,
                          fontSize: 13,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildSchoolManagementPluginTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. School ID Lookup + NEIS/Comcigan Sync
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: BodockColors.primary.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const BodockPluginLogo(moduleId: 'sys-school', size: 36),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '학교 ID 조회 & NEIS / 컴시간 동기화',
                          style: TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '학교 ID로 NEIS 교육청 코드 · 컴시간 시간표 · 시정표를 자동 연동합니다.',
                          style: TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _refreshingSchoolData ? null : _refreshNeisAndComcigan,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _cyan,
                      side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                    ),
                    icon: _refreshingSchoolData
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: _cyan),
                          )
                        : const Icon(Icons.sync_rounded, size: 16),
                    label: const Text('NEIS · 컴시간 새로고침'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _schoolIdCtrl,
                      style: const TextStyle(color: BodockColors.textPrimary, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: '학교 ID 입력 (예: seoul-high)',
                        hintStyle: const TextStyle(color: BodockColors.textSecondary),
                        filled: true,
                        fillColor: _bgDark,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: BodockColors.border),
                        ),
                      ),
                      onSubmitted: (_) => _lookupSchoolId(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _lookingUpSchool ? null : _lookupSchoolId,
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    ),
                    icon: _lookingUpSchool
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.search_rounded, size: 18),
                    label: const Text('학교 조회', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _schoolMetaChip('학교명', widget.manager.schoolName.isNotEmpty ? widget.manager.schoolName : '미등록'),
                  _schoolMetaChip('NEIS 코드', widget.manager.sdSchulCode.isNotEmpty ? '${widget.manager.atptCode}/${widget.manager.sdSchulCode}' : '미연동'),
                  _schoolMetaChip('컴시간 코드', widget.manager.comciganCode > 0 ? '${widget.manager.comciganCode}' : '미연동'),
                ],
              ),
              if (_schoolLookupStatus != null) ...[
                const SizedBox(height: 8),
                Text(
                  _schoolLookupStatus!,
                  style: const TextStyle(color: _cyan, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        // 2. Bell Schedule / TimeSettings & Class/Room Config
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.notifications_active_rounded, color: _cyan, size: 20),
                  SizedBox(width: 8),
                  Text(
                    '시정표(종소리) & 학급 / 교실 구성',
                    style: TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _compactSettingField('1교시 시작 (HH:MM)', _firstStartCtrl, width: 150),
                  _compactSettingField('수업 시간 (분)', _lessonMinCtrl, width: 120),
                  _compactSettingField('쉬는 시간 (분)', _breakMinCtrl, width: 120),
                  _compactSettingField('점심 시간 (분)', _lunchMinCtrl, width: 120),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _stepperPill(
                    label: '점심 시작 교시 후',
                    value: '$_lunchAfterPeriod교시 후',
                    onDec: _lunchAfterPeriod > 3
                        ? () => setState(() => _lunchAfterPeriod--)
                        : null,
                    onInc: _lunchAfterPeriod < 5
                        ? () => setState(() => _lunchAfterPeriod++)
                        : null,
                  ),
                  _stepperPill(
                    label: '담당 학년',
                    value: '$_cfgGrade학년',
                    onDec: _cfgGrade > 1 ? () => setState(() => _cfgGrade--) : null,
                    onInc: _cfgGrade < 6 ? () => setState(() => _cfgGrade++) : null,
                  ),
                  _stepperPill(
                    label: '담당 반',
                    value: '$_cfgClassNo반',
                    onDec: _cfgClassNo > 1 ? () => setState(() => _cfgClassNo--) : null,
                    onInc: _cfgClassNo < 20 ? () => setState(() => _cfgClassNo++) : null,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: _savingSchoolConfig ? null : _saveSchoolManagementSettings,
                    style: FilledButton.styleFrom(
                      backgroundColor: _cyan,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    ),
                    icon: const Icon(Icons.save_rounded, size: 18),
                    label: const Text('시정표 · 교실 설정 저장', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _sendSchoolWideMealCall,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _orange,
                      side: BorderSide(color: _orange.withValues(alpha: 0.6)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    icon: const Icon(Icons.campaign_rounded, size: 18),
                    label: const Text('전 학급 급식 호출', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _schoolMetaChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: BodockColors.border),
      ),
      child: Text(
        '$label: $value',
        style: const TextStyle(color: BodockColors.textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _compactSettingField(
    String label,
    TextEditingController ctrl, {
    required double width,
  }) {
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: BodockColors.textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: ctrl,
            style: const TextStyle(color: BodockColors.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              filled: true,
              fillColor: _bgDark,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: BodockColors.border),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepperPill({
    required String label,
    required String value,
    VoidCallback? onDec,
    VoidCallback? onInc,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: const TextStyle(color: BodockColors.textSecondary, fontSize: 12),
          ),
          IconButton(
            onPressed: onDec,
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
            color: _cyan,
            visualDensity: VisualDensity.compact,
          ),
          Text(
            value,
            style: const TextStyle(color: BodockColors.textPrimary, fontSize: 13, fontWeight: FontWeight.w800),
          ),
          IconButton(
            onPressed: onInc,
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            color: _cyan,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildTeacherHeader() {
    final school = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : 'Bo-dock 스마트 스쿨';
    return BodockModuleHeader(
      moduleId: 'mod-teacher',
      title: 'TeacherDock',
      subtitle: '$school · 교실 관제 · 학교 관리 도구 플러그인',
    );
  }

  Widget _buildOnlineRoomsSection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sensors_rounded, color: _green, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '온라인 교실 모니터 (24h Zero-Waste)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _checkInMyRoom,
                icon: const Icon(Icons.add_location_alt_rounded,
                    size: 16, color: _green),
                label: const Text('내 교실 체크인',
                    style: TextStyle(color: _green)),
              ),
              IconButton(
                onPressed: _refreshOnlineClassrooms,
                tooltip: '새로고침',
                icon: const Icon(Icons.refresh_rounded, color: _cyan, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_loadingRooms)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator(color: _cyan)),
            )
          else if (_onlineRooms.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _cardDark,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '최근 24시간 내 체크인된 온라인 교실이 없습니다. 교실 체크인을 눌러 상태를 등록할 수 있습니다.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.62),
                  fontSize: 12.5,
                ),
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _onlineRooms.map((room) {
                final classId = room['classId']?.toString() ?? '1-1';
                return Container(
                  width: 155,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _cardDark,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _green.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.circle, size: 9, color: _green),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$classId 교실',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'ONLINE · 24h TTL',
                              style: TextStyle(
                                color: _green.withValues(alpha: 0.85),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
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

  Widget _buildOtpGeneratorCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _cyan.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.vpn_key_rounded, color: _cyan, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '6자리 Stegano OTP 생성기',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                onPressed: _generateOtp,
                tooltip: '새 OTP 발급',
                icon: const Icon(Icons.autorenew_rounded, color: _cyan),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: BoxDecoration(
              color: _bgDark,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _cyan.withValues(alpha: 0.25)),
            ),
            child: Column(
              children: [
                Text(
                  _otpCode ?? '------',
                  style: const TextStyle(
                    color: _cyan,
                    fontSize: 32,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 8,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Bucket #$_otpBucket · 교실 클라우드 즉시 연동',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.58),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMealCallCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _orange.withValues(alpha: 0.38)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.restaurant_rounded, color: _orange, size: 20),
              SizedBox(width: 8),
              Text(
                '원터치 급식 호출 (RTDB)',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '연결된 모든 교실 전자칠판 화면에 급식 이동 알림 배너를 즉시 띄웁니다.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 12.5,
            ),
          ),
          if (_lastMealCallTime != null) ...[
            const SizedBox(height: 8),
            Text(
              '최근 호출 시각: $_lastMealCallTime',
              style: const TextStyle(
                color: _green,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _sendSchoolWideMealCall,
              style: ElevatedButton.styleFrom(
                backgroundColor: _orange,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.campaign_rounded),
              label: const Text(
                '전 학급 급식 호출',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClassMessageCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.mark_chat_unread_rounded, color: _purple, size: 20),
              SizedBox(width: 8),
              Text(
                '학급 쪽지 전송',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _targetClasses.map((cls) {
              final selected = _selectedTargetClass == cls;
              return ChoiceChip(
                selected: selected,
                onSelected: (_) => setState(() => _selectedTargetClass = cls),
                backgroundColor: _cardDark,
                selectedColor: _purple.withValues(alpha: 0.3),
                side: BorderSide(
                  color: selected
                      ? _purple
                      : Colors.white.withValues(alpha: 0.12),
                ),
                label: Text(
                  cls == 'ALL' ? '전 학급' : '$cls반',
                  style: TextStyle(
                    color: selected ? Colors.white : Colors.white70,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _msgCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: '교실 화면으로 전송할 학급 쪽지를 입력하세요...',
                    hintStyle:
                        TextStyle(color: Colors.white.withValues(alpha: 0.42)),
                    filled: true,
                    fillColor: _bgDark,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 13),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onSubmitted: (_) => _sendClassMessage(),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: _sendClassMessage,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _cyan,
                  foregroundColor: Colors.black,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.send_rounded, size: 18),
                label: const Text('전송',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          if (_recentSentMessages.isNotEmpty) ...[
            const SizedBox(height: 12),
            ..._recentSentMessages.map(
              (m) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• $m',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.68),
                    fontSize: 12.5,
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

/// Boardest Student Dashboard:
/// Live next-class card, D-Day assessment preview, today's meal preview,
/// and built-in live 25-minute Pomodoro study timer.
class BoardestStudentView extends StatefulWidget {
  const BoardestStudentView({
    super.key,
    required this.manager,
  });

  final BodockModuleManager manager;

  @override
  State<BoardestStudentView> createState() => _BoardestStudentViewState();
}

class _BoardestStudentViewState extends State<BoardestStudentView> {
  static const int _focusSeconds = 25 * 60;
  static const int _breakSeconds = 5 * 60;

  bool _loading = true;
  List<Map<String, dynamic>> _periods = [];
  List<Map<String, dynamic>> _assessments = [];
  List<String> _mealDishes = [];
  String _mealCalories = '';

  // Live Pomodoro Timer state
  bool _isBreakMode = false;
  int _remainingSeconds = _focusSeconds;
  bool _timerRunning = false;
  int _completedPomodoros = 0;
  Timer? _pomodoroTimer;

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
  }

  @override
  void dispose() {
    _pomodoroTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadDashboardData() async {
    setState(() => _loading = true);
    try {
      final ttRes = await widget.manager.syscalls.ipcCall(
        'sys-neis',
        'getTimetable',
        {'grade': widget.manager.grade, 'classNo': widget.manager.classNo},
      );
      final mealRes =
          await widget.manager.syscalls.ipcCall('sys-neis', 'getMeal', {});
      final kvAssessments = await widget.manager.syscalls
          .kvGet('boardest_assessments', 'items');

      final periods = <Map<String, dynamic>>[];
      if (ttRes is Map && ttRes['periods'] is List) {
        for (final p in ttRes['periods'] as List) {
          if (p is Map) {
            periods.add(p.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      }

      final dishes = <String>[];
      var calories = '';
      if (mealRes is Map) {
        if (mealRes['dishes'] is List) {
          for (final d in mealRes['dishes'] as List) {
            dishes.add(d.toString());
          }
        }
        calories = mealRes['calories']?.toString() ?? '';
      }

      final assessments = <Map<String, dynamic>>[];
      if (kvAssessments is List && kvAssessments.isNotEmpty) {
        for (final item in kvAssessments) {
          if (item is Map) {
            assessments.add(item.map((k, v) => MapEntry(k.toString(), v)));
          }
        }
      } else {
        final schedRes = await widget.manager.syscalls
            .ipcCall('sys-neis', 'getSchedule', {});
        if (schedRes is Map && schedRes['events'] is List) {
          for (final ev in schedRes['events'] as List) {
            if (ev is Map) {
              assessments.add({
                'subject': '학사',
                'title': ev['title']?.toString() ?? '',
                'dDay': ev['dDay']?.toString() ?? 'D-3',
              });
            }
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _periods = periods;
        _mealDishes = dishes;
        _mealCalories = calories;
        _assessments = assessments;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _togglePomodoro() {
    if (_timerRunning) {
      _pomodoroTimer?.cancel();
      setState(() => _timerRunning = false);
      return;
    }
    setState(() => _timerRunning = true);
    _pomodoroTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remainingSeconds > 1) {
        setState(() => _remainingSeconds--);
      } else {
        timer.cancel();
        setState(() {
          _timerRunning = false;
          if (!_isBreakMode) {
            _completedPomodoros++;
            _isBreakMode = true;
            _remainingSeconds = _breakSeconds;
          } else {
            _isBreakMode = false;
            _remainingSeconds = _focusSeconds;
          }
        });
      }
    });
  }

  void _resetPomodoro({bool? breakMode}) {
    _pomodoroTimer?.cancel();
    final targetBreak = breakMode ?? _isBreakMode;
    setState(() {
      _timerRunning = false;
      _isBreakMode = targetBreak;
      _remainingSeconds = targetBreak ? _breakSeconds : _focusSeconds;
    });
  }

  String _formatTimer(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _computeDDay(Map<String, dynamic> item) {
    if (item['dDay'] != null) return item['dDay'].toString();
    final dueStr = item['dueDate']?.toString() ?? '';
    final parsed = DateTime.tryParse(dueStr);
    if (parsed == null) return 'D-Day';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(parsed.year, parsed.month, parsed.day);
    final diff = due.difference(today).inDays;
    if (diff == 0) return 'D-Day';
    if (diff > 0) return 'D-$diff';
    return 'D+${diff.abs()}';
  }

  Map<String, dynamic>? _resolveNextClass() {
    if (_periods.isEmpty) return null;
    final hour = DateTime.now().hour;
    final idx = (hour - 8).clamp(0, _periods.length - 1);
    return _periods[idx];
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _bgDark,
      child: _loading
          ? const Center(child: CircularProgressIndicator(color: _cyan))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildStudentHeader(),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final stacked = constraints.maxWidth < 740;
                      final leftCol = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildNextClassCard(),
                          const SizedBox(height: 14),
                          _buildAssessmentPreviewCard(),
                          const SizedBox(height: 14),
                          _buildMealPreviewCard(),
                        ],
                      );
                      final rightCol = _buildPomodoroCard();
                      if (stacked) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            leftCol,
                            const SizedBox(height: 14),
                            rightCol,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: leftCol),
                          const SizedBox(width: 16),
                          Expanded(flex: 5, child: rightCol),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildStudentHeader() {
    final school = widget.manager.schoolName.isNotEmpty
        ? widget.manager.schoolName
        : 'Bo-dock 스마트 스쿨';
    return BodockModuleHeader(
      moduleId: 'mod-student',
      title: 'StudentDock',
      subtitle: '$school ${widget.manager.grade}학년 ${widget.manager.classNo}반 · 다음 수업 · 포모도로',
      trailing: [
        IconButton(
          tooltip: '대시보드 새로고침',
          onPressed: _loadDashboardData,
          icon: const Icon(Icons.refresh_rounded, color: _cyan),
        ),
      ],
    );
  }

  Widget _buildNextClassCard() {
    final next = _resolveNextClass();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _cyan.withValues(alpha: 0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.schedule_rounded, color: _cyan, size: 20),
              SizedBox(width: 8),
              Text(
                '다음 수업 시간표',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (next != null)
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: _cyan.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${next['period']}교시',
                    style: const TextStyle(
                      color: _cyan,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        next['subject']?.toString() ?? '수업',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '담당: ${next['teacher'] ?? '교사'}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          if (_periods.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _periods.map((p) {
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: _surfaceDark,
                    borderRadius: BorderRadius.circular(8),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  child: Text(
                    '${p['period']}교시 ${p['subject']}',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAssessmentPreviewCard() {
    final preview = _assessments.take(3).toList();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _purple.withValues(alpha: 0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.event_note_rounded, color: _purple, size: 20),
              SizedBox(width: 8),
              Text(
                '다가오는 수행평가 D-Day',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (preview.isEmpty)
            Text(
              '예정된 수행평가가 없습니다.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.58)),
            )
          else
            ...preview.map((item) {
              final dDay = _computeDDay(item);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: _surfaceDark,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: _orange.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        dDay,
                        style: const TextStyle(
                          color: _orange,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        item['title']?.toString() ?? '',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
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

  Widget _buildMealPreviewCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _green.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.lunch_dining_rounded, color: _green, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '오늘의 급식',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (_mealCalories.isNotEmpty)
                Text(
                  _mealCalories,
                  style: const TextStyle(
                    color: _green,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_mealDishes.isEmpty)
            Text(
              '오늘의 급식 정보를 불러오지 못했습니다.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.58)),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _mealDishes.map((dish) {
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _surfaceDark,
                    borderRadius: BorderRadius.circular(10),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  child: Text(
                    dish,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildPomodoroCard() {
    final total = _isBreakMode ? _breakSeconds : _focusSeconds;
    final progress = _remainingSeconds / total;
    final accent = _isBreakMode ? _green : _cyan;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.timer_rounded, color: accent, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '포모도로 집중 타이머',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _purple.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '완료 $_completedPomodoros회',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ChoiceChip(
                selected: !_isBreakMode,
                onSelected: (_) => _resetPomodoro(breakMode: false),
                backgroundColor: _surfaceDark,
                selectedColor: _cyan.withValues(alpha: 0.22),
                side: BorderSide(
                    color: !_isBreakMode ? _cyan : Colors.white12),
                label: const Text('25분 집중',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 10),
              ChoiceChip(
                selected: _isBreakMode,
                onSelected: (_) => _resetPomodoro(breakMode: true),
                backgroundColor: _surfaceDark,
                selectedColor: _green.withValues(alpha: 0.22),
                side: BorderSide(
                    color: _isBreakMode ? _green : Colors.white12),
                label: const Text('5분 휴식',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: 176,
            height: 176,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CircularProgressIndicator(
                  value: progress,
                  strokeWidth: 9,
                  backgroundColor: _bgDark,
                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _formatTimer(_remainingSeconds),
                        style: TextStyle(
                          color: accent,
                          fontSize: 38,
                          fontWeight: FontWeight.w900,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isBreakMode ? '휴식 시간' : '집중 공부 중',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.62),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ElevatedButton.icon(
                onPressed: _togglePomodoro,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: Icon(
                  _timerRunning
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
                label: Text(
                  _timerRunning ? '일시정지' : '시작',
                  style: const TextStyle(
                      fontSize: 14.5, fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () => _resetPomodoro(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: const Text('리셋'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
