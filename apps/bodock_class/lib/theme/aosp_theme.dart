import 'package:material_ui/material_ui.dart';

/// Material You wallpapers modeled after Android 15 / AOSP Launcher3 themes.
enum AospWallpaperPreset {
  pixelOcean(
    id: 'pixel_ocean',
    name: '픽셀 오션',
    baseColor: Color(0xFF0E1624),
    blobA: Color(0xFF285399),
    blobB: Color(0xFF19788F),
    blobC: Color(0xFF4C3C82),
    accent: Color(0xFFA8C7FA),
  ),
  materialSage(
    id: 'material_sage',
    name: '머티리얼 세이지',
    baseColor: Color(0xFF0F1915),
    blobA: Color(0xFF21644B),
    blobB: Color(0xFF3E6F4E),
    blobC: Color(0xFF1A4B5C),
    accent: Color(0xFFA6E5C0),
  ),
  duskLavender(
    id: 'dusk_lavender',
    name: '더스크 라벤더',
    baseColor: Color(0xFF161221),
    blobA: Color(0xFF563B8C),
    blobB: Color(0xFF7A3F6E),
    blobC: Color(0xFF2F4578),
    accent: Color(0xFFD9C2FF),
  ),
  warmTerracotta(
    id: 'warm_terracotta',
    name: '웜 테라코타',
    baseColor: Color(0xFF1D1311),
    blobA: Color(0xFF8C412B),
    blobB: Color(0xFF6B3E52),
    blobC: Color(0xFF915F2D),
    accent: Color(0xFFFFCDB8),
  );

  const AospWallpaperPreset({
    required this.id,
    required this.name,
    required this.baseColor,
    required this.blobA,
    required this.blobB,
    required this.blobC,
    required this.accent,
  });

  final String id;
  final String name;
  final Color baseColor;
  final Color blobA;
  final Color blobB;
  final Color blobC;
  final Color accent;
}

/// Exact Material You color tokens and dimensions extracted from AOSP
/// Launcher3/res/values/colors.xml, values-night/colors.xml, and dimens.xml.
abstract final class AospThemeTokens {
  // Surface & container palette — Dark (values-night/colors.xml)
  static const Color systemSurfaceDark = Color(0xFF121318);
  static const Color systemSurfaceContainerLowestDark = Color(0xFF0C0E13);
  static const Color systemSurfaceContainerLowDark = Color(0xFF1A1B20);
  static const Color systemSurfaceContainerDark = Color(0xFF1E1F25);
  static const Color systemSurfaceContainerHighDark = Color(0xFF282A2F);
  static const Color systemSurfaceContainerHighestDark = Color(0xFF33343A);
  static const Color systemPrimaryDark = Color(0xFFB0C6FF);
  static const Color systemPrimaryContainerDark = Color(0xFF2F4578);
  static const Color systemOnPrimaryFixed = Color(0xFF001945);
  static const Color systemOnSurfaceDark = Color(0xFFE2E2E9);
  static const Color systemOnSurfaceVariantDark = Color(0xFFC5C6D0);
  static const Color outlineVariantDark = Color(0xFF44464F);
  static const Color allAppsScrimDark = Color(0xFF121318);
  static const Color allAppsHeaderProtectionDark = Color(0xFF1A1B20);

  // Surface & container palette — Light (values/colors.xml)
  static const Color systemSurfaceLight = Color(0xFFFAF8FF);
  static const Color systemSurfaceContainerLowestLight = Color(0xFFFFFFFF);
  static const Color systemSurfaceContainerLowLight = Color(0xFFF4F3FA);
  static const Color systemSurfaceContainerLight = Color(0xFFEEEDF4);
  static const Color systemSurfaceContainerHighLight = Color(0xFFE8E7EF);
  static const Color systemSurfaceContainerHighestLight = Color(0xFFE2E2E9);
  static const Color systemPrimaryLight = Color(0xFF475D92);
  static const Color systemPrimaryContainerLight = Color(0xFFD9E2FF);
  static const Color systemOnSurfaceLight = Color(0xFF1A1B20);
  static const Color systemOnSurfaceVariantLight = Color(0xFF44464F);
  static const Color outlineVariantLight = Color(0xFFC5C6D0);
  static const Color allAppsScrimLight = Color(0xFFDAD9E0);
  static const Color allAppsHeaderProtectionLight = Color(0xFFE2E2E9);

