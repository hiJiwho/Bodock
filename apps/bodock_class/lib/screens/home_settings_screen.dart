import '../theme/boardest_theme.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../models/launcher_preferences.dart';
import '../theme/aosp_theme.dart';

/// Authentic AOSP Launcher3 Home Settings screen (`res/xml/launcher_preferences.xml`
/// & `settings_activity.xml`):
/// Material 3 Collapsing AppBar (`← Home settings`, `36sp` expanded -> `20sp` collapsed,
/// `24dp` horizontal padding, no dividers, `iconSpaceReserved=false`, `20sp` item titles).
class HomeSettingsScreen extends StatefulWidget {
  const HomeSettingsScreen({
    super.key,
    required this.settings,
    required this.preferences,
    required this.backend,
    required this.onPreferencesChanged,
    required this.onGridChanged,
    required this.onOpenWallpaperStyle,
    this.lowSpecMode = false,
    this.onLowSpecModeChanged,
  });

  final LauncherVisualSettings settings;
  final LauncherPreferences preferences;
  final EngineBackend backend;
  final ValueChanged<LauncherPreferences> onPreferencesChanged;
  final void Function(int cols, int rows) onGridChanged;
  final VoidCallback onOpenWallpaperStyle;
  final bool lowSpecMode;
  final ValueChanged<bool>? onLowSpecModeChanged;

  @override
  State<HomeSettingsScreen> createState() => _HomeSettingsScreenState();
}

class _HomeSettingsScreenState extends State<HomeSettingsScreen> {
  late LauncherPreferences _preferences;
  late LauncherVisualSettings _settings;
  late bool _lowSpecMode;

  @override
  void initState() {
    super.initState();
    _preferences = widget.preferences;
    _settings = widget.settings;
    _lowSpecMode = widget.lowSpecMode;
  }

