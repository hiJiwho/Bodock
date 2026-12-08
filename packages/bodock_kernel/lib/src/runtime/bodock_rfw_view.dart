import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:rfw/formats.dart' show parseLibraryFile;
import 'package:rfw/rfw.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

import '../boardest_ui/boardest_assessment_view.dart';
import '../boardest_ui/boardest_board_tools_view.dart';
import '../boardest_ui/boardest_clock_view.dart';
import '../boardest_ui/boardest_cloud_view.dart';
import '../boardest_ui/boardest_meal_view.dart';
import '../boardest_ui/boardest_portal_views.dart';
import '../boardest_ui/boardest_timetable_view.dart';
import '../boardest_ui/bodock_files_view.dart';
import '../boardest_ui/bodock_teacher_sync_views.dart';
import '../evc/bodock_bdm_spec.dart';
import '../evc/bodock_evc_runtime.dart'
    if (dart.library.js_interop) '../evc/bodock_evc_runtime_web.dart';
import '../models/bodock_module.dart';
import '../theme/bodock_design_system.dart';
import 'bodock_module_manager.dart';

/// Native Flutter RFW (Remote Flutter Widgets) renderer for Layer 1B Bo-dock modules.
/// Renders `.rfwtxt` layouts natively at 60fps, runs live clock & countdown timers,
/// and dispatches RFW events to built-in Layer 1A sys.ipc services.
class BodockRfwView extends StatefulWidget {
  const BodockRfwView({
    super.key,
    required this.manager,
    required this.module,
    this.isWidgetMode = false,
    this.spanX,
    this.spanY,
    this.initialParams = const {},
    this.onOpenWebView,
    this.evcRuntime,
  });

  final BodockModuleManager manager;
  final BodockModuleManifest module;
  final bool isWidgetMode;
  final int? spanX;
  final int? spanY;
  final Map<String, dynamic> initialParams;
  final Widget Function(String url, String moduleId)? onOpenWebView;
  final BodockEvcRuntime? evcRuntime;

  @override
  State<BodockRfwView> createState() => _BodockRfwViewState();
}

class _BodockRfwViewState extends State<BodockRfwView> {
  final Runtime _runtime = Runtime();
  final DynamicContent _data = DynamicContent();
  bool _loaded = false;
  String? _error;
  Widget? _bdmWidget;
  String? _bdmLoadedSha;
  bool _loadingBdm = false;

  Timer? _clockTimer;
  Timer? _countdownTimer;
  int _remainingSeconds = 0;
  bool _noticeExpanded = false;
  String? _lastIssuedOtp;
  final List<String> _assessments = [
    'D-3 · 정보 알고리즘 수행평가',
  ];

  static const LibraryName _coreWidgets =
      LibraryName(<String>['core', 'widgets']);
  static const LibraryName _coreMaterial =
      LibraryName(<String>['core', 'material']);
  static const LibraryName _bodockCore =
      LibraryName(<String>['bodock', 'core']);
  static const LibraryName _mainLib = LibraryName(<String>['main']);

  static const Set<String> _directNativeModuleIds = {
    'mod-clock',
    'mod-timetable',
    'mod-meal',
    'mod-cloud',
    'mod-assessment',
    'mod-board-tools',
    'mod-pendock',
    'mod-randomdock',
    'mod-noisedock',
    'mod-filesdock',
    'mod-teacher',
    'mod-mealcall-teacher',
    'mod-msgdock-teacher',
    'mod-assessment-teacher',
    'mod-student',
    'second-layer',
  };

  bool _isDirectNativeModule(String moduleId) =>
      !widget.isWidgetMode && _directNativeModuleIds.contains(moduleId);

  @override
  void initState() {
    super.initState();
    widget.manager.addListener(_onManagerChangedForBdm);
    unawaited(_tryLoadInstalledBdm());
    if (!_isDirectNativeModule(widget.module.id)) {
      _initRuntime();
    }
  }

