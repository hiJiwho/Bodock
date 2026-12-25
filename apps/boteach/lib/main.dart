import 'dart:async';
import 'dart:math';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Parses `--module=<id>`, `--module <id>`, or `boteach://...` CLI/deep-link arguments.
String? parseBoteachModuleArg(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i].trim();
    if (arg.isEmpty) continue;
    if (arg.toLowerCase().startsWith('boteach://')) {
      final parsed = parseBoteachDeepLink(arg);
      if (parsed != null && parsed.isNotEmpty) return parsed;
    }
    if (arg.startsWith('--module=')) {
      return _sanitizeBoteachModuleId(arg.substring('--module='.length));
    }
    if (arg == '--module' && i + 1 < args.length) {
      return _sanitizeBoteachModuleId(args[i + 1]);
    }
  }
  return null;
}

/// Parses a `boteach://` deep-link URI into a target module ID.
/// Supports `boteach://meal-call`, `boteach://module/meal-call`,
/// `boteach://open/otp-passkey`, and `boteach://launch?module=assessment`.
String? parseBoteachDeepLink(String rawUri) {
  final uri = Uri.tryParse(rawUri.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'boteach') return null;

  final queryModule = uri.queryParameters['module']?.trim();
  if (queryModule != null && queryModule.isNotEmpty) {
    return _sanitizeBoteachModuleId(queryModule);
  }

  final host = uri.host.trim().toLowerCase();
  final segments = uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
  if (host == 'module' || host == 'open' || host == 'launch') {
    if (segments.isNotEmpty) {
      return _sanitizeBoteachModuleId(segments.first);
    }
    return null;
  }
  if (host.isNotEmpty) {
    return _sanitizeBoteachModuleId(host);
  }
  if (segments.isNotEmpty) {
    return _sanitizeBoteachModuleId(segments.first);
  }
  return null;
}

String? _sanitizeBoteachModuleId(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty ||
      trimmed.contains('\u0000') ||
      trimmed.contains('..') ||
      trimmed.contains('/') ||
      trimmed.contains('\\')) {
    return null;
  }
  final canonical = BodockModuleIds.canonicalize(trimmed);
  if (!RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$').hasMatch(canonical)) {
    return null;
  }
  return canonical;
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  installBodockGlobalErrorHandlers(appTag: 'Bo-teach');
  installBodockHttpOverrides();
  final initialModuleId = parseBoteachModuleArg(args);
  runApp(BoteachApp(initialModuleId: initialModuleId));
}

class BoteachApp extends StatelessWidget {
  const BoteachApp({
    super.key,
    this.manager,
    this.initialModuleId,
  });

  final BodockModuleManager? manager;
  final String? initialModuleId;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bo-teach — 모듈형 교사 허브 워크스페이스',
      debugShowCheckedModeBanner: false,
      theme: bodockThemeData().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0A0D14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF6366F1),
          secondary: Color(0xFF22D3EE),
          surface: Color(0xFF111827),
        ),
      ),
      highContrastTheme: bodockThemeData(highContrast: true),
      home: BoteachWorkspaceScreen(
        manager: manager,
        initialModuleId: initialModuleId,
      ),
    );
  }
}

enum _StageMode { module, allModules, store }

enum _CatalogFilter { all, teacherOnly, shared, installed }

class BoteachWorkspaceScreen extends StatefulWidget {
  const BoteachWorkspaceScreen({
    super.key,
    this.manager,
    this.initialModuleId,
  });

  final BodockModuleManager? manager;
  final String? initialModuleId;

  @override
  State<BoteachWorkspaceScreen> createState() => _BoteachWorkspaceScreenState();
}

class _BoteachWorkspaceScreenState extends State<BoteachWorkspaceScreen> {
  static const String _pinnedPrefKey = 'boteach_pinned_modules_v1';

  static const List<String> _defaultPinnedIds = [
    'otp-passkey',
    'meal-call',
    'class-msg',
    'class-monitor',
    'assessment',
    'pc-sync',
    'drive-manager',
  ];

  /// Fallback native module IDs used by [BodockModuleView] when a `.BDM` package
  /// has not yet been downloaded into [BodockEvcRuntime].
  static const Map<String, String> _nativeFallbackIds = {
    'otp-passkey': 'mod-teacher',
    'meal-call': 'mod-mealcall-teacher',
    'class-msg': 'mod-msgdock-teacher',
    'class-monitor': 'mod-teacher',
    'assessment': 'mod-assessment-teacher',
    'pc-sync': 'mod-cloud',
    'drive-manager': 'mod-cloud',
    'teacher-hub': 'mod-teacher',
    'clock': 'mod-clock',
    'timetable': 'mod-timetable',
    'meal': 'mod-meal',
    'cloud': 'mod-cloud',
    'pendock': 'mod-pendock',
    'files': 'mod-filesdock',
    'random': 'mod-randomdock',
    'noise': 'mod-noisedock',
  };

