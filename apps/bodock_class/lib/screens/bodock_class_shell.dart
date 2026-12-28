import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert' show Utf8Decoder;
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/launcher_item.dart';
import '../services/bodock_customization_service.dart';
import '../services/deep_link_service.dart';
import '../services/platform_launcher_service.dart';
import '../services/remote_wallpaper_service.dart';
import '../services/wallpaper_luminance_service.dart';
import '../services/windows_desktop_shell_service.dart';
import '../widgets/all_apps_drawer.dart';
import '../features/common/class_session_banner.dart';
import '../features/student/student_home.dart';
import '../features/teacher/class_session_panel.dart';
import '../features/teacher/teacher_home.dart';
import '../features/teacher/classroom_display_screen.dart';
import '../theme/boardest_theme.dart';
import '../utils/responsive.dart';
import '../widgets/sys_fallback_diag_card.dart';
import 'home_screen.dart';

/// Top-level Bodock Launcher shell:
/// - Bootstraps Layer 1A System Modules + Layer 1B First-Party Modules
/// - Hosts the AOSP Launcher3 HomeScreen with ultra-fine 15×9 / 9×15 grid
/// - Dispatches modules via [BodockModuleLauncher] (popup modals vs full-screen)
/// - Renders Classroom RTDB live alert banners & collapsible Teacher Quick Bar
/// - Exposes categorized dark-glass Settings & keyboard shortcuts (`Ctrl+K`, `Ctrl+,`, `Ctrl+Shift+S`, `Ctrl+Shift+T`, `Ctrl+Shift+W`, `Esc`).
class BodockClassShell extends StatefulWidget {
  const BodockClassShell({super.key, this.initialDeepLink});

  final String? initialDeepLink;

  /// Collects user-visible Bodock drawer modules for [manager], keeping legacy
  /// raw IDs (such as `DriveManager`) hidden while ensuring a CloudDock entry
  /// point always exists even before store modules are updated.
  @visibleForTesting
  static List<BodockModuleManifest> collectDrawerModulesForManager(
    BodockModuleManager manager,
  ) =>
      _BodockClassShellState.collectDrawerModulesForManager(manager);

