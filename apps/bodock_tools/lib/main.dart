import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'services/deep_link_service.dart';
import 'services/module_shortcut_service.dart';
import 'services/pc_sync_service.dart';
import 'services/tray_service.dart';

String? _parseModuleArg(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i].trim();
    final lower = arg.toLowerCase();
    if (lower.startsWith('boardest://') || lower.startsWith('bodock://')) {
      final route = BodockDeepLinkService.parse(arg);
      if (route != null) return route.targetModuleId;
    }
    if (arg.startsWith('--module=')) {
      final value = arg.substring('--module='.length).trim();
      return value.isEmpty ? null : value;
    }
    if (arg == '--module' && i + 1 < args.length) {
      final value = args[i + 1].trim();
      return value.isEmpty ? null : value;
    }
  }
  return null;
}

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  installBodockGlobalErrorHandlers(appTag: 'Bo-dock Tools');
  installBodockHttpOverrides();
  unawaited(BodockDeepLinkService.registerWindowsProtocols());
  runApp(BodockToolsApp(initialModuleId: _parseModuleArg(args)));
}

class BodockToolsApp extends StatelessWidget {
  const BodockToolsApp({super.key, this.initialModuleId});

  final String? initialModuleId;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bo-dock Tools',
      debugShowCheckedModeBanner: false,
      theme: bodockThemeData(),
      home: BodockToolsHome(initialModuleId: initialModuleId),
    );
  }
}

class BodockToolsHome extends StatefulWidget {
  const BodockToolsHome({
    super.key,
    this.initialModuleId,
    this.debugManager,
    this.debugStartReady = false,
  });

  final String? initialModuleId;
  final BodockModuleManager? debugManager;
  final bool debugStartReady;

  @override
  State<BodockToolsHome> createState() => _BodockToolsHomeState();
}

class _BodockToolsHomeState extends State<BodockToolsHome> {
  final PcSyncService pcSyncService = PcSyncService();
  final BodockTrayService trayService = BodockTrayService();
  static const List<String> _dayLabels = ['월', '화', '수', '목', '금'];

  static const List<({String id, String label, String subtitle})>
      _quickControlItems = [
    (
      id: 'mod-mealcall-teacher',
      label: '급식 호출',
      subtitle: '실시간 학급 호출',
    ),
    (
      id: 'mod-msgdock-teacher',
      label: '교실 쪽지',
      subtitle: '긴급 · 알림 전송',
    ),
    (
      id: 'mod-assessment-teacher',
      label: '수행 · 공지',
      subtitle: '과제 · 일정 등록',
    ),
    (
      id: 'mod-randomdock',
      label: '발표자 · 주사위',
      subtitle: '랜덤 추첨 도구',
    ),
    (
      id: 'mod-noisedock',
      label: '소음 측정',
      subtitle: '교실 dB 모니터',
    ),
    (
      id: 'mod-clock',
      label: '타이머 · 시계',
      subtitle: '교시 · 카운트다운',
    ),
  ];

  static const Set<String> _classroomControlIds = {
    'mod-teacher',
    'mod-mealcall-teacher',
    'mod-msgdock-teacher',
    'mod-assessment-teacher',
    'mod-randomdock',
    'mod-noisedock',
    'mod-noise',
    'mod-clock',
  };

  static const Set<String> _lessonBoardIds = {
    'mod-pendock',
    'mod-board-tools',
    'mod-filesdock',
    'mod-cloud',
    'sys-pdf',
    'pdf-pen',
    'sys-tbp',
    'sys-ppt-overlay',
    'sys-hwp',
  };

  late final BodockModuleManager _manager;
  final TextEditingController _hubSearchController = TextEditingController();
  final TextEditingController _broadcastMessageController =
      TextEditingController();
  Timer? _ticker;
  DateTime _now = DateTime.now();

  bool _ready = false;
  String? _launchTargetId;
  int _navIndex = 0; // 0: 교사 대시보드, 1: 모듈 허브, 2: 스토어
  String _hubSearchQuery = '';
  bool _loadingTimetable = false;
  bool _refreshingCloud = false;
  bool _uploadingCloudNote = false;
  bool _checkingUpdate = false;
  bool _settingsOpen = false;
  bool _quickLaunchOpen = false;
  bool _deepLinkRegistered = false;
  String _broadcastTargetClass = 'ALL';
  bool _broadcastUrgent = false;
  bool _sendingBroadcast = false;
  bool _signingInGoogle = false;
  final List<({String time, String type, String target, String text})>
      _recentBroadcasts = [];

  // Inline Class Tools: Timer & Random Student Picker
  int _timerRemainingSec = 300;
  bool _timerRunning = false;
  int _randomMaxStudent = 30;
  int? _pickedStudentNo;

  // Inline Teacher Assessment / Task Manager
  final TextEditingController _taskSubjectController = TextEditingController();
  final TextEditingController _taskTitleController = TextEditingController();