  @override
  void didUpdateWidget(covariant BodockRfwView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manager != widget.manager) {
      oldWidget.manager.removeListener(_onManagerChangedForBdm);
      widget.manager.addListener(_onManagerChangedForBdm);
    }
    if (oldWidget.module.id != widget.module.id ||
        oldWidget.isWidgetMode != widget.isWidgetMode ||
        oldWidget.spanX != widget.spanX ||
        oldWidget.spanY != widget.spanY ||
        oldWidget.initialParams != widget.initialParams ||
        oldWidget.evcRuntime != widget.evcRuntime) {
      _clockTimer?.cancel();
      _clockTimer = null;
      _countdownTimer?.cancel();
      _countdownTimer = null;
      _loaded = false;
      _error = null;
      _bdmWidget = null;
      _bdmLoadedSha = null;
      unawaited(_tryLoadInstalledBdm());
      if (!_isDirectNativeModule(widget.module.id)) {
        _initRuntime();
      }
    }
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChangedForBdm);
    _clockTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _onManagerChangedForBdm() {
    if (!mounted) return;
    final rt = widget.evcRuntime ?? widget.manager.evcRuntime;
    final resolvedId = rt?.resolveInstalledModuleId(widget.module.id);
    final rec = resolvedId != null ? rt?.abStore.getRecord(resolvedId) : null;
    final activeSha = rec?.activeSha256;
    if (activeSha != null && activeSha != _bdmLoadedSha) {
      unawaited(_tryLoadInstalledBdm(forceReload: true));
    }
  }

  Future<void> _tryLoadInstalledBdm({bool forceReload = false}) async {
    // System tier modules are strictly forbidden from rendering as home widgets.
    if (widget.isWidgetMode &&
        widget.module.resolvedTier == BodockTier.system) {
      return;
    }

    final rt = widget.evcRuntime ?? widget.manager.evcRuntime;
    if (rt == null) return;
    final resolvedId = rt.resolveInstalledModuleId(widget.module.id);
    if (resolvedId == null) return;
    final rec = rt.abStore.getRecord(resolvedId);
    if (rec == null || !rec.enabled) return;

    final resolvedTier = BodockTier.fromString(rec.tier);
    if (widget.isWidgetMode && resolvedTier == BodockTier.system) {
      return;
    }

    final activeSha = rec.activeSha256;
    if (!forceReload && _bdmWidget != null && activeSha == _bdmLoadedSha) {
      return;
    }

    if (mounted) {
      setState(() => _loadingBdm = true);
    }

    final effectiveSpanX = widget.spanX ??
        widget.module.widget?.defaultSpanX ??
        widget.module.ui?.defaultSpanX ??
        2;
    final effectiveSpanY = widget.spanY ??
        widget.module.widget?.defaultSpanY ??
        widget.module.ui?.defaultSpanY ??
        2;

    try {
      final kind = BodockModKind.fromTier(rec.tier);
      if (kind == BodockModKind.web) {
        final raw = await rt.abStore.readActiveBytecode(
          resolvedId,
          masterKey: rt.masterKey,
        );
        if (!mounted || raw == null || raw.isEmpty) return;
        final text = utf8.decode(raw, allowMalformed: true).trim();
        String url = widget.module.url ?? 'https://bodock.web.app';
        String? html;
        String? title = widget.initialParams['title']?.toString();
        String widgetEntry = widget.module.widget?.entry ?? '';
        if (text.startsWith('{')) {
          final decoded = jsonDecode(text);
          if (decoded is Map) {
            if (decoded['url'] != null &&
                decoded['url'].toString().trim().isNotEmpty) {
              url = decoded['url'].toString().trim();
            }
            if (decoded['html'] != null &&
                decoded['html'].toString().trim().isNotEmpty) {
              html = decoded['html'].toString();
            }
            if (decoded['title'] != null &&
                decoded['title'].toString().trim().isNotEmpty) {
              title = decoded['title'].toString().trim();
            }
            if (decoded['widgetEntry'] != null &&
                decoded['widgetEntry'].toString().trim().isNotEmpty) {
              widgetEntry = decoded['widgetEntry'].toString().trim();
            }
          }
        } else if (text.startsWith('http://') || text.startsWith('https://')) {
          url = text;
        } else if (text.startsWith('<!DOCTYPE') ||
            text.startsWith('<html') ||
            text.startsWith('<')) {
          html = text;
        }

        Widget? webWidget;
        // Delegate .web.BDM execution to webview.sys.BDM when installed
        // (unless caller explicitly supplied an onOpenWebView override in full-screen mode).
        final webviewSysId = rt.resolveInstalledModuleId('webview');
        if (webviewSysId != null &&
            (widget.isWidgetMode || widget.onOpenWebView == null)) {
          final wvPkg = webviewSysId.replaceAll('-', '_');
          webWidget = await rt.buildModuleWidget(
            moduleId: webviewSysId,
            libraryUri: 'package:$wvPkg/main.dart',
            entryFunction: 'buildRoot',
            arguments: {
              'moduleId': widget.module.id,
              'url': url,
              'html': html ?? '',
              'title': title ?? widget.module.name,
              'isWidgetMode': widget.isWidgetMode,
              'spanX': effectiveSpanX,
              'spanY': effectiveSpanY,
              'widgetEntry': widgetEntry,
            },
          );
        }

        webWidget ??= widget.onOpenWebView != null
            ? widget.onOpenWebView!(url, widget.module.id)
            : _BodockNativeWebContainer(
                url: url,
                moduleId: widget.module.id,
                title: title,
                manager: widget.manager,
              );

        if (!mounted) return;
        setState(() {
          _bdmWidget = webWidget;
          _bdmLoadedSha = activeSha;
          _loadingBdm = false;
        });
        return;
      }

      if (forceReload) {
        rt.unload(resolvedId);
      }
      final pkgName = resolvedId.replaceAll('-', '_');
      final libUri = widget.module.entryLibrary ?? 'package:$pkgName/main.dart';
      final built = widget.isWidgetMode
          ? await rt.buildModuleHomeWidget(
              moduleId: resolvedId,
              libraryUri: libUri,
              entryFunction: widget.module.widget?.entry ?? 'buildWidget',
              spanX: effectiveSpanX,
              spanY: effectiveSpanY,
            )
          : await rt.buildModuleWidget(
              moduleId: resolvedId,
              libraryUri: libUri,
              entryFunction: 'buildRoot',
            );
      if (!mounted) return;
      if (built != null) {
        setState(() {
          _bdmWidget = built;
          _bdmLoadedSha = activeSha;
          _loadingBdm = false;
        });
      } else {
        setState(() => _loadingBdm = false);
      }
    } catch (e) {
      debugPrint('[BodockRfwView] .BDM load failed for $resolvedId: $e');
      if (mounted) {
        setState(() => _loadingBdm = false);
      }
    }
  }

  Future<void> _initRuntime() async {
    try {
      _runtime.update(_coreWidgets, createCoreWidgets());
      _runtime.update(_coreMaterial, createMaterialWidgets());
      _runtime.update(_bodockCore, _createBodockCoreWidgets());

      final fileName = widget.isWidgetMode
          ? (widget.module.ui?.widgetFile ?? 'widget.rfwtxt')
          : (widget.module.ui?.appFile ?? 'app.rfwtxt');
      final rfwSource =
          await widget.manager.readModuleFile(widget.module.id, fileName);

      if (rfwSource == null || rfwSource.trim().isEmpty) {
        if (mounted) {
          setState(() => _error = 'RFW UI 파일을 찾을 수 없습니다 ($fileName)');
        }
        return;
      }

      if (!mounted || _isDirectNativeModule(widget.module.id)) return;
      _runtime.update(_mainLib, parseLibraryFile(rfwSource));
      _seedInitialData();
      await _hydratePersistedData();
      if (!mounted || _isDirectNativeModule(widget.module.id)) return;
      _startClockTicker();
      setState(() => _loaded = true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'RFW 렌더링 오류: $e');
      }
    }
  }

  void _startClockTicker() {
    _clockTimer?.cancel();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        _clockTimer?.cancel();
        return;
      }
      _updateClockData();
    });
  }

  void _updateClockData() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    const days = ['월', '화', '수', '목', '금', '토', '일'];
    final weekday = days[(now.weekday - 1).clamp(0, 6)];

    _data.update('timeText', '$hh:$mm:$ss');
    _data.update('dateText', '${now.year}년 ${now.month}월 ${now.day}일 ($weekday)');
  }

  String _formatCountdown(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final m = (clamped ~/ 60).toString().padLeft(2, '0');
    final s = (clamped % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _startCountdownTimer(int minutes, int seconds) {
    _countdownTimer?.cancel();
    _remainingSeconds = (minutes * 60) + seconds;
    if (_remainingSeconds <= 0) _remainingSeconds = 300;

    _data.update(
      'timerStatus',
      '남은 시간 ${_formatCountdown(_remainingSeconds)} (실행 중)',
    );

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      _remainingSeconds--;
      if (_remainingSeconds <= 0) {
        timer.cancel();
        _remainingSeconds = 0;
        _data.update('timerStatus', '타이머 종료! (00:00)');
      } else {
        _data.update(
          'timerStatus',
          '남은 시간 ${_formatCountdown(_remainingSeconds)} (실행 중)',
        );
      }
    });
  }

  void _resetCountdownTimer() {
    _countdownTimer?.cancel();
    _remainingSeconds = 0;
    _data.update('timerStatus', '타이머 대기 중 (초기화됨)');
  }

  LocalWidgetLibrary _createBodockCoreWidgets() {
    return LocalWidgetLibrary(<String, LocalWidgetBuilder>{
      'BoardestClockView': (BuildContext context, DataSource source) {
        return BoardestClockView(manager: widget.manager);
      },
      'BoardestTimetableView': (BuildContext context, DataSource source) {
        final mode = source.v<String>(<Object>['mode']) ?? widget.manager.userRole;
        return BoardestTimetableView(manager: widget.manager, mode: mode);
      },
      'BoardestMealView': (BuildContext context, DataSource source) {
        return BoardestMealView(manager: widget.manager);
      },
      'BoardestCloudView': (BuildContext context, DataSource source) {
        final mode = source.v<String>(<Object>['mode']) ?? widget.manager.userRole;
        return BoardestCloudView(manager: widget.manager, mode: mode);
      },
      'BoardestAssessmentView': (BuildContext context, DataSource source) {
        final mode = source.v<String>(<Object>['mode']) ?? widget.manager.userRole;
        return BoardestAssessmentView(manager: widget.manager, mode: mode);
      },
      'BoardestTeacherView': (BuildContext context, DataSource source) {
        return BoardestTeacherView(manager: widget.manager);
      },
      'BoardestStudentView': (BuildContext context, DataSource source) {
        return BoardestStudentView(manager: widget.manager);
      },
      'BodockPenView': (BuildContext context, DataSource source) {
        return BodockPenView(manager: widget.manager);
      },
      'BodockRandomView': (BuildContext context, DataSource source) {
        return BodockRandomView(manager: widget.manager);
      },
      'BodockNoiseView': (BuildContext context, DataSource source) {
        return BodockNoiseView(manager: widget.manager);
      },
      'BodockFilesView': (BuildContext context, DataSource source) {
        return BodockFilesView(manager: widget.manager);
      },
      'BodockMealCallTeacherView': (BuildContext context, DataSource source) {
        return BodockMealCallTeacherView(manager: widget.manager);
      },
      'BodockMsgDockTeacherView': (BuildContext context, DataSource source) {
        return BodockMsgDockTeacherView(manager: widget.manager);
      },
      'BoardestBoardToolsView': (BuildContext context, DataSource source) {
        return BodockPenView(manager: widget.manager);
      },
      'BodockWebView': (BuildContext context, DataSource source) {
        final url =
            source.v<String>(<Object>['url']) ?? 'https://bodock.web.app';
        final modId = source.v<String>(<Object>['moduleId']) ?? 'second-layer';
        if (widget.onOpenWebView != null) {
          return widget.onOpenWebView!(url, modId);
        }
        return _BodockNativeWebContainer(
          url: url,
          moduleId: modId,
          title: widget.initialParams['title']?.toString(),
          manager: widget.manager,
        );
      },
    });
  }

  void _seedInitialData() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    const days = ['월', '화', '수', '목', '금', '토', '일'];
    final weekday = days[(now.weekday - 1).clamp(0, 6)];

    final initialSchoolId = widget.manager.schoolId.isNotEmpty
        ? widget.manager.schoolId
        : '미등록';
    final initialRoleLabel =
        BodockModuleManager.roleLabel(widget.manager.userRole);

    final defaults = <String, Object>{
      'title': widget.initialParams['title']?.toString() ?? widget.module.name,
      'subtitle': widget.module.description,
      'url': widget.initialParams['url']?.toString() ?? 'https://bodock.web.app',
      'targetModuleId':
          widget.initialParams['moduleId']?.toString() ?? widget.module.id,
      'schoolId': initialSchoolId,
      'userRoleLabel': initialRoleLabel,
      'qrCloudStatus': 'QR 클라우드 페어링 대기 중',
      'teacherTimetable':
          '1교시 1-1 수학 | 2교시 1-3 수학 | 4교시 2-2 수학 | 5교시 동아리',
      'studentTimetable':
          '1교시 국어 | 2교시 수학 | 3교시 영어 | 4교시 정보 | 5교시 과학 | 6교시 체육',
      'assessmentAuthorStatus':
          '수행평가 출제 준비 완료 (${_assessments.length}건)',
      'timeText': '$hh:$mm:$ss',
      'dateText': '${now.year}년 ${now.month}월 ${now.day}일 ($weekday)',
      'periodLabel': '수업 진행 중 · Bo-dock 실시간 시계',
      'timerStatus': '타이머 대기 중',
      'header': '오늘의 시간표 (${widget.manager.grade}-${widget.manager.classNo})',
      'currentPeriod': '2교시 · 수학 (이교사)',
      'nextPeriod': '다음: 3교시 영어 (10:50)',
      'summaryText': '1교시 국어 | 2교시 수학 | 3교시 영어 | 4교시 정보 | 5교시 과학 | 6교시 체육',
      'menuPreview': '현미밥 · 쇠고기미역국 · 돈육김치볶음',
      'menuFull':
          '현미밥\n쇠고기미역국 (5.6.16)\n돈육김치볶음 (5.6.9.10)\n계란말이 (1)\n배추김치 (9)\n제철과일',
      'calories': '785.4 Kcal',
      'callBanner': '급식 대기 중 (RTDB Zero-Waste 연동)',
      'nextAssessment': _assessments.first,
      'noticePreview': '알림장: 내일 3교시 체육복 지참, 과학 실험 보고서 제출',
      'statusText': '온라인 교실 모니터링 대기 (24h Zero-Waste)',
      'otpDisplay': 'OTP: ------',
      'lastAction': '원하는 교사 제어 작업을 선택하세요.',
      'summary': '다음 수업: 수학 · 수행평가 D-3',
      'detail': '오늘 급식, 우리 반 알림장, 집중 공부 타이머가 한 곳에 모여 있습니다.',
      'folderInfo': 'bst-save / bst-pen / bst-textbookpro 연동 준비 완료',
      'pickedStudent': '발표자 뽑기 · 판서 도구 대기 중',
    };

    defaults.forEach((k, v) => _data.update(k, v));
  }

  Future<void> _hydratePersistedData() async {
    final syscalls = widget.manager.syscalls;
    try {
      final profile = await syscalls.ipcCall('sys-school', 'getProfile', {});
      if (profile is Map) {
        final schoolId =
            (profile['schoolId'] ?? widget.manager.schoolId).toString().trim();
        final school =
            (profile['schoolName'] ?? widget.manager.schoolName).toString().trim();
        final grade = (profile['grade'] ?? widget.manager.grade).toString();
        final cls = (profile['classNo'] ?? widget.manager.classNo).toString();
        final role =
            (profile['role'] ?? widget.manager.userRole).toString().trim();
        final label = school.isNotEmpty ? '$school $grade-$cls' : '$grade-$cls';
        _data.update('schoolId', schoolId.isNotEmpty ? schoolId : '미등록');
        _data.update('userRoleLabel', BodockModuleManager.roleLabel(role));
        _data.update('header', '오늘의 시간표 ($label)');
      }
      final savedAssess = await syscalls.kvGet('mod-assessment', 'items');
      if (savedAssess is List && savedAssess.isNotEmpty) {
        _assessments
          ..clear()
          ..addAll(savedAssess.map((e) => e.toString()));
        _data.update('nextAssessment', _assessments.join(' · '));
        _data.update(
          'assessmentAuthorStatus',
          '수행평가 ${_assessments.length}건 등록됨 (${_assessments.first})',
        );
      }
      final savedNotice =
          await syscalls.kvGet('mod-assessment', 'noticeChecked');
      if (savedNotice is bool) {
        _noticeExpanded = savedNotice;
        _data.update(
          'noticePreview',
          _noticeExpanded
              ? '[확인 완료] 알림장: 내일 3교시 체육복 지참, 과학 실험 보고서 제출'
              : '알림장: 내일 3교시 체육복 지참, 과학 실험 보고서 제출',
        );
      }
    } catch (_) {
      // Keep default seeded data cleanly if offline or first run
    }
  }

  String get _effectiveSchoolCode =>
      widget.manager.schoolId.isNotEmpty ? widget.manager.schoolId : 'demo';

  Future<void> _handleEvent(String name, DynamicMap arguments) async {
    final syscalls = widget.manager.syscalls;
    try {
      switch (name) {
        case 'start_timer':
          final mins = (arguments['minutes'] as num?)?.toInt() ?? 5;
          final secs = (arguments['seconds'] as num?)?.toInt() ?? 0;
          _startCountdownTimer(mins, secs);
          break;
        case 'reset_timer':
          _resetCountdownTimer();
          break;
        case 'refresh':
          final res = await syscalls.ipcCall('sys-neis', 'getTimetable', {
            'grade': widget.manager.grade,
            'classNo': widget.manager.classNo,
          });
          if (res is Map && res['periods'] is List) {
            final periods = res['periods'] as List;
            final text = periods
                .map((p) => '${p['period']}교시 ${p['subject']}')
                .join(' | ');
            _data.update('summaryText', text);
            if (periods.isNotEmpty) {
              final first = periods.first;
              _data.update(
                'currentPeriod',
                '${first['period']}교시 · ${first['subject']}',
              );
            }
            if (periods.length > 1) {
              final second = periods[1];
              _data.update(
                'nextPeriod',
                '다음: ${second['period']}교시 ${second['subject']}',
              );
            }
          }
          break;
        case 'refresh_teacher_timetable':
          final res = await syscalls.ipcCall('sys-neis', 'getTimetable', {
            'grade': widget.manager.grade,
            'classNo': widget.manager.classNo,
            'role': 'teacher',
          });
          if (res is Map && res['periods'] is List) {
            final periods = res['periods'] as List;
            final text = periods
                .map((p) =>
                    '${p['period']}교시 ${widget.manager.grade}-${widget.manager.classNo} ${p['subject']}')
                .join(' | ');
            _data.update('teacherTimetable', text);
            _data.update('summaryText', text);
            if (periods.isNotEmpty) {
              final first = periods.first;
              _data.update(
                'currentPeriod',
                '${first['period']}교시 · ${first['subject']} (${first['teacher'] ?? '담당'})',
              );
            }
            _data.update('lastAction', '교사 시간표 새로고침 완료');
          }
          break;
        case 'refresh_student_timetable':
          final res = await syscalls.ipcCall('sys-neis', 'getTimetable', {
            'grade': widget.manager.grade,
            'classNo': widget.manager.classNo,
            'role': 'student',
          });
          if (res is Map && res['periods'] is List) {
            final periods = res['periods'] as List;
            final text = periods
                .map((p) => '${p['period']}교시 ${p['subject']}')
                .join(' | ');
            _data.update('studentTimetable', text);
            _data.update('summaryText', text);
            if (periods.isNotEmpty) {
              final first = periods.first;
              _data.update(
                'currentPeriod',
                '${first['period']}교시 · ${first['subject']}',
              );
            }
            if (periods.length > 1) {
              final second = periods[1];
              _data.update(
                'nextPeriod',
                '다음: ${second['period']}교시 ${second['subject']}',
              );
            }
            _data.update('lastAction', '학생 시간표 새로고침 완료');
          }
          break;
        case 'refresh_meal':
          final res = await syscalls.ipcCall('sys-neis', 'getMeal', {});
          if (res is Map && res['dishes'] is List) {
            final dishes =
                (res['dishes'] as List).map((e) => e.toString()).toList();
            _data.update('menuPreview', dishes.take(3).join(' · '));
            _data.update('menuFull', dishes.join('\n'));
            if (res['calories'] != null) {
              _data.update('calories', res['calories'].toString());
            }
          }
          break;
        case 'issue_otp':
          final totp = (1000 + Random().nextInt(9000)).toString();
          final res = await syscalls.ipcCall('sys-auth', 'encodeOtp', {
            'cloudId': '07',
            'totp': totp,
          });
          if (res is Map && res['code'] != null) {
            _lastIssuedOtp = res['code'].toString();
            _data.update('otpDisplay', 'OTP: $_lastIssuedOtp');
            _data.update('lastAction', '6자리 Stegano OTP 발급 완료');
          }
          break;
        case 'open_qr_cloud':
          final pairRes =
              await syscalls.ipcCall('sys-auth', 'createQrPairSession', {});
          final sid = pairRes is Map
              ? (pairRes['sessionId']?.toString() ?? 'qr_session')
              : 'qr_session';
          final pairUrl = pairRes is Map
              ? (pairRes['pairUrl']?.toString() ??
                  'https://boardest-cloud-connect.web.app/?sid=$sid')
              : 'https://boardest-cloud-connect.web.app/?sid=$sid';
          _data.update('qrCloudStatus', 'QR 페어링 활성 ($sid)');
          _data.update('lastAction', 'Boardest QR 클라우드 연동 시작됨');
          await syscalls.openModule('second-layer', {
            'url': pairUrl,
            'title': 'Boardest QR 클라우드 연동',
            'moduleId': 'qr-cloud',
            'sessionId': sid,
          });
          break;
        case 'verify_otp_cloud':
          var code = arguments['code']?.toString().trim() ?? '';
          if (code.isEmpty) {
            if (_lastIssuedOtp != null && _lastIssuedOtp!.length == 6) {
              code = _lastIssuedOtp!;
            } else {
              final encoded = await syscalls.ipcCall('sys-auth', 'encodeOtp', {
                'cloudId': '07',
                'totp': (1000 + Random().nextInt(9000)).toString(),
              });
              if (encoded is Map && encoded['code'] != null) {
                code = encoded['code'].toString();
                _lastIssuedOtp = code;
              }
            }
          }
          final decoded = await syscalls.ipcCall('sys-auth', 'decodeOtp', {
            'code': code,
          });
          final cloudId =
              decoded is Map ? (decoded['cloudId']?.toString() ?? '07') : '07';
          _data.update('otpDisplay', 'OTP: $code (인증됨)');
          _data.update('qrCloudStatus', '클라우드 #$cloudId OTP 인증 완료');
          _data.update('lastAction', 'OTP 클라우드 연동 완료 (Cloud #$cloudId)');
          break;
        case 'add_teacher_assessment':
          final targetClass = arguments['targetClass']?.toString() ??
              '${widget.manager.grade}-${widget.manager.classNo}';
          final title = arguments['title']?.toString() ??
              'D-${4 + _assessments.length} · 교사 출제 수행평가 #${_assessments.length + 1}';
          _assessments.insert(0, title);
          await syscalls.kvSet('mod-assessment', 'items', _assessments);
          await syscalls.ipcCall('sys-rtdb', 'set', {
            'path': 'assessments/$_effectiveSchoolCode/$targetClass/latest',
            'value': {
              'title': title,
              'targetClass': targetClass,
              'createdAt': DateTime.now().millisecondsSinceEpoch,
            },
          });
          _data.update('nextAssessment', _assessments.first);
          _data.update(
            'assessmentAuthorStatus',
            '출제 완료 ($targetClass): $title',
          );
          _data.update(
            'summary',
            '수행평가 ${_assessments.length}건 · ${_assessments.first}',
          );
          _data.update('lastAction', '교사 수행평가 출제 완료: $title');
          break;
        case 'send_class_notice':
          final targetClass = arguments['targetClass']?.toString() ??
              '${widget.manager.grade}-${widget.manager.classNo}';
          final message = arguments['message']?.toString() ??
              '학급 알림장이 도착했습니다. 오늘 준비물과 과제를 확인해 주세요.';
          await syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
            'schoolCode': _effectiveSchoolCode,
            'targetClass': targetClass,
            'message': message,
            'sender': BodockModuleManager.roleLabel(widget.manager.userRole),
          });
          _data.update('noticePreview', '알림장 ($targetClass): $message');
          _data.update('lastAction', '$targetClass 학급 알림장 전송 완료!');
          break;
        case 'send_meal_call':
          await syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
            'schoolCode': _effectiveSchoolCode,
            'targetClass': arguments['targetClass']?.toString() ?? 'ALL',
            if (arguments['message'] != null)
              'message': arguments['message'].toString(),
          });
          _data.update('callBanner', '급식 호출 발송됨! 지금 급식실로 이동해 주세요.');
          _data.update('lastAction', '전 학급 급식 호출 전송 완료!');
          break;
        case 'pick_random':
          final maxVal = (arguments['max'] as num?)?.toInt() ?? 30;
          final picked = Random().nextInt(maxVal > 0 ? maxVal : 30) + 1;
          _data.update('pickedStudent', '당첨 번호: $picked번!');
          break;
        case 'open_pdf_viewer':
          await syscalls.ipcCall('sys-pdf', 'openPdf', {
            'url':
                arguments['url']?.toString() ?? 'https://bdo.web.app/pdf-pen/',
            'title': arguments['title']?.toString() ?? 'PDF · 판서 뷰어',
            if (arguments['fileId'] != null) 'fileId': arguments['fileId'],
          });
          _data.update('lastAction', 'PDF · 판서 뷰어 실행됨');
          break;
        case 'open_canva':
          await syscalls.openModule('second-layer', {
            'url': arguments['url']?.toString() ?? 'https://www.canva.com',
            'title': arguments['title']?.toString() ?? 'Canva 교안',
            'moduleId': 'canva',
          });
          _data.update('lastAction', 'Canva 교안 실행됨');
          break;
        case 'open_youtube':
          await syscalls.openModule('second-layer', {
            'url': arguments['url']?.toString() ?? 'https://www.youtube.com',
            'title': arguments['title']?.toString() ?? 'YouTube',
            'moduleId': 'second-youtube',
          });
          _data.update('lastAction', 'YouTube 실행됨');
          break;
        case 'open_tbp':
          final tbpRes = await syscalls.ipcCall('sys-tbp', 'openTextbook', {
            'id': arguments['id']?.toString() ?? 'tbp_math_1',
            'title': arguments['title']?.toString() ?? 'TextBook Pro 스마트 교과서',
          });
          _data.update(
            'folderInfo',
            'TextBook Pro 실행됨 (${tbpRes is Map ? tbpRes['textbookId'] : 'tbp'})',
          );
          _data.update('lastAction', 'TextBook Pro 스마트 교과서 열기 완료');
          break;
        case 'open_ppt_overlay':
          final overlayRes =
              await syscalls.ipcCall('sys-ppt-overlay', 'toggleOverlay', {
            'type': arguments['type']?.toString() ?? 'ppt',
          });
          final active =
              overlayRes is Map && overlayRes['overlayActive'] == true;
          final msg = active ? 'PPT 판서 오버레이 활성화됨' : 'PPT 판서 오버레이 종료됨';
          _data.update('statusText', msg);
          _data.update('lastAction', msg);
          break;
        case 'add_assessment':
          final label = arguments['title']?.toString() ??
              'D-${5 + _assessments.length} · 새 수행평가 #${_assessments.length + 1}';
          _assessments.insert(0, label);
          await syscalls.kvSet('mod-planner', 'assessments', _assessments);
          _data.update('nextAssessment', _assessments.first);
          _data.update(
            'summary',
            '수행평가 ${_assessments.length}건 · ${_assessments.first}',
          );
          _data.update('lastAction', '수행평가 추가됨: $label');
          break;
        case 'toggle_notice':
          _noticeExpanded = !_noticeExpanded;
          _data.update(
            'noticePreview',
            _noticeExpanded
                ? '알림장 [전체]: 1) 내일 3교시 체육복 지참 2) 과학 실험 보고서 금요일 마감 3) 방과후 자율학습 신청서 제출'
                : '알림장: 내일 3교시 체육복 지참, 과학 실험 보고서 제출',
          );
          _data.update(
            'lastAction',
            _noticeExpanded ? '알림장 전체 보기' : '알림장 요약 보기',
          );
          break;
      }
    } catch (e) {
      _data.update('lastAction', '작업 처리 오류: $e');
    }
  }

  Widget _wrapMaterialHost(BuildContext context, Widget child) {
    final themed = Theme(
      data: bodockThemeData(),
      child: child,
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

  Widget? _resolveDirectNativeModuleView() {
    if (widget.isWidgetMode) return null;
    final mode =
        widget.initialParams['mode']?.toString() ?? widget.manager.userRole;
    switch (widget.module.id) {
      case 'mod-clock':
        return BoardestClockView(manager: widget.manager);
      case 'mod-timetable':
        return BoardestTimetableView(manager: widget.manager, mode: mode);
      case 'mod-meal':
        return BoardestMealView(manager: widget.manager);
      case 'mod-cloud':
        return BoardestCloudView(manager: widget.manager, mode: mode);
      case 'mod-assessment':
        return BoardestAssessmentView(manager: widget.manager, mode: mode);
      case 'mod-pendock':
      case 'mod-board-tools':
        return BodockPenView(manager: widget.manager);
      case 'mod-randomdock':
        return BodockRandomView(manager: widget.manager);
      case 'mod-noisedock':
        return BodockNoiseView(manager: widget.manager);
      case 'mod-filesdock':
        return BodockFilesView(manager: widget.manager);
      case 'mod-teacher':
        return BoardestTeacherView(manager: widget.manager);
      case 'mod-mealcall-teacher':
        return BodockMealCallTeacherView(manager: widget.manager);
      case 'mod-msgdock-teacher':
        return BodockMsgDockTeacherView(manager: widget.manager);
      case 'mod-assessment-teacher':
        return BoardestAssessmentView(
          manager: widget.manager,
          mode: 'teacher',
        );
      case 'mod-student':
        return BoardestStudentView(manager: widget.manager);
      case 'second-layer':
        final url = widget.initialParams['url']?.toString() ??
            widget.module.url ??
            'https://bodock.web.app';
        final modId =
            widget.initialParams['moduleId']?.toString() ?? 'second-layer';
        if (widget.onOpenWebView != null) {
          return widget.onOpenWebView!(url, modId);
        }
        return _BodockNativeWebContainer(
          url: url,
          moduleId: modId,
          title: widget.initialParams['title']?.toString(),
          manager: widget.manager,
        );
      default:
        return null;
    }
  }

  static const Set<String> _modulesWithOwnHeader = {
    'mod-clock',
    'mod-timetable',
    'mod-meal',
    'mod-cloud',
    'mod-assessment',
    'mod-pendock',
    'mod-board-tools',
    'mod-randomdock',
    'mod-noisedock',
    'mod-filesdock',
    'mod-teacher',
    'mod-mealcall-teacher',
    'mod-msgdock-teacher',
    'mod-assessment-teacher',
    'mod-student',
    'second-layer',
  };

  @override
  Widget build(BuildContext context) {
    // System tier modules are strictly forbidden from rendering as home widgets.
    if (widget.isWidgetMode &&
        widget.module.resolvedTier == BodockTier.system) {
      return const SizedBox.shrink();
    }

    // Priority 1: Installed BoDockMod (.sys.BDM / .flutter.BDM / .web.BDM)
    // completely overrides built-in views so modules can be hot-swapped independently.
    if (_bdmWidget != null) {
      return _wrapMaterialHost(context, _bdmWidget!);
    }
    if (_loadingBdm) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: BodockColors.cyan,
        ),
      );
    }

    final directView = _resolveDirectNativeModuleView();
    if (directView != null) {
      return _wrapMaterialHost(context, directView);
    }

    if (_error != null) {
      return _wrapMaterialHost(
        context,
        Container(
          color: BodockColors.background,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.isWidgetMode)
                BodockModuleHeader(
                  moduleId: widget.module.id,
                  title: bodockDisplayName(
                    widget.module.id,
                    fallback: widget.module.name,
                  ),
                  subtitle: widget.module.description,
                ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: BodockColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (!_loaded) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: BodockColors.cyan,
        ),
      );
    }

    final remote = RemoteWidget(
      runtime: _runtime,
      data: _data,
      widget: const FullyQualifiedWidgetName(_mainLib, 'root'),
      onEvent: (String name, DynamicMap arguments) {
        _handleEvent(name, arguments);
      },
    );

    if (widget.isWidgetMode || _modulesWithOwnHeader.contains(widget.module.id)) {
      return _wrapMaterialHost(context, remote);
    }

    return _wrapMaterialHost(
      context,
      Container(
        color: BodockColors.background,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: BodockModuleHeader(
                moduleId: widget.module.id,
                title: bodockDisplayName(
                  widget.module.id,
                  fallback: widget.module.name,
                ),
                subtitle: widget.module.description,
              ),
            ),
            Expanded(child: remote),
          ],
        ),
      ),
    );
  }
}

