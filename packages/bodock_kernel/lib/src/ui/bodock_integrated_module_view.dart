import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import '../services/meal_dish_parser.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_pen_dock_view.dart';
import 'bodock_store_view.dart';



/// Default user-facing Korean fallback shown when dynamic IPC/status text
/// contains a raw JSON payload instead of a human-readable message.
const String kBodockDefaultSanitizedFallback =
    '연동 정보를 불러오지 못했습니다. 다시 시도해 주세요.';

final RegExp _bodockRawJsonSignatureRe = RegExp(
  r'\{\s*"(?:ok|error|data|service|method)"\s*:',
);

/// Returns `true` when [text] looks like a raw JSON payload or embeds an IPC
/// debug envelope (e.g. `{"ok":...}`, `{"error":...}`, `{"data":...}`, or a
/// valid JSON object/array string `{...}` / `[...]`).
bool bodockLooksLikeRawJson(String? text) {
  if (text == null) return false;
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;

  if (_bodockRawJsonSignatureRe.hasMatch(trimmed)) {
    return true;
  }

  final isObjectCandidate = trimmed.startsWith('{') && trimmed.endsWith('}');
  final isArrayCandidate = trimmed.startsWith('[') && trimmed.endsWith(']');
  if (isObjectCandidate || isArrayCandidate) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map || decoded is List) {
        return true;
      }
    } catch (_) {
      // Not valid JSON (e.g. "[공지] ..."); allow normal display text.
    }
  }
  return false;
}

/// Sanitizes dynamic status, error, or IPC text before displaying it in UI.
///
/// Replaces null, blank, or raw-JSON strings ([bodockLooksLikeRawJson]) with
/// [fallback].
String bodockSanitizeDisplayText(
  String? text, {
  String fallback = kBodockDefaultSanitizedFallback,
}) {
  if (text == null) return fallback;
  final trimmed = text.trim();
  if (trimmed.isEmpty || bodockLooksLikeRawJson(trimmed)) {
    return fallback;
  }
  return trimmed;
}

/// Integrated native-Flutter runner for all first-party Bo-dock modules when
/// running inside `fast.bodock.753210.xyz` / `teach.753210.xyz` (Web) without
/// ever falling back to external `*.basic.*` link cards.
class BodockIntegratedModuleView extends StatefulWidget {
  const BodockIntegratedModuleView({
    super.key,
    required this.manager,
    required this.module,
    this.initialParams = const {},
    this.hideHeader = false,
    this.onClose,
  });

  final BodockModuleManager manager;
  final BodockModuleManifest module;
  final Map<String, dynamic> initialParams;
  final bool hideHeader;
  final VoidCallback? onClose;

  @override
  State<BodockIntegratedModuleView> createState() =>
      _BodockIntegratedModuleViewState();
}