  /// Built-in v3 teacher + shared module metadata so Bo-teach stays usable
  /// offline and seamlessly merges with live `registry.json` v3 updates.
  static const List<BodockModuleManifest> _builtInTeacherCatalog = [
    // Teacher-specific first-party modules
    BodockModuleManifest(
      id: 'otp-passkey',
      name: 'OTP · Passkey',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['teacher'],
      roles: ['teacher'],
      category: 'teacher',
      description: '6자리 Stegano/RFC6238 OTP 발급 및 1초 QR/Passkey 클라우드 승인',
      icon: 'key',
      accentColor: '#22D3EE',
    ),
    BodockModuleManifest(
      id: 'meal-call',
      name: '급식 호출',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['teacher'],
      roles: ['teacher'],
      category: 'teacher',
      description: '학년·반별 또는 전 학급 실시간 급식 호출 및 순서 안내 브로드캐스트',
      icon: 'restaurant',
      accentColor: '#F59E0B',
    ),
    BodockModuleManifest(
      id: 'class-msg',
      name: '교실 쪽지',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['teacher'],
      roles: ['teacher'],
      category: 'teacher',
      description: '학급 전자칠판 긴급·일반 쪽지 및 공지 전송, 수신 확인 로그',
      icon: 'campaign',
      accentColor: '#6366F1',
    ),
    BodockModuleManifest(
      id: 'class-monitor',
      name: '교실 현황',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['teacher'],
      roles: ['teacher'],
      category: 'teacher',
      description: '24시간 Zero-Waste 온라인 교실 대시보드 및 학급별 원클릭 제어',
      icon: 'tv',
      accentColor: '#34D399',
    ),
    BodockModuleManifest(
      id: 'pc-sync',
      name: 'PC 자동 동기화',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['teacher'],
      roles: ['teacher'],
      category: 'teacher',
      description: 'PC 교안 폴더 ↔ Google Drive(bst-save/pen/textbookpro) 실시간 미러링',
      icon: 'sync',
      accentColor: '#38BDF8',
    ),
    BodockModuleManifest(
      id: 'drive-manager',
      name: 'Drive 교안 허브',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['teacher'],
      roles: ['teacher'],
      category: 'teacher',
      description: '초대형 카드·리스트 Google Drive 교안 탐색기, 확장자 필터 및 TBP 관리',
      icon: 'folder_copy',
      accentColor: '#818CF8',
    ),
    BodockModuleManifest(
      id: 'teacher-hub',
      name: '교사 통합 허브',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['teacher'],
      roles: ['teacher'],
      category: 'teacher',
      description: 'OTP · 온라인 교실 · 급식 호출 · 교실 쪽지 통합 컨트롤 센터',
      icon: 'co_present',
      accentColor: '#6366F1',
    ),
    // Shared classroom + teacher modules
    BodockModuleManifest(
      id: 'assessment',
      name: '수행평가',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'academic',
      description: '과목별 수행평가 출제·수정·삭제 및 학급 D-Day 위젯 실시간 동기화',
      icon: 'assignment_turned_in',
      accentColor: '#A855F7',
    ),
    BodockModuleManifest(
      id: 'timetable',
      name: '시간표',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'academic',
      description: '컴시간 교사·학급 일간/주간 시간표 및 시정표 편집기',
      icon: 'calendar_view_week',
      accentColor: '#6366F1',
    ),
    BodockModuleManifest(
      id: 'meal',
      name: '급식 식단',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'academic',
      description: 'NEIS 오늘·내일·3일 급식 및 19종 법정 알레르기 필터',
      icon: 'restaurant_menu',
      accentColor: '#F59E0B',
    ),
    BodockModuleManifest(
      id: 'clock',
      name: '시계 · 타이머',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'classroom',
      description: 'NTP 동기화 시계, 교시 진행률, 포모도로 타이머 & 스톱워치',
      icon: 'schedule',
      accentColor: '#3B82F6',
    ),
    BodockModuleManifest(
      id: 'pendock',
      name: '판서 화이트보드',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'lesson',
      description: '1/2/4분할 전자칠판 판서 보드, 형광펜·지우개·저장',
      icon: 'draw',
      accentColor: '#EC4899',
    ),
    BodockModuleManifest(
      id: 'cloud',
      name: 'CloudDock',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'lesson',
      description: 'Zero-Persistence QR/OTP 클라우드 페어링 및 교안 즉시 열기',
      icon: 'cloud_done',
      accentColor: '#22D3EE',
    ),
    BodockModuleManifest(
      id: 'files',
      name: '로컬 · USB 파일',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'lesson',
      description: '로컬 및 USB 교안 탐색기, PDF/TBP/오피스 스마트 라우팅',
      icon: 'folder',
      accentColor: '#10B981',
    ),
    BodockModuleManifest(
      id: 'calendar',
      name: '학사일정',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'academic',
      description: 'NEIS 월간 학사일정 캘린더 및 학교 공지 피드',
      icon: 'event',
      accentColor: '#14B8A6',
    ),
    BodockModuleManifest(
      id: 'dday',
      name: 'D-Day 카운터',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'academic',
      description: '시험·행사 멀티 D-Day 카운터 및 위젯 고정',
      icon: 'flag',
      accentColor: '#F43F5E',
    ),
    BodockModuleManifest(
      id: 'random',
      name: '발표자 · 모둠 추첨',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'classroom',
      description: '비복원 발표자 추첨, 주사위, 자동 모둠 편성 도구',
      icon: 'casino',
      accentColor: '#8B5CF6',
    ),
    BodockModuleManifest(
      id: 'noise',
      name: '교실 소음 측정',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'classroom',
      description: '실시간 dB 게이지 및 조용/토론/발표 임계치 경고',
      icon: 'graphic_eq',
      accentColor: '#14B8A6',
    ),
    BodockModuleManifest(
      id: 'poll',
      name: '실시간 학급 투표',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'classroom',
      description: '2~6지선다 즉석 학급 투표 및 실시간 득표율 막대',
      icon: 'poll',
      accentColor: '#06B6D4',
    ),
    BodockModuleManifest(
      id: 'seat-chart',
      name: '자리 배치도',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'classroom',
      description: '행/열·모둠 자리 편집, 고정석 잠금 및 랜덤 셔플',
      icon: 'grid_on',
      accentColor: '#6366F1',
    ),
    BodockModuleManifest(
      id: 'scoreboard',
      name: '모둠 점수판',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'classroom',
      description: '모둠별 점수·칭찬 스티커 및 타이머 통합 순위판',
      icon: 'emoji_events',
      accentColor: '#FBBF24',
    ),
    BodockModuleManifest(
      id: 'memo',
      name: '알림장 · 메모',
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: ['classroom', 'teacher'],
      roles: ['teacher', 'class'],
      category: 'classroom',
      description: '멀티 컬러 포스트잇 알림판 및 홈 위젯 고정',
      icon: 'sticky_note_2',
      accentColor: '#FDE047',
    ),
  ];