  // Folder & preview colors (colors.xml)
  static const Color folderPreviewDark = Color(0xFF1E1F20);
  static const Color folderPreviewLight = Color(0xFF7FCFFF);
  static const Color folderBackgroundDark = Color(0xFF1F2020);
  static const Color folderBackgroundLight = Color(0xFFEFEDED);
  static const Color folderTextDark = Color(0xFFE3E3E3);
  static const Color folderTextLight = Color(0xFF1F1F1F);
  static const Color folderHintDark = Color(0xFFC4C7C5);
  static const Color folderHintLight = Color(0xFF444746);

  // Page indicator, notification dots, drag & drop targets (colors.xml)
  static const Color paginationDotDark = Color(0xFFA8C7FA);
  static const Color paginationDotLight = Color(0xFF0B57D0);
  static const Color notificationDotDark = Color(0xFFC4EED0);
  static const Color notificationDotLight = Color(0xFF6DD58C);
  static const Color dropTargetHoverBgDark = Color(0xFF0842A0);
  static const Color dropTargetHoverTextDark = Color(0xFFD3E3FD);
  static const Color dropTargetHoverBgLight = Color(0xFFD3E3FD);
  static const Color dropTargetHoverTextLight = Color(0xFF041E49);
  static const Color workspaceAccentLight = Color(0xFFD3E3FD);
  static const Color workspaceAccentDark = Color(0xFF041E49);
  static const Color springLoadedPanelColor = Color(0x40FFFFFF);

  // Popup colors (colors.xml)
  static const Color popupColorPrimaryDark = Color(0xFF3C4043);
  static const Color popupColorSecondaryDark = Color(0xFF1E1F25);
  static const Color popupTextColorDark = Color(0xFFE2E2E9);
  static const Color popupColorPrimaryLight = Color(0xFFFFFFFF);
  static const Color popupColorSecondaryLight = Color(0xFFEEEDF4);
  static const Color popupTextColorLight = Color(0xFF1A1B20);

  // Widget picker colors (colors.xml)
  static const Color widgetPickerPrimarySurfaceDark = Color(0xFF1F2020);
  static const Color widgetPickerPrimarySurfaceLight = Color(0xFFEFEDED);
  static const Color widgetPickerSecondarySurfaceDark = Color(0xFF393939);
  static const Color widgetPickerSecondarySurfaceLight = Color(0xFFFAF9F8);
  static const Color widgetPickerTitleDark = Color(0xFFE3E3E3);
  static const Color widgetPickerTitleLight = Color(0xFF1F1F1F);
  static const Color widgetPickerSubtitleDark = Color(0xFFC4C7C5);
  static const Color widgetPickerSubtitleLight = Color(0xFF444746);
  static const Color widgetPickerCollapseHandleDark = Color(0xFF8E918F);
  static const Color widgetPickerCollapseHandleLight = Color(0xFF747775);
  static const Color widgetPickerAddButtonBgDark = Color(0xFFA8C7FA);
  static const Color widgetPickerAddButtonTextDark = Color(0xFF062E6F);
  static const Color widgetPickerAddButtonBgLight = Color(0xFF0B57D0);
  static const Color widgetPickerAddButtonTextLight = Color(0xFFFFFFFF);

  // Dimensions (dimens.xml & device_profiles.xml)
  static const double qsbBarHeight = 48.0;
  static const double dropTargetBarHeight = 56.0;
  static const double dropTargetTopMargin = 8.0;
  static const double dropTargetCornerRadius = 80.0;
  static const double pageIndicatorHeight = 24.0;
  static const double pageIndicatorDotRadius = 3.0;
  static const double dialogCornerRadius = 26.0;
  static const double widgetCornerRadius = 28.0;
  static const double enforcedRoundedCornerMaxRadius = 16.0;
  static const double folderCornerRadius = 28.0;
  static const double allAppsSearchBarHeight = 48.0;
  static const double allAppsDividerWidth = 128.0;
  static const double allAppsCellHeight = 104.0;
  static const double allAppsBorderSpace = 16.0;
  static const double cellLayoutPadding = 10.77;
  static const double landscapeCellLayoutPadding = 16.0;
  static const double dynamicGridCellBorderSpacing = 16.0;
  static const double iconDrawablePadding = 7.0;
  static const double landscapeIconDrawablePadding = 4.0;
  static const double sheetHandleWidth = 32.0;
  static const double sheetHandleHeight = 4.0;
  static const double popupWidth = 216.0;
  static const double popupRowHeight = 52.0;

  // Vertical-bar / Tablet landscape AOSP dimens (DeviceProfile.java, Hotseat.java,
  // values-land, values-sw600dp, values-sw720dp)
  static const double verticalHotseatWidth = 96.0;
  static const double verticalHotseatSidePadding = 16.0;
  static const double verticalHotseatEdgePadding = 24.0;
  static const double landscapeWorkspaceLeftPadding = 24.0;
  static const double tabletAllAppsMaxWidthLandscape = 868.0;
  static const double tabletAllAppsMaxWidthPortrait = 648.0;
  static const Color tabletScrimColor = Color(0x52000000);
  static const Color twoPaneSelectedHeaderLight = Color(0xFFC2E7FF);
  static const Color twoPaneSelectedHeaderDark = Color(0xFF004A77);