  /// Strips control characters and unsafe quotes from native file-picker titles
  /// before passing them to PowerShell/AppleScript/Zenity subprocesses.
  @visibleForTesting
  static String sanitizeNativePickerTitle(String rawTitle) {
    final cleaned = rawTitle
        .replaceAll(RegExp(r'[\r\n\x00-\x1F]+'), ' ')
        .replaceAll("'", '')
        .replaceAll('"', '')
        .replaceAll('`', '')
        .replaceAll(r'$', '')
        .replaceAll(r'\', '')
        .trim();
    return cleaned.isEmpty ? '이미지 선택' : cleaned;
  }

  /// Builds `(executable, args)` for the platform's native image picker.
  @visibleForTesting
  static (String, List<String>)? buildNativeImagePickerCommand({
    required String operatingSystem,
    required String dialogTitle,
  }) {
    final safeTitle = sanitizeNativePickerTitle(dialogTitle);
    switch (operatingSystem) {
      case 'windows':
        return (
          'powershell',
          [
            '-NoProfile',
            '-NonInteractive',
            '-STA',
            '-Command',
            'Add-Type -AssemblyName System.Windows.Forms; '
                '\$d = New-Object System.Windows.Forms.OpenFileDialog; '
                "\$d.Filter = 'Image Files (*.png;*.jpg;*.jpeg;*.webp;*.bmp)|*.png;*.jpg;*.jpeg;*.webp;*.bmp|All Files (*.*)|*.*'; "
                "\$d.Title = '$safeTitle'; "
                'if (\$d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\$d.FileName) }',
          ],
        );
      case 'macos':
        return (
          'osascript',
          [
            '-e',
            'POSIX path of (choose file of type {"public.image"} with prompt "$safeTitle")',
          ],
        );
      case 'linux':
        return (
          'zenity',
          [
            '--file-selection',
            '--title=$safeTitle',
            '--file-filter=Image Files | *.png *.jpg *.jpeg *.webp *.bmp',
          ],
        );
      default:
        return null;
    }
  }

  /// Runs a native file-picker command with a bounded [timeout] and kills the
  /// subprocess with [ProcessSignal.sigkill] if it hangs past the deadline.
  @visibleForTesting
  static Future<String?> runNativeImagePickerCommand({
    required String executable,
    required List<String> arguments,
    Duration timeout = const Duration(minutes: 2),
    Future<Process> Function(String executable, List<String> arguments)?
        processStarter,
  }) async {
    final starter = processStarter ?? Process.start;
    final proc = await starter(executable, arguments);
    final stdoutFuture = proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final stderrFuture = proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    try {
      final exitCode = await proc.exitCode.timeout(timeout);
      final out = await stdoutFuture.timeout(
        const Duration(seconds: 2),
        onTimeout: () => '',
      );
      unawaited(stderrFuture.catchError((_) => ''));
      if (exitCode == 0) {
        final trimmed = out.trim();
        return trimmed.isEmpty ? null : trimmed;
      }
      return null;
    } on TimeoutException {
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (e) {
        debugPrint('[Class] native image picker sigkill failed: ${BodockErrorSanitizer.sanitize(e)}');
      }
      unawaited(stdoutFuture.catchError((_) => ''));
      unawaited(stderrFuture.catchError((_) => ''));
      return null;
    }
  }

  @override
  State<BodockClassShell> createState() => _BodockClassShellState();
}

class _BodockClassShellState extends State<BodockClassShell>
    with WidgetsBindingObserver {
  static const MethodChannel _windowOverlayChannel =
      MethodChannel('com.bodock/window_overlay');
  static const String _prefWinAutoStartConfigured =
      'bodock_win_boot_autostart_configured_v1';
  static const String _prefWinAutoStartEnabled =
      'bodock_win_boot_autostart_enabled_v1';

  late final BodockModuleManager _manager;
  BuildContext? _hostContext;
  BuildContext get _launchContext =>
      (_hostContext != null && _hostContext!.mounted) ? _hostContext! : context;

  final BodockFloatingWindowController _floatingController =
      BodockFloatingWindowController();
  final FocusNode _shellFocusNode = FocusNode(debugLabel: 'bodock_shell_focus');
  bool _isAllAppsOpen = false;
  int _lastOpenSubWindowCount = 0;
  final BodockSleepScheduler _sleepScheduler = BodockSleepScheduler();
  final BodockCustomizationService _customization =
      BodockCustomizationService();
  final PlatformLauncherService _launcherService = PlatformLauncherService();
  WallpaperAdaptiveStyle _wallpaperStyle = WallpaperAdaptiveStyle.darkDefault;
  String? _remoteDefaultWallpaperPath;
  bool _ready = false;
  bool _initialDeepLinkConsumed = false;
  final BodockDeepLinkDeduplicator _deepLinkDeduplicator = BodockDeepLinkDeduplicator();
  bool _webPopupFullscreen = false;
  bool _bootAutoStart = false;
  bool _teacherQuickBarCollapsed = false;
  BodockSpecialRoomType _specialRoomType =
      BodockSpecialRoomType.regularClassroom;
  String _specialRoomName = '';
  String _specialRoomTeacherAbbr = '';
  bool _specialRoomDashboardCollapsed = false;
  String? _specialRoomNotice;
  bool _specialRoomNoticeDismissed = false;
  bool _loadingSpecialRoomNotice = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _manager = BodockModuleManager(
      syscalls: BodockSyscalls(onOpenModule: _openModuleById),
      initialUserRole: BodockModuleManager.resolveInitialRole(),
    );
    _manager.addListener(_onManagerChanged);
    BodockNativeWindowLauncher.openModuleIds.addListener(_onSubWindowsChanged);
    _bindWindowOverlayChannel();
    _loadCustomizationAndWallpaperStyle();
    _initPlatformPreferences();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      unawaited(BodockDeepLinkService.registerWindowsProtocols());
    }
    _manager.syscalls.onOpenDeepLink = _relayDeepLink;
    unawaited(_loadSpecialRoomSettings());
    unawaited(_sleepScheduler.loadPreferences().then((_) {
      if (mounted) _sleepScheduler.start();
    }));
    // Do not show stale v1.0.0 kernel update banner on startup; users can check manually in Settings.
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    BodockNativeWindowLauncher.openModuleIds
        .removeListener(_onSubWindowsChanged);
    _manager.removeListener(_onManagerChanged);
    _manager.stopClassroomAlertPolling();
    _manager.stopClassTasksSync();
    _manager.dispose();
    _floatingController.dispose();
    _shellFocusNode.dispose();
    _sleepScheduler.dispose();
    _customization.dispose();
    super.dispose();
  }

  Future<bool> _relayDeepLink(String rawUrl, {String? fallbackUrl}) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (!BodockUrlPolicy.isDeepLinkUrl(trimmed)) return false;
    if (!_deepLinkDeduplicator.shouldAccept(trimmed)) return true;
    final route = BodockDeepLinkService.parse(trimmed);
    if (route == null) return false;
    final targetModule = BodockDeepLinkService.resolveTargetModule(
      route,
      userRole: _manager.userRole,
    );
    if (targetModule == null || targetModule.isEmpty) return false;
    if (!mounted) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openModuleById(targetModule, route.queryParameters);
    });
    return true;
  }

  void _consumeInitialDeepLinkIfNeeded() {
    if (_initialDeepLinkConsumed) return;
    _initialDeepLinkConsumed = true;
    final raw = widget.initialDeepLink?.trim();
    if (raw == null || raw.isEmpty) return;
    unawaited(_relayDeepLink(raw));
  }

  void _onSubWindowsChanged() {
    final nextCount = BodockNativeWindowLauncher.openModuleIds.value.length;
    final closedAny = nextCount < _lastOpenSubWindowCount;
    _lastOpenSubWindowCount = nextCount;
    if (closedAny) {
      unawaited(_manager.reloadMemoStorageAndNotify());
    }
    if (closedAny && nextCount == 0) {
      _restoreShellFocus();
    }
  }

  void _restoreShellFocus() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      if (!_shellFocusNode.hasFocus) {
        _shellFocusNode.requestFocus();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _floatingController.closeAll();
      if (mounted) {
        Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      if (_ready) {
        unawaited(_manager.reloadMemoStorageAndNotify());
      }
      if (_ready &&
          (_manager.userRole == 'class' || _manager.userRole == 'teacher')) {
        // BDK-R57C-03: teacher devices also write class messages / meal calls
        // to RTDB, so keep a hidden classroom idToken fresh on resume too.
        unawaited(_manager.ensureClassroomAuthIdToken());
      }
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.linux)) {
        if (defaultTargetPlatform == TargetPlatform.windows) {
          unawaited(BodockNativeWindowLauncher.restoreHomeFocus());
        }
        _restoreShellFocus();
      }
    }
  }

  void _onManagerChanged() {
    _bindWindowOverlayChannel();
    if (!mounted) return;
    setState(() {});
  }

  void _bindWindowOverlayChannel() {
    final bridge = _manager.evcRuntime?.bridge;
    if (bridge != null && bridge.onWindowOverlay == null) {
      bridge.onWindowOverlay = _handleWindowOverlay;
    }
  }

  Future<Map<String, dynamic>> _handleWindowOverlay(
    Map<String, dynamic> config,
  ) async {
    final enabled = config['enabled'] == true;
    final passThrough = config['passThrough'] == true;
    final mode = !enabled ? 0 : (passThrough ? 2 : 1);
    if (!kIsWeb && (Platform.isWindows || Platform.isMacOS)) {
      try {
        await _windowOverlayChannel.invokeMethod<void>('setOverlayMode', mode);
        await _windowOverlayChannel.invokeMethod<void>(
          'setWebviewClickThrough',
          enabled && passThrough,
        );
      } on MissingPluginException {
        // Channel unavailable in headless tests or unsupported runners.
      } on PlatformException catch (e) {
        return {'ok': false, 'mode': mode, 'error': e.message, ...config};
      }
    }
    return {'ok': true, 'mode': mode, ...config};
  }

  void _syncClassroomAlertPolling({String? fcmToken, String? firebaseApiKey}) {
    if (_ready && _manager.userRole == 'class') {
      // Acquire or refresh hidden classroom Firebase Auth token on all platforms
      // (including Windows desktop without FCM) before/alongside RTDB polling.
      unawaited(
        _manager.ensureClassroomAuthIdToken(firebaseApiKey: firebaseApiKey),
      );
      _manager.startClassroomAlertPolling();
      if (_isSpecialRoomActive) {
        unawaited(_loadSpecialRoomNotice());
      }
      final isWindows =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
      if (BodockClassroomIdentity.supportsNativeFcm(
        isWeb: kIsWeb,
        isWindows: isWindows,
      )) {
        unawaited(
          _manager.registerClassroomFcmTokenIfAvailable(
            fcmToken: fcmToken,
            platform: kIsWeb ? 'web' : defaultTargetPlatform.name,
            firebaseApiKey: firebaseApiKey,
          ),
        );
      }
    } else {
      _manager.stopClassroomAlertPolling();
      if (_ready &&
          _manager.userRole == 'teacher' &&
          _manager.schoolId.trim().isNotEmpty) {
        // BDK-R57C-03: teacher-role devices never pre-acquired the hidden
        // classroom Firebase Auth idToken, so MsgDock/MealCallDock writes
        // went out unauthenticated and hit HTTP 401 on RTDB writes.
        unawaited(
          _manager.ensureClassroomAuthIdToken(firebaseApiKey: firebaseApiKey),
        );
      }
    }
    if (_ready && _manager.isClassTasksSyncConfigured) {
      _manager.startClassTasksSync();
    } else {
      _manager.stopClassTasksSync();
    }
  }

  /// Effective wallpaper precedence:
  /// 1) User's explicitly selected local custom photo (if non-empty & exists)
  /// 2) GitHub-synced default wallpaper (if non-empty & exists)
  /// 3) Built-in Material You tonal preset (`null`)
  String? get _effectiveWallpaperPath {
    final custom = _customization.customWallpaperPath;
    if (_customization.fileExists(custom)) {
      return custom!.trim();
    }
    final remote = _remoteDefaultWallpaperPath;
    if (_customization.fileExists(remote)) {
      return remote!.trim();
    }
    return null;
  }

  Future<void> _loadCustomizationAndWallpaperStyle() async {
    final results = await Future.wait<Object?>(<Future<Object?>>[
      _customization.load(),
      RemoteWallpaperService.instance.getCachedDefaultWallpaperPath(),
    ]);
    final cachedRemote = results[1] as String?;
    if (mounted && cachedRemote != null && cachedRemote.isNotEmpty) {
      setState(() {
        _remoteDefaultWallpaperPath = cachedRemote;
      });
    }
    await _refreshWallpaperStyle(_effectiveWallpaperPath);
    unawaited(_syncRemoteDefaultWallpaper());
  }

  Future<void> _syncRemoteDefaultWallpaper() async {
    final syncedPath =
        await RemoteWallpaperService.instance.syncDefaultWallpaper();
    if (!mounted || syncedPath == null || syncedPath.isEmpty) return;
    setState(() {
      _remoteDefaultWallpaperPath = syncedPath;
    });
    if (!_customization.fileExists(_customization.customWallpaperPath)) {
      await _refreshWallpaperStyle(syncedPath);
    }
  }

  Future<void> _refreshWallpaperStyle(String? imagePath) async {
    final analyzed = await WallpaperLuminanceService.analyzeFile(imagePath);
    if (!mounted) return;
    setState(() {
      _wallpaperStyle = analyzed;
    });
  }

  bool get _isSpecialRoomActive =>
      _specialRoomType != BodockSpecialRoomType.regularClassroom;

  String get _specialRoomDisplayName {
    final trimmed = _specialRoomName.trim();
    return trimmed.isNotEmpty ? trimmed : _specialRoomType.label;
  }

  Future<void> _loadSpecialRoomSettings() async {
    final loaded = await BodockSpecialRoomService.loadSettings();
    if (!mounted) return;
    setState(() {
      _specialRoomType = loaded.type;
      _specialRoomName = loaded.roomName;
      _specialRoomTeacherAbbr = loaded.teacherAbbr;
    });
    if (loaded.type != BodockSpecialRoomType.regularClassroom) {
      unawaited(_loadSpecialRoomNotice());
    }
  }

  String? _extractNoticeText(dynamic raw) {
    if (raw == null) return null;
    if (raw is String) {
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (raw is Map) {
      final title = (raw['title'] ?? '').toString().trim();
      final body =
          (raw['body'] ?? raw['message'] ?? raw['text'] ?? raw['content'] ?? '')
              .toString()
              .trim();
      if (title.isNotEmpty && body.isNotEmpty) return '$title — $body';
      if (body.isNotEmpty) return body;
      if (title.isNotEmpty) return title;
      return null;
    }
    if (raw is List && raw.isNotEmpty) {
      return _extractNoticeText(raw.last);
    }
    final fallback = raw.toString().trim();
    return fallback.isEmpty ? null : fallback;
  }

  Future<void> _loadSpecialRoomNotice({bool refreshTimetable = false}) async {
    if (_loadingSpecialRoomNotice) return;
    if (mounted) {
      setState(() {
        _loadingSpecialRoomNotice = true;
        if (refreshTimetable) {
          _specialRoomNoticeDismissed = false;
        }
      });
    }
    try {
      if (refreshTimetable) {
        unawaited(_manager.refreshSchoolWidgets());
      }
      final roomKey = _specialRoomDisplayName;
      final candidateKeys = <String>[
        'special_room_notice',
        if (roomKey.isNotEmpty) 'room_notice_$roomKey',
        'special_room_alert',
        'notice',
      ];
      String? resolved;
      for (final key in candidateKeys) {
        try {
          final raw = await _manager.syscalls.kvGet('sys-school', key);
          final text = _extractNoticeText(raw);
          if (text != null && text.isNotEmpty) {
            resolved = text;
            break;
          }
        } catch (e) {
          // Ignore individual KV lookup errors.
          debugPrint(
            '[BodockClassShell] special room notice KV lookup($key) failed: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _specialRoomNotice = resolved;
        if (resolved != null) {
          _specialRoomNoticeDismissed = false;
        }
      });
    } finally {
      if (mounted) {
        setState(() => _loadingSpecialRoomNotice = false);
      }
    }
  }

  int _currentSchoolPeriod() {
    final now = DateTime.now();
    final mins = now.hour * 60 + now.minute;
    if (mins < 9 * 60 + 45) return 1;
    if (mins < 10 * 60 + 40) return 2;
    if (mins < 11 * 60 + 35) return 3;
    if (mins < 12 * 60 + 30) return 4;
    if (mins < 14 * 60 + 15) return 5;
    if (mins < 15 * 60 + 10) return 6;
    return 7;
  }

  List<dynamic> _todayTimetablePeriods() {
    final tt = _manager.cachedTodayTimetable;
    if (tt == null) return const [];
    if (tt['periods'] is List) return tt['periods'] as List;
    if (tt['items'] is List) return tt['items'] as List;
    return const [];
  }

  String _formatSpecialRoomPeriodLabel(dynamic row) {
    if (row is Map) {
      final classLabel =
          (row['className'] ?? row['classLabel'] ?? row['roomClass'] ?? '')
              .toString()
              .trim();
      final subject =
          (row['subject'] ?? row['ITRT_CNTNT'] ?? '').toString().trim();
      final teacher = (row['teacher'] ?? '').toString().trim();
      final parts = <String>[
        if (classLabel.isNotEmpty) classLabel,
        if (subject.isNotEmpty) subject,
        if (teacher.isNotEmpty) '($teacher)',
      ];
      return parts.join(' · ');
    }
    return row?.toString().trim() ?? '';
  }

  Future<void> _openSpecialRoomDialog() async {
    if (!mounted) return;
    final result = await showDialog<
        ({
          bool enabled,
          BodockSpecialRoomType type,
          String roomName,
          String teacherAbbr,
        })>(
      context: context,
      builder: (_) => _SpecialRoomSettingsDialog(
        initialEnabled: _isSpecialRoomActive,
        initialType: _isSpecialRoomActive
            ? _specialRoomType
            : BodockSpecialRoomType.reservableSpecialRoom,
        initialRoomName: _specialRoomName,
        initialTeacherAbbr: _specialRoomTeacherAbbr,
      ),
    );
    if (result == null || !mounted) return;
    final enabled = result.enabled;
    final nextType =
        enabled ? result.type : BodockSpecialRoomType.regularClassroom;
    final nextName = enabled ? result.roomName : '';
    final nextAbbr = enabled ? result.teacherAbbr : '';
    await BodockSpecialRoomService.saveSettings(
      type: nextType,
      roomName: nextName,
      teacherAbbr: nextAbbr,
    );
    if (!mounted) return;
    setState(() {
      _specialRoomType = nextType;
      _specialRoomName = nextName;
      _specialRoomTeacherAbbr = nextAbbr;
      _specialRoomDashboardCollapsed = false;
      _specialRoomNoticeDismissed = false;
    });
    if (enabled) {
      unawaited(_loadSpecialRoomNotice(refreshTimetable: true));
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enabled
              ? '특별실 모드가 적용되었습니다 (특별실 · $_specialRoomDisplayName).'
              : '일반 교실 모드로 전환되었습니다.',
        ),
      ),
    );
  }

  Future<void> _initPlatformPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      var autoStart = false;
      if (!kIsWeb && Platform.isWindows) {
        final configured = prefs.getBool(_prefWinAutoStartConfigured) ?? false;
        if (!configured) {
          await WindowsDesktopShellService.setBootAutoStart(true);
          await prefs.setBool(_prefWinAutoStartConfigured, true);
          await prefs.setBool(_prefWinAutoStartEnabled, true);
          autoStart = true;
        } else {
          autoStart = prefs.getBool(_prefWinAutoStartEnabled) ?? true;
          await WindowsDesktopShellService.migrateLegacyAutoStart(
            desiredEnabled: autoStart,
          );
        }
      }

      if (!mounted) return;
      setState(() {
        _bootAutoStart = autoStart;
      });
    } catch (e) {
      // Ignore preference load failures in headless tests.
      debugPrint(
        '[BodockClassShell] boot auto-start preference load failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
  }

  Future<void> _checkKernelUpdate({bool silent = false}) async {
    final info = await BodockKernelUpdateService.checkForUpdate(
      edition: 'launcher',
    );
    if (!mounted) return;
    if (info == null) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '최신 Bodock 커널(v${BodockKernelUpdateService.currentVersion})을 사용 중입니다.',
            ),
          ),
        );
      }
      return;
    }
    if (silent) {
      // Non-blocking dismissible banner on first run instead of blocking modal dialog.
      ScaffoldMessenger.maybeOf(context)?.showMaterialBanner(
        MaterialBanner(
          backgroundColor: const Color(0xFF1E293B),
          content: Text(
            'Bodock 커널 업데이트 (v${info.latestVersion})가 있습니다.',
            style: const TextStyle(color: Colors.white),
          ),
          actions: [
            TextButton(
              onPressed: () {
                ScaffoldMessenger.maybeOf(context)?.hideCurrentMaterialBanner();
                _checkKernelUpdate(silent: false);
              },
              child: const Text('업데이트'),
            ),
            TextButton(
              onPressed: () =>
                  ScaffoldMessenger.maybeOf(context)?.hideCurrentMaterialBanner(),
              child: const Text('닫기'),
            ),
          ],
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        bool downloading = false;
        double progress = 0;
        String statusText = info.releaseNotes;
        return StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            title: Text('Bodock 커널 업데이트 (v${info.latestVersion})'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(statusText),
                if (downloading) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: progress > 0 ? progress : null),
                  const SizedBox(height: 6),
                  Text(
                    progress > 0
                        ? '다운로드 중 ${(progress * 100).round()}%...'
                        : '업데이트 패키지 준비 중...',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF22D3EE)),
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  SelectableText(
                    '다운로드: ${info.downloadUrl}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF22D3EE)),
                  ),
                ],
                ],
              ),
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
                        final ok =
                            await BodockKernelUpdateService.downloadAndInstall(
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
        );
      },
    );
  }

  Future<void> _openModuleById(
    String moduleId,
    Map<String, dynamic> params,
  ) async {
    if (!mounted) return;
    await BodockModuleLauncher.openById(
      _launchContext,
      _manager,
      moduleId,
      params: params,
      onOpenStore: _openStore,
    );
    if (mounted && BodockNativeWindowLauncher.openModuleIds.value.isEmpty) {
      _restoreShellFocus();
    }
  }

  Future<void> _openModule(
    BodockModuleManifest module, {
    Map<String, dynamic> params = const {},
  }) async {
    if (!mounted) return;
    final normalizedId = BodockModuleLauncher.normalizeModuleId(module.id);
    try {
      await BodockModuleLauncher.openById(
        _launchContext,
        _manager,
        normalizedId,
        params: params,
        onOpenStore: _openStore,
        fallbackModule: module,
      );
    } catch (e, st) {
      final safeErr = BodockErrorSanitizer.sanitize(e);
      debugPrint(
        '[BodockClassShell] Failed to open module "$normalizedId": $safeErr\n${BodockErrorSanitizer.sanitize(st)}',
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(_launchContext)?.showSnackBar(
          SnackBar(
            content: Text('모듈($normalizedId)을 열지 못했습니다: $safeErr'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  bool _storeDialogOpen = false;

  void _openStore() {
    if (!mounted || _storeDialogOpen) return;
    _storeDialogOpen = true;
    showDialog<void>(
      context: _launchContext,
      barrierDismissible: true,
      barrierColor: Colors.black54,
      builder: (storeCtx) {
        final size = MediaQuery.sizeOf(storeCtx);
        final dialogW = (size.width * 0.92).clamp(320.0, 1240.0);
        final dialogH = (size.height * 0.88).clamp(420.0, 820.0);
        void handleStoreEscape() {
          if (BodockModalOverlayRegistry.instance.isEscapeBlocked) return;
          final route = ModalRoute.of(storeCtx);
          if (route != null && !route.isCurrent) return;
          Navigator.of(storeCtx).maybePop();
        }
        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): handleStoreEscape,
          },
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                handleStoreEscape();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Dialog(
              backgroundColor: Colors.transparent,
              insetPadding: const EdgeInsets.all(16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  width: dialogW,
                  height: dialogH,
                  child: Scaffold(
                    backgroundColor: BodockSurfaceTokens.bg,
                    body: Column(
                      children: [
                        if (!kIsWeb)
                          BodockCustomTitleBar(
                            title: 'Bodock 스토어',
                            leading: const BodockPluginLogo(
                              moduleId: 'sys-store',
                              size: 20,
                            ),
                            showMaximize: false,
                            onClose: () => Navigator.of(storeCtx).maybePop(),
                          ),
                        Expanded(
                          child: BodockStoreView(
                            manager: _manager,
                            onClose: () => Navigator.of(storeCtx).maybePop(),
                            onOpenModule: (mod) {
                              // R36: Launch target module before closing Store so a failed/unmapped
                              // module (e.g. team-scoreboard) never vanishes Store to reveal NoiseDock.
                              final canonicalId = BodockModuleIds.canonicalize(mod.id);
                              final resolved = _manager.installedModules
                                  .where((m) =>
                                      BodockModuleIds.canonicalize(m.id) ==
                                      canonicalId)
                                  .firstOrNull ??
                                  mod;
                              _openModule(resolved);
                              if (storeCtx.mounted) {
                                Navigator.of(storeCtx).maybePop();
                              }
                            },
                            onModuleInstalled: (_) async {
                              if (mounted) setState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ).whenComplete(() {
      _storeDialogOpen = false;
      if (mounted) _restoreShellFocus();
    });
  }

  Future<Map<String, dynamic>> _loadSchoolProfileMap() async {
    try {
      if (_manager.syscalls.hasService('sys-school')) {
        final existing =
            await _manager.syscalls.ipcCall('sys-school', 'getProfile', {});
        if (existing is Map) {
          return Map<String, dynamic>.from(existing);
        }
      }
    } catch (e) {
      // Fall back to empty map.
      debugPrint(
        '[BodockClassShell] school profile load failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
    }
    return <String, dynamic>{};
  }

  Future<void> _openSchoolProfileDialog() async {
    final map = await _loadSchoolProfileMap();
    if (!mounted) return;
    final result = await showDialog<
        ({
          String schoolName,
          String schoolCode,
          int grade,
          int classNo,
        })>(
      context: context,
      builder: (_) => _SchoolProfileSettingsDialog(
        initialSchoolName: (map['schoolName'] ?? '').toString(),
        initialSchoolCode: (map['schoolCode'] ?? '').toString(),
        initialGrade: (map['grade'] ?? '1').toString(),
        initialClassNo: (map['classNo'] ?? '1').toString(),
      ),
    );
    if (result == null || !mounted) return;
    if (!_manager.syscalls.hasService('sys-school')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('학교 연동 서비스(sys-school)를 사용할 수 없습니다.'),
        ),
      );
      return;
    }
    try {
      await _manager.syscalls.ipcCall('sys-school', 'setProfile', {
        'schoolName': result.schoolName,
        'schoolCode': result.schoolCode,
        'grade': result.grade,
        'classNo': result.classNo,
      });
      if (mounted) {
        _syncClassroomAlertPolling();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('학교 · 학급 설정이 저장되었습니다.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('학교 · 학급 설정 저장 중 오류가 발생했습니다. 잠시 후 다시 시도해 주세요.')),
        );
      }
    }
  }

  Future<String?> _pickImagePathNativeOrDialog({
    required String dialogTitle,
    String? initialPath,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      return _launcherService.pickWallpaperImage();
    } else if (!kIsWeb) {
      final cmd = BodockClassShell.buildNativeImagePickerCommand(
        operatingSystem: Platform.operatingSystem,
        dialogTitle: dialogTitle,
      );
      if (cmd != null) {
        try {
          final picked = await BodockClassShell.runNativeImagePickerCommand(
            executable: cmd.$1,
            arguments: cmd.$2,
          );
          if (picked != null) return picked;
          if (Platform.isMacOS || Platform.isLinux) return null;
        } catch (e) {
          // Fall back to path input dialog below.
          debugPrint(
            '[BodockClassShell] native image picker failed: ${BodockErrorSanitizer.sanitize(e)}',
          );
        }
      }
    }

    if (!mounted) return null;
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _ImagePathInputDialog(
        dialogTitle: dialogTitle,
        initialPath: initialPath ?? '',
      ),
    );
    if (picked == null || picked.trim().isEmpty) return null;
    return picked.trim();
  }

  Future<void> _openChangeWallpaperPicker() async {
    final picked = await _pickImagePathNativeOrDialog(
      dialogTitle: '배경화면 사진 선택',
      initialPath: _customization.customWallpaperPath,
    );
    if (picked == null || picked.isEmpty) return;
    await _customization.setCustomWallpaperPath(picked);
    await _refreshWallpaperStyle(picked);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('배경화면 사진이 변경되었습니다.')),
    );
  }

  Future<void> _restoreDefaultWallpaper() async {
    await _customization.setCustomWallpaperPath(null);
    await _refreshWallpaperStyle(_effectiveWallpaperPath);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('기본 배경화면으로 복원되었습니다.')),
    );
  }

  Future<void> _openCustomPhotoWidgetDialog() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final paths = _customization.photoWidgetPaths;
          return AlertDialog(
            backgroundColor: BodockColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: BodockColors.cyan.withValues(alpha: 0.22),
              ),
            ),
            title: const Row(
              children: [
                Icon(Icons.photo_library_rounded, color: BodockColors.cyan),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '홈 화면 사진 위젯 관리',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  if (paths.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        '등록된 사진 위젯이 없습니다. 아래 버튼으로 사진을 추가해 보세요.',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 260),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: paths.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (_, index) {
                          final path = paths[index];
                          final fileName = path.split(RegExp(r'[/\\]')).last;
                          final exists = _customization.fileExists(path);
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                            child: Row(
                              children: [
                                if (exists)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(
                                      File(path),
                                      width: 40,
                                      height: 32,
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                else
                                  const Icon(
                                    Icons.broken_image_outlined,
                                    size: 28,
                                    color: Color(0xFF94A3B8),
                                  ),
                                const SizedBox(width: 10),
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
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        exists ? path : '파일을 찾을 수 없음',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF94A3B8),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: '사진 위젯 삭제',
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Color(0xFFF87171),
                                    size: 20,
                                  ),
                                  onPressed: () async {
                                    await _customization
                                        .removePhotoWidget(index);
                                    if (ctx.mounted) setDlgState(() {});
                                  },
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('닫기'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  final picked = await _pickImagePathNativeOrDialog(
                    dialogTitle: '홈 화면 사진 위젯 이미지 선택',
                  );
                  if (picked != null && picked.isNotEmpty) {
                    await _customization.addPhotoWidget(picked);
                    if (ctx.mounted) setDlgState(() {});
                  }
                },
                icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
                label: const Text('사진 추가'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<bool> _confirmResetOobe() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BodockColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: const Color(0xFFF87171).withValues(alpha: 0.4),
          ),
        ),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFFBBF24)),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                '초기 설정(OOBE) 재실행',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: const Text(
          '현재 역할·학교 연동 및 교사 계정 연결 상태가 초기화되고 초기 설정 화면으로 돌아갑니다.\n정말 진행하시겠습니까?',
          style: TextStyle(height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('초기화 후 재설정'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _openQuickModuleSearchDialog() async {
    if (!mounted) return;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '모듈 빠른 검색 닫기',
      barrierColor: Colors.black.withValues(alpha: 0.58),
      transitionDuration:
          bodockMotionDuration(context, const Duration(milliseconds: 160)),
      pageBuilder: (dialogCtx, _, _) => _QuickModuleSearchDialog(
        manager: _manager,
        entriesBuilder: _buildQuickLauncherEntries,
        onLaunchEntry: (entry) {
          Navigator.pop(dialogCtx);
          if (entry.moduleId == 'sys-store') {
            _openStore();
          } else {
            _openModuleById(entry.moduleId, const {});
          }
        },
        onClose: () => Navigator.pop(dialogCtx),
      ),
    );
  }

  Widget _buildSettingsCategoryHeader(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6, left: 4),
      child: Row(
        children: [
          Icon(icon, size: 15, color: BodockColors.cyan),
          const SizedBox(width: 6),
          Text(
            title,
            style: const TextStyle(
              color: BodockColors.cyan,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsSectionCard(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 52,
                color: Colors.white.withValues(alpha: 0.07),
              ),
            children[i],
          ],
        ],
      ),
    );
  }

  Future<void> _openBackupExportDialog() async {
    final snap = await BodockBackupExportService.buildSnapshot(
      appLabel: 'Bodock',
    );
    if (!mounted) return;
    var format = 'json';
    String? feedback;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setModalState) {
          final activeContent = format == 'csv' ? snap.csvText : snap.jsonText;
          return AlertDialog(
            backgroundColor: const Color(0xFF141824),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
            ),
            title: const Text(
              '데이터 백업 · 내보내기 (JSON / CSV)',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 560,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '총 ${snap.totalItems}건의 로컬 데이터를 내보냅니다. (인증 토큰·비밀번호 자동 제외)',
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 12.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('JSON'),
                        selected: format == 'json',
                        onSelected: (_) =>
                            setModalState(() => format = 'json'),
                      ),
                      ChoiceChip(
                        label: const Text('CSV (엑셀 호환)'),
                        selected: format == 'csv',
                        onSelected: (_) =>
                            setModalState(() => format = 'csv'),
                      ),
                    ],
                  ),
                  if (feedback != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      feedback!,
                      style: const TextStyle(
                        color: Color(0xFF34D399),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Container(
                    height: 240,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0B0E17),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        activeContent,
                        style: const TextStyle(
                          color: Color(0xFFE2E8F0),
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('닫기'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: activeContent));
                  if (!dialogCtx.mounted) return;
                  setModalState(() {
                    feedback = '${format.toUpperCase()} 백업을 클립보드에 복사했습니다.';
                  });
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('복사'),
              ),
              if (BodockBackupExportService.supportsDirectFileSave)
                FilledButton.icon(
                  onPressed: () async {
                    final filename = BodockBackupExportService.buildFilename(
                      extension: format,
                    );
                    final saved =
                        await BodockBackupExportService.saveToLocalFile(
                      filename: filename,
                      content: activeContent,
                    );
                    if (!dialogCtx.mounted) return;
                    setModalState(() {
                      feedback = saved != null
                          ? '파일로 저장되었습니다: $saved'
                          : '파일 저장을 지원하지 않는 환경입니다. 복사 기능을 이용해 주세요.';
                    });
                  },
                  icon: const Icon(Icons.save_alt_rounded, size: 16),
                  label: const Text('파일 저장'),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openBodockSettings() async {
    final isWindows = !kIsWeb && Platform.isWindows;
    final isAndroid = !kIsWeb && Platform.isAndroid;

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Bodock 설정 닫기',
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: bodockMotionDuration(context, const Duration(milliseconds: 180)),
      pageBuilder: (ctx, _, _) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final currentWallpaper = _customization.customWallpaperPath;
          final wallpaperSubtitle =
              currentWallpaper != null && currentWallpaper.isNotEmpty
                  ? '현재: ${currentWallpaper.split(RegExp(r'[/\\]')).last}'
                  : (_customization.fileExists(_remoteDefaultWallpaperPath)
                      ? '기본 배경화면 적용 중 (GitHub 자동 동기화)'
                      : '내 기기의 원하는 사진으로 자유롭게 배경화면 변경');
          final isSignedIn = _manager.isTeacherSignedIn;
          final teacherEmail = _manager.teacherEmail;
          final roleSummary =
              '${BodockModuleManager.roleLabel(_manager.userRole)}'
              '${_manager.schoolId.isNotEmpty ? ' · ${_manager.schoolId}' : ' · 학교 ID 미설정'}';

          return SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: 540, maxHeight: 680),
                  child: Material(
                    type: MaterialType.transparency,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: Container(
                          decoration: BoxDecoration(
                            color: BodockColors.surface.withValues(alpha: 0.95),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: BodockColors.cyan.withValues(alpha: 0.28),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.5),
                                blurRadius: 36,
                                offset: const Offset(0, 18),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  12,
                                  16,
                                  10,
                                ),
                                child: Row(
                                  children: [
                                    IconButton(
                                      key: const Key(
                                        'bodock_settings_back_button',
                                      ),
                                      tooltip: '뒤로가기',
                                      icon: const Icon(
                                        Icons.arrow_back_rounded,
                                        color: BodockColors.cyan,
                                      ),
                                      onPressed: () => Navigator.pop(ctx),
                                    ),
                                    const SizedBox(width: 4),
                                    const Expanded(
                                      child: Text(
                                        'Bodock 설정',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: BodockColors.cyan
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        'v${BodockKernelUpdateService.currentVersion}',
                                        style: const TextStyle(
                                          color: BodockColors.cyan,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Divider(
                                height: 1,
                                color: Colors.white.withValues(alpha: 0.1),
                              ),
                              Flexible(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    4,
                                    16,
                                    16,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      // 1. 계정 · 역할
                                      _buildSettingsCategoryHeader(
                                        '계정 · 역할',
                                        Icons.verified_user_rounded,
                                      ),
                                      _buildSettingsSectionCard([
                                        ListTile(
                                          onTap: () async {
                                            final messenger = ScaffoldMessenger.maybeOf(context);
                                            if (kIsWeb) {
                                              final loginUrl = BodockDomains.loginPortalBaseUrl;
                                              messenger?.showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                    '웹 환경에서는 ${Uri.parse(loginUrl).host}에서 로그인해 주세요.',
                                                  ),
                                                  action: SnackBarAction(
                                                    label: '열기',
                                                    onPressed: () {
                                                      bodockWebOpenExternalUrl(loginUrl);
                                                    },
                                                  ),
                                                ),
                                              );
                                              return;
                                            }
                                            try {
                                              await _manager.startTeacherGoogleLogin(
                                                loginPortalBaseUrl: BodockDomains.loginPortalBaseUrl,
                                              );
                                              if (mounted) {
                                                setState(() {});
                                              }
                                            } catch (e) {
                                              messenger?.showSnackBar(
                                                const SnackBar(content: Text('Google 로그인 처리 중 오류가 발생했습니다. 팝업 허용 및 네트워크 상태를 확인해 주세요.')),
                                              );
                                            }
                                          },
                                          leading: Icon(
                                            isSignedIn
                                                ? Icons.cloud_done_rounded
                                                : Icons.account_circle_outlined,
                                            color: isSignedIn
                                                ? const Color(0xFF34D399)
                                                : const Color(0xFF94A3B8),
                                          ),
                                          title: const Text(
                                            '교사 Google OAuth 계정',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: Text(
                                            isSignedIn
                                                ? (teacherEmail.isNotEmpty
                                                    ? '연결됨 · $teacherEmail'
                                                    : 'Google 계정 연결됨')
                                                : '미연결 (교사 모드에서 Google 로그인 가능)',
                                            style: const TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          trailing: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: (isSignedIn
                                                      ? const Color(0xFF34D399)
                                                      : const Color(0xFF64748B))
                                                  .withValues(alpha: 0.18),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                            child: Text(
                                              isSignedIn ? '인증됨' : '미연결',
                                              style: TextStyle(
                                                color: isSignedIn
                                                    ? const Color(0xFF34D399)
                                                    : const Color(0xFFCBD5E1),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.swap_horiz_rounded,
                                            color: Color(0xFF38BDF8),
                                          ),
                                          title: const Text(
                                            '교실/교사 모드 전환',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: Text(
                                            '학교·학급 설정을 유지한 채 ${_manager.userRole == 'teacher' ? '교실 모드' : '교사 모드'}로 전환',
                                            style: const TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () async {
                                            final nextRole =
                                                _manager.userRole == 'teacher'
                                                    ? 'class'
                                                    : 'teacher';
                                            await _manager
                                                .switchUserRole(nextRole);
                                            if (ctx.mounted) {
                                              Navigator.of(ctx).pop();
                                            }
                                            if (mounted) {
                                              setState(() {});
                                            }
                                          },
                                        ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.badge_outlined,
                                            color: Color(0xFF22D3EE),
                                          ),
                                          title: const Text(
                                            '역할 · 학교 다시 설정 (OOBE)',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: Text(
                                            '현재: $roleSummary',
                                            style: const TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () async {
                                            final ok =
                                                await _confirmResetOobe();
                                            if (!ok) return;
                                            if (ctx.mounted) {
                                              Navigator.pop(ctx);
                                            }
                                            _manager
                                                .stopClassroomAlertPolling();
                                            await _manager.resetOobe();
                                            if (mounted) {
                                              setState(() => _ready = false);
                                            }
                                          },
                                        ),
                                      ]),

                                      // 2. 학교 · 학급
                                      _buildSettingsCategoryHeader(
                                        '학교 · 학급',
                                        Icons.school_rounded,
                                      ),
                                      _buildSettingsSectionCard([
                                        ListTile(
                                          leading: const Icon(
                                            Icons.school,
                                            color: Color(0xFF818CF8),
                                          ),
                                          title: const Text(
                                            '학교 · 학급 설정 (NEIS · 시간표 · 급식)',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: const Text(
                                            '학교명·학년·반을 저장하여 시간표·급식 위젯과 연동',
                                            style: TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            _openSchoolProfileDialog();
                                          },
                                        ),
                                        ListTile(
                                          key: const Key(
                                            'bodock_settings_special_room_tile',
                                          ),
                                          leading: Icon(
                                            Icons.meeting_room_rounded,
                                            color: _isSpecialRoomActive
                                                ? BodockColors.cyan
                                                : const Color(0xFF94A3B8),
                                          ),
                                          title: const Text(
                                            '특별실 모드 설정',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: Text(
                                            _isSpecialRoomActive
                                                ? '${_specialRoomType.label} · $_specialRoomDisplayName${_specialRoomTeacherAbbr.isNotEmpty ? ' ($_specialRoomTeacherAbbr)' : ''}'
                                                : '일반 교실 (탭하여 특별실 모드 전환 및 방 이름 설정)',
                                            style: const TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          trailing: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: (_isSpecialRoomActive
                                                      ? BodockColors.cyan
                                                      : const Color(0xFF64748B))
                                                  .withValues(alpha: 0.18),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                            child: Text(
                                              _isSpecialRoomActive
                                                  ? '특별실'
                                                  : '일반',
                                              style: TextStyle(
                                                color: _isSpecialRoomActive
                                                    ? BodockColors.cyan
                                                    : const Color(0xFFCBD5E1),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            _openSpecialRoomDialog();
                                          },
                                        ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.storefront,
                                            color: Color(0xFF22D3EE),
                                          ),
                                          title: const Text(
                                            'Bodock 스토어 열기',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: const Text(
                                            '퍼스트·세컨드파티 모듈 설치 및 관리',
                                            style: TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            _openStore();
                                          },
                                        ),
                                      ]),

                                      // 3. 화면 · 개인화
                                      _buildSettingsCategoryHeader(
                                        '화면 · 개인화',
                                        Icons.palette_rounded,
                                      ),
                                      _buildSettingsSectionCard([
                                        ListTile(
                                          leading: const Icon(
                                            Icons.wallpaper_rounded,
                                            color: Color(0xFF38BDF8),
                                          ),
                                          title: const Text(
                                            '배경화면 사진 변경',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: Text(
                                            wallpaperSubtitle,
                                            style: const TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () async {
                                            Navigator.pop(ctx);
                                            await _openChangeWallpaperPicker();
                                          },
                                        ),
                                        if (currentWallpaper != null &&
                                            currentWallpaper.isNotEmpty)
                                          ListTile(
                                            leading: const Icon(
                                              Icons.restore_rounded,
                                              color: Color(0xFF94A3B8),
                                            ),
                                            title: const Text(
                                              '기본 배경화면으로 복원',
                                              style: TextStyle(
                                                  color: Colors.white),
                                            ),
                                            subtitle: const Text(
                                              '사용자 지정 사진을 해제하고 기본 테마로 복귀',
                                              style: TextStyle(
                                                color: Color(0xFF94A3B8),
                                                fontSize: 12.5,
                                              ),
                                            ),
                                            onTap: () async {
                                              Navigator.pop(ctx);
                                              await _restoreDefaultWallpaper();
                                            },
                                          ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.photo_library_rounded,
                                            color: Color(0xFFA78BFA),
                                          ),
                                          title: const Text(
                                            '커스텀 사진 위젯 관리',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: Text(
                                            '등록된 사진 위젯: ${_customization.photoWidgetPaths.length}개',
                                            style: const TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            _openCustomPhotoWidgetDialog();
                                          },
                                        ),
                                      ]),

                                      // 4. 시스템 · 업데이트
                                      _buildSettingsCategoryHeader(
                                        '시스템 · 업데이트',
                                        Icons.tune_rounded,
                                      ),
                                      _buildSettingsSectionCard([
                                        SwitchListTile(
                                          key: const Key('bodock_settings_low_spec_mode_toggle'),
                                          title: const Text(
                                            '저사양 / 성능 모드',
                                            style: TextStyle(color: Colors.white),
                                          ),
                                          subtitle: const Text(
                                            '애니메이션·블러·폴링을 줄여 저사양 기기 성능을 개선합니다. (쪽지·급식호출·수행평가·CloudDock 정상 유지)',
                                            style: TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          value: _manager.lowSpecMode,
                                          onChanged: (v) async {
                                            await _manager.setLowSpecMode(v);
                                            if (mounted) setState(() {});
                                            if (ctx.mounted) {
                                              setDialogState(() {});
                                            }
                                          },
                                        ),
                                        const Divider(color: Color(0x1FFFFFFF), height: 1),
                                        if (isWindows)
                                          SwitchListTile(
                                            title: const Text(
                                              'Windows 부팅 시 바탕화면 장악',
                                              style: TextStyle(
                                                  color: Colors.white),
                                            ),
                                            subtitle: const Text(
                                              '부팅 시 Bodock 자동 실행',
                                              style: TextStyle(
                                                color: Color(0xFF94A3B8),
                                                fontSize: 12.5,
                                              ),
                                            ),
                                            value: _bootAutoStart,
                                            onChanged: (v) async {
                                              await WindowsDesktopShellService
                                                  .setBootAutoStart(v);
                                              final prefs =
                                                  await SharedPreferences
                                                      .getInstance();
                                              await prefs.setBool(
                                                _prefWinAutoStartConfigured,
                                                true,
                                              );
                                              await prefs.setBool(
                                                _prefWinAutoStartEnabled,
                                                v,
                                              );
                                              if (mounted) {
                                                setState(
                                                    () => _bootAutoStart = v);
                                              }
                                              if (ctx.mounted) {
                                                setDialogState(() {});
                                              }
                                            },
                                          ),
                                        if (isAndroid)
                                          ListTile(
                                            leading: const Icon(
                                              Icons.home_rounded,
                                              color: Color(0xFF3B82F6),
                                            ),
                                            title: const Text(
                                              '기본 홈 화면 앱으로 설정',
                                              style: TextStyle(
                                                  color: Colors.white),
                                            ),
                                            subtitle: const Text(
                                              'Android 기본 홈 앱 설정 열기',
                                              style: TextStyle(
                                                color: Color(0xFF94A3B8),
                                                fontSize: 12.5,
                                              ),
                                            ),
                                            onTap: () async {
                                              Navigator.pop(ctx);
                                              await _launcherService
                                                  .openHomeSettings();
                                            },
                                          ),
                                        ListTile(
                                          key: const Key(
                                              'bodock_settings_backup_export_tile'),
                                          leading: const Icon(
                                            Icons.download_for_offline_rounded,
                                            color: Color(0xFF38BDF8),
                                          ),
                                          title: const Text(
                                            '데이터 백업 · 내보내기 (JSON / CSV)',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: const Text(
                                            '학급 설정·루틴 프리셋·할 일·시간표 보강·메모 백업',
                                            style: TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            _openBackupExportDialog();
                                          },
                                        ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.system_update_alt_rounded,
                                            color: Color(0xFF34D399),
                                          ),
                                          title: const Text(
                                            'Bodock 커널 업데이트 확인',
                                            style:
                                                TextStyle(color: Colors.white),
                                          ),
                                          subtitle: const Text(
                                            '현재 버전: v${BodockKernelUpdateService.currentVersion} (b${BodockKernelUpdateService.currentBuildNumber})',
                                            style: TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            _checkKernelUpdate(silent: false);
                                          },
                                        ),
                                      ]),

                                      // 5. 진단 · 텔레메트리
                                      _buildSettingsCategoryHeader(
                                        '진단 · 텔레메트리',
                                        Icons.monitor_heart_outlined,
                                      ),
                                      _buildSettingsSectionCard([
                                        SysFallbackDiagCard(
                                          syscalls: _manager.syscalls,
                                        ),
                                      ]),
                                    ],
                                  ),
                                ),
                              ),
                              Divider(
                                height: 1,
                                color: Colors.white.withValues(alpha: 0.1),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      child: const Text('닫기'),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Collects ALL installed non-service modules (both official `firstmod` for
  /// the active role and ALL third-party `secondmod` / custom modules),
  /// deduplicated purely by `module.id` regardless of version string.
  List<BodockModuleManifest> _collectDrawerModules() =>
      collectDrawerModulesForManager(_manager);

  /// Collects user-visible Bodock drawer modules for [manager], keeping legacy
  /// raw IDs (such as `DriveManager`) hidden while ensuring a CloudDock entry
  /// point always exists even before store modules are updated.
  @visibleForTesting
  static List<BodockModuleManifest> collectDrawerModulesForManager(
    BodockModuleManager manager,
  ) {
    final byId = <String, BodockModuleManifest>{};

    bool isHiddenModule(BodockModuleManifest mod) {
      final canonical = BodockModuleIds.canonicalize(mod.id);
      return mod.isService ||
          mod.id == 'sys-store' ||
          canonical == 'store' ||
          mod.id == 'second-layer' ||
          canonical == 'webview' ||
          mod.id.startsWith('sys-') ||
          BodockModuleManager.isHiddenModuleId(mod.id) ||
          BodockModuleManager.isHiddenModuleId(canonical);
    }

    void putPreferCanonical(BodockModuleManifest mod) {
      final key = BodockModuleIds.canonicalize(mod.id);
      final existing = byId[key];
      if (existing == null || (mod.id == key && existing.id != key)) {
        byId[key] = mod;
      }
    }

    // 1. Core role-appropriate modules first.
    for (final mod in manager.installedAppsForCurrentRole) {
      if (isHiddenModule(mod)) continue;
      putPreferCanonical(mod);
    }

    // 2. Ensure ALL installed non-service modules (including every third-party
    // secondmod / custom module) are included, deduplicated by canonical ID
    // with canonical v3 IDs preferred over legacy `mod-*` / `sys-*` aliases.
    for (final mod in manager.installedModules) {
      if (isHiddenModule(mod)) continue;
      final key = BodockModuleIds.canonicalize(mod.id);
      if (byId.containsKey(key) && mod.id != key) continue;
      if (mod.supportsRole(manager.userRole)) {
        putPreferCanonical(mod);
      }
    }

    // 3. Ensure core first-party UI apps (TimetableDock, MsgDock, CloudDock)
    // are never shadowed out of the drawer by system-tier engines or by
    // hiding legacy raw IDs (e.g. DriveManager on un-updated devices).
    for (final builtInId in const <String>[
      'mod-timetable',
      'mod-msgdock-teacher',
      'mod-cloud',
    ]) {
      final canonical = BodockModuleIds.canonicalize(builtInId);
      if (byId.containsKey(canonical)) continue;
      BodockModuleManifest? candidate = manager.findModuleById(builtInId);
      // If findModuleById matched a hidden legacy alias (e.g. `drive-manager`
      // canonicalizing to `cloud` on an un-updated device), fall back to the
      // built-in catalog manifest so CloudDock remains visible in the drawer.
      if (candidate == null || isHiddenModule(candidate)) {
        for (final builtIn in BodockModuleManager.builtInCatalogModules) {
          if (builtIn.id == builtInId) {
            candidate = builtIn;
            break;
          }
        }
      }
      if (candidate != null &&
          !isHiddenModule(candidate) &&
          candidate.supportsRole(manager.userRole)) {
        putPreferCanonical(candidate);
      }
    }

    final result = byId.values.toList()
      ..sort((a, b) {
        if (a.isThirdParty != b.isThirdParty) {
          return a.isThirdParty ? 1 : -1;
        }
        final nameA = bodockDisplayName(a.id, fallback: a.name);
        final nameB = bodockDisplayName(b.id, fallback: b.name);
        return nameA.compareTo(nameB);
      });
    return result;
  }

  List<_QuickLauncherEntry> _buildQuickLauncherEntries() {
    final entries = <_QuickLauncherEntry>[
      const _QuickLauncherEntry(
        moduleId: 'sys-store',
        title: 'Bodock 스토어',
        rawName: 'Bodock Store',
        developer: 'Bodock',
        version: '',
        isThirdParty: false,
        iconData: Icons.storefront_rounded,
        colorValue: 0xFF3B82F6,
      ),
    ];
    for (final mod in _collectDrawerModules()) {
      final brand = BodockPluginBrand.of(mod.id, fallbackName: mod.name);
      final dev = mod.resolvedDeveloperName;
      entries.add(
        _QuickLauncherEntry(
          moduleId: mod.id,
          title: bodockDisplayName(mod.id, fallback: mod.name),
          rawName: mod.name,
          developer: dev,
          version: mod.version,
          isThirdParty: mod.isThirdParty,
          iconData: brand.icon,
          colorValue: brand.gradientStart.toARGB32(),
        ),
      );
    }
    return entries;
  }

  List<LauncherItem> _buildBodockDrawerItems() {
    var id = -9000;
    final items = <LauncherItem>[
      LauncherItem(
        id: id--,
        title: 'Bodock 스토어',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'bodock.module.sys-store',
        url: 'bodock://sys-store',
        iconData: Icons.storefront_rounded,
        colorValue: 0xFF3B82F6,
      ),
    ];
    for (final mod in _collectDrawerModules()) {
      final brand = BodockPluginBrand.of(mod.id, fallbackName: mod.name);
      items.add(
        LauncherItem(
          id: id--,
          title: bodockDisplayName(mod.id, fallback: mod.name),
          itemType: AospFavorites.itemTypeApplication,
          packageName: 'bodock.module.${mod.id}',
          url: 'bodock://${mod.id}',
          iconData: brand.icon,
          colorValue: brand.gradientStart.toARGB32(),
        ),
      );
    }
    return items;
  }

  Widget _buildSpecialRoomDashboardCard() {
    final currentPeriod = _currentSchoolPeriod();
    final rawPeriods = _todayTimetablePeriods();
    final currentRow = (currentPeriod >= 1 && currentPeriod <= rawPeriods.length)
        ? rawPeriods[currentPeriod - 1]
        : null;
    final currentClassText = _formatSpecialRoomPeriodLabel(currentRow);
    final incomingLabel = currentClassText.isNotEmpty
        ? currentClassText
        : '현재 $currentPeriod교시 배정 학급 없음 (공강)';

    final activeAlert = _manager.activeClassroomAlert;
    final hasActiveAlert = activeAlert != null;
    final hasNotice = hasActiveAlert ||
        (!_specialRoomNoticeDismissed &&
            _specialRoomNotice != null &&
            _specialRoomNotice!.trim().isNotEmpty);
    final noticeText = hasActiveAlert
        ? [
            if (activeAlert.title.trim().isNotEmpty) activeAlert.title.trim(),
            if (activeAlert.body.trim().isNotEmpty) activeAlert.body.trim(),
          ].join(' — ')
        : (!_specialRoomNoticeDismissed &&
                _specialRoomNotice != null &&
                _specialRoomNotice!.trim().isNotEmpty)
            ? _specialRoomNotice!.trim()
            : '수신된 전용실 공지·알림이 없습니다.';

    final roomSubtitle = _specialRoomTeacherAbbr.trim().isNotEmpty
        ? '${_specialRoomType.label} · 담당 ${_specialRoomTeacherAbbr.trim()}'
        : _specialRoomType.label;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Material(
            key: const Key('bodock_special_room_dashboard_card'),
            color: const Color(0xFFFFFFFF).withValues(alpha: 0.96),
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: 0.12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Header row: room name, current period chip, timetable button, collapse toggle
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: const Color(0xFF2563EB)
                                .withValues(alpha: 0.25),
                          ),
                        ),
                        child: const Icon(
                          Icons.meeting_room_rounded,
                          color: Color(0xFF2563EB),
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '전용실 · $_specialRoomDisplayName',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFF0F172A),
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              roomSubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFF475569),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$currentPeriod교시',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: _specialRoomDashboardCollapsed
                            ? '전용실 현황 펼치기'
                            : '전용실 현황 접기',
                        child: IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: minTouchConstraints(),
                          iconSize: 20,
                          icon: Icon(
                            _specialRoomDashboardCollapsed
                                ? Icons.expand_more_rounded
                                : Icons.expand_less_rounded,
                            color: const Color(0xFF475569),
                            size: 20,
                          ),
                          onPressed: () => setState(() {
                            _specialRoomDashboardCollapsed =
                                !_specialRoomDashboardCollapsed;
                          }),
                        ),
                      ),
                    ],
                  ),
                  if (!_specialRoomDashboardCollapsed) ...[
                    const SizedBox(height: 10),
                    // Current incoming class highlight + open full timetable button
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color(0xFFBFDBFE),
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
                              const Icon(
                                Icons.groups_rounded,
                                size: 17,
                                color: Color(0xFF2563EB),
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                '현재 입실 반:',
                                style: TextStyle(
                                  color: Color(0xFF475569),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  incomingLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF0F172A),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          OutlinedButton.icon(
                            key: const Key('special_room_open_timetable_button'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF2563EB),
                              backgroundColor: const Color(0xFFFFFFFF),
                              side: const BorderSide(color: Color(0xFF93C5FD)),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, kMinTouchTarget),
                              tapTargetSize: MaterialTapTargetSize.padded,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => _openModuleById(
                              'mod-timetable',
                              {
                                'dedicatedRoom': true,
                                'roomName': _specialRoomDisplayName,
                              },
                            ),
                            icon: const Icon(
                              Icons.calendar_view_week_rounded,
                              size: 15,
                            ),
                            label: const Text(
                              '전체 시간표',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Compact horizontal strip: 1~7교시 사용 학급 시간표
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var period = 1; period <= 7; period++) ...[
                            if (period > 1) const SizedBox(width: 6),
                            Builder(
                              builder: (_) {
                                final isCurrent = period == currentPeriod;
                                final row = period <= rawPeriods.length
                                    ? rawPeriods[period - 1]
                                    : null;
                                final text =
                                    _formatSpecialRoomPeriodLabel(row);
                                final display =
                                    text.isNotEmpty ? text : '공강';
                                return Container(
                                  width: 92,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isCurrent
                                        ? const Color(0xFFEFF6FF)
                                        : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isCurrent
                                          ? const Color(0xFF2563EB)
                                          : const Color(0xFFE2E8F0),
                                      width: isCurrent ? 1.4 : 1.0,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '$period교시',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: isCurrent
                                              ? const Color(0xFF2563EB)
                                              : const Color(0xFF475569),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        display,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: text.isNotEmpty
                                              ? const Color(0xFF0F172A)
                                              : const Color(0xFF94A3B8),
                                          fontSize: 11.5,
                                          fontWeight: isCurrent
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Special room notice / alert receiver strip
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: hasActiveAlert
                            ? const Color(0xFFFEF2F2)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: hasActiveAlert
                              ? const Color(0xFFFECACA)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            hasActiveAlert
                                ? Icons.campaign_rounded
                                : Icons.notifications_active_outlined,
                            size: 16,
                            color: hasActiveAlert
                                ? const Color(0xFFDC2626)
                                : const Color(0xFF2563EB),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  '전용실 공지 · 알림 수신',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Color(0xFF475569),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  noticeText,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF0F172A),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          Tooltip(
                            message: '전용실 공지 · 시간표 새로고침',
                            child: IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: minTouchConstraints(),
                              icon: _loadingSpecialRoomNotice
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFF2563EB),
                                      ),
                                    )
                                  : const Icon(
                                      Icons.refresh_rounded,
                                      size: 17,
                                      color: Color(0xFF475569),
                                    ),
                              onPressed: _loadingSpecialRoomNotice
                                  ? null
                                  : () => _loadSpecialRoomNotice(
                                        refreshTimetable: true,
                                      ),
                            ),
                          ),
                          if (hasNotice)
                            Tooltip(
                              message: '알림 닫기',
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: minTouchConstraints(),
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 17,
                                  color: Color(0xFF475569),
                                ),
                                onPressed: () {
                                  if (hasActiveAlert) {
                                    _manager.dismissClassroomAlert();
                                  } else {
                                    setState(() {
                                      _specialRoomNoticeDismissed = true;
                                    });
                                  }
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildClassroomAlertBanner(BodockClassroomAlert alert) {
    final isMealCall = alert.type == 'meal_call';
    final isUrgent = alert.urgent;
    final icon = isMealCall
        ? Icons.restaurant_rounded
        : (isUrgent
            ? Icons.campaign_rounded
            : Icons.mark_chat_unread_rounded);
    final accent = isMealCall
        ? const Color(0xFF34D399)
        : (isUrgent ? const Color(0xFFF87171) : BodockColors.cyan);

    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(top: 14, left: 16, right: 16),
          child: Center(
            child: TweenAnimationBuilder<double>(
              key: ValueKey('rtdb_alert_${alert.id}'),
              tween: Tween<double>(begin: 0.0, end: 1.0),
              duration: bodockMotionDuration(context, const Duration(milliseconds: 240)),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, -18 * (1.0 - value)),
                  child: child,
                ),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Material(
                      color: const Color(0xFF0A0F1A).withValues(alpha: 0.92),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: accent.withValues(alpha: 0.72),
                          width: 1.5,
                        ),
                      ),
                      elevation: 12,
                      shadowColor: accent.withValues(alpha: 0.35),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Icon(icon, color: accent, size: 22),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          alert.title.isNotEmpty
                                              ? alert.title
                                              : (isMealCall
                                                  ? '급식 호출 알림'
                                                  : '교실 알림'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      if (alert.from.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Flexible(
                                          flex: 0,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color:
                                                  accent.withValues(alpha: 0.18),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                            child: Text(
                                              alert.from,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: accent,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (alert.body.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      alert.body,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFFE2E8F0),
                                        fontSize: 13.5,
                                        height: 1.3,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            FilledButton(
                              key: const Key('classroom_alert_confirm_button'),
                              style: FilledButton.styleFrom(
                                backgroundColor: accent,
                                foregroundColor: const Color(0xFF06101C),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: () => confirmClassroomAlertBanner(
                                _manager,
                                alert,
                              ),
                              child: const Text(
                                '확인',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTeacherQuickAction({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    final highContrast = bodockHighContrastOf(context);
    return Tooltip(
      message: '$label 열기',
      child: Semantics(
        label: '$label 열기',
        button: true,
        child: Material(
          color: Colors.white.withValues(alpha: highContrast ? 0.14 : 0.06),
          shape: StadiumBorder(
            side: highContrast
                ? BorderSide(color: Colors.white.withValues(alpha: 0.85), width: 1.5)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinTouchTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
            ],
          ),
          ),
        ),
      ),
    ),
      ),
    );
  }

  Widget _buildClassroomReauthBanner() {
    final code = _manager.classroomAuthErrorCode ?? '';
    final detail = code.isNotEmpty ? ' ($code)' : '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Material(
        color: const Color(0xFFE65100),
        borderRadius: BorderRadius.circular(12),
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_clock_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '학급 인증이 만료되어 동기화가 중지되었습니다$detail. 다시 연결해 주세요.',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () {
                  unawaited(_manager.ensureClassroomAuthIdToken(forceRefresh: true));
                },
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: const Size(kMinTouchTarget, kMinTouchTarget),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                child: const Text('다시 연결'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGlobalOfflineBadge() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: '오프라인 상태, 탭하여 연결 재확인',
          child: Semantics(
            label: '오프라인 상태, 탭하여 연결 재확인',
            button: true,
            child: Material(
          key: const Key('bodock_global_offline_badge'),
          color: const Color(0xFF92400E).withValues(alpha: 0.92),
          shape: StadiumBorder(
            side: bodockBorderSide(
              context,
              const Color(0xFFF59E0B),
              width: 1,
              highContrastColor: const Color(0xFFFDE68A),
              highContrastWidth: 2,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => unawaited(_manager.connectivity.checkNow()),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kMinTouchTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off_rounded,
                      size: 15,
                      color: Color(0xFFFDE68A),
                    ),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        _manager.lastSyncAt != null
                            ? '${BodockConnectivityService.offlineBannerLabel} · ${BodockConnectivityService.formatCacheLabel(_manager.lastSyncAt)}'
                            : BodockConnectivityService.offlineBannerLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SizedBox(width: 6),
                    Icon(
                      Icons.refresh_rounded,
                      size: 14,
                      color: Color(0xFFFDE68A),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
          ),
        ),
      ),
    );
  }

  Widget _buildTeacherQuickBar() {
    final teacherLabel =
        '${_manager.teacherName.isNotEmpty ? _manager.teacherName : '교사'} 모드';
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(top: 10, left: 16, right: 16),
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: AnimatedContainer(
                  duration: bodockMotionDuration(
                    context,
                    const Duration(milliseconds: 200),
                  ),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A0F1A).withValues(alpha: 0.84),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.fromBorderSide(
                      bodockBorderSide(
                        context,
                        BodockColors.cyan.withValues(alpha: 0.35),
                        width: 1.1,
                        highContrastColor: BodockColors.cyan,
                        highContrastWidth: 2.0,
                      ),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: Color(0xFF34D399),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          teacherLabel,
                          style: const TextStyle(
                            color: BodockColors.cyan,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            height: 1.1,
                          ),
                        ),
                        if (!_teacherQuickBarCollapsed) ...[
                          const SizedBox(width: 10),
                          _buildTeacherQuickAction(
                            icon: Icons.dashboard_rounded,
                            label: '대시보드',
                            color: const Color(0xFF38BDF8),
                            onTap: () =>
                                _openModuleById('mod-teacher', const {}),
                          ),
                          const SizedBox(width: 6),
                          _buildTeacherQuickAction(
                            icon: Icons.restaurant_rounded,
                            label: '급식 호출',
                            color: const Color(0xFF34D399),
                            onTap: () => _openModuleById(
                              'mod-mealcall-teacher',
                              const {},
                            ),
                          ),
                          const SizedBox(width: 6),
                          _buildTeacherQuickAction(
                            icon: Icons.mark_chat_unread_rounded,
                            label: '교실 쪽지',
                            color: const Color(0xFFA78BFA),
                            onTap: () => _openModuleById(
                              'mod-msgdock-teacher',
                              const {},
                            ),
                          ),
                          const SizedBox(width: 6),
                          _buildTeacherQuickAction(
                            icon: Icons.how_to_reg_rounded,
                            label: '학생 참여',
                            color: const Color(0xFF22D3EE),
                            onTap: _openClassSessionPanel,
                          ),
                          const SizedBox(width: 6),
                          _buildTeacherQuickAction(
                            icon: Icons.assignment_turned_in_rounded,
                            label: '수행평가',
                            color: const Color(0xFFFBBF24),
                            onTap: () => _openModuleById(
                              'mod-assessment-teacher',
                              const {},
                            ),
                          ),
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'PenDock 판서 열기',
                            child: Semantics(
                              label: 'PenDock 판서 열기',
                              button: true,
                              child: _buildTeacherQuickAction(
                                icon: Icons.draw_rounded,
                                label: '판서',
                                color: const Color(0xFFFB7185),
                                onTap: () =>
                                    _openModuleById('mod-pendock', const {}),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        Tooltip(
                          message: _teacherQuickBarCollapsed
                              ? '교사 빠른 실행 바 펼치기'
                              : '교사 빠른 실행 바 접기',
                          child: Semantics(
                            label: _teacherQuickBarCollapsed
                                ? '교사 빠른 실행 바 펼치기'
                                : '교사 빠른 실행 바 접기',
                            button: true,
                            expanded: !_teacherQuickBarCollapsed,
                            child: InkWell(
                            borderRadius: BorderRadius.circular(99),
                            onTap: () => setState(() {
                              _teacherQuickBarCollapsed =
                                  !_teacherQuickBarCollapsed;
                            }),
                            child: ConstrainedBox(
                              constraints: minTouchConstraints(),
                              child: Center(
                                widthFactor: 1.0,
                                heightFactor: 1.0,
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                              child: Icon(
                                _teacherQuickBarCollapsed
                                    ? Icons.chevron_right_rounded
                                    : Icons.chevron_left_rounded,
                                size: 18,
                                color: const Color(0xFFCBD5E1),
                              ),
                                ),
                              ),
                            ),
                          ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ),
          ),
        ),
      ),
    );
  }

  void _openTeacherTools() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => Theme(
        data: BoardestTokens.darkFor(highContrast: bodockHighContrastOf(context), boldText: bodockBoldTextOf(context)),
        child: TeacherHome(
          manager: _manager,
          onOpenStore: () {
            Navigator.of(ctx).pop();
            _openStore();
          },
          onOpenSettings: () {
            Navigator.of(ctx).pop();
            _openBodockSettings();
          },
          onOpenClassScreen: () {
            Navigator.of(ctx).push(
              MaterialPageRoute<void>(
                builder: (_) => Theme(
                  data: BoardestTokens.darkFor(
                    highContrast: bodockHighContrastOf(context),
                    boldText: bodockBoldTextOf(context),
                  ),
                  child: ClassroomDisplayScreen(manager: _manager),
                ),
              ),
            );
          },
        ),
      ),
    ));
  }

  /// R62: 교사 빠른 실행 바 `'학생 참여'` — 실시간 학급 참여 세션 콘솔.
  /// R61 `teacherAuthIdToken` / `teacherAuthUid` 게터가 있으면 패널이 자동으로
  /// 읽고, 없으면(R60) "교사 Google 로그인 필요" 안내를 띄운다.
  void _openClassSessionPanel() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => Theme(
        data: BoardestTokens.darkFor(
          highContrast: bodockHighContrastOf(context),
          boldText: bodockBoldTextOf(context),
        ),
        child: Scaffold(
          appBar: AppBar(
            title: const Text('학생 무가입 실시간 참여'),
            backgroundColor: BoardestTokens.navBg,
          ),
          body: ClassSessionPanel(manager: _manager),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return BodockBootstrapScreen(
        manager: _manager,
        presetId: _manager.userRole,
        title: 'Bodock',
        onReady: () {
          if (!mounted) return;
          setState(() => _ready = true);
          _syncClassroomAlertPolling();
          unawaited(_manager.runDefaultRootBootstrapOnce());
          _consumeInitialDeepLinkIfNeeded();
        },
      );
    }

    if (kIsWeb) {
      // Allow both `?popup=1&module=<id>` and direct `bodock-class-753210.web.app/?module=<id>` links (or alias).
      final popupModId = bodockWebPopupModuleId();
      if (popupModId != null && popupModId.isNotEmpty) {
        final canonical = BodockModuleLauncher.normalizeModuleId(popupModId);
        final mod = _manager.findModuleById(canonical) ??
            BodockModuleManifest(
              id: canonical,
              name: bodockDisplayName(canonical, fallback: canonical),
              version: kBodockAppVersion,
              layer: BodockLayer.firstmod,
              entry: 'logic.js',
            );
        final canFullscreen = bodockWebSupportsFullscreen();
        return buildBodockWebPopupScaffold(
          module: mod,
          chromeHidden: bodockWebIsChromeHidden(),
          isMaximized: _webPopupFullscreen || bodockWebIsFullscreen(),
          canFullscreen: canFullscreen,
          onToggleMaximize: canFullscreen
              ? () {
                  unawaited(
                    bodockWebToggleFullscreen().then((isFs) {
                      if (mounted) {
                        setState(() => _webPopupFullscreen = isFs);
                      }
                    }),
                  );
                }
              : null,
          onClose: bodockWebCloseWindow,
          body: BodockModuleView(
            manager: _manager,
            module: mod,
            hideHeader: true,
            onClose: bodockWebCloseWindow,
          ),
        );
      }
    }

    if (_manager.userRole == 'student') {
      return Theme(
        data: BoardestTokens.darkFor(highContrast: bodockHighContrastOf(context), boldText: bodockBoldTextOf(context)),
        child: StudentHome(
          manager: _manager,
          onOpenStore: _openStore,
          onOpenSettings: _openBodockSettings,
        ),
      );
    }

    return BodockLowSpecScope(
      enabled: _manager.lowSpecMode,
      child: CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openQuickModuleSearchDialog,
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            _openBodockSettings,
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          control: true,
          shift: true,
        ): _openStore,
        const SingleActivator(
          LogicalKeyboardKey.keyT,
          control: true,
          shift: true,
        ): () {
          if (_manager.userRole == 'teacher') {
            _openModuleById('mod-teacher', const {});
          }
        },
        const SingleActivator(
          LogicalKeyboardKey.keyW,
          control: true,
          shift: true,
        ): _floatingController.closeAll,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_manager.activeClassroomAlert != null) {
            _manager.dismissClassroomAlert();
            return;
          }
          if (_floatingController.windows.isNotEmpty) {
            _floatingController.closeWindow(_floatingController.windows.last.id);
            return;
          }
        },
      },
      child: Focus(
        focusNode: _shellFocusNode,
        autofocus: true,
        child: AnimatedBuilder(
          animation: Listenable.merge([_manager, _customization]),
          builder: (context, _) {
            final photos = _customization.photoWidgetPaths
                .where((p) => _customization.fileExists(p))
                .toList();
            final activeAlert = _manager.activeClassroomAlert;
            final isTeacherMode = _manager.userRole == 'teacher';

            return BodockFloatingWidgetHost(
              manager: _manager,
              controller: _floatingController,
              child: Builder(
                builder: (hostCtx) {
                  _hostContext = hostCtx;
                  return Stack(
              children: [
                BodockDrawerModuleScope(
                  manager: _manager,
                  onOpenBodockModule: (moduleId) =>
                      _openModuleById(moduleId, const {}),
                  onOpenStore: _openStore,
                  child: HomeScreen(
                    bodockManager: _manager,
                    wallpaperStyle: _wallpaperStyle,
                    bodockModuleItems: _buildBodockDrawerItems(),
                    customWallpaperPath: _effectiveWallpaperPath,
                    onPickWallpaper: _openChangeWallpaperPicker,
                    onOpenBodockSettings: _openBodockSettings,
                    onOpenBodockStore: _openStore,
                    onOpenBodockModule: (moduleId) =>
                        _openModuleById(moduleId, const {}),
                    onAllAppsClosed: _restoreShellFocus,
                    onAllAppsVisibilityChanged: (open) {
                      if (_isAllAppsOpen != open && mounted) {
                        setState(() => _isAllAppsOpen = open);
                      }
                    },
                  ),
                ),
                if (!_isAllAppsOpen && photos.isNotEmpty)
                  Positioned(
                    top: 24,
                    right: 16,
                    child: Column(
                      children: [
                        for (final path in photos)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Image.file(
                                File(path),
                                width: 140,
                                height: 100,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                // Single top overlay column: badge / teacher bar / alert stack
                // vertically instead of overlapping each other. Hide non-alert
                // home overlays while AllAppsDrawer is open so they never block
                // the top-left `all_apps_back_button` or search bar.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!_isAllAppsOpen && _isSpecialRoomActive) ...[
                          Padding(
                            padding: const EdgeInsets.only(
                              top: 10,
                              left: 16,
                              right: 16,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: BodockSpecialRoomBadge(
                                type: _specialRoomType,
                                roomName: _specialRoomName,
                                teacherAbbr: _specialRoomTeacherAbbr,
                                onTap: _openSpecialRoomDialog,
                              ),
                            ),
                          ),
                          _buildSpecialRoomDashboardCard(),
                        ],
                        if (!_isAllAppsOpen && _manager.classroomAuthNeedsRelogin)
                          _buildClassroomReauthBanner(),
                        if (!_isAllAppsOpen && _manager.isOffline)
                          _buildGlobalOfflineBadge(),
                        if (!_isAllAppsOpen && isTeacherMode)
                          _buildTeacherQuickBar(),
                        if (!_isAllAppsOpen && _manager.userRole == 'class')
                          ClassSessionBanner(manager: _manager),
                        if (activeAlert != null)
                          _buildClassroomAlertBanner(activeAlert),
                      ],
                    ),
                  ),
                ),
                if (!_isAllAppsOpen && isTeacherMode)
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: SafeArea(
                      top: false,
                      left: false,
                      child: FloatingActionButton.extended(
                        heroTag: 'teacher_tools_fab',
                        onPressed: _openTeacherTools,
                        icon: const Icon(Icons.dashboard_customize_rounded),
                        label: const Text('교사 도구'),
                      ),
                    ),
                  ),
              ],
            );
                },
              ),
            );
          },
        ),
      ),
      ),
    );
  }
}

/// Compact Obsidian/Cyan `[특별실 · <방이름>]` pill displayed in [BodockClassShell]
/// when Special Classroom mode (`type != BodockSpecialRoomType.regularClassroom`) is active.
class BodockSpecialRoomBadge extends StatelessWidget {
  const BodockSpecialRoomBadge({
    super.key,
    required this.type,
    required this.roomName,
    this.teacherAbbr = '',
    this.onTap,
  });

  final BodockSpecialRoomType type;
  final String roomName;
  final String teacherAbbr;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (type == BodockSpecialRoomType.regularClassroom) {
      return const SizedBox.shrink();
    }
    final displayName = roomName.trim().isNotEmpty ? roomName.trim() : type.label;
    final tooltipText = teacherAbbr.trim().isNotEmpty
        ? '${type.label} · $displayName (${teacherAbbr.trim()}) — 탭하여 설정 변경'
        : '${type.label} · $displayName — 탭하여 설정 변경';

    return Tooltip(
      message: tooltipText,
      child: Material(
        key: const Key('bodock_special_room_badge'),
        color: const Color(0xFF0A0F1A).withValues(alpha: 0.88),
        shape: StadiumBorder(
          side: BorderSide(
            color: BodockColors.cyan.withValues(alpha: 0.48),
            width: 1.1,
          ),
        ),
        elevation: 6,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          mouseCursor:
              onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kMinTouchTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.meeting_room_rounded,
                    size: 14,
                    color: BodockColors.cyan,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '특별실 · $displayName',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BodockColors.cyan,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                        letterSpacing: 0.1,
                      ),
                    ),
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

class _QuickLauncherEntry {
  const _QuickLauncherEntry({
    required this.moduleId,
    required this.title,
    required this.rawName,
    required this.developer,
    required this.version,
    required this.isThirdParty,
    required this.iconData,
    required this.colorValue,
  });

  final String moduleId;
  final String title;
  final String rawName;
  final String developer;
  final String version;
  final bool isThirdParty;
  final IconData iconData;
  final int colorValue;
}

/// Builds the Web popup window scaffold for a module opened via
/// `?module=<id>&popup=1&chrome=0`.
///
/// Web pages do not render [BodockCustomTitleBar] (custom titlebars are
/// desktop-only). Only [SafeArea] wrapping [body] is rendered while preserving
/// the existing function signature for callers and tests.
@visibleForTesting
Widget buildBodockWebPopupScaffold({
  required BodockModuleManifest module,
  required Widget body,
  bool chromeHidden = true,
  bool isMaximized = false,
  bool canFullscreen = true,
  VoidCallback? onToggleMaximize,
  required VoidCallback onClose,
}) {
  return ScaffoldMessenger(
    child: Scaffold(
      backgroundColor: BodockSurfaceTokens.bg,
      body: SafeArea(
        child: body,
      ),
    ),
  );
}

/// Confirms the active classroom alert banner by recording the acknowledgement
/// to Firebase RTDB (`eat_calls` / `message_responses`) and dismissing the banner.
Future<void> confirmClassroomAlertBanner(
  BodockModuleManager manager,
  BodockClassroomAlert alert,
) {
  return manager.respondToClassroomAlert(alert, response: 'confirmed');
}

class _SpecialRoomSettingsDialog extends StatefulWidget {
  const _SpecialRoomSettingsDialog({
    required this.initialEnabled,
    required this.initialType,
    required this.initialRoomName,
    required this.initialTeacherAbbr,
  });

  final bool initialEnabled;
  final BodockSpecialRoomType initialType;
  final String initialRoomName;
  final String initialTeacherAbbr;

  @override
  State<_SpecialRoomSettingsDialog> createState() =>
      _SpecialRoomSettingsDialogState();
}

class _SpecialRoomSettingsDialogState
    extends State<_SpecialRoomSettingsDialog> {
  late bool _enabled;
  late BodockSpecialRoomType _selectedType;
  late final TextEditingController _roomCtrl;
  late final TextEditingController _abbrCtrl;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initialEnabled;
    _selectedType = widget.initialType;
    _roomCtrl = TextEditingController(text: widget.initialRoomName);
    _abbrCtrl = TextEditingController(text: widget.initialTeacherAbbr);
  }

  @override
  void dispose() {
    _roomCtrl.dispose();
    _abbrCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: BodockColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: BodockColors.cyan.withValues(alpha: 0.28),
        ),
      ),
      title: const Row(
        children: [
          Icon(Icons.meeting_room_rounded, color: BodockColors.cyan),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '특별실 모드 설정',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                key: const Key('bodock_special_room_toggle'),
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  '특별실 모드 활성화',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  _enabled
                      ? '홈 화면 상단에 [특별실 · 방이름] 배지가 표시됩니다.'
                      : '일반 교실 모드로 동작합니다.',
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 12,
                  ),
                ),
                value: _enabled,
                onChanged: (v) => setState(() {
                  _enabled = v;
                  if (v &&
                      _selectedType == BodockSpecialRoomType.regularClassroom) {
                    _selectedType = BodockSpecialRoomType.reservableSpecialRoom;
                  }
                }),
              ),
              if (_enabled) ...[
                const SizedBox(height: 10),
                const Text(
                  '특별실 유형',
                  style: TextStyle(
                    color: BodockColors.cyan,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in BodockSpecialRoomType.values.where(
                      (t) => t != BodockSpecialRoomType.regularClassroom,
                    ))
                      ChoiceChip(
                        label: Text(type.label),
                        selected: _selectedType == type,
                        onSelected: (_) => setState(() => _selectedType = type),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const Key('bodock_special_room_name_field'),
                  controller: _roomCtrl,
                  decoration: const InputDecoration(
                    labelText: '특별실 이름 (예: 과학실, 음악실, 미술실)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('bodock_special_room_teacher_field'),
                  controller: _abbrCtrl,
                  decoration: const InputDecoration(
                    labelText: '담당 교사 약칭 (선택)',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('bodock_special_room_save_button'),
          onPressed: () => Navigator.pop(context, (
            enabled: _enabled,
            type: _selectedType,
            roomName: _roomCtrl.text.trim(),
            teacherAbbr: _abbrCtrl.text.trim(),
          )),
          child: const Text('저장'),
        ),
      ],
    );
  }
}

class _SchoolProfileSettingsDialog extends StatefulWidget {
  const _SchoolProfileSettingsDialog({
    required this.initialSchoolName,
    required this.initialSchoolCode,
    required this.initialGrade,
    required this.initialClassNo,
  });

  final String initialSchoolName;
  final String initialSchoolCode;
  final String initialGrade;
  final String initialClassNo;

  @override
  State<_SchoolProfileSettingsDialog> createState() =>
      _SchoolProfileSettingsDialogState();
}

class _SchoolProfileSettingsDialogState
    extends State<_SchoolProfileSettingsDialog> {
  late final TextEditingController _schoolCtrl;
  late final TextEditingController _codeCtrl;
  late final TextEditingController _gradeCtrl;
  late final TextEditingController _classCtrl;

  @override
  void initState() {
    super.initState();
    _schoolCtrl = TextEditingController(text: widget.initialSchoolName);
    _codeCtrl = TextEditingController(text: widget.initialSchoolCode);
    _gradeCtrl = TextEditingController(text: widget.initialGrade);
    _classCtrl = TextEditingController(text: widget.initialClassNo);
  }

  @override
  void dispose() {
    _schoolCtrl.dispose();
    _codeCtrl.dispose();
    _gradeCtrl.dispose();
    _classCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('학교 · 학급 설정 (NEIS · 학사 연동)'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _schoolCtrl,
              decoration:
                  const InputDecoration(labelText: '학교명 (예: 서울고등학교)'),
            ),
            TextField(
              controller: _codeCtrl,
              decoration:
                  const InputDecoration(labelText: 'NEIS 학교코드 (선택)'),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _gradeCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '학년'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _classCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '반'),
                  ),
                ),
              ],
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
            schoolName: _schoolCtrl.text.trim(),
            schoolCode: _codeCtrl.text.trim(),
            grade: (int.tryParse(_gradeCtrl.text.trim()) ?? 1).clamp(1, 99),
            classNo: (int.tryParse(_classCtrl.text.trim()) ?? 1).clamp(1, 99),
          )),
          child: const Text('저장'),
        ),
      ],
    );
  }
}

class _ImagePathInputDialog extends StatefulWidget {
  const _ImagePathInputDialog({
    required this.dialogTitle,
    required this.initialPath,
  });

  final String dialogTitle;
  final String initialPath;

  @override
  State<_ImagePathInputDialog> createState() => _ImagePathInputDialogState();
}

class _ImagePathInputDialogState extends State<_ImagePathInputDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialPath);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.dialogTitle),
      content: TextField(
        controller: _ctrl,
        decoration: const InputDecoration(
          labelText: '이미지 파일 경로 (PNG/JPG/WEBP)',
          hintText: r'예: C:\Users\...\wallpaper.jpg',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('적용'),
        ),
      ],
    );
  }
}

class _QuickModuleSearchDialog extends StatefulWidget {
  const _QuickModuleSearchDialog({
    required this.manager,
    required this.entriesBuilder,
    required this.onLaunchEntry,
    required this.onClose,
  });

  final BodockModuleManager manager;
  final List<_QuickLauncherEntry> Function() entriesBuilder;
  final void Function(_QuickLauncherEntry entry) onLaunchEntry;
  final VoidCallback onClose;

  @override
  State<_QuickModuleSearchDialog> createState() =>
      _QuickModuleSearchDialogState();
}

class _QuickModuleSearchDialogState extends State<_QuickModuleSearchDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.manager,
      builder: (dialogCtx, _) {
        final allEntries = widget.entriesBuilder();
        final query = _ctrl.text.trim().toLowerCase();
        final filtered = query.isEmpty
            ? allEntries
            : allEntries.where((entry) {
                if (entry.title.toLowerCase().contains(query)) return true;
                if (entry.rawName.toLowerCase().contains(query)) return true;
                if (entry.moduleId.toLowerCase().contains(query)) return true;
                if (entry.developer.isNotEmpty &&
                    entry.developer.toLowerCase().contains(query)) {
                  return true;
                }
                if (entry.isThirdParty &&
                    (query.contains('서드파티') ||
                        query.contains('3rd') ||
                        query.contains('third'))) {
                  return true;
                }
                return false;
              }).toList();

        final dialogSize = MediaQuery.sizeOf(dialogCtx);
        final dialogBottomInset = MediaQuery.viewInsetsOf(dialogCtx).bottom;
        final topPad = isShortViewport(dialogSize.height) ? 16.0 : 64.0;
        return SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                topPad,
                16,
                dialogBottomInset + 12,
              ),
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 540, maxHeight: 480),
                child: Material(
                  type: MaterialType.transparency,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Container(
                        decoration: BoxDecoration(
                          color: BodockColors.surface.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: BodockColors.cyan.withValues(alpha: 0.35),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.45),
                              blurRadius: 32,
                              offset: const Offset(0, 14),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 12, 12, 10),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.search_rounded,
                                    color: BodockColors.cyan,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextField(
                                      controller: _ctrl,
                                      autofocus: true,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                      ),
                                      decoration: const InputDecoration(
                                        hintText:
                                            '모듈 이름, ID, 개발자 검색 및 실행 (Ctrl+K)',
                                        hintStyle: TextStyle(
                                          color: Color(0xFF94A3B8),
                                        ),
                                        border: InputBorder.none,
                                        isDense: true,
                                      ),
                                      onChanged: (_) => setState(() {}),
                                      onSubmitted: (_) {
                                        if (filtered.isNotEmpty) {
                                          widget.onLaunchEntry(filtered.first);
                                        }
                                      },
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '닫기',
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 20,
                                      color: Color(0xFF94A3B8),
                                    ),
                                    onPressed: widget.onClose,
                                  ),
                                ],
                              ),
                            ),
                            Divider(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.1),
                            ),
                            Flexible(
                              child: filtered.isEmpty
                                  ? const Padding(
                                      padding: EdgeInsets.all(24),
                                      child: Text(
                                        '일치하는 모듈이 없습니다.',
                                        style: TextStyle(
                                          color: Color(0xFF94A3B8),
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      shrinkWrap: true,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 6,
                                      ),
                                      itemCount: filtered.length,
                                      itemBuilder: (_, idx) {
                                        final entry = filtered[idx];
                                        final metaParts = <String>[
                                          entry.moduleId,
                                          if (entry.developer.isNotEmpty)
                                            entry.developer,
                                          if (entry.version.isNotEmpty)
                                            'v${entry.version}',
                                        ];
                                        return ListTile(
                                          dense: true,
                                          leading: Container(
                                            width: 34,
                                            height: 34,
                                            decoration: BoxDecoration(
                                              color: Color(
                                                entry.colorValue,
                                              ).withValues(alpha: 0.2),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: Icon(
                                              entry.iconData,
                                              size: 18,
                                              color: Color(entry.colorValue),
                                            ),
                                          ),
                                          title: Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  entry.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ),
                                              if (entry.isThirdParty) ...[
                                                const SizedBox(width: 8),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFF10B981,
                                                    ).withValues(alpha: 0.16),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      99,
                                                    ),
                                                    border: Border.all(
                                                      color: const Color(
                                                        0xFF22D3EE,
                                                      ).withValues(alpha: 0.45),
                                                      width: 0.8,
                                                    ),
                                                  ),
                                                  child: const Text(
                                                    '서드파티',
                                                    maxLines: 1,
                                                    softWrap: false,
                                                    style: TextStyle(
                                                      color: Color(0xFF34D399),
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      height: 1.1,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          subtitle: Text(
                                            metaParts.join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Color(0xFF94A3B8),
                                              fontSize: 11.5,
                                            ),
                                          ),
                                          trailing: const Icon(
                                            Icons.arrow_forward_ios_rounded,
                                            size: 13,
                                            color: Color(0xFF64748B),
                                          ),
                                          onTap: () =>
                                              widget.onLaunchEntry(entry),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