  late final BodockModuleManager _manager;
  late final bool _ownsManager;
  final BodockFloatingWindowController _floatingController =
      BodockFloatingWindowController();

  // Workspace state
  List<String> _pinnedIds = List<String>.from(_defaultPinnedIds);
  String _activeModuleId = _defaultPinnedIds.first;
  _StageMode _stageMode = _StageMode.module;
  _CatalogFilter _catalogFilter = _CatalogFilter.all;
  int _mobileNavIndex = 0;
  bool _loadingRegistry = false;

  // Teacher profile & classroom quick-control state
  String _schoolId = '';
  String _schoolName = '';
  String _teacherEmail = '';
  int _targetGrade = 1;
  int _targetClass = 1;
  bool _targetAllClasses = true;
  List<Map<String, dynamic>> _onlineClassrooms = const [];
  final List<String> _activityLogs = [];

  // Live 60s Stegano OTP state
  String _otpCode = '------';
  int _otpRemainingSec = 0;
  Timer? _otpTimer;

  // Controllers
  final TextEditingController _mealMsgController = TextEditingController();
  final TextEditingController _msgController = TextEditingController();
  final TextEditingController _catalogSearchController =
      TextEditingController();

  @override
  void initState() {
    super.initState();
    _ownsManager = widget.manager == null;
    _manager = widget.manager ??
        BodockModuleManager(
          syscalls: BodockSyscalls(onOpenModule: _handleSyscallOpenModule),
        );
    _manager.addListener(_onManagerChanged);

    final initial = widget.initialModuleId?.trim();
    if (initial != null && initial.isNotEmpty) {
      _activeModuleId = BodockModuleIds.canonicalize(initial);
      _stageMode = _StageMode.module;
      _mobileNavIndex = 1;
    }

    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _manager.removeListener(_onManagerChanged);
    if (_ownsManager) {
      _manager.dispose();
    }
    _floatingController.dispose();
    _otpTimer?.cancel();
    _mealMsgController.dispose();
    _msgController.dispose();
    _catalogSearchController.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    setState(() {
      _schoolId = _manager.schoolId;
      _schoolName = _manager.schoolName;
      if (_manager.teacherEmail.isNotEmpty) {
        _teacherEmail = _manager.teacherEmail;
      }
    });
  }