/// Real Embedded In-App WebView Container for Second-Layer modules.
/// - Android / macOS / iOS: `WebViewWidget` (`webview_flutter`)
/// - Windows: real Edge WebView2 (`webview_windows`)
/// - Linux / Web / `flutter test`: graceful in-app Bo-dock container card (never crashes,
///   and NEVER auto-launches external browsers like msedge/Safari/Firefox).
class _BodockNativeWebContainer extends StatefulWidget {
  const _BodockNativeWebContainer({
    required this.url,
    required this.moduleId,
    this.title,
    this.manager,
  });

  final String url;
  final String moduleId;
  final String? title;
  final BodockModuleManager? manager;

  @override
  State<_BodockNativeWebContainer> createState() =>
      _BodockNativeWebContainerState();
}

class _BodockNativeWebContainerState extends State<_BodockNativeWebContainer> {
  wf.WebViewController? _flutterController;
  ww.WebviewController? _windowsController;
  final List<StreamSubscription<dynamic>> _winSubs = [];

  String _currentUrl = '';
  double _progress = 0.0;
  bool _isLoading = true;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _windowsReady = false;
  bool _disposed = false;
  String? _engineError;

  bool get _isFlutterWebViewPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  bool get _isWindowsWebViewPlatform => !kIsWeb && Platform.isWindows;