class _BodockIntegratedModuleViewState
    extends State<BodockIntegratedModuleView> {
  bool _loading = false;
  String? _statusMessage;
  bool _statusRequiresRetry = false;
  List<Map<String, dynamic>> _driveFiles = const [];
  final TextEditingController _msgController = TextEditingController();
  final TextEditingController _noticeController = TextEditingController();
  final TextEditingController _taskSubjectController = TextEditingController();
  final TextEditingController _taskTitleController = TextEditingController();
  final FocusNode _taskTitleFocusNode = FocusNode();
  final TextEditingController _taskDdayController = TextEditingController();
  final List<Map<String, String>> _localMessages = [];
  final List<Map<String, String>> _roomNotices = [];
  final List<Map<String, dynamic>> _assessments = [];
  String _assessmentFilter = '전체';
  int _randomMax = 30;
  int? _pickedNumber;
  int _selectedCallGrade = 1;
  int _selectedCallClass = 1;
  bool _timetableWeeklyView = true;
  bool _schoolDataLoading = false;
  int _mealDayOffset = 0;
  bool _sendingMealCall = false;
  final List<Map<String, dynamic>> _mealCallHistory = [];

  bool get _hasSchoolConfig =>
      widget.manager.schoolName.trim().isNotEmpty ||
      widget.manager.comciganCode > 0 ||
      widget.manager.sdSchulCode.trim().isNotEmpty ||
      widget.manager.schoolId.trim().isNotEmpty;

  String get _canonicalKey {
    return widget.module.id
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^(mod-|sys-|first-)'), '')
        .replaceAll(RegExp(r'-(teacher|student|class)$'), '');
  }

  @override
  void initState() {
    super.initState();
    widget.manager.addListener(_onManagerUpdated);
    _bootstrapModuleData();
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerUpdated);
    _msgController.dispose();
    _noticeController.dispose();
    _taskSubjectController.dispose();
    _taskTitleController.dispose();
    _taskTitleFocusNode.dispose();
    _taskDdayController.dispose();
    super.dispose();
  }

  void _onManagerUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _bootstrapModuleData() async {
    final key = _canonicalKey;
    if (key == 'cloud' || key == 'clouddock' || key == 'drive-manager' || key == 'files' || key == 'filesdock') {
      await _refreshDriveFiles();
    } else if (key == 'timetable' ||
        key == 'timetabledock' ||
        key == 'meal' ||
        key == 'eat' ||
        key == 'eatdock' ||
        key == 'meal-call' ||
        key == 'mealcall' ||
        key == 'eat-call' ||
        key == 'eatcall' ||
        key == 'mealcalldock') {
      if (_hasSchoolConfig &&
          (widget.manager.cachedTodayTimetable == null ||
              widget.manager.cachedTodayMeal == null)) {
        unawaited(_refreshSchoolData());
      }
      if (key == 'meal-call' ||
          key == 'mealcall' ||
          key == 'eat-call' ||
          key == 'eatcall' ||
          key == 'mealcalldock') {
        await _loadMealCallHistory();
      }
      await _loadRoomNotices();
    } else if (key == 'class-msg' ||
        key == 'msgdock' ||
        key == 'teacher' ||
        key == 'teacherdock' ||
        key == 'teacher-hub') {
      if (_hasSchoolConfig &&
          (widget.manager.cachedTodayTimetable == null ||
              widget.manager.cachedTodayMeal == null)) {
        unawaited(_refreshSchoolData());
      }
      await _loadRoomNotices();
      await _loadMealCallHistory();
    } else if (key == 'assessment' || key == 'taskdock') {
      await _loadAssessments();
    }
  }

  Future<void> _refreshSchoolData() async {
    if (_schoolDataLoading) return;
    if (mounted) {
      setState(() => _schoolDataLoading = true);
    }
    try {
      await widget.manager.refreshSchoolWidgets();
    } catch (_) {
      // Fallbacks are handled inside BodockModuleManager; never crash UI.
    } finally {
      if (mounted) {
        setState(() => _schoolDataLoading = false);
      }
    }
  }

  Future<void> _loadMealCallHistory() async {
    try {
      final raw = await widget.manager.syscalls.kvGet(
        'sys-school',
        'meal_call_history',
      );
      if (raw is List && mounted) {
        setState(() {
          _mealCallHistory
            ..clear()
            ..addAll(
              raw.whereType<Map>().map(
                    (e) => e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
            );
        });
        return;
      }
      final last = await widget.manager.syscalls.kvGet(
        'sys-school',
        'last_meal_call',
      );
      if (last is Map && mounted) {
        setState(() {
          _mealCallHistory
            ..clear()
            ..add(last.map((k, v) => MapEntry(k.toString(), v)));
        });
      }
    } catch (_) {}
  }

  Future<void> _sendMealCall() async {
    if (_sendingMealCall) return;
    final grade = _selectedCallGrade;
    final classNo = _selectedCallClass;
    final now = DateTime.now();
    final timeLabel =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final entry = <String, dynamic>{
      'grade': grade,
      'classNo': classNo,
      'at': now.toIso8601String(),
      'time': timeLabel,
      'sender': widget.manager.teacherName.isNotEmpty
          ? widget.manager.teacherName
          : '교사',
    };

    if (mounted) {
      setState(() => _sendingMealCall = true);
    }

    var syncedRtdb = false;
    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendMealCall',
        {
          'grade': grade,
          'classNo': classNo,
          'schoolId': widget.manager.schoolId,
          'at': entry['at'],
        },
      );
      if (res is Map && res['ok'] == true) {
        syncedRtdb = true;
      }
    } catch (_) {
      // Offline or RTDB unconfigured: persist locally cleanly.
    }

    entry['synced'] = syncedRtdb;

    try {
      await widget.manager.syscalls.kvSet('sys-school', 'last_meal_call', entry);
      final updatedHistory = <Map<String, dynamic>>[
        entry,
        ..._mealCallHistory,
      ].take(12).toList();
      await widget.manager.syscalls.kvSet(
        'sys-school',
        'meal_call_history',
        updatedHistory,
      );
      if (mounted) {
        setState(() {
          _mealCallHistory
            ..clear()
            ..addAll(updatedHistory);
        });
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _sendingMealCall = false;
        _statusRequiresRetry = false;
        _statusMessage = syncedRtdb
            ? '$grade학년 $classNo반 급식실 이동 호출을 실시간 전송했습니다.'
            : '$grade학년 $classNo반 급식실 이동 호출을 전송했습니다.';
      });
    }
  }

  Future<void> _loadAssessments() async {
    try {
      dynamic raw = await widget.manager.syscalls.kvGet('mod-assessment', 'items');
      if (raw is! List || raw.isEmpty) {
        final alt = await widget.manager.syscalls.kvGet(
          'assessment',
          'mod_assessment_items',
        );
        if (alt is List && alt.isNotEmpty) {
          raw = alt;
        }
      }
      if (raw is List && mounted) {
        final parsed = raw
            .whereType<Map>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
        setState(() {
          _assessments
            ..clear()
            ..addAll(parsed);
        });
      }
    } catch (_) {}
  }

  Future<void> _persistAssessments() async {
    try {
      await widget.manager.syscalls.kvSet(
        'mod-assessment',
        'items',
        _assessments,
      );
    } catch (_) {}
  }

  Future<void> _addAssessment() async {
    final title = _taskTitleController.text.trim();
    if (title.isEmpty) return;
    final subject = _taskSubjectController.text.trim().isNotEmpty
        ? _taskSubjectController.text.trim()
        : '공통';
    final dday = _taskDdayController.text.trim().isNotEmpty
        ? _taskDdayController.text.trim()
        : 'D-7';
    final item = <String, dynamic>{
      'id': 'task-${DateTime.now().millisecondsSinceEpoch}',
      'subject': subject,
      'title': title,
      'dday': dday,
      'done': false,
    };
    setState(() {
      _assessments.insert(0, item);
      _taskTitleController.clear();
      _taskDdayController.clear();
    });
    await _persistAssessments();
  }

  Future<void> _toggleAssessmentDone(Map<String, dynamic> item) async {
    setState(() {
      item['done'] = !(item['done'] == true);
    });
    await _persistAssessments();
  }

  Future<void> _deleteAssessment(Map<String, dynamic> item) async {
    setState(() {
      _assessments.remove(item);
    });
    await _persistAssessments();
  }

  Future<void> _loadRoomNotices() async {
    try {
      final raw = await widget.manager.syscalls.kvGet(
        'sys-school',
        'special_room_notices_${widget.manager.roomId.isNotEmpty ? widget.manager.roomId : 'default'}',
      );
      if (raw is List && mounted) {
        setState(() {
          _roomNotices
            ..clear()
            ..addAll(
              raw.whereType<Map>().map(
                    (e) => e.map((k, v) => MapEntry(k.toString(), v.toString())),
                  ),
            );
        });
      }
    } catch (_) {}
  }

  Future<void> _saveRoomNotice(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final entry = <String, String>{
      'text': trimmed,
      'sender': widget.manager.teacherName.isNotEmpty
          ? widget.manager.teacherName
          : (widget.manager.teacherEmail.isNotEmpty
              ? widget.manager.teacherEmail
              : '전용실 관리자'),
      'time': '$hh:$mm',
    };
    setState(() {
      _roomNotices.insert(0, entry);
      _noticeController.clear();
    });
    try {
      await widget.manager.syscalls.kvSet(
        'sys-school',
        'special_room_notices_${widget.manager.roomId.isNotEmpty ? widget.manager.roomId : 'default'}',
        _roomNotices,
      );
    } catch (_) {}
  }

  Future<void> _refreshDriveFiles() async {
    final email = widget.manager.teacherEmail.isNotEmpty
        ? widget.manager.teacherEmail
        : (widget.manager.cloudTeacherEmail ?? '');
    if (email.isEmpty && widget.manager.teacherDriveToken.isEmpty) {
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _statusRequiresRetry = false;
        _statusMessage = 'Google Drive (appDataFolder) 동기화 중...';
      });
    }
    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-drive',
        'listFiles',
        const {'space': 'appDataFolder'},
      );
      if (res is Map && res['ok'] == false) {
        final rawErr = res['error']?.toString();
        if (mounted) {
          setState(() {
            _loading = false;
            _statusRequiresRetry = true;
            _statusMessage = bodockSanitizeDisplayText(rawErr);
          });
        }
        return;
      }
      if (res is String && bodockLooksLikeRawJson(res)) {
        if (mounted) {
          setState(() {
            _loading = false;
            _statusRequiresRetry = true;
            _statusMessage = kBodockDefaultSanitizedFallback;
          });
        }
        return;
      }
      final files = (res is Map && res['files'] is List)
          ? (res['files'] as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList()
          : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _driveFiles = files;
          _loading = false;
          _statusRequiresRetry = false;
          _statusMessage = files.isEmpty
              ? 'Google Drive appDataFolder에 저장된 파일이 없습니다.'
              : 'Google Drive appDataFolder · ${files.length}개 파일 동기화됨';
        });
      }
    } catch (e) {
      if (mounted) {
        final rawErr = e.toString();
        final looksRaw = bodockLooksLikeRawJson(rawErr);
        setState(() {
          _loading = false;
          _statusRequiresRetry = looksRaw;
          _statusMessage = looksRaw
              ? kBodockDefaultSanitizedFallback
              : bodockSanitizeDisplayText(
                  'Drive 동기화 대기 중 (실제 Google 로그인 필요): $rawErr',
                );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = _canonicalKey;
    if (key == 'store') {
      return BodockStoreView(
        manager: widget.manager,
        onOpenModule: (m) => widget.manager.syscalls.openModule(m.id),
      );
    }

    final displayName = bodockDisplayName(
      widget.module.id,
      fallback: widget.module.name,
    );

    return _wrapMaterialHost(
      context,
      CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): _handleClose,
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              _handleClose();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: ColoredBox(
            color: BodockSurfaceTokens.bg,
            child: Column(
              children: [
                if (!widget.hideHeader) _buildHeader(displayName),
                Expanded(
                  child: (key == 'pendock' ||
                          key == 'pen-dock' ||
                          key == 'board-tools' ||
                          key == 'boardest' ||
                          key == 'whiteboard')
                      ? BodockPenDockView(manager: widget.manager)
                      : _wrapModuleBody(
                          switch (key) {
                            'timetable' || 'timetabledock' =>
                              _buildTimetableBody(),
                            'cloud' ||
                            'clouddock' ||
                            'drive-manager' ||
                            'files' ||
                            'filesdock' =>
                              _buildCloudBody(),
                            'meal' || 'eat' || 'eatdock' => _buildMealBody(),
                            'meal-call' ||
                            'mealcall' ||
                            'eat-call' ||
                            'eatcall' ||
                            'mealcalldock' =>
                              _buildMealCallBody(),
                            'class-msg' || 'msgdock' => _buildClassMsgBody(),
                            'assessment' || 'taskdock' =>
                              _buildAssessmentBody(),
                            'clock' => _buildClockBody(),
                            'random' || 'randomdock' => _buildRandomBody(),
                            'teacher' || 'teacherdock' || 'teacher-hub' =>
                              _buildTeacherHubBody(),
                            _ => _buildGenericIntegratedBody(displayName),
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _wrapModuleBody(Widget child) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1400),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: child,
        ),
      ),
    );
  }

  Widget _wrapMaterialHost(BuildContext context, Widget child) {
    final baseTheme = bodockThemeData();
    final darkTheme = baseTheme.copyWith(
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          backgroundColor: BodockSurfaceTokens.accent,
          foregroundColor: BodockSurfaceTokens.onAccent,
          textStyle: BodockTextStyles.label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 48),
          foregroundColor: BodockSurfaceTokens.accent,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BodockSurfaceTokens.surfaceAlt,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BodockSurfaceTokens.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BodockSurfaceTokens.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(
            color: BodockSurfaceTokens.accent,
            width: 1.5,
          ),
        ),
        labelStyle: BodockTextStyles.subtitle,
        hintStyle: BodockTextStyles.subtitle,
      ),
      textTheme: baseTheme.textTheme.copyWith(
        headlineMedium: BodockTextStyles.titleLarge,
        headlineSmall: BodockTextStyles.title,
        titleMedium: BodockTextStyles.sectionTitle,
        bodyLarge: BodockTextStyles.body,
        bodyMedium: BodockTextStyles.subtitle,
      ),
    );
    final themed = Theme(
      data: darkTheme,
      child: Material(
        color: BodockSurfaceTokens.surface,
        child: child,
      ),
    );
    if (Localizations.of<MaterialLocalizations>(
            context, MaterialLocalizations) !=
        null) {
      return themed;
    }
    return Localizations(
      locale: const Locale('en', 'US'),
      delegates: const <LocalizationsDelegate<dynamic>>[
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: themed,
    );
  }

  void _handleClose() {
    if (widget.onClose != null) {
      widget.onClose!();
      return;
    }
    Navigator.of(context, rootNavigator: true).maybePop();
  }

  Widget _buildHeader(String title) {
    final isTimetable = _canonicalKey == 'timetable' || _canonicalKey == 'timetabledock';
    const bg = BodockSurfaceTokens.surface;
    const border = BodockSurfaceTokens.outline;
    const primaryText = BodockSurfaceTokens.textPrimary;

    return LayoutBuilder(
      builder: (context, constraints) {
        return Container(
          width: constraints.maxWidth.isFinite ? constraints.maxWidth : null,
          height: 56,
          decoration: const BoxDecoration(
            color: bg,
            border: Border(bottom: BorderSide(color: border)),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 64),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 48,
                      height: 56,
                      child: IconButton(
                        key: const Key('bodock_integrated_back_button'),
                        tooltip: '뒤로',
                        iconSize: 18,
                        padding: EdgeInsets.zero,
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: primaryText,
                        ),
                        onPressed: _handleClose,
                      ),
                    ),
                    BodockPluginLogo(moduleId: widget.module.id, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        isTimetable ? '컴시간 시간표' : title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: primaryText,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                bottom: 0,
                right: 8,
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: IconButton(
                    key: const Key('bodock_integrated_close_button'),
                    tooltip: '닫기 (Esc)',
                    iconSize: 22,
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.close_rounded,
                      color: primaryText,
                    ),
                    onPressed: _handleClose,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTimetableBody() {
    final isDedicated = widget.manager.dedicatedRoom ||
        widget.initialParams['dedicatedRoom'] == true;
    final roomLabel = widget.manager.roomId.isNotEmpty
        ? widget.manager.roomId
        : (widget.initialParams['roomName']?.toString() ?? '특별교실');
    final tt = widget.manager.cachedTodayTimetable;
    final rawPeriods = (tt?['periods'] is List)
        ? (tt!['periods'] as List)
        : (tt?['items'] is List ? (tt!['items'] as List) : const []);

    // Calculate current period (1~7) from local time for incoming class indicator.
    final now = DateTime.now();
    final mins = now.hour * 60 + now.minute;
    final currentPeriod = mins < 9 * 60 + 45
        ? 1
        : mins < 10 * 60 + 40
            ? 2
            : mins < 11 * 60 + 35
                ? 3
                : mins < 12 * 60 + 30
                    ? 4
                    : mins < 14 * 60 + 15
                        ? 5
                        : mins < 15 * 60 + 10
                            ? 6
                            : 7;

    final ttErrorRaw = tt?['error']?.toString();
    final hasRawJsonPeriod = rawPeriods.any(
      (p) => p is String && bodockLooksLikeRawJson(p),
    );
    final showTtFallback =
        (ttErrorRaw != null && ttErrorRaw.trim().isNotEmpty) ||
        hasRawJsonPeriod;

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        if (showTtFallback) ...[
          _buildSanitizedInfoFallback(
            message: ttErrorRaw,
            onRetry: _refreshSchoolData,
          ),
          const SizedBox(height: 16),
        ],
        if (isDedicated) ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: BodockColors.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: BodockColors.cyan.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.meeting_room_rounded,
                      color: BodockColors.cyan,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '전용실 모드 · $roomLabel',
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: BodockColors.cyan.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: BodockColors.cyan.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        '현재 $currentPeriod교시 입실',
                        style: const TextStyle(
                          color: BodockColors.cyan,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  rawPeriods.length >= currentPeriod
                      ? '현재 입실 반: ${_formatPeriodRow(rawPeriods[currentPeriod - 1], currentPeriod)}'
                      : '현재 $currentPeriod교시 배정 학급 정보를 동기화하는 중입니다.',
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: BodockColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    isDedicated
                        ? '교시별 사용 학급 시간표 ($roomLabel)'
                        : '${widget.manager.grade}학년 ${widget.manager.classNo}반 '
                            '${_timetableWeeklyView ? "주간 시간표" : "오늘 시간표"}',
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ChoiceChip(
                        key: const Key('bodock_timetable_weekly_tab'),
                        label: const Text('주간'),
                        selected: _timetableWeeklyView,
                        onSelected: (_) =>
                            setState(() => _timetableWeeklyView = true),
                      ),
                      const SizedBox(width: 6),
                      ChoiceChip(
                        key: const Key('bodock_timetable_daily_tab'),
                        label: const Text('일간'),
                        selected: !_timetableWeeklyView,
                        onSelected: (_) =>
                            setState(() => _timetableWeeklyView = false),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        key: const Key('bodock_timetable_refresh_button'),
                        onPressed: _schoolDataLoading ? null : _refreshSchoolData,
                        style: TextButton.styleFrom(
                          foregroundColor: BodockColors.cyan,
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('새로고침'),
                      ),
                    ],
                  ),
                ],
              ),
              if (widget.manager.schoolName.isNotEmpty ||
                  (tt?['origin']?.toString().isNotEmpty ?? false)) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.manager.schoolName.isNotEmpty)
                      Text(
                        widget.manager.schoolName,
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (tt?['origin'] != null &&
                        tt!['origin'].toString().trim().isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: BodockColors.elevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: BodockColors.border),
                        ),
                        child: Text(
                          switch (tt['origin'].toString().toLowerCase()) {
                            'comcigan' => '컴시간 연동',
                            'neis' => 'NEIS 연동',
                            _ => '오프라인 캐시',
                          },
                          style: const TextStyle(
                            color: BodockColors.cyan,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              if (_timetableWeeklyView)
                _buildWeeklyTimetableGrid(
                  tt: tt,
                  todayPeriods: rawPeriods,
                  currentWeekday: now.weekday,
                  currentPeriod: currentPeriod,
                )
              else if (_schoolDataLoading && rawPeriods.isEmpty)
                _buildTimetableLoadingState()
              else if (rawPeriods.isEmpty)
                _buildTimetableEmptyState(isWeekly: false)
              else
                Column(
                  children: [
                    for (var i = 0; i < rawPeriods.length; i++)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: (i + 1) == currentPeriod
                              ? BodockColors.elevated
                              : BodockColors.card,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: (i + 1) == currentPeriod
                                ? BodockColors.cyan
                                : BodockColors.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: (i + 1) == currentPeriod
                                  ? BodockColors.cyan
                                  : BodockColors.border,
                              child: Text(
                                '${i + 1}',
                                style: TextStyle(
                                  color: (i + 1) == currentPeriod
                                      ? BodockColors.background
                                      : BodockColors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _formatPeriodRow(rawPeriods[i], i + 1),
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if ((i + 1) == currentPeriod)
                              const Text(
                                '진행 중',
                                style: TextStyle(
                                  color: BodockColors.cyan,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        if (isDedicated) ...[
          const SizedBox(height: 16),
          _buildLightCard(
            title: '전용실 공지 · 알림 수신',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _noticeController,
                        decoration: InputDecoration(
                          hintText: '전용실 공지 입력 (예: 3교시 음악실 악보 지참)',
                          filled: true,
                          fillColor: BodockSurfaceTokens.surfaceAlt,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide:
                                const BorderSide(color: BodockSurfaceTokens.outline),
                          ),
                          isDense: true,
                        ),
                        onSubmitted: _saveRoomNotice,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () => _saveRoomNotice(_noticeController.text),
                      style: FilledButton.styleFrom(
                        backgroundColor: BodockSurfaceTokens.accent,
                      ),
                      child: const Text('공지 등록'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_roomNotices.isEmpty)
                  const Text(
                    '수신된 전용실 공지·알림이 없습니다.',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 13,
                    ),
                  )
                else
                  for (final n in _roomNotices.take(10))
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.warning.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: BodockSurfaceTokens.warning.withValues(alpha: 0.4)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.campaign_rounded,
                            color: BodockSurfaceTokens.warning,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              bodockSanitizeDisplayText(
                                n['text'],
                                fallback: '',
                              ),
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            '${bodockSanitizeDisplayText(n['sender'], fallback: '관리자')} · ${bodockSanitizeDisplayText(n['time'], fallback: '')}',
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  String _formatPeriodRow(dynamic row, int period) {
    if (row is Map) {
      final subj = bodockSanitizeDisplayText(
        (row['subject'] ?? row['ITRT_CNTNT'] ?? '').toString(),
        fallback: '',
      );
      final teacher = bodockSanitizeDisplayText(
        (row['teacher'] ?? '').toString(),
        fallback: '',
      );
      final classLabel = bodockSanitizeDisplayText(
        (row['className'] ?? row['classLabel'] ?? '').toString(),
        fallback: '',
      );
      final parts = <String>[
        if (classLabel.isNotEmpty) classLabel,
        if (subj.isNotEmpty) subj,
        if (teacher.isNotEmpty) '($teacher)',
      ];
      return parts.isEmpty ? '$period교시 공강' : parts.join(' · ');
    }
    final s = bodockSanitizeDisplayText(row?.toString(), fallback: '');
    return s.isEmpty ? '$period교시 공강' : s;
  }

  Widget _buildCloudBody() {
    final email = widget.manager.teacherEmail.isNotEmpty
        ? widget.manager.teacherEmail
        : (widget.manager.cloudTeacherEmail ?? '');
    final isConnected =
        email.isNotEmpty && widget.manager.teacherDriveToken.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        _buildLightCard(
          title: 'Google Drive (appDataFolder) 연결 상태',
          trailing: FilledButton.icon(
            onPressed: _loading
                ? null
                : () async {
                    if (!isConnected) {
                      final res = await widget.manager.startTeacherGoogleLogin();
                      if (res.success) {
                        await _refreshDriveFiles();
                      } else if (mounted) {
                        setState(() {
                          _statusRequiresRetry = true;
                          _statusMessage = bodockSanitizeDisplayText(res.error);
                        });
                      }
                    } else {
                      await _refreshDriveFiles();
                    }
                  },
            style: FilledButton.styleFrom(
              backgroundColor: BodockSurfaceTokens.accent,
            ),
            icon: Icon(
              isConnected ? Icons.sync_rounded : Icons.login_rounded,
              size: 16,
            ),
            label: Text(isConnected ? '동기화' : 'Google 계정 로그인'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isConnected
                        ? Icons.cloud_done_rounded
                        : Icons.cloud_off_rounded,
                    color: isConnected
                        ? BodockSurfaceTokens.success
                        : BodockSurfaceTokens.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isConnected
                          ? '연결된 실제 계정: $email (appDataFolder 활성)'
                          : 'Google 계정으로 로그인하면 실제 Google Drive appDataFolder와 연동됩니다.',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 10),
                if (_statusRequiresRetry ||
                    bodockLooksLikeRawJson(_statusMessage))
                  _buildSanitizedInfoFallback(
                    message: _statusMessage,
                    onRetry: _refreshDriveFiles,
                  )
                else
                  Text(
                    bodockSanitizeDisplayText(_statusMessage),
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 12,
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildLightCard(
          title: '내 드라이브 · appDataFolder 파일',
          child: _loading
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(),
                  ),
                )
              : _driveFiles.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        '표시할 파일이 없습니다. Google 계정 로그인 후 동기화를 눌러 주세요.',
                        style: TextStyle(color: BodockSurfaceTokens.textSecondary),
                      ),
                    )
                  : Column(
                      children: [
                        for (final f in _driveFiles)
                          ListTile(
                            dense: true,
                            leading: const Icon(
                              Icons.insert_drive_file_outlined,
                              color: BodockSurfaceTokens.accent,
                            ),
                            title: Text(
                              bodockSanitizeDisplayText(
                                f['name']?.toString(),
                                fallback: '이름 없는 파일',
                              ),
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              bodockSanitizeDisplayText(
                                f['mimeType']?.toString(),
                                fallback: 'appDataFolder',
                              ),
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ),
                      ],
                    ),
        ),
      ],
    );
  }

  Widget _buildTimetableLoadingState() {
    return Padding(
      key: const Key('bodock_timetable_loading_state'),
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: BodockColors.cyan,
              ),
            ),
            SizedBox(height: 12),
            Text(
              '컴시간 · NEIS 시간표를 불러오는 중입니다…',
              style: TextStyle(
                color: BodockColors.textSecondary,
                fontSize: 13.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimetableEmptyState({required bool isWeekly}) {
    final unconfigured = !_hasSchoolConfig;
    return Padding(
      key: const Key('bodock_timetable_empty_state'),
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.calendar_today_outlined,
              size: 34,
              color: BodockColors.textSecondary,
            ),
            const SizedBox(height: 10),
            Text(
              unconfigured
                  ? '학교·학년·반이 설정되지 않았습니다'
                  : (isWeekly ? '표시할 주간 시간표가 없습니다' : '오늘 등록된 수업이 없습니다'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: BodockColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              unconfigured
                  ? '학교와 학년·반 정보를 먼저 설정한 뒤 새로고침을 눌러 시간표를 불러오세요.'
                  : '주말·공휴일이거나 아직 학교 시간표가 등록되지 않았습니다.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: BodockColors.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _schoolDataLoading ? null : _refreshSchoolData,
              style: OutlinedButton.styleFrom(
                foregroundColor: BodockColors.cyan,
                side: const BorderSide(color: BodockColors.border),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('다시 불러오기'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMealBody() {
    final meal = _mealDayOffset == 0
        ? widget.manager.cachedTodayMeal
        : widget.manager.cachedTomorrowMeal;
    final rawDishes = (meal?['dishes'] is List)
        ? (meal!['dishes'] as List)
        : const <dynamic>[];
    final mealErrorRaw = meal?['error']?.toString();
    final hasRawJsonDish = rawDishes.any(
      (d) => bodockLooksLikeRawJson(d?.toString()),
    );
    final parsedDishes = BodockMealDishParser.parseList(rawDishes)
        .where(
          (d) =>
              !bodockLooksLikeRawJson(d.raw) && !bodockLooksLikeRawJson(d.name),
        )
        .toList();
    final calories = bodockSanitizeDisplayText(
      (meal?['calories'] ?? '').toString(),
      fallback: '',
    );
    final dateLabel = bodockSanitizeDisplayText(
      (meal?['dateLabel'] ?? '').toString(),
      fallback: '',
    );
    final schoolName = bodockSanitizeDisplayText(
      (meal?['schoolName'] ?? widget.manager.schoolName).toString(),
      fallback: '',
    );
    final showMealFallback =
        (mealErrorRaw != null && mealErrorRaw.trim().isNotEmpty) ||
        hasRawJsonDish;

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        _buildLightCard(
          title: _mealDayOffset == 0 ? '오늘의 급식 (NEIS)' : '내일의 급식 (NEIS)',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChoiceChip(
                key: const Key('bodock_meal_today_tab'),
                label: const Text('오늘'),
                selected: _mealDayOffset == 0,
                onSelected: (_) => setState(() => _mealDayOffset = 0),
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                key: const Key('bodock_meal_tomorrow_tab'),
                label: const Text('내일'),
                selected: _mealDayOffset == 1,
                onSelected: (_) => setState(() => _mealDayOffset = 1),
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: 6),
              TextButton.icon(
                key: const Key('bodock_meal_refresh_button'),
                onPressed: _schoolDataLoading ? null : _refreshSchoolData,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('새로고침'),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showMealFallback) ...[
                _buildSanitizedInfoFallback(
                  message: mealErrorRaw,
                  onRetry: _refreshSchoolData,
                ),
                const SizedBox(height: 12),
              ],
              if (schoolName.isNotEmpty ||
                  dateLabel.isNotEmpty ||
                  calories.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (schoolName.isNotEmpty)
                      Text(
                        schoolName,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (dateLabel.isNotEmpty)
                      Text(
                        dateLabel,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    if (calories.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        child: Text(
                          calories,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (_schoolDataLoading && parsedDishes.isEmpty)
                const Padding(
                  key: Key('bodock_meal_loading_state'),
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                        SizedBox(height: 10),
                        Text(
                          'NEIS 급식 식단을 불러오는 중입니다…',
                          style: TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (parsedDishes.isEmpty)
                Padding(
                  key: const Key('bodock_meal_empty_state'),
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.restaurant_menu_rounded,
                        size: 32,
                        color: BodockSurfaceTokens.textSecondary,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        !_hasSchoolConfig
                            ? '학교 정보가 설정되지 않았습니다.'
                            : (_mealDayOffset == 0
                                ? '오늘 등록된 급식 식단이 없습니다.'
                                : '내일 등록된 급식 식단이 없습니다.'),
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '주말·공휴일이거나 NEIS 식단 정보가 아직 등록되지 않았습니다.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final dish in parsedDishes)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                dish.name.isNotEmpty ? dish.name : dish.raw,
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textPrimary,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (dish.hasAllergens) ...[
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  dish.allergyNames.take(4).join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: BodockSurfaceTokens.warning,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMealCallBody() {
    final meal = widget.manager.cachedTodayMeal;
    final rawDishes = (meal?['dishes'] is List)
        ? (meal!['dishes'] as List)
        : const <dynamic>[];
    final parsedDishes = BodockMealDishParser.parseList(rawDishes)
        .where(
          (d) =>
              !bodockLooksLikeRawJson(d.raw) && !bodockLooksLikeRawJson(d.name),
        )
        .toList();

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        _buildLightCard(
          title: '실시간 급식 호출 (MealCallDock)',
          trailing: TextButton.icon(
            onPressed: () {
              setState(() {
                _selectedCallClass =
                    _selectedCallClass < 15 ? _selectedCallClass + 1 : 1;
              });
            },
            icon: const Icon(Icons.skip_next_rounded, size: 18),
            label: const Text('다음 반'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      value: _selectedCallGrade,
                      decoration: const InputDecoration(
                        labelText: '학년',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [1, 2, 3, 4, 5, 6]
                          .map((g) => DropdownMenuItem(
                                value: g,
                                child: Text('$g학년'),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedCallGrade = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      value: _selectedCallClass,
                      decoration: const InputDecoration(
                        labelText: '반',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: List.generate(15, (i) => i + 1)
                          .map((c) => DropdownMenuItem(
                                value: c,
                                child: Text('$c반'),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedCallClass = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: SizedBox(
                    width: double.infinity,
                    height: 60,
                    child: FilledButton.icon(
                      key: const Key('bodock_mealcall_send_button'),
                      onPressed: _sendingMealCall ? null : _sendMealCall,
                      style: FilledButton.styleFrom(
                        backgroundColor: BodockSurfaceTokens.accent,
                        foregroundColor: BodockSurfaceTokens.onAccent,
                      ),
                      icon: const Icon(Icons.restaurant_rounded, size: 22),
                      label: Text(
                        '$_selectedCallGrade학년 $_selectedCallClass반 급식 호출 보내기',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 12),
                if (_statusRequiresRetry ||
                    bodockLooksLikeRawJson(_statusMessage))
                  _buildSanitizedInfoFallback(
                    message: _statusMessage,
                    onRetry: _sendMealCall,
                  )
                else
                  Text(
                    bodockSanitizeDisplayText(_statusMessage),
                    style: const TextStyle(
                      color: BodockSurfaceTokens.success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ],
          ),
        ),
        if (parsedDishes.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildLightCard(
            title: '오늘의 급식 식단 미리보기',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final dish in parsedDishes)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BodockSurfaceTokens.outline),
                    ),
                    child: Text(
                      dish.name.isNotEmpty ? dish.name : dish.raw,
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        _buildLightCard(
          title: '최근 급식 호출 내역',
          child: _mealCallHistory.isEmpty
              ? const Text(
                  '아직 전송한 급식 호출 내역이 없습니다.',
                  style: TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 13,
                  ),
                )
              : Column(
                  children: [
                    for (final item in _mealCallHistory.take(8))
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.campaign_rounded,
                              size: 18,
                              color: BodockSurfaceTokens.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${item['grade']}학년 ${item['classNo']}반 급식 호출',
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              (item['time'] ?? '').toString(),
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildClassMsgBody() {
    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        _buildLightCard(
          title: '학급 · 전용실 쪽지 (Class-Msg)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _msgController,
                      decoration: InputDecoration(
                        hintText: '학급 또는 전용실에 보낼 쪽지를 입력하세요',
                        filled: true,
                        fillColor: BodockSurfaceTokens.surfaceAlt,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final text = _msgController.text.trim();
                      if (text.isEmpty) return;
                      final now = DateTime.now();
                      setState(() {
                        _localMessages.insert(0, {
                          'text': text,
                          'time':
                              '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                        });
                        _msgController.clear();
                      });
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockSurfaceTokens.accent,
                    ),
                    child: const Text('전송'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_localMessages.isEmpty)
                const Text(
                  '최근 전송한 쪽지가 없습니다.',
                  style: TextStyle(color: BodockSurfaceTokens.textSecondary),
                )
              else
                for (final m in _localMessages)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            m['text'] ?? '',
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          m['time'] ?? '',
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAssessmentBody() {
    final total = _assessments.length;
    final doneCount = _assessments.where((e) => e['done'] == true).length;
    final activeCount = total - doneCount;

    final subjects = <String>{};
    for (final item in _assessments) {
      final s = bodockSanitizeDisplayText(
        (item['subject'] ?? '').toString(),
        fallback: '',
      );
      if (s.isNotEmpty) subjects.add(s);
    }
    final filterOptions = <String>['전체', '진행 중', '완료', ...subjects];
    final effectiveFilter =
        filterOptions.contains(_assessmentFilter) ? _assessmentFilter : '전체';

    final filtered = _assessments.where((item) {
      final isDone = item['done'] == true;
      if (effectiveFilter == '전체') return true;
      if (effectiveFilter == '진행 중') return !isDone;
      if (effectiveFilter == '완료') return isDone;
      return (item['subject'] ?? '').toString().trim() == effectiveFilter;
    }).toList();

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            _buildAssessmentStatPill(
              label: '전체 일정',
              value: '$total건',
              color: BodockSurfaceTokens.accent,
              bgColor: BodockSurfaceTokens.accentSoft,
            ),
            _buildAssessmentStatPill(
              label: '진행 중',
              value: '$activeCount건',
              color: BodockSurfaceTokens.warning,
              bgColor: BodockSurfaceTokens.warning.withValues(alpha: 0.14),
            ),
            _buildAssessmentStatPill(
              label: '완료됨',
              value: '$doneCount건',
              color: BodockSurfaceTokens.success,
              bgColor: BodockSurfaceTokens.surfaceAlt,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _buildLightCard(
          title: '새 수행평가 · 과제 추가',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 520;
                  final subjectField = TextField(
                    controller: _taskSubjectController,
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: '과목',
                      hintText: '예: 수학',
                      filled: true,
                      fillColor: BodockSurfaceTokens.surfaceAlt,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: BodockSurfaceTokens.outline),
                      ),
                    ),
                  );
                  final titleField = TextField(
                    key: const Key('bodock_assessment_title_input'),
                    controller: _taskTitleController,
                    focusNode: _taskTitleFocusNode,
                    onSubmitted: (_) => _addAssessment(),
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: '수행평가 · 과제 내용',
                      hintText: '예: 함수 단원 수행평가 제출',
                      filled: true,
                      fillColor: BodockSurfaceTokens.surfaceAlt,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: BodockSurfaceTokens.outline),
                      ),
                    ),
                  );
                  final ddayField = TextField(
                    controller: _taskDdayController,
                    onSubmitted: (_) => _addAssessment(),
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 13.5,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'D-Day / 기한',
                      hintText: 'D-3',
                      filled: true,
                      fillColor: BodockSurfaceTokens.surfaceAlt,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            const BorderSide(color: BodockSurfaceTokens.outline),
                      ),
                    ),
                  );
                  final addBtn = FilledButton.icon(
                    onPressed: _addAssessment,
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockSurfaceTokens.accent,
                      foregroundColor: BodockSurfaceTokens.onAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                    ),
                    icon: const Icon(Icons.add_task_rounded, size: 18),
                    label: const Text(
                      '추가',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  );

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(child: subjectField),
                            const SizedBox(width: 8),
                            Expanded(child: ddayField),
                          ],
                        ),
                        const SizedBox(height: 8),
                        titleField,
                        const SizedBox(height: 10),
                        addBtn,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      SizedBox(width: 110, child: subjectField),
                      const SizedBox(width: 8),
                      Expanded(child: titleField),
                      const SizedBox(width: 8),
                      SizedBox(width: 104, child: ddayField),
                      const SizedBox(width: 8),
                      addBtn,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final option in filterOptions)
              ChoiceChip(
                label: Text(
                  option,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: effectiveFilter == option
                        ? BodockSurfaceTokens.accent
                        : BodockSurfaceTokens.textPrimary,
                  ),
                ),
                selected: effectiveFilter == option,
                selectedColor: BodockSurfaceTokens.accentSoft,
                backgroundColor: BodockSurfaceTokens.surface,
                side: BorderSide(
                  color: effectiveFilter == option
                      ? BodockSurfaceTokens.accent
                      : BodockSurfaceTokens.outline,
                ),
                onSelected: (_) => setState(() => _assessmentFilter = option),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        const SizedBox(height: 14),
        _buildLightCard(
          title: '수행평가 · 과제 목록 (${filtered.length})',
          child: filtered.isEmpty
              ? Padding(
                  key: const Key('bodock_assessment_empty_state'),
                  padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.assignment_outlined,
                          size: 36,
                          color: BodockSurfaceTokens.textSecondary,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          '수행평가 없음',
                          style: TextStyle(
                            color: BodockSurfaceTokens.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          '등록된 수행평가 · 과제가 없습니다. 새 일정을 추가해 보세요.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          key: const Key('bodock_assessment_empty_add_button'),
                          onPressed: () {
                            if (_taskTitleController.text.trim().isNotEmpty) {
                              _addAssessment();
                            } else {
                              _taskTitleFocusNode.requestFocus();
                            }
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: BodockSurfaceTokens.accent,
                            foregroundColor: BodockSurfaceTokens.onAccent,
                          ),
                          icon: const Icon(Icons.add_task_rounded, size: 18),
                          label: const Text('수행평가 추가'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (final item in filtered)
                      _buildAssessmentRow(item),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildAssessmentStatPill({
    required String label,
    required String value,
    required Color color,
    required Color bgColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: BodockSurfaceTokens.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssessmentRow(Map<String, dynamic> item) {
    final isDone = item['done'] == true;
    final subject = bodockSanitizeDisplayText(
      item['subject']?.toString(),
      fallback: '공통',
    );
    final title = bodockSanitizeDisplayText(
      (item['title'] ?? item['name'])?.toString(),
      fallback: '수행평가',
    );
    final dday = bodockSanitizeDisplayText(
      item['dday']?.toString(),
      fallback: '일정',
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDone ? BodockSurfaceTokens.surfaceAlt : BodockSurfaceTokens.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDone ? BodockSurfaceTokens.outline : const Color(0xFFCBD5E1),
        ),
      ),
      child: Row(
        children: [
          Checkbox(
            value: isDone,
            activeColor: BodockSurfaceTokens.success,
            onChanged: (_) => _toggleAssessmentDone(item),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isDone
                  ? BodockSurfaceTokens.surfaceAlt
                  : BodockSurfaceTokens.accentSoft,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isDone
                    ? BodockSurfaceTokens.outline
                    : BodockSurfaceTokens.outline,
              ),
            ),
            child: Text(
              subject,
              style: TextStyle(
                color: isDone
                    ? BodockSurfaceTokens.textSecondary
                    : BodockSurfaceTokens.accent,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: isDone
                    ? BodockSurfaceTokens.textSecondary
                    : BodockSurfaceTokens.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                decoration: isDone ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isDone
                  ? BodockSurfaceTokens.surfaceAlt
                  : BodockSurfaceTokens.warning.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isDone
                    ? const Color(0xFF99F6E4)
                    : BodockSurfaceTokens.warning.withValues(alpha: 0.4),
              ),
            ),
            child: Text(
              isDone ? '완료' : dday,
              style: TextStyle(
                color: isDone ? BodockSurfaceTokens.success : BodockSurfaceTokens.warning,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: '삭제',
            visualDensity: VisualDensity.compact,
            onPressed: () => _deleteAssessment(item),
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: BodockSurfaceTokens.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClockBody() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$hh:$mm',
            style: const TextStyle(
              color: BodockSurfaceTokens.textPrimary,
              fontSize: 72,
              fontWeight: FontWeight.w800,
              letterSpacing: -2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${now.year}년 ${now.month}월 ${now.day}일',
            style: const TextStyle(
              color: BodockSurfaceTokens.textSecondary,
              fontSize: 18,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRandomBody() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: _buildLightCard(
          title: '랜덤 번호 추첨 (RandomDock)',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _pickedNumber == null ? '—' : '$_pickedNumber번',
                style: const TextStyle(
                  color: BodockSurfaceTokens.accent,
                  fontSize: 56,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    '최대 번호: ',
                    style: TextStyle(color: BodockSurfaceTokens.textSecondary),
                  ),
                  DropdownButton<int>(
                    value: _randomMax,
                    items: [20, 25, 30, 35, 40]
                        .map((n) => DropdownMenuItem(value: n, child: Text('$n번')))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _randomMax = v);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  setState(() {
                    _pickedNumber = Random().nextInt(_randomMax) + 1;
                  });
                },
                style: FilledButton.styleFrom(
                  backgroundColor: BodockSurfaceTokens.accent,
                ),
                icon: const Icon(Icons.casino_rounded),
                label: const Text('추첨하기'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWeeklyTimetableGrid({
    required Map<String, dynamic>? tt,
    required List<dynamic> todayPeriods,
    required int currentWeekday,
    required int currentPeriod,
  }) {
    const dayLabels = ['월', '화', '수', '목', '금'];
    final Map<int, List<dynamic>> columns = {
      for (var d = 0; d < 5; d++) d: <dynamic>[],
    };

    final rawDays = tt?['days'];
    if (rawDays is List) {
      for (var d = 0; d < rawDays.length && d < 5; d++) {
        final item = rawDays[d];
        if (item is List) {
          columns[d] = item;
        } else if (item is Map && item['periods'] is List) {
          columns[d] = item['periods'] as List;
        }
      }
    } else if (rawDays is Map) {
      for (var d = 0; d < 5; d++) {
        final v = rawDays[dayLabels[d]] ??
            rawDays['$d'] ??
            rawDays['${d + 1}'] ??
            rawDays[d] ??
            rawDays[d + 1];
        if (v is List) {
          columns[d] = v;
        } else if (v is Map && v['periods'] is List) {
          columns[d] = v['periods'] as List;
        }
      }
    }

    final hasAnyWeekly = columns.values.any((l) => l.isNotEmpty);
    if (!hasAnyWeekly && todayPeriods.isNotEmpty) {
      final todayIdx = (currentWeekday - 1).clamp(0, 4);
      columns[todayIdx] = todayPeriods;
    }

    if (!columns.values.any((l) => l.isNotEmpty)) {
      if (_schoolDataLoading) {
        return _buildTimetableLoadingState();
      }
      return _buildTimetableEmptyState(isWeekly: true);
    }

    var maxPeriods = 6;
    for (final list in columns.values) {
      if (list.length > maxPeriods) maxPeriods = list.length;
    }
    if (maxPeriods > 8) maxPeriods = 8;

    String cellText(dynamic raw) {
      if (raw == null) return '-';
      if (raw is Map) {
        final subj = bodockSanitizeDisplayText(
          (raw['subject'] ??
                  raw['ITRT_CNTNT'] ??
                  raw['name'] ??
                  raw['title'] ??
                  '')
              .toString(),
          fallback: '',
        );
        final teacher = bodockSanitizeDisplayText(
          (raw['teacher'] ?? '').toString(),
          fallback: '',
        );
        if (subj.isEmpty) return '-';
        return teacher.isNotEmpty ? '$subj\n$teacher' : subj;
      }
      final s = bodockSanitizeDisplayText(raw.toString(), fallback: '');
      return s.isEmpty ? '-' : s;
    }

    final todayCol = currentWeekday >= 1 && currentWeekday <= 5
        ? currentWeekday - 1
        : -1;

    return Table(
      key: const Key('bodock_timetable_weekly_grid'),
      border: TableBorder.all(
        color: BodockColors.border,
        borderRadius: BorderRadius.circular(10),
      ),
      columnWidths: const {0: FixedColumnWidth(52)},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: const BoxDecoration(color: BodockColors.elevated),
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text(
                '교시',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (var d = 0; d < 5; d++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  dayLabels[d],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: d == todayCol
                        ? BodockColors.cyan
                        : BodockColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
          ],
        ),
        for (var p = 0; p < maxPeriods; p++)
          TableRow(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '${p + 1}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: (p + 1) == currentPeriod
                        ? BodockColors.cyan
                        : BodockColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (var d = 0; d < 5; d++)
                Container(
                  color: (d == todayCol && (p + 1) == currentPeriod)
                      ? BodockColors.cyan.withValues(alpha: 0.14)
                      : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 10,
                  ),
                  child: Text(
                    p < columns[d]!.length ? cellText(columns[d]![p]) : '-',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: (d == todayCol && (p + 1) == currentPeriod)
                          ? BodockColors.cyan
                          : BodockColors.textPrimary,
                      fontSize: 12,
                      fontWeight: (d == todayCol && (p + 1) == currentPeriod)
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildTeacherHubBody() {
    final schoolName = bodockSanitizeDisplayText(
      widget.manager.schoolName,
      fallback: '미연결 학교',
    );
    final teacherLabel = bodockSanitizeDisplayText(
      widget.manager.teacherName.isNotEmpty
          ? widget.manager.teacherName
          : widget.manager.teacherEmail,
      fallback: '교사 모드',
    );
    final tt = widget.manager.cachedTodayTimetable;
    final rawPeriods = (tt?['periods'] is List)
        ? (tt!['periods'] as List)
        : const <dynamic>[];
    final meal = widget.manager.cachedTodayMeal;
    final mealDishes = (meal?['dishes'] is List)
        ? BodockMealDishParser.parseList(meal!['dishes'] as List)
            .where(
              (d) =>
                  !bodockLooksLikeRawJson(d.raw) &&
                  !bodockLooksLikeRawJson(d.name),
            )
            .toList()
        : const <BodockParsedDish>[];
    final hubErrorRaw = (tt?['error'] ?? meal?['error'])?.toString();
    final showHubFallback =
        hubErrorRaw != null && hubErrorRaw.trim().isNotEmpty;

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        if (showHubFallback) ...[
          _buildSanitizedInfoFallback(
            message: hubErrorRaw,
            onRetry: _refreshSchoolData,
          ),
          const SizedBox(height: 16),
        ],
        _buildLightCard(
          title: '교사 허브 · 학급 현황',
          trailing: TextButton.icon(
            onPressed: _schoolDataLoading ? null : _refreshSchoolData,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('동기화'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$schoolName · ${widget.manager.grade}학년 ${widget.manager.classNo}반 · $teacherLabel',
                style: BodockTextStyles.subtitle,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildAssessmentStatPill(
                    label: '오늘 수업',
                    value: rawPeriods.isNotEmpty ? '${rawPeriods.length}교시' : '미등록',
                    color: BodockSurfaceTokens.accent,
                    bgColor: BodockSurfaceTokens.accentSoft,
                  ),
                  _buildAssessmentStatPill(
                    label: '오늘 급식',
                    value: mealDishes.isNotEmpty
                        ? '${mealDishes.length}가지 메뉴'
                        : '미등록',
                    color: BodockSurfaceTokens.success,
                    bgColor: BodockSurfaceTokens.surfaceAlt,
                  ),
                  _buildAssessmentStatPill(
                    label: '학급 공지',
                    value: '${_roomNotices.length}건',
                    color: BodockSurfaceTokens.warning,
                    bgColor: BodockSurfaceTokens.warning.withValues(alpha: 0.14),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '연결된 교실의 시간표·급식·수행평가·학급 공지를 한 곳에서 확인하고 제어할 수 있습니다.',
                style: BodockTextStyles.bodyMuted,
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.calendar_view_week_rounded, size: 18),
                    label: const Text('시간표 열기'),
                    onPressed: () => widget.manager.syscalls.openModule('timetable'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.restaurant_rounded, size: 18),
                    label: const Text('오늘 급식'),
                    onPressed: () => widget.manager.syscalls.openModule('meal'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.notifications_active_rounded, size: 18),
                    label: const Text('급식 호출'),
                    onPressed: () => widget.manager.syscalls.openModule('meal-call'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.assignment_turned_in_rounded, size: 18),
                    label: const Text('수행평가 확인'),
                    onPressed: () => widget.manager.syscalls.openModule('assessment'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.campaign_rounded, size: 18),
                    label: const Text('학급 알림 전송'),
                    onPressed: () => widget.manager.syscalls.openModule('class-msg'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.draw_rounded, size: 18),
                    label: const Text('판서 캔버스'),
                    onPressed: () => widget.manager.syscalls.openModule('pendock'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildLightCard(
          title: '교사 · 학급 공지 등록',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('bodock_teacher_notice_input'),
                      controller: _noticeController,
                      decoration: InputDecoration(
                        hintText: '학급 공지를 입력하세요 (예: 5교시 강당 이동)',
                        filled: true,
                        fillColor: BodockSurfaceTokens.surfaceAlt,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        isDense: true,
                      ),
                      onSubmitted: _saveRoomNotice,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('bodock_teacher_notice_submit'),
                    onPressed: () => _saveRoomNotice(_noticeController.text),
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockSurfaceTokens.accent,
                    ),
                    child: const Text('공지 등록'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_roomNotices.isEmpty)
                const Text(
                  '등록된 학급 공지가 없습니다.',
                  style: TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 13,
                  ),
                )
              else
                for (final n in _roomNotices.take(8))
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BodockSurfaceTokens.outline),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.campaign_rounded,
                          color: BodockSurfaceTokens.accent,
                          size: 18,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            bodockSanitizeDisplayText(
                              n['text'],
                              fallback: '',
                            ),
                            style: const TextStyle(
                              color: BodockSurfaceTokens.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${bodockSanitizeDisplayText(n['sender'], fallback: '관리자')} · ${bodockSanitizeDisplayText(n['time'], fallback: '')}',
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGenericIntegratedBody(String title) {
    final brand = BodockPluginBrand.of(
      widget.module.id,
      fallbackName: title,
    );
    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        _buildLightCard(
          title: title,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [brand.gradientStart, brand.gradientEnd],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  brand.icon,
                  color: Colors.white,
                  size: 34,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                '$title 모듈이 설치되지 않았습니다',
                textAlign: TextAlign.center,
                style: BodockTextStyles.title,
              ),
              const SizedBox(height: 10),
              Text(
                bodockSanitizeDisplayText(
                  widget.module.description,
                  fallback: '보독 스토어에서 해당 모듈(.BDM)을 설치한 뒤 실행해 주세요.',
                ),
                textAlign: TextAlign.center,
                style: BodockTextStyles.bodyMuted,
              ),
              const SizedBox(height: 24),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.of(context).maybePop();
                    },
                    icon: const Icon(Icons.storefront_rounded, size: 20),
                    label: const Text('스토어에서 확인'),
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockSurfaceTokens.accent,
                      foregroundColor: BodockSurfaceTokens.onAccent,
                      textStyle: BodockTextStyles.label.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSanitizedInfoFallback({
    String? message,
    required VoidCallback onRetry,
    Key? key,
  }) {
    final safeMessage = bodockSanitizeDisplayText(message);
    return Container(
      key: key ?? const Key('bodock_sanitized_info_fallback'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BodockSurfaceTokens.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: BodockSurfaceTokens.outline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 20,
            color: BodockSurfaceTokens.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              safeMessage,
              style: const TextStyle(
                color: BodockSurfaceTokens.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            key: const Key('bodock_sanitized_retry_button'),
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(
              foregroundColor: BodockSurfaceTokens.accent,
              side: const BorderSide(color: BodockSurfaceTokens.outline),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('다시 시도'),
          ),
        ],
      ),
    );
  }

  Widget _buildLightCard({
    required String title,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockSurfaceTokens.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BodockSurfaceTokens.outline),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: BodockSurfaceTokens.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}