  @override
  void didUpdateWidget(covariant HomeSettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences != widget.preferences) {
      _preferences = widget.preferences;
    }
    if (oldWidget.settings != widget.settings) {
      _settings = widget.settings;
    }
    if (oldWidget.lowSpecMode != widget.lowSpecMode) {
      _lowSpecMode = widget.lowSpecMode;
    }
  }

  void _updatePreferences(LauncherPreferences next) {
    if (!mounted) return;
    setState(() => _preferences = next);
    widget.onPreferencesChanged(next);
  }

  ThemeData _buildLocalTheme() {
    final a11y = BodockAccessibilityFlags.of(context);
    final base = ThemeData(
      useMaterial3: true,
      brightness: _settings.isDarkSurface ? Brightness.dark : Brightness.light,
      colorSchemeSeed: _settings.primaryColor,
      scaffoldBackgroundColor: _settings.surfaceColor,
      fontFamily: BoardestTokens.fontFamily,
      fontFamilyFallback: BoardestTokens.fontFamilyFallback,
      splashFactory: a11y.disableAnimations ? NoSplash.splashFactory : null,
    );
    return applyClassAccessibilityTheme(
      base,
      highContrast: a11y.highContrast,
      boldText: a11y.boldText,
      accentColor: _settings.primaryColor,
    );
  }

  Future<void> _showGridPickerDialog() async {
    final previousFocus = FocusManager.instance.primaryFocus;
    final highContrast = bodockHighContrastOf(context);
    final selected = await showDialog<LauncherGridOption>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _buildLocalTheme(),
        child: AlertDialog(
        backgroundColor: _settings.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
          side: highContrast
              ? BorderSide(color: _settings.onSurface, width: 2.0)
              : BorderSide.none,
        ),
        title: Text(
          '홈 화면 격자',
          style: TextStyle(color: _settings.onSurface),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in LauncherGridOption.values)
              Semantics(
                button: true,
                selected: _preferences.gridOption == option,
                inMutuallyExclusiveGroup: true,
                child: InkWell(
                key: Key('grid_option_${option.columns}x${option.rows}'),
                autofocus: _preferences.gridOption == option,
                borderRadius: BorderRadius.circular(14),
                onTap: () => Navigator.of(dialogContext).pop(option),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _preferences.gridOption == option
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: _preferences.gridOption == option
                            ? _settings.primaryColor
                            : _settings.onSurfaceVariant,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          option.isLandscapeProfile
                              ? '${option.label} (태블릿)'
                              : option.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _settings.onSurface,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        flex: 0,
                        child: Text(
                          '독 아이콘 ${option.hotseatCount}개',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _settings.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(
              '취소',
              style: TextStyle(color: _settings.primaryColor),
            ),
          ),
        ],
      ),
      ),
    );

    if (mounted && previousFocus != null && previousFocus.canRequestFocus) {
      previousFocus.requestFocus();
    }
    if (selected == null || !mounted) return;
    final nextPrefs = _preferences.copyWith(gridOption: selected);
    setState(() {
      _preferences = nextPrefs;
      _settings = _settings.copyWith(
        gridColumns: selected.columns,
        gridRows: selected.rows,
      );
    });
    widget.onPreferencesChanged(nextPrefs);
    widget.onGridChanged(selected.columns, selected.rows);
  }

  Future<void> _showSuggestionsDialog() async {
    var onHome = _preferences.suggestionsOnHome;
    var inAllApps = _preferences.suggestionsInAllApps;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _buildLocalTheme(),
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: _settings.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius:
                  BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
            ),
            title: Text(
              '추천 항목',
              style: TextStyle(color: _settings.onSurface),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                  key: const Key('pref_suggestions_home_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '홈 화면에 추천 표시',
                    style: TextStyle(color: _settings.onSurface, fontSize: 15),
                  ),
                  value: onHome,
                  onChanged: (value) {
                    setDialogState(() => onHome = value);
                    _updatePreferences(
                      _preferences.copyWith(suggestionsOnHome: value),
                    );
                  },
                ),
                SwitchListTile(
                  key: const Key('pref_suggestions_all_apps_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '전체 앱 목록에 추천 표시',
                    style: TextStyle(color: _settings.onSurface, fontSize: 15),
                  ),
                  value: inAllApps,
                  onChanged: (value) {
                    setDialogState(() => inAllApps = value);
                    _updatePreferences(
                      _preferences.copyWith(suggestionsInAllApps: value),
                    );
                  },
                ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(
                  '완료',
                  style: TextStyle(color: _settings.primaryColor),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAboutDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _buildLocalTheme(),
        child: AlertDialog(
          backgroundColor: _settings.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius:
                BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
          ),
          title: Text(
            'Bodock 런처 정보',
            style: TextStyle(color: _settings.onSurface),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'AOSP Launcher3 기반 커밋: 2663cf0',
                style: TextStyle(
                  color: _settings.onSurface,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '엔진 백엔드: ${widget.backend.label}',
                style: TextStyle(
                  color: _settings.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'SHA-256 검증된 13개 AOSP Java/Kotlin 엔진 소스를 사용합니다.',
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
              child: Text(
                '확인',
                style: TextStyle(color: _settings.primaryColor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _suggestionsSummary() {
    if (_preferences.suggestionsOnHome && _preferences.suggestionsInAllApps) {
      return '홈 화면 및 전체 앱 목록';
    }
    if (_preferences.suggestionsOnHome) {
      return '홈 화면만';
    }
    if (_preferences.suggestionsInAllApps) {
      return '전체 앱 목록만';
    }
    return '사용 안 함';
  }

  @override
  Widget build(BuildContext context) {
    final s = AospThemeTokens.computeDisplayScale(MediaQuery.sizeOf(context));

    return Theme(
      data: _buildLocalTheme(),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              Navigator.of(context).maybePop();
            },
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
            backgroundColor: _settings.surfaceColor,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 640.0 * s),
              child: CustomScrollView(
                slivers: [
                  SliverAppBar.large(
                    backgroundColor: _settings.surfaceColor,
                    surfaceTintColor: Colors.transparent,
                    scrolledUnderElevation: 0,
                    leading: IconButton(
                      key: const Key('home_settings_back_button'),
                      tooltip: '뒤로',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        size: 24.0 * s,
                        color: _settings.onSurface,
                      ),
                    ),
                    title: Text(
                      '홈 화면 설정',
                      style: TextStyle(
                        color: _settings.onSurface,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  SliverList(
                    delegate: SliverChildListDelegate([
                      // 1. pref_icon_badging (NotificationDotsPreference)
                      _buildSwitchPreference(
                        key: const Key('pref_icon_badging'),
                        title: '알림 배지',
                        summary: _preferences.notificationDots
                            ? '사용'
                            : '사용 안 함 · 지원 예정 (NotificationListenerService)',
                        value: _preferences.notificationDots,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(notificationDots: value),
                        ),
                      ),
                      // 2. pref_add_icon_to_home (SwitchPreference, default true)
                      _buildSwitchPreference(
                        key: const Key('pref_add_icon_to_home'),
                        title: '홈 화면에 앱 아이콘 추가',
                        summary: '새로 설치한 앱 자동 추가',
                        value: _preferences.addIconsToHome,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(addIconsToHome: value),
                        ),
                      ),
                      // 3. Swipe to access Google / Web app feed
                      _buildSwitchPreference(
                        key: const Key('pref_swipe_to_feed'),
                        title: '스와이프하여 피드 열기',
                        summary: '기본 홈 화면 왼쪽에 피드 표시',
                        value: _preferences.swipeToAccessFeed,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(swipeToAccessFeed: value),
                        ),
                      ),
                      // 4. pref_allowRotation (SwitchPreference, default false)
                      _buildSwitchPreference(
                        key: const Key('pref_allowRotation'),
                        title: '홈 화면 회전 허용',
                        summary: '기기 회전 시 홈 화면 자동 회전',
                        value: _preferences.allowHomeRotation,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(allowHomeRotation: value),
                        ),
                      ),
                      // 5. Home screen grid (4×4, 4×5, 5×5, 6×5 -> LauncherEngine.initGrid)
                      _buildTapPreference(
                        key: const Key('pref_grid_option'),
                        title: '홈 화면 격자',
                        summary: _preferences.gridOption.label,
                        scale: s,
                        onTap: _showGridPickerDialog,
                      ),
                      // 6. Suggestions (Home screen / All apps)
                      _buildTapPreference(
                        key: const Key('pref_suggestions'),
                        title: '추천 항목',
                        summary: _suggestionsSummary(),
                        scale: s,
                        onTap: _showSuggestionsDialog,
                      ),
                      // 7. Wallpaper & style
                      _buildTapPreference(
                        key: const Key('pref_wallpaper_style'),
                        title: '배경화면 및 스타일',
                        summary:
                            '${_settings.wallpaper.name} · ${_settings.isDarkSurface ? "다크" : "라이트"}',
                        scale: s,
                        onTap: widget.onOpenWallpaperStyle,
                      ),
                      if (widget.onLowSpecModeChanged != null)
                        _buildSwitchPreference(
                          key: const Key('pref_low_spec_mode'),
                          title: '저사양 · 성능 모드',
                          summary: '블러·그림자·애니메이션 축소 및 폴링 주기 완화',
                          value: _lowSpecMode,
                          scale: s,
                          onChanged: (v) {
                            setState(() => _lowSpecMode = v);
                            widget.onLowSpecModeChanged?.call(v);
                          },
                        ),
                      // 8. About Launcher3 (verbatim commit 2663cf0 + backend info)
                      _buildTapPreference(
                        key: const Key('pref_about_launcher3'),
                        title: 'Bodock 런처 정보',
                        summary:
                            'AOSP 커밋 2663cf0 · ${widget.backend.label}',
                        summaryKey: const Key('engine_backend_badge'),
                        scale: s,
                        onTap: _showAboutDialog,
                      ),
                      SizedBox(height: 24.0 * s),
                    ]),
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

  Widget _buildSwitchPreference({
    required Key key,
    required String title,
    required String summary,
    required bool value,
    required double scale,
    required ValueChanged<bool> onChanged,
  }) {
    final a11y = BodockAccessibilityFlags.of(context);
    final summaryColor =
        a11y.highContrast ? _settings.onSurface : _settings.onSurfaceVariant;
    return MergeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: a11y.highContrast
              ? Border(
                  bottom: BorderSide(
                    color: _settings.onSurface.withValues(alpha: 0.45),
                    width: 1.0,
                  ),
                )
              : null,
        ),
        child: InkWell(
          key: key,
          onTap: () => onChanged(!value),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 24.0 * scale,
              vertical: 16.0 * scale,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: _settings.onSurface,
                          fontSize: 20.0 * scale,
                          fontWeight: bodockBoostFontWeight(
                            FontWeight.w400,
                            boldText: a11y.boldText,
                          ),
                          height: 1.25,
                        ),
                      ),
                      SizedBox(height: 4.0 * scale),
                      Text(
                        summary,
                        style: TextStyle(
                          color: summaryColor,
                          fontSize: 14.0 * scale,
                          fontWeight: bodockBoostFontWeight(
                            FontWeight.w400,
                            boldText: a11y.boldText,
                          ),
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 16.0 * scale),
                ExcludeFocus(
                  child: Transform.scale(
                    scale: scale.clamp(1.0, 1.6),
                    child: Switch(
                      value: value,
                      onChanged: onChanged,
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

  Widget _buildTapPreference({
    required Key key,
    required String title,
    required String summary,
    Key? summaryKey,
    required double scale,
    required VoidCallback onTap,
  }) {
    final a11y = BodockAccessibilityFlags.of(context);
    final summaryColor =
        a11y.highContrast ? _settings.onSurface : _settings.onSurfaceVariant;
    return Semantics(
      button: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: a11y.highContrast
              ? Border(
                  bottom: BorderSide(
                    color: _settings.onSurface.withValues(alpha: 0.45),
                    width: 1.0,
                  ),
                )
              : null,
        ),
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 24.0 * scale,
              vertical: 16.0 * scale,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: _settings.onSurface,
                    fontSize: 20.0 * scale,
                    fontWeight: bodockBoostFontWeight(
                      FontWeight.w400,
                      boldText: a11y.boldText,
                    ),
                    height: 1.25,
                  ),
                ),
                SizedBox(height: 4.0 * scale),
                Text(
                  summary,
                  key: summaryKey,
                  style: TextStyle(
                    color: summaryColor,
                    fontSize: 14.0 * scale,
                    fontWeight: bodockBoostFontWeight(
                      FontWeight.w400,
                      boldText: a11y.boldText,
                    ),
                    height: 1.3,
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
