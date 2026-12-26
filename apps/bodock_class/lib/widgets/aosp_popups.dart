import '../theme/boardest_theme.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';

/// Exact AOSP `res/layout/longpress_options_menu.xml` (`OptionsPopupView`) actions.
enum HomeOptionAction {
  bodockSettings,
  changeWallpaper,
  wallpaperAndStyle,
  routinePresets,
  widgets,
  homeSettings,
}

/// Exact AOSP `res/layout/popup_container.xml` (`PopupContainerWithArrow`) actions.
enum ItemOptionAction {
  pinToDock,
  appInfo,
  uninstall,
  resize,
  remove,
}

/// Actions for long-pressing or right-clicking an icon in All Apps.
enum AllAppsItemAction {
  addToHome,
  pinToDock,
  appInfo,
  uninstall,
}

/// Minimum viewport margin (logical px) kept around AOSP context popups.
const double kAospPopupViewportMargin = 12.0;

/// Computes an overlay-local [RelativeRect] anchored to [anchorContext]'s
/// [RenderBox] (preferred), [anchorGlobalRect], or fallback [globalPosition].
///
/// Flips horizontally/vertically when the menu would overflow the overlay and
/// clamps inside `[margin, overlaySize - margin]` so menus never drift off-screen
/// or misalign under nested overlays / display scaling.
RelativeRect computeAospPopupPosition(
  BuildContext context, {
  Offset? globalPosition,
  BuildContext? anchorContext,
  Rect? anchorGlobalRect,
  Size? estimatedMenuSize,
  double margin = kAospPopupViewportMargin,
}) {
  final overlayObj = Overlay.of(context).context.findRenderObject();
  if (overlayObj is! RenderBox || !overlayObj.hasSize || !overlayObj.attached) {
    final pos = globalPosition ?? Offset.zero;
    return RelativeRect.fromLTRB(pos.dx, pos.dy, 0, 0);
  }
  final overlaySize = overlayObj.size;

  Rect anchorRect;
  final anchorObj = anchorContext?.findRenderObject();
  if (anchorObj is RenderBox && anchorObj.hasSize && anchorObj.attached) {
    final topLeft = anchorObj.localToGlobal(Offset.zero, ancestor: overlayObj);
    final bottomRight = anchorObj.localToGlobal(
      anchorObj.size.bottomRight(Offset.zero),
      ancestor: overlayObj,
    );
    anchorRect = Rect.fromPoints(topLeft, bottomRight);
  } else if (anchorGlobalRect != null) {
    final topLeft = overlayObj.globalToLocal(anchorGlobalRect.topLeft);
    final bottomRight = overlayObj.globalToLocal(anchorGlobalRect.bottomRight);
    anchorRect = Rect.fromPoints(topLeft, bottomRight);
  } else {
    final raw = globalPosition ?? Offset.zero;
    final local = overlayObj.globalToLocal(raw);
    anchorRect = Rect.fromLTWH(local.dx, local.dy, 1, 1);
  }

  final estW = estimatedMenuSize?.width ?? AospThemeTokens.popupWidth;
  final estH = estimatedMenuSize?.height ?? (AospThemeTokens.popupRowHeight * 4);
  final effectiveMargin = math.min(
    margin,
    math.min(overlaySize.width, overlaySize.height) / 4,
  );

  double left = anchorRect.left;
  if (left + estW > overlaySize.width - effectiveMargin) {
    left = anchorRect.right - estW;
  }
  final maxLeft = math.max(
    effectiveMargin,
    overlaySize.width - estW - effectiveMargin,
  );
  left = left.clamp(effectiveMargin, maxLeft);

  double top = anchorRect.bottom;
  if (top + estH > overlaySize.height - effectiveMargin) {
    top = anchorRect.top - estH;
  }
  final maxTop = math.max(
    effectiveMargin,
    overlaySize.height - estH - effectiveMargin,
  );
  top = top.clamp(effectiveMargin, maxTop);

  final right = math.max(effectiveMargin, overlaySize.width - (left + estW));
  final bottom = math.max(effectiveMargin, overlaySize.height - (top + 1));
  return RelativeRect.fromLTRB(left, top, right, bottom);
}

bool _isUninstallableSystemApp(LauncherItem item) {
  if (item.type != LauncherItemType.app) return false;
  final pkg = item.packageName;
  if (pkg == null || pkg.isEmpty) return false;
  if (pkg.startsWith('bodock.module.')) return false;
  if (item.url?.startsWith('bodock://') ?? false) return false;
  return true;
}