  String get _effectiveInitialUrl => widget.url.trim().isNotEmpty
      ? widget.url.trim()
      : 'https://bodock.web.app';

  @override
  void initState() {
    super.initState();
    _currentUrl = _effectiveInitialUrl;
    _initEmbeddedEngine();
  }

  @override
  void didUpdateWidget(covariant _BodockNativeWebContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _currentUrl = _effectiveInitialUrl;
      _loadUrl(_currentUrl);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in _winSubs) {
      sub.cancel();
    }
    _winSubs.clear();
    final winCtrl = _windowsController;
    _windowsController = null;
    if (winCtrl != null) {
      unawaited(winCtrl.dispose());
    }
    super.dispose();
  }

  String _buildBodockSdkScript() {
    final mgr = widget.manager;
    final ctxJson = jsonEncode({
      'moduleId': widget.moduleId,
      'schoolId': mgr?.schoolId ?? '',
      'schoolName': mgr?.schoolName ?? '',
      'role': mgr?.userRole ?? 'class',
      'grade': mgr?.grade ?? 1,
      'classNo': mgr?.classNo ?? 1,
    });
    return '''
(function() {
  var ctx = $ctxJson;
  if (!window.__bodockPending) {
    window.__bodockPending = {};
    window.__bodockSeq = 0;
  }
  window.__bodockResolve = function(id, ok, data, error) {
    var pending = window.__bodockPending && window.__bodockPending[id];
    if (!pending) return;
    delete window.__bodockPending[id];
    if (ok) pending.resolve(data);
    else pending.reject(new Error(error || 'BodockSDK call failed'));
  };
  function postToHost(payload) {
    var raw = JSON.stringify(payload);
    if (window.BodockBridge && typeof window.BodockBridge.postMessage === 'function') {
      window.BodockBridge.postMessage(raw);
      return true;
    }
    if (window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === 'function') {
      window.chrome.webview.postMessage(raw);
      return true;
    }
    if (window.parent && window.parent !== window && typeof window.parent.postMessage === 'function') {
      window.parent.postMessage({ __bodockBridge: true, payload: payload }, '*');
      return true;
    }
    return false;
  }
  function invoke(service, method, params) {
    return new Promise(function(resolve, reject) {
      var id = 'bdk_' + (++window.__bodockSeq) + '_' + Date.now();
      window.__bodockPending[id] = { resolve: resolve, reject: reject };
      var sent = postToHost({ id: id, service: service, method: method, params: params || {} });
      if (!sent) {
        delete window.__bodockPending[id];
        reject(new Error('BodockBridge not available'));
        return;
      }
      setTimeout(function() {
        if (window.__bodockPending && window.__bodockPending[id]) {
          delete window.__bodockPending[id];
          reject(new Error('BodockSDK timeout: ' + service + '.' + method));
        }
      }, 15000);
    });
  }
  window.BodockSDK = {
    version: '0.7.0.0',
    context: ctx,
    school: {
      getProfile: function() { return invoke('sys-school', 'getProfile', {}); }
    },
    neis: {
      getTimetable: function(opts) { return invoke('sys-neis', 'getTimetable', opts || {}); },
      getMeal: function(opts) { return invoke('sys-neis', 'getMeal', opts || {}); }
    },
    kv: {
      get: function(key) { return invoke('sys-kv', 'get', { key: String(key) }); },
      set: function(key, value) { return invoke('sys-kv', 'set', { key: String(key), value: value }); }
    },
    ui: {
      toast: function(message) { return invoke('sys-ui', 'toast', { message: String(message || '') }); },
      openModule: function(moduleId, params) { return invoke('sys-ui', 'openModule', { moduleId: String(moduleId || ''), params: params || {} }); }
    }
  };
  try {
    window.dispatchEvent(new CustomEvent('bodock:ready', { detail: window.BodockSDK }));
  } catch (_) {}
})();
''';
  }

  Future<void> _runJavaScript(String script) async {
    try {
      if (_flutterController != null) {
        await _flutterController!.runJavaScript(script);
      } else if (_windowsController != null && _windowsReady) {
        await _windowsController!.executeScript(script);
      }
    } catch (_) {
      // Ignore JS execution errors on closed or cross-origin frames.
    }
  }

  Future<void> _injectBodockSdk() async {
    await _runJavaScript(_buildBodockSdkScript());
  }

  Future<void> _handleBridgeMessage(dynamic rawMessage) async {
    Map<String, dynamic>? payload;
    try {
      if (rawMessage is String) {
        final decoded = jsonDecode(rawMessage);
        if (decoded is Map<String, dynamic>) payload = decoded;
      } else if (rawMessage is Map) {
        payload = Map<String, dynamic>.from(rawMessage);
      }
    } catch (_) {
      return;
    }
    if (payload == null) return;

    final reqId = payload['id']?.toString();
    final service = payload['service']?.toString() ?? '';
    final method = payload['method']?.toString() ?? '';
    final params = payload['params'] is Map
        ? Map<String, dynamic>.from(payload['params'] as Map)
        : <String, dynamic>{};

    Future<void> respond(bool ok, dynamic data, String? error) async {
      if (reqId == null || reqId.isEmpty) return;
      final call =
          'window.__bodockResolve && window.__bodockResolve(${jsonEncode(reqId)}, $ok, ${jsonEncode(data)}, ${jsonEncode(error)});';
      await _runJavaScript(call);
    }

    try {
      final mgr = widget.manager;
      if (service == 'sys-ui') {
        if (method == 'toast') {
          final msg = params['message']?.toString() ?? '';
          if (mounted && msg.isNotEmpty) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(msg),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          await respond(true, {'shown': true}, null);
          return;
        }
        if (method == 'openModule') {
          final targetId = params['moduleId']?.toString() ?? '';
          final targetParams = params['params'] is Map
              ? Map<String, dynamic>.from(params['params'] as Map)
              : <String, dynamic>{};
          if (mgr != null && targetId.isNotEmpty) {
            await mgr.syscalls.openModule(targetId, targetParams);
          }
          await respond(true, {'opened': targetId}, null);
          return;
        }
      }

      if (mgr == null) {
        await respond(false, null, 'Kernel manager unavailable');
        return;
      }

      if (service == 'sys-kv') {
        final key = params['key']?.toString() ?? '';
        if (method == 'get') {
          final val = await mgr.syscalls.kvGet(widget.moduleId, key);
          await respond(true, val, null);
          return;
        }
        if (method == 'set') {
          await mgr.syscalls.kvSet(widget.moduleId, key, params['value']);
          await respond(true, {'ok': true}, null);
          return;
        }
      }

      if (service == 'sys-school' || service == 'sys-neis') {
        final res = await mgr.syscalls.ipcCall(service, method, params);
        await respond(true, res, null);
        return;
      }

      await respond(false, null, 'Unsupported BodockSDK call: $service.$method');
    } catch (e) {
      await respond(false, null, e.toString());
    }
  }

  Future<void> _initEmbeddedEngine() async {
    final target = _effectiveInitialUrl;
    if (_isFlutterWebViewPlatform) {
      try {
        final ctrl = wf.WebViewController()
          ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
          ..setBackgroundColor(BodockColors.background)
          ..addJavaScriptChannel(
            'BodockBridge',
            onMessageReceived: (wf.JavaScriptMessage message) {
              unawaited(_handleBridgeMessage(message.message));
            },
          )
          ..setNavigationDelegate(
            wf.NavigationDelegate(
              onProgress: (int progress) {
                if (!mounted) return;
                setState(() {
                  _progress = (progress / 100.0).clamp(0.0, 1.0);
                  _isLoading = progress < 100;
                });
              },
              onPageStarted: (String url) {
                if (!mounted) return;
                setState(() {
                  _currentUrl = url;
                  _isLoading = true;
                  _engineError = null;
                });
              },
              onPageFinished: (String url) async {
                if (!mounted) return;
                await _injectBodockSdk();
                final back = await _flutterController?.canGoBack() ?? false;
                final fwd = await _flutterController?.canGoForward() ?? false;
                if (!mounted) return;
                setState(() {
                  _currentUrl = url;
                  _isLoading = false;
                  _progress = 1.0;
                  _canGoBack = back;
                  _canGoForward = fwd;
                });
              },
              onUrlChange: (wf.UrlChange change) {
                if (!mounted || change.url == null) return;
                setState(() => _currentUrl = change.url!);
              },
              onWebResourceError: (wf.WebResourceError error) {
                if (!mounted) return;
                if (error.isForMainFrame ?? true) {
                  setState(() {
                    _isLoading = false;
                    _engineError = error.description;
                  });
                }
              },
            ),
          );
        await ctrl.loadRequest(Uri.parse(target));
        if (!mounted) return;
        setState(() {
          _flutterController = ctrl;
          _engineError = null;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _flutterController = null;
          _isLoading = false;
          _engineError = '임베디드 WebView 초기화 대기: $e';
        });
      }
      return;
    }

    if (_isWindowsWebViewPlatform) {
      ww.WebviewController? ctrl;
      try {
        ctrl = ww.WebviewController();
        await ctrl.initialize();
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        await ctrl.setBackgroundColor(BodockColors.background);
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        await ctrl.setPopupWindowPolicy(ww.WebviewPopupWindowPolicy.sameWindow);
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        await ctrl.loadUrl(target);
        if (_disposed || !mounted) {
          unawaited(ctrl.dispose());
          return;
        }
        _winSubs.add(
          ctrl.url.listen((url) {
            if (_disposed || !mounted) return;
            setState(() => _currentUrl = url);
          }),
        );
        _winSubs.add(
          ctrl.webMessage.listen((message) {
            if (_disposed || !mounted) return;
            unawaited(_handleBridgeMessage(message));
          }),
        );
        _winSubs.add(
          ctrl.loadingState.listen((state) {
            if (_disposed || !mounted) return;
            if (state == ww.LoadingState.navigationCompleted) {
              unawaited(_injectBodockSdk());
            }
            setState(() {
              _isLoading = state == ww.LoadingState.loading;
              _progress = _isLoading ? 0.55 : 1.0;
            });
          }),
        );
        _winSubs.add(
          ctrl.historyChanged.listen((history) {
            if (_disposed || !mounted) return;
            setState(() {
              _canGoBack = history.canGoBack;
              _canGoForward = history.canGoForward;
            });
          }),
        );
        setState(() {
          _windowsController = ctrl;
          _windowsReady = true;
          _isLoading = false;
          _engineError = null;
        });
      } catch (e) {
        if (_disposed && ctrl != null) {
          unawaited(ctrl.dispose());
          return;
        }
        if (_disposed || !mounted) return;
        setState(() {
          _windowsReady = false;
          _isLoading = false;
          _engineError = 'Windows WebView2 초기화 오류: $e';
        });
      }
      return;
    }

    // Linux / Web / Test graceful in-app container
    if (mounted) {
      setState(() {
        _isLoading = false;
        _progress = 1.0;
      });
    }
  }

  Future<void> _loadUrl(String url) async {
    setState(() {
      _isLoading = true;
      _engineError = null;
    });
    try {
      if (_flutterController != null) {
        await _flutterController!.loadRequest(Uri.parse(url));
      } else if (_windowsController != null && _windowsReady) {
        await _windowsController!.loadUrl(url);
      } else {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _engineError = '페이지 로드 오류: $e';
      });
    }
  }

  Future<void> _goBack() async {
    if (_flutterController != null) {
      if (await _flutterController!.canGoBack()) {
        await _flutterController!.goBack();
        return;
      }
    } else if (_windowsController != null && _windowsReady && _canGoBack) {
      await _windowsController!.goBack();
      return;
    }
    if (mounted) {
      await Navigator.of(context).maybePop();
    }
  }

  Future<void> _goForward() async {
    if (_flutterController != null) {
      if (await _flutterController!.canGoForward()) {
        await _flutterController!.goForward();
      }
    } else if (_windowsController != null && _windowsReady && _canGoForward) {
      await _windowsController!.goForward();
    }
  }

  Future<void> _reload() async {
    setState(() {
      _isLoading = true;
      _engineError = null;
    });
    if (_flutterController != null) {
      await _flutterController!.reload();
    } else if (_windowsController != null && _windowsReady) {
      await _windowsController!.reload();
    } else {
      await _initEmbeddedEngine();
    }
  }

  Future<void> _copyUrl() async {
    await Clipboard.setData(ClipboardData(text: _currentUrl));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text(
          'URL이 클립보드에 복사되었습니다.',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
        ),
        backgroundColor: BodockColors.cyan,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  String get _engineBadgeLabel {
    if (_flutterController != null) {
      return Platform.isMacOS
          ? 'macOS WKWebView'
          : Platform.isIOS
              ? 'iOS WKWebView'
              : 'Android WebView';
    }
    if (_windowsReady && _windowsController != null) {
      return 'Windows Edge WebView2';
    }
    if (kIsWeb) return 'In-App Web Container';
    return 'In-App Container (${Platform.operatingSystem})';
  }

  @override
  Widget build(BuildContext context) {
    final displayTitle = (widget.title != null && widget.title!.trim().isNotEmpty)
        ? widget.title!.trim()
        : bodockDisplayName(widget.moduleId, fallback: 'WebDock');

    return Container(
      color: BodockColors.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolbar(displayTitle),
          if (_isLoading)
            LinearProgressIndicator(
              value: _progress > 0 && _progress < 1 ? _progress : null,
              minHeight: 2.5,
              backgroundColor: BodockColors.surface,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(BodockColors.cyan),
            ),
          Expanded(
            child: _buildWebBody(displayTitle),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(String displayTitle) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        color: BodockColors.surface,
        border: Border(
          bottom: BorderSide(color: BodockColors.border),
        ),
      ),
      child: Row(
        children: [
          Tooltip(
            message: '뒤로가기',
            child: InkWell(
              onTap: _goBack,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: BodockColors.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BodockColors.border),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 15,
                      color: BodockColors.textPrimary,
                    ),
                    SizedBox(width: 4),
                    Text(
                      '뒤로가기',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: '앞으로',
            onPressed: _canGoForward ? _goForward : null,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.arrow_forward_ios_rounded,
              size: 15,
              color: _canGoForward
                  ? BodockColors.textPrimary
                  : BodockColors.textSecondary.withValues(alpha: 0.4),
            ),
          ),
          IconButton(
            tooltip: '새로고침',
            onPressed: _reload,
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Icons.refresh_rounded,
              size: 18,
              color: BodockColors.cyan,
            ),
          ),
          const SizedBox(width: 6),
          BodockPluginLogo(moduleId: widget.moduleId, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: BodockColors.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BodockColors.border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    size: 14,
                    color: BodockColors.cyan,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$displayTitle · $_currentUrl',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: _copyUrl,
                    child: const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Icon(
                        Icons.copy_rounded,
                        size: 14,
                        color: BodockColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: '닫기',
            child: IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: BodockColors.elevated,
                foregroundColor: BodockColors.textPrimary,
              ),
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebBody(String displayTitle) {
    if (_flutterController != null) {
      return wf.WebViewWidget(controller: _flutterController!);
    }
    if (_windowsReady && _windowsController != null) {
      return ww.Webview(_windowsController!);
    }

    // Graceful in-app container card for Linux / Web / headless widget tests
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: BodockColors.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: BodockColors.primary.withValues(alpha: 0.45),
              ),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                BodockPluginLogo(moduleId: widget.moduleId, size: 58),
                const SizedBox(height: 14),
                Text(
                  displayTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: BodockColors.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: BodockColors.cyan.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    _engineBadgeLabel,
                    style: const TextStyle(
                      color: BodockColors.cyan,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _engineError ??
                      'Bo-dock 인앱 웹 컨테이너가 활성 상태입니다. (Android · macOS · iOS · Windows에서 네이티브 임베디드 WebView로 렌더링됩니다)',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: BodockColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: BodockColors.border),
                  ),
                  child: SelectableText(
                    _currentUrl,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: BodockColors.cyan,
                      fontSize: 12.5,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _reload,
                      style: FilledButton.styleFrom(
                        backgroundColor: BodockColors.primary,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text(
                        '새로고침',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyUrl,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: BodockColors.textPrimary,
                        side: const BorderSide(color: BodockColors.border),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('URL 복사'),
                    ),
                  ],
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}
