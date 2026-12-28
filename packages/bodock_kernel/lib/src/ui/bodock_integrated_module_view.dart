import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/bodock_module.dart';
import '../models/bodock_message_ack.dart';
import '../models/bodock_room_notice.dart';
import '../runtime/bodock_module_manager.dart';
import '../syscalls/bodock_syscalls.dart';
import '../services/bodock_tbp_link_service.dart';
import '../services/bodock_tbp_storage_service.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import '../services/bell_schedule_calculator.dart';
import '../services/bodock_connectivity_service.dart';
import '../services/bodock_error_sanitizer.dart';
import '../services/meal_dish_parser.dart';
import '../services/task_quick_parser.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_clock_timer_panel.dart';
import 'bodock_custom_title_bar.dart';
import 'bodock_monthly_meal_calendar_dialog.dart';
import 'bodock_pen_dock_view.dart';
import 'bodock_academic_calendar_panel.dart';
import 'bodock_memo_panel.dart';
import 'bodock_noise_meter_panel.dart';
import 'bodock_random_dice_panel.dart';
import 'bodock_search_panel.dart';
import 'bodock_video_player_panel.dart';
import 'bodock_store_view.dart';
import 'bodock_tbp_creator_dialog.dart';
import 'bodock_modal_overlay_registry.dart';
import 'bodock_tbp_viewer_dialog.dart';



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
    } on FormatException {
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
  /// Test-only hook to simulate Web platform restrictions for CloudDock
  /// non-TBP Drive file operations (download/upload).
  @visibleForTesting
  static bool? debugForceWebCloudFileOps;

  const BodockIntegratedModuleView({
    super.key,
    required this.manager,
    required this.module,
    this.initialParams = const {},
    this.hideHeader = false,
    this.onClose,
    this.onPickLocalFile,
  });

  final BodockModuleManager manager;
  final BodockModuleManifest module;
  final Map<String, dynamic> initialParams;
  final bool hideHeader;
  final VoidCallback? onClose;
  final Future<BodockPickedFile?> Function()? onPickLocalFile;

  @override
  State<BodockIntegratedModuleView> createState() =>
      _BodockIntegratedModuleViewState();
}

