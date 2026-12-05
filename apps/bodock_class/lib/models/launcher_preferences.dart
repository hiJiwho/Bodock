/// AOSP Launcher3 Home Settings preference keys from `res/xml/launcher_preferences.xml`.
abstract final class AospPreferenceKeys {
  static const String notificationDots = 'pref_icon_badging';
  static const String addIconsToHome = 'pref_add_icon_to_home';
  static const String allowRotation = 'pref_allowRotation';
  static const String swipeToFeed = 'pref_swipe_to_feed';
  static const String suggestionsOnHome = 'pref_suggestions_home';
  static const String suggestionsInAllApps = 'pref_suggestions_all_apps';
  static const String gridOption = 'pref_grid_option';
}

/// Supported AOSP Launcher3 workspace grid profiles (`res/xml/device_profiles.xml`).
enum LauncherGridOption {
  grid4x4(columns: 4, rows: 4, hotseatCount: 4, label: '4×4'),
  grid4x5(columns: 4, rows: 5, hotseatCount: 4, label: '4×5'),
  grid5x5(columns: 5, rows: 5, hotseatCount: 5, label: '5×5'),
  grid6x5(columns: 6, rows: 5, hotseatCount: 6, label: '6×5');

  const LauncherGridOption({
    required this.columns,
    required this.rows,
    required this.hotseatCount,
    required this.label,
  });

  final int columns;
  final int rows;
  final int hotseatCount;
  final String label;

  /// Whether this is the wide landscape / tablet profile (`6_by_5` in AOSP `device_profiles.xml`).
  bool get isLandscapeProfile => columns >= 6;

  /// Default landscape/tablet grid profile from AOSP `res/xml/device_profiles.xml`.
  static const LauncherGridOption defaultLandscape = LauncherGridOption.grid6x5;

  static LauncherGridOption fromDimensions(int columns, int rows) {
    for (final option in values) {
      if (option.columns == columns && option.rows == rows) {
        return option;
      }
    }
    return LauncherGridOption.grid4x5;
  }
}

/// Mirrors AOSP Launcher3 `res/xml/launcher_preferences.xml` Home settings state.
class LauncherPreferences {
  const LauncherPreferences({
    this.notificationDots = false,
    this.addIconsToHome = true,
    this.allowHomeRotation = false,
    this.swipeToAccessFeed = true,
    this.suggestionsOnHome = true,
    this.suggestionsInAllApps = true,
    this.gridOption = LauncherGridOption.grid4x5,
  });

  /// `pref_icon_badging`: Notification dots (planned NotificationListenerService hook).
  final bool notificationDots;

  /// `pref_add_icon_to_home` (default true): Add app icons to home screen for new apps.
  final bool addIconsToHome;

  /// `pref_allowRotation` (default false): Allow home screen rotation when phone is rotated.
  final bool allowHomeRotation;

  /// Swipe right to access Google / web feed.
  final bool swipeToAccessFeed;

  /// Show suggested apps on Home screen.
  final bool suggestionsOnHome;

  /// Show predicted app suggestions row in All Apps drawer.
  final bool suggestionsInAllApps;

  /// Workspace grid size (`4×4`, `4×5`, `5×5`).
  final LauncherGridOption gridOption;

  int get gridColumns => gridOption.columns;
  int get gridRows => gridOption.rows;
  int get hotseatCount => gridOption.hotseatCount;

  LauncherPreferences copyWith({
    bool? notificationDots,
    bool? addIconsToHome,
    bool? allowHomeRotation,
    bool? swipeToAccessFeed,
    bool? suggestionsOnHome,
    bool? suggestionsInAllApps,
    LauncherGridOption? gridOption,
  }) {
    return LauncherPreferences(
      notificationDots: notificationDots ?? this.notificationDots,
      addIconsToHome: addIconsToHome ?? this.addIconsToHome,
      allowHomeRotation: allowHomeRotation ?? this.allowHomeRotation,
      swipeToAccessFeed: swipeToAccessFeed ?? this.swipeToAccessFeed,
      suggestionsOnHome: suggestionsOnHome ?? this.suggestionsOnHome,
      suggestionsInAllApps: suggestionsInAllApps ?? this.suggestionsInAllApps,
      gridOption: gridOption ?? this.gridOption,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      AospPreferenceKeys.notificationDots: notificationDots,
      AospPreferenceKeys.addIconsToHome: addIconsToHome,
      AospPreferenceKeys.allowRotation: allowHomeRotation,
      AospPreferenceKeys.swipeToFeed: swipeToAccessFeed,
      AospPreferenceKeys.suggestionsOnHome: suggestionsOnHome,
      AospPreferenceKeys.suggestionsInAllApps: suggestionsInAllApps,
      AospPreferenceKeys.gridOption: gridOption.name,
    };
  }

  factory LauncherPreferences.fromJson(Map<String, dynamic> json) {
    final gridName = json[AospPreferenceKeys.gridOption] as String?;
    final grid = LauncherGridOption.values.firstWhere(
      (g) => g.name == gridName,
      orElse: () => LauncherGridOption.grid4x5,
    );
    return LauncherPreferences(
      notificationDots:
          (json[AospPreferenceKeys.notificationDots] as bool?) ?? false,
      addIconsToHome:
          (json[AospPreferenceKeys.addIconsToHome] as bool?) ?? true,
      allowHomeRotation:
          (json[AospPreferenceKeys.allowRotation] as bool?) ?? false,
      swipeToAccessFeed:
          (json[AospPreferenceKeys.swipeToFeed] as bool?) ?? true,
      suggestionsOnHome:
          (json[AospPreferenceKeys.suggestionsOnHome] as bool?) ?? true,
      suggestionsInAllApps:
          (json[AospPreferenceKeys.suggestionsInAllApps] as bool?) ?? true,
      gridOption: grid,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LauncherPreferences &&
        other.notificationDots == notificationDots &&
        other.addIconsToHome == addIconsToHome &&
        other.allowHomeRotation == allowHomeRotation &&
        other.swipeToAccessFeed == swipeToAccessFeed &&
        other.suggestionsOnHome == suggestionsOnHome &&
        other.suggestionsInAllApps == suggestionsInAllApps &&
        other.gridOption == gridOption;
  }

  @override
  int get hashCode => Object.hash(
        notificationDots,
        addIconsToHome,
        allowHomeRotation,
        swipeToAccessFeed,
        suggestionsOnHome,
        suggestionsInAllApps,
        gridOption,
      );
}