  // Spring-loaded & state transition scales (SpringLoadedState.java, AllAppsState.java)
  static const double springLoadedScale = 0.80;
  static const double allAppsWorkspaceScale = 0.97;
  static const Duration folderExpandDuration = Duration(milliseconds: 200);

  // Phone portrait framing cap (used only in portrait phone mode)
  static const double desktopWorkspaceMaxWidth = 440.0;
  static const double desktopBottomBarMaxWidth = 440.0;

  /// Smooth display scale factor for high-resolution desktop/FHD/4K viewports:
  /// - Phone (412×915), Tablet (1024×768), Laptop (1280×800): 1.0
  /// - FHD (1920×1080): 1.20
  /// - 4K (3840×2160): 2.40
  static double computeDisplayScale(Size size) {
    if (size.width <= size.height || size.width < 1440.0) {
      return 1.0;
    }
    final scaleW = size.width / 1440.0;
    final scaleH = size.height / 900.0;
    return (scaleW < scaleH ? scaleW : scaleH).clamp(1.0, 2.5);
  }

  // Exact BaseIcon.Workspace.Shadows text shadows for white workspace labels.
  static const List<Shadow> workspaceLabelShadows = [
    Shadow(color: Color(0x40000000), blurRadius: 1.5),
    Shadow(color: Color(0x89000000), blurRadius: 0.5, offset: Offset(0.5, 0.5)),
    Shadow(color: Color(0xB0000000), blurRadius: 2.0),
  ];
}

/// Runtime visual configuration controlled via Wallpaper & style / Home settings.
class LauncherVisualSettings {
  const LauncherVisualSettings({
    this.wallpaper = AospWallpaperPreset.pixelOcean,
    this.isDarkSurface = true,
    this.gridColumns = 15,
    this.gridRows = 9,
    this.displayScale = 1.0,
    this.highContrast = false,
  });

  final AospWallpaperPreset wallpaper;
  final bool isDarkSurface;
  final int gridColumns;
  final int gridRows;
  final double displayScale;
  final bool highContrast;

  Color get surfaceColor => isDarkSurface
      ? AospThemeTokens.systemSurfaceDark
      : AospThemeTokens.systemSurfaceLight;

  Color get surfaceContainerLowest => isDarkSurface
      ? AospThemeTokens.systemSurfaceContainerLowestDark
      : AospThemeTokens.systemSurfaceContainerLowestLight;

  Color get surfaceContainerLow => isDarkSurface
      ? AospThemeTokens.systemSurfaceContainerLowDark
      : AospThemeTokens.systemSurfaceContainerLowLight;

  Color get surfaceContainer => isDarkSurface
      ? AospThemeTokens.systemSurfaceContainerDark
      : AospThemeTokens.systemSurfaceContainerLight;

  Color get surfaceContainerHigh => isDarkSurface
      ? AospThemeTokens.systemSurfaceContainerHighDark
      : AospThemeTokens.systemSurfaceContainerHighLight;

  Color get surfaceContainerHighest => isDarkSurface
      ? AospThemeTokens.systemSurfaceContainerHighestDark
      : AospThemeTokens.systemSurfaceContainerHighestLight;

  Color get onSurface => isDarkSurface
      ? AospThemeTokens.systemOnSurfaceDark
      : AospThemeTokens.systemOnSurfaceLight;

  Color get onSurfaceVariant => highContrast
      ? onSurface
      : (isDarkSurface
          ? AospThemeTokens.systemOnSurfaceVariantDark
          : AospThemeTokens.systemOnSurfaceVariantLight);

  Color get outlineVariant => highContrast
      ? onSurface
      : (isDarkSurface
          ? AospThemeTokens.outlineVariantDark
          : AospThemeTokens.outlineVariantLight);

  Color get allAppsScrim => isDarkSurface
      ? AospThemeTokens.allAppsScrimDark
      : AospThemeTokens.allAppsScrimLight;

  Color get allAppsHeaderProtection => isDarkSurface
      ? AospThemeTokens.allAppsHeaderProtectionDark
      : AospThemeTokens.allAppsHeaderProtectionLight;

  Color get primaryColor => isDarkSurface
      ? AospThemeTokens.systemPrimaryDark
      : AospThemeTokens.systemPrimaryLight;

