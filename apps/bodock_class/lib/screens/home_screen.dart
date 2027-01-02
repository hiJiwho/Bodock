import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'dart:math' as math;
import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../models/classroom_routine_preset.dart';
import '../models/launcher_item.dart';
import '../models/launcher_preferences.dart';
import '../services/launcher_engine_client.dart';
import '../services/platform_launcher_service.dart';
import '../services/wallpaper_luminance_service.dart';
import '../services/workspace_persistence_service.dart';
import '../theme/aosp_theme.dart';
import '../utils/responsive.dart';
import '../widgets/all_apps_drawer.dart';
import '../widgets/aosp_popups.dart';
import '../widgets/aosp_wallpaper.dart';
import '../widgets/drop_target_bar.dart';
import '../widgets/folder_dialog.dart';
import '../widgets/launcher_icon.dart';
import '../widgets/web_widget_card.dart';
import '../widgets/routine_preset_sheet.dart';
import '../widgets/widgets_picker_sheet.dart';
import '../widgets/workspace_grid.dart';
import 'home_settings_screen.dart';

/// Authentic AOSP Launcher3 screen hierarchy (`res/layout/launcher.xml`):
/// - Portrait / Phone: Wallpaper -> Workspace PageView -> PageIndicatorDots ->
///   Bottom Hotseat -> QSB Search Pill -> DropTargetBar overlay ->
///   ScrimView + AllAppsDrawer / WidgetsPickerSheet.
/// - Landscape / Tablet (`width > height && width >= 600dp`, AOSP
///   `DeviceProfile.isVerticalBarLayout()`):
///   Left full-width Workspace (`6×5` wide grid + Row 0 QSB + bottom
///   PageIndicatorDots + top DropTargetBar) + Right-Edge Vertical Hotseat
///   (`1 × N`, rank 0 at bottom -> rank N-1 at top per `CellPosMapper`).
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.launcherService,
    this.engineClient,
    this.initialSettings = const LauncherVisualSettings(),
    this.initialPreferences = const LauncherPreferences(),
    this.fixedClock,
    this.bodockManager,
    this.wallpaperStyle = WallpaperAdaptiveStyle.darkDefault,
    this.bodockModuleItems = const [],
    this.customWallpaperPath,
    this.onPickWallpaper,
    this.onOpenBodockSettings,
    this.onOpenBodockStore,
    this.onOpenBodockModule,
    this.onAllAppsClosed,
    this.onAllAppsVisibilityChanged,
  });

  final PlatformLauncherService? launcherService;
  final LauncherEngineClient? engineClient;
  final LauncherVisualSettings initialSettings;
  final LauncherPreferences initialPreferences;
  final DateTime? fixedClock;
  final BodockModuleManager? bodockManager;
  final WallpaperAdaptiveStyle wallpaperStyle;
  final List<LauncherItem> bodockModuleItems;
  final String? customWallpaperPath;
  final VoidCallback? onPickWallpaper;
  final VoidCallback? onOpenBodockSettings;
  final VoidCallback? onOpenBodockStore;
  final ValueChanged<String>? onOpenBodockModule;
  final VoidCallback? onAllAppsClosed;
  final ValueChanged<bool>? onAllAppsVisibilityChanged;

  /// Computes automatic classroom dashboard widgets to place on a fresh home
  /// workspace based on the first-party modules installed in [manager].
  ///
  /// Uses a balanced 15x9 landscape Bento grid (zero overlap, 100% fill = 135/135 cells)
  /// verified at both 200% DPI (1368x912) and 1920x1080:
  ///   Row 0..2: ClockDock (0,0 6x3) | TaskDock (6,0 5x3) | CloudDock (11,0 4x3)
  ///   Row 3..8: TimetableDock (0,3 8x6) | EatDock (8,3 7x6)
  static List<
      ({
        String title,
        String url,
        String packageName,
        int cellX,
        int cellY,
        int spanX,
        int spanY,
        int minSpanX,
        int minSpanY,
        int colorValue,
      })> buildClassroomAutoWidgetSpecs(BodockModuleManager? manager) {
    if (manager == null) return const [];
    // BDK-R37-01: `timetable` is registered as a Layer 1A system service
    // (`isService == true`), yet still backs the default Bento 8x6 TimetableDock
    // widget on clean installs and upgrades.
    const serviceBackedWidgetCanonicals = <String>{
      'timetable',
      'timetabledock',
    };
    final installedCanonicals = <String>{};
    for (final mod in manager.installedModules) {
      final norm = mod.id
          .trim()
          .toLowerCase()
          .replaceAll('_', '-')
          .replaceFirst(RegExp(r'^(mod-|sys-|first-|second-|third-)'), '')
          .replaceAll(RegExp(r'-(teacher|student|class)$'), '');
      if (mod.isService && !serviceBackedWidgetCanonicals.contains(norm)) {
        continue;
      }
      installedCanonicals.add(norm);
    }
    const rules = <({
      Set<String> moduleIds,
      String title,
      String url,
      String packageName,
      int cellX,
      int cellY,
      int spanX,
      int spanY,
      int minSpanX,
      int minSpanY,
      int colorValue,
    })>[
      (
        moduleIds: {'clock', 'clockdock'},
        title: 'ClockDock · 디지털 시계',
        url: 'widget://bodock_big_clock',
        packageName: 'bodock.module.mod-clock',
        cellX: 0,
        cellY: 0,
        spanX: 6,
        spanY: 3,
        minSpanX: 3,
        minSpanY: 2,
        colorValue: 0xFF3B82F6,
      ),
      (
        moduleIds: {'timetable', 'timetabledock'},
        title: 'TimetableDock · 오늘 시간표',
        url: 'widget://bodock_daily_timetable',
        packageName: 'bodock.module.mod-timetable',
        cellX: 0,
        cellY: 3,
        spanX: 8,
        spanY: 6,
        minSpanX: 4,
        minSpanY: 3,
        colorValue: 0xFF6366F1,
      ),
      (
        moduleIds: {'meal', 'eat', 'eatdock'},
        title: 'EatDock · 오늘 급식',
        url: 'widget://bodock_meal_today',
        packageName: 'bodock.module.mod-meal',
        cellX: 8,
        cellY: 3,
        spanX: 7,
        spanY: 6,
        minSpanX: 4,
        minSpanY: 3,
        colorValue: 0xFFF59E0B,
      ),
      (
        moduleIds: {'assessment', 'taskdock'},
        title: 'TaskDock · 수행평가',
        url: 'widget://bodock_assessment_list',
        packageName: 'bodock.module.mod-assessment',
        cellX: 6,
        cellY: 0,
        spanX: 5,
        spanY: 3,
        minSpanX: 3,
        minSpanY: 2,
        colorValue: 0xFFEC4899,
      ),
      (
        moduleIds: {'cloud', 'clouddock'},
        title: 'CloudDock · 클라우드',
        url: 'widget://bodock_cloud_storage',
        packageName: 'bodock.module.mod-cloud',
        cellX: 11,
        cellY: 0,
        spanX: 4,
        spanY: 3,
        minSpanX: 3,
        minSpanY: 2,
        colorValue: 0xFF2563EB,
      ),
    ];

    final specs = <({
      String title,
      String url,
      String packageName,
      int cellX,
      int cellY,
      int spanX,
      int spanY,
      int minSpanX,
      int minSpanY,
      int colorValue,
    })>[];
    for (final rule in rules) {
      if (rule.moduleIds.any(installedCanonicals.contains)) {
        specs.add((
          title: rule.title,
          url: rule.url,
          packageName: rule.packageName,
          cellX: rule.cellX,
          cellY: rule.cellY,
          spanX: rule.spanX,
          spanY: rule.spanY,
          minSpanX: rule.minSpanX,
          minSpanY: rule.minSpanY,
          colorValue: rule.colorValue,
        ));
      }
    }
    return specs;
  }

  /// S3-01: Seeds default classroom Bento widgets on a clean install while
  /// clearing the colliding default-seeded `PenDock · 칠판 판서` shortcut
  /// (PenDock remains pinned in Hotseat) so 15x9 page 0 lands at 135/135.
  @visibleForTesting
  static Future<({EngineWorkspaceState state, bool seededAny})>
      seedClassroomBentoWidgets(
    LauncherEngineClient engine,
    EngineWorkspaceState initialState,
    BodockModuleManager? manager,
  ) async {
    var state = initialState;
    final autoWidgets = HomeScreen.buildClassroomAutoWidgetSpecs(manager);
    if (autoWidgets.isEmpty) {
      return (state: state, seededAny: false);
    }
    final useExplicitBento = state.countX >= 15 && state.countY >= 9;
    var seededAny = false;
    if (useExplicitBento) {
      final collidingSeeds = state.items
          .where((it) => (it.url ?? '').trim() == 'widget://bodock_pendock_shortcut')
          .toList();
      for (final seed in collidingSeeds) {
        state = await engine.removeItem(seed.id);
        seededAny = true;
      }
    }
    final existingUrls = state.items
        .map((it) => (it.url ?? '').trim())
        .where((u) => u.isNotEmpty)
        .toSet();
    for (final spec in autoWidgets) {
      if (existingUrls.contains(spec.url)) continue;
      final clampedSpanX = spec.spanX.clamp(1, state.countX);
      final clampedSpanY = spec.spanY.clamp(1, state.countY);
      final targetCellX =
          useExplicitBento && spec.cellX + clampedSpanX <= state.countX
              ? spec.cellX
              : -1;
      final targetCellY =
          useExplicitBento && spec.cellY + clampedSpanY <= state.countY
              ? spec.cellY
              : -1;
      state = await engine.addItem(
        title: spec.title,
        itemType: AospFavorites.itemTypeAppWidget,
        screenId: state.screenOrder.isNotEmpty ? state.screenOrder.first : 0,
        cellX: targetCellX,
        cellY: targetCellY,
        spanX: clampedSpanX,
        spanY: clampedSpanY,
        minSpanX: spec.minSpanX.clamp(1, clampedSpanX),
        minSpanY: spec.minSpanY.clamp(1, clampedSpanY),
        packageName: spec.packageName,
        url: spec.url,
        colorValue: spec.colorValue,
      );
      existingUrls.add(spec.url);
      seededAny = true;
    }
    return (state: state, seededAny: seededAny);
  }

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  late final PlatformLauncherService _service;
  late final LauncherEngineClient _engine;
  late final PageController _pageController;
  late final AnimationController _allAppsController;
  late final AnimationController _widgetsSheetController;
  FocusNode? _allAppsPreviousFocus;
  FocusNode? _widgetsSheetPreviousFocus;

  late LauncherVisualSettings _settings;
  late LauncherPreferences _preferences;
  EngineWorkspaceState? _workspaceState;
  List<LauncherItem> _installedApps = [];
  bool _rescanningInstalledApps = false;
  int _currentPageIndex = 0;

  // Responsive AOSP DeviceProfile tracking (portrait <-> vertical-bar landscape)
  bool _isVerticalBarLayout = false;
  bool? _pendingVerticalBar;
  LauncherGridOption? _pendingGridOption;
  bool _deviceProfileSynced = false;
  bool _userOverrodeGrid = false;
  LauncherGridOption _portraitGridOption = LauncherGridOption.grid9x15;
  LauncherGridOption _landscapeGridOption = LauncherGridOption.grid15x9;

  // Workspace internal drag state
  int? _activeDraggedId;
  int? _resizingItemId;
  bool _isResizingBusy = false;
  ({int itemId, int deltaX, int deltaY})? _pendingResizeDelta;
  ({int itemId, int cellX, int cellY, int spanX, int spanY})?
      _pendingResizeBounds;
  ReorderPreviewResult? _previewResult;
  DateTime _lastPreviewAt = DateTime.fromMillisecondsSinceEpoch(0);

  // External drag-to-Home state (from All Apps or Widgets Picker)
  LauncherItem? _externalDragItem;
  Offset? _externalDragPos;
  ({int cellX, int cellY, int spanX, int spanY})? _externalHoverCell;
  int? _externalHoverTargetId;
  bool _externalHoverCancel = false;
  bool _externalHoverAppInfo = false;

  bool _allAppsAutoFocusSearch = false;
  bool _isHomeOptionsPopupOpen = false;
  List<ClassroomRoutinePreset> _customPresets = const <ClassroomRoutinePreset>[];
  String? _activeRoutinePresetId;
  bool _isRoutinePresetSheetOpen = false;
  Map<String, dynamic>? _lastPresetBackup;
  bool _isFolderOpen = false;
  double _homeVerticalDragDelta = 0.0;

  final Map<int, GlobalKey> _gridKeys = {};
  final GlobalKey _removeTargetKey = GlobalKey();
  final GlobalKey _appInfoTargetKey = GlobalKey();

  late final ValueNotifier<DateTime> _clockNotifier;
  DateTime get _now => _clockNotifier.value;
  Timer? _clockTimer;

  // BDK-R61-01: `_clockNotifier` previously had no listeners, so the 1-second
  // timer updated the notifier without rebuilding the dashboard. ClockDock
  // (and every other time-dependent widget) only refreshed on some unrelated
  // rebuild and then froze at that timestamp.
  void _onClockChanged() {
    if (mounted) setState(() {});
  }

  static bool _shouldUseVerticalBar(Size size) {
    return size.width > size.height && size.width >= 600.0;
  }

  static LauncherGridOption _recommendedGridOption(
    Size size,
    bool isVerticalBar,
  ) {
    return isVerticalBar
        ? LauncherGridOption.grid15x9
        : LauncherGridOption.grid9x15;
  }

  static ({int cellWidth, int cellHeight}) _computeEngineCellSize(
    Size size,
    LauncherGridOption option,
    bool isVerticalBar,
  ) {
    final usableW = isVerticalBar
        ? (size.width - AospThemeTokens.verticalHotseatWidth - 56.0)
            .clamp(320.0, 2400.0)
        : (size.width - 32.0).clamp(280.0, 720.0);
    final usableH = isVerticalBar
        ? (size.height - 72.0).clamp(280.0, 1600.0)
        : (size.height - 196.0).clamp(360.0, 1200.0);
    final cellW = (usableW / option.columns).clamp(28.0, 144.0).round();
    final cellH = (usableH / option.rows).clamp(28.0, 144.0).round();
    return (cellWidth: cellW, cellHeight: cellH);
  }

  static double _computeResponsiveDisplayScale(
    Size size,
    double devicePixelRatio,
  ) {
    final isVerticalBar = _shouldUseVerticalBar(size);
    double raw;
    if (!isVerticalBar) {
      if (size.width >= 600.0) {
        raw = (size.width / 720.0).clamp(0.95, 1.18);
      } else {
        raw = (size.width / 412.0).clamp(0.86, 1.05);
      }
    } else if (size.width < 900.0 || size.height < 640.0) {
      raw = (size.height / 640.0).clamp(0.78, 0.96);
    } else if (size.width < 1440.0) {
      raw = (size.height / 820.0).clamp(0.92, 1.08);
    } else {
      final scaleW = size.width / 1440.0;
      final scaleH = size.height / 900.0;
      final maxScale = devicePixelRatio >= 2.0 ? 1.85 : 2.25;
      raw = (scaleW < scaleH ? scaleW : scaleH).clamp(1.0, maxScale);
    }
    return (raw * 100.0).roundToDouble() / 100.0;
  }

  bool get _isTeacherMode => widget.bodockManager?.userRole == 'teacher';

  static bool _isDefaultSystemAppItem(LauncherItem item) {
    final pkg = item.packageName?.trim() ?? '';
    final url = item.url?.trim() ?? '';
    return pkg == 'bodock.module.sys-store' ||
        pkg == 'bodock.module.mod-pendock' ||
        url == 'bodock://sys-store' ||
        url == 'bodock://mod-pendock' ||
        url == 'widget://bodock_pendock_shortcut';
  }

  @override
  void initState() {
    super.initState();
    _service = widget.launcherService ?? PlatformLauncherService();
    _engine = widget.engineClient ??
        LauncherEngineClient(seedDefaultSystemApps: !_isTeacherMode);
    _pageController = PageController();
    _allAppsController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _widgetsSheetController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _settings = widget.initialSettings;
    _preferences = widget.initialPreferences;
    if (!_preferences.gridOption.isLandscapeProfile) {
      _portraitGridOption = _preferences.gridOption;
    } else {
      _landscapeGridOption = _preferences.gridOption;
    }
    _clockNotifier = ValueNotifier<DateTime>(
      widget.fixedClock ?? DateTime.now().toUtc().add(const Duration(hours: 9)),
    );
    _clockNotifier.addListener(_onClockChanged);
    if (widget.fixedClock == null) {
      _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          _clockNotifier.value =
              DateTime.now().toUtc().add(const Duration(hours: 9));
        }
      });
    }
    _bootstrap();
    unawaited(_loadRoutinePresetState());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableMotion = bodockDisableAnimationsOf(context);
    _allAppsController.duration =
        disableMotion ? Duration.zero : const Duration(milliseconds: 280);
    _allAppsController.reverseDuration =
        disableMotion ? Duration.zero : const Duration(milliseconds: 200);
    _widgetsSheetController.duration =
        disableMotion ? Duration.zero : const Duration(milliseconds: 280);
    _widgetsSheetController.reverseDuration =
        disableMotion ? Duration.zero : const Duration(milliseconds: 200);
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _clockNotifier.removeListener(_onClockChanged);
    _clockNotifier.dispose();
    _pageController.dispose();
    _allAppsController.dispose();
    _widgetsSheetController.dispose();
    if (widget.engineClient == null) {
      _engine.dispose();
    }
    super.dispose();
  }

  LauncherGridOption get _currentGridOption {
    final state = _workspaceState;
    if (state != null) {
      return LauncherGridOption.fromDimensions(state.countX, state.countY);
    }
    return _preferences.gridOption;
  }

  Future<void> _saveWorkspaceState(
    EngineWorkspaceState state, {
    bool? isLandscape,
  }) {
    final landscape = isLandscape ?? _isVerticalBarLayout;
    return WorkspacePersistenceService.saveStateForOrientation(
      state,
      isLandscape: landscape,
    );
  }

  Future<void> _bootstrap() async {
    var state = await _engine.connect();
    if (!mounted) return;

    final viewportSize = MediaQuery.sizeOf(context);
    final wantsVerticalBar = _shouldUseVerticalBar(viewportSize);
    final targetGrid = _userOverrodeGrid
        ? (wantsVerticalBar ? _landscapeGridOption : _portraitGridOption)
        : _recommendedGridOption(viewportSize, wantsVerticalBar);
    if (wantsVerticalBar) {
      _landscapeGridOption = targetGrid;
    } else {
      _portraitGridOption = targetGrid;
    }

    final savedLayout =
        await WorkspacePersistenceService.loadStateForOrientation(
              isLandscape: wantsVerticalBar,
            ) ??
            await WorkspacePersistenceService.loadRawLayout();
    if (savedLayout != null) {
      final restored = await _engine.restoreSavedLayout(
        savedLayout,
        allowAutoInjectSystemApps: !_isTeacherMode,
      );
      if (restored != null) state = restored;
    } else if (_isTeacherMode) {
      // Teacher home starts with a clean widget-only canvas without default system apps.
      for (final item in [
        ...List<LauncherItem>.from(state.items),
        ...List<LauncherItem>.from(state.hotseatItems),
      ]) {
        if (_isDefaultSystemAppItem(item)) {
          state = await _engine.removeItem(item.id);
        }
      }
    }
    if (!mounted) return;

    if (state.hasVerticalHotseat != wantsVerticalBar ||
        state.countX != targetGrid.columns ||
        state.countY != targetGrid.rows) {
      final cellMetrics =
          _computeEngineCellSize(viewportSize, targetGrid, wantsVerticalBar);
      state = await _engine.initGrid(
        countX: targetGrid.columns,
        countY: targetGrid.rows,
        cellWidth: cellMetrics.cellWidth,
        cellHeight: cellMetrics.cellHeight,
        hotseatCount: targetGrid.hotseatCount,
        hasVerticalHotseat: wantsVerticalBar,
      );
      if (!mounted) return;
    }

    if (savedLayout == null && !_isTeacherMode) {
      final seeded = await HomeScreen.seedClassroomBentoWidgets(
        _engine,
        state,
        widget.bodockManager,
      );
      state = seeded.state;
      if (seeded.seededAny) {
        unawaited(_saveWorkspaceState(state, isLandscape: wantsVerticalBar));
      }
      if (!mounted) return;
    }

    final gridOption =
        LauncherGridOption.fromDimensions(state.countX, state.countY);
    setState(() {
      _workspaceState = state;
      _isVerticalBarLayout = wantsVerticalBar;
      _pendingVerticalBar = wantsVerticalBar;
      _pendingGridOption = gridOption;
      _deviceProfileSynced = true;
      _preferences = _preferences.copyWith(gridOption: gridOption);
      _settings = _settings.copyWith(
        gridColumns: state.countX,
        gridRows: state.countY,
      );
    });
    unawaited(_rescanInstalledAppsIfEmpty());
  }

  void _scheduleDeviceProfileSync(Size mediaSize, bool wantsVerticalBar) {
    if (_workspaceState == null) return;
    final targetGrid = _userOverrodeGrid
        ? (wantsVerticalBar ? _landscapeGridOption : _portraitGridOption)
        : _recommendedGridOption(mediaSize, wantsVerticalBar);
    if (_deviceProfileSynced &&
        _pendingVerticalBar == wantsVerticalBar &&
        _pendingGridOption == targetGrid) {
      return;
    }
    _pendingVerticalBar = wantsVerticalBar;
    _pendingGridOption = targetGrid;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyDeviceProfile(mediaSize, wantsVerticalBar, targetGrid);
    });
  }

  Future<void> _applyDeviceProfile(
    Size mediaSize,
    bool verticalBar,
    LauncherGridOption target,
  ) async {
    final current = _workspaceState;
    if (!mounted || current == null) return;
    if (_pendingVerticalBar != verticalBar || _pendingGridOption != target) {
      return;
    }

    if (verticalBar) {
      _landscapeGridOption = target;
    } else {
      _portraitGridOption = target;
    }

    if (current.hasVerticalHotseat == verticalBar &&
        current.countX == target.columns &&
        current.countY == target.rows) {
      if (_isVerticalBarLayout != verticalBar || !_deviceProfileSynced) {
        setState(() {
          _isVerticalBarLayout = verticalBar;
          _deviceProfileSynced = true;
        });
      }
      return;
    }

    final orientationChanged = current.hasVerticalHotseat != verticalBar;
    if (orientationChanged) {
      await _saveWorkspaceState(current, isLandscape: current.hasVerticalHotseat);
    }

    final cellMetrics = _computeEngineCellSize(mediaSize, target, verticalBar);
    var next = await _engine.initGrid(
      countX: target.columns,
      countY: target.rows,
      cellWidth: cellMetrics.cellWidth,
      cellHeight: cellMetrics.cellHeight,
      hotseatCount: target.hotseatCount,
      hasVerticalHotseat: verticalBar,
    );
    if (orientationChanged) {
      final savedForOrientation =
          await WorkspacePersistenceService.loadStateForOrientation(
        isLandscape: verticalBar,
      );
      if (savedForOrientation != null) {
        final savedCountX = (savedForOrientation['countX'] as num?)?.toInt();
        final savedCountY = (savedForOrientation['countY'] as num?)?.toInt();
        if (savedCountX == target.columns && savedCountY == target.rows) {
          final restored = await _engine.restoreSavedLayout(
            savedForOrientation,
            allowAutoInjectSystemApps: !_isTeacherMode,
          );
          if (restored != null) {
            next = restored;
          }
        }
      }
    }
    if (!mounted ||
        _pendingVerticalBar != verticalBar ||
        _pendingGridOption != target) {
      return;
    }

    var resetPageToZero = false;
    setState(() {
      _workspaceState = next;
      unawaited(_saveWorkspaceState(next, isLandscape: verticalBar));
      _isVerticalBarLayout = verticalBar;
      _deviceProfileSynced = true;
      _resizingItemId = null;
      _activeDraggedId = null;
      _previewResult = null;
      _externalDragItem = null;
      _externalDragPos = null;
      _externalHoverCell = null;
      _externalHoverTargetId = null;
      _externalHoverCancel = false;
      _externalHoverAppInfo = false;
      _settings = _settings.copyWith(
        gridColumns: next.countX,
        gridRows: next.countY,
      );
      _preferences = _preferences.copyWith(
        gridOption: LauncherGridOption.fromDimensions(next.countX, next.countY),
      );
      if (_currentPageIndex >= next.screenOrder.length) {
        _currentPageIndex = 0;
        resetPageToZero = true;
      }
    });
    if (resetPageToZero && _pageController.hasClients) {
      _pageController.jumpToPage(0);
    }
  }

  Future<List<LauncherItem>> _sortAppsWithAospComparator(
    List<LauncherItem> apps,
  ) async {
    if (apps.length <= 1) return apps;
    try {
      final sortedLabels =
          await _engine.sortLabels(apps.map((a) => a.title).toList());
      final byTitle = <String, List<LauncherItem>>{};
      for (final app in apps) {
        byTitle.putIfAbsent(app.title, () => []).add(app);
      }
      final result = <LauncherItem>[];
      for (final label in sortedLabels) {
        final bucket = byTitle[label];
        if (bucket != null && bucket.isNotEmpty) {
          result.add(bucket.removeAt(0));
        }
      }
      for (final leftover in byTitle.values) {
        result.addAll(leftover);
      }
      return result;
    } catch (e) {
      debugPrint(
        '[HomeScreen] AOSP label sort failed, keeping original order: ${BodockErrorSanitizer.sanitize(e)}',
      );
      return apps;
    }
  }

  int get _activeScreenId {
    final screens = _workspaceState?.screenOrder ?? const [0];
    if (_currentPageIndex >= 0 && _currentPageIndex < screens.length) {
      return screens[_currentPageIndex];
    }
    return screens.first;
  }

  bool get _isDragging =>
      _activeDraggedId != null || _externalDragItem != null;

  LauncherItem? get _currentDraggedItem {
    if (_externalDragItem != null) return _externalDragItem;
    if (_activeDraggedId != null) {
      return _workspaceState?.findItemById(_activeDraggedId!);
    }
    return null;
  }

  GlobalKey _gridKeyForScreen(int screenId) {
    return _gridKeys.putIfAbsent(screenId, () => GlobalKey());
  }

  // ---------------------------------------------------------------------------
  // Sheet open / close controls (AOSP All Apps & WidgetsFullSheet)
  // ---------------------------------------------------------------------------

  Future<void> _applyInstalledAppsList(List<LauncherItem> apps) async {
    if (!mounted || apps.isEmpty) return;
    final sortedApps = await _sortAppsWithAospComparator(apps);
    if (!mounted || sortedApps.isEmpty) return;
    setState(() => _installedApps = sortedApps);
  }

  Future<void> _rescanInstalledAppsIfEmpty() async {
    if (_installedApps.isNotEmpty || _rescanningInstalledApps || !mounted) {
      return;
    }
    _rescanningInstalledApps = true;
    try {
      _service.onDesktopAppsRefreshed = (refreshed) {
        unawaited(_applyInstalledAppsList(refreshed));
      };
      final apps = await _service.getInstalledApps();
      await _applyInstalledAppsList(apps);
    } catch (e) {
      debugPrint('[HomeScreen] Lazy installed-apps rescan failed: ${BodockErrorSanitizer.sanitize(e)}');
    } finally {
      _rescanningInstalledApps = false;
    }
  }

  void _openAllAppsDrawer({bool autoFocusSearch = false}) {
    _allAppsPreviousFocus = FocusManager.instance.primaryFocus;
    if (_installedApps.isEmpty) {
      unawaited(_rescanInstalledAppsIfEmpty());
    }
    if (_resizingItemId != null) {
      setState(() => _resizingItemId = null);
    }
    if (_widgetsSheetController.value > 0) {
      _widgetsSheetController.reverse();
    }
    setState(() => _allAppsAutoFocusSearch = autoFocusSearch);
    widget.onAllAppsVisibilityChanged?.call(true);
    _allAppsController.forward();
  }

  void _closeAllAppsDrawer() {
    FocusManager.instance.primaryFocus?.unfocus();
    FocusScope.of(context).unfocus();
    _allAppsController.reverse();
    final previous = _allAppsPreviousFocus;
    _allAppsPreviousFocus = null;
    if (previous != null && previous.canRequestFocus) {
      previous.requestFocus();
    }
    widget.onAllAppsVisibilityChanged?.call(false);
    widget.onAllAppsClosed?.call();
  }

  void _openWidgetsPickerSheet() {
    _widgetsSheetPreviousFocus = FocusManager.instance.primaryFocus;
    if (_resizingItemId != null) {
      setState(() => _resizingItemId = null);
    }
    if (_allAppsController.value > 0) {
      _allAppsController.reverse();
      widget.onAllAppsVisibilityChanged?.call(false);
    }
    _widgetsSheetController.forward();
  }

  void _closeWidgetsPickerSheet() {
    FocusScope.of(context).unfocus();
    _widgetsSheetController.reverse();
    final previous = _widgetsSheetPreviousFocus;
    _widgetsSheetPreviousFocus = null;
    if (previous != null && previous.canRequestFocus) {
      previous.requestFocus();
    }
  }

  // ---------------------------------------------------------------------------
  // Item interactions: Launch, Folder (from icon origin), App Info, Remove, Resize
  // ---------------------------------------------------------------------------

  Future<void> _handleTapItem(LauncherItem item, {Rect? originRect}) async {
    if (_resizingItemId != null) {
      setState(() => _resizingItemId = null);
      return;
    }
    if (item.isFolder) {
      await _openFolderDialog(item, originRect: originRect);
      return;
    }
    final itemUrl = item.url?.trim();
    if (itemUrl != null && itemUrl.toLowerCase().startsWith('bodock://')) {
      var modId = itemUrl.substring('bodock://'.length).trim();
      final qIdx = modId.indexOf('?');
      if (qIdx >= 0) modId = modId.substring(0, qIdx);
      final atIdx = modId.indexOf('@');
      if (atIdx >= 0) modId = modId.substring(0, atIdx);
      modId = BodockModuleLauncher.normalizeModuleId(modId);
      if (modId == 'store' || modId == 'sys-store') {
        widget.onOpenBodockStore?.call();
      } else if (modId.isNotEmpty) {
        widget.onOpenBodockModule?.call(modId);
      }
      return;
    }
    final pkg = item.packageName?.trim();
    if (pkg != null && pkg.startsWith('bodock.module.')) {
      var modId = pkg.substring('bodock.module.'.length).trim();
      final atIdx = modId.indexOf('@');
      if (atIdx >= 0) modId = modId.substring(0, atIdx);
      modId = BodockModuleLauncher.normalizeModuleId(modId);
      if (modId == 'store' || modId == 'sys-store') {
        widget.onOpenBodockStore?.call();
      } else if (modId.isNotEmpty) {
        widget.onOpenBodockModule?.call(modId);
      }
      return;
    }
    final wk = item.widgetKind;
    if (wk != null && wk.startsWith('bodock_')) {
      if (_openWidgetTarget(wk)) return;
    }
    final launched = await _service.launchItem(item);
    if (!mounted || launched) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(item.title),
        duration: const Duration(milliseconds: 1400),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  bool _openWidgetTarget(String widgetKind) {
    if (widgetKind.startsWith('bodock_mod/')) {
      final modId = widgetKind.substring('bodock_mod/'.length).trim();
      if (modId.isNotEmpty) {
        widget.onOpenBodockModule?.call(modId);
        return true;
      }
    }
    final targetMod = switch (widgetKind) {
      'bodock_big_clock' ||
      'bodock_clock_giant' ||
      'bodock_remaining_time' =>
        'mod-clock',
      'bodock_daily_timetable' ||
      'bodock_timetable_today' ||
      'bodock_current_class' =>
        'mod-timetable',
      'bodock_meal_today' ||
      'bodock_meal_daily' ||
      'bodock_meal_tomorrow' =>
        'mod-meal',
      'bodock_cloud_storage' || 'bodock_teacher_otp' => 'mod-cloud',
      'bodock_random_picker' => 'mod-randomdock',
      'bodock_pendock_shortcut' => 'mod-pendock',
      'bodock_assessment_list' => 'mod-assessment',
      'bodock_teacher_timetable' => 'mod-teacher',
      'bodock_teacher_mealcall' => 'mod-mealcall-teacher',
      'bodock_teacher_msg' => 'mod-msgdock-teacher',
      _ => null,
    };
    if (targetMod != null) {
      widget.onOpenBodockModule?.call(targetMod);
      return true;
    }
    return false;
  }

  Future<void> _handleAppInfo(LauncherItem item) async {
    final opened = await _service.openAppInfo(item.packageName);
    if (!mounted || opened) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _settings.folderBackground,
        shape: RoundedRectangleBorder(
          borderRadius:
              BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
        ),
        title: Row(
          children: [
            LauncherIcon(
              item: item,
              showLabel: false,
              iconSize: 40,
              isDarkSurface: _settings.isDarkSurface,
              onTap: () {},
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.title,
                style: TextStyle(
                  color: _settings.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '앱 정보',
              style: TextStyle(
                color: _settings.primaryColor,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.packageName ?? item.url ?? 'com.android.launcher3',
              style: TextStyle(
                color: _settings.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleUninstallApp(LauncherItem item) async {
    String? modId;
    final url = item.url?.trim() ?? '';
    final pkg = item.packageName?.trim() ?? '';
    if (url.toLowerCase().startsWith('bodock://')) {
      modId = BodockModuleLauncher.normalizeModuleId(
        url.substring('bodock://'.length).split('?').first.split('@').first,
      );
    } else if (pkg.startsWith('bodock.module.')) {
      modId = BodockModuleLauncher.normalizeModuleId(
        pkg.substring('bodock.module.'.length).split('@').first,
      );
    }
    if (modId != null && modId.isNotEmpty && widget.bodockManager != null) {
      final manifest = widget.bodockManager!.findModuleById(modId);
      if (manifest != null && manifest.isThirdParty) {
        try {
          await widget.bodockManager!.uninstallModule(modId);
          final currentState = _workspaceState;
          if (currentState != null) {
            var nextState = currentState;
            for (final wItem in currentState.items) {
              final wUrl = wItem.url?.trim() ?? '';
              final wPkg = wItem.packageName?.trim() ?? '';
              if (wUrl == 'bodock://$modId' || wUrl == 'widget://bodock_mod/$modId' || wPkg == 'bodock.module.$modId') {
                nextState = await _engine.removeItem(wItem.id);
              }
            }
            if (mounted) {
              setState(() => _workspaceState = nextState);
              unawaited(_saveWorkspaceState(nextState));
            }
          }
        } catch (e) {
          debugPrint(
            '[HomeScreen] third-party module uninstall failed ($modId): ${BodockErrorSanitizer.sanitize(e)}',
          );
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${item.title} 모듈을 삭제하지 못했습니다.'),
              duration: const Duration(milliseconds: 2400),
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${item.title} 서드파티 모듈을 삭제했습니다.'),
            duration: const Duration(milliseconds: 2000),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }
    final launched = await _service.uninstallApp(item.packageName);
    if (!mounted) return;
    if (launched) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${item.title} 앱 삭제는 현재 OS의 시스템 설정(앱 및 기능 / 응용 프로그램)에서 진행해 주세요.',
        ),
        duration: const Duration(milliseconds: 2400),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  LauncherVisualSettings _effectiveSettingsFor(
    Size mediaSize,
    double devicePixelRatio,
  ) {
    final scale = _computeResponsiveDisplayScale(mediaSize, devicePixelRatio);
    if (scale == _settings.displayScale) return _settings;
    return _settings.copyWith(displayScale: scale);
  }

  /// Opens `FolderDialog` using AOSP `FolderAnimationManager.java` transition
  /// (`200ms` scale + translate directly from the tapped `FolderIcon`'s rect).
  Future<void> _openFolderDialog(
    LauncherItem folder, {
    Rect? originRect,
  }) async {
    // BDK-R50-07: a double tap must not stack two folder dialogs.
    if (_isFolderOpen) return;
    final effectiveSettings = _effectiveSettingsFor(
      MediaQuery.sizeOf(context),
      MediaQuery.devicePixelRatioOf(context),
    );
    final previousFocus = FocusManager.instance.primaryFocus;
    final disableMotion = bodockDisableAnimationsOf(context);
    _isFolderOpen = true;
    try {
      await showGeneralDialog<void>(
        context: context,
      barrierDismissible: true,
      barrierLabel: '폴더 닫기',
      barrierColor: Colors.black54,
      transitionDuration: bodockMotionDuration(
        context,
        AospThemeTokens.folderExpandDuration,
      ),
      pageBuilder: (dialogContext, _, _) => FolderDialog(
        folder: folder,
        settings: effectiveSettings,
        showNotificationDots: _preferences.notificationDots,
        onLaunchItem: _handleTapItem,
        onRemoveChild: (child) async {
          try {
            final next = await _engine.removeItem(child.id);
            if (mounted) {
              setState(() => _workspaceState = next); unawaited(_saveWorkspaceState(next));
            }
          } catch (e) {
            debugPrint(
              '[HomeScreen] folder child remove failed (${child.id}): ${BodockErrorSanitizer.sanitize(e)}',
            );
          }
        },
        onRenameFolder: (newTitle) async {
          try {
            final next = await _engine.renameFolder(
              folderId: folder.id,
              title: newTitle,
            );
            if (mounted) {
              setState(() => _workspaceState = next); unawaited(_saveWorkspaceState(next));
            }
          } catch (e) {
            debugPrint(
              '[HomeScreen] folder rename failed (${folder.id}): ${BodockErrorSanitizer.sanitize(e)}',
            );
          }
        },
      ),
      transitionBuilder:
          (dialogContext, animation, secondaryAnimation, child) {
        if (disableMotion) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final screenSize = MediaQuery.sizeOf(dialogContext);
        final screenCenter =
            Offset(screenSize.width / 2, screenSize.height / 2);
        final startOffset = originRect != null
            ? (originRect.center - screenCenter)
            : Offset.zero;
        final t = curved.value;
        final dx = startOffset.dx * (1.0 - t);
        final dy = startOffset.dy * (1.0 - t);
        final scale = 0.28 + 0.72 * t;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(dx, dy),
            child: Transform.scale(
              scale: scale,
              child: child,
            ),
          ),
        );
      },
      );
    } finally {
      _isFolderOpen = false;
      if (mounted && previousFocus != null && previousFocus.canRequestFocus) {
        previousFocus.requestFocus();
      }
    }
  }

  Future<void> _removeItem(LauncherItem item) async {
    final url = item.url?.trim() ?? '';
    if (url.startsWith('android-widget://')) {
      final rawId = url.substring('android-widget://'.length).split('?').first;
      final appWidgetId = int.tryParse(rawId);
      if (appWidgetId != null && appWidgetId > 0) {
        unawaited(_service.deleteAppWidget(appWidgetId));
      }
    }
    final next = await _engine.removeItem(item.id);
    if (!mounted) return;
    setState(() {
      _workspaceState = next;
      unawaited(_saveWorkspaceState(next));
      _activeDraggedId = null;
      _previewResult = null;
      if (_resizingItemId == item.id) {
        _resizingItemId = null;
      }
    });
  }

  Future<void> _resizeWidgetByDelta(
    LauncherItem item,
    int deltaX,
    int deltaY,
  ) async {
    if (deltaX == 0 && deltaY == 0) return;
    if (_isResizingBusy) {
      final pending = _pendingResizeDelta;
      if (pending != null && pending.itemId == item.id) {
        _pendingResizeDelta = (
          itemId: item.id,
          deltaX: pending.deltaX + deltaX,
          deltaY: pending.deltaY + deltaY,
        );
      } else {
        _pendingResizeDelta = (
          itemId: item.id,
          deltaX: deltaX,
          deltaY: deltaY,
        );
      }
      _pendingResizeBounds = null;
      return;
    }

    _isResizingBusy = true;
    _pendingResizeDelta = (
      itemId: item.id,
      deltaX: deltaX,
      deltaY: deltaY,
    );
    await _drainResizeQueue();
  }

  Future<void> _resizeWidgetBounds(
    LauncherItem item,
    int cellX,
    int cellY,
    int spanX,
    int spanY,
  ) async {
    if (_isResizingBusy) {
      _pendingResizeBounds = (
        itemId: item.id,
        cellX: cellX,
        cellY: cellY,
        spanX: spanX,
        spanY: spanY,
      );
      _pendingResizeDelta = null;
      return;
    }

    _isResizingBusy = true;
    _pendingResizeBounds = (
      itemId: item.id,
      cellX: cellX,
      cellY: cellY,
      spanX: spanX,
      spanY: spanY,
    );
    await _drainResizeQueue();
  }

  Future<void> _drainResizeQueue() async {
    try {
      while (mounted &&
          (_pendingResizeBounds != null || _pendingResizeDelta != null)) {
        final state = _workspaceState;
        if (state == null) break;

        final boundsOp = _pendingResizeBounds;
        if (boundsOp != null) {
          _pendingResizeBounds = null;
          final latest = state.findItemById(boundsOp.itemId);
          if (latest != null) {
            final nextSpanX = boundsOp.spanX.clamp(1, state.countX);
            final nextSpanY = boundsOp.spanY.clamp(1, state.countY);
            final nextCellX =
                boundsOp.cellX.clamp(0, state.countX - nextSpanX);
            final nextCellY =
                boundsOp.cellY.clamp(0, state.countY - nextSpanY);
            if (nextCellX != latest.cellX ||
                nextCellY != latest.cellY ||
                nextSpanX != latest.spanX ||
                nextSpanY != latest.spanY) {
              final next = await _engine.resizeItemBounds(
                itemId: latest.id,
                cellX: nextCellX,
                cellY: nextCellY,
                spanX: nextSpanX,
                spanY: nextSpanY,
              );
              if (!mounted) break;
              setState(() => _workspaceState = next);
              unawaited(_saveWorkspaceState(next));
            }
          }
          continue;
        }

        final deltaOp = _pendingResizeDelta;
        if (deltaOp != null) {
          _pendingResizeDelta = null;
          final latest = state.findItemById(deltaOp.itemId);
          if (latest != null) {
            final nextSpanX =
                (latest.spanX + deltaOp.deltaX).clamp(1, state.countX);
            final nextSpanY =
                (latest.spanY + deltaOp.deltaY).clamp(1, state.countY);
            if (nextSpanX != latest.spanX || nextSpanY != latest.spanY) {
              final next = await _engine.resizeItem(
                itemId: latest.id,
                spanX: nextSpanX,
                spanY: nextSpanY,
              );
              if (!mounted) break;
              setState(() => _workspaceState = next);
              unawaited(_saveWorkspaceState(next));
            }
          }
        }
      }
    } finally {
      _isResizingBusy = false;
      _pendingResizeDelta = null;
      _pendingResizeBounds = null;
    }
  }

  // ---------------------------------------------------------------------------
  // Workspace drag-to-reorder & drag-to-folder
  // ---------------------------------------------------------------------------

  Future<void> _handleDragPreview(
    LauncherItem item,
    int screenId,
    int pixelX,
    int pixelY,
  ) async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 9));
    if (now.difference(_lastPreviewAt).inMilliseconds < 40) {
      return;
    }
    _lastPreviewAt = now;
    final preview = await _engine.previewReorder(
      itemId: item.id,
      targetScreenId: screenId,
      pixelX: pixelX,
      pixelY: pixelY,
    );
    if (!mounted || _activeDraggedId != item.id) return;
    setState(() => _previewResult = preview);
  }

  Future<void> _handleDragCommit(
    LauncherItem item,
    int screenId,
    int pixelX,
    int pixelY,
  ) async {
    final next = await _engine.commitReorder(
      itemId: item.id,
      targetScreenId: screenId,
      pixelX: pixelX,
      pixelY: pixelY,
    );
    if (!mounted) return;
    setState(() {
      _workspaceState = next; unawaited(_saveWorkspaceState(next));
      _activeDraggedId = null;
      _previewResult = null;
    });
  }

  Future<void> _handleDropOnItem(
    LauncherItem targetItem,
    LauncherItem draggedItem,
  ) async {
    final next = await _engine.dropOnItem(
      targetItemId: targetItem.id,
      draggedItemId: draggedItem.id,
      title: targetItem.isFolder ? targetItem.title : '폴더',
    );
    if (!mounted) return;
    setState(() {
      _workspaceState = next; unawaited(_saveWorkspaceState(next));
      _activeDraggedId = null;
      _previewResult = null;
    });
  }

  // ---------------------------------------------------------------------------
  // External Drag-to-Home (All Apps / Widgets Picker -> Workspace cell)
  // Mirrors AOSP Workspace.beginDragShared (ALL_APPS -> SPRING_LOADED).
  // ---------------------------------------------------------------------------

  void _startExternalDrag(LauncherItem item, Offset globalPos) {
    FocusScope.of(context).unfocus();
    _allAppsController.animateBack(
      0.0,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
    );
    _widgetsSheetController.animateBack(
      0.0,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
    );

    setState(() {
      _resizingItemId = null;
      _externalDragItem = item;
      _externalDragPos = globalPos;
      _externalHoverCancel = false;
      _externalHoverAppInfo = false;
    });
    _updateExternalDragHover(globalPos);
  }

  bool _isPointInsideKey(GlobalKey key, Offset globalPos) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final topLeft = box.localToGlobal(Offset.zero);
    final rect = (topLeft & box.size).inflate(12);
    return rect.contains(globalPos);
  }

  void _updateExternalDragHover(Offset globalPos) {
    final dragged = _externalDragItem;
    final state = _workspaceState;
    if (dragged == null || state == null) return;

    final overCancel = _isPointInsideKey(_removeTargetKey, globalPos);
    final overAppInfo =
        !dragged.isWidget && _isPointInsideKey(_appInfoTargetKey, globalPos);

    ({int cellX, int cellY, int spanX, int spanY})? hoverCell;
    int? hoverTargetId;

    if (!overCancel && !overAppInfo) {
      final screenId = _activeScreenId;
      final gridBox =
          _gridKeyForScreen(screenId).currentContext?.findRenderObject()
              as RenderBox?;
      if (gridBox != null && gridBox.hasSize) {
        final local = gridBox.globalToLocal(globalPos);
        final rect = Offset.zero & gridBox.size;
        if (rect.inflate(16).contains(local)) {
          final countX = state.countX;
          final countY = state.countY;
          final grid = LauncherGridOption.fromDimensions(countX, countY);
          final baseSpanX =
              !dragged.isWidget && grid.isFineGrid ? 2 : dragged.spanX;
          final baseSpanY =
              !dragged.isWidget && grid.isFineGrid ? 2 : dragged.spanY;
          final spanX = baseSpanX.clamp(1, countX);
          final spanY = baseSpanY.clamp(1, countY);
          final cellW = gridBox.size.width / countX;
          final cellH = gridBox.size.height / countY;

          final rawX = ((local.dx / cellW) - (spanX / 2.0))
              .round()
              .clamp(0, countX - spanX);
          final rawY = ((local.dy / cellH) - (spanY / 2.0))
              .round()
              .clamp(0, countY - spanY);
          hoverCell = (cellX: rawX, cellY: rawY, spanX: spanX, spanY: spanY);

          if (!dragged.isWidget && !dragged.isFolder) {
            final pointerCellX =
                (local.dx / cellW).floor().clamp(0, countX - 1);
            final pointerCellY =
                (local.dy / cellH).floor().clamp(0, countY - 1);
            for (final candidate in state.itemsForScreen(screenId)) {
              if (candidate.isWidget) continue;
              final inBounds = pointerCellX >= candidate.cellX &&
                  pointerCellX < candidate.cellX + candidate.spanX &&
                  pointerCellY >= candidate.cellY &&
                  pointerCellY < candidate.cellY + candidate.spanY;
              if (inBounds) {
                final cx = (candidate.cellX + candidate.spanX / 2.0) * cellW;
                final cy = (candidate.cellY + candidate.spanY / 2.0) * cellH;
                if ((local.dx - cx).abs() <= cellW * candidate.spanX * 0.36 &&
                    (local.dy - cy).abs() <= cellH * candidate.spanY * 0.36) {
                  hoverTargetId = candidate.id;
                }
                break;
              }
            }
          }
        }
      }
    }

    setState(() {
      _externalDragPos = globalPos;
      _externalHoverCancel = overCancel;
      _externalHoverAppInfo = overAppInfo;
      _externalHoverCell = hoverCell;
      _externalHoverTargetId = hoverTargetId;
    });
  }

  Future<void> _finishExternalDrag(Offset globalPos) async {
    final dragged = _externalDragItem;
    if (dragged == null) return;

    _updateExternalDragHover(globalPos);
    final cancel = _externalHoverCancel;
    final openInfo = _externalHoverAppInfo;
    final targetId = _externalHoverTargetId;
    final cell = _externalHoverCell;
    final screenId = _activeScreenId;

    setState(() {
      _externalDragItem = null;
      _externalDragPos = null;
      _externalHoverCell = null;
      _externalHoverTargetId = null;
      _externalHoverCancel = false;
      _externalHoverAppInfo = false;
    });

    if (cancel) return;
    if (openInfo) {
      await _handleAppInfo(dragged);
      return;
    }

    if (targetId != null) {
      final target = _workspaceState?.findItemById(targetId);
      if (target != null && target.isFolder) {
        final next = await _engine.addToFolder(
          folderId: target.id,
          title: dragged.title,
          packageName: dragged.packageName,
          url: dragged.url,
          iconBase64: dragged.iconBase64,
          itemType: dragged.itemType,
          colorValue: dragged.colorValue,
        );
        if (mounted) setState(() => _workspaceState = next); unawaited(_saveWorkspaceState(next));
        return;
      }
      if (target != null && !target.isWidget) {
        final prevIds =
            (_workspaceState?.items ?? const []).map((e) => e.id).toSet();
        final iconSpan = _currentGridOption.isFineGrid ? 2 : 1;
        final addedState = await _engine.addItem(
          title: dragged.title,
          itemType: dragged.itemType,
          screenId: screenId,
          spanX: iconSpan,
          spanY: iconSpan,
          packageName: dragged.packageName,
          url: dragged.url,
          iconBase64: dragged.iconBase64,
          colorValue: dragged.colorValue,
        );
        final created = addedState.items
            .where((e) => !prevIds.contains(e.id))
            .fold<LauncherItem?>(
              null,
              (best, item) =>
                  best == null || item.id > best.id ? item : best,
            );
        if (created != null) {
          final folderState = await _engine.dropOnItem(
            targetItemId: target.id,
            draggedItemId: created.id,
            title: '폴더',
          );
          if (mounted) {
            setState(() => _workspaceState = folderState);
            unawaited(_saveWorkspaceState(folderState));
          }
          return;
        }
        if (mounted) {
          setState(() => _workspaceState = addedState);
          unawaited(_saveWorkspaceState(addedState));
        }
        return;
      }
    }

    if (cell != null) {
      final next = await _engine.addItemAtCell(
        title: dragged.title,
        itemType: dragged.itemType,
        screenId: screenId,
        cellX: cell.cellX,
        cellY: cell.cellY,
        spanX: cell.spanX,
        spanY: cell.spanY,
        packageName: dragged.packageName,
        url: dragged.url,
        iconBase64: dragged.iconBase64,
        colorValue: dragged.colorValue,
      );
      if (mounted) setState(() => _workspaceState = next); unawaited(_saveWorkspaceState(next));
    }
  }

  void _cancelExternalDrag() {
    if (_externalDragItem == null) return;
    setState(() {
      _externalDragItem = null;
      _externalDragPos = null;
      _externalHoverCell = null;
      _externalHoverTargetId = null;
      _externalHoverCancel = false;
      _externalHoverAppInfo = false;
    });
  }

  // ---------------------------------------------------------------------------
  // Popups & Navigation (OptionsPopupView, PopupContainerWithArrow, Settings)
  // ---------------------------------------------------------------------------

  Future<void> _loadRoutinePresetState() async {
    final custom = await WorkspacePersistenceService.loadCustomPresets();
    final backup = await WorkspacePersistenceService.loadUndoBackup(
      isLandscape: _isVerticalBarLayout,
    );
    if (!mounted) return;
    setState(() {
      _customPresets = custom;
      if (backup != null) {
        _lastPresetBackup ??= backup;
      }
    });
  }

  Set<String>? _installedPresetModuleIds() {
    final manager = widget.bodockManager;
    if (manager == null) return null;
    final ids = <String>{};
    for (final mod in manager.installedModules) {
      ids.add(PresetItemSpec.normalizePresetModuleId(mod.id));
    }
    return ids;
  }

  void _showRoutineFeedback(String message, {Duration duration = const Duration(seconds: 3)}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(24, 0, 24, 72),
        duration: duration,
        content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Future<void> _openRoutinePresetSheet() async {
    if (!mounted || _isRoutinePresetSheetOpen) return;
    _isRoutinePresetSheetOpen = true;
    final previousFocus = kIsWeb ? null : FocusManager.instance.primaryFocus;
    try {
      if (_resizingItemId != null) {
        setState(() => _resizingItemId = null);
      }
      final isLandscape = _workspaceState != null
          ? _workspaceState!.countX > _workspaceState!.countY
          : _isVerticalBarLayout;
      final results = await Future.wait<Object?>([
        WorkspacePersistenceService.loadCustomPresets().timeout(
          const Duration(seconds: 2),
          onTimeout: () => _customPresets,
        ),
        WorkspacePersistenceService.loadUndoBackup(
          isLandscape: isLandscape,
        ).timeout(
          const Duration(seconds: 2),
          onTimeout: () => _lastPresetBackup,
        ),
      ]);
      final custom = results[0] as List<ClassroomRoutinePreset>;
      final savedBackup = results[1] as Map<String, dynamic>?;
      if (!mounted) return;
      setState(() {
        _customPresets = custom;
        _lastPresetBackup = savedBackup;
      });
      FocusManager.instance.primaryFocus?.unfocus();
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        enableDrag: !kIsWeb,
        isScrollControlled: true,
        sheetAnimationStyle: bodockSheetAnimationStyle(context),
        backgroundColor: Colors.transparent,
        builder: (modalCtx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(modalCtx).height * 0.85,
            ),
            child: StatefulBuilder(
              builder: (sheetCtx, setSheetState) => RoutinePresetSheet(
                builtInPresets: ClassroomRoutinePreset.builtInPresets,
                customPresets: _customPresets,
                installedModuleIds: _installedPresetModuleIds(),
                isTeacherMode: _isTeacherMode,
                canUndo: _lastPresetBackup != null,
                activePresetId: _activeRoutinePresetId,
                onApplyPreset: _applyRoutinePreset,
                onSaveCurrentAsPreset: (name) async {
                  await _saveCurrentAsCustomPreset(name);
                  if (sheetCtx.mounted) setSheetState(() {});
                },
                onRenameCustomPreset: (preset, newName) async {
                  await _renameCustomPreset(preset, newName);
                  if (sheetCtx.mounted) setSheetState(() {});
                },
                onDeleteCustomPreset: (preset) async {
                  await _deleteCustomPreset(preset);
                  if (sheetCtx.mounted) setSheetState(() {});
                },
                onUndoLastApply: _undoLastPresetApply,
              ),
            ),
          ),
        ),
      );
    } catch (e) {
      debugPrint(
        '[HomeScreen] routine preset sheet failed to open: ${BodockErrorSanitizer.sanitize(e)}',
      );
      _showRoutineFeedback('수업 루틴 프리셋을 열지 못했습니다. 다시 시도해 주세요.');
    } finally {
      _isRoutinePresetSheetOpen = false;
      if (!kIsWeb &&
          mounted &&
          previousFocus != null &&
          previousFocus.canRequestFocus &&
          !previousFocus.hasFocus) {
        previousFocus.requestFocus();
      }
    }
  }

  Future<void> _applyRoutinePreset(ClassroomRoutinePreset preset) async {
    final current = _workspaceState;
    if (current == null) {
      _showRoutineFeedback('홈 화면을 불러오는 중입니다. 잠시 후 다시 시도해 주세요.');
      return;
    }

    final isLandscape = current.countX > current.countY;
    final backup = WorkspacePersistenceService.encodeState(current);

    final plan = preset.resolveForGrid(
      targetCountX: current.countX,
      targetCountY: current.countY,
      hasVerticalHotseat: current.hasVerticalHotseat,
      hotseatCount: current.hotseatCount,
      installedModuleIds: _installedPresetModuleIds(),
      isTeacherMode: _isTeacherMode,
    );

    final next = await _engine.restoreSavedLayout(
      plan.restoreMap,
      allowAutoInjectSystemApps: false,
    );
    if (!mounted) return;
    if (next == null) {
      _showRoutineFeedback("'${preset.name}' 수업 루틴을 적용하지 못했습니다.");
      return;
    }

    _lastPresetBackup = backup;
    await WorkspacePersistenceService.saveUndoBackup(
      current,
      isLandscape: isLandscape,
    );
    if (!mounted) return;

    setState(() {
      _workspaceState = next;
      _activeRoutinePresetId = preset.id;
      _resizingItemId = null;
      _activeDraggedId = null;
      _previewResult = null;
      if (_currentPageIndex >= next.screenOrder.length) {
        _currentPageIndex = 0;
        if (_pageController.hasClients) {
          _pageController.jumpToPage(0);
        }
      }
    });
    unawaited(_saveWorkspaceState(next, isLandscape: isLandscape));

    final skipped = plan.skippedModuleCount;
    final msg = skipped > 0
        ? "'${preset.name}' 적용됨 (미설치 모듈 $skipped개 제외)"
        : "'${preset.name}' 수업 루틴이 적용되었습니다.";
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(24, 0, 24, 72),
        duration: const Duration(seconds: 6),
        persist: false,
        content: Text(msg, maxLines: 2, overflow: TextOverflow.ellipsis),
        action: SnackBarAction(
          label: '되돌리기',
          onPressed: () => unawaited(_undoLastPresetApply()),
        ),
      ),
    );
  }

  Future<void> _undoLastPresetApply() async {
    final isLandscape = _workspaceState != null
        ? _workspaceState!.countX > _workspaceState!.countY
        : _isVerticalBarLayout;
    final backup = _lastPresetBackup ??
        await WorkspacePersistenceService.loadUndoBackup(
          isLandscape: isLandscape,
        );
    if (backup == null) {
      _showRoutineFeedback('되돌릴 이전 화면 배치가 없습니다.');
      return;
    }

    final restored = await _engine.restoreSavedLayout(
      backup,
      allowAutoInjectSystemApps: false,
    );
    if (!mounted) return;
    if (restored == null) {
      _showRoutineFeedback('이전 화면 배치로 되돌리지 못했습니다.');
      return;
    }

    setState(() {
      _workspaceState = restored;
      _activeRoutinePresetId = null;
      _lastPresetBackup = null;
      _resizingItemId = null;
      if (_currentPageIndex >= restored.screenOrder.length) {
        _currentPageIndex = 0;
        if (_pageController.hasClients) {
          _pageController.jumpToPage(0);
        }
      }
    });
    unawaited(_saveWorkspaceState(restored, isLandscape: isLandscape));
    unawaited(WorkspacePersistenceService.clearUndoBackup(
      isLandscape: isLandscape,
    ));

    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(24, 0, 24, 72),
        duration: Duration(seconds: 3),
        content: Text('이전 화면 배치로 되돌렸습니다.'),
      ),
    );
  }

  Future<void> _saveCurrentAsCustomPreset(String name) async {
    final current = _workspaceState;
    if (current == null || name.trim().isEmpty) return;
    final preset = ClassroomRoutinePreset.fromWorkspaceState(
      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      state: current,
    );
    await WorkspacePersistenceService.saveCustomPreset(preset);
    final updated = await WorkspacePersistenceService.loadCustomPresets();
    if (!mounted) return;
    setState(() {
      _customPresets = updated;
      _activeRoutinePresetId = preset.id;
    });
    _showRoutineFeedback("'${preset.name}' 프리셋이 저장되었습니다.");
  }

  Future<void> _renameCustomPreset(
    ClassroomRoutinePreset preset,
    String newName,
  ) async {
    await WorkspacePersistenceService.renameCustomPreset(preset.id, newName);
    final updated = await WorkspacePersistenceService.loadCustomPresets();
    if (!mounted) return;
    setState(() => _customPresets = updated);
  }

  Future<void> _deleteCustomPreset(ClassroomRoutinePreset preset) async {
    await WorkspacePersistenceService.deleteCustomPreset(preset.id);
    final updated = await WorkspacePersistenceService.loadCustomPresets();
    if (!mounted) return;
    setState(() {
      _customPresets = updated;
      if (_activeRoutinePresetId == preset.id) {
        _activeRoutinePresetId = null;
      }
    });
    _showRoutineFeedback("'${preset.name}' 프리셋이 삭제되었습니다.");
  }

  Future<void> _handleEmptySpaceMenu(Offset globalPos) async {
    if (_resizingItemId != null) {
      setState(() => _resizingItemId = null);
      return;
    }
    if (_isHomeOptionsPopupOpen) return;
    _isHomeOptionsPopupOpen = true;
    HomeOptionAction? action;
    try {
      action = await showHomeOptionsPopup(context, globalPos, _settings);
    } finally {
      _isHomeOptionsPopupOpen = false;
    }
    if (!mounted || action == null) return;
    final selected = action;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (selected) {
        case HomeOptionAction.bodockSettings:
          widget.onOpenBodockSettings?.call();
        case HomeOptionAction.changeWallpaper:
          widget.onPickWallpaper?.call();
        case HomeOptionAction.wallpaperAndStyle:
          _openWallpaperStyleSheet();
        case HomeOptionAction.routinePresets:
          unawaited(_openRoutinePresetSheet());
      case HomeOptionAction.widgets:
          _openWidgetsPickerSheet();
        case HomeOptionAction.homeSettings:
          _openHomeSettingsScreen();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _handleItemContextMenu(
    LauncherItem item,
    Offset globalPos, {
    BuildContext? anchorContext,
  }) async {
    final action = await showItemContextPopup(
      context,
      globalPos,
      item,
      _settings,
      anchorContext: anchorContext,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case ItemOptionAction.pinToDock:
        await _pinItemToDock(item);
      case ItemOptionAction.appInfo:
        await _handleAppInfo(item);
      case ItemOptionAction.uninstall:
        await _handleUninstallApp(item);
      case ItemOptionAction.resize:
        setState(() => _resizingItemId = item.id);
      case ItemOptionAction.remove:
        await _removeItem(item);
    }
  }

  Future<void> _pinItemToDock(LauncherItem item) async {
    final hotseat = _workspaceState?.hotseatItems ?? const <LauncherItem>[];
    final usedRanks = hotseat.map((e) => e.rank).toSet();
    var nextRank = 0;
    while (usedRanks.contains(nextRank)) {
      nextRank++;
    }
    final next = await _engine.addItemAtCell(
      title: item.title,
      itemType: item.itemType,
      screenId: nextRank,
      cellX: nextRank,
      cellY: 0,
      container: AospFavorites.containerHotseat,
      rank: nextRank,
      packageName: item.packageName,
      url: item.url,
      iconBase64: item.iconBase64,
      colorValue: item.colorValue,
    );
    if (!mounted) return;
    setState(() => _workspaceState = next);
    await _saveWorkspaceState(next);
  }

  void _openWallpaperStyleSheet() {
    final previousFocus = FocusManager.instance.primaryFocus;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      sheetAnimationStyle: bodockSheetAnimationStyle(context),
      backgroundColor: Colors.transparent,
      builder: (context) => WallpaperStyleSheet(
        settings: _settings,
        onSettingsChanged: (updated) => setState(() => _settings = updated),
      ),
    ).whenComplete(() {
      if (mounted && previousFocus != null && previousFocus.canRequestFocus) {
        previousFocus.requestFocus();
      }
    });
  }

  Future<void> _openHomeSettingsScreen() async {
    final backend = _workspaceState?.backend ?? EngineBackend.standaloneFallback;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => HomeSettingsScreen(
          settings: _settings,
          preferences: _preferences,
          backend: backend,
          lowSpecMode: widget.bodockManager?.lowSpecMode ?? false,
          onLowSpecModeChanged: widget.bodockManager == null
              ? null
              : (v) => unawaited(widget.bodockManager!.setLowSpecMode(v)),
          onPreferencesChanged: (updated) {
            if (mounted) {
              setState(() => _preferences = updated);
            }
          },
          onGridChanged: (cols, rows) async {
            final chosen = LauncherGridOption.fromDimensions(cols, rows);
            _userOverrodeGrid = true;
            _pendingGridOption = chosen;
            if (_isVerticalBarLayout) {
              _landscapeGridOption = chosen;
            } else {
              _portraitGridOption = chosen;
            }
            final cellMetrics = _computeEngineCellSize(
              MediaQuery.sizeOf(context),
              chosen,
              _isVerticalBarLayout,
            );
            final next = await _engine.initGrid(
              countX: cols,
              countY: rows,
              cellWidth: cellMetrics.cellWidth,
              cellHeight: cellMetrics.cellHeight,
              hotseatCount: chosen.hotseatCount,
              hasVerticalHotseat: _isVerticalBarLayout,
            );
            if (!mounted) return;
            var resetPageToZero = false;
            setState(() {
              _settings =
                  _settings.copyWith(gridColumns: cols, gridRows: rows);
              _preferences = _preferences.copyWith(gridOption: chosen);
              _workspaceState = next;
              unawaited(_saveWorkspaceState(next));
              _resizingItemId = null;
              _activeDraggedId = null;
              _previewResult = null;
              _externalDragItem = null;
              _externalDragPos = null;
              _externalHoverCell = null;
              _externalHoverTargetId = null;
              _externalHoverCancel = false;
              _externalHoverAppInfo = false;
              if (_currentPageIndex >= next.screenOrder.length) {
                _currentPageIndex = 0;
                resetPageToZero = true;
              }
            });
            if (resetPageToZero && _pageController.hasClients) {
              _pageController.jumpToPage(0);
            }
          },
          onOpenWallpaperStyle: () {
            Navigator.of(routeContext).pop();
            _openWallpaperStyleSheet();
          },
        ),
      ),
    );
  }

  static int? _asIntInfo(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  Future<void> _handlePickAndroidWidget(Map<String, dynamic> info) async {
    final provider = (info['provider'] ?? '').toString().trim();
    if (provider.isEmpty) return;
    final label = (info['label'] ?? 'Android 위젯').toString().trim();
    final packageName = info['packageName']?.toString();
    // BDK-R50-07: widget picker extras arrive as dynamic maps — never cast.
    final minWidth = _asIntInfo(info['minWidth']) ?? 180;
    final minHeight = _asIntInfo(info['minHeight']) ?? 110;

    try {
      final appWidgetId = await _service.allocateAndBindAppWidget(provider);
      if (!mounted) return;
      if (appWidgetId == null || appWidgetId <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Android 시스템 위젯 권한이 거부되었거나 바인딩에 실패했습니다.'),
            duration: Duration(milliseconds: 2200),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      final countX = _workspaceState?.countX ?? _settings.gridColumns;
      final countY = _workspaceState?.countY ?? _settings.gridRows;
      final spanX = ((minWidth + 30) / 70).ceil().clamp(1, countX);
      final spanY = ((minHeight + 30) / 70).ceil().clamp(1, countY);

      final next = await _engine.addItem(
        title: label.isEmpty ? 'Widget' : label,
        itemType: AospFavorites.itemTypeAppWidget,
        screenId: _activeScreenId,
        spanX: spanX,
        spanY: spanY,
        packageName: packageName,
        url: 'android-widget://$appWidgetId',
        colorValue: 0xFF34D399,
      );
      if (!mounted) return;
      setState(() => _workspaceState = next);
      unawaited(_saveWorkspaceState(next));
    } catch (e) {
      debugPrint(
        '[HomeScreen] Android widget add failed: ${BodockErrorSanitizer.sanitize(e)}',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Android 위젯을 홈 화면에 추가하지 못했습니다.'),
          duration: Duration(milliseconds: 2200),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Unified launcher Back handler for Android system Back (`PopScope`) and
  /// floating Back button:
  /// (1) exits widget resize mode if active,
  /// (2) closes All Apps Drawer (or Widgets Picker) if open,
  /// (3) closes any open folder,
  /// (4) returns to workspace page 0 — never quitting the launcher.
  void _handleSystemBack() {
    if (_resizingItemId != null) {
      setState(() => _resizingItemId = null);
      return;
    }
    if (_allAppsController.value > 0.01) {
      _closeAllAppsDrawer();
      return;
    }
    if (_widgetsSheetController.value > 0.01) {
      _closeWidgetsPickerSheet();
      return;
    }
    if (_isFolderOpen && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    if (_currentPageIndex > 0) {
      if (_pageController.hasClients) {
        bodockGoToPage(
          _pageController,
          0,
          context: context,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      } else {
        setState(() => _currentPageIndex = 0);
      }
    }
  }

  Widget _buildFloatingBackButton(LauncherVisualSettings settings) {
    if (_isDragging) {
      return const SizedBox.shrink();
    }
    final s = settings.displayScale;
    final label = _resizingItemId != null ? '뒤로가기 · 크기 조절 종료' : '뒤로가기';
    return Positioned(
      top: 12 * s,
      left: 16 * s,
      child: SafeArea(
        child: Tooltip(
          message: label,
          child: Semantics(
            label: label,
            button: true,
            child: Material(
          color: const Color(0xFF0A0D14).withValues(alpha: 0.88),
          elevation: 6,
          shadowColor: const Color(0xFF3B82F6).withValues(alpha: 0.45),
          shape: StadiumBorder(
            side: bodockBorderSide(
              context,
              const Color(0xFF22D3EE).withValues(alpha: 0.65),
              width: 1.2,
              highContrastColor: const Color(0xFF22D3EE),
              highContrastWidth: 2.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('home_floating_back_button'),
            onTap: _handleSystemBack,
            mouseCursor: SystemMouseCursors.click,
            child: ConstrainedBox(
              constraints: minTouchConstraints(),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 12 * s,
                  vertical: 8 * s,
                ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.arrow_back_rounded,
                    size: 16 * s,
                    color: const Color(0xFF22D3EE),
                  ),
                  SizedBox(width: 6 * s),
                  Text(
                    label,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12.5 * s,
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
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build (exact AOSP launcher.xml Z-order + responsive DeviceProfile)
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final wantsVerticalBar = _shouldUseVerticalBar(mediaSize);
    _scheduleDeviceProfileSync(mediaSize, wantsVerticalBar);

    final state = _workspaceState;
    final effectiveSettings =
        _effectiveSettingsFor(mediaSize, devicePixelRatio);
    final draggedItem = _currentDraggedItem;
    final showAppInfoTarget =
        draggedItem != null && !draggedItem.isWidget && !draggedItem.isFolder;
    final isVerticalBar = wantsVerticalBar;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleSystemBack();
        }
      },
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): _handleSystemBack,
          },
          child: Focus(
            autofocus: true,
            child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerMove: (event) {
        if (_externalDragItem != null) {
          _updateExternalDragHover(event.position);
        }
      },
      onPointerUp: (event) {
        if (_externalDragItem != null) {
          _finishExternalDrag(event.position);
        }
      },
      onPointerCancel: (_) {
        if (_externalDragItem != null) {
          _cancelExternalDrag();
        }
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Full-bleed AOSP Material You Wallpaper
            RepaintBoundary(
              child: AospWallpaper(
                preset: effectiveSettings.wallpaper,
                customImagePath: widget.customWallpaperPath,
                wallpaperStyle: widget.wallpaperStyle,
              ),
            ),

            // 2. Home surface (scales subtly to 0.97x behind All Apps / Widgets
            //    sheet per AOSP AllAppsState.workspace_content_scale)
            AnimatedBuilder(
              animation: Listenable.merge([
                _allAppsController,
                _widgetsSheetController,
              ]),
              builder: (context, child) {
                final maxSheet = _allAppsController.value >
                        _widgetsSheetController.value
                    ? _allAppsController.value
                    : _widgetsSheetController.value;
                final bgScale = 1.0 -
                    (1.0 - AospThemeTokens.allAppsWorkspaceScale) * maxSheet;
                return Transform.scale(
                  scale: bgScale,
                  child: child,
                );
              },
              child: SafeArea(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragStart: (_) {
                    _homeVerticalDragDelta = 0.0;
                  },
                  onVerticalDragUpdate: (details) {
                    if (_isDragging) return;
                    _homeVerticalDragDelta += details.delta.dy;
                  },
                  onVerticalDragEnd: (details) {
                    final delta = _homeVerticalDragDelta;
                    _homeVerticalDragDelta = 0.0;
                    if (_isDragging) return;
                    final velocity = details.primaryVelocity ?? 0.0;
                    if (velocity < -260 || delta < -56) {
                      _openAllAppsDrawer();
                    }
                  },
                  onVerticalDragCancel: () {
                    _homeVerticalDragDelta = 0.0;
                  },
                  child: isVerticalBar
                      ? _buildVerticalBarHome(
                          state: state,
                          settings: effectiveSettings,
                          mediaSize: mediaSize,
                          showAppInfoTarget: showAppInfoTarget,
                        )
                      : _buildPortraitHome(
                          state: state,
                          settings: effectiveSettings,
                          mediaSize: mediaSize,
                          showAppInfoTarget: showAppInfoTarget,
                        ),
                ),
              ),
            ),

            // 2.5 Compact Floating Back button when on page > 0 or in resize mode
            if (_currentPageIndex > 0 || _resizingItemId != null)
              _buildFloatingBackButton(effectiveSettings),

            // 3. ScrimView + AllAppsDrawer (floating sheet on tablet/FHD/4K, full on phone)
            _buildAllAppsOverlay(mediaSize, isVerticalBar, effectiveSettings),

            // 4. ScrimView + WidgetsPickerSheet (two-pane floating sheet on tablet/FHD/4K)
            _buildWidgetsSheetOverlay(
              mediaSize,
              isVerticalBar,
              effectiveSettings,
            ),

            // 5. Floating DragView under finger/cursor during external Drag-to-Home
            if (_externalDragItem != null && _externalDragPos != null)
              _buildExternalDragOverlay(
                _externalDragItem!,
                _externalDragPos!,
                effectiveSettings,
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

  /// Landscape / Tablet / Desktop FHD & 4K Vertical-Bar Layout
  /// (`DeviceProfile.isVerticalBarLayout()`):
  /// Left full-width Workspace (`6×5` wide grid + PageIndicatorDots + top DropTargetBar)
  /// + Right-Edge Vertical Hotseat (`96dp * scale`, `1 × N`, rank 0 at bottom -> rank N-1 at top).
  Widget _buildVerticalBarHome({
    required EngineWorkspaceState? state,
    required LauncherVisualSettings settings,
    required Size mediaSize,
    required bool showAppInfoTarget,
  }) {
    final s = settings.displayScale;
    final leftMargin = (mediaSize.width >= 1600.0 ? 40.0 : 24.0) * s;
    final rightMargin = (mediaSize.width >= 1600.0 ? 12.0 : 0.0) * s;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              leftMargin,
              6 * s,
              rightMargin,
              10 * s,
            ),
            child: Stack(
              children: [
                Column(
                  children: [
                    Expanded(
                      child: _buildWorkspacePageView(
                        state,
                        settings: settings,
                        mediaSize: mediaSize,
                        isVerticalBar: true,
                      ),
                    ),
                    // PageIndicatorDots scoped strictly to Workspace horizontal bounds
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8 * s),
                      child: _buildPageIndicatorDots(
                        state?.screenOrder.length ?? 1,
                        isTablet: true,
                        displayScale: s,
                      ),
                    ),
                  ],
                ),
                // DropTargetBar centered across Workspace horizontal bounds ONLY
                Positioned(
                  top: 6 * s,
                  left: 0,
                  right: 0,
                  child: _buildDropTargetBar(showAppInfoTarget, settings),
                ),
              ],
            ),
          ),
        ),
        // Right-edge Vertical Hotseat (Hotseat stays scale 1.0 during drag)
        _buildVerticalHotseat(state, settings),
      ],
    );
  }

  /// Portrait / Phone Layout (exact AOSP phone `launcher.xml`, unchanged).
  Widget _buildPortraitHome({
    required EngineWorkspaceState? state,
    required LauncherVisualSettings settings,
    required Size mediaSize,
    required bool showAppInfoTarget,
  }) {
    final mediaWidth = mediaSize.width;
    final maxWidth = mediaWidth >= 600.0
        ? AospThemeTokens.tabletAllAppsMaxWidthPortrait
        : AospThemeTokens.desktopWorkspaceMaxWidth;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Stack(
          children: [
            Column(
              children: [
                const SizedBox(height: 12),
                Expanded(
                  child: _buildWorkspacePageView(
                    state,
                    settings: settings,
                    mediaSize: mediaSize,
                    isVerticalBar: false,
                  ),
                ),
                _buildPageIndicatorDots(
                  state?.screenOrder.length ?? 1,
                  isTablet: mediaWidth >= 600.0,
                  displayScale: settings.displayScale,
                ),
                _buildBottomHotseatAndQsb(state, settings),
              ],
            ),
            Positioned(
              top: AospThemeTokens.dropTargetTopMargin,
              left: 0,
              right: 0,
              child: _buildDropTargetBar(showAppInfoTarget, settings),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDropTargetBar(
    bool showAppInfoTarget,
    LauncherVisualSettings settings,
  ) {
    return DropTargetBar(
      visible: _isDragging,
      isNewDrag: _externalDragItem != null,
      showAppInfo: showAppInfoTarget,
      settings: settings,
      removeTargetKey: _removeTargetKey,
      appInfoTargetKey: _appInfoTargetKey,
      forceRemoveHovered: _externalHoverCancel,
      forceAppInfoHovered: _externalHoverAppInfo,
      onRemoveDrop: _removeItem,
      onAppInfoDrop: (item) {
        setState(() {
          _activeDraggedId = null;
          _previewResult = null;
        });
        _handleAppInfo(item);
      },
    );
  }

  /// Workspace PageView with smooth AOSP page-turn depth transition.
  Widget _buildWorkspacePageView(
    EngineWorkspaceState? state, {
    required LauncherVisualSettings settings,
    required Size mediaSize,
    required bool isVerticalBar,
  }) {
    if (state == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final s = settings.displayScale;

    return PageView.builder(
      controller: _pageController,
      onPageChanged: (index) => setState(() {
        _currentPageIndex = index;
        _resizingItemId = null;
      }),
      itemCount: state.screenOrder.length,
      itemBuilder: (context, index) {
        final screenId = state.screenOrder[index];
        final isCurrent = index == _currentPageIndex;
        final screenItems = state.itemsForScreen(screenId);
        final showTeacherEmptyHelper =
            _isTeacherMode && screenItems.isEmpty && !_isDragging;
        final grid = Padding(
          padding: EdgeInsets.symmetric(
            horizontal: (isVerticalBar ? 4.0 : 8.0) * s,
            vertical: 4.0 * s,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              WorkspaceGrid(
            screenId: screenId,
            countX: state.countX,
            countY: state.countY,
            engineCellWidth: state.cellWidth,
            engineCellHeight: state.cellHeight,
            items: screenItems,
            settings: settings,
            manager: widget.bodockManager,
            wallpaperStyle: widget.wallpaperStyle,
            onOpenBodockModule: widget.onOpenBodockModule,
            activeDraggedId: _activeDraggedId,
            resizingItemId: _resizingItemId,
            previewResult: isCurrent ? _previewResult : null,
            isVerticalBarLayout: isVerticalBar,
            landscapeQsbTrailing: isVerticalBar && screenId == 0
                ? _buildQsbPill(
                    settings,
                    maxWidth: (mediaSize.width * 0.26)
                        .clamp(200.0 * s, 340.0 * s),
                  )
                : null,
            isSpringLoaded: _isDragging,
            showNotificationDots: _preferences.notificationDots,
            now: _now,
            gridKey: _gridKeyForScreen(screenId),
            externalHoverCell: isCurrent ? _externalHoverCell : null,
            externalHoverTargetId: isCurrent ? _externalHoverTargetId : null,
            onTapItem: _handleTapItem,
            onTapFolderWithRect: (folder, rect) =>
                _handleTapItem(folder, originRect: rect),
            onItemSecondaryTap: _handleItemContextMenu,
            onResizeDelta: _resizeWidgetByDelta,
            onResizeBounds: _resizeWidgetBounds,
            onExitResize: () => setState(() => _resizingItemId = null),
            onEmptySpaceMenu: _handleEmptySpaceMenu,
            onDragStart: (item) => setState(() {
              _activeDraggedId = item.id;
              _resizingItemId = null;
              _previewResult = null;
            }),
            onDragPreview: _handleDragPreview,
            onDragCommit: _handleDragCommit,
            onDropOnItem: _handleDropOnItem,
            onDragEnd: () => setState(() {
              _activeDraggedId = null;
              _previewResult = null;
            }),
          ),
              if (showTeacherEmptyHelper)
                Center(
                  child: _buildTeacherEmptyCanvasHelper(settings),
                ),
            ],
          ),
        );

        return AnimatedBuilder(
          animation: _pageController,
          builder: (context, child) {
            if (bodockDisableAnimationsOf(context)) return child!;
            var dist = 0.0;
            if (_pageController.positions.length == 1 &&
                _pageController.position.hasContentDimensions) {
              final page = _pageController.page ?? _currentPageIndex.toDouble();
              dist = (page - index).abs().clamp(0.0, 1.0);
            }
            if (dist < 0.001) return child!;
            final scale = 1.0 - 0.04 * dist;
            final opacity = (1.0 - 0.25 * dist).clamp(0.0, 1.0);
            return Opacity(
              opacity: opacity,
              child: Transform.scale(scale: scale, child: child),
            );
          },
          child: grid,
        );
      },
    );
  }

  /// Authentic AOSP PageIndicatorDots + tappable All Apps Drawer handle pill
  /// so desktop mouse users can open `[전체 | Bodock 모듈 | 시스템 앱]` with
  /// a single click while touch swipe-up remains active.
  Widget _buildPageIndicatorDots(
    int pageCount, {
    required bool isTablet,
    required double displayScale,
  }) {
    final s = displayScale;
    const verticalHitSlop = 8.0;
    const minPillHeight = 32.0;
    final baseHeight =
        ((AospThemeTokens.pageIndicatorHeight + 8.0) * s).clamp(48.0, 64.0);
    final minContainerHeight = baseHeight < (minPillHeight + verticalHitSlop * 2)
        ? (minPillHeight + verticalHitSlop * 2)
        : baseHeight;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minContainerHeight),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (pageCount > 1) ...[
              for (var i = 0; i < pageCount; i++)
                Tooltip(
                  message: '홈 화면 페이지 ${i + 1} / $pageCount',
                  child: Semantics(
                    label: '홈 화면 페이지 ${i + 1} / $pageCount',
                    button: true,
                    selected: i == _currentPageIndex,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(kMinTouchTarget / 2),
                        onTap: () {
                          if (_pageController.positions.length == 1) {
                            bodockGoToPage(
                              _pageController,
                              i,
                              context: context,
                              duration: Duration(
                                milliseconds: isTablet ? 420 : 300,
                              ),
                              curve: Curves.easeOutCubic,
                            );
                          }
                        },
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: kMinTouchTarget,
                            minHeight: kMinTouchTarget,
                          ),
                          child: Center(
                            child: AnimatedContainer(
                              duration: bodockMotionDuration(
                                context,
                                const Duration(milliseconds: 150),
                              ),
                              curve: Curves.easeOutCubic,
                              width: (i == _currentPageIndex ? 14.0 : 6.0) * s,
                              height: 6.0 * s,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3.0 * s),
                                color: i == _currentPageIndex
                                    ? Colors.white
                                    : Colors.white.withValues(
                                        alpha: bodockHighContrastOf(context)
                                            ? 0.85
                                            : 0.5,
                                      ),
                                border: bodockHighContrastOf(context)
                                    ? Border.all(color: Colors.white, width: 1.0)
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              SizedBox(width: 6.0 * s),
            ],
          Tooltip(
            message: '앱 서랍 열기 (전체 · Bodock 모듈 · 시스템 앱)',
            child: Semantics(
              label: '앱 서랍 열기',
              button: true,
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: _openAllAppsDrawer,
                mouseCursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: verticalHitSlop),
                  child: DecoratedBox(
                    key: const Key('all_apps_drawer_handle'),
                    decoration: ShapeDecoration(
                      color: Colors.white.withValues(
                        alpha: bodockHighContrastOf(context) ? 0.24 : 0.14,
                      ),
                      shape: StadiumBorder(
                        side: bodockBorderSide(
                          context,
                          Colors.white.withValues(alpha: 0.24),
                          width: 1.0,
                          highContrastColor: Colors.white,
                          highContrastWidth: 2.0,
                        ),
                      ),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48.0,
                        minHeight: minPillHeight,
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 14.0 * s,
                          vertical: 8.0 * s,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.keyboard_arrow_up_rounded,
                              size: 16.0 * s,
                              color: Colors.white.withValues(alpha: 0.92),
                            ),
                            SizedBox(width: 4.0 * s),
                            Text(
                              '앱 서랍',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: 12.0 * s,
                                fontWeight: bodockBoostFontWeight(
                                  FontWeight.w500,
                                  boldText: bodockBoldTextOf(context),
                                ),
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
            ),
          ),
          SizedBox(width: 8.0 * s),
          Tooltip(
            message: '수업 루틴 프리셋 (원클릭 위젯 묶음 전환)',
            child: Semantics(
              label: '수업 루틴 프리셋 열기',
              button: true,
              child: InkWell(
                key: const Key('routine_preset_button'),
                customBorder: const StadiumBorder(),
                onTap: _openRoutinePresetSheet,
                mouseCursor: SystemMouseCursors.click,
                child: Padding(
                  key: const Key('routine_preset_button_hit_area'),
                  padding: const EdgeInsets.symmetric(vertical: verticalHitSlop),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: Colors.white.withValues(
                        alpha: bodockHighContrastOf(context) ? 0.24 : 0.14,
                      ),
                      shape: StadiumBorder(
                        side: bodockBorderSide(
                          context,
                          Colors.white.withValues(alpha: 0.24),
                          width: 1.0,
                          highContrastColor: Colors.white,
                          highContrastWidth: 2.0,
                        ),
                      ),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48.0,
                        minHeight: minPillHeight,
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12.0 * s,
                          vertical: 8.0 * s,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.dashboard_customize_rounded,
                              size: 15.0 * s,
                              color: Colors.white.withValues(alpha: 0.92),
                            ),
                            SizedBox(width: 4.0 * s),
                            Text(
                              '수업 루틴',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: 12.0 * s,
                                fontWeight: bodockBoostFontWeight(
                                  FontWeight.w500,
                                  boldText: bodockBoldTextOf(context),
                                ),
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
            ),
          ),
        ],
        ),
      ),
    );
  }

  /// Authentic AOSP Vertical Hotseat (`Hotseat.java` `Gravity.RIGHT`,
  /// `1 col × N rows`, `cellY = N - (rank + 1)` -> rank 0 at BOTTOM,
  /// rank N-1 at TOP, width `~96dp * displayScale`, NO QSB in vertical dock).
  Widget _buildTeacherEmptyCanvasHelper(LauncherVisualSettings settings) {
    final s = settings.displayScale.clamp(0.85, 1.35);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20 * s),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 400 * s),
        child: Material(
          key: const Key('teacher_empty_canvas_helper'),
          color: const Color(0xFFFFFFFF).withValues(alpha: 0.92),
          elevation: 4,
          shadowColor: Colors.black.withValues(alpha: 0.12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: 22 * s,
              vertical: 20 * s,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 44 * s,
                  height: 44 * s,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFF2563EB).withValues(alpha: 0.2),
                    ),
                  ),
                  child: Icon(
                    Icons.widgets_outlined,
                    color: const Color(0xFF2563EB),
                    size: 24 * s,
                  ),
                ),
                SizedBox(height: 12 * s),
                Text(
                  '교사용 자유 배치 홈화면',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: const Color(0xFF0F172A),
                    fontSize: 15.5 * s,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: 6 * s),
                Text(
                  '위젯 추가 버튼으로 원하는 위젯을 자유롭게 배치하세요',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: const Color(0xFF475569),
                    fontSize: 13 * s,
                    height: 1.4,
                  ),
                ),
                SizedBox(height: 14 * s),
                FilledButton.icon(
                  key: const Key('teacher_empty_add_widget_button'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    padding: EdgeInsets.symmetric(
                      horizontal: 16 * s,
                      vertical: 10 * s,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _openWidgetsPickerSheet,
                  icon: Icon(Icons.add_rounded, size: 18 * s),
                  label: Text(
                    '위젯 추가',
                    style: TextStyle(
                      fontSize: 13 * s,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVerticalHotseat(
    EngineWorkspaceState? state,
    LauncherVisualSettings settings,
  ) {
    final hotseat = state?.orderedHotseatItems ?? const <LauncherItem>[];
    if (_isTeacherMode && hotseat.isEmpty) {
      return const SizedBox.shrink();
    }
    final s = settings.displayScale;

    return SizedBox(
      key: const Key('vertical_hotseat'),
      width: AospThemeTokens.verticalHotseatWidth * s,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AospThemeTokens.verticalHotseatSidePadding * s,
          20 * s,
          AospThemeTokens.verticalHotseatEdgePadding * s,
          20 * s,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final item in hotseat)
              Expanded(
                child: Center(
                  child: LauncherIcon(
                    item: item,
                    showLabel: false,
                    iconSize: settings.scaledIconSize,
                    showNotificationDots: _preferences.notificationDots,
                    isDarkSurface: settings.isDarkSurface,
                    onTap: () => _handleTapItem(item),
                    onSecondaryTap: (details) => _handleItemContextMenu(
                      item,
                      details.globalPosition,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Authentic AOSP Bottom Hotseat (`hotseat.xml`, icons only) + QSB Search Pill.
  Widget _buildBottomHotseatAndQsb(
    EngineWorkspaceState? state,
    LauncherVisualSettings settings,
  ) {
    final hotseat = (state?.orderedHotseatItems ?? const <LauncherItem>[])
        .take(_preferences.hotseatCount)
        .toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!(_isTeacherMode && hotseat.isEmpty)) ...[
            SizedBox(
              key: const Key('horizontal_hotseat'),
              height: 66,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final item in hotseat)
                    Expanded(
                      child: Center(
                        child: LauncherIcon(
                          item: item,
                          showLabel: false,
                          iconSize: settings.scaledIconSize,
                          showNotificationDots: _preferences.notificationDots,
                          isDarkSurface: settings.isDarkSurface,
                          onTap: () => _handleTapItem(item),
                          onSecondaryTap: (details) =>
                              _handleItemContextMenu(item, details.globalPosition),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          _buildQsbPill(settings),
        ],
      ),
    );
  }

  /// Exact AOSP QSB Pill (`qsb_default_view.xml` / `search_container_workspace.xml`).
  Widget _buildQsbPill(LauncherVisualSettings settings, {double? maxWidth}) {
    final s = settings.displayScale;
    final radius = 24.0 * s;
    final pill = Tooltip(
      message: '앱 및 모듈 검색',
      child: Semantics(
        label: '앱 및 모듈 검색',
        button: true,
        child: Material(
      color: settings.surfaceContainerHigh.withValues(alpha: 0.94),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: bodockHighContrastOf(context)
            ? BorderSide(color: settings.onSurface, width: 2.0)
            : BorderSide.none,
      ),
      elevation: 2,
      shadowColor: Colors.black38,
      child: InkWell(
        key: const Key('qsb_search_bar'),
        onTap: () => _openAllAppsDrawer(autoFocusSearch: false),
        borderRadius: BorderRadius.circular(radius),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(kMinTouchTarget, AospThemeTokens.qsbBarHeight * s),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 16 * s, vertical: 8 * s),
            child: Row(
              children: [
                Icon(
                  Icons.search_rounded,
                  color: settings.primaryColor,
                  size: 22 * s,
                ),
                SizedBox(width: 12 * s),
                Expanded(
                  child: Text(
                    '검색',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: settings.onSurfaceVariant,
                      fontSize: 16 * s,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
                ExcludeSemantics(
                  child: Icon(
                    Icons.mic_none_rounded,
                    color: settings.onSurfaceVariant,
                    size: 20 * s,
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

    if (maxWidth != null) {
      return SizedBox(width: maxWidth, child: pill);
    }
    return pill;
  }

  Widget _buildAllAppsOverlay(
    Size mediaSize,
    bool isVerticalBar,
    LauncherVisualSettings settings,
  ) {
    final predicted = PlatformLauncherService.defaultPredictedApps();
    final isWide = mediaSize.width >= 600.0;

    return AnimatedBuilder(
      animation: _allAppsController,
      builder: (context, child) {
        final t = CurvedAnimation(
          parent: _allAppsController,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ).value;
        if (t <= 0.001) return const SizedBox.shrink();

        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: t <= 0.05,
              child: GestureDetector(
                onTap: _closeAllAppsDrawer,
                child: Container(
                color: isWide
                    ? AospThemeTokens.tabletScrimColor
                        .withValues(alpha: 0.32 * t)
                    : Colors.black.withValues(alpha: 0.42 * t),
                ),
              ),
            ),
            Positioned.fill(
              child: ExcludeSemantics(
                excluding: t <= 0.05,
                child: IgnorePointer(
                  ignoring: t <= 0.05,
                  child: FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: FractionalTranslation(
                      translation: Offset(0, 1.0 - t),
                      child: AllAppsDrawer(
                        apps: [...widget.bodockModuleItems, ..._installedApps],
                        bodockManager: widget.bodockManager,
                        onOpenBodockModule: widget.onOpenBodockModule,
                        onOpenStore: widget.onOpenBodockStore,
                        predictedApps: predicted,
                        settings: settings,
                        showSuggestions: _preferences.suggestionsInAllApps,
                        showNotificationDots: _preferences.notificationDots,
                        autoFocusSearch: _allAppsAutoFocusSearch,
                        onLaunch: (item) {
                          _closeAllAppsDrawer();
                          _handleTapItem(item);
                        },
                        onPinToHome: (item) async {
                          final iconSpan =
                              _currentGridOption.isFineGrid ? 2 : 1;
                          final next = await _engine.addItem(
                            title: item.title,
                            itemType: item.itemType,
                            screenId: _activeScreenId,
                            spanX: iconSpan,
                            spanY: iconSpan,
                            packageName: item.packageName,
                            url: item.url,
                            iconBase64: item.iconBase64,
                            colorValue: item.colorValue,
                          );
                          if (!mounted) return;
                          setState(() => _workspaceState = next);
                          unawaited(_saveWorkspaceState(next));
                          _closeAllAppsDrawer();
                        },
                        onPinToDock: (item) async {
                          await _pinItemToDock(item);
                          _closeAllAppsDrawer();
                        },
                        onStartDragToHome: _startExternalDrag,
                  onAppInfo: _handleAppInfo,
                  onUninstall: _handleUninstallApp,
                  onClose: _closeAllAppsDrawer,
                ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildWidgetsSheetOverlay(
    Size mediaSize,
    bool isVerticalBar,
    LauncherVisualSettings settings,
  ) {
    final isWide = mediaSize.width >= 600.0;
    final s = settings.displayScale;
    final sheetMaxWidth = isVerticalBar
        ? (AospThemeTokens.tabletAllAppsMaxWidthLandscape * s)
            .clamp(600.0, mediaSize.width - 48.0)
        : (isWide
            ? AospThemeTokens.tabletAllAppsMaxWidthPortrait
            : double.infinity);

    return AnimatedBuilder(
      animation: _widgetsSheetController,
      builder: (context, child) {
        final t = CurvedAnimation(
          parent: _widgetsSheetController,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ).value;
        if (t <= 0.001) return const SizedBox.shrink();

        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: t <= 0.05,
              child: GestureDetector(
                onTap: _closeWidgetsPickerSheet,
                child: Container(
                color: isWide
                    ? AospThemeTokens.tabletScrimColor
                        .withValues(alpha: 0.32 * t)
                    : Colors.black.withValues(alpha: 0.45 * t),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: ExcludeSemantics(
                excluding: t <= 0.05,
                child: IgnorePointer(
                  ignoring: t <= 0.05,
                  child: FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: FractionalTranslation(
                      translation: Offset(0, 1.0 - t),
                child: FractionallySizedBox(
                  heightFactor: 0.88,
                  widthFactor: 1.0,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: sheetMaxWidth),
                      child: WidgetsPickerSheet(
                        settings: settings,
                        bodockManager: widget.bodockManager,
                        onClose: _closeWidgetsPickerSheet,
                        onLoadAndroidWidgets: _service.listAndroidAppWidgets,
                        onPickAndroidWidget: _handlePickAndroidWidget,
                        onAddWidget: ({
                          required String title,
                          required String url,
                          required int spanX,
                          required int spanY,
                          required int colorValue,
                        }) async {
                          final countX =
                              _workspaceState?.countX ?? _settings.gridColumns;
                          final countY =
                              _workspaceState?.countY ?? _settings.gridRows;
                          final clampedSpanX = spanX.clamp(1, countX);
                          final clampedSpanY = spanY.clamp(1, countY);
                          final next = await _engine.addItem(
                            title: title,
                            itemType: AospFavorites.itemTypeCustomAppWidget,
                            screenId: _activeScreenId,
                            spanX: clampedSpanX,
                            spanY: clampedSpanY,
                            url: url,
                            colorValue: colorValue,
                          );
                          if (mounted) {
                            setState(() => _workspaceState = next);
                            unawaited(_saveWorkspaceState(next));
                          }
                        },
                        onStartDragWidgetToHome: ({
                          required String title,
                          required String url,
                          required int spanX,
                          required int spanY,
                          required int colorValue,
                          required Offset globalPosition,
                        }) {
                          final previewItem = LauncherItem(
                            id: -999,
                            title: title,
                            itemType: AospFavorites.itemTypeCustomAppWidget,
                            spanX: spanX,
                            spanY: spanY,
                            url: url,
                            colorValue: colorValue,
                          );
                          _startExternalDrag(previewItem, globalPosition);
                        },
                      ),
                    ),
                  ),
                ),
              ),
                    ),
                  ),
                ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildExternalDragOverlay(
    LauncherItem item,
    Offset globalPos,
    LauncherVisualSettings settings,
  ) {
    final isWidget = item.isWidget;
    final s = settings.displayScale;
    final iconSize = settings.scaledIconSize;
    final state = _workspaceState;
    double cellW = (state?.cellWidth ?? 72).toDouble();
    double cellH = (state?.cellHeight ?? 68).toDouble();
    if (state != null && state.countX > 0 && state.countY > 0) {
      final gridBox = _gridKeyForScreen(_activeScreenId)
          .currentContext
          ?.findRenderObject() as RenderBox?;
      if (gridBox != null && gridBox.hasSize) {
        cellW = gridBox.size.width / state.countX;
        cellH = gridBox.size.height / state.countY;
      }
    }
    final isFineGrid = _currentGridOption.isFineGrid;
    final previewSpanX = !isWidget && isFineGrid ? 2 : item.spanX;
    final previewSpanY = !isWidget && isFineGrid ? 2 : item.spanY;
    final maxWidgetPreviewW = math.max(
      110.0 * s,
      math.min(560.0 * s, MediaQuery.sizeOf(context).width - 24.0),
    );
    final width = isWidget
        ? (previewSpanX * cellW).clamp(110.0 * s, maxWidgetPreviewW)
        : (previewSpanX * cellW).clamp(iconSize + 12.0 * s, iconSize + 40.0 * s);
    final height = isWidget
        ? (previewSpanY * cellH).clamp(64.0 * s, 420.0 * s)
        : (previewSpanY * cellH).clamp(iconSize + 12.0 * s, iconSize + 40.0 * s);

    return Positioned(
      left: globalPos.dx - width / 2,
      top: globalPos.dy - height / 2,
      width: width,
      height: height,
      child: IgnorePointer(
        child: Material(
          color: Colors.transparent,
          child: Transform.scale(
            scale: isWidget ? 1.04 : 1.10,
            child: Opacity(
              opacity: 0.94,
              child: isWidget
                  ? WebWidgetCard(
                      item: item,
                      settings: settings,
                      manager: widget.bodockManager,
                      wallpaperStyle: widget.wallpaperStyle,
                      isResizing: false,
                      onOpen: () {},
                      onSecondaryTap: null,
                      onResizeDelta: (_, _) {},
                      onExitResize: () {},
                      now: _now,
                    )
                  : Center(
                      child: LauncherIcon(
                        item: item,
                        showLabel: false,
                        iconSize: iconSize,
                        showNotificationDots: false,
                        isDarkSurface: settings.isDarkSurface,
                        onTap: () {},
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