/// Shows the exact AOSP `OptionsPopupView` menu (`Wallpaper & style`, `Widgets`,
/// `Home settings`) when long-pressing or right-clicking empty workspace space.
Future<HomeOptionAction?> showHomeOptionsPopup(
  BuildContext context,
  Offset globalPosition,
  LauncherVisualSettings settings, {
  BuildContext? anchorContext,
  Rect? anchorGlobalRect,
}) {
  final rawOverlay = Overlay.maybeOf(context)?.context.findRenderObject();
  final overlaySize = (rawOverlay is RenderBox && rawOverlay.hasSize && rawOverlay.attached)
      ? rawOverlay.size
      : MediaQuery.sizeOf(context);
  final popupMaxWidth = math.min(280.0, math.max(AospThemeTokens.popupWidth, overlaySize.width - 32.0));
  final popupMinWidth = math.min(AospThemeTokens.popupWidth, popupMaxWidth);
  final estimatedSize = Size(popupMinWidth, AospThemeTokens.popupRowHeight * 6 + 16.0);
  return showMenu<HomeOptionAction>(
    context: context,
    color: settings.popupBackground,
    elevation: 2,
    constraints: BoxConstraints(
      minWidth: popupMinWidth,
      maxWidth: popupMaxWidth,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
    ),
    position: computeAospPopupPosition(
      context,
      globalPosition: globalPosition,
      anchorContext: anchorContext,
      anchorGlobalRect: anchorGlobalRect,
      estimatedMenuSize: estimatedSize,
    ),
    items: [
      _aospPopupItem(
        key: const Key('home_option_bodock_settings'),
        value: HomeOptionAction.bodockSettings,
        icon: Icons.tune_rounded,
        label: 'Bodock 설정',
        settings: settings,
      ),
      _aospPopupItem(
        key: const Key('home_option_change_wallpaper'),
        value: HomeOptionAction.changeWallpaper,
        icon: Icons.photo_library_outlined,
        label: '배경화면 사진 변경',
        settings: settings,
      ),
      _aospPopupItem(
        key: const Key('home_option_wallpaper_style'),
        value: HomeOptionAction.wallpaperAndStyle,
        icon: Icons.palette_outlined,
        label: '배경화면 및 스타일',
        settings: settings,
      ),
      _aospPopupItem(
        key: const Key('home_option_routine_presets'),
        value: HomeOptionAction.routinePresets,
        icon: Icons.dashboard_customize_outlined,
        label: '수업 루틴 프리셋',
        settings: settings,
      ),
      _aospPopupItem(
        key: const Key('home_option_widgets'),
        value: HomeOptionAction.widgets,
        icon: Icons.widgets_outlined,
        label: '위젯',
        settings: settings,
      ),
      _aospPopupItem(
        key: const Key('home_option_home_settings'),
        value: HomeOptionAction.homeSettings,
        icon: Icons.settings_outlined,
        label: '홈 화면 설정',
        settings: settings,
      ),
    ],
  );
}

/// Shows exact AOSP `PopupContainerWithArrow` menu (`res/layout/popup_container.xml`)
/// when long-pressing or right-clicking a workspace icon, folder, or widget.
Future<ItemOptionAction?> showItemContextPopup(
  BuildContext context,
  Offset globalPosition,
  LauncherItem item,
  LauncherVisualSettings settings, {
  BuildContext? anchorContext,
  Rect? anchorGlobalRect,
}) {
  final rawOverlay = Overlay.maybeOf(context)?.context.findRenderObject();
  final overlaySize = (rawOverlay is RenderBox && rawOverlay.hasSize && rawOverlay.attached)
      ? rawOverlay.size
      : MediaQuery.sizeOf(context);
  final items = <PopupMenuEntry<ItemOptionAction>>[
    if ((item.type == LauncherItemType.app ||
            item.type == LauncherItemType.webShortcut) &&
        item.container != AospFavorites.containerHotseat)
      _aospPopupItem(
        key: const Key('item_option_pin_to_dock'),
        value: ItemOptionAction.pinToDock,
        icon: Icons.dock_rounded,
        label: '독에 고정',
        settings: settings,
      ),
    if (item.type == LauncherItemType.app ||
        item.type == LauncherItemType.webShortcut)
      _aospPopupItem(
        key: const Key('item_option_app_info'),
        value: ItemOptionAction.appInfo,
        icon: Icons.info_outline_rounded,
        label: '앱 정보',
        settings: settings,
      ),
    if (_isUninstallableSystemApp(item))
      _aospPopupItem(
        key: const Key('item_option_uninstall'),
        value: ItemOptionAction.uninstall,
        icon: Icons.delete_outline_rounded,
        label: '앱 삭제',
        settings: settings,
      ),
    if (item.type == LauncherItemType.webWidget)
      _aospPopupItem(
        key: const Key('item_option_resize'),
        value: ItemOptionAction.resize,
        icon: Icons.open_in_full_rounded,
        label: '크기 조절',
        settings: settings,
      ),
    _aospPopupItem(
      key: const Key('item_option_remove'),
      value: ItemOptionAction.remove,
      icon: Icons.close_rounded,
      label: '홈에서 제거',
      settings: settings,
    ),
  ];

  final popupMaxWidth = math.min(280.0, math.max(AospThemeTokens.popupWidth, overlaySize.width - 32.0));
  final popupMinWidth = math.min(AospThemeTokens.popupWidth, popupMaxWidth);
  return showMenu<ItemOptionAction>(
    context: context,
    color: settings.popupBackground,
    elevation: 2,
    constraints: BoxConstraints(
      minWidth: popupMinWidth,
      maxWidth: popupMaxWidth,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
    ),
    position: computeAospPopupPosition(
      context,
      globalPosition: globalPosition,
      anchorContext: anchorContext,
      anchorGlobalRect: anchorGlobalRect,
      estimatedMenuSize: Size(
        popupMinWidth,
        items.length * AospThemeTokens.popupRowHeight + 16.0,
      ),
    ),
    items: items,
  );
}

