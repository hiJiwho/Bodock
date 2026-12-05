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
  });

  final LauncherVisualSettings settings;
  final LauncherPreferences preferences;
  final EngineBackend backend;
  final ValueChanged<LauncherPreferences> onPreferencesChanged;
  final void Function(int cols, int rows) onGridChanged;
  final VoidCallback onOpenWallpaperStyle;

  @override
  State<HomeSettingsScreen> createState() => _HomeSettingsScreenState();
}

class _HomeSettingsScreenState extends State<HomeSettingsScreen> {
  late LauncherPreferences _preferences;
  late LauncherVisualSettings _settings;

  @override
  void initState() {
    super.initState();
    _preferences = widget.preferences;
    _settings = widget.settings;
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
  }

  void _updatePreferences(LauncherPreferences next) {
    setState(() => _preferences = next);
    widget.onPreferencesChanged(next);
  }

  ThemeData _buildLocalTheme() {
    return ThemeData(
      useMaterial3: true,
      brightness: _settings.isDarkSurface ? Brightness.dark : Brightness.light,
      colorSchemeSeed: _settings.primaryColor,
      scaffoldBackgroundColor: _settings.surfaceColor,
    );
  }

  Future<void> _showGridPickerDialog() async {
    final selected = await showDialog<LauncherGridOption>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _buildLocalTheme(),
        child: AlertDialog(
        backgroundColor: _settings.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
        ),
        title: Text(
          'Home screen grid',
          style: TextStyle(color: _settings.onSurface),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final option in LauncherGridOption.values)
              InkWell(
                key: Key('grid_option_${option.columns}x${option.rows}'),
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
                              ? '${option.label} (Tablet)'
                              : option.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _settings.onSurface,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${option.hotseatCount} dock icons',
                        style: TextStyle(
                          color: _settings.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(
              'Cancel',
              style: TextStyle(color: _settings.primaryColor),
            ),
          ),
        ],
      ),
      ),
    );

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
              'Suggestions',
              style: TextStyle(color: _settings.onSurface),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  key: const Key('pref_suggestions_home_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Suggestions on Home screen',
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
                    'Suggestions in all apps list',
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
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(
                  'Done',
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
            'About Launcher3',
            style: TextStyle(color: _settings.onSurface),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'AOSP Launcher3 Commit: 2663cf0',
                style: TextStyle(
                  color: _settings.onSurface,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Engine backend: ${widget.backend.label}',
                style: TextStyle(
                  color: _settings.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '13 verbatim AOSP Java/Kotlin engine sources verified via SHA-256.',
                style: TextStyle(
                  color: _settings.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(
                'OK',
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
      return 'Home screen & all apps list';
    }
    if (_preferences.suggestionsOnHome) {
      return 'Home screen only';
    }
    if (_preferences.suggestionsInAllApps) {
      return 'All apps list only';
    }
    return 'Off';
  }

  @override
  Widget build(BuildContext context) {
    final s = AospThemeTokens.computeDisplayScale(MediaQuery.sizeOf(context));

    return Theme(
      data: _buildLocalTheme(),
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
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        size: 24.0 * s,
                        color: _settings.onSurface,
                      ),
                    ),
                    title: Text(
                      'Home settings',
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
                        title: 'Notification dots',
                        summary: _preferences.notificationDots
                            ? 'On'
                            : 'Off · Planned (NotificationListenerService)',
                        value: _preferences.notificationDots,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(notificationDots: value),
                        ),
                      ),
                      // 2. pref_add_icon_to_home (SwitchPreference, default true)
                      _buildSwitchPreference(
                        key: const Key('pref_add_icon_to_home'),
                        title: 'Add app icons to home screen',
                        summary: 'For new apps',
                        value: _preferences.addIconsToHome,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(addIconsToHome: value),
                        ),
                      ),
                      // 3. Swipe to access Google / Web app feed
                      _buildSwitchPreference(
                        key: const Key('pref_swipe_to_feed'),
                        title: 'Swipe to access Google app',
                        summary: 'Show feed to the left of main Home screen',
                        value: _preferences.swipeToAccessFeed,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(swipeToAccessFeed: value),
                        ),
                      ),
                      // 4. pref_allowRotation (SwitchPreference, default false)
                      _buildSwitchPreference(
                        key: const Key('pref_allowRotation'),
                        title: 'Allow home screen rotation',
                        summary: 'When phone is rotated',
                        value: _preferences.allowHomeRotation,
                        scale: s,
                        onChanged: (value) => _updatePreferences(
                          _preferences.copyWith(allowHomeRotation: value),
                        ),
                      ),
                      // 5. Home screen grid (4×4, 4×5, 5×5, 6×5 -> LauncherEngine.initGrid)
                      _buildTapPreference(
                        key: const Key('pref_grid_option'),
                        title: 'Home screen grid',
                        summary: _preferences.gridOption.label,
                        scale: s,
                        onTap: _showGridPickerDialog,
                      ),
                      // 6. Suggestions (Home screen / All apps)
                      _buildTapPreference(
                        key: const Key('pref_suggestions'),
                        title: 'Suggestions',
                        summary: _suggestionsSummary(),
                        scale: s,
                        onTap: _showSuggestionsDialog,
                      ),
                      // 7. Wallpaper & style
                      _buildTapPreference(
                        key: const Key('pref_wallpaper_style'),
                        title: 'Wallpaper & style',
                        summary:
                            '${_settings.wallpaper.name} · ${_settings.isDarkSurface ? "Dark" : "Light"}',
                        scale: s,
                        onTap: widget.onOpenWallpaperStyle,
                      ),
                      // 8. About Launcher3 (verbatim commit 2663cf0 + backend info)
                      _buildTapPreference(
                        key: const Key('pref_about_launcher3'),
                        title: 'About Launcher3',
                        summary:
                            'AOSP commit 2663cf0 · ${widget.backend.label}',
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
    return InkWell(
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
                      fontWeight: FontWeight.w400,
                      height: 1.25,
                    ),
                  ),
                  SizedBox(height: 4.0 * scale),
                  Text(
                    summary,
                    style: TextStyle(
                      color: _settings.onSurfaceVariant,
                      fontSize: 14.0 * scale,
                      fontWeight: FontWeight.w400,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: 16.0 * scale),
            Transform.scale(
              scale: scale.clamp(1.0, 1.6),
              child: Switch(
                value: value,
                onChanged: onChanged,
              ),
            ),
          ],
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
    return InkWell(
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
                fontWeight: FontWeight.w400,
                height: 1.25,
              ),
            ),
            SizedBox(height: 4.0 * scale),
            Text(
              summary,
              key: summaryKey,
              style: TextStyle(
                color: _settings.onSurfaceVariant,
                fontSize: 14.0 * scale,
                fontWeight: FontWeight.w400,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
