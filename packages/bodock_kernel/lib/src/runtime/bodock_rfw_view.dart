import 'dart:async';
import 'dart:io' show Platform, Process;
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, MethodChannel;
import 'package:rfw/formats.dart' show parseLibraryFile;
import 'package:rfw/rfw.dart';

import '../boardest_ui/boardest_assessment_view.dart';
import '../boardest_ui/boardest_board_tools_view.dart';
import '../boardest_ui/boardest_clock_view.dart';
import '../boardest_ui/boardest_cloud_view.dart';
import '../boardest_ui/boardest_meal_view.dart';
import '../boardest_ui/boardest_portal_views.dart';
import '../boardest_ui/boardest_timetable_view.dart';
import '../models/bodock_module.dart';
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
    this.initialParams = const {},
    this.onOpenWebView,
  });

  final BodockModuleManager manager;
  final BodockModuleManifest module;
  final bool isWidgetMode;
  final Map<String, dynamic> initialParams;
  final Widget Function(String url, String moduleId)? onOpenWebView;

  @override
  State<BodockRfwView> createState() => _BodockRfwViewState();
}

class _BodockRfwViewState extends State<BodockRfwView> {
  final Runtime _runtime = Runtime();
  final DynamicContent _data = DynamicContent();
  bool _loaded = false;
  String? _error;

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

  @override
  void initState() {
    super.initState();
    _initRuntime();
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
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

      _runtime.update(_mainLib, parseLibraryFile(rfwSource));
      _seedInitialData();
      await _hydratePersistedData();
      _startClockTicker();
      if (mounted) {
        setState(() => _loaded = true);
      }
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
      'BoardestBoardToolsView': (BuildContext context, DataSource source) {
        return BoardestBoardToolsView(manager: widget.manager);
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
                  'https://boardest-teacher-oauth.web.app/pair?sid=$sid')
              : 'https://boardest-teacher-oauth.web.app/pair?sid=$sid';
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
      data: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF00F5D4),
        scaffoldBackgroundColor: const Color(0xFF090D16),
      ),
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

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(_error!, style: const TextStyle(fontSize: 12)),
        ),
      );
    }
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return _wrapMaterialHost(
      context,
      RemoteWidget(
        runtime: _runtime,
        data: _data,
        widget: const FullyQualifiedWidgetName(_mainLib, 'root'),
        onEvent: (String name, DynamicMap arguments) {
          _handleEvent(name, arguments);
        },
      ),
    );
  }
}

/// Native OS Second-Layer Browser Container.
/// Automatically launches the target URL in the host OS browser engine
/// (Windows Edge App Window, macOS Safari, Android Firefox/OS browser via
/// MethodChannel, or Linux xdg-open) and provides a "다시 열기" action.
class _BodockNativeWebContainer extends StatefulWidget {
  const _BodockNativeWebContainer({
    required this.url,
    required this.moduleId,
  });

  final String url;
  final String moduleId;

  @override
  State<_BodockNativeWebContainer> createState() =>
      _BodockNativeWebContainerState();
}

class _BodockNativeWebContainerState extends State<_BodockNativeWebContainer> {
  static const MethodChannel _androidBridge =
      MethodChannel('com.launcher3.flutter/bridge');

  static const Color _bgDark = Color(0xFF090D16);
  static const Color _cardDark = Color(0xFF151929);
  static const Color _cyan = Color(0xFF00F5D4);
  static const Color _orange = Color(0xFFFF8906);
  static const Color _green = Color(0xFF2CB67D);

  bool _isLaunching = false;
  String _statusMessage = '네이티브 OS 브라우저 컨테이너 실행 준비 중...';
  String? _errorMessage;
  int _launchCount = 0;

  @override
  void initState() {
    super.initState();
    _launchNativeBrowser();
  }

  @override
  void didUpdateWidget(covariant _BodockNativeWebContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _launchNativeBrowser();
    }
  }

  String get _engineLabel {
    if (kIsWeb) return 'Web Browser';
    if (Platform.isWindows) return 'Windows Edge App (msedge --app)';
    if (Platform.isMacOS) return 'macOS Safari';
    if (Platform.isAndroid) return 'Android Firefox / OS Browser';
    if (Platform.isLinux) return 'Linux Native Browser (xdg-open)';
    return 'Native OS Browser';
  }

  Future<void> _launchNativeBrowser() async {
    final targetUrl = widget.url.trim().isNotEmpty
        ? widget.url.trim()
        : 'https://bodock.web.app';
    if (mounted) {
      setState(() {
        _isLaunching = true;
        _errorMessage = null;
        _statusMessage = '$_engineLabel 실행 중...';
      });
    }

    try {
      if (kIsWeb) {
        if (mounted) {
          setState(() {
            _isLaunching = false;
            _statusMessage = '웹 환경에서는 아래 URL을 새 탭에서 열어 주세요.';
          });
        }
        return;
      }

      if (Platform.isWindows) {
        try {
          await Process.start(
            'cmd',
            ['/c', 'start', '', 'msedge', '--app=$targetUrl'],
            runInShell: true,
          );
        } catch (_) {
          await Process.start(
            'cmd',
            ['/c', 'start', '', targetUrl],
            runInShell: true,
          );
        }
      } else if (Platform.isMacOS) {
        await Process.start('open', ['-a', 'Safari', targetUrl]);
      } else if (Platform.isAndroid) {
        await _androidBridge.invokeMethod<dynamic>(
          'openSecondLayerUrl',
          <String, dynamic>{'url': targetUrl},
        );
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [targetUrl]);
      } else {
        throw UnsupportedError('지원하지 않는 OS 플랫폼입니다.');
      }

      if (!mounted) return;
      setState(() {
        _isLaunching = false;
        _launchCount++;
        _statusMessage = '$_engineLabel 컨테이너가 실행되었습니다.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLaunching = false;
        _errorMessage = '브라우저 실행 오류: $e';
        _statusMessage = '자동 실행에 실패했습니다. 아래 버튼으로 다시 시도해 주세요.';
      });
    }
  }

  Future<void> _copyUrl() async {
    await Clipboard.setData(ClipboardData(text: widget.url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'URL이 클립보드에 복사되었습니다.',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
        ),
        backgroundColor: _cyan,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasError = _errorMessage != null;
    final statusColor = hasError ? _orange : (_launchCount > 0 ? _green : _cyan);

    return Container(
      color: _bgDark,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: _cardDark,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _cyan.withValues(alpha: 0.32)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: _cyan.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _cyan.withValues(alpha: 0.45)),
                ),
                child: const Icon(
                  Icons.open_in_browser_rounded,
                  size: 32,
                  color: _cyan,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Second-Layer Native OS Container (${widget.moduleId})',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withValues(alpha: 0.5)),
                ),
                child: Text(
                  _engineLabel,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _statusMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 13.5,
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _orange, fontSize: 12),
                ),
              ],
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: _bgDark,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.1),
                  ),
                ),
                child: SelectableText(
                  widget.url,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: _cyan,
                    fontSize: 12.5,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed: _isLaunching ? null : _launchNativeBrowser,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _cyan,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: _isLaunching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text(
                      '다시 열기',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _copyUrl,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 17),
                    label: const Text('URL 복사'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
