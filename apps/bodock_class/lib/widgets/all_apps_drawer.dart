import '../theme/boardest_theme.dart';
import 'package:flutter/services.dart';
import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';
import '../utils/responsive.dart';
import 'aosp_popups.dart';
import 'launcher_icon.dart';

/// Authentic AOSP Launcher3 All Apps drawer (`res/layout/all_apps.xml`,
/// `all_apps_content.xml`, `all_apps_fast_scroller.xml`, `ItemLongClickListener.java`):
/// - Full-height rounded top sheet (`26dp` top corners, `allAppsScrim` bg)
/// - `32dp × 4dp` sheet drag handle
/// - `48dp` pill search bar (`앱 검색`)
/// - `PredictionRowView` (4–5 circular predicted icons) + `128dp × 2dp` divider
/// - Alphabetical A–Z circular icon grid (`allAppsCellHeight = 104dp`)
/// - Right-edge interactive A–Z fast scroller rail with `75dp × 62dp` popup bubble
/// - AOSP `PreDragCondition` (`16dp` drag threshold): long-press & drag any icon
///   to immediately hand off live drag to Home workspace (`ALL_APPS -> SPRING_LOADED`).
/// Inherited scope that exposes the live [BodockModuleManager] and
/// version-agnostic module launcher callback to [AllAppsDrawer] across
/// intermediate widgets without altering [HomeScreen].
class BodockDrawerModuleScope extends InheritedNotifier<BodockModuleManager> {
  const BodockDrawerModuleScope({
    super.key,
    required BodockModuleManager manager,
    required this.onOpenBodockModule,
    this.onOpenStore,
    required super.child,
  }) : super(notifier: manager);

  final ValueChanged<String> onOpenBodockModule;
  final VoidCallback? onOpenStore;

  BodockModuleManager get manager => notifier!;

  static BodockDrawerModuleScope? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<BodockDrawerModuleScope>();
  }
}

class AllAppsDrawer extends StatefulWidget {
  const AllAppsDrawer({
    super.key,
    required this.apps,
    required this.settings,
    required this.onLaunch,
    required this.onPinToHome,
    this.onPinToDock,
    this.onStartDragToHome,
    this.onClose,
    this.onAppInfo,
    this.onUninstall,
    this.predictedApps,
    this.showSuggestions = true,
    this.showNotificationDots = true,
    this.autoFocusSearch = false,
    this.isTabletLayout,
    this.bodockManager,
    this.onOpenBodockModule,
    this.onOpenStore,
  });

  final List<LauncherItem> apps;
  final LauncherVisualSettings settings;
  final ValueChanged<LauncherItem> onLaunch;
  final ValueChanged<LauncherItem> onPinToHome;
  final ValueChanged<LauncherItem>? onPinToDock;
  final void Function(LauncherItem app, Offset globalPos)? onStartDragToHome;
  final VoidCallback? onClose;
  final ValueChanged<LauncherItem>? onAppInfo;
  final ValueChanged<LauncherItem>? onUninstall;
  final List<LauncherItem>? predictedApps;
  final bool showSuggestions;
  final bool showNotificationDots;
  final bool autoFocusSearch;
  final bool? isTabletLayout;
  final BodockModuleManager? bodockManager;
  final ValueChanged<String>? onOpenBodockModule;
  final VoidCallback? onOpenStore;

  @override
  State<AllAppsDrawer> createState() => _AllAppsDrawerState();
}