  // Consolidated School Admin (NEIS School + Class Duration + Textbook Cover Image)
  final TextEditingController _adminSchoolQueryController =
      TextEditingController();
  final TextEditingController _adminTextbookSubjectController =
      TextEditingController();
  final TextEditingController _adminTextbookUrlController =
      TextEditingController();
  int _adminClassDurationMin = 45;
  int _adminBreakDurationMin = 10;
  final Map<String, String> _adminTextbookCovers = {};
  final List<({String id, String subject, String title, String due, bool done})>
      _teacherTasks = [
    (
      id: 't1',
      subject: '국어',
      title: '독후감 수행평가 제출 확인',
      due: 'D-2',
      done: false,
    ),
    (
      id: 't2',
      subject: '수학',
      title: '단원평가 채점 및 피드백',
      due: 'D-4',
      done: false,
    ),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(pcSyncService.load());
    unawaited(trayService.initialize());
    unawaited(_syncDeepLinkProtocolStatus());
    _ready = widget.debugStartReady;
    _launchTargetId = widget.initialModuleId;
    _manager = widget.debugManager ??
        BodockModuleManager(
          syscalls: BodockSyscalls(onOpenModule: _openModuleById),
        );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_ready) return;
      final now = DateTime.now();
      if (_navIndex == 0) {
        setState(() {
          _now = now;
          if (_timerRunning && _timerRemainingSec > 0) {
            _timerRemainingSec -= 1;
            if (_timerRemainingSec == 0) {
              _timerRunning = false;
            }
          }
        });
      } else {
        _now = now;
        if (_timerRunning && _timerRemainingSec > 0) {
          _timerRemainingSec -= 1;
          if (_timerRemainingSec == 0) {
            _timerRunning = false;
          }
        }
      }
      if (now.second == 0) {
        unawaited(_manager.ensureCloudSessionStarted());
      }
    });
    _checkDeepLink();
  }

  @override
  void dispose() {
    pcSyncService.dispose();
    trayService.dispose();
    _ticker?.cancel();
    _hubSearchController.dispose();
    _broadcastMessageController.dispose();
    _taskSubjectController.dispose();
    _taskTitleController.dispose();
    _adminSchoolQueryController.dispose();
    _adminTextbookSubjectController.dispose();
    _adminTextbookUrlController.dispose();
    if (widget.debugManager == null) {
      _manager.dispose();
    }
    super.dispose();
  }

  Future<void> _handleTeacherGoogleLogin() async {
    if (_signingInGoogle) return;
    if (kIsWeb) {
      await _openTeacherWebConsole();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('웹 버전에서는 Boardest 웹 Google OAuth 콘솔로 로그인합니다.'),
        ),
      );
      return;
    }
    setState(() => _signingInGoogle = true);
    try {
      final res = await _manager.startTeacherGoogleLogin(
        loginPortalBaseUrl: BodockDomains.loginPortalFallbackUrl,
      );
      if (!mounted) return;
      if (res.success) {
        await _refreshCloudFiles();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Google 로그인 완료 (${_manager.teacherName.isNotEmpty ? _manager.teacherName : '교사'}) — 클라우드·시간표·알림이 자동 연동되었습니다.',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.error ?? 'Google 로그인이 취소되었습니다.')),
        );
      }
    } finally {
      if (mounted) setState(() => _signingInGoogle = false);
    }
  }

  Future<void> _sendTeacherMealCall(String message) async {
    if (_sendingBroadcast) return;
    setState(() => _sendingBroadcast = true);
    try {
      final target = _broadcastTargetClass;
      await _manager.syscalls.ipcCall('sys-rtdb', 'sendMealCall', {
        'targetClass': target,
        'message': message,
      });
      if (!mounted) return;
      final t =
          '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';
      setState(() {
        _recentBroadcasts.insert(
          0,
          (time: t, type: '급식 호출', target: target, text: message),
        );
        if (_recentBroadcasts.length > 5) _recentBroadcasts.removeLast();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('[$target] 급식 호출 발송 완료: $message')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('급식 호출 발송 실패: $e')),
      );
    } finally {
      if (mounted) setState(() => _sendingBroadcast = false);
    }
  }

  Future<void> _sendTeacherClassMessage() async {
    final raw = _broadcastMessageController.text.trim();
    if (raw.isEmpty || _sendingBroadcast) return;
    setState(() => _sendingBroadcast = true);
    try {
      final target = _broadcastTargetClass;
      final prefixed = _broadcastUrgent ? '[긴급] $raw' : raw;
      await _manager.syscalls.ipcCall('sys-rtdb', 'sendClassMessage', {
        'targetClass': target,
        'message': prefixed,
        'sender': _manager.teacherName.isNotEmpty ? _manager.teacherName : '교사',
      });
      if (!mounted) return;
      final t =
          '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';
      _broadcastMessageController.clear();
      setState(() {
        _recentBroadcasts.insert(
          0,
          (
            time: t,
            type: _broadcastUrgent ? '긴급 쪽지' : '학급 쪽지',
            target: target,
            text: prefixed,
          ),
        );
        if (_recentBroadcasts.length > 5) _recentBroadcasts.removeLast();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('[$target] 학급 쪽지 전송 완료')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('학급 쪽지 전송 실패: $e')),
      );
    } finally {
      if (mounted) setState(() => _sendingBroadcast = false);
    }
  }

  Future<void> _quickUploadCloudNote() async {
    if (_uploadingCloudNote) return;
    final controller = TextEditingController();
    final content = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BodockColors.surface,
        title: const Text(
          '클라우드 빠른 수업 메모 업로드',
          style: TextStyle(color: BodockColors.textPrimary, fontSize: 16),
        ),
        content: TextField(
          controller: controller,
          maxLines: 4,
          style: const TextStyle(color: BodockColors.textPrimary),
          decoration: const InputDecoration(
            hintText: 'bst-save 폴더에 저장할 수업 메모나 링크를 입력하세요...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Drive 업로드'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (content == null || content.isEmpty) return;

    setState(() => _uploadingCloudNote = true);
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final res = await _manager.syscalls.ipcCall('sys-drive', 'uploadFile', {
        'folderId': 'bst-save',
        'fileName': 'teacher_note_$stamp.txt',
        'content': content,
        'mimeType': 'text/plain',
      });
      if (!mounted) return;
      await _refreshCloudFiles();
      if (!mounted) return;
      final ok = res['ok'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'CloudDock(bst-save) 업로드 완료!'
                : '업로드 응답: ${res['error'] ?? 'Drive 로그인 상태를 확인해 주세요.'}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('클라우드 업로드 실패: $e')),
      );
    } finally {
      if (mounted) setState(() => _uploadingCloudNote = false);
    }
  }

  void _selectTab(int index) {
    if (!mounted || _navIndex == index) return;
    setState(() => _navIndex = index);
  }

  void _switchToStore() {
    if (!mounted) return;
    setState(() => _navIndex = 2);
  }

  Future<void> _onWorkspaceReady() async {
    if (!mounted) return;
    setState(() => _ready = true);
    unawaited(_refreshTeacherTimetable());
    unawaited(_manager.ensureCloudSessionStarted());
    unawaited(_checkKernelUpdate(silent: true));

    final pendingTarget = _launchTargetId;
    if (pendingTarget != null && pendingTarget.isNotEmpty) {
      _launchTargetId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_launchDeepLinkTarget(pendingTarget));
        }
      });
    }
  }

  Future<void> _refreshTeacherTimetable() async {
    if (_loadingTimetable) return;
    if (mounted) setState(() => _loadingTimetable = true);
    try {
      await _manager.fetchTeacherTimetable();
    } catch (_) {
      // Gracefully keep any cached timetable
    } finally {
      if (mounted) setState(() => _loadingTimetable = false);
    }
  }

  Future<void> _refreshCloudFiles() async {
    if (_refreshingCloud) return;
    if (mounted) setState(() => _refreshingCloud = true);
    try {
      await _manager.ensureCloudSessionStarted();
      await _manager.refreshCloudDriveFiles();
    } catch (_) {
      // Keep existing cached drive state
    } finally {
      if (mounted) setState(() => _refreshingCloud = false);
    }
  }

  Future<void> _checkDeepLink() async {
    final fromAndroid = await ModuleShortcutService.getInitialModuleDeepLink();
    if (fromAndroid == null || fromAndroid.isEmpty || !mounted) return;

    if (_ready) {
      _launchTargetId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_launchDeepLinkTarget(fromAndroid));
        }
      });
    } else {
      setState(() => _launchTargetId = fromAndroid);
    }
  }

  Future<void> _launchDeepLinkTarget(String targetId) async {
    if (!mounted) return;
    final normalizedId = targetId.trim();
    if (normalizedId.isEmpty) return;
    await _openModuleById(normalizedId, const {});
  }

  Future<void> _openModuleById(
    String moduleId,
    Map<String, dynamic> params,
  ) async {
    if (!mounted) return;
    await BodockModuleLauncher.openById(
      context,
      _manager,
      moduleId,
      params: params,
      onOpenStore: _switchToStore,
    );
  }

  Future<void> _openModule(
    BodockModuleManifest module, {
    Map<String, dynamic> params = const {},
  }) async {
    await _openModuleById(module.id, params);
  }

  Future<void> _onModuleInstalled(BodockModuleManifest module) async {
    if (module.isService) return;
    await ModuleShortcutService.createModuleShortcut(
      moduleId: module.id,
      label: bodockDisplayName(module.id, fallback: module.name),
    );
  }

  Future<void> _checkKernelUpdate({bool silent = false}) async {
    if (_checkingUpdate || !mounted) return;
    _checkingUpdate = true;
    try {
      final info = await BodockKernelUpdateService.checkForUpdate(
        edition: 'tools',
      );
      if (!mounted) return;
      if (info == null) {
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                '최신 Bo-dock Tools 커널(v${BodockKernelUpdateService.currentVersion})을 사용 중입니다.',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          bool downloading = false;
          double progress = 0;
          String statusText = info.releaseNotes;
          return StatefulBuilder(
            builder: (ctx, setDlgState) => PopScope(
              canPop: !downloading,
              child: AlertDialog(
                backgroundColor: BodockColors.surface,
                title: Text('Bo-dock 커널 업데이트 (v${info.latestVersion})'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(statusText),
                    if (downloading) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: progress > 0 ? progress : null,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        progress > 0
                            ? '다운로드 중 ${(progress * 100).round()}%...'
                            : '업데이트 패키지 준비 중...',
                        style: const TextStyle(
                          fontSize: 12,
                          color: BodockColors.cyan,
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 12),
                      SelectableText(
                        '다운로드: ${info.downloadUrl}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: BodockColors.cyan,
                        ),
                      ),
                    ],
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: downloading ? null : () => Navigator.pop(ctx),
                    child: const Text('나중에'),
                  ),
                  FilledButton(
                    onPressed: downloading
                        ? null
                        : () async {
                            setDlgState(() {
                              downloading = true;
                              progress = 0;
                            });
                            final ok = await BodockKernelUpdateService
                                .downloadAndInstall(
                              info,
                              onProgress: (p) {
                                if (ctx.mounted) {
                                  setDlgState(() => progress = p);
                                }
                              },
                            );
                            if (!ctx.mounted) return;
                            if (ok) {
                              Navigator.pop(ctx);
                            } else {
                              setDlgState(() {
                                downloading = false;
                                statusText =
                                    '자동 설치를 시작하지 못했습니다. 아래 주소에서 직접 설치해 주세요.';
                              });
                            }
                          },
                    child: const Text('지금 업데이트'),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      _checkingUpdate = false;
    }
  }

  Future<void> _openSettingsModal() async {
    if (_settingsOpen || !mounted) return;
    _settingsOpen = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => _BodockSettingsDialog(
          manager: _manager,
          onRefreshTimetable: _refreshTeacherTimetable,
          onRefreshCloud: _refreshCloudFiles,
          onCheckKernelUpdate: () => _checkKernelUpdate(silent: false),
          onOobeResetConfirmed: () async {
            Navigator.of(ctx).pop();
            await _manager.resetOobe();
            _hubSearchController.clear();
            if (mounted) {
              setState(() {
                _ready = false;
                _navIndex = 0;
                _hubSearchQuery = '';
              });
            }
          },
        ),
      );
    } finally {
      _settingsOpen = false;
    }
  }

  Future<void> _openQuickLaunchDialog() async {
    if (_quickLaunchOpen || !mounted) return;
    _quickLaunchOpen = true;
    try {
      final selected = await showDialog<BodockModuleManifest>(
        context: context,
        builder: (_) => _QuickModuleLaunchDialog(manager: _manager),
      );
      if (selected != null && mounted) {
        await _openModuleById(selected.id, const {});
      }
    } finally {
      _quickLaunchOpen = false;
    }
  }

  Future<void> _openThirdPartyInstallDialog() async {
    if (!mounted) return;
    final installed = await showDialog<BodockModuleManifest>(
      context: context,
      builder: (_) => _ThirdPartyInstallDialog(
        manager: _manager,
        onOpenStore: _switchToStore,
      ),
    );
    if (installed != null && mounted) {
      unawaited(_onModuleInstalled(installed));
      final displayName = bodockDisplayName(
        installed.id,
        fallback: installed.name,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('서드파티 모듈 "$displayName"이(가) 설치되었습니다.'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '열기',
            onPressed: () => unawaited(_openModuleById(installed.id, const {})),
          ),
        ),
      );
    }
  }

  Future<void> _syncDeepLinkProtocolStatus() async {
    if (kIsWeb || !Platform.isWindows) return;
    final ok = await BodockDeepLinkService.registerWindowsProtocols();
    if (mounted) {
      setState(() => _deepLinkRegistered = ok);
    }
  }

  Future<void> _registerDeepLinkProtocols() async {
    if (kIsWeb || !Platform.isWindows) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Windows 데스크톱 환경에서 boardest:// 프로토콜을 자동 등록합니다.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final ok = await BodockDeepLinkService.registerWindowsProtocols();
    if (!mounted) return;
    setState(() => _deepLinkRegistered = ok);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'boardest:// · bodock:// 프로토콜이 등록되었습니다.'
              : '프로토콜 등록에 실패했습니다. 권한을 확인해 주세요.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _runPcSyncNow() async {
    if (pcSyncService.watchFolderPath.trim().isEmpty) {
      await _configurePcSyncFolderDialog();
      return;
    }
    final token = _manager.teacherDriveToken.trim();
    if (token.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('먼저 CloudDock 또는 설정에서 Google Drive 교사 계정을 연동해 주세요.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    await pcSyncService.syncNow(accessToken: token);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(pcSyncService.lastStatus),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _configurePcSyncFolderDialog() async {
    if (!mounted) return;
    final controller =
        TextEditingController(text: pcSyncService.watchFolderPath);
    var enabled = pcSyncService.enabled;
    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            backgroundColor: BodockColors.surface,
            title: const Text(
              'PC 동기화 폴더 설정',
              style: TextStyle(color: BodockColors.textPrimary),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  style: const TextStyle(color: BodockColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: '수업 자료 폴더 경로',
                    hintText: r'C:\Users\Teacher\Documents\BoDockSync',
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: enabled,
                  title: const Text(
                    '자동 폴더 감시 활성화',
                    style: TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 13.5,
                    ),
                  ),
                  onChanged: (v) => setDlgState(() => enabled = v),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('저장'),
              ),
            ],
          ),
        ),
      );
      if (saved == true) {
        await pcSyncService.configure(
          folderPath: controller.text,
          enabled: enabled,
          accessToken: _manager.teacherDriveToken,
        );
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _openTeacherWebConsole() async {
    const consoleUrl = 'https://bodock-teacher.web.app';
    final opened = await _manager.openNativeFile(consoleUrl);
    if (!opened && mounted) {
      await Clipboard.setData(const ClipboardData(text: consoleUrl));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('웹 콘솔 주소가 클립보드에 복사되었습니다: $consoleUrl'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Data Helpers (Period, Timetable, OTP, Drive Counts)
  // ─────────────────────────────────────────────────────────────────────────

  int _computeCurrentPeriod() {
    if (_now.weekday > 5) return 0;
    final ts = _manager.timeSettings;
    final startStr = ts['firstPeriodStart']?.toString() ?? '08:50';
    final parts = startStr.split(':');
    final startHour = parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 8) : 8;
    final startMin = parts.length > 1 ? (int.tryParse(parts[1]) ?? 50) : 50;
    final lessonDur = (ts['lessonDuration'] as num?)?.toInt() ?? 45;
    final breakDur = (ts['breakDuration'] as num?)?.toInt() ?? 10;
    final lunchDur = (ts['lunchDuration'] as num?)?.toInt() ?? 60;
    final lunchAfter = (ts['lunchAfterPeriod'] as num?)?.toInt() ?? 4;

    final nowMin = _now.hour * 60 + _now.minute;
    var cursor = startHour * 60 + startMin;

    for (var p = 1; p <= 7; p++) {
      final end = cursor + lessonDur;
      if (nowMin >= cursor && nowMin < end) return p;
      cursor = end + (p == lunchAfter ? lunchDur : breakDur);
    }
    return 0;
  }

  List<Map<String, dynamic>?> _extractTodayTeacherPeriods() {
    final slots = List<Map<String, dynamic>?>.filled(7, null);
    final raw = _manager.cachedTeacherTimetable;
    if (raw == null) return slots;

    final isWeekend = _now.weekday > 5;
    final dayKey = isWeekend ? '1' : '${_now.weekday}';

    List<dynamic>? periodList;
    final weekly = raw['weekly'];
    if (weekly is Map) {
      final byKey = weekly[dayKey] ?? weekly[int.tryParse(dayKey)];
      if (byKey is List) {
        periodList = byKey;
      }
    }
    if ((periodList == null || periodList.isEmpty) &&
        raw['todayPeriods'] is List) {
      periodList = raw['todayPeriods'] as List<dynamic>;
    }
    if (periodList == null) return slots;

    for (var i = 0; i < periodList.length; i++) {
      final entry = periodList[i];
      if (entry is Map) {
        final mapped = entry.map((k, v) => MapEntry(k.toString(), v));
        final p = (mapped['period'] as num?)?.toInt() ?? (i + 1);
        if (p >= 1 && p <= 7) {
          slots[p - 1] = mapped;
        }
      }
    }
    return slots;
  }

  String _rawOtpCode() {
    final otp = _manager.cloudOtp?.replaceAll(RegExp(r'\s+'), '') ?? '';
    return otp;
  }

  String _formattedOtpCode() {
    final raw = _rawOtpCode();
    if (raw.length == 6) {
      return '${raw.substring(0, 3)} ${raw.substring(3)}';
    }
    return raw.isEmpty ? '--- ---' : raw;
  }

  int _driveFolderCount(String folderId) {
    final list = _manager.cloudDriveFiles[folderId];
    return list?.length ?? 0;
  }

  bool get _isDriveLinked =>
      _manager.teacherDriveToken.isNotEmpty || _manager.cloudConnected;

  String get _teacherDisplayName {
    if (_manager.teacherName.trim().isNotEmpty) {
      return _manager.teacherName.trim();
    }
    return BodockModuleManager.roleAudienceLabel(_manager.userRole);
  }

  String get _schoolClassBadgeText {
    final school = _manager.schoolName.trim().isNotEmpty
        ? _manager.schoolName.trim()
        : (_manager.schoolId.trim().isNotEmpty
            ? _manager.schoolId.trim()
            : '학교 미설정');
    return '$school · ${_manager.grade}학년 ${_manager.classNo}반';
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Build Root Shell
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return BodockBootstrapScreen(
        manager: _manager,
        presetId: _manager.userRole,
        title: 'Bo-dock Tools',
        onReady: _onWorkspaceReady,
      );
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            _selectTab(0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            _selectTab(1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            _selectTab(2),
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            _openSettingsModal,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openQuickLaunchDialog,
      },
      child: Focus(
        autofocus: true,
        child: AnimatedBuilder(
          animation: _manager,
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 720;
                final isExtendedRail = constraints.maxWidth >= 1080;
                final updateCount = _manager.availableUpdates.length;

                if (isWide) {
                  return Scaffold(
                    backgroundColor: BodockColors.background,
                    body: SafeArea(
                      child: Row(
                        children: [
                          _buildDesktopSidebar(
                            extended: isExtendedRail,
                            updateCount: updateCount,
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                _buildDesktopTopBar(),
                                Expanded(child: _buildActiveTabBody()),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return Scaffold(
                  backgroundColor: BodockColors.background,
                  appBar: _buildMobileAppBar(),
                  body: _buildActiveTabBody(),
                  bottomNavigationBar: _buildMobileNavBar(updateCount),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildActiveTabBody() {
    switch (_navIndex) {
      case 0:
        return _buildTeacherDashboard();
      case 1:
        return _buildModuleHub();
      case 2:
      default:
        return BodockStoreView(
          manager: _manager,
          onOpenModule: _openModule,
          onModuleInstalled: _onModuleInstalled,
        );
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Responsive Navigation Chrome (Desktop NavigationRail / Mobile NavBar)
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildDesktopSidebar({
    required bool extended,
    required int updateCount,
  }) {
    final hasUpdates = updateCount > 0;
    final badgeLabel = Text('$updateCount');

    return Container(
      width: extended ? 236 : 88,
      decoration: const BoxDecoration(
        color: BodockColors.surface,
        border: Border(
          right: BorderSide(color: BodockColors.border, width: 1),
        ),
      ),
      child: NavigationRail(
        extended: extended,
        minWidth: 78,
        minExtendedWidth: 236,
        backgroundColor: Colors.transparent,
        selectedIndex: _navIndex,
        onDestinationSelected: _selectTab,
        indicatorColor: BodockColors.primary.withValues(alpha: 0.22),
        selectedIconTheme: const IconThemeData(color: BodockColors.cyan),
        unselectedIconTheme:
            const IconThemeData(color: BodockColors.textSecondary),
        selectedLabelTextStyle: const TextStyle(
          color: BodockColors.textPrimary,
          fontWeight: FontWeight.w800,
          fontSize: 13,
        ),
        unselectedLabelTextStyle: const TextStyle(
          color: BodockColors.textSecondary,
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
        leading: Padding(
          padding: EdgeInsets.fromLTRB(
            extended ? 16 : 8,
            14,
            extended ? 16 : 8,
            18,
          ),
          child: Row(
            mainAxisSize: extended ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [BodockColors.primary, BodockColors.cyan],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: BodockColors.primary.withValues(alpha: 0.35),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.school_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              if (extended) ...[
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bo-dock Tools',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.3,
                        ),
                      ),
                      Text(
                        'Teacher Workspace',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: BodockColors.cyan,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        destinations: [
          const NavigationRailDestination(
            icon: Icon(Icons.dashboard_rounded),
            selectedIcon: Icon(Icons.dashboard_rounded),
            label: Text('교사 대시보드'),
          ),
          const NavigationRailDestination(
            icon: Icon(Icons.apps_rounded),
            selectedIcon: Icon(Icons.apps_rounded),
            label: Text('모듈 허브'),
          ),
          NavigationRailDestination(
            icon: Badge(
              isLabelVisible: hasUpdates,
              label: badgeLabel,
              child: const Icon(Icons.storefront_rounded),
            ),
            selectedIcon: Badge(
              isLabelVisible: hasUpdates,
              label: badgeLabel,
              child: const Icon(Icons.storefront_rounded),
            ),
            label: const Text('스토어'),
          ),
        ],
        trailing: Expanded(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                extended ? 12 : 8,
                12,
                extended ? 12 : 8,
                14,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (extended)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _openSettingsModal,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: BodockColors.textPrimary,
                          side: const BorderSide(color: BodockColors.border),
                          backgroundColor: BodockColors.card,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(
                          Icons.settings_rounded,
                          size: 18,
                          color: BodockColors.cyan,
                        ),
                        label: const Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '설정',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Ctrl+,',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: BodockColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    IconButton(
                      tooltip: '설정 (Ctrl+,)',
                      onPressed: _openSettingsModal,
                      icon: const Icon(
                        Icons.settings_rounded,
                        color: BodockColors.cyan,
                      ),
                    ),
                  const SizedBox(height: 10),
                  _buildSidebarProfileFooter(extended: extended),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSidebarProfileFooter({required bool extended}) {
    final initial = _teacherDisplayName.isNotEmpty
        ? _teacherDisplayName.characters.first
        : 'T';

    if (!extended) {
      return Tooltip(
        message: '$_teacherDisplayName\n$_schoolClassBadgeText',
        child: InkWell(
          onTap: _openSettingsModal,
          borderRadius: BorderRadius.circular(14),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: BodockColors.primary.withValues(alpha: 0.25),
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: BodockColors.cyan,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: _isDriveLinked
                        ? BodockColors.success
                        : BodockColors.warning,
                    shape: BoxShape.circle,
                    border: Border.all(color: BodockColors.surface, width: 1.5),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return InkWell(
      onTap: _openSettingsModal,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: BodockColors.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: BodockColors.border),
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: BodockColors.primary.withValues(alpha: 0.25),
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: BodockColors.cyan,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                ),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: _isDriveLinked
                          ? BodockColors.success
                          : BodockColors.warning,
                      shape: BoxShape.circle,
                      border: Border.all(color: BodockColors.card, width: 1.5),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _teacherDisplayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    _schoolClassBadgeText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopTopBar() {
    final tabTitle = switch (_navIndex) {
      0 => '교사 대시보드',
      1 => '모듈 허브',
      _ => '모듈 스토어',
    };

    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: BodockColors.surface,
        border: Border(
          bottom: BorderSide(color: BodockColors.border, width: 1),
        ),
      ),
      child: Row(
        children: [
          Text(
            tabTitle,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: BodockColors.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: BodockColors.cyan.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                _schoolClassBadgeText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: BodockColors.cyan,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          const Spacer(),
          InkWell(
            onTap: _openQuickLaunchDialog,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BodockColors.border),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.search_rounded,
                    size: 16,
                    color: BodockColors.textSecondary,
                  ),
                  SizedBox(width: 8),
                  Text(
                    '빠른 모듈 실행',
                    style: TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Ctrl+K',
                    style: TextStyle(
                      color: BodockColors.cyan,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '커널 업데이트 확인',
            onPressed: () => _checkKernelUpdate(silent: false),
            icon: const Icon(
              Icons.system_update_alt_rounded,
              color: BodockColors.textSecondary,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: '설정 (Ctrl+,)',
            onPressed: _openSettingsModal,
            icon: const Icon(
              Icons.settings_rounded,
              color: BodockColors.textPrimary,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildMobileAppBar() {
    return AppBar(
      backgroundColor: BodockColors.surface,
      surfaceTintColor: Colors.transparent,
      titleSpacing: 14,
      title: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [BodockColors.primary, BodockColors.cyan],
              ),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.school_rounded,
              color: Colors.white,
              size: 17,
            ),
          ),
          const SizedBox(width: 10),
          const Text(
            'Bo-dock Tools',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: '빠른 모듈 실행 (Ctrl+K)',
          onPressed: _openQuickLaunchDialog,
          icon: const Icon(Icons.search_rounded),
        ),
        IconButton(
          tooltip: '설정 (Ctrl+,)',
          onPressed: _openSettingsModal,
          icon: const Icon(Icons.settings_rounded),
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildMobileNavBar(int updateCount) {
    final hasUpdates = updateCount > 0;
    final badgeLabel = Text('$updateCount');
    return NavigationBar(
      backgroundColor: BodockColors.surface,
      indicatorColor: BodockColors.primary.withValues(alpha: 0.24),
      selectedIndex: _navIndex,
      onDestinationSelected: _selectTab,
      destinations: [
        const NavigationDestination(
          icon: Icon(Icons.dashboard_rounded),
          label: '교사 대시보드',
        ),
        const NavigationDestination(
          icon: Icon(Icons.apps_rounded),
          label: '모듈 허브',
        ),
        NavigationDestination(
          icon: Badge(
            isLabelVisible: hasUpdates,
            label: badgeLabel,
            child: const Icon(Icons.storefront_rounded),
          ),
          label: '스토어',
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Tab 0: 교사 대시보드 (Teacher Dashboard + Live Teacher Widgets)
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildTeacherDashboard() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktopGrid = constraints.maxWidth >= 880;
        final horizontalPadding = constraints.maxWidth >= 720 ? 24.0 : 14.0;

        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 20,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildTeacherIdentityHeader(
                    compact: constraints.maxWidth < 680,
                  ),
                  const SizedBox(height: 14),
                  _buildGoogleAuthBanner(),
                  const SizedBox(height: 14),
                  _buildLauncher3TeacherDock(),
                  const SizedBox(height: 18),
                  _buildQuickControlStrip(),
                  const SizedBox(height: 18),
                  _buildTeacherBroadcastCard(),
                  const SizedBox(height: 18),
                  _buildConsolidatedSchoolAdminCard(),
                  const SizedBox(height: 18),
                  if (isDesktopGrid)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _buildInlineClassToolsCard(),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          flex: 6,
                          child: _buildTeacherAssessmentCard(),
                        ),
                      ],
                    )
                  else ...[
                    _buildInlineClassToolsCard(),
                    const SizedBox(height: 16),
                    _buildTeacherAssessmentCard(),
                  ],
                  const SizedBox(height: 18),
                  if (isDesktopGrid)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 6,
                          child: _buildTodayTeacherTimetableCard(),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          flex: 5,
                          child: Column(
                            children: [
                              _buildOtpQrCard(),
                              const SizedBox(height: 18),
                              _buildCloudFilesSummaryCard(),
                            ],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    _buildTodayTeacherTimetableCard(),
                    const SizedBox(height: 16),
                    _buildOtpQrCard(),
                    const SizedBox(height: 16),
                    _buildCloudFilesSummaryCard(),
                  ],
                  const SizedBox(height: 18),
                  BodockDesktopConvenienceCard(
                    pcSyncService: pcSyncService,
                    trayService: trayService,
                    deepLinkRegistered: _deepLinkRegistered,
                    onConfigureSyncFolder: _configurePcSyncFolderDialog,
                    onSyncNow: _runPcSyncNow,
                    onRegisterDeepLinks: _registerDeepLinkProtocols,
                    onOpenTeacherWebConsole: _openTeacherWebConsole,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTeacherIdentityHeader({required bool compact}) {
    final emailText = _manager.teacherEmail.trim().isNotEmpty
        ? _manager.teacherEmail.trim()
        : 'Google 교사 계정 미연동';
    final driveColor =
        _isDriveLinked ? BodockColors.success : BodockColors.warning;
    final driveLabel = _isDriveLinked ? 'Google Drive 연동됨' : 'Google Drive 미연동';

    final actionButtons = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        FilledButton.icon(
          onPressed: () => _openModuleById('mod-teacher', const {}),
          style: FilledButton.styleFrom(
            backgroundColor: BodockColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          icon: const Icon(Icons.school_rounded, size: 19),
          label: const Text(
            '교실 제어 열기',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => _openModuleById('mod-pendock', const {}),
          style: OutlinedButton.styleFrom(
            foregroundColor: BodockColors.cyan,
            side: BorderSide(color: BodockColors.cyan.withValues(alpha: 0.55)),
            backgroundColor: BodockColors.cyan.withValues(alpha: 0.08),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          icon: const Icon(Icons.draw_rounded, size: 19),
          label: const Text(
            '새 판서',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            BodockColors.surface,
            BodockColors.primaryDeep.withValues(alpha: 0.18),
            BodockColors.card,
          ],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: BodockColors.primary.withValues(alpha: 0.38),
          width: 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const BodockPluginLogo(moduleId: 'mod-teacher', size: 52),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Text(
                          '$_teacherDisplayName 선생님',
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3,
                          ),
                        ),
                        InkWell(
                          onTap: _openSettingsModal,
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: driveColor.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: driveColor.withValues(alpha: 0.55),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _isDriveLinked
                                      ? Icons.cloud_done_rounded
                                      : Icons.cloud_off_rounded,
                                  size: 13,
                                  color: driveColor,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  driveLabel,
                                  style: TextStyle(
                                    color: driveColor,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.alternate_email_rounded,
                              size: 14,
                              color: BodockColors.textSecondary,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                emailText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: BodockColors.textSecondary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: BodockColors.elevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: BodockColors.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.account_balance_rounded,
                                size: 13,
                                color: BodockColors.indigo,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  _schoolClassBadgeText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: BodockColors.textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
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
              if (!compact) ...[
                const SizedBox(width: 14),
                actionButtons,
              ],
            ],
          ),
          if (compact) ...[
            const SizedBox(height: 16),
            actionButtons,
          ],
        ],
      ),
    );
  }

  Widget _buildQuickControlStrip() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.bolt_rounded,
                color: BodockColors.cyan,
                size: 19,
              ),
              SizedBox(width: 6),
              Flexible(
                child: Text(
                  '1-Tap 교실 제어 위젯',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  '플로팅 팝업 즉시 실행',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 980
                  ? 6
                  : constraints.maxWidth >= 600
                      ? 3
                      : 2;
              const spacing = 10.0;
              final tileWidth =
                  ((constraints.maxWidth - spacing * (cols - 1)) / cols) - 0.5;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: _quickControlItems.map((item) {
                  final brand = BodockPluginBrand.of(item.id);
                  return SizedBox(
                    width: tileWidth,
                    child: InkWell(
                      onTap: () => _openModuleById(item.id, const {}),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: BodockColors.card.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: brand.gradientStart.withValues(alpha: 0.34),
                          ),
                        ),
                        child: Row(
                          children: [
                            BodockPluginLogo(
                              moduleId: item.id,
                              size: 36,
                              showBadge: false,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    item.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: BodockColors.textPrimary,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: BodockColors.textSecondary,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTodayTeacherTimetableCard() {
    final periods = _extractTodayTeacherPeriods();
    final currentPeriod = _computeCurrentPeriod();
    final isWeekend = _now.weekday > 5;
    final dayLabel = isWeekend
        ? '월요일 · 주말 미리보기'
        : '${_dayLabels[_now.weekday - 1]}요일';
    final hasAnyClass = periods.any((cell) {
      final subj = cell?['subject']?.toString().trim() ?? '';
      return subj.isNotEmpty;
    });

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BodockColors.indigo.withValues(alpha: 0.42),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.calendar_today_rounded,
                color: BodockColors.indigo,
                size: 19,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '교사 오늘 시간표 ($dayLabel)',
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      currentPeriod > 0
                          ? '현재 $currentPeriod교시 진행 중'
                          : '현재 수업 외 시간 (1~7교시)',
                      style: TextStyle(
                        color: currentPeriod > 0
                            ? BodockColors.cyan
                            : BodockColors.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '교사 시간표 새로고침',
                onPressed: _loadingTimetable ? null : _refreshTeacherTimetable,
                icon: _loadingTimetable
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: BodockColors.cyan,
                        ),
                      )
                    : const Icon(
                        Icons.refresh_rounded,
                        color: BodockColors.cyan,
                        size: 20,
                      ),
              ),
              TextButton(
                onPressed: () => _openModuleById('mod-timetable', const {}),
                style: TextButton.styleFrom(
                  foregroundColor: BodockColors.cyan,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text(
                  '주간 보기',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!hasAnyClass && !_loadingTimetable)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: BodockColors.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: BodockColors.border),
              ),
              child: const Text(
                '등록된 교사 시간표 데이터가 없습니다. 설정에서 학교·교사명을 확인하거나 새로고침을 눌러주세요.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ),
          Column(
            children: List.generate(7, (idx) {
              final period = idx + 1;
              final cell = periods[idx];
              final isCurrent = currentPeriod == period;
              final gradeStr = cell?['grade']?.toString().trim() ?? '';
              final classStr =
                  (cell?['classNum'] ?? cell?['classNo'])?.toString().trim() ??
                      '';
              final subject = cell?['subject']?.toString().trim() ?? '';
              final hasClass = subject.isNotEmpty;
              final classLabel =
                  (gradeStr.isNotEmpty && classStr.isNotEmpty)
                      ? '$gradeStr-$classStr반'
                      : '';

              return Container(
                margin: EdgeInsets.only(bottom: idx == 6 ? 0 : 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  gradient: isCurrent
                      ? LinearGradient(
                          colors: [
                            BodockColors.primary.withValues(alpha: 0.28),
                            BodockColors.cyan.withValues(alpha: 0.16),
                          ],
                        )
                      : null,
                  color: isCurrent ? null : BodockColors.card,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: isCurrent
                        ? BodockColors.cyan.withValues(alpha: 0.85)
                        : BodockColors.border,
                    width: isCurrent ? 1.3 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 54,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? BodockColors.cyan.withValues(alpha: 0.22)
                            : BodockColors.elevated,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$period교시',
                        style: TextStyle(
                          color: isCurrent
                              ? BodockColors.cyan
                              : BodockColors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (classLabel.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: BodockColors.primary.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: BodockColors.primary.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          classLabel,
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Text(
                        hasClass ? subject : '공강 · 연구 시간',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: hasClass
                              ? BodockColors.textPrimary
                              : BodockColors.textSecondary,
                          fontSize: 13.5,
                          fontWeight:
                              hasClass ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (isCurrent)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: BodockColors.cyan,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          '진행 중',
                          style: TextStyle(
                            color: BodockColors.background,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildOtpQrCard() {
    final remaining = _manager.cloudOtpRemainingSeconds.clamp(0, 60);
    final progress = remaining / 60.0;
    final rawOtp = _rawOtpCode();
    final formattedOtp = _formattedOtpCode();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BodockColors.cyan.withValues(alpha: 0.42),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.qr_code_2_rounded,
                color: BodockColors.cyan,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '전자칠판 60초 OTP & QR 연결',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: BodockColors.cyan.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '${remaining}s',
                  style: const TextStyle(
                    color: BodockColors.cyan,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              color: BodockColors.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: BodockColors.border),
            ),
            child: Column(
              children: [
                const Text(
                  'STEGANO 6-DIGIT OTP',
                  style: TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  formattedOtp,
                  style: const TextStyle(
                    color: BodockColors.cyan,
                    fontSize: 32,
                    fontWeight: FontWeight.w900,
                    fontFamily: 'monospace',
                    letterSpacing: 4,
                  ),
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: BodockColors.elevated,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      remaining <= 10
                          ? BodockColors.warning
                          : BodockColors.cyan,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '칠판 CloudDock에서 OTP 입력 또는 QR 스캔 ($remaining초 후 자동 갱신)',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: rawOtp.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: rawOtp));
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('OTP ($formattedOtp)가 복사되었습니다.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BodockColors.textPrimary,
                    side: const BorderSide(color: BodockColors.border),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  label: const Text(
                    'OTP 복사',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _openModuleById('mod-cloud', const {}),
                  style: FilledButton.styleFrom(
                    backgroundColor: BodockColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                  label: const Text(
                    'QR로 칠판 연결',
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

  Widget _buildCloudFilesSummaryCard() {
    final saveCount = _driveFolderCount('bst-save');
    final penCount = _driveFolderCount('bst-pen');
    final textbookCount = _driveFolderCount('bst-textbookpro');

    final folders = [
      (
        id: 'bst-save',
        label: 'bst-save',
        subtitle: '수업 교안',
        count: saveCount,
        icon: Icons.folder_special_rounded,
        color: BodockColors.cyan,
      ),
      (
        id: 'bst-pen',
        label: 'bst-pen',
        subtitle: '학급 판서',
        count: penCount,
        icon: Icons.draw_rounded,
        color: BodockColors.indigo,
      ),
      (
        id: 'bst-textbookpro',
        label: 'bst-textbookpro',
        subtitle: '스마트 교과서',
        count: textbookCount,
        icon: Icons.menu_book_rounded,
        color: BodockColors.warning,
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BodockColors.primary.withValues(alpha: 0.36),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.cloud_done_rounded,
                color: BodockColors.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '클라우드 자료 & 파일 요약',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: '클라우드 파일 새로고침',
                onPressed: _refreshingCloud ? null : _refreshCloudFiles,
                icon: _refreshingCloud
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: BodockColors.cyan,
                        ),
                      )
                    : const Icon(
                        Icons.refresh_rounded,
                        color: BodockColors.cyan,
                        size: 19,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: folders.map((f) {
              return Expanded(
                child: Container(
                  margin: EdgeInsets.only(
                    right: f.id == 'bst-textbookpro' ? 0 : 8,
                  ),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: BodockColors.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: f.color.withValues(alpha: 0.36)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(f.icon, color: f.color, size: 19),
                      const SizedBox(height: 8),
                      Text(
                        '${f.count}개',
                        style: const TextStyle(
                          color: BodockColors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        f.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: f.color,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        f.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _openModuleById('mod-filesdock', const {}),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BodockColors.textPrimary,
                    side: const BorderSide(color: BodockColors.border),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.folder_open_rounded, size: 17),
                  label: const Text(
                    'FilesDock',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _openModuleById('mod-cloud', const {}),
                  style: FilledButton.styleFrom(
                    backgroundColor: BodockColors.elevated,
                    foregroundColor: BodockColors.cyan,
                    side: BorderSide(
                      color: BodockColors.cyan.withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.cloud_rounded, size: 17),
                  label: const Text(
                    'CloudDock',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _uploadingCloudNote ? null : _quickUploadCloudNote,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BodockColors.textPrimary,
                    side: BorderSide(
                      color: BodockColors.primary.withValues(alpha: 0.4),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _uploadingCloudNote
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_upload_rounded, size: 16),
                  label: const Text(
                    '빠른 메모 업로드',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _runPcSyncNow,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: BodockColors.cyan,
                    side: BorderSide(
                      color: BodockColors.cyan.withValues(alpha: 0.4),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.sync_rounded, size: 16),
                  label: const Text(
                    'PC 폴더 즉시 동기화',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGoogleAuthBanner() {
    final signedIn =
        _manager.teacherDriveToken.isNotEmpty || _manager.teacherName.isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: signedIn
            ? BodockColors.primary.withValues(alpha: 0.12)
            : BodockColors.elevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: signedIn
              ? BodockColors.primary.withValues(alpha: 0.45)
              : BodockColors.cyan.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        children: [
          Icon(
            signedIn ? Icons.verified_user_rounded : Icons.login_rounded,
            color: signedIn ? BodockColors.primary : BodockColors.cyan,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  signedIn
                      ? 'Google 교사 계정 연동됨 (${_manager.teacherName.isNotEmpty ? _manager.teacherName : '인증 완료'})'
                      : 'Google 계정으로 로그인 (Boardest OAuth 통합)',
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  signedIn
                      ? '클라우드 Drive · 시간표 · 급식 호출 · 학급 쪽지가 모두 자동 동기화됩니다.'
                      : '로그인 한 번으로 학교 설정, Google Drive, 시간표, 급식 호출/쪽지를 모두 연동하세요.',
                  style: const TextStyle(
                    color: BodockColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: _signingInGoogle ? null : _handleTeacherGoogleLogin,
            style: FilledButton.styleFrom(
              backgroundColor: signedIn ? BodockColors.elevated : BodockColors.cyan,
              foregroundColor: signedIn ? BodockColors.textPrimary : Colors.black,
            ),
            icon: _signingInGoogle
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    signedIn ? Icons.refresh_rounded : Icons.g_mobiledata_rounded,
                    size: 18,
                  ),
            label: Text(
              signedIn ? '계정 재인증' : 'Google 로그인',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLauncher3TeacherDock() {
    // Web uses responsive Web Console bar; Desktop/Android uses Launcher3-style non-takeover dock
    final teacherModules = _manager.allCatalogModules
        .where(
          (m) =>
              m.supportsMode('teacher') &&
              !m.isClassroomOnly &&
              !m.isStudentOnly,
        )
        .take(8)
        .toList();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: BodockColors.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                kIsWeb ? Icons.language_rounded : Icons.apps_rounded,
                color: BodockColors.primary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  kIsWeb
                      ? '웹 교사용 워크스페이스 바 (교사용/공용 모듈 전용)'
                      : 'Launcher3 교사용 독 (비-배경장악 모드 · 교사용/공용 모듈 전용)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => _selectTab(1),
                icon: const Icon(Icons.grid_view_rounded, size: 15),
                label: const Text('전체 서랍'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: teacherModules
                  .map(
                    (mod) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        avatar: Icon(
                          mod.isTeacherOnly
                              ? Icons.school_rounded
                              : Icons.widgets_rounded,
                          size: 15,
                          color: mod.isTeacherOnly
                              ? BodockColors.cyan
                              : BodockColors.primary,
                        ),
                        label: Text(
                          '${mod.name} (${mod.modeBadgeLabel})',
                          style: const TextStyle(
                            color: BodockColors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        backgroundColor: BodockColors.elevated,
                        onPressed: () => _openModuleById(mod.id, const {}),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConsolidatedSchoolAdminCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BodockColors.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.tune_rounded, color: BodockColors.primary, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  '학교 관리 (NEIS 학교 검색 · 수업시간 · 교과서 이미지)',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                '수업시간:',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              ...[40, 45, 50].map(
                (min) => ChoiceChip(
                  label: Text('$min분'),
                  selected: _adminClassDurationMin == min,
                  onSelected: (_) =>
                      setState(() => _adminClassDurationMin = min),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                '쉬는시간:',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              ...[5, 10, 15].map(
                (min) => ChoiceChip(
                  label: Text('$min분'),
                  selected: _adminBreakDurationMin == min,
                  onSelected: (_) =>
                      setState(() => _adminBreakDurationMin = min),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _adminTextbookSubjectController,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: InputDecoration(
                    hintText: '과목명',
                    hintStyle: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 12.5,
                    ),
                    filled: true,
                    fillColor: BodockColors.elevated,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _adminTextbookUrlController,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: InputDecoration(
                    hintText: '교과서 표지 이미지 URL (https://...)',
                    hintStyle: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 12.5,
                    ),
                    filled: true,
                    fillColor: BodockColors.elevated,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () {
                  final subj = _adminTextbookSubjectController.text.trim();
                  final url = _adminTextbookUrlController.text.trim();
                  if (subj.isEmpty || url.isEmpty) return;
                  setState(() => _adminTextbookCovers[subj] = url);
                  _adminTextbookSubjectController.clear();
                  _adminTextbookUrlController.clear();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('$subj 교과서 표지 이미지가 저장되었습니다.')),
                  );
                },
                child: const Text('이미지 등록'),
              ),
            ],
          ),
          if (_adminTextbookCovers.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _adminTextbookCovers.entries
                  .map(
                    (e) => Chip(
                      label: Text('${e.key} 표지'),
                      onDeleted: () =>
                          setState(() => _adminTextbookCovers.remove(e.key)),
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTeacherBroadcastCard() {
    const targetOptions = ['ALL', '1-1', '1-2', '2-1', '2-2', '3-1', '3-2'];
    const mealPresets = [
      ('급식 이동', '🍱 급식 시간입니다! 손을 씻고 질서 있게 급식실로 이동해 주세요.'),
      ('손 씻기 안내', '🧼 식사 전 비누로 30초 이상 손을 깨끗이 씻어 주세요.'),
      ('배식 마감 10분 전', '⏰ 배식 마감 10분 전입니다. 아직 식사하지 않은 학생은 서둘러 주세요.'),
    ];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BodockColors.cyan.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.campaign_rounded,
                color: BodockColors.cyan,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '급식 호출 · 학급 쪽지 즉시 발송 센터',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _broadcastTargetClass,
                  dropdownColor: BodockColors.elevated,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                  items: targetOptions
                      .map(
                        (t) => DropdownMenuItem(
                          value: t,
                          child: Text(t == 'ALL' ? '전체 학급 (ALL)' : '$t반'),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _broadcastTargetClass = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: mealPresets
                .map(
                  (preset) => ActionChip(
                    avatar: const Icon(
                      Icons.restaurant_rounded,
                      size: 15,
                      color: BodockColors.warning,
                    ),
                    label: Text(
                      preset.$1,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    backgroundColor: BodockColors.elevated,
                    side: BorderSide(
                      color: BodockColors.warning.withValues(alpha: 0.4),
                    ),
                    onPressed: _sendingBroadcast
                        ? null
                        : () => _sendTeacherMealCall(preset.$2),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _broadcastMessageController,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                  ),
                  decoration: InputDecoration(
                    hintText: '교실 칠판에 띄울 학급 쪽지나 긴급 공지를 입력하세요...',
                    hintStyle: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 13,
                    ),
                    filled: true,
                    fillColor: BodockColors.elevated,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onSubmitted: (_) => _sendTeacherClassMessage(),
                ),
              ),
              const SizedBox(width: 8),
              FilterChip(
                selected: _broadcastUrgent,
                label: const Text(
                  '긴급',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                selectedColor: Colors.redAccent.withValues(alpha: 0.25),
                onSelected: (v) => setState(() => _broadcastUrgent = v),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _sendingBroadcast ? null : _sendTeacherClassMessage,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.primary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _sendingBroadcast
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send_rounded, size: 16),
                label: const Text(
                  '쪽지 전송',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          if (_recentBroadcasts.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: BodockColors.elevated.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _recentBroadcasts
                    .map(
                      (item) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '[${item.time}] (${item.type} → ${item.target}) ${item.text}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInlineClassToolsCard() {
    final mins = (_timerRemainingSec ~/ 60).toString().padLeft(2, '0');
    final secs = (_timerRemainingSec % 60).toString().padLeft(2, '0');

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BodockColors.indigo.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.timer_rounded, color: BodockColors.indigo, size: 20),
              SizedBox(width: 8),
              Text(
                '수업 인라인 도구 (타이머 · 발표자 추첨)',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: BodockColors.elevated,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Text(
                      '$mins:$secs',
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: () =>
                          setState(() => _timerRunning = !_timerRunning),
                      style: FilledButton.styleFrom(
                        backgroundColor: _timerRunning
                            ? BodockColors.warning
                            : BodockColors.primary,
                      ),
                      icon: Icon(
                        _timerRunning
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 18,
                      ),
                      label: Text(_timerRunning ? '일시정지' : '시작'),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: '5분으로 초기화',
                      onPressed: () => setState(() {
                        _timerRunning = false;
                        _timerRemainingSec = 300;
                      }),
                      icon: const Icon(
                        Icons.refresh_rounded,
                        color: BodockColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [60, 180, 300, 600]
                      .map(
                        (sec) => ChoiceChip(
                          label: Text('${sec ~/ 60}분'),
                          selected: !_timerRunning && _timerRemainingSec == sec,
                          onSelected: (_) => setState(() {
                            _timerRunning = false;
                            _timerRemainingSec = sec;
                          }),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: BodockColors.elevated,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '발표자 즉시 추첨',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _pickedStudentNo == null
                            ? '1 ~ $_randomMaxStudent번 대기 중'
                            : '🎉 $_pickedStudentNo번 학생 당첨!',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockColors.cyan,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '인원 -1',
                  onPressed: _randomMaxStudent > 5
                      ? () => setState(() => _randomMaxStudent -= 1)
                      : null,
                  icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
                ),
                Text(
                  '$_randomMaxStudent명',
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  tooltip: '인원 +1',
                  onPressed: _randomMaxStudent < 45
                      ? () => setState(() => _randomMaxStudent += 1)
                      : null,
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  onPressed: () {
                    final picked = Random().nextInt(_randomMaxStudent) + 1;
                    setState(() => _pickedStudentNo = picked);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: BodockColors.cyan,
                    foregroundColor: Colors.black,
                  ),
                  icon: const Icon(Icons.casino_rounded, size: 16),
                  label: const Text(
                    '뽑기',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTeacherAssessmentCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BodockColors.warning.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.assignment_turned_in_rounded,
                color: BodockColors.warning,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '수행평가 · 학급 과제 관리',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                '남은 과제 ${_teacherTasks.where((t) => !t.done).length}건',
                style: const TextStyle(
                  color: BodockColors.warning,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 86,
                child: TextField(
                  controller: _taskSubjectController,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: InputDecoration(
                    hintText: '과목',
                    hintStyle: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 12.5,
                    ),
                    filled: true,
                    fillColor: BodockColors.elevated,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _taskTitleController,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13,
                  ),
                  decoration: InputDecoration(
                    hintText: '수행평가 또는 학급 과제 내용 입력...',
                    hintStyle: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 12.5,
                    ),
                    filled: true,
                    fillColor: BodockColors.elevated,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () {
                  final title = _taskTitleController.text.trim();
                  if (title.isEmpty) return;
                  final subj = _taskSubjectController.text.trim().isEmpty
                      ? '학급'
                      : _taskSubjectController.text.trim();
                  setState(() {
                    _teacherTasks.insert(
                      0,
                      (
                        id: DateTime.now().millisecondsSinceEpoch.toString(),
                        subject: subj,
                        title: title,
                        due: 'NEW',
                        done: false,
                      ),
                    );
                  });
                  _taskSubjectController.clear();
                  _taskTitleController.clear();
                },
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.warning,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text(
                  '등록',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ..._teacherTasks.map(
            (task) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: BodockColors.elevated.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Checkbox(
                    value: task.done,
                    onChanged: (v) {
                      setState(() {
                        final idx =
                            _teacherTasks.indexWhere((e) => e.id == task.id);
                        if (idx >= 0) {
                          _teacherTasks[idx] = (
                            id: task.id,
                            subject: task.subject,
                            title: task.title,
                            due: task.due,
                            done: v ?? false,
                          );
                        }
                      });
                    },
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: BodockColors.warning.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      task.subject,
                      style: const TextStyle(
                        color: BodockColors.warning,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      task.title,
                      style: TextStyle(
                        color: task.done
                            ? BodockColors.textSecondary
                            : BodockColors.textPrimary,
                        fontSize: 13,
                        decoration: task.done
                            ? TextDecoration.lineThrough
                            : TextDecoration.none,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '삭제',
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 17,
                      color: BodockColors.textSecondary,
                    ),
                    onPressed: () {
                      setState(() {
                        _teacherTasks.removeWhere((e) => e.id == task.id);
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Tab 1: 모듈 허브 (Grouped & Searchable)
  // ─────────────────────────────────────────────────────────────────────────

  bool _isThirdPartyModule(BodockModuleManifest mod) {
    final id = mod.id.toLowerCase();
    return mod.layer == BodockLayer.secondmod ||
        id.startsWith('ext-') ||
        id.startsWith('ext_');
  }

  String _developerLabelFor(BodockModuleManifest mod) {
    for (final key in const [
      'developer',
      'author',
      'publisher',
      'vendor',
      'maintainer',
    ]) {
      final value = mod.raw[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    final rawUrl = mod.url?.trim() ?? '';
    if (rawUrl.isNotEmpty) {
      final host = Uri.tryParse(rawUrl)?.host ?? '';
      if (host.isNotEmpty) return host;
    }
    return '커뮤니티 개발자';
  }

  String _hubCategoryFor(BodockModuleManifest mod) {
    if (_isThirdPartyModule(mod)) {
      return '서드파티 모듈';
    }
    final id = mod.id.toLowerCase();
    if (_classroomControlIds.contains(id)) {
      return '교실 제어';
    }
    if (_lessonBoardIds.contains(id) ||
        mod.category == 'cloud' ||
        mod.category == 'board') {
      return '수업 · 판서 도구';
    }
    return '학교 생활 · 유틸';
  }

  Widget _buildModuleHub() {
    final allApps = _manager.installedAppsForCurrentRole;
    final thirdPartyCount = allApps.where(_isThirdPartyModule).length;
    final query = _hubSearchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? allApps
        : allApps.where((mod) {
            final display =
                bodockDisplayName(mod.id, fallback: mod.name).toLowerCase();
            final brand = BodockPluginBrand.of(mod.id);
            final isThirdParty = _isThirdPartyModule(mod);
            final dev =
                isThirdParty ? _developerLabelFor(mod).toLowerCase() : '';
            return display.contains(query) ||
                mod.id.toLowerCase().contains(query) ||
                mod.name.toLowerCase().contains(query) ||
                mod.description.toLowerCase().contains(query) ||
                brand.tagline.toLowerCase().contains(query) ||
                (dev.isNotEmpty && dev.contains(query)) ||
                (isThirdParty &&
                    ('서드파티'.contains(query) || 'third'.contains(query)));
          }).toList();

    final groups = <String, List<BodockModuleManifest>>{
      '교실 제어': [],
      '수업 · 판서 도구': [],
      '학교 생활 · 유틸': [],
      '서드파티 모듈': [],
    };
    for (final mod in filtered) {
      groups[_hubCategoryFor(mod)]!.add(mod);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = constraints.maxWidth >= 720 ? 24.0 : 14.0;
        return SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 18,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Icon(
                            Icons.apps_rounded,
                            color: BodockColors.cyan,
                            size: 20,
                          ),
                          const Text(
                            '모듈 허브',
                            style: TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: BodockColors.cyan.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '총 ${allApps.length}개',
                              style: const TextStyle(
                                color: BodockColors.cyan,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (thirdPartyCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    BodockColors.warning.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: BodockColors.warning
                                      .withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                '서드파티 $thirdPartyCount',
                                style: const TextStyle(
                                  color: BodockColors.warning,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                        ],
                      ),
                      FilledButton.icon(
                        onPressed: _openThirdPartyInstallDialog,
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              BodockColors.warning.withValues(alpha: 0.16),
                          foregroundColor: BodockColors.warning,
                          side: BorderSide(
                            color: BodockColors.warning.withValues(alpha: 0.5),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.extension_rounded, size: 17),
                        label: const Text(
                          '서드파티 설치',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _hubSearchController,
                    onChanged: (value) =>
                        setState(() => _hubSearchQuery = value),
                    style: const TextStyle(color: BodockColors.textPrimary),
                    decoration: InputDecoration(
                      hintText: '모듈 이름, 기능, 개발자, ID 검색... (예: 급식, 판서, 서드파티)',
                      hintStyle:
                          const TextStyle(color: BodockColors.textSecondary),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        color: BodockColors.cyan,
                      ),
                      suffixIcon: _hubSearchQuery.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _hubSearchController.clear();
                                setState(() => _hubSearchQuery = '');
                              },
                              icon: const Icon(
                                Icons.close_rounded,
                                color: BodockColors.textSecondary,
                              ),
                            )
                          : null,
                      filled: true,
                      fillColor: BodockColors.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide:
                            const BorderSide(color: BodockColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide:
                            const BorderSide(color: BodockColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide:
                            const BorderSide(color: BodockColors.cyan),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (allApps.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(32),
                      decoration: BoxDecoration(
                        color: BodockColors.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: BodockColors.border),
                      ),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.apps_outage_rounded,
                            size: 40,
                            color: BodockColors.textSecondary,
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            '설치된 모듈이 없습니다.',
                            style: TextStyle(
                              color: BodockColors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _switchToStore,
                            icon: const Icon(Icons.storefront_rounded),
                            label: const Text('스토어에서 설치하기'),
                          ),
                        ],
                      ),
                    )
                  else if (filtered.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: BodockColors.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: BodockColors.border),
                      ),
                      child: Center(
                        child: Text(
                          '"$_hubSearchQuery"에 일치하는 모듈이 없습니다.',
                          style: const TextStyle(
                            color: BodockColors.textSecondary,
                          ),
                        ),
                      ),
                    )
                  else
                    ...groups.entries
                        .where((e) => e.value.isNotEmpty)
                        .map((entry) => _buildHubCategorySection(
                              title: entry.key,
                              modules: entry.value,
                            )),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHubCategorySection({
    required String title,
    required List<BodockModuleManifest> modules,
  }) {
    final (icon, accent) = switch (title) {
      '교실 제어' => (Icons.tune_rounded, BodockColors.cyan),
      '수업 · 판서 도구' => (Icons.draw_rounded, BodockColors.primary),
      '서드파티 모듈' => (Icons.extension_rounded, BodockColors.warning),
      _ => (Icons.auto_awesome_rounded, BodockColors.indigo),
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: accent),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${modules.length}',
                  style: TextStyle(
                    color: accent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 1020
                  ? 3
                  : constraints.maxWidth >= 620
                      ? 2
                      : 1;
              const spacing = 12.0;
              final cardWidth =
                  ((constraints.maxWidth - spacing * (cols - 1)) / cols) - 0.5;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: modules.map((mod) {
                  final displayName =
                      bodockDisplayName(mod.id, fallback: mod.name);
                  final brand = BodockPluginBrand.of(mod.id);
                  final isThirdParty = _isThirdPartyModule(mod);
                  final developerLabel =
                      isThirdParty ? _developerLabelFor(mod) : null;
                  final isModal =
                      mod.presentationMode == BodockPresentationMode.modal;
                  final badgeLabel = isModal ? '팝업' : '전체화면';
                  final badgeColor =
                      isModal ? BodockColors.cyan : BodockColors.indigo;

                  return SizedBox(
                    width: cardWidth,
                    child: Material(
                      color: BodockColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => _openModuleById(mod.id, const {}),
                        onLongPress: () async {
                          final ok =
                              await ModuleShortcutService.createModuleShortcut(
                            moduleId: mod.id,
                            label: displayName,
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                ok
                                    ? '$displayName 바로가기가 생성되었습니다.'
                                    : '이 플랫폼에서는 바로가기 생성을 지원하지 않습니다.',
                              ),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: isThirdParty
                                  ? BodockColors.warning.withValues(alpha: 0.36)
                                  : brand.gradientStart.withValues(alpha: 0.28),
                            ),
                          ),
                          child: Row(
                            children: [
                              BodockPluginLogo(moduleId: mod.id, size: 42),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: BodockColors.textPrimary,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        if (isThirdParty) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6.5,
                                              vertical: 2.5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: BodockColors.warning
                                                  .withValues(alpha: 0.16),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: BodockColors.warning
                                                    .withValues(alpha: 0.48),
                                              ),
                                            ),
                                            child: const Text(
                                              '서드파티',
                                              style: TextStyle(
                                                color: BodockColors.warning,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(width: 5),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: badgeColor.withValues(
                                              alpha: 0.16,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: badgeColor.withValues(
                                                alpha: 0.45,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            badgeLabel,
                                            style: TextStyle(
                                              color: badgeColor,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      mod.description.isNotEmpty
                                          ? mod.description
                                          : brand.tagline,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: BodockColors.textSecondary,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        if (developerLabel != null)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6.5,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: BodockColors.elevated,
                                              borderRadius:
                                                  BorderRadius.circular(7),
                                              border: Border.all(
                                                color: BodockColors.warning
                                                    .withValues(alpha: 0.32),
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  Icons.code_rounded,
                                                  size: 11,
                                                  color: BodockColors.warning,
                                                ),
                                                const SizedBox(width: 4),
                                                ConstrainedBox(
                                                  constraints:
                                                      const BoxConstraints(
                                                    maxWidth: 130,
                                                  ),
                                                  child: Text(
                                                    developerLabel,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: BodockColors
                                                          .textPrimary,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        Text(
                                          'v${mod.version} · ${mod.id}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white38,
                                            fontSize: 10.5,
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
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Categorized Settings Modal (Account/Role, sys-school Profile, Cloud, OOBE)
// ─────────────────────────────────────────────────────────────────────────────

class _BodockSettingsDialog extends StatefulWidget {
  const _BodockSettingsDialog({
    required this.manager,
    required this.onRefreshTimetable,
    required this.onRefreshCloud,
    required this.onCheckKernelUpdate,
    required this.onOobeResetConfirmed,
  });

  final BodockModuleManager manager;
  final Future<void> Function() onRefreshTimetable;
  final Future<void> Function() onRefreshCloud;
  final Future<void> Function() onCheckKernelUpdate;
  final Future<void> Function() onOobeResetConfirmed;

  @override
  State<_BodockSettingsDialog> createState() => _BodockSettingsDialogState();
}

class _BodockSettingsDialogState extends State<_BodockSettingsDialog> {
  late final TextEditingController _schoolIdCtrl;
  late final TextEditingController _schoolNameCtrl;
  late final TextEditingController _teacherNameCtrl;
  late final TextEditingController _gradeCtrl;
  late final TextEditingController _classNoCtrl;

  bool _lookingUpSchool = false;
  bool _savingProfile = false;
  bool _signingInGoogle = false;
  bool _updatingModules = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    final m = widget.manager;
    _schoolIdCtrl = TextEditingController(text: m.schoolId);
    _schoolNameCtrl = TextEditingController(text: m.schoolName);
    _teacherNameCtrl = TextEditingController(text: m.teacherName);
    _gradeCtrl = TextEditingController(text: '${m.grade}');
    _classNoCtrl = TextEditingController(text: '${m.classNo}');
  }

  @override
  void dispose() {
    _schoolIdCtrl.dispose();
    _schoolNameCtrl.dispose();
    _teacherNameCtrl.dispose();
    _gradeCtrl.dispose();
    _classNoCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupSchool() async {
    final id = _schoolIdCtrl.text.trim();
    if (id.isEmpty) {
      setState(() {
        _statusMessage = '조회할 학교 ID를 입력해 주세요.';
        _statusIsError = true;
      });
      return;
    }
    setState(() {
      _lookingUpSchool = true;
      _statusMessage = null;
    });
    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-school',
        'lookupSchool',
        {'schoolId': id},
      );
      if (!mounted) return;
      if (res is Map && res['found'] == true) {
        final name = res['schoolName']?.toString().trim() ?? '';
        if (name.isNotEmpty) {
          _schoolNameCtrl.text = name;
        }
        setState(() {
          _statusMessage = '학교 조회 완료: ${name.isNotEmpty ? name : id}';
          _statusIsError = false;
        });
      } else {
        setState(() {
          _statusMessage = '학교 ID "$id"를 찾지 못했습니다. 학교명을 직접 입력할 수 있습니다.';
          _statusIsError = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMessage = '학교 조회 중 오류: $e';
          _statusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _lookingUpSchool = false);
    }
  }

  Future<void> _saveSchoolProfile() async {
    final grade = (int.tryParse(_gradeCtrl.text.trim()) ?? 1).clamp(1, 6);
    final classNo = (int.tryParse(_classNoCtrl.text.trim()) ?? 1).clamp(1, 30);
    setState(() {
      _savingProfile = true;
      _statusMessage = null;
    });
    try {
      await widget.manager.syscalls.ipcCall('sys-school', 'setProfile', {
        'schoolId': _schoolIdCtrl.text.trim().toLowerCase(),
        'schoolName': _schoolNameCtrl.text.trim(),
        'teacherName': _teacherNameCtrl.text.trim(),
        'grade': grade,
        'classNo': classNo,
      });
      unawaited(widget.onRefreshTimetable());
      if (mounted) {
        setState(() {
          _statusMessage = '학교 · 학급 프로필이 저장되었습니다.';
          _statusIsError = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMessage = '프로필 저장 실패: $e';
          _statusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _startGoogleOAuth() async {
    setState(() {
      _signingInGoogle = true;
      _statusMessage = null;
    });
    try {
      final result = await widget.manager.startTeacherGoogleLogin(
        loginPortalBaseUrl: BodockDomains.loginPortalFallbackUrl,
      );
      if (!mounted) return;
      if (result.success) {
        if (result.teacherName.isNotEmpty) {
          _teacherNameCtrl.text = result.teacherName;
        }
        if (result.schoolName.isNotEmpty) {
          _schoolNameCtrl.text = result.schoolName;
        }
        if (result.schoolId.isNotEmpty) {
          _schoolIdCtrl.text = result.schoolId;
        }
        unawaited(widget.onRefreshCloud());
        setState(() {
          _statusMessage = 'Google 교사 계정 연동이 완료되었습니다.';
          _statusIsError = false;
        });
      } else {
        setState(() {
          _statusMessage = result.error ?? 'Google 교사 로그인이 취소되었습니다.';
          _statusIsError = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMessage = 'Google 연동 오류: $e';
          _statusIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _signingInGoogle = false);
    }
  }

  Future<void> _runSilentModuleUpdates() async {
    if (_updatingModules) return;
    setState(() {
      _updatingModules = true;
      _statusMessage = null;
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final updates = await widget.manager.checkAllUpdates();
      String message;
      bool isError = false;
      if (updates.isEmpty) {
        message = '모든 설치된 모듈이 최신 버전입니다.';
      } else {
        final updatedCount = await widget.manager.updateAllModules();
        if (updatedCount > 0) {
          message = '$updatedCount개 모듈이 무음 업데이트되었습니다.';
        } else {
          message = '업데이트 가능한 모듈(${updates.length}개)을 적용하지 못했습니다.';
          isError = true;
        }
      }
      if (mounted) {
        setState(() {
          _statusMessage = message;
          _statusIsError = isError;
        });
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      final message = '모듈 업데이트 확인 중 오류: $e';
      if (mounted) {
        setState(() {
          _statusMessage = message;
          _statusIsError = true;
        });
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _updatingModules = false);
    }
  }

  Future<void> _confirmResetOobe() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BodockColors.surface,
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: BodockColors.danger),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                '초기 설정(OOBE) 재실행',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: const Text(
          '현재 저장된 역할, 학교·학급 프로필 및 교사 인증 세션이 초기화되고 초기 설정 마법사가 다시 실행됩니다.\n\n정말 재실행하시겠습니까?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('초기화 후 재실행'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.onOobeResetConfirmed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    final roleLabel = BodockModuleManager.roleAudienceLabel(m.userRole);
    final driveLinked = m.teacherDriveToken.isNotEmpty || m.cloudConnected;

    return Dialog(
      backgroundColor: BodockColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: BodockColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
              child: Row(
                children: [
                  const Icon(
                    Icons.settings_rounded,
                    color: BodockColors.cyan,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Bo-dock Tools 설정',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: BodockColors.border),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_statusMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: (_statusIsError
                                  ? BodockColors.danger
                                  : BodockColors.success)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: (_statusIsError
                                    ? BodockColors.danger
                                    : BodockColors.success)
                                .withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          _statusMessage!,
                          style: TextStyle(
                            color: _statusIsError
                                ? BodockColors.danger
                                : BodockColors.success,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    // 1. 계정 / 역할
                    _sectionTitle(
                      icon: Icons.badge_rounded,
                      title: '계정 · 역할',
                      color: BodockColors.cyan,
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: BodockColors.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: BodockColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      m.teacherName.isNotEmpty
                                          ? '${m.teacherName} ($roleLabel)'
                                          : roleLabel,
                                      style: const TextStyle(
                                        color: BodockColors.textPrimary,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      m.teacherEmail.isNotEmpty
                                          ? m.teacherEmail
                                          : 'Google 계정 미연동',
                                      style: const TextStyle(
                                        color: BodockColors.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Chip(
                                backgroundColor: (driveLinked
                                        ? BodockColors.success
                                        : BodockColors.warning)
                                    .withValues(alpha: 0.16),
                                side: BorderSide.none,
                                label: Text(
                                  driveLinked ? 'Drive 연동됨' : '미연동',
                                  style: TextStyle(
                                    color: driveLinked
                                        ? BodockColors.success
                                        : BodockColors.warning,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed:
                                _signingInGoogle ? null : _startGoogleOAuth,
                            icon: _signingInGoogle
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.login_rounded, size: 17),
                            label: Text(
                              driveLinked
                                  ? 'Google 교사 계정 재연동'
                                  : 'Google 교사 로그인 연동',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    // 2. 학교 / 학급 프로필 편집 via sys-school
                    _sectionTitle(
                      icon: Icons.account_balance_rounded,
                      title: '학교 · 학급 프로필 편집 (sys-school)',
                      color: BodockColors.primary,
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: BodockColors.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: BodockColors.border),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _schoolIdCtrl,
                                  decoration: const InputDecoration(
                                    labelText: '학교 ID (Boardest)',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed:
                                    _lookingUpSchool ? null : _lookupSchool,
                                child: _lookingUpSchool
                                    ? const SizedBox(
                                        width: 15,
                                        height: 15,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text('조회'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _schoolNameCtrl,
                            decoration: const InputDecoration(
                              labelText: '학교명',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _teacherNameCtrl,
                            decoration: const InputDecoration(
                              labelText: '교사명 (시간표 매칭용)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _gradeCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: '담당 학년',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _classNoCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: '담당 반',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed:
                                  _savingProfile ? null : _saveSchoolProfile,
                              icon: _savingProfile
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.save_rounded, size: 18),
                              label: const Text('프로필 저장'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    // 3. 클라우드 / 동기화
                    _sectionTitle(
                      icon: Icons.sync_rounded,
                      title: '클라우드 · 동기화',
                      color: BodockColors.indigo,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            await widget.onRefreshCloud();
                            if (mounted) {
                              setState(() {
                                _statusMessage = '클라우드 파일 목록을 새로고침했습니다.';
                                _statusIsError = false;
                              });
                            }
                          },
                          icon: const Icon(Icons.cloud_sync_rounded, size: 17),
                          label: const Text('클라우드 새로고침'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await widget.onRefreshTimetable();
                            if (mounted) {
                              setState(() {
                                _statusMessage = '교사 시간표를 새로고침했습니다.';
                                _statusIsError = false;
                              });
                            }
                          },
                          icon: const Icon(Icons.schedule_rounded, size: 17),
                          label: const Text('시간표 새로고침'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _updatingModules
                              ? null
                              : _runSilentModuleUpdates,
                          icon: _updatingModules
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: BodockColors.cyan,
                                  ),
                                )
                              : const Icon(
                                  Icons.system_update_rounded,
                                  size: 17,
                                ),
                          label: const Text('모듈 무음 업데이트 지금 확인'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            Navigator.of(context).pop();
                            await widget.onCheckKernelUpdate();
                          },
                          icon: const Icon(
                            Icons.system_update_alt_rounded,
                            size: 17,
                          ),
                          label: const Text('커널 업데이트 확인'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    // 4. 초기 설정 재실행 (확인 다이얼로그 포함)
                    _sectionTitle(
                      icon: Icons.restart_alt_rounded,
                      title: '초기 설정 재실행',
                      color: BodockColors.danger,
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: BodockColors.danger.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: BodockColors.danger.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '역할, 학교 설정 및 교사 인증을 초기화하고 OOBE 마법사를 다시 실행합니다.',
                              style: TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton(
                            onPressed: _confirmResetOobe,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: BodockColors.danger,
                              side: BorderSide(
                                color:
                                    BodockColors.danger.withValues(alpha: 0.6),
                              ),
                            ),
                            child: const Text(
                              '초기화',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ],
                      ),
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

  Widget _sectionTitle({
    required IconData icon,
    required String title,
    required Color color,
  }) {
    return Row(
      children: [
        Icon(icon, size: 17, color: color),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Quick Module Launch Palette (Ctrl+K)
// ─────────────────────────────────────────────────────────────────────────────

class _QuickModuleLaunchDialog extends StatefulWidget {
  const _QuickModuleLaunchDialog({required this.manager});

  final BodockModuleManager manager;

  @override
  State<_QuickModuleLaunchDialog> createState() =>
      _QuickModuleLaunchDialogState();
}

class _QuickModuleLaunchDialogState extends State<_QuickModuleLaunchDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<BodockModuleManifest> _filteredModules() {
    final apps = widget.manager.installedAppsForCurrentRole;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return apps;
    return apps.where((m) {
      final name = bodockDisplayName(m.id, fallback: m.name).toLowerCase();
      final tagline = BodockPluginBrand.of(m.id).tagline.toLowerCase();
      return name.contains(q) ||
          m.id.toLowerCase().contains(q) ||
          m.description.toLowerCase().contains(q) ||
          tagline.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final matches = _filteredModules();

    return Dialog(
      backgroundColor: BodockColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: BodockColors.cyan.withValues(alpha: 0.4)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                controller: _ctrl,
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: (_) {
                  if (matches.isNotEmpty) {
                    Navigator.of(context).pop(matches.first);
                  }
                },
                decoration: InputDecoration(
                  hintText: '빠른 모듈 실행... (Enter로 첫 번째 항목 실행)',
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: BodockColors.cyan,
                  ),
                  filled: true,
                  fillColor: BodockColors.card,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: BodockColors.border),
                  ),
                ),
              ),
            ),
            const Divider(height: 1, color: BodockColors.border),
            Flexible(
              child: matches.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        '일치하는 설치된 모듈이 없습니다.',
                        style: TextStyle(color: BodockColors.textSecondary),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: matches.length,
                      separatorBuilder: (_, _) => const Divider(
                        height: 1,
                        color: BodockColors.border,
                      ),
                      itemBuilder: (ctx, i) {
                        final mod = matches[i];
                        final name = bodockDisplayName(
                          mod.id,
                          fallback: mod.name,
                        );
                        final isModal = mod.presentationMode ==
                            BodockPresentationMode.modal;
                        return ListTile(
                          leading: BodockPluginLogo(moduleId: mod.id, size: 34),
                          title: Text(
                            name,
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            mod.description.isNotEmpty
                                ? mod.description
                                : BodockPluginBrand.of(mod.id).tagline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: (isModal
                                      ? BodockColors.cyan
                                      : BodockColors.indigo)
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              isModal ? '팝업' : '전체화면',
                              style: TextStyle(
                                color: isModal
                                    ? BodockColors.cyan
                                    : BodockColors.indigo,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          onTap: () => Navigator.of(ctx).pop(mod),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Third-Party Module Quick Install Dialog (URL / .bodock bundle or Store)
// ─────────────────────────────────────────────────────────────────────────────

class _ThirdPartyInstallDialog extends StatefulWidget {
  const _ThirdPartyInstallDialog({
    required this.manager,
    required this.onOpenStore,
  });

  final BodockModuleManager manager;
  final VoidCallback onOpenStore;

  @override
  State<_ThirdPartyInstallDialog> createState() =>
      _ThirdPartyInstallDialogState();
}

class _ThirdPartyInstallDialogState extends State<_ThirdPartyInstallDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _developerCtrl = TextEditingController();

  bool _installing = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _developerCtrl.dispose();
    super.dispose();
  }

  String _buildModuleId(String name, Uri uri) {
    final asciiSlug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (asciiSlug.isNotEmpty) {
      return 'ext-$asciiSlug';
    }
    final hostSlug = uri.host
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final ts = DateTime.now().millisecondsSinceEpoch % 100000;
    return hostSlug.isNotEmpty ? 'ext-$hostSlug-$ts' : 'ext-mod-$ts';
  }

  Future<void> _install() async {
    final name = _nameCtrl.text.trim();
    final rawUrl = _urlCtrl.text.trim();
    final developer = _developerCtrl.text.trim();

    if (name.isEmpty) {
      setState(() => _error = '모듈 이름을 입력해 주세요.');
      return;
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      setState(() => _error = '올바른 http:// 또는 https:// 주소를 입력해 주세요.');
      return;
    }

    setState(() {
      _installing = true;
      _error = null;
    });

    try {
      final lowerPath = uri.path.toLowerCase();
      final isBundle =
          lowerPath.endsWith('.bodock') || lowerPath.endsWith('.zip');
      final moduleId = _buildModuleId(name, uri);
      final devName = developer.isNotEmpty ? developer : uri.host;

      final manifest = BodockModuleManifest(
        id: moduleId,
        name: name,
        version: '0.7.0.0',
        layer: BodockLayer.secondmod,
        entry: 'logic.js',
        category: 'thirdparty',
        description: '서드파티 모듈 · ${uri.host}',
        url: isBundle ? null : rawUrl,
        downloadUrl: isBundle ? rawUrl : null,
        raw: <String, dynamic>{
          'developer': devName,
          'sourceUrl': rawUrl,
        },
      );

      final installed = await widget.manager.installModule(manifest);
      if (!mounted) return;
      Navigator.of(context).pop(installed);
    } catch (e) {
      if (mounted) {
        setState(() {
          _installing = false;
          _error = '서드파티 모듈 설치 실패: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: BodockColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: BodockColors.warning.withValues(alpha: 0.45)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.extension_rounded,
                    color: BodockColors.warning,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '서드파티 모듈 설치',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed:
                        _installing ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '외부 웹 앱 URL 또는 .bodock 패키지 URL을 직접 등록하거나 스토어에서 서드파티 모듈을 탐색할 수 있습니다.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 14),
              if (_error != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: BodockColors.danger.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: BodockColors.danger.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: BodockColors.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              TextField(
                controller: _nameCtrl,
                enabled: !_installing,
                decoration: const InputDecoration(
                  labelText: '모듈 이름',
                  hintText: '예: 학급 퀴즈 보드',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlCtrl,
                enabled: !_installing,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '웹 앱 또는 .bodock URL',
                  hintText: 'https://example.com 또는 https://.../mod.bodock',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _developerCtrl,
                enabled: !_installing,
                decoration: const InputDecoration(
                  labelText: '개발자 / 제작자 (선택)',
                  hintText: '예: 김선생 Lab',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _installing
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            widget.onOpenStore();
                          },
                    icon: const Icon(Icons.storefront_rounded, size: 16),
                    label: const Text('스토어에서 탐색'),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        onPressed: _installing
                            ? null
                            : () => Navigator.of(context).pop(),
                        child: const Text('취소'),
                      ),
                      FilledButton.icon(
                        onPressed: _installing ? null : _install,
                        style: FilledButton.styleFrom(
                          backgroundColor: BodockColors.warning,
                          foregroundColor: BodockColors.background,
                        ),
                        icon: _installing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: BodockColors.background,
                                ),
                              )
                            : const Icon(Icons.download_rounded, size: 17),
                        label: const Text(
                          '설치',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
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

/// Desktop Teacher Convenience Card (**데스크톱 교사 편의 도구**) exposing live
/// controls for [PcSyncService], [BodockTrayService], [BodockDeepLinkService],
/// and a quick launcher for the `Bodock-Teacher.web.app` web console.
class BodockDesktopConvenienceCard extends StatelessWidget {
  const BodockDesktopConvenienceCard({
    super.key,
    required this.pcSyncService,
    required this.trayService,
    this.deepLinkRegistered = false,
    this.onConfigureSyncFolder,
    this.onSyncNow,
    this.onRegisterDeepLinks,
    this.onOpenTeacherWebConsole,
  });

  final PcSyncService pcSyncService;
  final BodockTrayService trayService;
  final bool deepLinkRegistered;
  final VoidCallback? onConfigureSyncFolder;
  final VoidCallback? onSyncNow;
  final VoidCallback? onRegisterDeepLinks;
  final VoidCallback? onOpenTeacherWebConsole;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([pcSyncService, trayService]),
      builder: (context, _) {
        final folderPath = pcSyncService.watchFolderPath.trim();
        final hasFolder = folderPath.isNotEmpty;
        final isWindows = !kIsWeb && Platform.isWindows;
        final protocolStatusLabel = deepLinkRegistered
            ? '등록됨'
            : (isWindows ? '등록 대기' : 'Windows 지원');
        final protocolColor = deepLinkRegistered
            ? BodockColors.success
            : BodockColors.cyan;

        return Container(
          key: const Key('bodock_desktop_convenience_card'),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: BodockColors.cyan.withValues(alpha: 0.32),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: BodockColors.cyan.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: BodockColors.cyan.withValues(alpha: 0.42),
                          ),
                        ),
                        child: const Icon(
                          Icons.desktop_windows_rounded,
                          color: BodockColors.cyan,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '데스크톱 교사 편의 도구',
                            style: TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'PC 자동 동기화 · 트레이 상주 · boardest:// 딥링크',
                            style: TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  FilledButton.icon(
                    key: const Key('bodock_teacher_web_console_button'),
                    onPressed: onOpenTeacherWebConsole,
                    style: FilledButton.styleFrom(
                      backgroundColor: BodockColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 17),
                    label: const Text(
                      'Bodock-Teacher.web.app 웹 콘솔',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, c) {
                  final wide = c.maxWidth >= 760;
                  final syncTile = _buildPcSyncTile(
                    hasFolder: hasFolder,
                    folderPath: folderPath,
                  );
                  final trayTile = _buildTrayTile();
                  final deepLinkTile = _buildDeepLinkTile(
                    statusLabel: protocolStatusLabel,
                    color: protocolColor,
                  );

                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 5, child: syncTile),
                        const SizedBox(width: 12),
                        Expanded(flex: 4, child: trayTile),
                        const SizedBox(width: 12),
                        Expanded(flex: 4, child: deepLinkTile),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      syncTile,
                      const SizedBox(height: 10),
                      trayTile,
                      const SizedBox(height: 10),
                      deepLinkTile,
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPcSyncTile({
    required bool hasFolder,
    required String folderPath,
  }) {
    final activeColor = pcSyncService.enabled && hasFolder
        ? BodockColors.success
        : BodockColors.textSecondary;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sync_rounded, color: activeColor, size: 18),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'PC 폴더 동기화',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: activeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${pcSyncService.syncedCount}개',
                  style: TextStyle(
                    color: activeColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            hasFolder ? folderPath : '동기화 폴더 미설정',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            pcSyncService.lastStatus,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: onConfigureSyncFolder,
                style: OutlinedButton.styleFrom(
                  foregroundColor: BodockColors.textPrimary,
                  side: const BorderSide(color: BodockColors.border),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.folder_outlined, size: 15),
                label: const Text(
                  '폴더 설정',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ),
              FilledButton.icon(
                key: const Key('bodock_pc_sync_now_button'),
                onPressed: pcSyncService.syncing ? null : onSyncNow,
                style: FilledButton.styleFrom(
                  backgroundColor: BodockColors.elevated,
                  foregroundColor: BodockColors.cyan,
                  side: BorderSide(
                    color: BodockColors.cyan.withValues(alpha: 0.45),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: pcSyncService.syncing
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: BodockColors.cyan,
                        ),
                      )
                    : const Icon(Icons.cloud_sync_rounded, size: 15),
                label: Text(
                  pcSyncService.syncing ? '동기화 중...' : '즉시 동기화',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrayTile() {
    final enabled = trayService.residentEnabled;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.notifications_active_outlined,
                color: enabled
                    ? BodockColors.success
                    : BodockColors.textSecondary,
                size: 18,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '시스템 트레이 상주',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Switch(
                key: const Key('bodock_tray_resident_switch'),
                value: enabled,
                activeThumbColor: BodockColors.cyan,
                onChanged: (v) => unawaited(trayService.setResidentEnabled(v)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            enabled
                ? '상주 활성 · 창을 닫아도 백그라운드 유지'
                : '상주 비활성 · 창을 닫으면 앱 종료',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDeepLinkTile({
    required String statusLabel,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link_rounded, color: color, size: 18),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'boardest:// 프로토콜',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'boardest:// · bodock:// 웹 포털 직접 실행',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: BodockColors.textSecondary,
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onRegisterDeepLinks,
            style: OutlinedButton.styleFrom(
              foregroundColor: BodockColors.textPrimary,
              side: const BorderSide(color: BodockColors.border),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 30),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.app_registration_rounded, size: 15),
            label: const Text(
              '프로토콜 재등록',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