/// Shows exact AOSP `PopupContainerWithArrow` menu for an app icon in All Apps.
Future<AllAppsItemAction?> showAllAppsItemPopup(
  BuildContext context,
  Offset globalPosition,
  LauncherVisualSettings settings, {
  LauncherItem? item,
  BuildContext? anchorContext,
  Rect? anchorGlobalRect,
}) {
  final rawOverlay = Overlay.maybeOf(context)?.context.findRenderObject();
  final overlaySize = (rawOverlay is RenderBox && rawOverlay.hasSize && rawOverlay.attached)
      ? rawOverlay.size
      : MediaQuery.sizeOf(context);
  final popupMaxWidth = math.min(280.0, math.max(AospThemeTokens.popupWidth, overlaySize.width - 32.0));
  final popupMinWidth = math.min(AospThemeTokens.popupWidth, popupMaxWidth);
  final itemCount = (item != null && _isUninstallableSystemApp(item)) ? 4 : 3;
  final estimatedSize = Size(
    popupMinWidth,
    itemCount * AospThemeTokens.popupRowHeight + 16.0,
  );
  return showMenu<AllAppsItemAction>(
    context: context,
    color: settings.popupBackground,
    elevation: 2,
    constraints: BoxConstraints(
      minWidth: popupMinWidth,
      maxWidth: popupMaxWidth,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AospThemeTokens.dialogCornerRadius),
    ),
    position: computeAospPopupPosition(
      context,
      globalPosition: globalPosition,
      anchorContext: anchorContext,
      anchorGlobalRect: anchorGlobalRect,
      estimatedMenuSize: estimatedSize,
    ),
    items: [
      _aospPopupItem(
        key: const Key('all_apps_option_add_to_home'),
        value: AllAppsItemAction.addToHome,
        icon: Icons.add_to_home_screen_rounded,
        label: '홈 화면에 추가',
        settings: settings,
      ),
      _aospPopupItem(
        key: const Key('all_apps_option_pin_to_dock'),
        value: AllAppsItemAction.pinToDock,
        icon: Icons.dock_rounded,
        label: '독에 고정',
        settings: settings,
      ),
      _aospPopupItem(
        key: const Key('all_apps_option_app_info'),
        value: AllAppsItemAction.appInfo,
        icon: Icons.info_outline_rounded,
        label: '앱 정보',
        settings: settings,
      ),
      if (item != null && _isUninstallableSystemApp(item))
        _aospPopupItem(
          key: const Key('all_apps_option_uninstall'),
          value: AllAppsItemAction.uninstall,
          icon: Icons.delete_outline_rounded,
          label: '앱 삭제',
          settings: settings,
        ),
    ],
  );
}

