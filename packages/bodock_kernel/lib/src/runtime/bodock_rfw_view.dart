import 'dart:math';

import 'package:flutter/material.dart';
import 'package:rfw/formats.dart' show parseLibraryFile;
import 'package:rfw/rfw.dart';

import '../models/bodock_module.dart';
import 'bodock_module_manager.dart';

/// Native Flutter RFW (Remote Flutter Widgets) renderer for Layer 1B Bo-dock modules.
/// Renders `.rfwtxt` layouts natively at 60fps and dispatches RFW events to module logic / sys.ipc.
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

  static const LibraryName _coreWidgets = LibraryName(<String>['core', 'widgets']);
  static const LibraryName _coreMaterial = LibraryName(<String>['core', 'material']);
  static const LibraryName _bodockCore = LibraryName(<String>['bodock', 'core']);
  static const LibraryName _mainLib = LibraryName(<String>['main']);

  @override
  void initState() {
    super.initState();
    _initRuntime();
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
        setState(() => _error = 'RFW UI 파일을 찾을 수 없습니다 ($fileName)');
        return;
      }

      _runtime.update(_mainLib, parseLibraryFile(rfwSource));
      _seedInitialData();
      if (mounted) {
        setState(() => _loaded = true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'RFW 렌더링 오류: $e');
      }
    }
  }

  LocalWidgetLibrary _createBodockCoreWidgets() {
    return LocalWidgetLibrary(<String, LocalWidgetBuilder>{
      'BodockWebView': (BuildContext context, DataSource source) {
        final url = source.v<String>(<Object>['url']) ?? 'https://bodock.web.app';
        final modId = source.v<String>(<Object>['moduleId']) ?? 'second-layer';
        if (widget.onOpenWebView != null) {
          return widget.onOpenWebView!(url, modId);
        }
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.public, size: 48, color: Color(0xFF00F5D4)),
                const SizedBox(height: 12),
                Text(
                  'Second-Layer Web Container ($modId)',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                SelectableText(url, style: const TextStyle(color: Colors.blueAccent)),
              ],
            ),
          ),
        );
      },
    });
  }

  void _seedInitialData() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    const days = ['월', '화', '수', '목', '금', '토', '일'];
    final weekday = days[(now.weekday - 1).clamp(0, 6)];

    final defaults = <String, Object>{
      'title': widget.initialParams['title']?.toString() ?? widget.module.name,
      'subtitle': widget.module.description,
      'url': widget.initialParams['url']?.toString() ?? 'https://bodock.web.app',
      'targetModuleId':
          widget.initialParams['moduleId']?.toString() ?? widget.module.id,
      'timeText': '$hh:$mm',
      'dateText': '${now.year}년 ${now.month}월 ${now.day}일 ($weekday)',
      'periodLabel': '수업 진행 중 · Bo-dock 실시간 시계',
      'timerStatus': '타이머 대기 중',
      'header': '오늘의 시간표 (1-1)',
      'currentPeriod': '2교시 · 수학 (이교사)',
      'nextPeriod': '다음: 3교시 영어 (10:50)',
      'summaryText': '1교시 국어 | 2교시 수학 | 3교시 영어 | 4교시 정보 | 5교시 과학 | 6교시 체육',
      'menuPreview': '현미밥 · 쇠고기미역국 · 돈육김치볶음',
      'menuFull': '현미밥\n쇠고기미역국 (5.6.16)\n돈육김치볶음 (5.6.9.10)\n계란말이 (1)\n배추김치 (9)\n제철과일',
      'calories': '785.4 Kcal',
      'callBanner': '급식 대기 중 (RTDB Zero-Waste 연동)',
      'nextAssessment': 'D-3 · 정보 알고리즘 수행평가',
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

  Future<void> _handleEvent(String name, DynamicMap arguments) async {
    final syscalls = widget.manager.syscalls;
    switch (name) {
      case 'start_timer':
        final mins = arguments['minutes'] ?? 5;
        _data.update('timerStatus', '$mins분 집중 타이머 실행 중');
        break;
      case 'reset_timer':
        _data.update('timerStatus', '타이머 초기화됨');
        break;
      case 'refresh':
        final res = await syscalls.ipcCall('sys-neis', 'getTimetable', {});
        if (res is Map && res['periods'] is List) {
          final text = (res['periods'] as List)
              .map((p) => '${p['period']}교시 ${p['subject']}')
              .join(' | ');
          _data.update('summaryText', text);
        }
        break;
      case 'refresh_meal':
        final res = await syscalls.ipcCall('sys-neis', 'getMeal', {});
        if (res is Map && res['dishes'] is List) {
          final dishes = (res['dishes'] as List).map((e) => e.toString()).toList();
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
          _data.update('otpDisplay', 'OTP: ${res['code']}');
          _data.update('lastAction', '6자리 Stegano OTP 발급 완료');
        }
        break;
      case 'send_meal_call':
        await syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
          'schoolCode': 'demo',
          'targetClass': 'ALL',
        });
        _data.update('lastAction', '전 학급 급식 호출 전송 완료!');
        break;
      case 'pick_random':
        final maxVal = (arguments['max'] as num?)?.toInt() ?? 30;
        final picked = Random().nextInt(maxVal) + 1;
        _data.update('pickedStudent', '당첨 번호: $picked번!');
        break;
      case 'open_pdf_viewer':
        await syscalls.openModule('second-layer', {
          'url': 'https://bdo.web.app/pdf-pen/',
          'title': 'PDF · 판서 뷰어',
          'moduleId': 'pdf-pen',
        });
        break;
      case 'open_canva':
        await syscalls.openModule('second-layer', {
          'url': 'https://www.canva.com',
          'title': 'Canva 교안',
          'moduleId': 'canva',
        });
        break;
    }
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
    return RemoteWidget(
      runtime: _runtime,
      data: _data,
      widget: const FullyQualifiedWidgetName(_mainLib, 'root'),
      onEvent: (String name, DynamicMap arguments) {
        _handleEvent(name, arguments);
      },
    );
  }
}