class _BodockIntegratedModuleViewState
    extends State<BodockIntegratedModuleView> {
  final GlobalKey<ScaffoldMessengerState> _localScaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  bool _loading = false;
  String? _statusMessage;
  bool _statusRequiresRetry = false;
  List<Map<String, dynamic>> _driveFiles = const [];
  bool _lastTrackedDriveConnected = false;

  bool get _isDriveConnected {
    final email = widget.manager.teacherEmail.isNotEmpty
        ? widget.manager.teacherEmail
        : (widget.manager.cloudTeacherEmail ?? '');
    return (email.isNotEmpty && widget.manager.teacherDriveToken.isNotEmpty) ||
        widget.manager.cloudConnected ||
        (widget.manager.cloudDriveToken?.isNotEmpty ?? false);
  }

  static bool _isLocalSavedTbpEntry(Map<String, dynamic> entry) =>
      (entry['tbpUrl']?.toString().trim().isNotEmpty ?? false) ||
      entry['isSavedTbpLink'] == true ||
      entry['origin']?.toString() == 'local-cache';
  final TextEditingController _msgController = TextEditingController();
  final TextEditingController _noticeController = TextEditingController();
  final TextEditingController _taskSubjectController = TextEditingController();
  final TextEditingController _taskTitleController = TextEditingController();
  final FocusNode _taskTitleFocusNode = FocusNode();
  final TextEditingController _taskDdayController = TextEditingController();
  final TextEditingController _cloudSearchController = TextEditingController();
  final TextEditingController _cloudOtpController = TextEditingController();
  final TextEditingController _roomNoticeTitleController =
      TextEditingController();
  final TextEditingController _roomNoticeContentController =
      TextEditingController();
  final TextEditingController _roomNoticeTargetController =
      TextEditingController();
  final TextEditingController _roomNoticePeriodController =
      TextEditingController();
  StreamSubscription<BodockKvChange>? _kvChangesSub;
  bool _teacherHubStatsRefreshing = false;
  bool _teacherHubStatsRefreshPending = false;
  bool _lastTrackedTeacherSignedIn = false;
  final List<Map<String, dynamic>> _localMessages = [];
  final List<BodockRoomNotice> _roomNotices = [];
  final List<Map<String, dynamic>> _assessments = [];
  String _assessmentFilter = '전체';
  int _lastClassTasksVersion = -1;
  bool _ownsClassTasksSync = false;
  String _taskPriority = '보통';
  String _msgPriority = '일반';
  String _msgFilter = '전체';
  bool _msgTargetAll = false;
  bool _msgPinned = false;
  bool _sendingClassMessage = false;
  String? _msgStatusMessage;
  bool _msgStatusIsError = false;
  final Map<String, List<BodockMessageAck>> _messageAcksById = {};
  bool _pollingMessageAcks = false;
  Timer? _messageAckPollTimer;
  String _cloudSearchQuery = '';
  String _cloudCategory = 'all';
  bool _cloudSortByType = false;
  bool _driveIsFallback = false;
  String? _driveErrorMessage;
  bool _driveAuthExpired = false;
  bool _submittingCloudOtp = false;
  String? _cloudOtpStatusMessage;
  bool _cloudOtpStatusIsError = false;
  int _selectedCallGrade = 1;
  int _selectedCallClass = 1;
  static const int _defaultMealCallMinGrade = 1;
  static const int _defaultMealCallMaxGrade = 6;
  static const int _defaultMealCallMaxClass = 15;
  int _mealCallMinGrade = _defaultMealCallMinGrade;
  int _mealCallMaxGrade = _defaultMealCallMaxGrade;
  int _mealCallMaxClass = _defaultMealCallMaxClass;
  bool _timetableWeeklyView = true;
  int _timetableWeekOffset = 0;
  int _timetableFetchSeq = 0;
  int _mealCallLoadGen = 0;
  int _assessmentsLoadGen = 0;
  int _roomNoticesLoadGen = 0;
  int _localMessagesLoadGen = 0;
  final Map<int, Map<String, dynamic>> _extraTimetablesByWeekOffset = {};
  final Map<int, String> _offsetTimetableErrors = {};
  bool _loadingOffsetTimetable = false;
  bool _schoolDataLoading = false;
  static const int _minMealDayOffset = -7;
  static const int _maxMealDayOffset = 7;

  int _mealDayOffset = 0;
  int _mealFetchSeq = 0;
  final Map<int, Map<String, dynamic>> _extraMealsByOffset = {};
  final Map<int, String> _offsetMealErrors = {};
  bool _loadingOffsetMeal = false;
  bool _mealDinnerTab = false;
  bool _showMealAllergens = true;
  bool _showMealNutrition = false;
  int? _highlightedAllergyCode;
  static const String _defaultMealCallMessage = '급식실로 이동해 주세요!';

  int _teacherHubTab = 0;
  bool _sendingMealCall = false;
  bool _cancellingMealCall = false;
  final TextEditingController _mealCallMessageController =
      TextEditingController(text: _defaultMealCallMessage);
  final List<Map<String, dynamic>> _mealCallHistory = [];

  BodockTimeSettings get _effectiveTimeSettings =>
      BodockTimeSettings.fromJson(widget.manager.timeSettings);

  DateTime _effectiveNow() {
    return DateTime.tryParse(
          widget.initialParams['nowIso']?.toString() ?? '',
        ) ??
        DateTime.now();
  }

  DateTime _nextSchoolDay(DateTime date) {
    if (date.weekday == DateTime.saturday) {
      return date.add(const Duration(days: 2));
    }
    if (date.weekday == DateTime.sunday) {
      return date.add(const Duration(days: 1));
    }
    return date;
  }

  int _stepSchoolDayOffset(DateTime baseNow, int currentOffset, int direction) {
    var next = currentOffset + direction;
    for (var i = 0; i < 4; i++) {
      final candidate = baseNow.add(Duration(days: next));
      if (candidate.weekday != DateTime.saturday &&
          candidate.weekday != DateTime.sunday) {
        return next;
      }
      next += direction;
    }
    return next;
  }

  DateTime? _parseMealYmd(String ymd) {
    if (ymd.length != 8) return null;
    final y = int.tryParse(ymd.substring(0, 4));
    final m = int.tryParse(ymd.substring(4, 6));
    final d = int.tryParse(ymd.substring(6, 8));
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  Future<void> _showMonthlyMealCalendar() async {
    final today = _effectiveNow();
    await BodockMonthlyMealCalendarDialog.show(
      context,
      schoolName: widget.manager.schoolName,
      initialDate: today,
      today: today,
      onFetchMonth: (year, month) =>
          widget.manager.fetchMonthMeals(year: year, month: month),
    );
  }

  Future<void> _selectMealDayOffset(int nextOffset, {bool forceRefresh = false}) async {
    if (nextOffset < _minMealDayOffset || nextOffset > _maxMealDayOffset) {
      return;
    }
    final fetchSeq = ++_mealFetchSeq;
    setState(() {
      _mealDayOffset = nextOffset;
      _highlightedAllergyCode = null;
      _offsetMealErrors.remove(nextOffset);
      if (forceRefresh) {
        _extraMealsByOffset.remove(nextOffset);
      }
    });
    if (!forceRefresh) {
      if (nextOffset == 0 && widget.manager.cachedTodayMeal != null) return;
      if (nextOffset == 1 && widget.manager.cachedTomorrowMeal != null) return;
      if (_extraMealsByOffset.containsKey(nextOffset)) return;
    }
    setState(() => _loadingOffsetMeal = true);
    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-neis',
        'getMeal',
        <String, dynamic>{
          'offsetDays': nextOffset,
          if (forceRefresh) 'forceRefresh': true,
        },
      );
      if (mounted && fetchSeq == _mealFetchSeq && res is Map) {
        final map = Map<String, dynamic>.from(res);
        final err = map['error']?.toString().trim() ?? '';
        setState(() {
          if (map['ok'] == false || err.isNotEmpty) {
            _offsetMealErrors[nextOffset] =
                err.isNotEmpty ? err : '급식 정보를 불러오지 못했습니다.';
          } else {
            _offsetMealErrors.remove(nextOffset);
            _extraMealsByOffset[nextOffset] = map;
          }
        });
      }
    } catch (e) {
      debugPrint(
        '[BodockIntegratedModuleView] offset meal load failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted && fetchSeq == _mealFetchSeq) {
        setState(() {
          _offsetMealErrors[nextOffset] = '급식 정보를 불러오지 못했습니다.';
        });
      }
    } finally {
      if (mounted && fetchSeq == _mealFetchSeq) {
        setState(() => _loadingOffsetMeal = false);
      }
    }
  }

  List<Map<String, String>> _extractNutritionItems(
    Map<String, dynamic>? meal,
    String calories,
  ) {
    final items = <Map<String, String>>[];
    if (calories.isNotEmpty) {
      items.add({'label': '열량', 'value': calories});
    }
    final rawList = meal?['nutritionItems'];
    if (rawList is List) {
      for (final entry in rawList) {
        if (entry is Map) {
          final label = (entry['label'] ?? '').toString().trim();
          final value = (entry['value'] ?? '').toString().trim();
          if (label.isNotEmpty) {
            items.add({'label': label, 'value': value});
          }
        }
      }
      if (items.length > (calories.isNotEmpty ? 1 : 0)) {
        return items;
      }
    }
    final rawStr = (meal?['ntrInfo'] ?? meal?['nutrition'] ?? '').toString().trim();
    if (rawStr.isNotEmpty) {
      final normalized = rawStr
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll('·', '\n');
      for (final line in normalized.split('\n')) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        final idx = trimmed.indexOf(':');
        if (idx > 0) {
          final label = trimmed.substring(0, idx).trim();
          final value = trimmed.substring(idx + 1).trim();
          if (label.isNotEmpty) {
            items.add({'label': label, 'value': value});
          }
        } else {
          items.add({'label': trimmed, 'value': ''});
        }
      }
    }
    return items;
  }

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

  bool get _isTeacherHubModule {
    final key = _canonicalKey;
    return key == 'teacher' || key == 'teacherdock' || key == 'teacher-hub';
  }

  bool get _isDedicatedRoomContext =>
      widget.manager.dedicatedRoom ||
      widget.initialParams['dedicatedRoom'] == true;

  @override
  void initState() {
    super.initState();
    _lastTrackedTeacherSignedIn = widget.manager.isTeacherSignedIn;
    widget.manager.addListener(_onManagerUpdated);
    _kvChangesSub = widget.manager.syscalls.kvChanges.listen(_onKvChanged);
    _bootstrapModuleData();
  }

  @override
  void didUpdateWidget(covariant BodockIntegratedModuleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager.removeListener(_onManagerUpdated);
      _kvChangesSub?.cancel();
      _lastTrackedTeacherSignedIn = widget.manager.isTeacherSignedIn;
      widget.manager.addListener(_onManagerUpdated);
      _kvChangesSub = widget.manager.syscalls.kvChanges.listen(_onKvChanged);
    }
    if (oldWidget.module.id != widget.module.id) {
      _messageAckPollTimer?.cancel();
      _messageAckPollTimer = null;
      unawaited(_bootstrapModuleData());
    }
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerUpdated);
    _kvChangesSub?.cancel();
    _kvChangesSub = null;
    _messageAckPollTimer?.cancel();
    _messageAckPollTimer = null;
    if (_ownsClassTasksSync) {
      _ownsClassTasksSync = false;
      widget.manager.stopClassTasksSync();
    }
    _moduleFocusNode.dispose();
    _msgController.dispose();
    _noticeController.dispose();
    _roomNoticeTitleController.dispose();
    _roomNoticeContentController.dispose();
    _roomNoticeTargetController.dispose();
    _roomNoticePeriodController.dispose();
    _taskSubjectController.dispose();
    _taskTitleController.dispose();
    _taskTitleFocusNode.dispose();
    _taskDdayController.dispose();
    _cloudSearchController.dispose();
    _cloudOtpController.dispose();
    _mealCallMessageController.dispose();
    super.dispose();
  }

  void _onKvChanged(BodockKvChange change) {
    if (!mounted) return;
    final key = _canonicalKey;
    if (change.namespace == 'sys-school' && change.key == _roomNoticesKvKey) {
      if (_isTeacherHubModule ||
          key == 'timetable' ||
          key == 'timetabledock' ||
          key == 'class-msg' ||
          key == 'msgdock') {
        unawaited(_loadRoomNotices());
      }
      return;
    }
    if (!_isTeacherHubModule) return;
    if (change.namespace == 'mod-class-msg' &&
        change.key == _localMessagesKvKey) {
      unawaited(_loadLocalMessages());
    } else if (change.namespace == 'sys-school' &&
        (change.key == 'meal_call_history' ||
            change.key == 'last_meal_call')) {
      unawaited(_loadMealCallHistory());
    } else if (change.namespace == 'mod-assessment' && change.key == 'items') {
      unawaited(_loadAssessmentsLocalOnly());
    }
  }

  void _onManagerUpdated() {
    if (!mounted) return;
    final tasksVer = widget.manager.classroomTasksVersion;
    if (tasksVer != _lastClassTasksVersion && tasksVer > 0) {
      _lastClassTasksVersion = tasksVer;
      final latest = widget.manager.classroomTasks;
      setState(() {
        _assessments
          ..clear()
          ..addAll(latest);
      });
      if (_isTeacherHubModule) {
        _scheduleTeacherHubLocalStatsRefresh();
      }
      return;
    }
    final driveConnected = _isDriveConnected;
    if (_lastTrackedDriveConnected && !driveConnected) {
      // Clear cached Drive files on disconnect while preserving explicit offline TBP links.
      _driveFiles = _driveFiles.where(_isLocalSavedTbpEntry).toList();
      _driveIsFallback = false;
      _driveErrorMessage = null;
      _driveAuthExpired = false;
      _statusRequiresRetry = false;
      _statusMessage = null;
    } else if (!_lastTrackedDriveConnected &&
        driveConnected &&
        !_isTeacherHubModule &&
        _driveFiles.isEmpty) {
      final modId = widget.module.id.trim().toLowerCase().replaceFirst('mod-', '');
      if (modId == 'cloud' ||
          modId == 'clouddock' ||
          modId == 'drive-manager' ||
          modId == 'files' ||
          modId == 'filesdock') {
        unawaited(_refreshDriveFiles());
      }
    }
    _lastTrackedDriveConnected = driveConnected;
    if (_isTeacherHubModule) {
      final signedIn = widget.manager.isTeacherSignedIn;
      if (signedIn && !_lastTrackedTeacherSignedIn && _driveFiles.isEmpty) {
        unawaited(_refreshDriveFiles());
      }
      _lastTrackedTeacherSignedIn = signedIn;
      _scheduleTeacherHubLocalStatsRefresh();
    }
    setState(() {});
  }

  void _scheduleTeacherHubLocalStatsRefresh() {
    if (!mounted || !_isTeacherHubModule) return;
    if (_teacherHubStatsRefreshing) {
      _teacherHubStatsRefreshPending = true;
      return;
    }
    unawaited(_runTeacherHubLocalStatsRefresh());
  }

  Future<void> _runTeacherHubLocalStatsRefresh() async {
    if (!mounted || !_isTeacherHubModule) return;
    _teacherHubStatsRefreshing = true;
    try {
      do {
        _teacherHubStatsRefreshPending = false;
        await Future.wait<void>([
          _loadRoomNotices(),
          _loadLocalMessages(),
          _loadMealCallHistory(),
          _loadAssessmentsLocalOnly(),
        ]);
      } while (_teacherHubStatsRefreshPending && mounted);
    } catch (e) {
      // Offline or transient KV errors must never crash TeacherHub UI.
      debugPrint(
        '[BodockIntegratedModuleView] TeacherHub stats refresh failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    } finally {
      _teacherHubStatsRefreshing = false;
    }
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
    } else if (key == 'class-msg' || key == 'msgdock') {
      await _loadRoomNotices();
      await _loadLocalMessages();
      _ensureMessageAckPolling();
      unawaited(_pollClassMessageAcks());
    } else if (key == 'teacher' ||
        key == 'teacherdock' ||
        key == 'teacher-hub') {
      if (_hasSchoolConfig &&
          (widget.manager.cachedTodayTimetable == null ||
              widget.manager.cachedTodayMeal == null)) {
        unawaited(_refreshSchoolData());
      }
      await _refreshTeacherHubStats(includeRemote: false);
    } else if (key == 'assessment' || key == 'taskdock') {
      await _loadAssessments();
      if (widget.manager.isClassTasksSyncConfigured &&
          !widget.manager.isClassTasksSyncRunning) {
        _ownsClassTasksSync = true;
        widget.manager.startClassTasksSync();
      }
    }
  }

  Future<void> _refreshTeacherHubStats({bool includeRemote = false}) async {
    try {
      await Future.wait<void>([
        _loadRoomNotices(),
        _loadLocalMessages(),
        _loadMealCallHistory(),
        if (includeRemote) _loadAssessments() else _loadAssessmentsLocalOnly(),
      ]);
      if (includeRemote) {
        await Future.wait<void>([
          _refreshSchoolData(),
          if (widget.manager.isTeacherSignedIn) _refreshDriveFiles(),
        ]);
        // Re-read KV-backed stats after remote sync in case sync updated local stores.
        await Future.wait<void>([
          _loadRoomNotices(),
          _loadLocalMessages(),
          _loadMealCallHistory(),
          _loadAssessmentsLocalOnly(),
        ]);
      } else if (widget.manager.isTeacherSignedIn && _driveFiles.isEmpty) {
        unawaited(_refreshDriveFiles());
      }
    } catch (e) {
      // Safely ignore offline/transient errors and keep last known counts.
      debugPrint(
        '[BodockIntegratedModuleView] teacher hub sync refresh failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  Future<void> _refreshSchoolData() async {
    if (_schoolDataLoading) return;
    if (mounted) {
      setState(() {
        _schoolDataLoading = true;
        _extraMealsByOffset.clear();
        _extraTimetablesByWeekOffset.clear();
      });
    }
    try {
      await widget.manager.refreshSchoolWidgets();
      if (_mealDayOffset != 0 && _mealDayOffset != 1) {
        await _selectMealDayOffset(_mealDayOffset, forceRefresh: true);
      }
      if (_timetableWeekOffset != 0) {
        await _selectTimetableWeekOffset(
          _timetableWeekOffset,
          forceRefresh: true,
        );
      }
    } catch (e) {
      // Fallbacks are handled inside BodockModuleManager; never crash UI.
      debugPrint(
        '[BodockIntegratedModuleView] school data refresh failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    } finally {
      if (mounted) {
        setState(() => _schoolDataLoading = false);
      }
    }
  }

  DateTime _mondayOfWeek(DateTime date) {
    final kst = date.toUtc().add(const Duration(hours: 9));
    return DateTime.utc(kst.year, kst.month, kst.day - (kst.weekday - 1));
  }

  String _timetableWeekLabel(DateTime baseNow, int weekOffset) {
    final baseMonday = _mondayOfWeek(baseNow);
    final monday = DateTime.utc(
      baseMonday.year,
      baseMonday.month,
      baseMonday.day + (weekOffset * 7),
    );
    final friday = DateTime.utc(monday.year, monday.month, monday.day + 4);
    final range = '${monday.month}/${monday.day}~${friday.month}/${friday.day}';
    return switch (weekOffset) {
      0 => '이번 주 ($range)',
      -1 => '지난 주 ($range)',
      1 => '다음 주 ($range)',
      _ => '${weekOffset > 0 ? '+$weekOffset주' : '$weekOffset주'} ($range)',
    };
  }

  Future<void> _selectTimetableWeekOffset(
    int nextOffset, {
    bool forceRefresh = false,
  }) async {
    final seq = ++_timetableFetchSeq;
    if (nextOffset == 0 &&
        !forceRefresh &&
        widget.manager.cachedTodayTimetable != null) {
      if (mounted) {
        setState(() {
          _timetableWeekOffset = 0;
          _loadingOffsetTimetable = false;
        });
      }
      return;
    }
    if (nextOffset != 0 &&
        !forceRefresh &&
        _extraTimetablesByWeekOffset.containsKey(nextOffset)) {
      if (mounted) {
        setState(() {
          _timetableWeekOffset = nextOffset;
          _loadingOffsetTimetable = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _timetableWeekOffset = nextOffset;
        _loadingOffsetTimetable = true;
      });
    }
    try {
      final fetched = await widget.manager.fetchTimetable(offset: nextOffset);
      if (mounted && seq == _timetableFetchSeq) {
        final isDegraded =
            fetched['fallback'] == true || fetched['degraded'] == true;
        final errText = _extractTimetableErrorMessage(fetched);
        setState(() {
          if (nextOffset != 0) {
            if (!isDegraded) {
              _extraTimetablesByWeekOffset[nextOffset] = fetched;
              _offsetTimetableErrors.remove(nextOffset);
            } else if (errText != null && errText.isNotEmpty) {
              _offsetTimetableErrors[nextOffset] = errText;
            }
          }
          _loadingOffsetTimetable = false;
        });
      }
    } catch (e) {
      debugPrint(
        '[BodockIntegratedModuleView] offset timetable load failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (mounted && seq == _timetableFetchSeq) {
        setState(() {
          if (nextOffset != 0) {
            _offsetTimetableErrors[nextOffset] =
                '시간표를 불러오지 못했습니다. 다시 시도해 주세요.';
          }
          _loadingOffsetTimetable = false;
        });
      }
    }
  }

  Future<void> _loadMealCallHistory() async {
    final gen = ++_mealCallLoadGen;
    try {
      final savedRange = await widget.manager.syscalls.kvGet(
        'sys-school',
        'meal_call_range_settings',
      );
      if (!mounted || gen != _mealCallLoadGen) return;
      if (savedRange is Map) {
        // BDK-R56-02: numeric-string / corrupt KV values must not throw away
        // the saved meal call range (and the message/history load after it).
        final rawMin = _bodockMealRangeAsInt(savedRange['minGrade']) ??
            _defaultMealCallMinGrade;
        final rawMax = _bodockMealRangeAsInt(savedRange['maxGrade']) ??
            _defaultMealCallMaxGrade;
        final rawMaxClass = _bodockMealRangeAsInt(savedRange['maxClass']) ??
            _defaultMealCallMaxClass;
        final minG = rawMin.clamp(1, 6);
        final maxG = rawMax.clamp(minG, 6);
        final maxC = rawMaxClass.clamp(1, 30);
        setState(() {
          _mealCallMinGrade = minG;
          _mealCallMaxGrade = maxG;
          _mealCallMaxClass = maxC;
          _selectedCallGrade = _selectedCallGrade.clamp(minG, maxG);
          _selectedCallClass = _selectedCallClass.clamp(1, maxC);
        });
      }
      final savedMsg = await widget.manager.syscalls.kvGet(
        'sys-school',
        'meal_call_message',
      );
      if (!mounted || gen != _mealCallLoadGen) return;
      if (savedMsg is String && savedMsg.trim().isNotEmpty) {
        setState(() {
          _mealCallMessageController.text = savedMsg.trim();
        });
      }
      final raw = await widget.manager.syscalls.kvGet(
        'sys-school',
        'meal_call_history',
      );
      if (!mounted || gen != _mealCallLoadGen) return;
      if (raw is List) {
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
      if (!mounted || gen != _mealCallLoadGen) return;
      if (last is Map) {
        setState(() {
          _mealCallHistory
            ..clear()
            ..add(last.map((k, v) => MapEntry(k.toString(), v)));
        });
      } else if (raw == null && last == null) {
        setState(() {
          _mealCallHistory.clear();
        });
      }
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  Future<void> _saveMealCallRangeSettings({
    required int minGrade,
    required int maxGrade,
    required int maxClass,
  }) async {
    final safeMin = minGrade.clamp(1, 6);
    final safeMax = maxGrade.clamp(safeMin, 6);
    final safeClass = maxClass.clamp(1, 30);
    if (mounted) {
      setState(() {
        _mealCallMinGrade = safeMin;
        _mealCallMaxGrade = safeMax;
        _mealCallMaxClass = safeClass;
        _selectedCallGrade = _selectedCallGrade.clamp(safeMin, safeMax);
        _selectedCallClass = _selectedCallClass.clamp(1, safeClass);
        _statusRequiresRetry = false;
        _statusMessage =
            '급식 호출 범위를 저장했습니다 ($safeMin~$safeMax학년 · 1~$safeClass반).';
      });
    }
    try {
      await widget.manager.syscalls.kvSet(
        'sys-school',
        'meal_call_range_settings',
        <String, dynamic>{
          'minGrade': safeMin,
          'maxGrade': safeMax,
          'maxClass': safeClass,
        },
      );
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  Future<void> _showMealCallRangeSettingsDialog() async {
    final result = await showDialog<Map<String, int>>(
      context: context,
      builder: (_) => _BodockMealCallRangeSettingsDialog(
        initialMinGrade: _mealCallMinGrade,
        initialMaxGrade: _mealCallMaxGrade,
        initialMaxClass: _mealCallMaxClass,
      ),
    );
    if (result != null && mounted) {
      await _saveMealCallRangeSettings(
        minGrade: result['minGrade'] ?? _mealCallMinGrade,
        maxGrade: result['maxGrade'] ?? _mealCallMaxGrade,
        maxClass: result['maxClass'] ?? _mealCallMaxClass,
      );
    }
  }

  Future<void> _saveMealCallMessage() async {
    final msg = _mealCallMessageController.text.trim().isNotEmpty
        ? _mealCallMessageController.text.trim()
        : _defaultMealCallMessage;
    _mealCallMessageController.text = msg;
    try {
      await widget.manager.syscalls.kvSet('sys-school', 'meal_call_message', msg);
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
    if (mounted) {
      setState(() {
        _statusRequiresRetry = false;
        _statusMessage = '호출 문구를 저장했습니다: "$msg"';
      });
    }
  }

  Future<void> _resetMealCallMessage() async {
    _mealCallMessageController.text = _defaultMealCallMessage;
    try {
      await widget.manager.syscalls.kvSet(
        'sys-school',
        'meal_call_message',
        _defaultMealCallMessage,
      );
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
    if (mounted) {
      setState(() {
        _statusRequiresRetry = false;
        _statusMessage = '호출 문구를 기본값으로 복원했습니다: "$_defaultMealCallMessage"';
      });
    }
  }

  Future<void> _sendMealCall() async {
    if (_sendingMealCall) return;
    final grade = _selectedCallGrade;
    final classNo = _selectedCallClass;
    final rawMsg = _mealCallMessageController.text.trim();
    final mealMessage = rawMsg.isNotEmpty ? rawMsg : _defaultMealCallMessage;
    final now = DateTime.now();
    final timeLabel =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final entry = <String, dynamic>{
      'grade': grade,
      'classNo': classNo,
      'at': now.toIso8601String(),
      'time': timeLabel,
      'message': mealMessage,
      'cancelled': false,
      'sender': widget.manager.teacherName.isNotEmpty
          ? widget.manager.teacherName
          : '교사',
    };

    if (mounted) {
      setState(() => _sendingMealCall = true);
    }

    var syncedRtdb = false;
    String? mealCallFailure;
    try {
      await widget.manager.syscalls.kvSet(
        'sys-school',
        'meal_call_message',
        mealMessage,
      );
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendMealCall',
        {
          'grade': grade,
          'classNum': classNo,
          'classNo': classNo,
          'schoolCode': widget.manager.schoolId,
          'schoolId': widget.manager.schoolId,
          'mealMessage': mealMessage,
          'message': mealMessage,
          'sender': entry['sender'],
          'at': entry['at'],
        },
      );
      if (res is Map && res['ok'] == true && res['offlineCached'] != true) {
        syncedRtdb = true;
      } else if (res is Map) {
        // BDK-R57C-05: keep the local record, but surface why RTDB sync failed.
        final rawErr = res['error']?.toString() ??
            (res['status'] != null ? 'HTTP ${res['status']}' : null);
        mealCallFailure = BodockErrorSanitizer.sanitize(
          (rawErr != null && rawErr.trim().isNotEmpty)
              ? rawErr
              : 'ipc_not_ok',
        );
      } else {
        // A non-Map IPC answer (e.g. a stub echo) is not a success.
        mealCallFailure = 'unexpected_ipc_response:${res.runtimeType}';
      }
    } catch (e) {
      // Offline or RTDB unconfigured: persist locally cleanly.
      debugPrint(
        '[BodockIntegratedModuleView] meal call RTDB sync failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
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
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }

    if (mounted) {
      setState(() {
        _sendingMealCall = false;
        _statusRequiresRetry = !syncedRtdb && mealCallFailure != null;
        _statusMessage = syncedRtdb
            ? '$grade학년 $classNo반 급식실 이동 호출을 실시간 전송했습니다.'
            : (mealCallFailure != null
                ? '급식 호출을 실시간 전송하지 못해 이 기기에만 기록했습니다 ($mealCallFailure).'
                : '$grade학년 $classNo반 급식실 이동 호출을 전송했습니다.');
      });
    }
  }

  Future<void> _cancelMealCall({
    required int grade,
    required int classNo,
    int? historyIndex,
  }) async {
    if (_cancellingMealCall) return;
    if (mounted) {
      setState(() => _cancellingMealCall = true);
    }
    final sender = widget.manager.teacherName.isNotEmpty
        ? widget.manager.teacherName
        : '교사';
    final now = DateTime.now();
    var syncedRtdb = false;
    try {
      try {
        final res = await widget.manager.syscalls.ipcCall(
          'sys-rtdb',
          'cancelMealCall',
          {
            'grade': grade,
            'classNum': classNo,
            'classNo': classNo,
            'schoolCode': widget.manager.schoolId,
            'schoolId': widget.manager.schoolId,
            'sender': sender,
            'at': now.toIso8601String(),
          },
        );
        if (res is Map && res['ok'] == true && res['offlineCached'] != true) {
          syncedRtdb = true;
        }
      } catch (e) {
        // Offline or RTDB unconfigured: update local history cleanly.
        debugPrint(
          '[BodockIntegratedModuleView] meal call cancel RTDB sync failed: ${BodockErrorSanitizer.sanitize(e)}',
        );
      }

      final updatedHistory = _mealCallHistory
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (historyIndex != null &&
          historyIndex >= 0 &&
          historyIndex < updatedHistory.length) {
        updatedHistory[historyIndex]['cancelled'] = true;
        updatedHistory[historyIndex]['cancelledAt'] = now.toIso8601String();
        updatedHistory[historyIndex]['cancelSynced'] = syncedRtdb;
      } else {
        for (final item in updatedHistory) {
          final g = _bodockMealCallAsInt(item['grade']);
          final c = _bodockMealCallAsInt(item['classNo']);
          if (g == grade && c == classNo && item['cancelled'] != true) {
            item['cancelled'] = true;
            item['cancelledAt'] = now.toIso8601String();
            item['cancelSynced'] = syncedRtdb;
            break;
          }
        }
      }

      try {
        await widget.manager.syscalls.kvSet(
          'sys-school',
          'meal_call_history',
          updatedHistory,
        );
        if (updatedHistory.isNotEmpty) {
          await widget.manager.syscalls.kvSet(
            'sys-school',
            'last_meal_call',
            updatedHistory.first,
          );
        }
      } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }

      if (mounted) {
        setState(() {
          _mealCallHistory
            ..clear()
            ..addAll(updatedHistory);
          _statusRequiresRetry = false;
          _statusMessage = syncedRtdb
              ? '$grade학년 $classNo반 급식 호출을 실시간 취소(회수)했습니다.'
              : '$grade학년 $classNo반 급식 호출을 로컬에서 취소했습니다. (오프라인·네트워크 오류로 실시간 회수 보류)';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _cancellingMealCall = false);
      } else {
        _cancellingMealCall = false;
      }
    }
  }

  Future<void> _loadAssessments() async {
    final gen = ++_assessmentsLoadGen;
    try {
      final loaded = await widget.manager.loadClassroomTasks(syncRemote: true);
      if (!mounted || gen != _assessmentsLoadGen) return;
      _lastClassTasksVersion = widget.manager.classroomTasksVersion;
      setState(() {
        _assessments
          ..clear()
          ..addAll(loaded);
      });
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  /// Reads local KV-backed assessment items without triggering remote I/O or
  /// [BodockModuleManager.notifyListeners], avoiding notification loops.
  Future<void> _loadAssessmentsLocalOnly() async {
    final gen = ++_assessmentsLoadGen;
    try {
      final raw = await widget.manager.syscalls.kvGet('mod-assessment', 'items');
      if (!mounted || gen != _assessmentsLoadGen) return;
      if (raw is List) {
        final restored = raw
            .whereType<Map>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
        setState(() {
          _assessments
            ..clear()
            ..addAll(restored);
        });
      } else if (raw == null) {
        setState(() {
          _assessments.clear();
        });
      }
    } catch (e) {
      // Preserve last known local count on transient/offline KV errors.
      debugPrint(
        '[BodockIntegratedModuleView] assessments local load failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  Future<void> _persistAssessments({
    Iterable<String> deletedIds = const <String>[],
  }) async {
    try {
      await widget.manager.saveClassroomTasks(
        _assessments,
        deletedIds: deletedIds,
      );
      _lastClassTasksVersion = widget.manager.classroomTasksVersion;
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  Future<void> _addAssessment() async {
    final rawTitle = _taskTitleController.text.trim();
    if (rawTitle.isEmpty) return;
    final now = _effectiveNow();
    final today = DateTime(now.year, now.month, now.day);
    final parsed = BodockTaskQuickParser.parse(rawTitle, now: now);
    final manualSubject = _taskSubjectController.text.trim();
    final manualDday = _taskDdayController.text.trim();
    final subject = manualSubject.isNotEmpty
        ? manualSubject
        : (parsed.subject ?? '공통');
    final DateTime? resolvedDueDate = manualDday.isNotEmpty
        ? BodockTaskQuickParser.parseDueDate(manualDday, now: now)
        : parsed.dueDate;
    final dday = resolvedDueDate != null
        ? BodockTaskQuickParser.formatDdayLabel(
            resolvedDueDate.difference(today).inDays,
          )
        : (manualDday.isNotEmpty ? manualDday : (parsed.dday ?? ''));
    final priority =
        (_taskPriority == '보통' && parsed.priority != null)
            ? parsed.priority!
            : _taskPriority;
    final title = parsed.title;
    final item = <String, dynamic>{
      'id': 'task-${DateTime.now().millisecondsSinceEpoch}',
      'subject': subject,
      'title': title,
      'dday': dday,
      if (resolvedDueDate != null)
        'dueDate': BodockTaskQuickParser.formatDueDateIso(resolvedDueDate),
      'priority': priority,
      'done': false,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    setState(() {
      _assessments.insert(0, item);
      _taskTitleController.clear();
      _taskDdayController.clear();
    });
    await _persistAssessments();
  }

  Future<void> _clearCompletedAssessments() async {
    final completedIds = _assessments
        .where((e) => e['done'] == true)
        .map((e) => (e['id'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty)
        .toList();
    if (!_assessments.any((e) => e['done'] == true)) return;
    setState(() {
      _assessments.removeWhere((e) => e['done'] == true);
    });
    await _persistAssessments(deletedIds: completedIds);
  }

  Future<void> _toggleAssessmentDone(
    Map<String, dynamic> item, {
    bool showUndo = true,
  }) async {
    final targetId = (item['id'] ?? '').toString().trim();
    final idx = targetId.isNotEmpty
        ? _assessments.indexWhere((e) => (e['id'] ?? '').toString().trim() == targetId)
        : _assessments.indexOf(item);
    final target = idx >= 0 ? _assessments[idx] : item;
    final nextDone = !(target['done'] == true);
    setState(() {
      target['done'] = nextDone;
      target['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    });
    await _persistAssessments();
    if (!showUndo || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(nextDone ? '과제를 완료 처리했습니다.' : '과제를 미완료로 되돌렸습니다.'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '되돌리기',
            onPressed: () {
              unawaited(_toggleAssessmentDone(target, showUndo: false));
            },
          ),
        ),
      );
  }

  Future<void> _deleteAssessment(Map<String, dynamic> item) async {
    final deletedId = (item['id'] ?? '').toString().trim();
    final snapshot = Map<String, dynamic>.from(item);
    final removedIndex = deletedId.isNotEmpty
        ? _assessments.indexWhere((e) => (e['id'] ?? '').toString().trim() == deletedId)
        : _assessments.indexOf(item);
    setState(() {
      if (deletedId.isNotEmpty) {
        _assessments.removeWhere((e) => (e['id'] ?? '').toString().trim() == deletedId);
      } else {
        _assessments.remove(item);
      }
    });
    await _persistAssessments(
      deletedIds: deletedId.isNotEmpty ? <String>[deletedId] : const <String>[],
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('일정을 삭제했습니다.'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '되돌리기',
            onPressed: () {
              if (!mounted) return;
              final restored = Map<String, dynamic>.from(snapshot)
                ..['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
              setState(() {
                final insertAt = (removedIndex >= 0 && removedIndex <= _assessments.length)
                    ? removedIndex
                    : 0;
                _assessments.insert(insertAt, restored);
              });
              unawaited(_persistAssessments());
            },
          ),
        ),
      );
  }

  Future<void> _showEditAssessmentDialog(Map<String, dynamic> item) async {
    final initialDue = (item['dueDate'] ?? '').toString().trim();
    final initialDday = initialDue.isNotEmpty
        ? initialDue
        : (item['dday'] ?? '').toString();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _BodockEditAssessmentDialog(
        initialSubject: (item['subject'] ?? '').toString(),
        initialTitle: (item['title'] ?? item['name'] ?? '').toString(),
        initialDday: initialDday,
        initialPriority: (item['priority'] ?? '보통').toString(),
      ),
    );
    if (result != null && mounted) {
      final nextTitle = (result['title'] ?? '').trim();
      if (nextTitle.isEmpty) return;
      final nextSubject = (result['subject'] ?? '').trim();
      final nextDday = (result['dday'] ?? '').trim();
      final nextPriority = (result['priority'] ?? '보통').trim();
      final now = _effectiveNow();
      final today = DateTime(now.year, now.month, now.day);
      final parsedDue = nextDday.isEmpty
          ? null
          : BodockTaskQuickParser.parseDueDate(nextDday, now: now);
      setState(() {
        item['subject'] = nextSubject.isNotEmpty ? nextSubject : '공통';
        item['title'] = nextTitle;
        if (nextDday.isEmpty) {
          item['dday'] = '';
          item.remove('dueDate');
        } else if (parsedDue != null) {
          item['dueDate'] = BodockTaskQuickParser.formatDueDateIso(parsedDue);
          item['dday'] = BodockTaskQuickParser.formatDdayLabel(
            parsedDue.difference(today).inDays,
          );
        } else {
          item['dday'] = nextDday;
          item.remove('dueDate');
        }
        item['priority'] = const ['높음', '보통', '낮음'].contains(nextPriority)
            ? nextPriority
            : '보통';
        item['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
      });
      await _persistAssessments();
    }
  }

  Future<void> _loadRoomNotices() async {
    final gen = ++_roomNoticesLoadGen;
    try {
      final raw = await widget.manager.syscalls.kvGet(
        'sys-school',
        _roomNoticesKvKey,
      );
      if (!mounted || gen != _roomNoticesLoadGen) return;
      if (raw == null) {
        setState(() {
          _roomNotices.clear();
        });
        return;
      }
      final parsed = BodockRoomNotice.parseList(raw);
      setState(() {
        _roomNotices
          ..clear()
          ..addAll(parsed);
      });
    } catch (e) {
      // Preserve existing notices on offline/KV error.
      debugPrint(
        '[BodockIntegratedModuleView] room notices load failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  String get _roomNoticesKvKey =>
      'special_room_notices_${widget.manager.roomId.isNotEmpty ? widget.manager.roomId : 'default'}';

  String get _defaultNoticeSender => widget.manager.teacherName.isNotEmpty
      ? widget.manager.teacherName
      : (widget.manager.teacherEmail.isNotEmpty
          ? widget.manager.teacherEmail
          : '전용실 관리자');

  String _formatNoticeHm(DateTime now) {
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Future<void> _persistRoomNotices() async {
    try {
      await widget.manager.syscalls.kvSet(
        'sys-school',
        _roomNoticesKvKey,
        _roomNotices.map((n) => n.toJson()).toList(),
      );
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  Future<void> _saveRoomNotice(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final now = DateTime.now();
    final iso = now.toIso8601String();
    final entry = BodockRoomNotice(
      id: BodockRoomNotice.generateId(now: now),
      content: trimmed,
      sender: _defaultNoticeSender,
      time: _formatNoticeHm(now),
      createdAt: iso,
      updatedAt: iso,
    );
    setState(() {
      _roomNotices.insert(0, entry);
      _noticeController.clear();
    });
    await _persistRoomNotices();
  }

  Future<void> _saveDedicatedRoomNotice() async {
    final title = _roomNoticeTitleController.text.trim();
    final content = _roomNoticeContentController.text.trim();
    if (title.isEmpty && content.isEmpty) return;
    final target = _roomNoticeTargetController.text.trim();
    final period = _roomNoticePeriodController.text.trim();
    final now = DateTime.now();
    final iso = now.toIso8601String();
    final entry = BodockRoomNotice(
      id: BodockRoomNotice.generateId(now: now),
      title: title,
      content: content,
      target: target,
      period: period,
      sender: _defaultNoticeSender,
      time: _formatNoticeHm(now),
      createdAt: iso,
      updatedAt: iso,
    );
    setState(() {
      _roomNotices.insert(0, entry);
      _roomNoticeTitleController.clear();
      _roomNoticeContentController.clear();
      _roomNoticeTargetController.clear();
      _roomNoticePeriodController.clear();
    });
    await _persistRoomNotices();
  }

  Future<void> _editRoomNotice(int index) async {
    if (index < 0 || index >= _roomNotices.length) return;
    final current = _roomNotices[index];
    final updated = await showDialog<String>(
      context: context,
      builder: (_) => _BodockEditNoticeDialog(
        initialText: current.legacyText,
      ),
    );
    if (updated != null &&
        updated.isNotEmpty &&
        mounted &&
        index < _roomNotices.length) {
      final now = DateTime.now();
      setState(() {
        _roomNotices[index] = _roomNotices[index].copyWith(
          title: '',
          content: updated,
          time: _formatNoticeHm(now),
          updatedAt: now.toIso8601String(),
        );
      });
      await _persistRoomNotices();
    }
  }

  Future<void> _editDedicatedRoomNotice(int index) async {
    if (index < 0 || index >= _roomNotices.length) return;
    final current = _roomNotices[index];
    final updated = await showDialog<BodockRoomNotice>(
      context: context,
      builder: (_) => _BodockEditDedicatedRoomNoticeDialog(
        initialNotice: current,
      ),
    );
    if (updated != null && mounted && index < _roomNotices.length) {
      final now = DateTime.now();
      setState(() {
        _roomNotices[index] = updated.copyWith(
          time: _formatNoticeHm(now),
          updatedAt: now.toIso8601String(),
        );
      });
      await _persistRoomNotices();
    }
  }

  Future<void> _deleteRoomNotice(int index) async {
    if (index < 0 || index >= _roomNotices.length) return;
    setState(() {
      _roomNotices.removeAt(index);
    });
    await _persistRoomNotices();
  }

  Future<void> _confirmDeleteDedicatedRoomNotice(int index) async {
    if (index < 0 || index >= _roomNotices.length) return;
    final current = _roomNotices[index];
    final preview = bodockSanitizeDisplayText(
      current.displayHeading,
      fallback: '선택한 전용실 공지',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('전용실 공지 삭제'),
        content: Text('"$preview" 공지를 삭제하시겠습니까?'),
        actions: [
          TextButton(
            key: const Key('bodock_room_notice_delete_cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('bodock_room_notice_delete_confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: BodockSurfaceTokens.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && index < _roomNotices.length) {
      setState(() {
        _roomNotices.removeAt(index);
      });
      await _persistRoomNotices();
    }
  }

  String get _localMessagesKvKey {
    final sid = widget.manager.schoolId.trim().toLowerCase();
    return 'local_messages_${sid.isNotEmpty ? sid : 'default'}';
  }

  Future<void> _loadLocalMessages() async {
    final gen = ++_localMessagesLoadGen;
    try {
      final raw = await widget.manager.syscalls.kvGet(
        'mod-class-msg',
        _localMessagesKvKey,
      );
      if (!mounted || gen != _localMessagesLoadGen) return;
      if (raw is List) {
        final restored = raw
            .whereType<Map>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
        setState(() {
          _localMessages
            ..clear()
            ..addAll(restored);
        });
      } else if (raw == null) {
        setState(() {
          _localMessages.clear();
        });
      }
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  Future<void> _persistLocalMessages() async {
    try {
      await widget.manager.syscalls.kvSet(
        'mod-class-msg',
        _localMessagesKvKey,
        _localMessages,
      );
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  void _ensureMessageAckPolling() {
    _messageAckPollTimer?.cancel();
    _messageAckPollTimer = null;
    final overrideMs = widget.initialParams['ackPollIntervalMs'];
    final Duration interval;
    if (overrideMs is num) {
      if (overrideMs <= 0) return;
      interval = Duration(milliseconds: overrideMs.toInt());
    } else {
      interval = widget.manager.rtdbPollInterval;
    }
    if (interval <= Duration.zero) return;
    _messageAckPollTimer = Timer.periodic(interval, (_) {
      unawaited(_pollClassMessageAcks());
    });
  }

  Future<void> _pollClassMessageAcks() async {
    if (_pollingMessageAcks || _localMessages.isEmpty) return;
    _pollingMessageAcks = true;
    final targetIds = _localMessages
        .map((m) => (m['id'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty)
        .take(10)
        .toList(growable: false);
    if (targetIds.isEmpty) {
      _pollingMessageAcks = false;
      return;
    }
    try {
      final expectedSchool = widget.manager.schoolId.trim().toLowerCase();
      final results = await Future.wait(
        targetIds.map((msgId) async {
          try {
            final res = await widget.manager.syscalls.ipcCall(
              'sys-rtdb',
              'get',
              <String, dynamic>{
                'path': BodockMessageAck.responseNodePathForMessageId(msgId),
              },
            );
            final raw = (res is Map && res.containsKey('data'))
                ? res['data']
                : res;
            final acks = BodockMessageAck.parseFromRtdb(
              raw,
              expectedSchoolCode: expectedSchool,
            );
            return MapEntry<String, List<BodockMessageAck>>(msgId, acks);
          } catch (e) {
            debugPrint(
              '[BodockIntegratedModuleView] message ack fetch failed ($msgId): ${BodockErrorSanitizer.sanitize(e)}',
            );
            return null;
          }
        }),
      );
      if (!mounted) return;
      var changed = false;
      for (final entry in results) {
        if (entry == null) continue;
        final prev = _messageAcksById[entry.key];
        final next = entry.value;
        if (!BodockMessageAck.listEquals(prev, next)) {
          _messageAcksById[entry.key] = next;
          changed = true;
        }
      }
      if (changed) {
        setState(() {});
      }
    } finally {
      _pollingMessageAcks = false;
    }
  }

  Widget _buildKernelMessageAckSection(String msgId) {
    final acks = _messageAcksById[msgId] ?? const <BodockMessageAck>[];
    final hasAcks = acks.isNotEmpty;
    final badgeColor =
        hasAcks ? BodockSurfaceTokens.success : BodockSurfaceTokens.textSecondary;
    return Container(
      key: Key('kernel_msg_ack_$msgId'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: hasAcks
            ? BodockSurfaceTokens.success.withValues(alpha: 0.08)
            : BodockSurfaceTokens.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasAcks
              ? BodockSurfaceTokens.success.withValues(alpha: 0.35)
              : BodockSurfaceTokens.outline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                hasAcks ? Icons.done_all_rounded : Icons.schedule_rounded,
                size: 14,
                color: badgeColor,
              ),
              const SizedBox(width: 6),
              Text(
                hasAcks ? '확인 ${acks.length}개 교실' : '확인 대기',
                style: TextStyle(
                  color: badgeColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (hasAcks && acks.first.formattedTime.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  '최근 확인 ${acks.first.formattedTime}',
                  style: const TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
          if (hasAcks) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final ack in acks)
                  Tooltip(
                    message: ack.responseText.isNotEmpty
                        ? ack.responseText
                        : '${ack.displayLabel} 확인 완료',
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.success.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        [
                          ack.displayLabel,
                          if (ack.responderName.isNotEmpty) ack.responderName,
                          if (ack.formattedTime.isNotEmpty) ack.formattedTime,
                        ].join(' · '),
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static List<Map<String, dynamic>> _mergeSavedTbpLinks(
    List<Map<String, dynamic>> baseFiles,
    List<Map<String, dynamic>> savedLinks,
  ) {
    if (savedLinks.isEmpty) return baseFiles;
    final merged = <Map<String, dynamic>>[...baseFiles];
    final seenIds = merged
        .map((f) => (f['id'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final seenUrls = merged
        .map((f) => (f['tbpUrl'] ?? f['url'] ?? '').toString().trim())
        .where((u) => u.isNotEmpty)
        .toSet();
    for (final link in savedLinks.reversed) {
      final id = (link['id'] ?? '').toString().trim();
      final url = (link['tbpUrl'] ?? link['url'] ?? '').toString().trim();
      final dupId = id.isNotEmpty && seenIds.contains(id);
      final dupUrl = url.isNotEmpty && seenUrls.contains(url);
      if (!dupId && !dupUrl) {
        merged.insert(0, Map<String, dynamic>.from(link));
        if (id.isNotEmpty) seenIds.add(id);
        if (url.isNotEmpty) seenUrls.add(url);
      }
    }
    return merged;
  }

  Future<void> _handleCloudRetry() async {
    if (_driveAuthExpired) {
      if (mounted) {
        setState(() {
          _loading = true;
          _driveAuthExpired = false;
          _driveErrorMessage = null;
          _statusRequiresRetry = false;
          _statusMessage = '만료된 세션을 초기화하고 다시 로그인하는 중...';
        });
      }
      await widget.manager.disconnectCloudSession();
      final authRes = await widget.manager.startTeacherGoogleLogin();
      if (!mounted) return;
      await _refreshDriveFiles();
      if (!authRes.success &&
          mounted &&
          authRes.error != null &&
          authRes.error!.trim().isNotEmpty) {
        setState(() {
          _statusRequiresRetry = false;
          _statusMessage = bodockSanitizeDisplayText(authRes.error);
        });
      }
      return;
    }
    await _refreshDriveFiles();
  }

  Future<void> _refreshDriveFiles() async {
    _lastTrackedDriveConnected = _isDriveConnected;
    List<Map<String, dynamic>> savedTbpLinks = const <Map<String, dynamic>>[];
    try {
      savedTbpLinks = await widget.manager.loadSavedTbpLinkEntries();
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }

    if (!_isDriveConnected) {
      // Do not call Drive API or expose stale/cached Drive files while disconnected.
      if (mounted) {
        setState(() {
          _driveFiles = savedTbpLinks.where(_isLocalSavedTbpEntry).toList();
          _driveIsFallback = false;
          _driveErrorMessage = null;
          _driveAuthExpired = false;
          _statusRequiresRetry = false;
          _statusMessage = null;
          _loading = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _driveIsFallback = false;
        _driveErrorMessage = null;
        _driveAuthExpired = false;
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
        final origin = (res['origin'] ?? '').toString().trim().toLowerCase();
        final lowerErr = (rawErr ?? '').toLowerCase();
        final isAuthExpired = origin == 'auth-expired' ||
            lowerErr.contains('만료') ||
            lowerErr.contains('401') ||
            lowerErr.contains('expired') ||
            lowerErr.contains('unauthenticated');
        final msg = bodockSanitizeDisplayText(
          rawErr,
          fallback: 'Google Drive 파일을 불러오지 못했습니다. 다시 시도해 주세요.',
        );
        final resFiles = (res['files'] is List)
            ? (res['files'] as List)
                .whereType<Map>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList()
            : <Map<String, dynamic>>[];
        final merged = _mergeSavedTbpLinks(resFiles, savedTbpLinks);
        if (mounted) {
          setState(() {
            _driveFiles = merged;
            _driveIsFallback = false;
            _driveErrorMessage = msg;
            _driveAuthExpired = isAuthExpired;
            _loading = false;
            _statusRequiresRetry = true;
            _statusMessage = msg;
          });
        }
        return;
      }
      if (res is String && bodockLooksLikeRawJson(res)) {
        if (mounted) {
          setState(() {
            _driveFiles = savedTbpLinks;
            _driveIsFallback = false;
            _driveErrorMessage = kBodockDefaultSanitizedFallback;
            _loading = false;
            _statusRequiresRetry = true;
            _statusMessage = kBodockDefaultSanitizedFallback;
          });
        }
        return;
      }
      final origin = (res is Map ? res['origin']?.toString() : null) ?? '';
      final rawErr = res is Map ? res['error']?.toString() : null;
      final isFallback =
          origin == 'local-fallback' || origin == 'fallback';
      final files = (res is Map && res['files'] is List)
          ? (res['files'] as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList()
          : <Map<String, dynamic>>[];
      final mergedFiles = _mergeSavedTbpLinks(files, savedTbpLinks);
      if (isFallback) {
        final fallbackMsg = (rawErr != null && rawErr.trim().isNotEmpty)
            ? bodockSanitizeDisplayText(rawErr)
            : 'Google Drive 실시간 조회에 실패해 오프라인 샘플을 표시하고 있습니다.';
        if (mounted) {
          setState(() {
            _driveFiles = mergedFiles;
            _driveIsFallback = true;
            _driveErrorMessage = fallbackMsg;
            _loading = false;
            _statusRequiresRetry = true;
            _statusMessage = fallbackMsg;
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _driveFiles = mergedFiles;
          _driveIsFallback = false;
          _driveErrorMessage = null;
          _loading = false;
          _statusRequiresRetry = false;
          _statusMessage = mergedFiles.isEmpty
              ? 'Google Drive appDataFolder에 저장된 파일이 없습니다.'
              : 'Google Drive appDataFolder · ${mergedFiles.length}개 파일 동기화됨';
        });
      }
    } catch (e) {
      if (mounted) {
        final rawErr = e.toString();
        final looksRaw = bodockLooksLikeRawJson(rawErr);
        final msg = looksRaw
            ? kBodockDefaultSanitizedFallback
            : bodockSanitizeDisplayText(
                'Google Drive 조회 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(rawErr)}',
              );
        setState(() {
          _driveFiles = savedTbpLinks;
          _driveIsFallback = false;
          _driveErrorMessage = msg;
          _loading = false;
          _statusRequiresRetry = true;
          _statusMessage = msg;
        });
      }
    }
  }

  Future<void> _submitCloudOtp() async {
    if (_submittingCloudOtp) return;
    final code = _cloudOtpController.text.trim();
    if (mounted) {
      setState(() {
        _submittingCloudOtp = true;
        _cloudOtpStatusIsError = false;
        _cloudOtpStatusMessage = '교사 코드(OTP) 인증 중...';
      });
    }
    try {
      final ok = await widget.manager.authenticateCloudOtp(code);
      final statusMsg = bodockSanitizeDisplayText(
        widget.manager.cloudQrStatusText,
        fallback: ok ? '교사 코드 연결이 완료되었습니다.' : '교사 코드 인증에 실패했습니다.',
      );
      if (mounted) {
        setState(() {
          _submittingCloudOtp = false;
          _cloudOtpStatusIsError = !ok;
          _cloudOtpStatusMessage = statusMsg;
          if (ok) {
            _cloudOtpController.clear();
          }
        });
      }
      if (ok) {
        await _refreshDriveFiles();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submittingCloudOtp = false;
          _cloudOtpStatusIsError = true;
          _cloudOtpStatusMessage = bodockSanitizeDisplayText(
            '교사 코드 인증 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}',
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
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_shouldIgnoreEscapeForModal()) {
              if (BodockModalOverlayRegistry.instance.isEscapeBlocked ||
                  _tbpDialogOpen) {
                BodockModalOverlayRegistry.instance.noteBlockedEscape();
              }
              return;
            }
            _handleClose();
          },
        },
        child: Focus(
        focusNode: _moduleFocusNode,
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event.logicalKey != LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          if (_shouldIgnoreEscapeForModal()) {
            if (BodockModalOverlayRegistry.instance.isEscapeBlocked ||
                _tbpDialogOpen) {
              BodockModalOverlayRegistry.instance.noteBlockedEscape();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent) {
            _handleClose();
          }
          return KeyEventResult.handled;
        },
          child: ColoredBox(
            color: BodockSurfaceTokens.bg,
            child: Column(
              children: [
                if (!kIsWeb && !widget.hideHeader) _buildHeader(displayName),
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
                            'clock' || 'clockdock' || 'timer' =>
                              _buildClockBody(),
                            'random' || 'randomdock' => _buildRandomBody(),
                            'noise' || 'noisedock' =>
                              const BodockNoiseMeterPanel(),
                            'calendar' || 'calendardock' =>
                              BodockAcademicCalendarPanel(
                                manager: widget.manager,
                                initialDate: DateTime.tryParse(
                                  widget.initialParams['nowIso']?.toString() ??
                                      '',
                                ),
                              ),
                            'memo' || 'memodock' =>
                              BodockMemoPanel(manager: widget.manager),
                            'search' || 'searchdock' =>
                              BodockSearchPanel(manager: widget.manager),
                            'video' || 'videodock' =>
                              const BodockVideoPlayerPanel(),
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

  bool _shouldIgnoreEscapeForModal() {
    if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return true;
    if (_tbpDialogOpen) return true;
    final route = ModalRoute.of(context);
    if (route != null) {
      // When hosted inside a pushed MaterialPageRoute (e.g., TaskDock/MsgDock/PenDock),
      // rootNav.canPop() is always true for the module route itself; use route.isCurrent
      // so ESC closes the module unless a modal/dialog is pushed on top of it.
      return !route.isCurrent;
    }
    final rootNav = Navigator.maybeOf(context, rootNavigator: true);
    if (rootNav != null && rootNav.canPop()) return true;
    return false;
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
    final needsLocalScaffoldMessenger =
        ScaffoldMessenger.maybeOf(context) == null;
    final materialBody = Material(
      color: BodockSurfaceTokens.surface,
      child: child,
    );
    final themed = Theme(
      data: darkTheme,
      child: needsLocalScaffoldMessenger
          ? ScaffoldMessenger(
              key: _localScaffoldMessengerKey,
              child: Scaffold(
                backgroundColor: BodockSurfaceTokens.bg,
                body: materialBody,
              ),
            )
          : materialBody,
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

  bool _isFullscreen = false;
  bool _tbpDialogOpen = false;
  final FocusNode _moduleFocusNode = FocusNode(debugLabel: 'bodock_integrated_module_focus');

  Future<void> _handleToggleFullscreen() async {
    if (!kIsWeb) return;
    final next = await bodockWebToggleFullscreen();
    if (mounted) {
      setState(() => _isFullscreen = next);
    }
  }

  Widget _buildHeader(String title) {
    final isTimetable =
        _canonicalKey == 'timetable' || _canonicalKey == 'timetabledock';
    final canMaximize = kIsWeb && bodockWebSupportsFullscreen();

    return BodockCustomTitleBar(
      title: isTimetable ? '컴시간 시간표' : title,
      leading: BodockPluginLogo(moduleId: widget.module.id, size: 22),
      isMaximized: _isFullscreen || (kIsWeb && bodockWebIsFullscreen()),
      showMaximize: canMaximize,
      onToggleMaximize:
          canMaximize ? () => unawaited(_handleToggleFullscreen()) : null,
      onClose: _handleClose,
    );
  }

  Color _subjectAccentColor(String subject) {
    if (subject.contains('국어') || subject.contains('문학')) {
      return const Color(0xFFEF4444);
    }
    if (subject.contains('수학')) return const Color(0xFF3B82F6);
    if (subject.contains('영어')) return const Color(0xFF10B981);
    if (subject.contains('과학') ||
        subject.contains('물리') ||
        subject.contains('화학') ||
        subject.contains('생물') ||
        subject.contains('지구')) {
      return const Color(0xFF8B5CF6);
    }
    if (subject.contains('사회') ||
        subject.contains('역사') ||
        subject.contains('도덕') ||
        subject.contains('지리')) {
      return const Color(0xFFF59E0B);
    }
    if (subject.contains('체육') || subject.contains('스포츠')) {
      return const Color(0xFF06B6D4);
    }
    if (subject.contains('음악')) return const Color(0xFFEC4899);
    if (subject.contains('미술')) return const Color(0xFFF97316);
    if (subject.contains('정보') ||
        subject.contains('컴퓨터') ||
        subject.contains('기술')) {
      return const Color(0xFF14B8A6);
    }
    return BodockSurfaceTokens.accent;
  }

  Map<int, BodockPeriodSlot> _periodSlotMap({int periodCount = 8}) {
    final slots = BodockBellScheduleCalculator.generatePeriodRanges(
      _effectiveTimeSettings,
      periodCount: periodCount,
    );
    return <int, BodockPeriodSlot>{
      for (final slot in slots)
        if (slot.isClassPeriod) slot.period: slot,
    };
  }

  Future<void> _openTimeSettingsDialog() async {
    final saved = await showDialog<BodockTimeSettings>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _BodockTimeSettingsDialog(
        initial: _effectiveTimeSettings,
      ),
    );

    if (saved == null || !mounted) return;
    await widget.manager.saveTimeSettings(saved.toJson());
    if (!mounted) return;
    setState(() {});
    _resolveScaffoldMessenger()
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('교시 시정표를 저장했습니다.'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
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

    final now = DateTime.tryParse(
          widget.initialParams['nowIso']?.toString() ?? '',
        ) ??
        DateTime.now();
    final isWeekend =
        now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;
    final timeSettings = _effectiveTimeSettings;
    final livePeriod = BodockBellScheduleCalculator.evaluateNow(
      now,
      timeSettings,
      periodCount: rawPeriods.length > 7 ? rawPeriods.length.clamp(7, 10) : 7,
    );
    final nextClass = BodockBellScheduleCalculator.computeNextClass(
      now: now,
      todayPeriods: rawPeriods,
      settings: timeSettings,
    );
    final periodSlots = _periodSlotMap(periodCount: 8);

    final currentPeriod = livePeriod.isClassActive ? livePeriod.period : -1;

    final ttErrorRaw = _extractTimetableErrorMessage(tt);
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
        // Live period & remaining time banner (Boardest parity)
        Container(
          key: const Key('bodock_timetable_live_banner'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: livePeriod.isClassActive
                  ? BodockSurfaceTokens.accent.withValues(alpha: 0.45)
                  : BodockSurfaceTokens.outline,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        livePeriod.isClassActive
                            ? Icons.play_circle_filled_rounded
                            : Icons.schedule_rounded,
                        size: 18,
                        color: BodockSurfaceTokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        livePeriod.currentSlot != null
                            ? '${livePeriod.label} · ${livePeriod.currentSlot!.startText}~${livePeriod.currentSlot!.endText}'
                            : livePeriod.label,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: BodockSurfaceTokens.outline),
                    ),
                    child: Text(
                      livePeriod.remainingSeconds > 0
                          ? '남은 시간 ${livePeriod.remainingLabel}'
                          : (livePeriod.nextSlot != null
                              ? '다음 ${livePeriod.nextSlot!.label} ${livePeriod.nextSlot!.startText}'
                              : '일과 대기'),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: livePeriod.progress.clamp(0.0, 1.0),
                  minHeight: 5,
                  backgroundColor: BodockSurfaceTokens.surfaceAlt,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    BodockSurfaceTokens.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (nextClass != null && !showTtFallback) ...[
          const SizedBox(height: 12),
          Container(
            key: const Key('bodock_timetable_next_class_card'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: BodockSurfaceTokens.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: BodockSurfaceTokens.accent.withValues(alpha: 0.35),
              ),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        '다음 수업',
                        style: TextStyle(
                          color: BodockSurfaceTokens.accent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${nextClass.period}교시 ${nextClass.subject}'
                      '${nextClass.teacher.isNotEmpty ? ' · ${nextClass.teacher}' : ''}',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${nextClass.startText}~${nextClass.endText}',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      key: const Key('bodock_timetable_next_class_countdown'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.surfaceAlt,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: BodockSurfaceTokens.outline),
                      ),
                      child: Text(
                        '${nextClass.minutesUntilStart}분 후',
                        style: const TextStyle(
                          color: BodockSurfaceTokens.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (isDedicated) ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: BodockSurfaceTokens.surfaceAlt,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: BodockSurfaceTokens.accent.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.meeting_room_rounded,
                      color: BodockSurfaceTokens.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '전용실 모드 · $roomLabel',
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: BodockSurfaceTokens.accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color:
                              BodockSurfaceTokens.accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Text(
                        currentPeriod >= 1
                            ? '현재 $currentPeriod교시 입실'
                            : livePeriod.label,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  currentPeriod >= 1
                      ? (_indexPeriodsByNumber(rawPeriods).containsKey(currentPeriod)
                          ? '현재 입실 반: ${_formatPeriodRow(_indexPeriodsByNumber(rawPeriods)[currentPeriod], currentPeriod)}'
                          : '현재 $currentPeriod교시 배정 학급 정보를 동기화하는 중입니다.')
                      : '현재 정규 수업 시간이 아닙니다 (${livePeriod.label}).',
                  style: const TextStyle(
                    color: BodockSurfaceTokens.textPrimary,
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
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: BodockSurfaceTokens.outline),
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
                            '${_timetableWeeklyView ? "주간 시간표" : (isWeekend ? "오늘 시간표 (주말)" : "오늘 시간표")}',
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        height: 44,
                        child: ChoiceChip(
                          key: const Key('bodock_timetable_weekly_tab'),
                          label: const Text('주간'),
                          selected: _timetableWeeklyView,
                          onSelected: (_) =>
                              setState(() => _timetableWeeklyView = true),
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: ChoiceChip(
                          key: const Key('bodock_timetable_daily_tab'),
                          label: const Text('일간'),
                          selected: !_timetableWeeklyView,
                          onSelected: (_) =>
                              setState(() => _timetableWeeklyView = false),
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('bodock_timetable_settings_button'),
                        onPressed: _openTimeSettingsDialog,
                        style: TextButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.textPrimary,
                          minimumSize: const Size(0, 44),
                        ),
                        icon: const Icon(Icons.tune_rounded, size: 16),
                        label: const Text('시정표'),
                      ),
                      TextButton.icon(
                        key: const Key('bodock_timetable_refresh_button'),
                        onPressed:
                            _schoolDataLoading ? null : _refreshSchoolData,
                        style: TextButton.styleFrom(
                          foregroundColor: BodockSurfaceTokens.accent,
                          minimumSize: const Size(0, 44),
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
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (tt?['origin'] != null &&
                        tt!['origin'].toString().trim().isNotEmpty)
                      Builder(
                        builder: (_) {
                          final origin = tt['origin'].toString().toLowerCase();
                          final proxyStatus =
                              tt['comciganProxyStatus']?.toString() ??
                                  widget.manager.comciganProxyStatus;
                          final proxyHttp =
                              (tt['comciganProxyHttpStatus'] as num?)?.toInt() ??
                                  widget.manager.comciganProxyLastHttpStatus;
                          final isComciganDownOnNeis =
                              origin == 'neis' &&
                              proxyStatus != 'unknown' &&
                              proxyStatus != 'ok';
                          final badgeText = (tt['fallback'] == true ||
                                  tt['degraded'] == true)
                              ? '오프라인 캐시'
                              : isComciganDownOnNeis
                                  ? '컴시간 서버 응답 없음(HTTP ${proxyHttp ?? 404}) — NEIS 데이터로 표시 중'
                                  : switch (origin) {
                                      'comcigan' => '컴시간 연동',
                                      'neis' => 'NEIS 연동',
                                      _ => '오프라인 캐시',
                                    };
                          return Container(
                            key: isComciganDownOnNeis
                                ? const Key('bodock_timetable_comcigan_degraded_badge')
                                : null,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isComciganDownOnNeis
                                  ? BodockSurfaceTokens.warning.withValues(alpha: 0.16)
                                  : BodockSurfaceTokens.accentSoft,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isComciganDownOnNeis
                                    ? BodockSurfaceTokens.warning.withValues(alpha: 0.6)
                                    : BodockSurfaceTokens.outline,
                              ),
                            ),
                            child: Text(
                              badgeText,
                              style: TextStyle(
                                color: isComciganDownOnNeis
                                    ? BodockSurfaceTokens.warning
                                    : BodockSurfaceTokens.accent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ],
              if (_timetableWeeklyView) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const Key('bodock_timetable_prev_week'),
                          tooltip: '이전 주',
                          onPressed: () => _selectTimetableWeekOffset(
                            _timetableWeekOffset - 1,
                          ),
                          icon: const Icon(Icons.chevron_left_rounded, size: 20),
                          style: IconButton.styleFrom(
                            fixedSize: const Size(36, 36),
                            minimumSize: const Size(36, 36),
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                            backgroundColor: BodockSurfaceTokens.surfaceAlt,
                            foregroundColor: BodockSurfaceTokens.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: _timetableWeekOffset == 0
                                  ? BodockSurfaceTokens.accentSoft
                                  : BodockSurfaceTokens.surfaceAlt,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _timetableWeekOffset == 0
                                    ? BodockSurfaceTokens.accent
                                        .withValues(alpha: 0.45)
                                    : BodockSurfaceTokens.outline,
                              ),
                            ),
                            child: Text(
                              _timetableWeekLabel(now, _timetableWeekOffset),
                              key: const Key('bodock_timetable_week_label'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _timetableWeekOffset == 0
                                    ? BodockSurfaceTokens.accent
                                    : BodockSurfaceTokens.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          key: const Key('bodock_timetable_next_week'),
                          tooltip: '다음 주',
                          onPressed: () => _selectTimetableWeekOffset(
                            _timetableWeekOffset + 1,
                          ),
                          icon: const Icon(Icons.chevron_right_rounded, size: 20),
                          style: IconButton.styleFrom(
                            fixedSize: const Size(36, 36),
                            minimumSize: const Size(36, 36),
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                            backgroundColor: BodockSurfaceTokens.surfaceAlt,
                            foregroundColor: BodockSurfaceTokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    if (_timetableWeekOffset != 0)
                      OutlinedButton.icon(
                        key: const Key('bodock_timetable_this_week_button'),
                        onPressed: () => _selectTimetableWeekOffset(0),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 0,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          foregroundColor: BodockSurfaceTokens.accent,
                          side: BorderSide(
                            color: BodockSurfaceTokens.accent
                                .withValues(alpha: 0.5),
                          ),
                        ),
                        icon: const Icon(Icons.today_rounded, size: 15),
                        label: const Text('이번 주'),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              if (_timetableWeeklyView)
                _buildWeeklyTimetableGrid(
                  tt: _timetableWeekOffset == 0
                      ? tt
                      : _extraTimetablesByWeekOffset[_timetableWeekOffset],
                  todayPeriods: _timetableWeekOffset == 0
                      ? rawPeriods
                      : const <dynamic>[],
                  currentWeekday:
                      _timetableWeekOffset == 0 ? now.weekday : -1,
                  currentPeriod:
                      _timetableWeekOffset == 0 ? currentPeriod : -1,
                  periodSlots: periodSlots,
                  isLoading: _schoolDataLoading || _loadingOffsetTimetable,
                  weekMonday: _mondayOfWeek(now)
                      .add(Duration(days: _timetableWeekOffset * 7)),
                )
              else if (_schoolDataLoading && rawPeriods.isEmpty)
                _buildTimetableLoadingState()
              else if (rawPeriods.isEmpty)
                _buildTimetableEmptyState(
                  isWeekly: false,
                  errorMessage: ttErrorRaw,
                )
              else
                Builder(
                  builder: (_) {
                    final indexedDaily = _indexPeriodsByNumber(rawPeriods);
                    final maxDailyPeriod = indexedDaily.keys.isEmpty
                        ? rawPeriods.length
                        : indexedDaily.keys.reduce((a, b) => a > b ? a : b).clamp(1, 10);
                    return Column(
                      key: const Key('bodock_timetable_daily_list'),
                      children: [
                        for (var periodNo = 1; periodNo <= maxDailyPeriod; periodNo++)
                          Builder(
                            builder: (_) {
                              final rawEntry = indexedDaily[periodNo];
                              final cell = _extractTimetableCell(rawEntry);
                              final isCurrent =
                                  livePeriod.isClassActive && periodNo == currentPeriod;
                              final accent = cell.isFree
                                  ? BodockSurfaceTokens.outline
                                  : _subjectAccentColor(cell.subject);
                              final slot = periodSlots[periodNo];
                              return Container(
                                key: Key('bodock_timetable_daily_row_$periodNo'),
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? BodockSurfaceTokens.accentSoft
                                      : (cell.isFree
                                          ? BodockSurfaceTokens.surface
                                          : BodockSurfaceTokens.surfaceAlt),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isCurrent
                                        ? BodockSurfaceTokens.accent
                                        : BodockSurfaceTokens.outline,
                                    width: isCurrent ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 4,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: isCurrent
                                            ? BodockSurfaceTokens.accent
                                            : accent,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    CircleAvatar(
                                      radius: 15,
                                      backgroundColor: isCurrent
                                          ? BodockSurfaceTokens.accent
                                          : BodockSurfaceTokens.outline,
                                      child: Text(
                                        '$periodNo',
                                        style: TextStyle(
                                          color: isCurrent
                                              ? BodockSurfaceTokens.onAccent
                                              : BodockSurfaceTokens.textPrimary,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  cell.isFree
                                                      ? '$periodNo교시 공강'
                                                      : cell.subject,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: cell.isFree
                                                        ? BodockSurfaceTokens.textSecondary
                                                        : BodockSurfaceTokens.textPrimary,
                                                    fontSize: 14.5,
                                                    fontWeight: cell.isFree
                                                        ? FontWeight.w600
                                                        : FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                              if (!cell.isFree && cell.teacher.isNotEmpty) ...[
                                                const SizedBox(width: 8),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: BodockSurfaceTokens.surface,
                                                    borderRadius: BorderRadius.circular(999),
                                                    border: Border.all(
                                                      color: BodockSurfaceTokens.outline,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    cell.teacher,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: BodockSurfaceTokens.textSecondary,
                                                      fontSize: 11.5,
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                              if (!cell.isFree && cell.room.isNotEmpty) ...[
                                                const SizedBox(width: 6),
                                                Text(
                                                  cell.room,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    color: BodockSurfaceTokens.textSecondary,
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          if (slot != null) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              '${slot.startText} ~ ${slot.endText}',
                                              style: const TextStyle(
                                                color: BodockSurfaceTokens.textSecondary,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (isCurrent)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: BodockSurfaceTokens.accent
                                              .withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          livePeriod.remainingSeconds > 0
                                              ? '진행 중 · ${livePeriod.remainingLabel}'
                                              : '진행 중',
                                          style: const TextStyle(
                                            color: BodockSurfaceTokens.accent,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
        if (isDedicated) ...[
          const SizedBox(height: 16),
          _buildDedicatedRoomNoticesCard(title: '전용실 공지 · 알림 수신'),
        ],
      ],
    );
  }

  /// Indexes a raw period list by explicit `period` / `PERIO` number (1-based)
  /// so free periods (`공강`) never shift subsequent classes upward.
  Map<int, dynamic> _indexPeriodsByNumber(List<dynamic> list) {
    final result = <int, dynamic>{};
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      int? explicitPeriod;
      if (item is Map) {
        final rawP = item['period'] ?? item['PERIO'] ?? item['periodNo'];
        if (rawP is num) {
          explicitPeriod = rawP.toInt();
        } else if (rawP != null) {
          explicitPeriod = int.tryParse(rawP.toString().trim());
        }
      }
      final slot = (explicitPeriod != null && explicitPeriod >= 1 && explicitPeriod <= 12)
          ? explicitPeriod
          : (i + 1);
      result.putIfAbsent(slot, () => item);
    }
    return result;
  }

  ({String subject, String teacher, String room, bool isFree}) _extractTimetableCell(
    dynamic raw,
  ) {
    if (raw == null) {
      return (subject: '', teacher: '', room: '', isFree: true);
    }
    if (raw is Map) {
      final subj = bodockSanitizeDisplayText(
        (raw['subject'] ??
                raw['ITRT_CNTNT'] ??
                raw['name'] ??
                raw['title'] ??
                '')
            .toString(),
        fallback: '',
      ).trim();
      final teacher = bodockSanitizeDisplayText(
        (raw['teacher'] ?? raw['teacherName'] ?? '').toString(),
        fallback: '',
      ).trim();
      final room = bodockSanitizeDisplayText(
        (raw['classroom'] ?? raw['room'] ?? raw['className'] ?? raw['classLabel'] ?? '')
            .toString(),
        fallback: '',
      ).trim();
      if (subj.isEmpty || subj == '-' || subj == '공강') {
        return (subject: '', teacher: '', room: '', isFree: true);
      }
      return (subject: subj, teacher: teacher, room: room, isFree: false);
    }
    final s = bodockSanitizeDisplayText(raw.toString(), fallback: '').trim();
    if (s.isEmpty || s == '-' || s == '공강') {
      return (subject: '', teacher: '', room: '', isFree: true);
    }
    return (subject: s, teacher: '', room: '', isFree: false);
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

  String _classifyCloudFile(Map<String, dynamic> file) {
    final name = (file['name'] ?? '').toString().toLowerCase();
    final mime = (file['mimeType'] ?? '').toString().toLowerCase();
    if (name.endsWith('.pdf') || mime.contains('pdf')) return 'pdf';
    if (name.endsWith('.tbp') || name.contains('교과서')) return 'tbp';
    if (name.endsWith('.ppt') ||
        name.endsWith('.pptx') ||
        mime.contains('presentation')) {
      return 'ppt';
    }
    if (name.endsWith('.hwp') || name.endsWith('.hwpx')) return 'hwp';
    if (name.endsWith('.pen') ||
        name.endsWith('.bstpen') ||
        name.endsWith('.iwb')) {
      return 'pen';
    }
    return 'other';
  }

  (IconData, Color, String) _cloudFileMeta(String category) {
    return switch (category) {
      'pdf' => (Icons.picture_as_pdf_rounded, const Color(0xFFEF4444), 'PDF'),
      'tbp' => (Icons.menu_book_rounded, const Color(0xFF3B82F6), 'TBP'),
      'ppt' => (Icons.slideshow_rounded, const Color(0xFFF97316), 'PPT'),
      'hwp' => (Icons.description_rounded, const Color(0xFF0EA5E9), 'HWP'),
      'pen' => (Icons.draw_rounded, const Color(0xFF10B981), '판서'),
      _ => (Icons.insert_drive_file_outlined, BodockSurfaceTokens.accent, '파일'),
    };
  }

  Widget _buildCloudBody() {
    final email = widget.manager.teacherEmail.isNotEmpty
        ? widget.manager.teacherEmail
        : (widget.manager.cloudTeacherEmail ?? '');
    final isConnected = _isDriveConnected;

    const categories = <(String, String)>[
      ('all', '전체'),
      ('pdf', 'PDF'),
      ('tbp', '교과서'),
      ('ppt', 'PPT'),
      ('hwp', '한글'),
      ('pen', '판서'),
      ('other', '기타'),
    ];

    final q = _cloudSearchQuery.trim().toLowerCase();
    final visibleSourceFiles = isConnected
        ? _driveFiles
        : _driveFiles.where(_isLocalSavedTbpEntry).toList();
    final filteredFiles = visibleSourceFiles.where((f) {
      final cat = _classifyCloudFile(f);
      if (_cloudCategory != 'all' && cat != _cloudCategory) return false;
      if (q.isEmpty) return true;
      final name = (f['name'] ?? '').toString().toLowerCase();
      final mime = (f['mimeType'] ?? '').toString().toLowerCase();
      return name.contains(q) || mime.contains(q);
    }).toList();

    filteredFiles.sort((a, b) {
      if (_cloudSortByType) {
        final cmp = _classifyCloudFile(a).compareTo(_classifyCloudFile(b));
        if (cmp != 0) return cmp;
      }
      final nameA = (a['name'] ?? '').toString().toLowerCase();
      final nameB = (b['name'] ?? '').toString().toLowerCase();
      return nameA.compareTo(nameB);
    });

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
                      await _handleCloudRetry();
                    }
                  },
            style: FilledButton.styleFrom(
              backgroundColor: BodockSurfaceTokens.accent,
              foregroundColor: BodockSurfaceTokens.onAccent,
              minimumSize: const Size(0, 44),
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
                          ? (email.isNotEmpty
                              ? (_driveIsFallback
                                  ? '연결된 계정: $email (Drive 조회 오류 · 오프라인 폴백)'
                                  : '연결된 실제 계정: $email (appDataFolder 활성)')
                              : '교사 코드(OTP)로 클라우드가 연결되었습니다.')
                          : 'Google 계정 로그인 또는 교사 코드(OTP)로 Google Drive와 연동할 수 있습니다.',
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
                    onRetry: _handleCloudRetry,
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
          title: '교사 코드(OTP) 연동',
          child: Column(
            key: const Key('bodock_cloud_otp_card'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '승인된 6자리 교사 OTP 코드를 입력하면 Google Drive 교안 폴더를 바로 연결합니다.',
                style: TextStyle(
                  color: BodockSurfaceTokens.textSecondary,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('bodock_cloud_otp_input'),
                      controller: _cloudOtpController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      onSubmitted: (_) => _submitCloudOtp(),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 2,
                      ),
                      decoration: const InputDecoration(
                        isDense: true,
                        counterText: '',
                        hintText: '6자리 숫자 코드 (예: 123456)',
                        prefixIcon: Icon(
                          Icons.pin_outlined,
                          size: 18,
                          color: BodockSurfaceTokens.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 44,
                    child: FilledButton.icon(
                      key: const Key('bodock_cloud_otp_connect_button'),
                      onPressed: _submittingCloudOtp ? null : _submitCloudOtp,
                      style: FilledButton.styleFrom(
                        backgroundColor: BodockSurfaceTokens.accent,
                        foregroundColor: BodockSurfaceTokens.onAccent,
                      ),
                      icon: const Icon(Icons.link_rounded, size: 16),
                      label: Text(_submittingCloudOtp ? '연결 중...' : '연결'),
                    ),
                  ),
                ],
              ),
              if (_cloudOtpStatusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _cloudOtpStatusMessage!,
                  key: const Key('bodock_cloud_otp_status'),
                  style: TextStyle(
                    color: _cloudOtpStatusIsError
                        ? BodockSurfaceTokens.danger
                        : BodockSurfaceTokens.success,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildLightCard(
          title: '내 드라이브 · appDataFolder 파일',
          trailing: TextButton.icon(
            key: const Key('bodock_cloud_sort_toggle'),
            onPressed: () =>
                setState(() => _cloudSortByType = !_cloudSortByType),
            style: TextButton.styleFrom(
              foregroundColor: BodockSurfaceTokens.accent,
              minimumSize: const Size(0, 44),
            ),
            icon: const Icon(Icons.sort_rounded, size: 16),
            label: Text(_cloudSortByType ? '유형순' : '이름순'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('bodock_cloud_search_input'),
                controller: _cloudSearchController,
                onChanged: (v) => setState(() => _cloudSearchQuery = v),
                style: const TextStyle(
                  color: BodockSurfaceTokens.textPrimary,
                  fontSize: 13.5,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '파일명 또는 문서 유형 검색 (예: 수업자료, pdf)',
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: BodockSurfaceTokens.textSecondary,
                  ),
                  suffixIcon: _cloudSearchQuery.isNotEmpty
                      ? IconButton(
                          tooltip: '검색어 지우기',
                          onPressed: () {
                            _cloudSearchController.clear();
                            setState(() => _cloudSearchQuery = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 16),
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (catId, label) in categories)
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        key: Key('bodock_cloud_cat_$catId'),
                        label: Text(label),
                        selected: _cloudCategory == catId,
                        onSelected: (_) =>
                            setState(() => _cloudCategory = catId),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      key: const Key('bodock_cloud_add_tbp_button'),
                      onPressed: _showAddTbpLinkDialog,
                      icon: const Icon(Icons.add_link_rounded, size: 17),
                      label: const Text('TBP 링크 추가'),
                    ),
                    if (!kIsWeb &&
                        BodockTbpViewerDialog.debugForceWebTbpBlock != true)
                      OutlinedButton.icon(
                        key: const Key('bodock_cloud_create_tbp_package_button'),
                        onPressed: _showCreateTbpPackageDialog,
                        icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                        label: const Text('TBP 패키지 생성'),
                      ),
                    OutlinedButton.icon(
                      key: const Key('bodock_cloud_upload_button'),
                      onPressed: _loading
                          ? null
                          : () => _uploadDriveFile(isConnected: isConnected),
                      icon: const Icon(Icons.upload_file_rounded, size: 17),
                      label: const Text('파일 업로드'),
                    ),
                    if (isConnected)
                      OutlinedButton.icon(
                        key: const Key('bodock_cloud_sync_button'),
                        onPressed: _loading ? null : _refreshDriveFiles,
                        icon: const Icon(Icons.sync_rounded, size: 16),
                        label: const Text('동기화'),
                      ),
                  ],
                ),
              ),
              if (_loading && _driveFiles.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 10),
                        Text(
                          '클라우드 파일 목록을 불러오는 중입니다…',
                          style: TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (visibleSourceFiles.isEmpty)
                Padding(
                  key: const Key('bodock_cloud_empty_state'),
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.folder_off_outlined,
                        size: 34,
                        color: BodockSurfaceTokens.textSecondary,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isConnected
                            ? '저장된 클라우드 파일이 없습니다.'
                            : 'Google 계정 연결이 필요합니다.',
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isConnected
                            ? '표시할 파일이 없습니다. 동기화 버튼을 누르거나 TBP 링크 추가로 교과서를 등록해 주세요.'
                            : '연결 후 동기화할 수 있습니다. 상단의 Google 계정 로그인 또는 교사 코드(OTP)로 연동하거나, TBP 링크 추가로 교과서를 등록해 주세요.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                )
              else if (filteredFiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.search_off_rounded,
                        size: 32,
                        color: BodockSurfaceTokens.textSecondary,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '조건에 맞는 파일이 없습니다.',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () {
                          _cloudSearchController.clear();
                          setState(() {
                            _cloudSearchQuery = '';
                            _cloudCategory = 'all';
                          });
                        },
                        icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                        label: const Text('필터 초기화'),
                      ),
                    ],
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_driveIsFallback || (_driveErrorMessage != null && _driveErrorMessage!.isNotEmpty && !(_statusMessage != null && (_statusRequiresRetry || bodockLooksLikeRawJson(_statusMessage)))))
                      Container(
                        key: const Key('bodock_cloud_fallback_banner'),
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.warning
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: BodockSurfaceTokens.warning
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.cloud_off_rounded,
                              size: 18,
                              color: BodockSurfaceTokens.warning,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        key: const Key(
                                          'bodock_cloud_offline_sample_badge',
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: BodockSurfaceTokens.warning
                                              .withValues(alpha: 0.2),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          _driveIsFallback ? '샘플(오프라인)' : '동기화 오류',
                                          style: TextStyle(
                                            color: BodockSurfaceTokens.warning,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      const Flexible(
                                        child: Text(
                                          '실제 Google Drive 목록을 불러오지 못했습니다',
                                          style: TextStyle(
                                            color:
                                                BodockSurfaceTokens.textPrimary,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_driveErrorMessage != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      _driveErrorMessage!,
                                      style: const TextStyle(
                                        color:
                                            BodockSurfaceTokens.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              key: const Key('bodock_cloud_retry_button'),
                              onPressed: _loading ? null : _handleCloudRetry,
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: const Text('다시 시도'),
                            ),
                          ],
                        ),
                      ),
                    for (final f in filteredFiles)
                      Builder(
                        builder: (_) {
                          final cat = _classifyCloudFile(f);
                          final (icon, color, badge) = _cloudFileMeta(cat);
                          final fileName = bodockSanitizeDisplayText(
                            f['name']?.toString(),
                            fallback: '이름 없는 파일',
                          );
                          final mime = bodockSanitizeDisplayText(
                            f['mimeType']?.toString(),
                            fallback: 'appDataFolder',
                          );
                          final fileId = (f['id']?.toString() ?? fileName);
                          final tbpUrl = (f['tbpUrl'] ??
                                  f['url'] ??
                                  f['webViewLink'] ??
                                  '')
                              .toString()
                              .trim();
                          return InkWell(
                            key: Key('bodock_cloud_file_row_$fileId'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _openCloudFileRow(
                              file: f,
                              title: fileName,
                              category: cat,
                              tbpUrl: tbpUrl,
                            ),
                            child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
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
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: color.withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Icon(icon, color: color, size: 20),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        fileName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color:
                                              BodockSurfaceTokens.textPrimary,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        mime,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: BodockSurfaceTokens
                                              .textSecondary,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    badge,
                                    style: TextStyle(
                                      color: color,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                if (cat == 'tbp') ...[
                                  const SizedBox(width: 4),
                                  IconButton(
                                    key: Key('bodock_tbp_edit_button_$fileId'),
                                    tooltip: 'TBP 링크 수정',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    onPressed: () => _showEditTbpLinkDialog(f),
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                  IconButton(
                                    key: Key(
                                      'bodock_tbp_delete_button_$fileId',
                                    ),
                                    tooltip: 'TBP 링크 삭제',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    onPressed: () => _confirmDeleteTbpLink(f),
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                    ),
                                  ),
                                ] else ...[
                                  const SizedBox(width: 4),
                                  IconButton(
                                    key: Key(
                                      'bodock_cloud_file_download_button_$fileId',
                                    ),
                                    tooltip: '다운로드',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    onPressed: () => _downloadDriveFile(
                                      file: f,
                                      fileName: fileName,
                                      isConnected: isConnected,
                                    ),
                                    icon: const Icon(Icons.download_rounded),
                                  ),
                                  IconButton(
                                    key: Key(
                                      'bodock_cloud_file_rename_button_$fileId',
                                    ),
                                    tooltip: '이름 변경',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    onPressed: () => _showRenameDriveFileDialog(
                                      file: f,
                                      currentName: fileName,
                                      isConnected: isConnected,
                                    ),
                                    icon: const Icon(
                                      Icons.drive_file_rename_outline_rounded,
                                    ),
                                  ),
                                  IconButton(
                                    key: Key(
                                      'bodock_cloud_file_delete_button_$fileId',
                                    ),
                                    tooltip: '파일 삭제',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    onPressed: () => _confirmDeleteDriveFile(
                                      file: f,
                                      fileName: fileName,
                                      isConnected: isConnected,
                                    ),
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          );
                        },
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showAddTbpLinkDialog() => _showTbpLinkFormDialog();

  Future<void> _showCreateTbpPackageDialog() async {
    final created = await showDialog<BodockTbpCreateResult>(
      context: context,
      builder: (_) => const BodockTbpCreatorDialog(),
    );
    if (created == null || !mounted) return;
    final res = await widget.manager.syscalls.ipcCall(
      'sys-cloud',
      'saveTbpLink',
      <String, dynamic>{
        'title': created.title,
        'url': created.webUrl,
        'localPath': created.primaryPath,
        'pageTurnMode': created.pageTurnMode,
      },
    );
    if (!mounted) return;
    final ok = res is Map && res['ok'] == true;
    if (ok) {
      await _refreshDriveFiles();
      _showCloudSnackBar('TBP 패키지 "${created.title}" 생성 완료');
    } else {
      _showCloudSnackBar('TBP 패키지 등록에 실패했습니다.');
    }
  }

  Future<void> _showEditTbpLinkDialog(Map<String, dynamic> file) {
    final rawName = (file['name'] ?? '').toString().trim();
    final initialTitle = rawName.toLowerCase().endsWith('.tbp')
        ? rawName.substring(0, rawName.length - 4)
        : rawName;
    final initialUrl =
        (file['tbpUrl'] ?? file['url'] ?? file['webViewLink'] ?? '')
            .toString()
            .trim();
    return _showTbpLinkFormDialog(
      editingId: (file['id'] ?? '').toString().trim(),
      initialTitle: initialTitle,
      initialUrl: initialUrl,
    );
  }

  Future<void> _showTbpLinkFormDialog({
    String? editingId,
    String initialTitle = '',
    String initialUrl = '',
  }) async {
    final isEdit = editingId != null && editingId.isNotEmpty;
    final result = await showDialog<({String title, String url})>(
      context: context,
      builder: (ctx) => _BodockTbpLinkFormDialog(
        isEdit: isEdit,
        initialTitle: initialTitle,
        initialUrl: initialUrl,
      ),
    );
    if (result == null || !mounted) return;
    final trimmedTitle = result.title;
    final trimmedUrl = result.url;
    if (!BodockTbpLink.isValidTbpUrl(trimmedUrl)) {
      _showCloudSnackBar('유효한 http(s) TBP 링크를 입력해 주세요.');
      return;
    }
    final res = await widget.manager.syscalls.ipcCall(
      'sys-cloud',
      isEdit ? 'updateTbpLink' : 'saveTbpLink',
      <String, dynamic>{
        if (isEdit) 'id': editingId,
        'title': trimmedTitle,
        'url': trimmedUrl,
      },
    );
    if (!mounted) return;
    if (res is Map && res['ok'] == true && res['file'] is Map) {
      final entry = Map<String, dynamic>.from(res['file'] as Map);
      setState(() {
        _loading = false;
        if (isEdit) {
          final idx = _driveFiles.indexWhere(
            (f) => (f['id'] ?? '').toString().trim() == editingId,
          );
          if (idx >= 0) {
            _driveFiles = <Map<String, dynamic>>[
              ..._driveFiles.sublist(0, idx),
              entry,
              ..._driveFiles.sublist(idx + 1),
            ];
          } else {
            _driveFiles = <Map<String, dynamic>>[entry, ..._driveFiles];
          }
        } else {
          _driveFiles = <Map<String, dynamic>>[entry, ..._driveFiles];
        }
      });
    } else if (res is Map && res['error'] != null) {
      setState(() => _loading = false);
      _showCloudSnackBar(res['error'].toString());
    } else {
      setState(() => _loading = false);
      _showCloudSnackBar('TBP 링크 저장에 실패했습니다. 다시 시도해 주세요.');
    }
  }

  Future<void> _confirmDeleteTbpLink(Map<String, dynamic> file) async {
    final id = (file['id'] ?? '').toString().trim();
    final name = (file['name'] ?? '스마트 교과서').toString().trim();
    if (id.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('bodock_delete_tbp_dialog'),
        title: const Text('TBP 링크 삭제'),
        content: Text('"$name" 항목을 목록에서 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('bodock_tbp_confirm_delete_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final res = await widget.manager.syscalls.ipcCall(
      'sys-cloud',
      'deleteTbpLink',
      <String, dynamic>{'id': id},
    );
    if (!mounted) return;
    if (res is Map && res['ok'] == true) {
      setState(() {
        _driveFiles = _driveFiles
            .where((f) => (f['id'] ?? '').toString().trim() != id)
            .toList(growable: false);
      });
    }
  }

  bool get _isWebCloudFileOps =>
      kIsWeb || BodockIntegratedModuleView.debugForceWebCloudFileOps == true;

  ScaffoldMessengerState? _resolveScaffoldMessenger() {
    return ScaffoldMessenger.maybeOf(context) ??
        _localScaffoldMessengerKey.currentState;
  }

  void _showCloudSnackBar(String message) {
    if (!mounted) return;
    _resolveScaffoldMessenger()
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ),
      );
  }

  static String _guessMimeTypeForUpload(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.json') ||
        lower.endsWith('.pen') ||
        lower.endsWith('.bstpen')) {
      return 'application/json';
    }
    if (lower.endsWith('.ppt') || lower.endsWith('.pptx')) {
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    }
    if (lower.endsWith('.doc') || lower.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (lower.endsWith('.xls') || lower.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (lower.endsWith('.hwp') || lower.endsWith('.hwpx')) {
      return 'application/x-hwp';
    }
    return 'application/octet-stream';
  }

  Future<void> _downloadDriveFile({
    required Map<String, dynamic> file,
    required String fileName,
    required bool isConnected,
  }) async {
    final fileId = (file['id'] ?? '').toString().trim();
    final webViewLink =
        (file['webViewLink'] ?? file['url'] ?? '').toString().trim();

    if (_isWebCloudFileOps) {
      if (BodockTbpLink.isValidTbpUrl(webViewLink)) {
        final opened = kIsWeb
            ? bodockWebOpenExternalUrl(webViewLink)
            : await widget.manager.openExternalUrl(webViewLink);
        _showCloudSnackBar(
          opened
              ? '웹 환경에서는 외부 링크로 열기를 안내합니다.'
              : '외부 링크를 열 수 없습니다. 주소를 직접 열어 주세요: $webViewLink',
        );
      } else {
        _showCloudSnackBar(
          '웹 환경에서는 직접 다운로드를 지원하지 않습니다. 데스크탑 앱을 이용해 주세요.',
        );
      }
      return;
    }

    if (!isConnected) {
      _showCloudSnackBar('Google Drive 연결 후 파일을 다운로드할 수 있습니다.');
      return;
    }
    if (fileId.isEmpty) {
      _showCloudSnackBar('다운로드할 파일 ID가 없습니다.');
      return;
    }

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-drive',
        'downloadFile',
        <String, dynamic>{
          'fileId': fileId,
          'id': fileId,
          'fileName': fileName,
          'name': fileName,
        },
      );
      if (!mounted) return;
      if (res is Map && res['ok'] == true) {
        final localPath =
            (res['localPath'] ?? res['path'] ?? '').toString().trim();
        if (localPath.isNotEmpty) {
          final opened = await widget.manager.openNativeFile(localPath);
          _showCloudSnackBar(
            opened
                ? '다운로드 완료 및 열기: $localPath'
                : '임시 폴더에 저장했습니다: $localPath',
          );
        } else {
          _showCloudSnackBar('다운로드 완료: $fileName');
        }
      } else {
        final msg = bodockSanitizeDisplayText(
          res is Map ? res['error']?.toString() : null,
          fallback: '파일 다운로드에 실패했습니다.',
        );
        _showCloudSnackBar(msg);
      }
    } catch (e) {
      _showCloudSnackBar(
        bodockSanitizeDisplayText(
          '파일 다운로드 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}',
          fallback: '파일 다운로드에 실패했습니다.',
        ),
      );
    }
  }

  Future<void> _uploadDriveFile({required bool isConnected}) async {
    if (_isWebCloudFileOps) {
      _showCloudSnackBar(
        '웹 환경에서는 로컬 파일 업로드를 지원하지 않습니다. 데스크탑 앱을 이용해 주세요.',
      );
      return;
    }
    if (!isConnected) {
      _showCloudSnackBar('Google Drive 연결 후 파일을 업로드할 수 있습니다.');
      return;
    }

    BodockPickedFile? picked;
    if (widget.onPickLocalFile != null) {
      picked = await widget.onPickLocalFile!();
    } else {
      final pickResult = await widget.manager.pickLocalFileForUploadResult();
      if (!mounted) return;
      if (pickResult.isFailure) {
        _showCloudSnackBar(
          bodockSanitizeDisplayText(
            pickResult.message,
            fallback: '파일 선택기를 실행하지 못했습니다.',
          ),
        );
        return;
      }
      picked = pickResult.file;
    }
    if (picked == null || !mounted) return;

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-drive',
        'uploadFile',
        <String, dynamic>{
          'name': picked.name,
          'fileName': picked.name,
          'base64': base64Encode(picked.bytes),
          'folder': 'bst-save',
          'mimeType': _guessMimeTypeForUpload(picked.name),
        },
      );
      if (!mounted) return;
      if (res is Map && res['ok'] == true) {
        _showCloudSnackBar('업로드 완료: ${picked.name}');
        await _refreshDriveFiles();
      } else {
        final msg = bodockSanitizeDisplayText(
          res is Map ? res['error']?.toString() : null,
          fallback: '파일 업로드에 실패했습니다.',
        );
        _showCloudSnackBar(msg);
      }
    } catch (e) {
      _showCloudSnackBar(
        bodockSanitizeDisplayText(
          '파일 업로드 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}',
          fallback: '파일 업로드에 실패했습니다.',
        ),
      );
    }
  }

  Future<void> _showRenameDriveFileDialog({
    required Map<String, dynamic> file,
    required String currentName,
    required bool isConnected,
  }) async {
    if (!isConnected) {
      _showCloudSnackBar('Google Drive 연결 후 파일 이름을 변경할 수 있습니다.');
      return;
    }
    final fileId = (file['id'] ?? '').toString().trim();
    if (fileId.isEmpty) {
      _showCloudSnackBar('이름을 변경할 파일 ID가 없습니다.');
      return;
    }

    final trimmedName = await showDialog<String>(
      context: context,
      builder: (ctx) => _BodockRenameDriveFileDialog(
        initialName: currentName,
      ),
    );
    if (trimmedName == null || !mounted) return;
    if (trimmedName.isEmpty) {
      _showCloudSnackBar('새 파일 이름을 입력해 주세요.');
      return;
    }
    if (trimmedName == currentName) return;

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-drive',
        'renameFile',
        <String, dynamic>{
          'fileId': fileId,
          'id': fileId,
          'newName': trimmedName,
          'name': trimmedName,
        },
      );
      if (!mounted) return;
      if (res is Map && res['ok'] == true) {
        _showCloudSnackBar('이름 변경 완료: $trimmedName');
        await _refreshDriveFiles();
      } else {
        final msg = bodockSanitizeDisplayText(
          res is Map ? res['error']?.toString() : null,
          fallback: '파일 이름 변경에 실패했습니다.',
        );
        _showCloudSnackBar(msg);
      }
    } catch (e) {
      _showCloudSnackBar(
        bodockSanitizeDisplayText(
          '파일 이름 변경 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}',
          fallback: '파일 이름 변경에 실패했습니다.',
        ),
      );
    }
  }

  Future<void> _confirmDeleteDriveFile({
    required Map<String, dynamic> file,
    required String fileName,
    required bool isConnected,
  }) async {
    if (!isConnected) {
      _showCloudSnackBar('Google Drive 연결 후 파일을 삭제할 수 있습니다.');
      return;
    }
    final fileId = (file['id'] ?? '').toString().trim();
    if (fileId.isEmpty) {
      _showCloudSnackBar('삭제할 파일 ID가 없습니다.');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('bodock_delete_drive_file_dialog'),
        title: const Text('Drive 파일 삭제'),
        content: Text('"$fileName" 파일을 Google Drive에서 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('bodock_drive_file_confirm_delete_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-drive',
        'deleteFile',
        <String, dynamic>{
          'fileId': fileId,
          'id': fileId,
          'fileName': fileName,
          'name': fileName,
        },
      );
      if (!mounted) return;
      if (res is Map && res['ok'] == true) {
        setState(() {
          _driveFiles = _driveFiles
              .where((f) => (f['id'] ?? '').toString().trim() != fileId)
              .toList(growable: false);
        });
        _showCloudSnackBar('삭제 완료: $fileName');
      } else {
        final msg = bodockSanitizeDisplayText(
          res is Map ? res['error']?.toString() : null,
          fallback: '파일 삭제에 실패했습니다.',
        );
        _showCloudSnackBar(msg);
      }
    } catch (e) {
      _showCloudSnackBar(
        bodockSanitizeDisplayText(
          '파일 삭제 중 오류가 발생했습니다: ${BodockErrorSanitizer.sanitize(e)}',
          fallback: '파일 삭제에 실패했습니다.',
        ),
      );
    }
  }

  Future<void> _openCloudFileRow({
    required Map<String, dynamic> file,
    required String title,
    required String category,
    required String tbpUrl,
  }) async {
    Future<void> launchExternal(String targetUrl) async {
      var opened = false;
      if (kIsWeb) {
        opened = bodockWebOpenExternalUrl(targetUrl);
      } else {
        opened = await widget.manager.openExternalUrl(targetUrl);
      }
      if (!opened && mounted) {
        _showCloudSnackBar('외부 브라우저를 열 수 없습니다. 주소를 복사해 직접 열어 주세요.');
      }
    }

    if (category != 'tbp') {
      final externalUrl =
          (file['webViewLink'] ?? file['url'] ?? tbpUrl).toString().trim();
      if (BodockTbpLink.isValidTbpUrl(externalUrl)) {
        await launchExternal(externalUrl);
        return;
      }
      if (_isWebCloudFileOps) {
        _showCloudSnackBar(
          '웹 환경에서는 직접 다운로드를 지원하지 않습니다. 데스크탑 앱을 이용해 주세요.',
        );
        return;
      }
      await widget.manager.openCloudFile(file);
      return;
    }

    final resolvedUrl = tbpUrl.isNotEmpty
        ? tbpUrl
        : 'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html';

    final packagePath =
        (file['localPath'] ?? file['filePath'] ?? '').toString().trim();
    final explicitPageTurnMode =
        (file['pageTurnMode'] ?? '').toString().trim();

    final isWeb = kIsWeb || BodockTbpViewerDialog.debugForceWebTbpBlock == true;
    final previousFocus = FocusManager.instance.primaryFocus;
    _tbpDialogOpen = true;
    final overlayToken = BodockModalOverlayRegistry.instance.acquire();
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => isWeb
            ? BodockTbpWebBlockedDialog(
                title: title,
                url: resolvedUrl,
                onOpenExternal: () async {
                  if (!BodockTbpLink.isValidTbpUrl(resolvedUrl)) return;
                  await launchExternal(resolvedUrl);
                },
              )
            : BodockTbpViewerDialog(
                title: title,
                url: resolvedUrl,
                packagePath: packagePath.isNotEmpty ? packagePath : null,
                initialPageTurnMode: explicitPageTurnMode.isNotEmpty
                    ? explicitPageTurnMode
                    : null,
                onOpenExternal: () async {
                  if (!BodockTbpLink.isValidTbpUrl(resolvedUrl)) return;
                  await launchExternal(resolvedUrl);
                },
                onOpenHotspotUrl: launchExternal,
                onCloudSave: (storageKeyUrl, stateJson) async {
                  await widget.manager.syscalls.ipcCall(
                    'sys-cloud',
                    'saveTbpState',
                    {
                      'storageKeyUrl': storageKeyUrl,
                      'state': stateJson,
                    },
                  );
                },
                onCloudLoad: (storageKeyUrl) async {
                  final res = await widget.manager.syscalls.ipcCall(
                    'sys-cloud',
                    'loadTbpState',
                    {'storageKeyUrl': storageKeyUrl},
                  );
                  if (res is Map && res['ok'] == true && res['state'] is Map) {
                    return Map<String, dynamic>.from(res['state'] as Map);
                  }
                  return null;
                },
              ),
      );
    } finally {
      _tbpDialogOpen = false;
      BodockModalOverlayRegistry.instance.release(
        overlayToken,
        deferThroughCurrentFrame: true,
      );
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (previousFocus != null && previousFocus.canRequestFocus) {
            previousFocus.requestFocus();
          } else if (_moduleFocusNode.canRequestFocus) {
            _moduleFocusNode.requestFocus();
          }
        });
      }
    }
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
                color: BodockSurfaceTokens.accent,
              ),
            ),
            SizedBox(height: 12),
            Text(
              '컴시간 · NEIS 시간표를 불러오는 중입니다…',
              style: TextStyle(
                color: BodockSurfaceTokens.textSecondary,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Extracts an error/degraded warning string from a timetable payload so
  /// fallback responses (`fallback: true` / `degraded: true` + `warning`) render
  /// the error state rather than a misleading holiday empty state (BDK-R37-05).
  static String? _extractTimetableErrorMessage(Map<String, dynamic>? tt) {
    if (tt == null) return null;
    final directErr = tt['error']?.toString().trim();
    if (directErr != null && directErr.isNotEmpty) return directErr;
    if (tt['fallback'] == true || tt['degraded'] == true) {
      final warning = tt['warning']?.toString().trim();
      if (warning != null && warning.isNotEmpty) return warning;
      return '시간표를 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.';
    }
    return null;
  }

  Widget _buildTimetableEmptyState({
    required bool isWeekly,
    String? errorMessage,
  }) {
    final unconfigured = !_hasSchoolConfig;
    final hasError = errorMessage != null && errorMessage.trim().isNotEmpty;
    return Padding(
      key: const Key('bodock_timetable_empty_state'),
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasError
                  ? Icons.cloud_off_rounded
                  : Icons.calendar_today_outlined,
              size: 34,
              color: hasError
                  ? BodockSurfaceTokens.warning
                  : BodockSurfaceTokens.textSecondary,
            ),
            const SizedBox(height: 10),
            Text(
              unconfigured
                  ? '학교·학년·반이 설정되지 않았습니다'
                  : (hasError
                      ? '시간표를 불러오지 못했습니다'
                      : (isWeekly
                          ? '표시할 주간 시간표가 없습니다'
                          : '오늘 등록된 수업이 없습니다')),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: BodockSurfaceTokens.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              unconfigured
                  ? '시간표를 불러오지 못했습니다. 학교 설정을 확인하거나 다시 시도해 주세요.'
                  : (hasError
                      ? '시간표를 불러오지 못했습니다. 학교 설정을 확인하거나 다시 시도해 주세요.'
                      : '주말·공휴일이거나 아직 학교 시간표가 등록되지 않았습니다.'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: BodockSurfaceTokens.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _schoolDataLoading ? null : _refreshSchoolData,
              style: OutlinedButton.styleFrom(
                foregroundColor: BodockSurfaceTokens.accent,
                side: const BorderSide(color: BodockSurfaceTokens.outline),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('다시 불러오기'),
            ),
          ],
        ),
      ),
    );
  }

  String _formatMealUpdatedAt(dynamic raw) {
    if (raw == null) return '';
    DateTime? dt;
    if (raw is int && raw > 0) {
      dt = DateTime.fromMillisecondsSinceEpoch(raw).toLocal();
    } else if (raw is String && raw.trim().isNotEmpty) {
      final asInt = int.tryParse(raw.trim());
      if (asInt != null && asInt > 0) {
        dt = DateTime.fromMillisecondsSinceEpoch(asInt).toLocal();
      } else {
        dt = DateTime.tryParse(raw.trim())?.toLocal();
      }
    }
    if (dt == null) return '';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm 조회';
  }

  Widget _buildMealBody() {
    final Map<String, dynamic>? meal = switch (_mealDayOffset) {
      0 => widget.manager.cachedTodayMeal ?? _extraMealsByOffset[0],
      1 => widget.manager.cachedTomorrowMeal ?? _extraMealsByOffset[1],
      _ => _extraMealsByOffset[_mealDayOffset],
    };

    final now = DateTime.tryParse(
          widget.initialParams['nowIso']?.toString() ?? '',
        ) ??
        DateTime.now();
    final targetDate = now.add(Duration(days: _mealDayOffset));
    final isTargetWeekend = targetDate.weekday == DateTime.saturday ||
        targetDate.weekday == DateTime.sunday;
    const weekdays = <String>['월', '화', '수', '목', '금', '토', '일'];
    final requestedYmd =
        '${targetDate.year}${targetDate.month.toString().padLeft(2, '0')}${targetDate.day.toString().padLeft(2, '0')}';
    final mealYmd = meal?['ymd']?.toString().trim() ?? '';
    final actualMealDate = _parseMealYmd(mealYmd);

    final rawDishes = _mealDinnerTab
        ? ((meal?['dinnerDishes'] is List)
            ? (meal!['dinnerDishes'] as List)
            : (meal?['dinner'] is List ? (meal!['dinner'] as List) : const <dynamic>[]))
        : ((meal?['dishes'] is List)
            ? (meal!['dishes'] as List)
            : const <dynamic>[]);

    final mealErrorRaw =
        _offsetMealErrors[_mealDayOffset] ?? meal?['error']?.toString();
    final hasRawJsonDish = rawDishes.any(
      (d) => bodockLooksLikeRawJson(d?.toString()),
    );
    final parsedDishes = BodockMealDishParser.parseList(rawDishes)
        .where(
          (d) =>
              !bodockLooksLikeRawJson(d.raw) && !bodockLooksLikeRawJson(d.name),
        )
        .toList();

    final isSubstitutedSchoolDay = (!_mealDinnerTab && meal?['isExactDate'] == false) ||
        (!_mealDinnerTab && mealYmd.length == 8 && mealYmd != requestedYmd) ||
        (!_mealDinnerTab && isTargetWeekend && (meal == null || parsedDishes.isEmpty));
    final isPastSubstitutedDay = isSubstitutedSchoolDay &&
        mealYmd.length == 8 &&
        mealYmd.compareTo(requestedYmd) < 0;
    final substitutedDayLabel = isPastSubstitutedDay ? '최근 등원일' : '다음 등원일';
    final effectiveDate = actualMealDate ??
        (isTargetWeekend ? _nextSchoolDay(targetDate) : targetDate);
    final fallbackDateLabel =
        '${effectiveDate.month}월 ${effectiveDate.day}일 (${weekdays[(effectiveDate.weekday - 1).clamp(0, 6)]})';

    final hasDisplayedMeal = parsedDishes.isNotEmpty;
    final calories = !hasDisplayedMeal
        ? ''
        : bodockSanitizeDisplayText(
            (_mealDinnerTab
                    ? (meal?['dinnerCalories'] ?? '')
                    : (meal?['calories'] ?? ''))
                .toString(),
            fallback: '',
          );
    final nutrition = !hasDisplayedMeal
        ? ''
        : bodockSanitizeDisplayText(
            (_mealDinnerTab
                    ? (meal?['dinnerNutrition'] ??
                        meal?['dinnerNtrInfo'] ??
                        '')
                    : (meal?['nutrition'] ?? meal?['ntrInfo'] ?? ''))
                .toString(),
            fallback: '',
          );
    final dateLabel = bodockSanitizeDisplayText(
      (meal?['dateLabel'] ?? '').toString(),
      fallback: fallbackDateLabel,
    );
    final schoolName = bodockSanitizeDisplayText(
      (meal?['schoolName'] ?? widget.manager.schoolName).toString(),
      fallback: '',
    );
    final mealOriginRaw = (meal?['origin'] ?? '').toString().trim().toLowerCase();
    final mealFromCache = meal?['fromCache'] == true || mealOriginRaw == 'cache';
    final mealCachedAt =
        BodockConnectivityService.extractCacheTimestamp(meal);
    final mealOriginLabel = (meal == null || !hasDisplayedMeal)
        ? ''
        : (mealFromCache || mealOriginRaw == 'offline'
            ? (mealCachedAt != null
                ? BodockConnectivityService.formatCacheLabel(mealCachedAt)
                : '오프라인 캐시')
            : switch (mealOriginRaw) {
                'neis' => 'NEIS 연동',
                'fallback' => '기본 식단',
                _ => '',
              });
    final mealUpdatedLabel = !hasDisplayedMeal
        ? ''
        : _formatMealUpdatedAt(
            meal?['updatedAt'] ?? meal?['fetchedAt'],
          );
    final showMealFallback =
        (mealErrorRaw != null && mealErrorRaw.trim().isNotEmpty) ||
        hasRawJsonDish;

    // Collect distinct allergy codes present in the displayed dishes
    final presentAllergyCodes = <int>{};
    for (final dish in parsedDishes) {
      presentAllergyCodes.addAll(dish.allergyCodes);
    }
    final sortedAllergyCodes = presentAllergyCodes.toList()..sort();

    final nutritionItems = !hasDisplayedMeal
        ? const <Map<String, String>>[]
        : (_mealDinnerTab
            ? _extractNutritionItems(
                <String, dynamic>{
                  'nutrition': meal?['dinnerNutrition'] ?? meal?['dinnerNtrInfo'],
                },
                calories,
              )
            : _extractNutritionItems(meal, calories));
    final prevOffset = _stepSchoolDayOffset(now, _mealDayOffset, -1);
    final nextOffset = _stepSchoolDayOffset(now, _mealDayOffset, 1);
    final canGoPrev = prevOffset >= _minMealDayOffset;
    final canGoNext = nextOffset <= _maxMealDayOffset;

    final cardTitle = isSubstitutedSchoolDay
        ? '$substitutedDayLabel 급식 · $fallbackDateLabel (NEIS)'
        : switch (_mealDayOffset) {
            0 => '오늘의 급식 (NEIS)',
            1 => '내일의 급식 (NEIS)',
            2 => '모레의 급식 (NEIS)',
            -1 => '어제의 급식 (NEIS)',
            -2 => '그제의 급식 (NEIS)',
            _ => '$fallbackDateLabel 급식 (NEIS)',
          };

    final relativeOffsetLabel = switch (_mealDayOffset) {
      -2 => '그제',
      -1 => '어제',
      0 => null,
      1 => null,
      2 => '모레',
      _ => _mealDayOffset > 0 ? '+$_mealDayOffset일' : '$_mealDayOffset일',
    };

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        _buildLightCard(
          title: cardTitle,
          trailing: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: IconButton(
                  key: const Key('bodock_meal_prev_day'),
                  tooltip: canGoPrev
                      ? '이전 등원일'
                      : '조회 가능 범위(최근 7일) 밖입니다',
                  onPressed: canGoPrev
                      ? () => unawaited(_selectMealDayOffset(prevOffset))
                      : null,
                  icon: Icon(
                    Icons.chevron_left_rounded,
                    color: canGoPrev
                        ? BodockSurfaceTokens.textPrimary
                        : BodockSurfaceTokens.textSecondary.withValues(alpha: 0.35),
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: ChoiceChip(
                  key: const Key('bodock_meal_today_tab'),
                  label: Text(
                    isSubstitutedSchoolDay && _mealDayOffset == 0
                        ? substitutedDayLabel
                        : '오늘',
                  ),
                  selected: _mealDayOffset == 0,
                  onSelected: (_) => unawaited(_selectMealDayOffset(0)),
                ),
              ),
              SizedBox(
                height: 44,
                child: ChoiceChip(
                  key: const Key('bodock_meal_tomorrow_tab'),
                  label: const Text('내일'),
                  selected: _mealDayOffset == 1,
                  onSelected: (_) => unawaited(_selectMealDayOffset(1)),
                ),
              ),
              if (relativeOffsetLabel != null)
                Container(
                  key: const Key('bodock_meal_offset_label'),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: BodockSurfaceTokens.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: BodockSurfaceTokens.accent.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    relativeOffsetLabel,
                    style: const TextStyle(
                      color: BodockSurfaceTokens.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              SizedBox(
                width: 44,
                height: 44,
                child: IconButton(
                  key: const Key('bodock_meal_next_day'),
                  tooltip: canGoNext
                      ? '다음 등원일'
                      : '조회 가능 범위(앞으로 7일) 밖입니다',
                  onPressed: canGoNext
                      ? () => unawaited(_selectMealDayOffset(nextOffset))
                      : null,
                  icon: Icon(
                    Icons.chevron_right_rounded,
                    color: canGoNext
                        ? BodockSurfaceTokens.textPrimary
                        : BodockSurfaceTokens.textSecondary.withValues(alpha: 0.35),
                  ),
                ),
              ),
              TextButton.icon(
                key: const Key('bodock_meal_month_calendar_button'),
                onPressed: _showMonthlyMealCalendar,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44),
                ),
                icon: const Icon(Icons.calendar_month_rounded, size: 16),
                label: const Text('월간 달력'),
              ),
              TextButton.icon(
                key: const Key('bodock_meal_refresh_button'),
                onPressed: _schoolDataLoading ? null : _refreshSchoolData,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44),
                ),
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
              // Lunch / Dinner tabs + Allergen toggle
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 44,
                        child: ChoiceChip(
                          key: const Key('bodock_meal_lunch_tab'),
                          avatar: const Icon(Icons.wb_sunny_rounded, size: 15),
                          label: const Text('중식'),
                          selected: !_mealDinnerTab,
                          onSelected: (_) => setState(() {
                            _mealDinnerTab = false;
                            _highlightedAllergyCode = null;
                          }),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 44,
                        child: ChoiceChip(
                          key: const Key('bodock_meal_dinner_tab'),
                          avatar: const Icon(Icons.nights_stay_rounded, size: 15),
                          label: const Text('석식'),
                          selected: _mealDinnerTab,
                          onSelected: (_) => setState(() {
                            _mealDinnerTab = true;
                            _highlightedAllergyCode = null;
                          }),
                        ),
                      ),
                    ],
                  ),
                  if (hasDisplayedMeal)
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        SizedBox(
                          height: 44,
                          child: FilterChip(
                            key: const Key('bodock_meal_nutrition_toggle'),
                          avatar: const Icon(Icons.monitor_heart_outlined, size: 15),
                          label: const Text('영양 정보'),
                          selected: _showMealNutrition,
                          onSelected: (v) => setState(() {
                            _showMealNutrition = v;
                          }),
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: FilterChip(
                          key: const Key('bodock_meal_allergen_toggle'),
                          label: const Text('알레르기 표시'),
                          selected: _showMealAllergens,
                          onSelected: (v) => setState(() {
                            _showMealAllergens = v;
                            if (!v) _highlightedAllergyCode = null;
                          }),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (schoolName.isNotEmpty ||
                  dateLabel.isNotEmpty ||
                  calories.isNotEmpty ||
                  mealOriginLabel.isNotEmpty ||
                  mealUpdatedLabel.isNotEmpty) ...[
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
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: BodockSurfaceTokens.accent
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          calories,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    if (mealOriginLabel.isNotEmpty)
                      Container(
                        key: const Key('bodock_meal_origin_badge'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: mealFromCache
                              ? BodockSurfaceTokens.surfaceAlt
                              : BodockSurfaceTokens.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        child: Text(
                          mealOriginLabel,
                          style: TextStyle(
                            color: mealFromCache
                                ? BodockSurfaceTokens.textSecondary
                                : BodockSurfaceTokens.accent,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (mealUpdatedLabel.isNotEmpty)
                      Text(
                        mealUpdatedLabel,
                        key: const Key('bodock_meal_updated_at'),
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                  ],
                ),
                if (!canGoPrev || !canGoNext) ...[
                  const SizedBox(height: 6),
                  Text(
                    !canGoNext
                        ? 'NEIS 조회 가능 범위(앞으로 7일)의 마지막 날입니다.'
                        : 'NEIS 조회 가능 범위(최근 7일)의 첫째 날입니다.',
                    key: const Key('bodock_meal_range_notice'),
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 11.5,
                    ),
                  ),
                ],
                if (hasDisplayedMeal && _showMealNutrition) ...[
                  const SizedBox(height: 10),
                  Container(
                    key: const Key('bodock_meal_nutrition_section'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BodockSurfaceTokens.surfaceAlt,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BodockSurfaceTokens.outline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.monitor_heart_outlined,
                              size: 15,
                              color: BodockSurfaceTokens.accent,
                            ),
                            SizedBox(width: 6),
                            Text(
                              '영양 정보 (NEIS)',
                              style: TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (nutritionItems.isEmpty)
                          const Text(
                            '등록된 영양 정보가 없습니다.',
                            style: TextStyle(
                              color: BodockSurfaceTokens.textSecondary,
                              fontSize: 12,
                            ),
                          )
                        else
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final item in nutritionItems)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: BodockSurfaceTokens.surface,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: BodockSurfaceTokens.outline,
                                    ),
                                  ),
                                  child: Text(
                                    item['value']!.isNotEmpty
                                        ? '${item['label']}: ${item['value']}'
                                        : item['label']!,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textPrimary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ] else if (hasDisplayedMeal && nutrition.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '영양 정보: $nutrition',
                    style: const TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
              ],
              // Interactive allergen highlight filter chips (all present allergens, no truncation)
              if (_showMealAllergens && sortedAllergyCodes.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final code in sortedAllergyCodes)
                      FilterChip(
                        key: Key('bodock_meal_allergen_chip_$code'),
                        label: Text(
                          '${BodockAllergenCatalog.nameOf(code) ?? code}($code)',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _highlightedAllergyCode == code,
                        selectedColor:
                            BodockSurfaceTokens.warning.withValues(alpha: 0.22),
                        onSelected: (selected) => setState(() {
                          _highlightedAllergyCode = selected ? code : null;
                        }),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if ((_schoolDataLoading || _loadingOffsetMeal) &&
                  parsedDishes.isEmpty)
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
                            : (_mealDinnerTab
                                ? '등록된 석식 식단이 없습니다.'
                                : (_mealDayOffset == 0
                                    ? '오늘 등록된 급식 식단이 없습니다.'
                                    : (_mealDayOffset == 1
                                        ? '내일 등록된 급식 식단이 없습니다.'
                                        : '$fallbackDateLabel 급식 정보가 없습니다.'))),
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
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
                      Builder(
                        builder: (_) {
                          final highlighted = _highlightedAllergyCode != null &&
                              dish.allergyCodes
                                  .contains(_highlightedAllergyCode);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: highlighted
                                  ? BodockSurfaceTokens.warning
                                      .withValues(alpha: 0.16)
                                  : BodockSurfaceTokens.surfaceAlt,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: highlighted
                                    ? BodockSurfaceTokens.warning
                                    : BodockSurfaceTokens.outline,
                                width: highlighted ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Text(
                                    dish.name.isNotEmpty ? dish.name : dish.raw,
                                    style: const TextStyle(
                                      color: BodockSurfaceTokens.textPrimary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (_showMealAllergens &&
                                    dish.hasAllergens) ...[
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Wrap(
                                      spacing: 4,
                                      runSpacing: 4,
                                      alignment: WrapAlignment.end,
                                      children: [
                                        for (final code in dish.allergyCodes)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: BodockSurfaceTokens.warning
                                                  .withValues(alpha: 0.14),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color: BodockSurfaceTokens
                                                    .warning
                                                    .withValues(alpha: 0.4),
                                              ),
                                            ),
                                            child: Text(
                                              BodockAllergenCatalog.nameOf(
                                                    code,
                                                  ) ??
                                                  '$code번',
                                              style: const TextStyle(
                                                color:
                                                    BodockSurfaceTokens.warning,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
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
    final latestCall =
        _mealCallHistory.isNotEmpty ? _mealCallHistory.first : null;
    final latestCancelled = latestCall?['cancelled'] == true;
    final latestMessage = (latestCall?['message'] ?? '').toString().trim();

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        // Live call status banner
        Container(
          key: const Key('bodock_mealcall_status_banner'),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: (latestCall != null && !latestCancelled)
                ? BodockSurfaceTokens.accent.withValues(alpha: 0.14)
                : BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: (latestCall != null && !latestCancelled)
                  ? BodockSurfaceTokens.accent.withValues(alpha: 0.55)
                  : BodockSurfaceTokens.outline,
              width: 1.4,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: latestCancelled
                      ? BodockSurfaceTokens.surfaceAlt
                      : BodockSurfaceTokens.accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  latestCancelled
                      ? Icons.cancel_schedule_send_rounded
                      : Icons.campaign_rounded,
                  color: latestCancelled
                      ? BodockSurfaceTokens.textSecondary
                      : BodockSurfaceTokens.accent,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      latestCall != null
                          ? (latestCancelled
                              ? '호출 취소됨: ${latestCall['grade']}학년 ${latestCall['classNo']}반'
                              : '최근 호출: ${latestCall['grade']}학년 ${latestCall['classNo']}반')
                          : '급식 호출 대기 중',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      latestCall != null
                          ? '${latestCall['time'] ?? ''} · ${latestCall['sender'] ?? '교사'} ${latestCancelled ? '취소' : '전송'}${latestMessage.isNotEmpty ? ' · "$latestMessage"' : ''}'
                          : '아래에서 학년과 반을 선택한 뒤 호출 버튼을 눌러 주세요.',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (latestCall != null && !latestCancelled) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('bodock_mealcall_cancel_latest_button'),
                  onPressed: _cancellingMealCall
                      ? null
                      : () {
                          final g =
                              _bodockMealCallAsInt(latestCall['grade']);
                          final c =
                              _bodockMealCallAsInt(latestCall['classNo']);
                          if (g != null && c != null) {
                            unawaited(
                              _cancelMealCall(
                                grade: g,
                                classNo: c,
                                historyIndex: 0,
                              ),
                            );
                          }
                        },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    foregroundColor: BodockSurfaceTokens.danger,
                    side: BorderSide(
                      color: BodockSurfaceTokens.danger.withValues(alpha: 0.55),
                    ),
                  ),
                  icon: const Icon(Icons.undo_rounded, size: 16),
                  label: const Text('호출 취소'),
                ),
                const SizedBox(width: 8),
              ],
              if (latestCall != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: latestCancelled
                        ? BodockSurfaceTokens.surfaceAlt
                        : (latestCall['synced'] == true
                            ? BodockSurfaceTokens.success.withValues(alpha: 0.16)
                            : BodockSurfaceTokens.surfaceAlt),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: latestCancelled
                          ? BodockSurfaceTokens.outline
                          : (latestCall['synced'] == true
                              ? BodockSurfaceTokens.success.withValues(alpha: 0.5)
                              : BodockSurfaceTokens.outline),
                    ),
                  ),
                  child: Text(
                    latestCancelled
                        ? '취소됨'
                        : (latestCall['synced'] == true ? '실시간 전송' : '로컬 기록'),
                    style: TextStyle(
                      color: latestCancelled
                          ? BodockSurfaceTokens.textSecondary
                          : (latestCall['synced'] == true
                              ? BodockSurfaceTokens.success
                              : BodockSurfaceTokens.textSecondary),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildLightCard(
          title: '실시간 급식 호출 (MealCallDock)',
          trailing: Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                key: const Key('bodock_mealcall_range_settings_button'),
                onPressed: _showMealCallRangeSettingsDialog,
                style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.tune_rounded, size: 17),
                label: const Text('범위 설정'),
              ),
              TextButton.icon(
                key: const Key('bodock_mealcall_next_class_button'),
                onPressed: () {
                  setState(() {
                    _selectedCallClass = _selectedCallClass < _mealCallMaxClass
                        ? _selectedCallClass + 1
                        : 1;
                  });
                },
                style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.skip_next_rounded, size: 18),
                label: const Text('다음 반'),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '학년 선택 ($_mealCallMinGrade~$_mealCallMaxGrade학년)',
                style: const TextStyle(
                  color: BodockSurfaceTokens.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var g = _mealCallMinGrade; g <= _mealCallMaxGrade; g++)
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        key: Key('bodock_mealcall_grade_$g'),
                        label: Text('$g학년'),
                        selected: _selectedCallGrade == g,
                        onSelected: (_) =>
                            setState(() => _selectedCallGrade = g),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '반 빠른 선택 (1~$_mealCallMaxClass반)',
                style: const TextStyle(
                  color: BodockSurfaceTokens.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var c = 1; c <= _mealCallMaxClass; c++)
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        key: Key('bodock_mealcall_class_$c'),
                        label: Text('$c반'),
                        selected: _selectedCallClass == c,
                        onSelected: (_) =>
                            setState(() => _selectedCallClass = c),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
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
                      label: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$_selectedCallGrade학년 $_selectedCallClass반 급식 호출 보내기',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            key: const Key(
                              'bodock_mealcall_active_message_preview',
                            ),
                            _mealCallMessageController.text.trim().isNotEmpty
                                ? _mealCallMessageController.text.trim()
                                : _defaultMealCallMessage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: BodockSurfaceTokens.onAccent
                                  .withValues(alpha: 0.88),
                            ),
                          ),
                        ],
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
                      fontWeight: FontWeight.w700,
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
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        _buildLightCard(
          title: '최근 급식 호출 내역 (${_mealCallHistory.length})',
          child: _mealCallHistory.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '아직 전송한 급식 호출 내역이 없습니다.',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (var idx = 0;
                        idx < _mealCallHistory.take(8).length;
                        idx++)
                      Builder(
                        builder: (_) {
                          final item = _mealCallHistory[idx];
                          final isCancelled = item['cancelled'] == true;
                          final itemMsg =
                              (item['message'] ?? '').toString().trim();
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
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
                                Icon(
                                  isCancelled
                                      ? Icons.cancel_schedule_send_rounded
                                      : Icons.campaign_rounded,
                                  size: 18,
                                  color: isCancelled
                                      ? BodockSurfaceTokens.textSecondary
                                      : BodockSurfaceTokens.accent,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${item['grade']}학년 ${item['classNo']}반 급식 호출${isCancelled ? ' (취소됨)' : ''}',
                                        style: TextStyle(
                                          color: isCancelled
                                              ? BodockSurfaceTokens
                                                  .textSecondary
                                              : BodockSurfaceTokens.textPrimary,
                                          fontWeight: FontWeight.w700,
                                          decoration: isCancelled
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                      ),
                                      Text(
                                        '${item['sender'] ?? '교사'} · ${item['time'] ?? ''}${itemMsg.isNotEmpty ? ' · "$itemMsg"' : ''}',
                                        style: const TextStyle(
                                          color:
                                              BodockSurfaceTokens.textSecondary,
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!isCancelled) ...[
                                  OutlinedButton(
                                    key: Key('bodock_mealcall_cancel_item_$idx'),
                                    onPressed: _cancellingMealCall
                                        ? null
                                        : () {
                                            final g = _bodockMealCallAsInt(
                                              item['grade'],
                                            );
                                            final c = _bodockMealCallAsInt(
                                              item['classNo'],
                                            );
                                            if (g != null && c != null) {
                                              unawaited(
                                                _cancelMealCall(
                                                  grade: g,
                                                  classNo: c,
                                                  historyIndex: idx,
                                                ),
                                              );
                                            }
                                          },
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 44),
                                      foregroundColor:
                                          BodockSurfaceTokens.danger,
                                      side: BorderSide(
                                        color: BodockSurfaceTokens.danger
                                            .withValues(alpha: 0.45),
                                      ),
                                    ),
                                    child: const Text('취소'),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                OutlinedButton(
                                  onPressed: () {
                                    final g = _bodockMealCallAsInt(item['grade']);
                                    final c =
                                        _bodockMealCallAsInt(item['classNo']);
                                    if (g != null && c != null) {
                                      setState(() {
                                        _selectedCallGrade = g.clamp(
                                          _mealCallMinGrade,
                                          _mealCallMaxGrade,
                                        );
                                        _selectedCallClass =
                                            c.clamp(1, _mealCallMaxClass);
                                      });
                                    }
                                  },
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 44),
                                    foregroundColor: BodockSurfaceTokens.accent,
                                    side: const BorderSide(
                                      color: BodockSurfaceTokens.outline,
                                    ),
                                  ),
                                  child: const Text('선택'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        _buildLightCard(
          title: '호출 문구 설정',
          trailing: TextButton(
            key: const Key('bodock_mealcall_reset_message_btn'),
            onPressed: () => unawaited(_resetMealCallMessage()),
            style: TextButton.styleFrom(minimumSize: const Size(0, 40)),
            child: const Text('기본값 복원'),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('bodock_mealcall_message_input'),
                  controller: _mealCallMessageController,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => unawaited(_saveMealCallMessage()),
                  decoration: InputDecoration(
                    hintText: _defaultMealCallMessage,
                    isDense: true,
                    filled: true,
                    fillColor: BodockSurfaceTokens.surfaceAlt,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(
                        color: BodockSurfaceTokens.outline,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const Key('bodock_mealcall_save_message_btn'),
                onPressed: _saveMealCallMessage,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                ),
                child: const Text('문구 저장'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _withEuroParticle(String label) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return label;
    final lastCode = trimmed.runes.last;
    if (lastCode >= 0xAC00 && lastCode <= 0xD7A3) {
      final jong = (lastCode - 0xAC00) % 28;
      if (jong != 0 && jong != 8) {
        return '$trimmed으로';
      }
    }
    return '$trimmed로';
  }

  Future<void> _toggleLocalMessagePin(Map<String, dynamic> m) async {
    final nextPinned = !(m['pinned'] == true);
    setState(() {
      m['pinned'] = nextPinned;
    });
    await _persistLocalMessages();
    final targetClass = (m['targetClass'] ?? 'ALL').toString().trim();
    final msgId = (m['id'] ?? '').toString().trim();
    try {
      await widget.manager.syscalls.ipcCall(
        'sys-rtdb',
        'updateClassMessagePin',
        <String, dynamic>{
          'id': msgId,
          'messageId': msgId,
          'schoolCode': widget.manager.schoolId,
          'targetClass': targetClass.isNotEmpty ? targetClass : 'ALL',
          'pinned': nextPinned,
        },
      );
    } catch (err) { debugPrint('[BodockIntegratedModuleView] suppressed error: $err'); }
  }

  Future<void> _confirmDeleteLocalMessage(Map<String, dynamic> m) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        key: const Key('bodock_msg_delete_dialog'),
        title: const Text('쪽지 삭제'),
        content: const Text('이 쪽지를 삭제할까요?'),
        actions: [
          TextButton(
            key: const Key('bodock_msg_delete_cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('bodock_msg_delete_confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _deleteLocalMessage(m);
  }

  Future<void> _deleteLocalMessage(Map<String, dynamic> m) async {
    final targetClass = (m['targetClass'] ?? 'ALL').toString().trim();
    final resolvedTarget = targetClass.isNotEmpty ? targetClass : 'ALL';
    final targetId = (m['id'] ?? '').toString().trim();
    final targetText = (m['text'] ?? '').toString();
    final targetTime = (m['time'] ?? '').toString();
    final previousMessages = _localMessages
        .map((entry) => Map<String, dynamic>.from(entry))
        .toList();

    int removeIndex = -1;
    if (targetId.isNotEmpty) {
      removeIndex = _localMessages.indexWhere(
        (entry) => (entry['id'] ?? '').toString().trim() == targetId,
      );
    }
    if (removeIndex < 0) {
      removeIndex = _localMessages.indexOf(m);
    }
    if (removeIndex < 0) {
      removeIndex = _localMessages.indexWhere((entry) {
        final tc = (entry['targetClass'] ?? 'ALL').toString().trim();
        final resolved = tc.isNotEmpty ? tc : 'ALL';
        return (entry['text'] ?? '').toString() == targetText &&
            (entry['time'] ?? '').toString() == targetTime &&
            resolved == resolvedTarget;
      });
    }
    if (removeIndex < 0) return;

    // Invalidate any in-flight _loadLocalMessages() so stale KV snapshots cannot
    // overwrite this optimistic deletion.
    ++_localMessagesLoadGen;
    setState(() {
      _localMessages.removeAt(removeIndex);
    });
    await _persistLocalMessages();

    final remainingForTarget = _localMessages.where((entry) {
      final tc = (entry['targetClass'] ?? 'ALL').toString().trim();
      return (tc.isNotEmpty ? tc : 'ALL') == resolvedTarget;
    }).toList();

    Future<void> rollbackOnFailure() async {
      ++_localMessagesLoadGen;
      if (mounted) {
        setState(() {
          _localMessages
            ..clear()
            ..addAll(previousMessages);
        });
      } else {
        _localMessages
          ..clear()
          ..addAll(previousMessages);
      }
      await _persistLocalMessages();
      if (mounted) {
        _resolveScaffoldMessenger()
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('쪽지 삭제에 실패했습니다. 다시 시도해 주세요.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    }

    try {
      final dynamic res;
      if (remainingForTarget.isNotEmpty) {
        final nextLatest = remainingForTarget.first;
        final priority = (nextLatest['priority'] ?? '일반').toString();
        res = await widget.manager.syscalls.ipcCall(
          'sys-rtdb',
          'sendClassMessage',
          <String, dynamic>{
            'id': (nextLatest['id'] ?? '').toString(),
            'messageId': (nextLatest['id'] ?? '').toString(),
            'schoolCode': widget.manager.schoolId,
            'targetClass': resolvedTarget,
            'text': (nextLatest['text'] ?? '').toString(),
            'message': (nextLatest['text'] ?? '').toString(),
            'body': (nextLatest['text'] ?? '').toString(),
            'sender': (nextLatest['sender'] ?? '교사').toString(),
            'from': (nextLatest['sender'] ?? '교사').toString(),
            'priority': priority,
            'urgent': priority == '긴급',
            'pinned': nextLatest['pinned'] == true,
          },
        );
      } else {
        res = await widget.manager.syscalls.ipcCall(
          'sys-rtdb',
          'deleteClassMessage',
          <String, dynamic>{
            'schoolCode': widget.manager.schoolId,
            'targetClass': resolvedTarget,
          },
        );
      }
      if (res is Map && res['ok'] == false) {
        await rollbackOnFailure();
      }
    } catch (err) {
      debugPrint('[BodockIntegratedModuleView] _deleteLocalMessage error: $err');
      await rollbackOnFailure();
    }
  }

  Future<void> _sendLocalClassMessage([String? presetText]) async {
    if (_sendingClassMessage) return;
    final text = (presetText ?? _msgController.text).trim();
    if (text.isEmpty) return;

    final now = DateTime.now();
    final sender = widget.manager.teacherName.isNotEmpty
        ? widget.manager.teacherName
        : '교사';
    final hasValidClass =
        widget.manager.grade > 0 && widget.manager.classNo > 0;
    final targetClass = (_msgTargetAll || !hasValidClass)
        ? 'ALL'
        : '${widget.manager.grade}-${widget.manager.classNo}';
    final targetLabel = targetClass == 'ALL'
        ? '전체 학급'
        : '${widget.manager.grade}학년 ${widget.manager.classNo}반';
    final msgId = 'msg-${now.millisecondsSinceEpoch}';
    final priority = _msgPriority;
    final pinned = _msgPinned;
    final urgent = priority == '긴급';

    if (mounted) {
      setState(() {
        _sendingClassMessage = true;
        _msgStatusIsError = false;
        _msgStatusMessage = null;
      });
    }

    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-rtdb',
        'sendClassMessage',
        <String, dynamic>{
          'id': msgId,
          'messageId': msgId,
          'schoolCode': widget.manager.schoolId,
          'targetClass': targetClass,
          'text': text,
          'message': text,
          'body': text,
          'sender': sender,
          'from': sender,
          'priority': priority,
          'urgent': urgent,
          'pinned': pinned,
        },
      );

      final isOk = res is Map && res['ok'] == true;
      if (!isOk) {
        final rawErr = res is Map
            ? (res['error']?.toString() ??
                (res['status'] != null ? 'HTTP ${res['status']}' : null))
            : 'unexpected_ipc_response';
        final errText = bodockSanitizeDisplayText(
          rawErr != null
              ? '쪽지 전송에 실패했습니다 (${BodockErrorSanitizer.sanitize(rawErr)}).'
              : null,
          fallback: '쪽지 전송에 실패했습니다. 네트워크 연결을 확인 후 다시 시도해 주세요.',
        );
        if (mounted) {
          setState(() {
            _sendingClassMessage = false;
            _msgStatusIsError = true;
            _msgStatusMessage = errText;
          });
        }
        return;
      }

      final offlineCached = res['offlineCached'] == true;
      if (mounted) {
        setState(() {
          _sendingClassMessage = false;
          _msgStatusIsError = false;
          _msgStatusMessage = offlineCached
              ? '$targetLabel 쪽지를 오프라인 대기열에 저장했습니다.'
              : '${_withEuroParticle(targetLabel)} 쪽지를 실시간 전송했습니다.';
          _localMessages.insert(0, <String, dynamic>{
            'id': msgId,
            'text': text,
            'sender': sender,
            'targetClass': targetClass,
            'priority': priority,
            'pinned': pinned,
            'time':
                '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
          });
          if (presetText == null) {
            _msgController.clear();
          }
        });
        await _persistLocalMessages();
        unawaited(_pollClassMessageAcks());
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sendingClassMessage = false;
          _msgStatusIsError = true;
          _msgStatusMessage = bodockSanitizeDisplayText(
            '쪽지 전송 중 오류가 발생했습니다.',
          );
        });
      }
    }
  }

  Widget _buildClassMsgBody() {
    const priorities = <String>['일반', '중요', '긴급'];
    const filters = <String>['전체', '고정됨', '중요·긴급'];
    const quickTemplates = <String>[
      '조용히 자습해 주세요',
      '다음 시간 교과서를 준비하세요',
      '복도에서 뛰지 말고 이동하세요',
      '교실 정리 및 청소 시간입니다',
    ];

    final filtered = _localMessages.where((m) {
      if (_msgFilter == '고정됨') return m['pinned'] == true;
      if (_msgFilter == '중요·긴급') {
        return m['priority'] == '중요' || m['priority'] == '긴급';
      }
      return true;
    }).toList();

    // Pinned messages float to top
    filtered.sort((a, b) {
      final pa = a['pinned'] == true ? 0 : 1;
      final pb = b['pinned'] == true ? 0 : 1;
      return pa.compareTo(pb);
    });

    Color priorityColor(String priority) => switch (priority) {
          '긴급' => BodockSurfaceTokens.danger,
          '중요' => BodockSurfaceTokens.warning,
          _ => BodockSurfaceTokens.accent,
        };

    return ListView(
      padding: const EdgeInsets.only(top: 24, bottom: 24),
      children: [
        _buildLightCard(
          title: '학급 · 전용실 쪽지 (MsgDock)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Target class & priority & pin selector
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '대상',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (widget.manager.grade > 0 && widget.manager.classNo > 0)
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        key: const Key('bodock_msg_target_class'),
                        label: Text(
                          '${widget.manager.grade}학년 ${widget.manager.classNo}반',
                        ),
                        selected: !_msgTargetAll,
                        onSelected: (_) =>
                            setState(() => _msgTargetAll = false),
                      ),
                    ),
                  SizedBox(
                    height: 44,
                    child: ChoiceChip(
                      key: const Key('bodock_msg_target_all'),
                      label: const Text('전체 학급 (ALL)'),
                      selected: _msgTargetAll ||
                          widget.manager.grade <= 0 ||
                          widget.manager.classNo <= 0,
                      onSelected: (_) => setState(() => _msgTargetAll = true),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Text(
                    '중요도',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  for (final p in priorities)
                    SizedBox(
                      height: 44,
                      child: ChoiceChip(
                        key: Key('bodock_msg_priority_$p'),
                        label: Text(p),
                        selected: _msgPriority == p,
                        onSelected: (_) => setState(() => _msgPriority = p),
                      ),
                    ),
                  SizedBox(
                    height: 44,
                    child: FilterChip(
                      key: const Key('bodock_msg_pin_toggle'),
                      label: const Text('상단 고정'),
                      selected: _msgPinned,
                      onSelected: (v) => setState(() => _msgPinned = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('bodock_msg_input'),
                      controller: _msgController,
                      onSubmitted: (_) => _sendLocalClassMessage(),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                      ),
                      decoration: const InputDecoration(
                        hintText: '학급 또는 전용실에 보낼 쪽지를 입력하세요',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      key: const Key('bodock_msg_send_button'),
                      onPressed:
                          _sendingClassMessage ? null : _sendLocalClassMessage,
                      style: FilledButton.styleFrom(
                        backgroundColor: BodockSurfaceTokens.accent,
                        foregroundColor: BodockSurfaceTokens.onAccent,
                      ),
                      icon: const Icon(Icons.send_rounded, size: 17),
                      label: const Text('전송'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tpl in quickTemplates)
                    ActionChip(
                      label: Text(
                        tpl,
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: _sendingClassMessage
                          ? null
                          : () => _sendLocalClassMessage(tpl),
                    ),
                ],
              ),
              if (_msgStatusMessage != null) ...[
                const SizedBox(height: 10),
                Container(
                  key: const Key('bodock_msg_status_banner'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: (_msgStatusIsError
                            ? BodockSurfaceTokens.danger
                            : BodockSurfaceTokens.success)
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (_msgStatusIsError
                              ? BodockSurfaceTokens.danger
                              : BodockSurfaceTokens.success)
                          .withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    bodockSanitizeDisplayText(_msgStatusMessage),
                    style: TextStyle(
                      color: _msgStatusIsError
                          ? BodockSurfaceTokens.danger
                          : BodockSurfaceTokens.success,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildLightCard(
          title: '전송된 쪽지 (${filtered.length})',
          trailing: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final f in filters)
                ChoiceChip(
                  label: Text(f, style: const TextStyle(fontSize: 12)),
                  selected: _msgFilter == f,
                  onSelected: (_) => setState(() => _msgFilter = f),
                  visualDensity: VisualDensity.compact,
                ),
              TextButton.icon(
                key: const Key('kernel_msg_ack_refresh_btn'),
                onPressed: _pollingMessageAcks
                    ? null
                    : () => unawaited(_pollClassMessageAcks()),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text(
                  '확인 상태 새로고침',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                ),
              ),
            ],
          ),
          child: filtered.isEmpty
              ? const Padding(
                  key: Key('bodock_msg_empty_state'),
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.mark_chat_read_outlined,
                        size: 34,
                        color: BodockSurfaceTokens.textSecondary,
                      ),
                      SizedBox(height: 8),
                      Text(
                        '최근 전송한 쪽지가 없습니다.',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        '위 입력창이나 빠른 문구를 눌러 학급에 안내 메시지를 보내보세요.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    for (final m in filtered)
                      Builder(
                        builder: (_) {
                          final priority = (m['priority'] ?? '일반').toString();
                          final pColor = priorityColor(priority);
                          final pinned = m['pinned'] == true;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: BodockSurfaceTokens.surfaceAlt,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: pinned
                                    ? BodockSurfaceTokens.accent
                                    : (priority == '긴급'
                                        ? BodockSurfaceTokens.danger
                                            .withValues(alpha: 0.55)
                                        : BodockSurfaceTokens.outline),
                                width: pinned ? 1.5 : 1,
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
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: pColor.withValues(alpha: 0.16),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        priority,
                                        style: TextStyle(
                                          color: pColor,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    if (pinned) ...[
                                      const SizedBox(width: 6),
                                      const Icon(
                                        Icons.push_pin_rounded,
                                        size: 14,
                                        color: BodockSurfaceTokens.accent,
                                      ),
                                    ],
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${m['sender'] ?? '교사'} · ${m['time'] ?? ''}',
                                        style: const TextStyle(
                                          color:
                                              BodockSurfaceTokens.textSecondary,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: pinned ? '고정 해제' : '상단 고정',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          _toggleLocalMessagePin(m),
                                      icon: Icon(
                                        pinned
                                            ? Icons.push_pin_rounded
                                            : Icons.push_pin_outlined,
                                        size: 18,
                                        color: pinned
                                            ? BodockSurfaceTokens.accent
                                            : BodockSurfaceTokens.textSecondary,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: '삭제',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          _confirmDeleteLocalMessage(m),
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18,
                                        color:
                                            BodockSurfaceTokens.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  bodockSanitizeDisplayText(
                                    m['text']?.toString(),
                                    fallback: '',
                                  ),
                                  style: const TextStyle(
                                    color: BodockSurfaceTokens.textPrimary,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if ((m['id'] ?? '').toString().trim().isNotEmpty)
                                  _buildKernelMessageAckSection(
                                    (m['id'] ?? '').toString().trim(),
                                  ),
                              ],
                            ),
                          );
                        },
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

    final now = _effectiveNow();
    final filtered = _assessments.where((item) {
      final isDone = item['done'] == true;
      if (effectiveFilter == '전체') return true;
      if (effectiveFilter == '진행 중') return !isDone;
      if (effectiveFilter == '완료') return isDone;
      return (item['subject'] ?? '').toString().trim() == effectiveFilter;
    }).toList()
      ..sort(
        (a, b) => BodockTaskQuickParser.compareByImminence(a, b, now: now),
      );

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
            if (widget.manager.isClassTasksSyncConfigured)
              InkWell(
                key: const Key('bodock_assessment_sync_badge'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => unawaited(_loadAssessments()),
                child: _buildAssessmentStatPill(
                  label: widget.manager.classTasksOfflineFallback
                      ? '오프라인 로컬'
                      : '학급 실시간 공유',
                  value:
                      '${widget.manager.grade}-${widget.manager.classNo}',
                  color: widget.manager.classTasksOfflineFallback
                      ? BodockSurfaceTokens.warning
                      : BodockSurfaceTokens.accent,
                  bgColor: widget.manager.classTasksOfflineFallback
                      ? BodockSurfaceTokens.warning.withValues(alpha: 0.14)
                      : BodockSurfaceTokens.accentSoft,
                ),
              ),
          ],
        ),
        if (total > 0) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: BodockSurfaceTokens.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: BodockSurfaceTokens.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '완료 진행률',
                      style: TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${((doneCount / total) * 100).round()}% ($doneCount/$total)',
                      style: const TextStyle(
                        color: BodockSurfaceTokens.success,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (doneCount / total).clamp(0.0, 1.0),
                    minHeight: 6,
                    backgroundColor: BodockSurfaceTokens.surfaceAlt,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      BodockSurfaceTokens.success,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        _buildLightCard(
          title: '새 수행평가 · 과제 추가',
          trailing: Wrap(
            spacing: 4,
            children: [
              for (final p in const ['높음', '보통', '낮음'])
                ChoiceChip(
                  label: Text(p, style: const TextStyle(fontSize: 11.5)),
                  selected: _taskPriority == p,
                  onSelected: (_) => setState(() => _taskPriority = p),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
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
                      hintText: '예: 내일 수학 시험 준비 · 금요일 3교시 영어 발표',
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
                      hintText: 'D-3 · 2026-12-25',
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
              ListenableBuilder(
                listenable: Listenable.merge(<Listenable>[
                  _taskTitleController,
                  _taskSubjectController,
                  _taskDdayController,
                ]),
                builder: (context, _) {
                  final raw = _taskTitleController.text.trim();
                  if (raw.isEmpty) return const SizedBox.shrink();
                  final parsed = BodockTaskQuickParser.parse(
                    raw,
                    now: _effectiveNow(),
                  );
                  final hints = <String>[];
                  if (_taskSubjectController.text.trim().isEmpty &&
                      parsed.subject != null) {
                    hints.add('과목 ${parsed.subject}');
                  }
                  if (_taskDdayController.text.trim().isEmpty &&
                      parsed.dday != null) {
                    hints.add('기한 ${parsed.dday}');
                  }
                  if (_taskPriority == '보통' && parsed.priority != null) {
                    hints.add('우선순위 ${parsed.priority}');
                  }
                  if (hints.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    key: const Key('bodock_assessment_quick_parse_preview'),
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.auto_awesome_rounded,
                          size: 14,
                          color: BodockSurfaceTokens.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '자동 인식: ${hints.join(' · ')}',
                            style: const TextStyle(
                              color: BodockSurfaceTokens.accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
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
          trailing: doneCount > 0
              ? TextButton.icon(
                  key: const Key('bodock_assessment_clear_done_button'),
                  onPressed: _clearCompletedAssessments,
                  style: TextButton.styleFrom(
                    foregroundColor: BodockSurfaceTokens.textSecondary,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  icon: const Icon(Icons.cleaning_services_outlined, size: 15),
                  label: Text(
                    '완료 삭제 ($doneCount)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              : null,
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
    Key? valueKey,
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
            key: valueKey,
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
    final ddayInfo = BodockTaskQuickParser.computeDdayForItem(
      item,
      now: _effectiveNow(),
    );
    final dday = bodockSanitizeDisplayText(
      ddayInfo.label,
      fallback: '',
    );
    final isOverdue = !isDone && ddayInfo.isOverdue;
    final priority = bodockSanitizeDisplayText(
      item['priority']?.toString(),
      fallback: '보통',
    );
    final priorityColor = switch (priority) {
      '높음' => BodockSurfaceTokens.danger,
      '낮음' => BodockSurfaceTokens.textSecondary,
      _ => BodockSurfaceTokens.accent,
    };

    final itemId = (item['id'] ?? '').toString().trim();
    return Dismissible(
      key: itemId.isNotEmpty ? ValueKey<String>('task_$itemId') : ObjectKey(item),
      direction: DismissDirection.startToEnd,
      background: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: (isDone
                  ? BodockSurfaceTokens.warning
                  : BodockSurfaceTokens.success)
              .withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isDone ? Icons.undo_rounded : Icons.check_circle_outline_rounded,
              size: 18,
              color: isDone
                  ? BodockSurfaceTokens.warning
                  : BodockSurfaceTokens.success,
            ),
            const SizedBox(width: 6),
            Text(
              isDone ? '미완료로 되돌리기' : '완료 처리',
              style: TextStyle(
                color: isDone
                    ? BodockSurfaceTokens.warning
                    : BodockSurfaceTokens.success,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      confirmDismiss: (_) async {
        await _toggleAssessmentDone(item);
        return false;
      },
      child: Opacity(
        opacity: isDone ? 0.62 : 1.0,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color:
                isDone ? BodockSurfaceTokens.surfaceAlt : BodockSurfaceTokens.bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDone
                  ? BodockSurfaceTokens.outline
                  : BodockSurfaceTokens.accent.withValues(alpha: 0.35),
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
                    color: BodockSurfaceTokens.outline,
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
              const SizedBox(width: 6),
              if (!isDone && priority == '높음')
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: priorityColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: priorityColor.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    priority,
                    style: TextStyle(
                      color: priorityColor,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              if (isDone || dday.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isDone
                        ? BodockSurfaceTokens.surfaceAlt
                        : (isOverdue
                                ? BodockSurfaceTokens.danger
                                : BodockSurfaceTokens.warning)
                            .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: isDone
                          ? BodockSurfaceTokens.success.withValues(alpha: 0.45)
                          : (isOverdue
                                  ? BodockSurfaceTokens.danger
                                  : BodockSurfaceTokens.warning)
                              .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    isDone ? '완료' : dday,
                    style: TextStyle(
                      color: isDone
                          ? BodockSurfaceTokens.success
                          : (isOverdue
                              ? BodockSurfaceTokens.danger
                              : BodockSurfaceTokens.warning),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              IconButton(
                key: Key('bodock_assessment_edit_${item['id'] ?? ''}'),
                tooltip: '수정',
                visualDensity: VisualDensity.compact,
                onPressed: () => _showEditAssessmentDialog(item),
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: BodockSurfaceTokens.textSecondary,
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
        ),
      ),
    );
  }

  Widget _buildClockBody() {
    return BodockClockTimerPanel(
      timeSettings: _effectiveTimeSettings,
      schoolName: widget.manager.schoolName,
    );
  }

  Widget _buildRandomBody() {
    return const BodockRandomDicePanel();
  }

  Widget _buildWeeklyTimetableGrid({
    required Map<String, dynamic>? tt,
    required List<dynamic> todayPeriods,
    required int currentWeekday,
    required int currentPeriod,
    Map<int, BodockPeriodSlot> periodSlots = const <int, BodockPeriodSlot>{},
    bool isLoading = false,
    DateTime? weekMonday,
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
    final isPartialTodayOnly = !hasAnyWeekly && todayPeriods.isNotEmpty;
    if (isPartialTodayOnly) {
      final todayIdx = (currentWeekday - 1).clamp(0, 4);
      columns[todayIdx] = todayPeriods;
    }

    final hasAnyScheduledClass = columns.values.any(
      (dayList) => dayList.any((entry) => !_extractTimetableCell(entry).isFree),
    );
    if (!hasAnyScheduledClass) {
      if (isLoading || _schoolDataLoading) {
        return _buildTimetableLoadingState();
      }
      final errMsg = _extractTimetableErrorMessage(tt) ??
          (_timetableWeekOffset != 0
              ? _offsetTimetableErrors[_timetableWeekOffset]
              : null);
      return _buildTimetableEmptyState(
        isWeekly: true,
        errorMessage: errMsg,
      );
    }

    // Index every weekday by explicit period number so free periods never shift rows.
    final Map<int, Map<int, dynamic>> indexedByDay = {
      for (var d = 0; d < 5; d++) d: _indexPeriodsByNumber(columns[d]!),
    };

    var maxPeriods = 6;
    for (final dayMap in indexedByDay.values) {
      for (final pKey in dayMap.keys) {
        if (pKey > maxPeriods) maxPeriods = pKey;
      }
    }
    if (maxPeriods > 10) maxPeriods = 10;

    final todayCol = currentWeekday >= 1 && currentWeekday <= 5
        ? currentWeekday - 1
        : -1;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 760;
        final needsHorizontalScroll = constraints.maxWidth < 560;
        final periodColWidth = compact ? 58.0 : 68.0;

        final table = ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Table(
            key: const Key('bodock_timetable_weekly_grid'),
            border: TableBorder.all(
              color: BodockSurfaceTokens.outline,
              borderRadius: BorderRadius.circular(12),
            ),
            columnWidths: {
              0: FixedColumnWidth(periodColWidth),
              1: const FlexColumnWidth(1),
              2: const FlexColumnWidth(1),
              3: const FlexColumnWidth(1),
              4: const FlexColumnWidth(1),
              5: const FlexColumnWidth(1),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                decoration: const BoxDecoration(
                  color: BodockSurfaceTokens.surfaceAlt,
                ),
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    child: Text(
                      '교시',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: BodockSurfaceTokens.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (var d = 0; d < 5; d++)
                    Container(
                      color: d == todayCol
                          ? BodockSurfaceTokens.accentSoft
                          : null,
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 4,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                dayLabels[d],
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: d == todayCol
                                      ? BodockSurfaceTokens.accent
                                      : BodockSurfaceTokens.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (d == todayCol) ...[
                                const SizedBox(width: 4),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: BodockSurfaceTokens.accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (weekMonday != null) ...[
                            const SizedBox(height: 2),
                            Builder(
                              builder: (_) {
                                final dayDate =
                                    weekMonday.add(Duration(days: d));
                                return Text(
                                  '${dayDate.month}/${dayDate.day}',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: d == todayCol
                                        ? BodockSurfaceTokens.accent
                                        : BodockSurfaceTokens.textSecondary,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
              for (var periodNo = 1; periodNo <= maxPeriods; periodNo++)
                TableRow(
                  children: [
                    Container(
                      color: periodNo == currentPeriod
                          ? BodockSurfaceTokens.accentSoft
                          : BodockSurfaceTokens.surface,
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 4,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$periodNo교시',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: periodNo == currentPeriod
                                  ? BodockSurfaceTokens.accent
                                  : BodockSurfaceTokens.textPrimary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (periodSlots[periodNo] != null)
                            Text(
                              periodSlots[periodNo]!.startText,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 10,
                              ),
                            ),
                        ],
                      ),
                    ),
                    for (var d = 0; d < 5; d++)
                      Builder(
                        builder: (_) {
                          final cell = _extractTimetableCell(
                            indexedByDay[d]![periodNo],
                          );
                          final isActive =
                              d == todayCol && periodNo == currentPeriod;
                          final isTodayCol = d == todayCol;
                          return Container(
                            key: Key('bodock_timetable_cell_${d}_$periodNo'),
                            constraints: BoxConstraints(
                              minHeight: compact ? 50 : 56,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? BodockSurfaceTokens.accentSoft
                                  : (isTodayCol
                                      ? BodockSurfaceTokens.accentSoft
                                          .withValues(alpha: 0.35)
                                      : BodockSurfaceTokens.surface),
                              border: isActive
                                  ? Border.all(
                                      color: BodockSurfaceTokens.accent,
                                      width: 1.5,
                                    )
                                  : null,
                            ),
                            padding: EdgeInsets.symmetric(
                              horizontal: compact ? 5 : 8,
                              vertical: compact ? 6 : 8,
                            ),
                            alignment: Alignment.center,
                            child: cell.isFree
                                ? const Text(
                                    '-',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: BodockSurfaceTokens.textSecondary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  )
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        cell.subject,
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: isActive
                                              ? BodockSurfaceTokens.accent
                                              : BodockSurfaceTokens.textPrimary,
                                          fontSize: compact ? 12 : 12.5,
                                          fontWeight: FontWeight.w800,
                                          height: 1.2,
                                        ),
                                      ),
                                      if (cell.teacher.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          cell.teacher,
                                          textAlign: TextAlign.center,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: isActive
                                                ? BodockSurfaceTokens.accent
                                                    .withValues(alpha: 0.85)
                                                : BodockSurfaceTokens
                                                    .textSecondary,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            height: 1.15,
                                          ),
                                        ),
                                      ],
                                      if (cell.room.isNotEmpty) ...[
                                        const SizedBox(height: 1),
                                        Text(
                                          cell.room,
                                          textAlign: TextAlign.center,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: BodockSurfaceTokens.textSecondary,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                          );
                        },
                      ),
                  ],
                ),
            ],
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isPartialTodayOnly) ...[
              Container(
                key: const Key('bodock_timetable_partial_week_banner'),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: BodockSurfaceTokens.surfaceAlt,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BodockSurfaceTokens.outline),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: BodockSurfaceTokens.textSecondary,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '주간 전체 시간표를 불러오지 못해 오늘 시간표만 표시합니다.',
                        style: TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (needsHorizontalScroll)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: 560, child: table),
              )
            else
              table,
          ],
        );
      },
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

    final classTools = <({
      String id,
      String title,
      String subtitle,
      String badge,
      IconData icon,
      Color color,
    })>[
      (
        id: 'pendock',
        title: '판서 캔버스',
        subtitle: '전자칠판 판서 · 형광펜',
        badge: '바로 실행',
        icon: Icons.draw_rounded,
        color: const Color(0xFF10B981),
      ),
      (
        id: 'clock',
        title: '시계 · 타이머',
        subtitle: '교시 시계 · 수업 타이머',
        badge: '실시간',
        icon: Icons.timer_rounded,
        color: const Color(0xFF06B6D4),
      ),
      (
        id: 'random',
        title: '랜덤 추첨',
        subtitle: '발표자 뽑기 · 주사위',
        badge: '수업 도구',
        icon: Icons.casino_rounded,
        color: const Color(0xFFA855F7),
      ),
      (
        id: 'cloud',
        title: '클라우드 자료',
        subtitle: '드라이브 교안 · PDF',
        badge: _isDriveConnected ? '${_driveFiles.length}개' : '연결 필요',
        icon: Icons.cloud_done_rounded,
        color: const Color(0xFF3B82F6),
      ),
    ];

    final manageTools = <({
      String id,
      String title,
      String subtitle,
      String badge,
      IconData icon,
      Color color,
    })>[
      (
        id: 'timetable',
        title: '시간표',
        subtitle: '오늘 · 주간 시간표',
        badge: rawPeriods.isNotEmpty ? '${rawPeriods.length}교시' : '미등록',
        icon: Icons.calendar_view_week_rounded,
        color: const Color(0xFF6366F1),
      ),
      (
        id: 'meal',
        title: '오늘 급식',
        subtitle: 'NEIS 식단 · 알레르기',
        badge: mealDishes.isNotEmpty ? '${mealDishes.length}가지' : '미등록',
        icon: Icons.restaurant_rounded,
        color: const Color(0xFFF59E0B),
      ),
      (
        id: 'meal-call',
        title: '급식 호출',
        subtitle: '반별 급식실 이동 알림',
        badge: '${_mealCallHistory.length}건',
        icon: Icons.notifications_active_rounded,
        color: const Color(0xFFF97316),
      ),
      (
        id: 'assessment',
        title: '수행평가',
        subtitle: '과제 · 체크리스트',
        badge: '${_assessments.length}건',
        icon: Icons.assignment_turned_in_rounded,
        color: const Color(0xFFEC4899),
      ),
      (
        id: 'class-msg',
        title: '학급 쪽지',
        subtitle: '교실 안내 · 긴급 알림',
        badge: '${_localMessages.length}건',
        icon: Icons.campaign_rounded,
        color: const Color(0xFF0EA5E9),
      ),
    ];

    final visibleTools = _teacherHubTab == 0 ? classTools : manageTools;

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
            key: const Key('bodock_teacher_hub_refresh_button'),
            onPressed: _schoolDataLoading
                ? null
                : () => unawaited(_refreshTeacherHubStats(includeRemote: true)),
            style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('동기화'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    value: rawPeriods.isNotEmpty
                        ? '${rawPeriods.length}교시'
                        : '미등록',
                    valueKey: const Key('bodock_teacher_stat_timetable'),
                    color: BodockSurfaceTokens.accent,
                    bgColor: BodockSurfaceTokens.accentSoft,
                  ),
                  _buildAssessmentStatPill(
                    label: '오늘 급식',
                    value: mealDishes.isNotEmpty
                        ? '${mealDishes.length}가지 메뉴'
                        : '미등록',
                    valueKey: const Key('bodock_teacher_stat_meal'),
                    color: BodockSurfaceTokens.success,
                    bgColor: BodockSurfaceTokens.surfaceAlt,
                  ),
                  _buildAssessmentStatPill(
                    label: _isDedicatedRoomContext ? '전용실 공지' : '학급 공지',
                    value: '${_roomNotices.length}건',
                    valueKey: const Key('bodock_teacher_stat_notices'),
                    color: BodockSurfaceTokens.warning,
                    bgColor: BodockSurfaceTokens.warning.withValues(alpha: 0.14),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Boardest-style [수업 도구 / 학급 관리] segmented tab bar
              Row(
                children: [
                  SizedBox(
                    height: 44,
                    child: ChoiceChip(
                      key: const Key('bodock_teacher_tab_class'),
                      label: const Text('수업 도구'),
                      selected: _teacherHubTab == 0,
                      onSelected: (_) {
                        setState(() => _teacherHubTab = 0);
                        unawaited(_refreshTeacherHubStats(includeRemote: false));
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 44,
                    child: ChoiceChip(
                      key: const Key('bodock_teacher_tab_manage'),
                      label: const Text('학급 관리'),
                      selected: _teacherHubTab == 1,
                      onSelected: (_) {
                        setState(() => _teacherHubTab = 1);
                        unawaited(_refreshTeacherHubStats(includeRemote: false));
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 780
                      ? 4
                      : (constraints.maxWidth >= 480 ? 2 : 1);
                  const spacing = 10.0;
                  final cardWidth =
                      (constraints.maxWidth - spacing * (cols - 1)) / cols;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final tool in visibleTools)
                        SizedBox(
                          width: cardWidth,
                          child: Material(
                            color: BodockSurfaceTokens.surfaceAlt,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: tool.color.withValues(alpha: 0.35),
                              ),
                            ),
                            child: InkWell(
                              key: Key('bodock_teacher_tool_${tool.id}'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: () =>
                                  widget.manager.syscalls.openModule(tool.id),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 38,
                                          height: 38,
                                          decoration: BoxDecoration(
                                            color: tool.color
                                                .withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          child: Icon(
                                            tool.icon,
                                            color: tool.color,
                                            size: 20,
                                          ),
                                        ),
                                        const Spacer(),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: tool.color
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            tool.badge,
                                            key: Key(
                                              'bodock_teacher_badge_${tool.id}',
                                            ),
                                            style: TextStyle(
                                              color: tool.color,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      tool.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: BodockSurfaceTokens.textPrimary,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      tool.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color:
                                            BodockSurfaceTokens.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_isDedicatedRoomContext)
          _buildDedicatedRoomNoticesCard(title: '전용실 공지 관리')
        else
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
                    SizedBox(
                      height: 48,
                      child: FilledButton(
                        key: const Key('bodock_teacher_notice_submit'),
                        onPressed: () => _saveRoomNotice(_noticeController.text),
                        style: FilledButton.styleFrom(
                          backgroundColor: BodockSurfaceTokens.accent,
                          foregroundColor: BodockSurfaceTokens.onAccent,
                        ),
                        child: const Text('공지 등록'),
                      ),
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
                  for (var i = 0; i < _roomNotices.length && i < 8; i++)
                    Builder(
                      builder: (_) {
                        final n = _roomNotices[i];
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: BodockSurfaceTokens.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border:
                                Border.all(color: BodockSurfaceTokens.outline),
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
                                    n.legacyText,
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
                                '${bodockSanitizeDisplayText(n.sender, fallback: '관리자')} · ${bodockSanitizeDisplayText(n.time, fallback: '')}',
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textSecondary,
                                  fontSize: 11,
                                ),
                              ),
                              IconButton(
                                key: Key('bodock_teacher_notice_edit_$i'),
                                tooltip: '공지 수정',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _editRoomNotice(i),
                                icon: const Icon(
                                  Icons.edit_outlined,
                                  size: 17,
                                  color: BodockSurfaceTokens.textSecondary,
                                ),
                              ),
                              IconButton(
                                key: Key('bodock_teacher_notice_delete_$i'),
                                tooltip: '공지 삭제',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _deleteRoomNotice(i),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 17,
                                  color: BodockSurfaceTokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildDedicatedRoomNoticesCard({
    String title = '전용실 공지 관리',
  }) {
    final roomLabel = widget.manager.roomId.trim();
    final headerTitle =
        roomLabel.isNotEmpty ? '$title · $roomLabel' : title;
    return _buildLightCard(
      title: headerTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('bodock_room_notice_title_input'),
            controller: _roomNoticeTitleController,
            decoration: InputDecoration(
              hintText: '공지 제목 (예: 3교시 음악실 준비물 안내)',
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
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('bodock_room_notice_content_input'),
            controller: _roomNoticeContentController,
            maxLines: 2,
            minLines: 1,
            decoration: InputDecoration(
              hintText: '공지 내용 (예: 악보와 리코더를 반드시 지참하세요)',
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
            onSubmitted: (_) => _saveDedicatedRoomNotice(),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('bodock_room_notice_target_input'),
                  controller: _roomNoticeTargetController,
                  decoration: InputDecoration(
                    hintText: '대상 (예: 전체 / 2학년)',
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
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('bodock_room_notice_period_input'),
                  controller: _roomNoticePeriodController,
                  decoration: InputDecoration(
                    hintText: '기간 (예: 오늘 / 12/20~12/22)',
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
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 44,
                child: FilledButton(
                  key: const Key('bodock_room_notice_submit'),
                  onPressed: _saveDedicatedRoomNotice,
                  style: FilledButton.styleFrom(
                    backgroundColor: BodockSurfaceTokens.accent,
                    foregroundColor: BodockSurfaceTokens.onAccent,
                  ),
                  child: const Text('공지 등록'),
                ),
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
            for (var i = 0; i < _roomNotices.length && i < 10; i++)
              Builder(
                builder: (_) {
                  final n = _roomNotices[i];
                  final safeTitle = bodockSanitizeDisplayText(
                    n.title,
                    fallback: '',
                  );
                  final safeContent = bodockSanitizeDisplayText(
                    n.content,
                    fallback: '',
                  );
                  final safeTarget = bodockSanitizeDisplayText(
                    n.target,
                    fallback: '',
                  );
                  final safePeriod = bodockSanitizeDisplayText(
                    n.period,
                    fallback: '',
                  );
                  return Container(
                    key: Key('bodock_room_notice_item_$i'),
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color:
                          BodockSurfaceTokens.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color:
                            BodockSurfaceTokens.warning.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.campaign_rounded,
                            color: BodockSurfaceTokens.warning,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (safeTitle.isNotEmpty)
                                Text(
                                  safeTitle,
                                  style: const TextStyle(
                                    color: BodockSurfaceTokens.textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              if (safeContent.isNotEmpty)
                                Padding(
                                  padding: EdgeInsets.only(
                                    top: safeTitle.isNotEmpty ? 3 : 0,
                                  ),
                                  child: Text(
                                    safeContent,
                                    style: TextStyle(
                                      color: BodockSurfaceTokens.textPrimary,
                                      fontSize: 13,
                                      fontWeight: safeTitle.isNotEmpty
                                          ? FontWeight.w500
                                          : FontWeight.w600,
                                    ),
                                  ),
                                ),
                              if (safeTarget.isNotEmpty ||
                                  safePeriod.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if (safeTarget.isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: BodockSurfaceTokens.accent
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            '대상: $safeTarget',
                                            style: const TextStyle(
                                              color: BodockSurfaceTokens.accent,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      if (safePeriod.isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: BodockSurfaceTokens.surface,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color:
                                                  BodockSurfaceTokens.outline,
                                            ),
                                          ),
                                          child: Text(
                                            '기간: $safePeriod',
                                            style: const TextStyle(
                                              color: BodockSurfaceTokens
                                                  .textSecondary,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              const SizedBox(height: 4),
                              Text(
                                '${bodockSanitizeDisplayText(n.sender, fallback: '관리자')} · ${bodockSanitizeDisplayText(n.time, fallback: '')}',
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textSecondary,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          key: Key('bodock_room_notice_edit_$i'),
                          tooltip: '공지 수정',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _editDedicatedRoomNotice(i),
                          icon: const Icon(
                            Icons.edit_outlined,
                            size: 17,
                            color: BodockSurfaceTokens.textSecondary,
                          ),
                        ),
                        IconButton(
                          key: Key('bodock_room_notice_delete_$i'),
                          tooltip: '공지 삭제',
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              _confirmDeleteDedicatedRoomNotice(i),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: BodockSurfaceTokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
        ],
      ),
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

class _BodockEditNoticeDialog extends StatefulWidget {
  const _BodockEditNoticeDialog({required this.initialText});

  final String initialText;

  @override
  State<_BodockEditNoticeDialog> createState() =>
      _BodockEditNoticeDialogState();
}

class _BodockEditNoticeDialogState extends State<_BodockEditNoticeDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('학급 공지 수정'),
      content: TextField(
        key: const Key('bodock_teacher_notice_edit_input'),
        controller: _controller,
        autofocus: true,
        maxLines: 3,
        minLines: 1,
        decoration: const InputDecoration(
          hintText: '수정할 공지 내용을 입력하세요',
          isDense: true,
        ),
        onSubmitted: (v) {
          final trimmed = v.trim();
          if (trimmed.isNotEmpty) {
            Navigator.of(context).pop(trimmed);
          }
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_teacher_notice_edit_save'),
          onPressed: () {
            final trimmed = _controller.text.trim();
            if (trimmed.isEmpty) return;
            Navigator.of(context).pop(trimmed);
          },
          child: const Text('저장'),
        ),
      ],
    );
  }
}

class _BodockEditDedicatedRoomNoticeDialog extends StatefulWidget {
  const _BodockEditDedicatedRoomNoticeDialog({required this.initialNotice});

  final BodockRoomNotice initialNotice;

  @override
  State<_BodockEditDedicatedRoomNoticeDialog> createState() =>
      _BodockEditDedicatedRoomNoticeDialogState();
}

class _BodockEditDedicatedRoomNoticeDialogState
    extends State<_BodockEditDedicatedRoomNoticeDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  late final TextEditingController _targetCtrl;
  late final TextEditingController _periodCtrl;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.initialNotice.title);
    _contentCtrl = TextEditingController(text: widget.initialNotice.content);
    _targetCtrl = TextEditingController(text: widget.initialNotice.target);
    _periodCtrl = TextEditingController(text: widget.initialNotice.period);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _targetCtrl.dispose();
    _periodCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    final content = _contentCtrl.text.trim();
    if (title.isEmpty && content.isEmpty) return;
    Navigator.of(context).pop(
      widget.initialNotice.copyWith(
        title: title,
        content: content,
        target: _targetCtrl.text.trim(),
        period: _periodCtrl.text.trim(),
        schemaVersion: BodockRoomNotice.currentSchemaVersion,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('전용실 공지 수정'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('bodock_room_notice_edit_title'),
              controller: _titleCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '제목',
                hintText: '공지 제목을 입력하세요',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('bodock_room_notice_edit_content'),
              controller: _contentCtrl,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(
                labelText: '내용',
                hintText: '공지 내용을 입력하세요',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('bodock_room_notice_edit_target'),
              controller: _targetCtrl,
              decoration: const InputDecoration(
                labelText: '대상',
                hintText: '예: 전체 / 2학년',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('bodock_room_notice_edit_period'),
              controller: _periodCtrl,
              decoration: const InputDecoration(
                labelText: '기간',
                hintText: '예: 오늘 / 12/20~12/22',
                isDense: true,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_room_notice_edit_save'),
          onPressed: _submit,
          child: const Text('저장'),
        ),
      ],
    );
  }
}

class _BodockEditAssessmentDialog extends StatefulWidget {
  const _BodockEditAssessmentDialog({
    required this.initialSubject,
    required this.initialTitle,
    required this.initialDday,
    required this.initialPriority,
  });

  final String initialSubject;
  final String initialTitle;
  final String initialDday;
  final String initialPriority;

  @override
  State<_BodockEditAssessmentDialog> createState() =>
      _BodockEditAssessmentDialogState();
}

class _BodockEditAssessmentDialogState
    extends State<_BodockEditAssessmentDialog> {
  late final TextEditingController _subjectCtrl;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _ddayCtrl;
  late String _selectedPriority;

  @override
  void initState() {
    super.initState();
    _subjectCtrl = TextEditingController(text: widget.initialSubject);
    _titleCtrl = TextEditingController(text: widget.initialTitle);
    _ddayCtrl = TextEditingController(text: widget.initialDday);
    _selectedPriority =
        const ['높음', '보통', '낮음'].contains(widget.initialPriority)
            ? widget.initialPriority
            : '보통';
  }

  @override
  void dispose() {
    _subjectCtrl.dispose();
    _titleCtrl.dispose();
    _ddayCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('수행평가 · 과제 수정'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('bodock_assessment_edit_subject'),
              controller: _subjectCtrl,
              decoration: const InputDecoration(
                labelText: '과목',
                hintText: '예: 수학',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('bodock_assessment_edit_title'),
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: '수행평가 · 과제 내용',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('bodock_assessment_edit_dday'),
              controller: _ddayCtrl,
              decoration: const InputDecoration(
                labelText: 'D-Day / 기한 (선택)',
                hintText: '미입력 시 기한 없음',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              children: [
                for (final p in const ['높음', '보통', '낮음'])
                  ChoiceChip(
                    label: Text(p, style: const TextStyle(fontSize: 12)),
                    selected: _selectedPriority == p,
                    onSelected: (_) => setState(() => _selectedPriority = p),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_assessment_edit_save'),
          onPressed: () {
            if (_titleCtrl.text.trim().isEmpty) return;
            Navigator.of(context).pop(<String, String>{
              'subject': _subjectCtrl.text.trim(),
              'title': _titleCtrl.text.trim(),
              'dday': _ddayCtrl.text.trim(),
              'priority': _selectedPriority,
            });
          },
          child: const Text('저장'),
        ),
      ],
    );
  }
}


class _BodockMealCallRangeSettingsDialog extends StatefulWidget {
  const _BodockMealCallRangeSettingsDialog({
    required this.initialMinGrade,
    required this.initialMaxGrade,
    required this.initialMaxClass,
  });

  final int initialMinGrade;
  final int initialMaxGrade;
  final int initialMaxClass;

  @override
  State<_BodockMealCallRangeSettingsDialog> createState() =>
      _BodockMealCallRangeSettingsDialogState();
}

class _BodockMealCallRangeSettingsDialogState
    extends State<_BodockMealCallRangeSettingsDialog> {
  late int _minGrade;
  late int _maxGrade;
  late final TextEditingController _maxClassCtrl;

  @override
  void initState() {
    super.initState();
    _minGrade = widget.initialMinGrade.clamp(1, 6);
    _maxGrade = widget.initialMaxGrade.clamp(_minGrade, 6);
    _maxClassCtrl = TextEditingController(
      text: widget.initialMaxClass.clamp(1, 30).toString(),
    );
  }

  @override
  void dispose() {
    _maxClassCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('급식 호출 학년 · 반 범위 설정'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '학교급 빠른 선택',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  key: const Key('bodock_mealcall_preset_elementary'),
                  label: const Text('초등학교 (1~6학년)'),
                  selected: _minGrade == 1 && _maxGrade == 6,
                  onSelected: (_) => setState(() {
                    _minGrade = 1;
                    _maxGrade = 6;
                  }),
                ),
                ChoiceChip(
                  key: const Key('bodock_mealcall_preset_secondary'),
                  label: const Text('중·고등학교 (1~3학년)'),
                  selected: _minGrade == 1 && _maxGrade == 3,
                  onSelected: (_) => setState(() {
                    _minGrade = 1;
                    _maxGrade = 3;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '시작 학년',
                      isDense: true,
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        key: const Key('bodock_mealcall_min_grade_dropdown'),
                        value: _minGrade,
                        isDense: true,
                        isExpanded: true,
                        items: [
                          for (var g = 1; g <= 6; g++)
                            DropdownMenuItem<int>(
                              value: g,
                              child: Text('$g학년'),
                            ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            _minGrade = v;
                            if (_maxGrade < _minGrade) _maxGrade = _minGrade;
                          });
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: '끝 학년',
                      isDense: true,
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        key: const Key('bodock_mealcall_max_grade_dropdown'),
                        value: _maxGrade,
                        isDense: true,
                        isExpanded: true,
                        items: [
                          for (var g = _minGrade; g <= 6; g++)
                            DropdownMenuItem<int>(
                              value: g,
                              child: Text('$g학년'),
                            ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() => _maxGrade = v);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('bodock_mealcall_max_class_input'),
              controller: _maxClassCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '최대 반 수 (1~30)',
                hintText: '예: 10 (기본값 15)',
                isDense: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_mealcall_range_save_button'),
          onPressed: () {
            final parsedClass = int.tryParse(_maxClassCtrl.text.trim()) ??
                widget.initialMaxClass;
            Navigator.of(context).pop(<String, int>{
              'minGrade': _minGrade,
              'maxGrade': _maxGrade,
              'maxClass': parsedClass.clamp(1, 30),
            });
          },
          child: const Text('저장'),
        ),
      ],
    );
  }
}

class _BodockTimeSettingsDialog extends StatefulWidget {
  const _BodockTimeSettingsDialog({required this.initial});

  final BodockTimeSettings initial;

  @override
  State<_BodockTimeSettingsDialog> createState() =>
      _BodockTimeSettingsDialogState();
}

class _BodockTimeSettingsDialogState extends State<_BodockTimeSettingsDialog> {
  late final TextEditingController _firstStartCtrl;
  late final TextEditingController _lessonDurCtrl;
  late final TextEditingController _breakDurCtrl;
  late final TextEditingController _lunchDurCtrl;
  late final TextEditingController _lunchAfterCtrl;
  late final TextEditingController _morningStartCtrl;
  late final TextEditingController _morningEndCtrl;
  late final TextEditingController _afternoonStartCtrl;
  late final TextEditingController _afternoonEndCtrl;

  @override
  void initState() {
    super.initState();
    final c = widget.initial;
    _firstStartCtrl = TextEditingController(text: c.firstPeriodStart);
    _lessonDurCtrl = TextEditingController(text: '${c.lessonDuration}');
    _breakDurCtrl = TextEditingController(text: '${c.breakDuration}');
    _lunchDurCtrl = TextEditingController(text: '${c.lunchDuration}');
    _lunchAfterCtrl = TextEditingController(text: '${c.lunchAfterPeriod}');
    _morningStartCtrl = TextEditingController(text: c.morningAssemblyStart);
    _morningEndCtrl = TextEditingController(text: c.morningAssemblyEnd);
    _afternoonStartCtrl = TextEditingController(text: c.afternoonAssemblyStart);
    _afternoonEndCtrl = TextEditingController(text: c.afternoonAssemblyEnd);
  }

  @override
  void dispose() {
    _firstStartCtrl.dispose();
    _lessonDurCtrl.dispose();
    _breakDurCtrl.dispose();
    _lunchDurCtrl.dispose();
    _lunchAfterCtrl.dispose();
    _morningStartCtrl.dispose();
    _morningEndCtrl.dispose();
    _afternoonStartCtrl.dispose();
    _afternoonEndCtrl.dispose();
    super.dispose();
  }

  String _validHm(String raw, String fallback) {
    final t = raw.trim();
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(t);
    if (m == null) return fallback;
    final h = int.tryParse(m.group(1)!) ?? -1;
    final min = int.tryParse(m.group(2)!) ?? -1;
    if (h < 0 || h > 23 || min < 0 || min > 59) return fallback;
    return '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';
  }

  BodockTimeSettings _buildDraft() {
    final c = widget.initial;
    return c.copyWith(
      firstPeriodStart: _validHm(_firstStartCtrl.text, c.firstPeriodStart),
      lessonDuration:
          (int.tryParse(_lessonDurCtrl.text.trim()) ?? c.lessonDuration)
              .clamp(20, 90),
      breakDuration:
          (int.tryParse(_breakDurCtrl.text.trim()) ?? c.breakDuration)
              .clamp(0, 30),
      lunchDuration:
          (int.tryParse(_lunchDurCtrl.text.trim()) ?? c.lunchDuration)
              .clamp(20, 120),
      lunchAfterPeriod:
          (int.tryParse(_lunchAfterCtrl.text.trim()) ?? c.lunchAfterPeriod)
              .clamp(1, 7),
      morningAssemblyStart:
          _validHm(_morningStartCtrl.text, c.morningAssemblyStart),
      morningAssemblyEnd:
          _validHm(_morningEndCtrl.text, c.morningAssemblyEnd),
      afternoonAssemblyStart:
          _validHm(_afternoonStartCtrl.text, c.afternoonAssemblyStart),
      afternoonAssemblyEnd:
          _validHm(_afternoonEndCtrl.text, c.afternoonAssemblyEnd),
    );
  }

  void _resetToDefaults() {
    const defaults = BodockTimeSettings();
    _firstStartCtrl.text = defaults.firstPeriodStart;
    _lessonDurCtrl.text = '${defaults.lessonDuration}';
    _breakDurCtrl.text = '${defaults.breakDuration}';
    _lunchDurCtrl.text = '${defaults.lunchDuration}';
    _lunchAfterCtrl.text = '${defaults.lunchAfterPeriod}';
    _morningStartCtrl.text = defaults.morningAssemblyStart;
    _morningEndCtrl.text = defaults.morningAssemblyEnd;
    _afternoonStartCtrl.text = defaults.afternoonAssemblyStart;
    _afternoonEndCtrl.text = defaults.afternoonAssemblyEnd;
    setState(() {});
  }

  Widget _field(
    String label,
    TextEditingController ctrl, {
    Key? key,
    String? hint,
    bool numeric = false,
  }) {
    return TextField(
      key: key,
      controller: ctrl,
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      onChanged: (_) => setState(() {}),
      style: const TextStyle(
        color: BodockSurfaceTokens.textPrimary,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
      ),
    );
  }

  void _handleResetPressed() {
    FocusScope.of(context).unfocus();
    _resetToDefaults();
  }

  void _handleCancelPressed() {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  void _handleSavePressed() {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(_buildDraft());
  }

  @override
  Widget build(BuildContext context) {
    final draft = _buildDraft();
    final previewSlots = BodockBellScheduleCalculator.generatePeriodRanges(
      draft,
      periodCount: 7,
    ).where((s) => s.isClassPeriod).toList();
    final viewport = MediaQuery.sizeOf(context);
    final maxDialogHeight = (viewport.height - 48).clamp(320.0, 660.0);

    return Dialog(
      key: const Key('bodock_time_settings_dialog'),
      backgroundColor: BodockSurfaceTokens.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: BodockSurfaceTokens.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: maxDialogHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 20, 22, 12),
              child: Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    color: BodockSurfaceTokens.accent,
                    size: 20,
                  ),
                  SizedBox(width: 8),
                  Text(
                    '교시 시정표 설정',
                    style: TextStyle(
                      color: BodockSurfaceTokens.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ClipRect(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _field(
                              '1교시 시작 (HH:MM)',
                              _firstStartCtrl,
                              key: const Key('bodock_ts_first_period_start'),
                              hint: '08:40',
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _field(
                              '수업 시간 (분)',
                              _lessonDurCtrl,
                              key: const Key('bodock_ts_lesson_duration'),
                              hint: '45',
                              numeric: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _field(
                              '쉬는 시간 (분)',
                              _breakDurCtrl,
                              key: const Key('bodock_ts_break_duration'),
                              hint: '10',
                              numeric: true,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _field(
                              '점심 시간 (분)',
                              _lunchDurCtrl,
                              key: const Key('bodock_ts_lunch_duration'),
                              hint: '50',
                              numeric: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _field(
                        '점심 전 교시 (예: 4교시 후 점심)',
                        _lunchAfterCtrl,
                        key: const Key('bodock_ts_lunch_after_period'),
                        hint: '4',
                        numeric: true,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _field(
                              '아침 조회 시작',
                              _morningStartCtrl,
                              hint: '08:25',
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _field(
                              '아침 조회 종료',
                              _morningEndCtrl,
                              hint: '08:40',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _field(
                              '종례 시작',
                              _afternoonStartCtrl,
                              hint: '16:10',
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _field(
                              '종례 종료',
                              _afternoonEndCtrl,
                              hint: '16:30',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: BodockSurfaceTokens.surfaceAlt,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '미리보기 (1~7교시)',
                              style: TextStyle(
                                color: BodockSurfaceTokens.textSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final slot in previewSlots)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: BodockSurfaceTokens.surface,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: BodockSurfaceTokens.outline,
                                      ),
                                    ),
                                    child: Text(
                                      '${slot.period}교시 ${slot.startText}~${slot.endText}',
                                      style: const TextStyle(
                                        color: BodockSurfaceTokens.textPrimary,
                                        fontSize: 11.5,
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
              ),
            ),
            const Divider(height: 1, color: BodockSurfaceTokens.outline),
            Material(
              color: BodockSurfaceTokens.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const Key('bodock_time_settings_reset_button'),
                      onPressed: _handleResetPressed,
                      child: const Text('기본값'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      key: const Key('bodock_time_settings_cancel_button'),
                      onPressed: _handleCancelPressed,
                      child: const Text('취소'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('bodock_time_settings_save_button'),
                      onPressed: _handleSavePressed,
                      child: const Text('저장'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Stateful dialog for adding/editing TBP textbook links so both
/// [TextEditingController] instances are disposed cleanly with the route.
class _BodockTbpLinkFormDialog extends StatefulWidget {
  const _BodockTbpLinkFormDialog({
    required this.isEdit,
    required this.initialTitle,
    required this.initialUrl,
  });

  final bool isEdit;
  final String initialTitle;
  final String initialUrl;

  @override
  State<_BodockTbpLinkFormDialog> createState() =>
      _BodockTbpLinkFormDialogState();
}

class _BodockTbpLinkFormDialogState extends State<_BodockTbpLinkFormDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _urlCtrl;
  late final FocusNode _titleFocusNode;
  late final FocusNode _urlFocusNode;
  String? _urlError;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.initialTitle);
    _urlCtrl = TextEditingController(text: widget.initialUrl);
    _titleFocusNode = FocusNode(debugLabel: 'tbp_link_title');
    _urlFocusNode = FocusNode(debugLabel: 'tbp_link_url');
  }

  @override
  void dispose() {
    _titleFocusNode.dispose();
    _urlFocusNode.dispose();
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmedUrl = _urlCtrl.text.trim();
    if (!BodockTbpLink.isValidTbpUrl(trimmedUrl)) {
      setState(() => _urlError = '유효한 http(s) TBP 링크를 입력해 주세요.');
      _urlFocusNode.requestFocus();
      return;
    }
    Navigator.of(context).pop((
      title: _titleCtrl.text.trim(),
      url: trimmedUrl,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('bodock_add_tbp_dialog'),
      title: Text(
        widget.isEdit ? 'TBP 스마트 교과서 링크 수정' : 'TBP 스마트 교과서 링크 추가',
      ),
      content: SizedBox(
        width: 420,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FocusTraversalOrder(
                order: const NumericFocusOrder(1),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => _titleFocusNode.requestFocus(),
                  child: TextField(
                    key: const Key('bodock_tbp_title_input'),
                    controller: _titleCtrl,
                    focusNode: _titleFocusNode,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _urlFocusNode.requestFocus(),
                    decoration: const InputDecoration(
                      labelText: '교과서 이름',
                      hintText: '예: 중2 국어 2-1 (지학사)',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FocusTraversalOrder(
                order: const NumericFocusOrder(2),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => _urlFocusNode.requestFocus(),
                  child: TextField(
                    key: const Key('bodock_tbp_url_input'),
                    controller: _urlCtrl,
                    focusNode: _urlFocusNode,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (_urlError != null) {
                        setState(() => _urlError = null);
                      }
                    },
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: 'TBP 웹 URL',
                      hintText: 'https://s3.ap-northeast-2.amazonaws.com/...',
                      errorText: _urlError,
                    ),
                  ),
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
          key: const Key('bodock_tbp_save_button'),
          onPressed: _submit,
          child: const Text('저장'),
        ),
      ],
    );
  }
}

/// Stateful dialog for renaming Drive files so its [TextEditingController]
/// is disposed cleanly when the dialog route finishes unmounting.
class _BodockRenameDriveFileDialog extends StatefulWidget {
  const _BodockRenameDriveFileDialog({required this.initialName});

  final String initialName;

  @override
  State<_BodockRenameDriveFileDialog> createState() =>
      _BodockRenameDriveFileDialogState();
}

class _BodockRenameDriveFileDialogState
    extends State<_BodockRenameDriveFileDialog> {
  late final TextEditingController _ctrl;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _ctrl.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _nameError = '새 파일 이름을 입력해 주세요.');
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('bodock_rename_drive_file_dialog'),
      title: const Text('파일 이름 변경'),
      content: TextField(
        key: const Key('bodock_drive_file_rename_input'),
        controller: _ctrl,
        autofocus: true,
        onChanged: (_) {
          if (_nameError != null) {
            setState(() => _nameError = null);
          }
        },
        decoration: InputDecoration(
          labelText: '새 파일 이름',
          hintText: '예: 수업자료_수정본.pdf',
          errorText: _nameError,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_drive_file_rename_save_button'),
          onPressed: _submit,
          child: const Text('변경'),
        ),
      ],
    );
  }
}

/// Defensive nullable int reader for the persisted `meal_call_range_settings`
/// KV payload (BDK-R56-02): accepts int, finite num and numeric strings
/// (e.g. `"10"`); returns null for anything else instead of throwing.
int? _bodockMealRangeAsInt(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.isFinite ? raw.toInt() : null;
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(trimmed);
    return (asDouble != null && asDouble.isFinite) ? asDouble.toInt() : null;
  }
  return null;
}

/// Defensive nullable int reader for meal-call history / latest-call
/// `grade`·`classNo` fields (BDK-R57A-02). Same contract as
/// `_bodockMealRangeAsInt` and `BodockModuleManager._parseNullableIntValue`:
/// int, finite num and numeric strings (e.g. `"3"`) parse; anything else
/// returns null (with a single debug line) instead of throwing during
/// build or a button press.
int? _bodockMealCallAsInt(dynamic raw) {
  final parsed = _bodockMealRangeAsInt(raw);
  if (parsed == null && raw != null) {
    debugPrint(
      '[BodockIntegratedModuleView] ignored non-numeric meal call field (${raw.runtimeType})',
    );
  }
  return parsed;
}