PopupMenuItem<T> _aospPopupItem<T>({
  Key? key,
  required T value,
  required IconData icon,
  required String label,
  required LauncherVisualSettings settings,
}) {
  final textColor = settings.popupTextColor;
  return PopupMenuItem<T>(
    key: key,
    value: value,
    height: AospThemeTokens.popupRowHeight,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: Row(
      children: [
        Icon(icon, size: 20, color: textColor),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: textColor,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Material You Wallpaper & Style bottom sheet.
class WallpaperStyleSheet extends StatelessWidget {
  const WallpaperStyleSheet({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
  });

  final LauncherVisualSettings settings;
  final ValueChanged<LauncherVisualSettings> onSettingsChanged;

  @override
  Widget build(BuildContext context) {
    final s = AospThemeTokens.computeDisplayScale(MediaQuery.sizeOf(context));
    final a11y = BodockAccessibilityFlags.of(context);
    final localTheme = applyClassAccessibilityTheme(
      ThemeData(
        useMaterial3: true,
        brightness: settings.isDarkSurface ? Brightness.dark : Brightness.light,
        colorSchemeSeed: settings.primaryColor,
        fontFamily: BoardestTokens.fontFamily,
        fontFamilyFallback: BoardestTokens.fontFamilyFallback,
      ),
      highContrast: a11y.highContrast,
      boldText: a11y.boldText,
      accentColor: settings.primaryColor,
    );
    final handleColor = a11y.highContrast
        ? settings.onSurface
        : (settings.isDarkSurface
            ? settings.outlineVariant
            : settings.widgetPickerCollapseHandle);

    return Theme(
      data: localTheme,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              Navigator.of(context).maybePop();
            },
          },
          child: Material(
        color: settings.folderBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AospThemeTokens.dialogCornerRadius * s),
          ),
          side: a11y.highContrast
              ? BorderSide(color: settings.onSurface, width: 2.0)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 480.0 * s),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20 * s, 12 * s, 20 * s, 20 * s),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: Center(
                        child: Container(
                          key: const Key('wallpaper_sheet_handle'),
                          width: AospThemeTokens.sheetHandleWidth * s,
                          height: AospThemeTokens.sheetHandleHeight * s,
                          decoration: BoxDecoration(
                            color: handleColor,
                            borderRadius: BorderRadius.circular(2 * s),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: 14 * s),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '배경화면 및 스타일',
                            style: TextStyle(
                              color: settings.onSurface,
                              fontSize: 22 * s,
                              fontWeight: bodockBoostFontWeight(
                                FontWeight.w500,
                                boldText: a11y.boldText,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: const Key('wallpaper_sheet_close_button'),
                          tooltip: '배경화면 및 스타일 닫기',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icon(
                            Icons.close_rounded,
                            color: settings.onSurface,
                            size: 22 * s,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 16 * s),
                    Column(
                      children: [
                        for (var row = 0;
                            row < AospWallpaperPreset.values.length;
                            row += 2) ...[
                          if (row > 0) SizedBox(height: 12 * s),
                          Row(
                            children: [
                              for (var col = 0; col < 2; col++) ...[
                                if (col > 0) SizedBox(width: 12 * s),
                                if (row + col <
                                    AospWallpaperPreset.values.length)
                                  Expanded(
                                    child: _buildWallpaperPresetCard(
                                      context,
                                      AospWallpaperPreset.values[row + col],
                                      s,
                                    ),
                                  )
                                else
                                  const Expanded(child: SizedBox.shrink()),
                              ],
                            ],
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: 14 * s),
                    SwitchListTile(
                      key: const Key('wallpaper_dark_theme_switch'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '다크 테마',
                        style: TextStyle(
                          color: settings.onSurface,
                          fontSize: 16 * s,
                        ),
                      ),
                      value: settings.isDarkSurface,
                      onChanged: (value) {
                        onSettingsChanged(
                          settings.copyWith(isDarkSurface: value),
                        );
                        Navigator.of(context).pop();
                      },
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

  Widget _buildWallpaperPresetCard(
    BuildContext context,
    AospWallpaperPreset preset,
    double s,
  ) {
    final isSelected = settings.wallpaper == preset;
    final cardSurface = settings.isDarkSurface
        ? settings.surfaceContainerHigh
        : settings.widgetPickerSecondarySurface;
    final selectedBorder =
        settings.isDarkSurface ? preset.accent : settings.primaryColor;

    return Material(
      color: cardSurface,
      borderRadius: BorderRadius.circular(18 * s),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('wallpaper_preset_${preset.id}'),
        onTap: () {
          onSettingsChanged(settings.copyWith(wallpaper: preset));
          Navigator.of(context).pop();
        },
        borderRadius: BorderRadius.circular(18 * s),
        child: Container(
          padding: EdgeInsets.all(10 * s),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18 * s),
            border: Border.all(
              color: isSelected ? selectedBorder : Colors.transparent,
              width: 2 * s,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 46 * s,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12 * s),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [preset.blobA, preset.blobB],
                  ),
                ),
              ),
              SizedBox(height: 8 * s),
              Text(
                preset.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: settings.onSurface,
                  fontSize: 13 * s,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