  Color get primaryContainer => isDarkSurface
      ? AospThemeTokens.systemPrimaryContainerDark
      : AospThemeTokens.systemPrimaryContainerLight;

  Color get popupColorPrimary => isDarkSurface
      ? AospThemeTokens.popupColorPrimaryDark
      : AospThemeTokens.popupColorPrimaryLight;

  Color get popupBackground => isDarkSurface
      ? AospThemeTokens.popupColorSecondaryDark
      : AospThemeTokens.popupColorSecondaryLight;

  Color get popupTextColor => isDarkSurface
      ? AospThemeTokens.popupTextColorDark
      : AospThemeTokens.popupTextColorLight;

  Color get folderPreviewColor => isDarkSurface
      ? AospThemeTokens.folderPreviewDark
      : AospThemeTokens.folderPreviewLight;

  Color get folderBackground => isDarkSurface
      ? AospThemeTokens.folderBackgroundDark
      : AospThemeTokens.folderBackgroundLight;

  Color get folderText => isDarkSurface
      ? AospThemeTokens.folderTextDark
      : AospThemeTokens.folderTextLight;

  Color get folderHint => isDarkSurface
      ? AospThemeTokens.folderHintDark
      : AospThemeTokens.folderHintLight;

  Color get notificationDotColor => isDarkSurface
      ? AospThemeTokens.notificationDotDark
      : AospThemeTokens.notificationDotLight;

  Color get dropTargetHoverBg => isDarkSurface
      ? AospThemeTokens.dropTargetHoverBgDark
      : AospThemeTokens.dropTargetHoverBgLight;

  Color get dropTargetHoverText => isDarkSurface
      ? AospThemeTokens.dropTargetHoverTextDark
      : AospThemeTokens.dropTargetHoverTextLight;

  Color get widgetPickerPrimarySurface => isDarkSurface
      ? AospThemeTokens.widgetPickerPrimarySurfaceDark
      : AospThemeTokens.widgetPickerPrimarySurfaceLight;

  Color get widgetPickerSecondarySurface => isDarkSurface
      ? AospThemeTokens.widgetPickerSecondarySurfaceDark
      : AospThemeTokens.widgetPickerSecondarySurfaceLight;

  Color get widgetPickerTitle => isDarkSurface
      ? AospThemeTokens.widgetPickerTitleDark
      : AospThemeTokens.widgetPickerTitleLight;

  Color get widgetPickerSubtitle => isDarkSurface
      ? AospThemeTokens.widgetPickerSubtitleDark
      : AospThemeTokens.widgetPickerSubtitleLight;

  Color get widgetPickerCollapseHandle => isDarkSurface
      ? AospThemeTokens.widgetPickerCollapseHandleDark
      : AospThemeTokens.widgetPickerCollapseHandleLight;

  Color get widgetPickerAddButtonBg => isDarkSurface
      ? AospThemeTokens.widgetPickerAddButtonBgDark
      : AospThemeTokens.widgetPickerAddButtonBgLight;

  Color get widgetPickerAddButtonText => isDarkSurface
      ? AospThemeTokens.widgetPickerAddButtonTextDark
      : AospThemeTokens.widgetPickerAddButtonTextLight;

  Color get twoPaneSelectedHeader => isDarkSurface
      ? AospThemeTokens.twoPaneSelectedHeaderDark
      : AospThemeTokens.twoPaneSelectedHeaderLight;

  bool get isFineGrid => gridColumns >= 9 || gridRows >= 9;

  double get iconSize {
    if (isFineGrid) return 54.0;
    if (gridColumns >= 6) return 58.0;
    if (gridColumns >= 5) return 56.0;
    return 54.0;
  }

  double get iconTextSize {
    if (isFineGrid) return 12.5;
    return gridColumns >= 5 ? 14.0 : 13.0;
  }

  double get iconDrawablePadding =>
      isFineGrid ? 3.5 : AospThemeTokens.iconDrawablePadding;

  double get scaledIconSize => iconSize * displayScale;
  double get scaledIconTextSize => iconTextSize * displayScale;

  LauncherVisualSettings copyWith({
    AospWallpaperPreset? wallpaper,
    bool? isDarkSurface,
    int? gridColumns,
    int? gridRows,
    double? displayScale,
    bool? highContrast,
  }) {
    return LauncherVisualSettings(
      wallpaper: wallpaper ?? this.wallpaper,
      isDarkSurface: isDarkSurface ?? this.isDarkSurface,
      gridColumns: gridColumns ?? this.gridColumns,
      gridRows: gridRows ?? this.gridRows,
      displayScale: displayScale ?? this.displayScale,
      highContrast: highContrast ?? this.highContrast,
    );
  }
}