  Future<void> _bootstrap() async {
    try {
      await _manager.loadLocalState();
      if (!mounted) return;
      if (_manager.userRole != 'teacher') {
        await _manager.saveOobeProfile(
          role: 'teacher',
          schoolId: _manager.schoolId,
          schoolName: _manager.schoolName,
          grade: _manager.grade,
          classNo: _manager.classNo,
        );
      }
    } catch (e) {
      debugPrint('[BoTeach] Bootstrap failed: ${BodockErrorSanitizer.sanitize(e)}');
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final savedPinned = prefs.getStringList(_pinnedPrefKey);

    if (!mounted) return;
    setState(() {
      _schoolId = _manager.schoolId;
      _schoolName = _manager.schoolName;
      _targetGrade = _manager.grade;
      _targetClass = _manager.classNo;
      if (_manager.teacherEmail.isNotEmpty) {
        _teacherEmail = _manager.teacherEmail;
      }
      if (savedPinned != null && savedPinned.isNotEmpty) {
        _pinnedIds = savedPinned
            .map(BodockModuleIds.canonicalize)
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
      }
      if (widget.initialModuleId == null || widget.initialModuleId!.isEmpty) {
        if (!_pinnedIds.contains(_activeModuleId) && _pinnedIds.isNotEmpty) {
          _activeModuleId = _pinnedIds.first;
        }
      }
    });

    unawaited(_refreshRegistry());
    unawaited(_refreshSession());
    unawaited(_refreshOnlineClassrooms());
  }

  Future<void> _persistPinned() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pinnedPrefKey, _pinnedIds);
    } catch (e) {
      debugPrint('[Bo-teach] Failed to persist pinned modules: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  Future<void> _refreshRegistry({bool force = false}) async {
    if (_loadingRegistry) return;
    if (mounted) setState(() => _loadingRegistry = true);
    try {
      await _manager.fetchRegistry(force: force);
    } catch (e) {
      // Offline fallback uses built-in v3 catalog cleanly.
      debugPrint('[Bo-teach] Registry refresh failed (using fallback): ${BodockErrorSanitizer.sanitize(e)}');
    } finally {
      if (mounted) setState(() => _loadingRegistry = false);
    }
  }

  Future<void> _refreshSession() async {
    try {
      final res = await _manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      if (res is Map && mounted) {
        final sessionMap = res['session'] is Map ? res['session'] as Map : null;
        final email = (sessionMap?['email'] ?? res['email'] ?? '').toString();
        setState(() {
          _teacherEmail = email;
        });
      }
    } catch (e) {
      debugPrint('[Bo-teach] Failed to refresh teacher session: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  Future<void> _refreshOnlineClassrooms() async {
    try {
      final school = _schoolId.isNotEmpty ? _schoolId : 'demo';
      final res = await _manager.syscalls.ipcCall(
        'sys-rtdb',
        'listOnlineClassrooms',
        {'schoolCode': school},
      );
      final rawList = res is Map ? (res['online'] ?? res['classrooms']) : null;
      if (rawList is List && mounted) {
        setState(() {
          _onlineClassrooms = rawList
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      }
    } catch (e) {
      debugPrint('[Bo-teach] Failed to refresh online classrooms: ${BodockErrorSanitizer.sanitize(e)}');
    }
  }

  /// Merged deduplicated catalog of teacher-specific and shared modules from
  /// `BodockModuleManager.allCatalogModules` (registry.json v3 + installed)
  /// plus the offline built-in catalog.
  List<BodockModuleManifest> get _teacherHubModules {
    final byCanonical = <String, BodockModuleManifest>{};
    for (final m in _builtInTeacherCatalog) {
      byCanonical[m.canonicalId] = m;
    }
    for (final m in _manager.allCatalogModules) {
      if (m.isService) continue;
      if (!m.supportsRole('teacher') && !m.supportsMode('teacher')) continue;
      final cid = m.canonicalId;
      // Prefer live registry/installed manifest over offline fallback, while
      // keeping canonical prefix-free IDs consistent.
      if (!byCanonical.containsKey(cid) || m.id == cid) {
        byCanonical[cid] = m;
      }
    }
    final list = byCanonical.values.toList()
      ..sort((a, b) {
        final aTeacherOnly = _isTeacherOnly(a) ? 0 : 1;
        final bTeacherOnly = _isTeacherOnly(b) ? 0 : 1;
        if (aTeacherOnly != bTeacherOnly) {
          return aTeacherOnly.compareTo(bTeacherOnly);
        }
        return a.name.compareTo(b.name);
      });
    return list;
  }

  bool _isTeacherOnly(BodockModuleManifest m) {
    final modes = m.modes.map((e) => e.toLowerCase()).toSet();
    final roles = m.roles.map((e) => e.toLowerCase()).toSet();
    final onlyTeacherMode = modes.length == 1 && modes.contains('teacher');
    final onlyTeacherRole = roles.length == 1 && roles.contains('teacher');
    return onlyTeacherMode || onlyTeacherRole || m.category == 'teacher';
  }

  bool _isModuleInstalled(BodockModuleManifest m) {
    final cid = m.canonicalId;
    if (_manager.evcRuntime?.resolveInstalledModuleId(cid) != null) {
      return true;
    }
    for (final alias in BodockModuleIds.aliasesFor(cid)) {
      if (_manager.getInstalled(alias) != null) return true;
    }
    return false;
  }

  BodockModuleManifest _findCatalogModule(String rawId) {
    final cid = BodockModuleIds.canonicalize(rawId);
    for (final m in _teacherHubModules) {
      if (m.canonicalId == cid || m.id == rawId) return m;
    }
    final fromManager = _manager.findModuleById(rawId) ??
        _manager.findModuleById(cid);
    if (fromManager != null) return fromManager;

    return BodockModuleManifest(
      id: cid,
      name: bodockDisplayName(cid, fallback: cid),
      version: '1.0.0',
      layer: BodockLayer.firstmod,
      tier: BodockTier.first,
      format: 'flutter.BDM',
      entry: 'main.dart',
      modes: const ['teacher'],
      roles: const ['teacher'],
      description: 'Bo-teach 모듈 ($cid)',
    );
  }

  /// Resolves a [BodockModuleManifest] for [BodockModuleView] / [BodockModuleLauncher].
  /// If an installed `.BDM` exists in [BodockEvcRuntime], uses the exact manifest
  /// so the hot-swapped `.BDM` runs directly. Otherwise maps canonical IDs to
  /// their built-in native view fallback so every module works immediately offline.
  BodockModuleManifest _resolveRunnableManifest(BodockModuleManifest module) {
    final cid = module.canonicalId;
    final hasInstalledBdm =
        _manager.evcRuntime?.resolveInstalledModuleId(cid) != null ||
            _manager.evcRuntime?.resolveInstalledModuleId(module.id) != null;
    if (hasInstalledBdm) return module;

    final fallbackId = _nativeFallbackIds[cid];
    if (fallbackId == null) return module;

    final existing = _manager.findModuleById(fallbackId);
    if (existing != null) return existing;

    return BodockModuleManifest(
      id: fallbackId,
      name: module.name,
      version: module.version,
      layer: module.layer,
      tier: module.tier,
      format: module.format,
      entry: module.entry,
      modes: module.modes,
      roles: module.roles,
      category: module.category,
      description: module.description,
      icon: module.icon,
      accentColor: module.accentColor,
      url: module.url,
    );
  }

  Future<void> _handleSyscallOpenModule(
    String moduleId,
    Map<String, dynamic> params,
  ) async {
    if (!mounted) return;
    final cid = BodockModuleIds.canonicalize(moduleId);
    if (cid == 'store' || moduleId == 'sys-store') {
      _openStoreStage();
      return;
    }
    _activateModuleInStage(cid);
  }

  void _activateModuleInStage(String rawId) {
    final cid = BodockModuleIds.canonicalize(rawId);
    setState(() {
      _activeModuleId = cid;
      _stageMode = _StageMode.module;
      _mobileNavIndex = 1;
    });
  }

  void _openAllModulesStage() {
    setState(() {
      _stageMode = _StageMode.allModules;
      _mobileNavIndex = 2;
    });
  }

  void _openStoreStage() {
    setState(() {
      _stageMode = _StageMode.store;
      _mobileNavIndex = 3;
    });
  }

  void _togglePinModule(String rawId) {
    final cid = BodockModuleIds.canonicalize(rawId);
    setState(() {
      if (_pinnedIds.contains(cid)) {
        _pinnedIds.remove(cid);
        _pushLog('모듈 고정 해제: ${_findCatalogModule(cid).name}');
      } else {
        _pinnedIds.add(cid);
        _pushLog('모듈 고정 추가: ${_findCatalogModule(cid).name}');
      }
    });
    unawaited(_persistPinned());
  }

  Future<void> _launchWithLauncher(
    BodockModuleManifest module, {
    bool openAsFloating = false,
  }) async {
    final runnable = _resolveRunnableManifest(module);
    await BodockModuleLauncher.open(
      context,
      _manager,
      runnable,
      params: {'mode': 'teacher', 'sourceModuleId': module.canonicalId},
      onOpenStore: _openStoreStage,
      openAsFloating: openAsFloating,
    );
  }

  Future<void> _onModuleInstalled(BodockModuleManifest module) async {
    if (module.isService) return;
    final cid = module.canonicalId;
    if (!_pinnedIds.contains(cid)) {
      setState(() {
        _pinnedIds.add(cid);
        _pushLog('모듈 설치 및 자동 고정: ${module.name}');
      });
      await _persistPinned();
    }
  }

  void _onOpenModuleFromStore(BodockModuleManifest module) {
    _activateModuleInStage(module.canonicalId);
  }

  static final Random _secureRandom = Random.secure();
  bool _issuingOtp = false;

  // Quick-control actions (Live 60s OTP, Meal Call, Class Message)
  Future<void> _issueOtp() async {
    if (_issuingOtp) return;
    _issuingOtp = true;
    final totp = (1000 + _secureRandom.nextInt(9000)).toString();
    String? code;
    try {
      final res = await _manager.syscalls.ipcCall('sys-auth', 'encodeOtp', {
        'cloudId': '07',
        'totp': totp,
      }).timeout(const Duration(seconds: 6));
      if (res is Map && res['code'] != null && res['code'].toString().isNotEmpty) {
        code = res['code'].toString();
      }
    } catch (e) {
      _showToast('OTP 발급 실패: ${BodockErrorSanitizer.sanitize(e)}');
      return;
    } finally {
      _issuingOtp = false;
    }
    final resolvedCode = code;
    if (resolvedCode == null || resolvedCode.isEmpty) {
      _showToast('OTP 발급에 실패했습니다. 다시 시도해 주세요.');
      return;
    }

    _otpTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _otpCode = resolvedCode;
      _otpRemainingSec = 60;
      _pushLog('6자리 Stegano OTP 발급 완료 (60초 유효)');
    });
    _otpTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _otpRemainingSec--;
        if (_otpRemainingSec <= 0) {
          timer.cancel();
          _otpCode = '------';
        }
      });
    });
  }

  bool _sendingMealCall = false;
  bool _sendingClassMsg = false;

  Future<void> _sendMealCall() async {
    if (_sendingMealCall) return;
    _sendingMealCall = true;
    final target = _targetAllClasses ? 'ALL' : '$_targetGrade-$_targetClass';
    final msg = _mealMsgController.text.trim().isNotEmpty
        ? _mealMsgController.text.trim()
        : '급식실로 이동해 주세요!';
    try {
      final res = await _manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
        'schoolCode': _schoolId.isNotEmpty ? _schoolId : 'demo',
        'targetClass': target,
        'message': msg,
      }).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      final ok = res is! Map || res['ok'] != false;
      if (ok) {
        setState(() => _pushLog('급식 호출 전송 ($target): $msg'));
        _showToast('급식 호출 전송 완료 ($target)');
      } else {
        final err = BodockErrorSanitizer.sanitize(res['error'] ?? '전송 실패');
        _showToast('급식 호출 실패: $err');
      }
    } catch (e) {
      _showToast('급식 호출 오류: ${BodockErrorSanitizer.sanitize(e)}');
    } finally {
      _sendingMealCall = false;
    }
  }

  Future<void> _sendClassMessage() async {
    if (_sendingClassMsg) return;
    final msg = _msgController.text.trim();
    if (msg.isEmpty) {
      _showToast('전송할 쪽지 내용을 입력해 주세요.');
      return;
    }
    _sendingClassMsg = true;
    final target = _targetAllClasses ? 'ALL' : '$_targetGrade-$_targetClass';
    try {
      final res =
          await _manager.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
        'schoolCode': _schoolId.isNotEmpty ? _schoolId : 'demo',
        'targetClass': target,
        'message': msg,
        'sender': _teacherEmail.isNotEmpty ? _teacherEmail : '교사',
      }).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      final ok = res is! Map || res['ok'] != false;
      if (ok) {
        setState(() {
          _pushLog('교실 쪽지 ($target): $msg');
          _msgController.clear();
        });
        _showToast('교실 쪽지 전송 완료 ($target)');
      } else {
        final err = BodockErrorSanitizer.sanitize(res['error'] ?? '전송 실패');
        _showToast('쪽지 전송 실패: $err');
      }
    } catch (e) {
      _showToast('쪽지 전송 오류: ${BodockErrorSanitizer.sanitize(e)}');
    } finally {
      _sendingClassMsg = false;
    }
  }

  void _pushLog(String text) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    _activityLogs.insert(0, '[$ts] $text');
    if (_activityLogs.length > 20) {
      _activityLogs.removeLast();
    }
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openSchoolSettingsDialog() async {
    final result = await showDialog<({String schoolId, String schoolName})>(
      context: context,
      builder: (_) => _BoteachSchoolSettingsDialog(
        initialSchoolId: _schoolId,
        initialSchoolName: _schoolName,
      ),
    );
    if (result == null || !mounted) return;
    final nextId = result.schoolId;
    final nextName = result.schoolName;
    await _manager.saveOobeProfile(
      role: 'teacher',
      schoolId: nextId,
      schoolName: nextName,
      grade: _targetGrade,
      classNo: _targetClass,
    );
    if (!mounted) return;
    setState(() {
      _schoolId = nextId;
      _schoolName = nextName;
      _pushLog('학교 프로필 저장: ${nextName.isNotEmpty ? nextName : nextId}');
    });
    await _refreshOnlineClassrooms();
  }

  static Color _parseAccent(String hex) {
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final parsed = int.tryParse('FF$clean', radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return const Color(0xFF6366F1);
  }

  static IconData _resolveModuleIcon(String iconName) {
    return switch (iconName) {
      'key' => Icons.key_rounded,
      'restaurant' => Icons.restaurant_rounded,
      'restaurant_menu' => Icons.restaurant_menu_rounded,
      'campaign' => Icons.campaign_rounded,
      'tv' => Icons.tv_rounded,
      'sync' => Icons.sync_rounded,
      'folder_copy' => Icons.folder_copy_rounded,
      'folder' => Icons.folder_rounded,
      'co_present' => Icons.co_present_rounded,
      'assignment_turned_in' => Icons.assignment_turned_in_rounded,
      'calendar_view_week' => Icons.calendar_view_week_rounded,
      'schedule' => Icons.schedule_rounded,
      'draw' => Icons.draw_rounded,
      'cloud_done' => Icons.cloud_done_rounded,
      'event' => Icons.event_rounded,
      'flag' => Icons.flag_rounded,
      'casino' => Icons.casino_rounded,
      'graphic_eq' => Icons.graphic_eq_rounded,
      'poll' => Icons.poll_rounded,
      'grid_on' => Icons.grid_on_rounded,
      'emoji_events' => Icons.emoji_events_rounded,
      'sticky_note_2' => Icons.sticky_note_2_rounded,
      _ => Icons.widgets_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 960;

    return BodockFloatingWidgetHost(
      manager: _manager,
      controller: _floatingController,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F1420),
          elevation: 0,
          title: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF6366F1), Color(0xFF22D3EE)],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.co_present_rounded,
                  size: 18,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'Bo-teach',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  _schoolName.isNotEmpty
                      ? _schoolName
                      : (_schoolId.isNotEmpty ? _schoolId : '모듈형 교사 허브'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFC7D2FE),
                  ),
                ),
              ),
              if (isWide) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF22D3EE).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: const Color(0xFF22D3EE).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    '온라인 교실 ${_onlineClassrooms.length}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF67E8F9),
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            if (isWide)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilledButton.tonalIcon(
                  onPressed: _openStoreStage,
                  icon: const Icon(Icons.storefront_rounded, size: 17),
                  label: const Text('모듈 스토어'),
                ),
              ),
            IconButton(
              tooltip: '레지스트리 · 교실 새로고침',
              onPressed: () {
                unawaited(_refreshRegistry(force: true));
                unawaited(_refreshOnlineClassrooms());
              },
              icon: _loadingRegistry
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
            IconButton(
              tooltip: '학교 · 계정 설정',
              onPressed: _openSchoolSettingsDialog,
              icon: const Icon(Icons.settings_rounded),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: isWide ? _buildSplitDesktopLayout() : _buildMobileLayout(),
        bottomNavigationBar: isWide
            ? null
            : NavigationBar(
                selectedIndex: _mobileNavIndex,
                backgroundColor: const Color(0xFF0F1420),
                onDestinationSelected: (i) {
                  setState(() {
                    _mobileNavIndex = i;
                    if (i == 1) _stageMode = _StageMode.module;
                    if (i == 2) _stageMode = _StageMode.allModules;
                    if (i == 3) _stageMode = _StageMode.store;
                  });
                },
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.dashboard_customize_rounded),
                    label: '빠른 제어',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.play_lesson_rounded),
                    label: '스테이지',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.apps_rounded),
                    label: '전체 모듈',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.storefront_rounded),
                    label: '모듈 스토어',
                  ),
                ],
              ),
      ),
    );
  }

  /// 38:62 split desktop workspace:
  /// Left 38%: Teacher quick-control dock (pinned modules + live 60s OTP + quick meal-call/message + store button)
  /// Right 62%: Active Module Stage (pinned module tabs + All Modules grid + Module Store)
  Widget _buildSplitDesktopLayout() {
    return Row(
      children: [
        Expanded(
          flex: 38,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0D121D),
              border: Border(
                right: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
              ),
            ),
            child: _buildQuickControlDock(),
          ),
        ),
        Expanded(
          flex: 62,
          child: _buildActiveModuleStagePane(),
        ),
      ],
    );
  }

  Widget _buildMobileLayout() {
    return switch (_mobileNavIndex) {
      0 => _buildQuickControlDock(),
      1 => _buildActiveModuleStagePane(),
      2 => _buildAllModulesGrid(),
      _ => _buildStorePane(),
    };
  }

  Widget _buildQuickControlDock() {
    final pinnedModules = _pinnedIds.map(_findCatalogModule).toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // 1. Pinned Teacher & Shared Modules Dock
        _card(
          title: '고정 모듈 독 (${pinnedModules.length})',
          icon: Icons.push_pin_rounded,
          accent: const Color(0xFF818CF8),
          trailing: TextButton.icon(
            onPressed: _openStoreStage,
            icon: const Icon(Icons.add_box_rounded, size: 16),
            label: const Text('스토어'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: const Color(0xFF22D3EE),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (pinnedModules.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '고정된 모듈이 없습니다. "전체 모듈"이나 "모듈 스토어"에서 자주 쓰는 모듈을 고정하세요.',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: pinnedModules.map((m) {
                    final isActive = _stageMode == _StageMode.module &&
                        _activeModuleId == m.canonicalId;
                    final accent = _parseAccent(m.accentColor);
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _activateModuleInStage(m.canonicalId),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: isActive
                              ? accent.withValues(alpha: 0.2)
                              : const Color(0xFF0A0D14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isActive
                                ? accent
                                : Colors.white.withValues(alpha: 0.09),
                            width: isActive ? 1.4 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _resolveModuleIcon(m.icon),
                              size: 16,
                              color: accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              m.name,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: isActive
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: () => unawaited(
                                _launchWithLauncher(m, openAsFloating: true),
                              ),
                              child: const Padding(
                                padding: EdgeInsets.all(2),
                                child: Icon(
                                  Icons.open_in_new_rounded,
                                  size: 13,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _openAllModulesStage,
                      icon: const Icon(Icons.apps_rounded, size: 16),
                      label: const Text('전체 모듈'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _openStoreStage,
                      icon: const Icon(Icons.storefront_rounded, size: 16),
                      label: const Text('모듈 스토어'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Live 60s Stegano OTP Bar
        _card(
          title: 'CloudDock 6자리 Stegano OTP',
          icon: Icons.key_rounded,
          accent: const Color(0xFF22D3EE),
          trailing: Text(
            _otpRemainingSec > 0 ? '${_otpRemainingSec}s' : '대기',
            style: const TextStyle(
              color: Color(0xFF22D3EE),
              fontWeight: FontWeight.w800,
              fontSize: 13,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A0D14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFF22D3EE).withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  _otpCode.split('').join(' '),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 4,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _issueOtp,
                      icon: const Icon(Icons.bolt_rounded, size: 17),
                      label: const Text('60초 OTP 발급'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _otpRemainingSec > 0
                        ? () {
                            Clipboard.setData(ClipboardData(text: _otpCode));
                            _showToast('OTP가 클립보드에 복사되었습니다.');
                          }
                        : null,
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('복사'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. Quick Meal-Call & Class-Message Bar
        _card(
          title: '빠른 급식 호출 · 교실 쪽지',
          icon: Icons.notifications_active_rounded,
          accent: const Color(0xFFF59E0B),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    label: const Text('전 학급 (ALL)'),
                    selected: _targetAllClasses,
                    onSelected: (v) => setState(() => _targetAllClasses = v),
                  ),
                  if (!_targetAllClasses) ...[
                    DropdownButton<int>(
                      value: _targetGrade,
                      isDense: true,
                      items: const [1, 2, 3]
                          .map(
                            (g) =>
                                DropdownMenuItem(value: g, child: Text('$g학년')),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _targetGrade = v);
                      },
                    ),
                    DropdownButton<int>(
                      value: _targetClass,
                      isDense: true,
                      items: List.generate(12, (i) => i + 1)
                          .map(
                            (c) =>
                                DropdownMenuItem(value: c, child: Text('$c반')),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _targetClass = v);
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _mealMsgController,
                      decoration: const InputDecoration(
                        hintText: '급식 호출 문구 (비우면 기본 문구)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B),
                      foregroundColor: const Color(0xFF0A0D14),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                    onPressed: _sendMealCall,
                    icon: const Icon(Icons.restaurant_rounded, size: 16),
                    label: const Text(
                      '급식 호출',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _msgController,
                      decoration: const InputDecoration(
                        hintText: '교실 전자칠판 쪽지 · 긴급 공지',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                    onPressed: _sendClassMessage,
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: const Text('쪽지'),
                  ),
                ],
              ),
              if (_activityLogs.isNotEmpty) ...[
                const Divider(height: 18),
                for (final log in _activityLogs.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      log,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFFCBD5E1),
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

  Widget _buildActiveModuleStagePane() {
    final pinnedModules = _pinnedIds.map(_findCatalogModule).toList();
    final activeModule = _findCatalogModule(_activeModuleId);
    final activePinned = _pinnedIds.contains(activeModule.canonicalId);

    return Column(
      children: [
        // Stage Tab Switcher: Pinned Modules + All Modules + Module Store
        Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF0F1420),
            border: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final m in pinnedModules)
                Padding(
                  padding: const EdgeInsets.only(right: 6, top: 7, bottom: 7),
                  child: ChoiceChip(
                    avatar: Icon(
                      _resolveModuleIcon(m.icon),
                      size: 15,
                      color: _parseAccent(m.accentColor),
                    ),
                    label: Text(
                      m.name,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    selected: _stageMode == _StageMode.module &&
                        _activeModuleId == m.canonicalId,
                    onSelected: (_) => _activateModuleInStage(m.canonicalId),
                  ),
                ),
              if (!activePinned && _stageMode == _StageMode.module)
                Padding(
                  padding: const EdgeInsets.only(right: 6, top: 7, bottom: 7),
                  child: ChoiceChip(
                    avatar: Icon(
                      _resolveModuleIcon(activeModule.icon),
                      size: 15,
                      color: _parseAccent(activeModule.accentColor),
                    ),
                    label: Text(
                      '${activeModule.name} (임시)',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    selected: true,
                    onSelected: (_) {},
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 6, top: 7, bottom: 7),
                child: ChoiceChip(
                  avatar: const Icon(
                    Icons.apps_rounded,
                    size: 15,
                    color: Color(0xFF34D399),
                  ),
                  label: const Text('전체 모듈', style: TextStyle(fontSize: 12.5)),
                  selected: _stageMode == _StageMode.allModules,
                  onSelected: (_) => _openAllModulesStage(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 7, bottom: 7),
                child: ChoiceChip(
                  avatar: const Icon(
                    Icons.storefront_rounded,
                    size: 15,
                    color: Color(0xFF22D3EE),
                  ),
                  label: const Text('모듈 스토어', style: TextStyle(fontSize: 12.5)),
                  selected: _stageMode == _StageMode.store,
                  onSelected: (_) => _openStoreStage(),
                ),
              ),
            ],
          ),
        ),

        // Stage Content
        Expanded(
          child: switch (_stageMode) {
            _StageMode.module => _buildMountedModuleStage(activeModule),
            _StageMode.allModules => _buildAllModulesGrid(),
            _StageMode.store => _buildStorePane(),
          },
        ),
      ],
    );
  }

  Widget _buildMountedModuleStage(BodockModuleManifest module) {
    final runnable = _resolveRunnableManifest(module);
    final isPinned = _pinnedIds.contains(module.canonicalId);
    final isInstalled = _isModuleInstalled(module);
    final accent = _parseAccent(module.accentColor);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF111827),
            border: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
            ),
          ),
          child: Row(
            children: [
              Icon(_resolveModuleIcon(module.icon), color: accent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          module.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _badge(
                          _isTeacherOnly(module) ? '교사 전용' : '공통 모듈',
                          _isTeacherOnly(module)
                              ? const Color(0xFF6366F1)
                              : const Color(0xFF34D399),
                        ),
                        const SizedBox(width: 6),
                        _badge(
                          isInstalled
                              ? '${module.resolvedTier.name} · .BDM 설치됨'
                              : '${module.resolvedTier.name} · 내장 런타임',
                          const Color(0xFF22D3EE),
                        ),
                      ],
                    ),
                    if (module.description.isNotEmpty)
                      Text(
                        module.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isPinned ? '고정 해제' : '독에 고정',
                onPressed: () => _togglePinModule(module.canonicalId),
                icon: Icon(
                  isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  size: 18,
                  color: isPinned
                      ? const Color(0xFFFBBF24)
                      : const Color(0xFF94A3B8),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => unawaited(_launchWithLauncher(module)),
                icon: const Icon(Icons.open_in_full_rounded, size: 15),
                label: const Text('모달'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: 6),
              FilledButton.tonalIcon(
                onPressed: () => unawaited(
                  _launchWithLauncher(module, openAsFloating: true),
                ),
                icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 15),
                label: const Text('플로팅'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: BodockModuleView(
            key: ValueKey('boteach_stage_${module.canonicalId}_${runnable.id}'),
            manager: _manager,
            module: runnable,
            initialParams: {
              'mode': 'teacher',
              'sourceModuleId': module.canonicalId,
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAllModulesGrid() {
    final query = _catalogSearchController.text.trim().toLowerCase();
    final modules = _teacherHubModules.where((m) {
      if (_catalogFilter == _CatalogFilter.teacherOnly && !_isTeacherOnly(m)) {
        return false;
      }
      if (_catalogFilter == _CatalogFilter.shared && _isTeacherOnly(m)) {
        return false;
      }
      if (_catalogFilter == _CatalogFilter.installed && !_isModuleInstalled(m)) {
        return false;
      }
      if (query.isEmpty) return true;
      return m.name.toLowerCase().contains(query) ||
          m.canonicalId.toLowerCase().contains(query) ||
          m.description.toLowerCase().contains(query);
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _catalogSearchController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: '교사 전용 · 공통 모듈 검색 (예: 급식, OTP, 수행평가, 시간표)...',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: _openStoreStage,
                icon: const Icon(Icons.storefront_rounded, size: 17),
                label: const Text('모듈 스토어'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text('전체 (${_teacherHubModules.length})'),
                  selected: _catalogFilter == _CatalogFilter.all,
                  onSelected: (_) =>
                      setState(() => _catalogFilter = _CatalogFilter.all),
                ),
                ChoiceChip(
                  label: const Text('교사 전용'),
                  selected: _catalogFilter == _CatalogFilter.teacherOnly,
                  onSelected: (_) => setState(
                    () => _catalogFilter = _CatalogFilter.teacherOnly,
                  ),
                ),
                ChoiceChip(
                  label: const Text('공통 모듈'),
                  selected: _catalogFilter == _CatalogFilter.shared,
                  onSelected: (_) =>
                      setState(() => _catalogFilter = _CatalogFilter.shared),
                ),
                ChoiceChip(
                  label: const Text('설치됨'),
                  selected: _catalogFilter == _CatalogFilter.installed,
                  onSelected: (_) =>
                      setState(() => _catalogFilter = _CatalogFilter.installed),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: modules.isEmpty
                ? const Center(
                    child: Text(
                      '조건에 맞는 모듈이 없습니다.',
                      style: TextStyle(color: Color(0xFF94A3B8)),
                    ),
                  )
                : GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 260,
                      childAspectRatio: 1.28,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: modules.length,
                    itemBuilder: (_, i) {
                      final m = modules[i];
                      final accent = _parseAccent(m.accentColor);
                      final isPinned = _pinnedIds.contains(m.canonicalId);
                      final isTeacher = _isTeacherOnly(m);
                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _activateModuleInStage(m.canonicalId),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFF111827),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isPinned
                                  ? accent.withValues(alpha: 0.45)
                                  : Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      _resolveModuleIcon(m.icon),
                                      color: accent,
                                      size: 19,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _badge(
                                      isTeacher ? '교사 전용' : '공통',
                                      isTeacher
                                          ? const Color(0xFF6366F1)
                                          : const Color(0xFF34D399),
                                    ),
                                  ),
                                  IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                    tooltip: isPinned ? '고정 해제' : '독에 고정',
                                    onPressed: () =>
                                        _togglePinModule(m.canonicalId),
                                    icon: Icon(
                                      isPinned
                                          ? Icons.push_pin_rounded
                                          : Icons.push_pin_outlined,
                                      size: 17,
                                      color: isPinned
                                          ? const Color(0xFFFBBF24)
                                          : const Color(0xFF94A3B8),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                m.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Expanded(
                                child: Text(
                                  m.description,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      m.canonicalId,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () => unawaited(
                                      _launchWithLauncher(
                                        m,
                                        openAsFloating: true,
                                      ),
                                    ),
                                    child: const Text(
                                      '플로팅 ↗',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF22D3EE),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildStorePane() {
    return BodockStoreView(
      manager: _manager,
      onOpenModule: _onOpenModuleFromStore,
      onModuleInstalled: _onModuleInstalled,
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _card({
    required String title,
    required IconData icon,
    required Color accent,
    Widget? trailing,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: Colors.white,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _BoteachSchoolSettingsDialog extends StatefulWidget {
  const _BoteachSchoolSettingsDialog({
    required this.initialSchoolId,
    required this.initialSchoolName,
  });

  final String initialSchoolId;
  final String initialSchoolName;

  @override
  State<_BoteachSchoolSettingsDialog> createState() =>
      _BoteachSchoolSettingsDialogState();
}

class _BoteachSchoolSettingsDialogState
    extends State<_BoteachSchoolSettingsDialog> {
  late final TextEditingController _idCtrl;
  late final TextEditingController _nameCtrl;

  @override
  void initState() {
    super.initState();
    _idCtrl = TextEditingController(text: widget.initialSchoolId);
    _nameCtrl = TextEditingController(text: widget.initialSchoolName);
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF111827),
      title: const Text('Bo-teach 학교 · 계정 설정'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _idCtrl,
              decoration: const InputDecoration(
                labelText: '학교 ID (Boardest Control)',
                hintText: '예: demo',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: '학교명',
                hintText: '예: 보디스트 고등학교',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            schoolId: _idCtrl.text.trim(),
            schoolName: _nameCtrl.text.trim(),
          )),
          child: const Text('저장'),
        ),
      ],
    );
  }
}