class _AllAppsDrawerState extends State<AllAppsDrawer> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _drawerRootFocusNode =
      FocusNode(debugLabel: 'all_apps_drawer_root');
  final ScrollController _scrollController = ScrollController();

  String _query = '';
  int _drawerCategory = 0; // 0=전체, 1=Bodock 모듈, 2=시스템 앱, 3=Windows 앱
  bool _isScrubbingFastScroll = false;
  bool _showFastScrollPopup = false;
  String? _scrubLetter;
  double _scrubFraction = 0.0;
  final ValueNotifier<double> _scrollFractionNotifier = ValueNotifier<double>(0.0);
  Timer? _popupHideTimer;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollChanged);
    // BDK-R48-S6: take keyboard focus into the drawer when it opens so the
    // Escape shortcut works immediately (previously focus stayed on the shell
    // focus node, an ancestor of the drawer, so Esc never reached this
    // CallbackShortcuts until the user clicked inside the drawer).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoFocusSearch) {
        _searchFocusNode.requestFocus();
      } else {
        _drawerRootFocusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant AllAppsDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_drawerCategory == 3 && !_hasOsApps()) {
      _drawerCategory = 0;
    }
  }

  @override
  void dispose() {
    _popupHideTimer?.cancel();
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    _scrollFractionNotifier.dispose();
    _searchFocusNode.dispose();
    _drawerRootFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients || _isScrubbingFastScroll) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final next = maxExtent > 0
        ? (_scrollController.offset / maxExtent).clamp(0.0, 1.0)
        : 0.0;
    if ((next - _scrollFractionNotifier.value).abs() > 0.005) {
      _scrollFractionNotifier.value = next;
    }
  }

  void _dismissDrawer() {
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  /// Returns `true` when [item] represents a Windows/macOS/Linux native OS app
  /// or shortcut (`win:`, `WIN:`, `mac:`, `.exe`, `.lnk`, backslash paths, etc.).
  bool _isOsSystemApp(LauncherItem item) {
    final pkg = item.packageName?.trim() ?? '';
    final pkgLower = pkg.toLowerCase();
    final rawUrl = item.url?.trim() ?? '';
    final urlLower = rawUrl.toLowerCase();
    final titleLower = item.title.trim().toLowerCase();
    if (pkgLower.startsWith('win:') ||
        pkgLower.startsWith('mac:') ||
        pkgLower.startsWith('linux:') ||
        pkgLower.startsWith('android:') ||
        pkgLower.endsWith('.exe') ||
        pkgLower.endsWith('.lnk') ||
        pkgLower.endsWith('.msi') ||
        pkgLower.endsWith('.bat') ||
        pkgLower.endsWith('.cmd') ||
        pkgLower.endsWith('.app') ||
        pkgLower.startsWith('/applications/') ||
        pkgLower.startsWith('/system/applications/') ||
        pkg.contains('\\') ||
        urlLower.startsWith('win:') ||
        urlLower.startsWith('mac:') ||
        urlLower.startsWith('linux:') ||
        urlLower.endsWith('.exe') ||
        urlLower.endsWith('.lnk') ||
        urlLower.endsWith('.app') ||
        urlLower.startsWith('/applications/') ||
        urlLower.startsWith('/system/applications/') ||
        rawUrl.contains('\\') ||
        titleLower.endsWith('.exe') ||
        titleLower.endsWith('.lnk') ||
        titleLower.endsWith('.app')) {
      return true;
    }
    return false;
  }

  /// Extracts the pure, version-agnostic, canonical Bodock `module.id` from a [LauncherItem].
  /// Returns `null` for OS system apps (Windows `win:`/`WIN:`, macOS `mac:`, Android packages, `.exe`/`.lnk`/backslash paths).
  String? _extractRawBodockModuleId(LauncherItem item) {
    if (_isOsSystemApp(item)) {
      return null;
    }
    final rawUrl = item.url?.trim() ?? '';
    if (rawUrl.toLowerCase().startsWith('bodock://')) {
      var id = rawUrl.substring('bodock://'.length).trim();
      final queryIdx = id.indexOf('?');
      if (queryIdx >= 0) id = id.substring(0, queryIdx);
      final verIdx = id.indexOf('@');
      if (verIdx >= 0) id = id.substring(0, verIdx);
      id = id.replaceAll(RegExp(r'/+$'), '');
      if (id.isNotEmpty) return id;
    }
    final pkg = item.packageName?.trim() ?? '';
    final pkgLower = pkg.toLowerCase();
    if (pkgLower.startsWith('bodock.module.')) {
      var id = pkg.substring('bodock.module.'.length).trim();
      final verIdx = id.indexOf('@');
      if (verIdx >= 0) id = id.substring(0, verIdx);
      id = id.replaceAll(RegExp(r'/+$'), '');
      if (id.isNotEmpty) return id;
    }
    if (pkgLower.startsWith('bodock:')) {
      var id = pkg.substring('bodock:'.length).trim();
      final verIdx = id.indexOf('@');
      if (verIdx >= 0) id = id.substring(0, verIdx);
      id = id.replaceAll(RegExp(r'/+$'), '');
      if (id.isNotEmpty) return id;
    }
    return null;
  }

  String? _extractBodockModuleId(LauncherItem item) {
    final rawId = _extractRawBodockModuleId(item);
    if (rawId == null) return null;
    return BodockModuleLauncher.normalizeModuleId(rawId);
  }

  bool _isHiddenOrLegacyBodockItem(LauncherItem item) {
    final rawUrl = item.url?.trim() ?? '';
    final pkg = item.packageName?.trim() ?? '';
    if (rawUrl == 'bodock://mod-board-tools' ||
        pkg == 'bodock.module.mod-board-tools') {
      return true;
    }
    final rawId = _extractRawBodockModuleId(item);
    if (rawId == null) return false;
    // Check raw ID BEFORE canonicalizing (e.g., `drive-manager` canonicalizes
    // to `cloud`, so checking only canonical ID would bypass hiddenLegacyModuleIds).
    if (BodockModuleManager.isHiddenModuleId(rawId)) {
      return true;
    }
    final modId = BodockModuleLauncher.normalizeModuleId(rawId);
    final canonical = BodockModuleIds.canonicalize(modId);
    if (BodockModuleManager.isHiddenModuleId(modId) ||
        BodockModuleManager.isHiddenModuleId(canonical)) {
      return true;
    }
    final compactTitle = item.title
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s_-]+'), '');
    final isExplicitCloudDock = canonical == 'cloud' &&
        !BodockModuleManager.isHiddenModuleId(rawId);
    if (!isExplicitCloudDock &&
        (compactTitle == 'drivemanager' || compactTitle == 'filesdock')) {
      return true;
    }
    if (modId == 'second-layer' ||
        canonical == 'webview' ||
        (modId.startsWith('sys-') && modId != 'sys-store')) {
      return true;
    }
    return false;
  }

  /// Looks up a [BodockModuleManifest] purely by `module.id` regardless of version.
  BodockModuleManifest? _resolveManifest(
    BodockModuleManager? manager,
    String? moduleId,
  ) {
    if (manager == null || moduleId == null || moduleId.isEmpty) return null;
    if (BodockModuleIds.canonicalize(moduleId) == 'store') return null;
    return manager.findModuleById(moduleId);
  }

  bool _isThirdPartyModule(
    String? moduleId,
    BodockModuleManifest? manifest,
  ) {
    if (manifest != null) return manifest.isThirdParty;
    if (moduleId == null || moduleId.isEmpty) {
      return false;
    }
    final canonical = BodockModuleIds.canonicalize(moduleId);
    if (canonical == 'store') return false;
    if (BodockModuleIds.systemModules.contains(canonical) ||
        BodockModuleIds.firstPartyModules.contains(canonical)) {
      return false;
    }
    for (final alias in BodockModuleIds.aliasesFor(moduleId)) {
      if (BodockPluginBrand.registry.containsKey(alias.toLowerCase())) {
        return false;
      }
    }
    if (moduleId.startsWith('sys-') || moduleId.startsWith('mod-')) {
      return false;
    }
    return true;
  }

  String _developerLabel(BodockModuleManifest? manifest) {
    return manifest?.resolvedDeveloperName ?? '';
  }

  bool _hasOsApps() {
    for (final item in widget.apps) {
      if (_isHiddenOrLegacyBodockItem(item)) continue;
      final isOsSystem = _isOsSystemApp(item);
      final modId = isOsSystem ? null : _extractBodockModuleId(item);
      final isBodock = !isOsSystem && modId != null;
      if (!isBodock) return true;
    }
    return false;
  }

  /// Returns `true` when [modId] / [manifest] refers to a Bodock system module
  /// (e.g. Bodock 스토어, `resolvedTier == BodockTier.system`, or canonical ID in
  /// [BodockModuleIds.systemModules]).
  bool _isBodockSystemModule(
    String modId,
    BodockModuleManifest? manifest,
  ) {
    if (manifest != null) {
      if (manifest.resolvedTier == BodockTier.system) return true;
      if (!manifest.isService) return false;
    }
    final canonical = BodockModuleIds.canonicalize(modId);
    if (bodockIsNativeIntegratedModule(modId) ||
        bodockIsNativeIntegratedModule(canonical)) {
      return false;
    }
    if (BodockModuleIds.systemModules.contains(canonical)) {
      return true;
    }
    if (modId.toLowerCase().startsWith('sys-')) {
      return true;
    }
    return false;
  }

  List<LauncherItem> _filterApps(
    BodockModuleManager? manager,
    int activeCategory,
  ) {
    final seenBodockIds = <String, int>{};
    final seenBodockRawIds = <String, String>{};
    final seenSystemKeys = <String>{};
    Map<String, BodockModuleManifest>? catalogByCanonical;
    final base = <LauncherItem>[];
    for (final item in widget.apps) {
      if (_isHiddenOrLegacyBodockItem(item)) continue;
      final isOsSystem = _isOsSystemApp(item);
      final modId = isOsSystem ? null : _extractBodockModuleId(item);
      final isBodock = !isOsSystem && modId != null;
      if (isBodock) {
        final canonical = BodockModuleIds.canonicalize(modId);
        BodockModuleManifest? matched;
        if (manager != null) {
          matched =
              manager.getInstalled(modId) ?? manager.getInstalled(canonical);
          if (matched == null) {
            catalogByCanonical ??= {
              for (final c in manager.allCatalogModules)
                BodockModuleIds.canonicalize(c.id): c,
            };
            matched = catalogByCanonical[canonical];
          }
          if (matched != null && !matched.supportsRole(manager.userRole)) {
            continue;
          }
        }
        final isBodockSystem = _isBodockSystemModule(modId, matched);
        if (activeCategory == 1 && isBodockSystem) continue;
        if (activeCategory == 2 && !isBodockSystem) continue;
        if (activeCategory == 3) continue;

        final existingIdx = seenBodockIds[canonical];
        if (existingIdx != null) {
          final existingRaw = seenBodockRawIds[canonical] ?? '';
          // Prefer canonical (v3) ID item over legacy `mod-*` / `sys-*` alias.
          if (modId == canonical && existingRaw != canonical) {
            base[existingIdx] = item;
            seenBodockRawIds[canonical] = modId;
          }
          continue;
        }
        seenBodockIds[canonical] = base.length;
        seenBodockRawIds[canonical] = modId;
      } else {
        if (activeCategory == 1 || activeCategory == 2) continue;
        final sysKey =
            (item.packageName?.trim().isNotEmpty == true)
                ? item.packageName!.trim().toLowerCase()
                : '${item.id}_${item.title.toLowerCase()}';
        if (!seenSystemKeys.add(sysKey)) continue;
      }
      base.add(item);
    }
    final normalized = _query.trim().toLowerCase();
    if (normalized.isEmpty) {
      return base;
    }
    return base.where((item) {
      if (item.title.toLowerCase().contains(normalized) ||
          (item.packageName?.toLowerCase().contains(normalized) ?? false) ||
          (item.url?.toLowerCase().contains(normalized) ?? false)) {
        return true;
      }
      final modId = _extractBodockModuleId(item);
      if (modId == null) return false;
      if (modId.toLowerCase().contains(normalized)) return true;
      final manifest = _resolveManifest(manager, modId);
      final brand = BodockPluginBrand.of(modId, fallbackName: manifest?.name);
      if (brand.displayName.toLowerCase().contains(normalized) ||
          brand.tagline.toLowerCase().contains(normalized)) {
        return true;
      }
      if (manifest != null) {
        if (manifest.name.toLowerCase().contains(normalized)) return true;
        if (manifest.description.toLowerCase().contains(normalized)) {
          return true;
        }
        final dev = _developerLabel(manifest).toLowerCase();
        if (dev.isNotEmpty && dev.contains(normalized)) return true;
      }
      final canonical = BodockModuleIds.canonicalize(modId);
      if (canonical == 'cloud') {
        const cloudSearchAliases = <String>[
          'drive',
          'drivemanager',
          'google drive',
          '드라이브',
          '구글 드라이브',
          '클라우드',
          'clouddock',
          'tbp',
          '교과서',
          'pdf',
          'files',
          '파일',
        ];
        if (cloudSearchAliases.any(
          (alias) => alias.contains(normalized) || normalized.contains(alias),
        )) {
          return true;
        }
      }
      if (_isThirdPartyModule(modId, manifest) &&
          (normalized.contains('서드파티') ||
              normalized.contains('3rd') ||
              normalized.contains('third'))) {
        return true;
      }
      return false;
    }).toList();
  }

  List<String> _extractSectionLetters(List<LauncherItem> items) {
    final letters = <String>[];
    String? last;
    for (final item in items) {
      final letter = _sectionLetterFor(item.title);
      if (letter != last) {
        letters.add(letter);
        last = letter;
      }
    }
    return letters;
  }

  String _sectionLetterFor(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return '#';
    final first = trimmed.substring(0, 1).toUpperCase();
    final code = first.codeUnitAt(0);
    if (code >= 65 && code <= 90) {
      return first;
    }
    return '#';
  }

  void _scrollToFraction(
    double fraction,
    List<LauncherItem> filtered,
    int columns,
    bool hasHeader,
    double cellHeight,
  ) {
    final clamped = fraction.clamp(0.0, 1.0);
    if (filtered.isEmpty) return;

    final targetIndex =
        (clamped * (filtered.length - 1)).round().clamp(0, filtered.length - 1);
    final letter = _sectionLetterFor(filtered[targetIndex].title);

    _popupHideTimer?.cancel();
    setState(() {
      _isScrubbingFastScroll = true;
      _showFastScrollPopup = true;
      _scrubFraction = clamped;
      _scrollFractionNotifier.value = clamped;
      _scrubLetter = letter;
    });

    if (_scrollController.hasClients) {
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent > 0) {
        final headerHeight = hasHeader ? (cellHeight + 24.0) : 0.0;
        final rowIndex = targetIndex ~/ columns;
        final targetOffset =
            (headerHeight + rowIndex * cellHeight).clamp(0.0, maxExtent);
        _scrollController.jumpTo(targetOffset);
      }
    }
  }

  void _endFastScroll() {
    if (_isScrubbingFastScroll) {
      setState(() {
        _isScrubbingFastScroll = false;
      });
      _popupHideTimer?.cancel();
      _popupHideTimer = Timer(const Duration(milliseconds: 350), () {
        if (!mounted || _isScrubbingFastScroll) return;
        setState(() {
          _showFastScrollPopup = false;
          _scrubLetter = null;
        });
      });
    }
  }

  Future<void> _showItemMenu(
    LauncherItem item,
    Offset globalPos, {
    BuildContext? anchorContext,
  }) async {
    final action = await showAllAppsItemPopup(
      context,
      globalPos,
      widget.settings,
      item: item,
      anchorContext: anchorContext,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case AllAppsItemAction.addToHome:
        widget.onPinToHome(item);
        _dismissDrawer();
      case AllAppsItemAction.pinToDock:
        widget.onPinToDock?.call(item);
        _dismissDrawer();
      case AllAppsItemAction.appInfo:
        widget.onAppInfo?.call(item);
      case AllAppsItemAction.uninstall:
        widget.onUninstall?.call(item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final s = AospThemeTokens.computeDisplayScale(screenSize);
    final isTablet = widget.isTabletLayout ?? (screenSize.width >= 600);

    final scope = BodockDrawerModuleScope.maybeOf(context);
    final manager = widget.bodockManager ?? scope?.manager;
    final openBodockModule =
        widget.onOpenBodockModule ?? scope?.onOpenBodockModule;
    final openStore = widget.onOpenStore ?? scope?.onOpenStore;

    final hasOsApps = _hasOsApps();
    final effectiveCategory =
        (!hasOsApps && _drawerCategory == 3) ? 0 : _drawerCategory;

    final filtered = _filterApps(manager, effectiveCategory);
    final officialBodockItems = <LauncherItem>[];
    final thirdPartyBodockItems = <LauncherItem>[];
    if (effectiveCategory == 1) {
      for (final item in filtered) {
        final modId = _extractBodockModuleId(item);
        final manifest = _resolveManifest(manager, modId);
        if (_isThirdPartyModule(modId, manifest)) {
          thirdPartyBodockItems.add(item);
        } else {
          officialBodockItems.add(item);
        }
      }
    }
    final showCategorizedBodock =
        effectiveCategory == 1 && thirdPartyBodockItems.isNotEmpty;

    final isVeryNarrowPhone = screenSize.width < 380.0;
    final columns = isTablet
        ? (screenSize.width / (148.0 * s)).floor().clamp(6, 10)
        : widget.settings.gridColumns.clamp(
            isVeryNarrowPhone ? 3 : 4,
            isVeryNarrowPhone ? 4 : 5,
          );
    final cellHeight =
        isTablet ? 122.0 * s : AospThemeTokens.allAppsCellHeight + 6.0;
    final tileIconSize = isTablet ? 60.0 * s : widget.settings.iconSize;
    final tileFontSize = isTablet ? 14.0 * s : widget.settings.iconTextSize;
    final horizontalPad = isTablet ? 28.0 * s : 16.0;
    final gridCrossSpacing = isTablet ? 16.0 * s : 8.0;
    final gridMainSpacing = isTablet ? 12.0 * s : 4.0;
    final searchHeight = AospThemeTokens.allAppsSearchBarHeight * s;

    final showPredicted =
        _query.trim().isEmpty && widget.showSuggestions && effectiveCategory == 0;
    final predictedSource = widget.predictedApps ?? widget.apps;
    final predictedRow = showPredicted
        ? predictedSource.take(columns).toList()
        : const <LauncherItem>[];
    final letters = _extractSectionLetters(filtered);

    final localTheme = ThemeData(
      useMaterial3: true,
      brightness:
          widget.settings.isDarkSurface ? Brightness.dark : Brightness.light,
      colorSchemeSeed: widget.settings.primaryColor,
      fontFamily: BoardestTokens.fontFamily,
      fontFamilyFallback: BoardestTokens.fontFamilyFallback,
    );
    final a11y = BodockAccessibilityFlags.of(context);
    final effectiveLocalTheme = applyClassAccessibilityTheme(
      localTheme,
      highContrast: a11y.highContrast,
      boldText: a11y.boldText,
      accentColor: widget.settings.primaryColor,
    );
    return Theme(
      data: effectiveLocalTheme,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _dismissDrawer,
        },
        child: Focus(
          focusNode: _drawerRootFocusNode,
          child: SizedBox.expand(
        child: Material(
          key: isTablet
              ? const Key('all_apps_tablet_sheet')
              : const Key('all_apps_phone_sheet'),
          color: widget.settings.allAppsScrim,
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: true,
            bottom: true,
            child: AnimatedPadding(
              duration: bodockMotionDuration(context, const Duration(milliseconds: 120)),
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                children: [
                  // Full-screen top navigation bar with explicit Back button
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPad * 0.75,
                      8 * s,
                      horizontalPad * 0.75,
                      6 * s,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Tooltip(
                        message: '뒤로가기',
                        child: Material(
                          color: widget.settings.popupColorPrimary
                              .withValues(alpha: 0.72),
                          shape: StadiumBorder(
                            side: BorderSide(
                              color: const Color(0xFF22D3EE)
                                  .withValues(alpha: 0.35),
                              width: 1.0,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const Key('all_apps_back_button'),
                            onTap: _dismissDrawer,
                            child: ConstrainedBox(
                              constraints: minTouchConstraints(
                                minHeight: kMinTouchTarget,
                              ),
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
                                    size: 18 * s,
                                    color: const Color(0xFF22D3EE),
                                  ),
                                  SizedBox(width: 4 * s),
                                  Text(
                                    '뒤로가기',
                                    style: TextStyle(
                                      color: widget.settings.onSurface,
                                      fontSize: 12.5 * s,
                                      fontWeight: FontWeight.w700,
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
                  // Exact AOSP search_container_all_apps.xml: 48dp pill
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPad,
                      0,
                      horizontalPad,
                      12 * s,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: isTablet ? 520.0 * s : double.infinity,
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: math.max(kMinTouchTarget, searchHeight),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: widget.settings.popupColorPrimary,
                              borderRadius: BorderRadius.circular(200),
                              border: Border.all(
                                color: widget.settings.outlineVariant
                                    .withValues(alpha: 0.45),
                                width: 0.5,
                              ),
                            ),
                            child: TextField(
                              key: const Key('all_apps_search_field'),
                              controller: _searchController,
                              focusNode: _searchFocusNode,
                              autofocus: widget.autoFocusSearch,
                              onChanged: (value) => setState(() {
                                _query = value;
                                _scrubLetter = null;
                              }),
                              textAlignVertical: TextAlignVertical.center,
                              style: TextStyle(
                                color: widget.settings.onSurface,
                                fontSize: 16 * s,
                              ),
                              decoration: InputDecoration(
                                hintText: '앱 검색',
                                hintStyle: TextStyle(
                                  color: widget.settings.onSurfaceVariant,
                                  fontSize: 16 * s,
                                  fontWeight: FontWeight.w400,
                                ),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 20 * s,
                                  color: widget.settings.onSurfaceVariant,
                                ),
                                suffixIcon: _query.isNotEmpty
                                    ? IconButton(
                                        key: const Key('all_apps_search_clear'),
                                        tooltip: '검색어 지우기',
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _query = '');
                                        },
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 20 * s,
                                          color:
                                              widget.settings.onSurfaceVariant,
                                        ),
                                      )
                                    : null,
                                border: InputBorder.none,
                                isCollapsed: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 16 * s,
                                  vertical: 12 * s,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isCompactMobileWidth(screenSize.width) ? 8 : 16,
                      4,
                      isCompactMobileWidth(screenSize.width) ? 8 : 16,
                      8,
                    ),
                    child: SegmentedButton<int>(
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        visualDensity: isMobileWidth(screenSize.width)
                            ? VisualDensity.compact
                            : VisualDensity.standard,
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(
                            horizontal:
                                isCompactMobileWidth(screenSize.width)
                                    ? 6
                                    : 12,
                          ),
                        ),
                      ),
                      segments: [
                        const ButtonSegment(
                          value: 0,
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '전체',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                        const ButtonSegment(
                          value: 1,
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Bodock 모듈',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                        const ButtonSegment(
                          value: 2,
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '시스템 앱',
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                        if (hasOsApps)
                          const ButtonSegment(
                            value: 3,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Windows 앱',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                      ],
                      selected: {effectiveCategory},
                      onSelectionChanged: (sel) =>
                          setState(() => _drawerCategory = sel.first),
                    ),
                  ),
                  if (effectiveCategory == 1)
                    _buildBodockTabActionHeader(
                      horizontalPad: horizontalPad,
                      totalModules: filtered.length,
                      thirdPartyCount: thirdPartyBodockItems.length,
                      onInstallThirdParty: () => _handleOpenStore(
                        openStore,
                        openBodockModule,
                      ),
                    ),
                  // Main scrollable app grid + right-edge AOSP Fast Scroller
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: filtered.isEmpty
                              ? Center(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 24,
                                      vertical: 16,
                                    ),
                                    child: Text(
                                      _query.trim().isNotEmpty
                                          ? '"$_query"에 해당하는 앱이 없습니다'
                                          : switch (effectiveCategory) {
                                              1 => '설치된 Bodock 모듈이 없습니다.',
                                              2 => '설치된 Bodock 시스템 앱이 없습니다.',
                                              3 => '표시할 Windows 앱이 없습니다.',
                                              _ => '표시할 앱이 없습니다.',
                                            },
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: widget.settings.onSurfaceVariant,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                )
                              : NotificationListener<ScrollNotification>(
                                  onNotification: (notification) {
                                    if (notification is OverscrollNotification &&
                                        notification.overscroll < -24 &&
                                        _scrollController.offset <= 0) {
                                      _dismissDrawer();
                                      return true;
                                    }
                                    return false;
                                  },
                                  child: CustomScrollView(
                                    controller: _scrollController,
                                    physics: const BouncingScrollPhysics(
                                      parent: AlwaysScrollableScrollPhysics(),
                                    ),
                                    slivers: [
                                      if (predictedRow.isNotEmpty) ...[
                                        SliverToBoxAdapter(
                                          child: Padding(
                                            key: const Key(
                                              'all_apps_prediction_row',
                                            ),
                                            padding: EdgeInsets.fromLTRB(
                                              horizontalPad,
                                              8,
                                              horizontalPad + 12,
                                              8,
                                            ),
                                            child: Row(
                                              children: [
                                                for (final item in predictedRow)
                                                  Expanded(
                                                    child: SizedBox(
                                                      height: cellHeight,
                                                      child: _buildAppTile(
                                                        item,
                                                        isPredicted: true,
                                                        iconSize: tileIconSize,
                                                        fontSize: tileFontSize,
                                                        manager: manager,
                                                        onOpenBodockModule:
                                                            openBodockModule,
                                                        onOpenStore: openStore,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        SliverToBoxAdapter(
                                          child: Center(
                                            child: Container(
                                              width: AospThemeTokens
                                                  .allAppsDividerWidth,
                                              height: 2,
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                vertical: 8,
                                              ),
                                              decoration: BoxDecoration(
                                                color: widget
                                                    .settings.onSurfaceVariant
                                                    .withValues(
                                                  alpha: widget
                                                          .settings.isDarkSurface
                                                      ? 0.35
                                                      : 0.28,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(1),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                      if (showCategorizedBodock) ...[
                                        if (officialBodockItems.isNotEmpty) ...[
                                          SliverToBoxAdapter(
                                            child: _buildModuleSectionHeader(
                                              title: '공식 Bodock 모듈',
                                              count: officialBodockItems.length,
                                              icon: Icons.verified_rounded,
                                              accentColor:
                                                  const Color(0xFF38BDF8),
                                              horizontalPad: horizontalPad,
                                            ),
                                          ),
                                          SliverPadding(
                                            padding: EdgeInsets.fromLTRB(
                                              horizontalPad,
                                              4,
                                              horizontalPad + 12,
                                              12,
                                            ),
                                            sliver: SliverGrid(
                                              gridDelegate:
                                                  SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount: columns,
                                                mainAxisExtent: cellHeight,
                                                crossAxisSpacing:
                                                    gridCrossSpacing,
                                                mainAxisSpacing:
                                                    gridMainSpacing,
                                              ),
                                              delegate:
                                                  SliverChildBuilderDelegate(
                                                (context, index) =>
                                                    _buildAppTile(
                                                  officialBodockItems[index],
                                                  iconSize: tileIconSize,
                                                  fontSize: tileFontSize,
                                                  manager: manager,
                                                  onOpenBodockModule:
                                                      openBodockModule,
                                                  onOpenStore: openStore,
                                                ),
                                                childCount:
                                                    officialBodockItems.length,
                                              ),
                                            ),
                                          ),
                                        ],
                                        SliverToBoxAdapter(
                                          child: _buildModuleSectionHeader(
                                            title: '서드파티 모듈',
                                            count: thirdPartyBodockItems.length,
                                            icon: Icons.extension_rounded,
                                            accentColor:
                                                const Color(0xFF10B981),
                                            horizontalPad: horizontalPad,
                                          ),
                                        ),
                                        SliverPadding(
                                          padding: EdgeInsets.fromLTRB(
                                            horizontalPad,
                                            4,
                                            horizontalPad + 12,
                                            24,
                                          ),
                                          sliver: SliverGrid(
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount: columns,
                                              mainAxisExtent: cellHeight,
                                              crossAxisSpacing:
                                                  gridCrossSpacing,
                                              mainAxisSpacing: gridMainSpacing,
                                            ),
                                            delegate:
                                                SliverChildBuilderDelegate(
                                              (context, index) => _buildAppTile(
                                                thirdPartyBodockItems[index],
                                                iconSize: tileIconSize,
                                                fontSize: tileFontSize,
                                                manager: manager,
                                                onOpenBodockModule:
                                                    openBodockModule,
                                                onOpenStore: openStore,
                                              ),
                                              childCount:
                                                  thirdPartyBodockItems.length,
                                            ),
                                          ),
                                        ),
                                      ] else
                                        SliverPadding(
                                          padding: EdgeInsets.fromLTRB(
                                            horizontalPad,
                                            8,
                                            horizontalPad + 12,
                                            24,
                                          ),
                                          sliver: SliverGrid(
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount: columns,
                                              mainAxisExtent: cellHeight,
                                              crossAxisSpacing:
                                                  gridCrossSpacing,
                                              mainAxisSpacing: gridMainSpacing,
                                            ),
                                            delegate:
                                                SliverChildBuilderDelegate(
                                              (context, index) => _buildAppTile(
                                                filtered[index],
                                                iconSize: tileIconSize,
                                                fontSize: tileFontSize,
                                                manager: manager,
                                                onOpenBodockModule:
                                                    openBodockModule,
                                                onOpenStore: openStore,
                                              ),
                                              childCount: filtered.length,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                        ),
                        // Right-edge AOSP RecyclerViewFastScroller
                        if (letters.isNotEmpty)
                          Positioned(
                            top: 8,
                            bottom: 16,
                            right: isTablet ? 8 : 4,
                            child: _buildFastScrollerTrack(
                              filtered: filtered,
                              columns: columns,
                              hasHeader: predictedRow.isNotEmpty,
                              cellHeight: cellHeight,
                            ),
                          ),
                        // AOSP FastScrollerPopup letter bubble (75dp × 62dp, 32sp, 3dp elevation)
                        if (_showFastScrollPopup && _scrubLetter != null)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final usableHeight =
                                      (constraints.maxHeight - 86)
                                          .clamp(1.0, double.infinity);
                                  final topOffset =
                                      8 + (_scrubFraction * usableHeight);
                                  return Stack(
                                    children: [
                                      Positioned(
                                        right: isTablet ? 36 : 30,
                                        top: topOffset,
                                        child: AnimatedOpacity(
                                          opacity:
                                              _isScrubbingFastScroll ? 1.0 : 0.0,
                                          duration: const Duration(
                                            milliseconds: 220,
                                          ),
                                          child: Material(
                                            key: const Key(
                                              'all_apps_fast_scroller_popup',
                                            ),
                                            elevation: 3,
                                            color: widget
                                                .settings.primaryContainer,
                                            borderRadius:
                                                const BorderRadius.only(
                                              topLeft: Radius.circular(31),
                                              topRight: Radius.circular(31),
                                              bottomLeft: Radius.circular(31),
                                              bottomRight: Radius.circular(6),
                                            ),
                                            child: SizedBox(
                                              width: 75,
                                              height: 62,
                                              child: Center(
                                                child: Text(
                                                  _scrubLetter!,
                                                  style: TextStyle(
                                                    color: widget
                                                        .settings.primaryColor,
                                                    fontSize: 32,
                                                    fontWeight: FontWeight.w500,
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
                              ),
                            ),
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
    );
  }

  Widget _buildModuleSectionHeader({
    required String title,
    required int count,
    required IconData icon,
    required Color accentColor,
    required double horizontalPad,
  }) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPad,
        10,
        horizontalPad + 12,
        6,
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: accentColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: widget.settings.onSurface,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: accentColor.withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                color: accentColor,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _handleOpenStore(
    VoidCallback? openStore,
    ValueChanged<String>? openBodockModule,
  ) {
    _dismissDrawer();
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (openStore != null) {
        openStore();
      } else if (openBodockModule != null) {
        openBodockModule('sys-store');
      } else {
        widget.onLaunch(
          const LauncherItem(
            id: -9000,
            title: 'Bodock 스토어',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.sys-store',
            url: 'bodock://sys-store',
          ),
        );
      }
    });
  }

  Widget _buildBodockTabActionHeader({
    required double horizontalPad,
    required int totalModules,
    required int thirdPartyCount,
    required VoidCallback onInstallThirdParty,
  }) {
    return Padding(
      key: const Key('all_apps_bodock_tab_header'),
      padding: EdgeInsets.fromLTRB(
        horizontalPad,
        2,
        horizontalPad,
        6,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 380.0;
          final labelRow = Row(
            mainAxisSize: isNarrow ? MainAxisSize.max : MainAxisSize.min,
            children: [
              const Icon(
                Icons.widgets_rounded,
                size: 15,
                color: Color(0xFF22D3EE),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  thirdPartyCount > 0
                      ? '설치된 모듈 $totalModules개 · 서드파티 $thirdPartyCount개'
                      : '설치된 Bodock 모듈 $totalModules개',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.settings.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          );
          final installButton = Material(
            color: const Color(0xFF10B981).withValues(alpha: 0.16),
            shape: StadiumBorder(
              side: BorderSide(
                color: const Color(0xFF22D3EE).withValues(alpha: 0.48),
                width: 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('all_apps_install_third_party_button'),
              onTap: onInstallThirdParty,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kMinTouchTarget),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Center(
                    widthFactor: 1.0,
                    child: Text(
                      '+ 서드파티 모듈 설치',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: Color(0xFF34D399),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          if (isNarrow) {
            return Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [labelRow, installButton],
            );
          }
          return Row(
            children: [
              Expanded(child: labelRow),
              const SizedBox(width: 8),
              installButton,
            ],
          );
        },
      ),
    );
  }

  Widget _buildAppTile(
    LauncherItem item, {
    bool isPredicted = false,
    required double iconSize,
    required double fontSize,
    BodockModuleManager? manager,
    ValueChanged<String>? onOpenBodockModule,
    VoidCallback? onOpenStore,
  }) {
    final modId = _extractBodockModuleId(item);
    final manifest = _resolveManifest(manager, modId);
    final isThirdParty = _isThirdPartyModule(modId, manifest);
    final developer = _developerLabel(manifest);

    return _AllAppsDraggableTile(
      key: ValueKey(
        'all_apps_${isPredicted ? 'pred_' : ''}${item.id}_${item.title}_${manifest?.version ?? ''}',
      ),
      item: item,
      settings: widget.settings,
      iconSize: iconSize,
      labelFontSize: fontSize,
      showNotificationDots: widget.showNotificationDots,
      isThirdParty: isThirdParty,
      subtitle: developer.isNotEmpty ? developer : null,
      onTap: () {
        final targetModId = modId;
        final openFn = onOpenBodockModule;
        final storeFn = onOpenStore;
        _dismissDrawer();
        WidgetsBinding.instance.scheduleFrame();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final isStore = targetModId == 'sys-store' || targetModId == 'store';
          if (isStore && storeFn != null) {
            storeFn();
          } else if (targetModId != null && !isStore && openFn != null) {
            openFn(targetModId);
          } else {
            widget.onLaunch(item);
          }
        });
      },
      onStartDragToHome: widget.onStartDragToHome,
      onOpenMenu: (globalPos, anchorCtx) => _showItemMenu(item, globalPos, anchorContext: anchorCtx),
    );
  }

  Widget _buildFastScrollerTrack({
    required List<LauncherItem> filtered,
    required int columns,
    required bool hasHeader,
    required double cellHeight,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackHeight = constraints.maxHeight.clamp(60.0, double.infinity);
        const thumbHeight = 52.0;
        double computeThumbTop(double scrollFrac) {
          final activeFraction =
              _isScrubbingFastScroll ? _scrubFraction : scrollFrac;
          return (activeFraction * (trackHeight - thumbHeight))
              .clamp(0.0, trackHeight - thumbHeight);
        }

        void handleLocalY(double localY) {
          final usableHeight =
              (trackHeight - thumbHeight).clamp(1.0, double.infinity);
          final centeredY = localY - (thumbHeight / 2);
          final f = (centeredY / usableHeight).clamp(0.0, 1.0);
          _scrollToFraction(f, filtered, columns, hasHeader, cellHeight);
        }

        return Semantics(
          label: '앱 빠른 스크롤',
          child: GestureDetector(
          key: const Key('all_apps_fast_scroller'),
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (d) => handleLocalY(d.localPosition.dy),
          onVerticalDragUpdate: (d) => handleLocalY(d.localPosition.dy),
          onVerticalDragEnd: (_) => _endFastScroll(),
          onVerticalDragCancel: _endFastScroll,
          onTapDown: (d) => handleLocalY(d.localPosition.dy),
          onTapUp: (_) => _endFastScroll(),
          child: SizedBox(
            width: 48,
            height: trackHeight,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                // Track
                Positioned(
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 4,
                    decoration: BoxDecoration(
                      color: widget.settings.onSurfaceVariant.withValues(
                        alpha: widget.settings.isDarkSurface ? 0.18 : 0.22,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                // Thumb (52dp)
                Positioned.fill(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _scrollFractionNotifier,
                    builder: (context, scrollFrac, child) {
                      return Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          Positioned(
                            top: computeThumbTop(scrollFrac),
                            child: child!,
                          ),
                        ],
                      );
                    },
                    child: AnimatedContainer(
                    duration: bodockMotionDuration(context, const Duration(milliseconds: 90)),
                    width: _isScrubbingFastScroll ? 8 : 6,
                    height: thumbHeight,
                    decoration: BoxDecoration(
                      color: _isScrubbingFastScroll
                          ? widget.settings.primaryColor
                          : widget.settings.onSurfaceVariant.withValues(
                              alpha:
                                  widget.settings.isDarkSurface ? 0.72 : 0.68,
                            ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                ),
              ],
            ),
          ),
        ),
        );
      },
    );
  }
}

/// Implements AOSP `ItemLongClickListener` + `PreDragCondition` (`16dp` threshold):
/// - Long-press & move >= 16dp immediately hands off live drag to Home workspace.
/// - Long-press release (< 16dp) or right-click opens AOSP `PopupContainerWithArrow`.
class _AllAppsDraggableTile extends StatefulWidget {
  const _AllAppsDraggableTile({
    super.key,
    required this.item,
    required this.settings,
    required this.iconSize,
    required this.labelFontSize,
    required this.showNotificationDots,
    this.isThirdParty = false,
    this.subtitle,
    required this.onTap,
    required this.onStartDragToHome,
    required this.onOpenMenu,
  });

  final LauncherItem item;
  final LauncherVisualSettings settings;
  final double iconSize;
  final double labelFontSize;
  final bool showNotificationDots;
  final bool isThirdParty;
  final String? subtitle;
  final VoidCallback onTap;
  final void Function(LauncherItem app, Offset globalPos)? onStartDragToHome;
  final void Function(Offset globalPos, BuildContext anchorContext) onOpenMenu;

  @override
  State<_AllAppsDraggableTile> createState() => _AllAppsDraggableTileState();
}

class _AllAppsDraggableTileState extends State<_AllAppsDraggableTile> {
  static const Duration _holdDuration = kLongPressTimeout;
  static const double _preHoldScrollSlop = 12.0;
  static const double _aospPreDragThreshold = 16.0;

  int? _activePointer;
  Offset? _downPos;
  Timer? _holdTimer;
  bool _holdActivated = false;
  bool _handedOffToHome = false;
  bool _suppressNextTap = false;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  void _resetTracking() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _activePointer = null;
    _downPos = null;
    if (_holdActivated && mounted) {
      setState(() => _holdActivated = false);
    } else {
      _holdActivated = false;
    }
    _handedOffToHome = false;
  }

  void _onPointerDown(PointerDownEvent event) {
    if ((event.buttons & kSecondaryMouseButton) != 0) {
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    _holdTimer?.cancel();
    _activePointer = event.pointer;
    _downPos = event.position;
    _holdActivated = false;
    _handedOffToHome = false;
    _suppressNextTap = false;

    _holdTimer = Timer(_holdDuration, () {
      if (!mounted || _activePointer != event.pointer) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _holdActivated = true;
        _suppressNextTap = true;
      });
    });
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer || _downPos == null) return;
    final distance = (event.position - _downPos!).distance;
    if (!_holdActivated) {
      if (distance > _preHoldScrollSlop) {
        _resetTracking();
      }
      return;
    }
    if (!_handedOffToHome &&
        distance >= _aospPreDragThreshold &&
        widget.onStartDragToHome != null) {
      _handedOffToHome = true;
      _suppressNextTap = false;
      _holdTimer?.cancel();
      _holdTimer = null;
      _activePointer = null;
      _downPos = null;
      setState(() => _holdActivated = false);
      widget.onStartDragToHome!(widget.item, event.position);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) return;
    final openMenu = _holdActivated && !_handedOffToHome;
    final anchor = event.position;
    _resetTracking();
    if (openMenu) {
      widget.onOpenMenu(anchor, context);
      scheduleMicrotask(() {
        if (mounted) _suppressNextTap = false;
      });
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _resetTracking();
    _suppressNextTap = false;
  }

  @override
  Widget build(BuildContext context) {
    final semanticLabel = widget.subtitle != null && widget.subtitle!.isNotEmpty
        ? '${widget.item.title}, ${widget.subtitle}'
        : widget.item.title;
    return Semantics(
      container: true,
      button: true,
      label: semanticLabel,
      onLongPressHint: '옵션 메뉴 열기',
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerCancel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_suppressNextTap) {
              _suppressNextTap = false;
              return;
            }
            widget.onTap();
          },
          onSecondaryTapDown: (details) =>
              widget.onOpenMenu(details.globalPosition, context),
        child: AnimatedScale(
          scale: _holdActivated ? 1.06 : 1.0,
          duration: bodockMotionDuration(context, const Duration(milliseconds: 110)),
          curve: Curves.easeOutCubic,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: LauncherIcon(
                      item: widget.item,
                      labelColor: widget.settings.onSurface,
                      iconSize: widget.subtitle != null
                          ? (widget.iconSize * 0.92).clamp(32.0, widget.iconSize)
                          : widget.iconSize,
                      labelFontSize: widget.labelFontSize,
                      showNotificationDots: widget.showNotificationDots,
                      isDarkSurface: widget.settings.isDarkSurface,
                      onTap: () {
                        if (_suppressNextTap) {
                          _suppressNextTap = false;
                          return;
                        }
                        widget.onTap();
                      },
                    ),
                  ),
                  if (widget.subtitle != null && widget.subtitle!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        widget.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: widget.settings.onSurfaceVariant
                              .withValues(alpha: 0.85),
                          fontSize: (widget.labelFontSize - 2.5).clamp(9.0, 11.0),
                          height: 1.15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                ],
              ),
              if (widget.isThirdParty)
                Positioned(
                  top: 2,
                  right: 2,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF06B6D4), Color(0xFF10B981)],
                        ),
                        borderRadius: BorderRadius.circular(99),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.28),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: const Text(
                        '서드파티',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          color: Color(0xFF042F2E),
                          fontSize: 8.5,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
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
    );
  }
}
