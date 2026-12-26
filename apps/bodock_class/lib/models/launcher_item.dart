import 'package:material_ui/material_ui.dart';

/// AOSP Launcher3 Favorites constants mirrored on the Dart side.
abstract final class AospFavorites {
  static const int itemTypeApplication = 0;
  static const int itemTypeFolder = 2;
  static const int itemTypeAppWidget = 4;
  static const int itemTypeCustomAppWidget = 5;
  static const int itemTypeDeepShortcut = 6;

  static const int containerDesktop = -100;
  static const int containerHotseat = -101;
}

/// Logical item categories rendered by Flutter widgets.
enum LauncherItemType {
  app,
  folder,
  webWidget,
  webShortcut,
}

/// Identifies which runtime is executing the verbatim AOSP Java/Kotlin engine.
enum EngineBackend {
  androidJava('AOSP 엔진 · Android Java'),
  jvmStdio('AOSP 엔진 · JVM'),
  standaloneFallback('독립 미리보기');

  const EngineBackend(this.label);
  final String label;
}

/// Represents a Launcher3 ItemInfo / FolderInfo synchronized with the Java engine.
class LauncherItem {
  const LauncherItem({
    required this.id,
    required this.title,
    required this.itemType,
    this.container = AospFavorites.containerDesktop,
    this.screenId = 0,
    this.cellX = 0,
    this.cellY = 0,
    this.spanX = 1,
    this.spanY = 1,
    this.minSpanX = 1,
    this.minSpanY = 1,
    this.rank = 0,
    this.packageName,
    this.url,
    this.iconBase64,
    this.iconData,
    this.colorValue = 0xFF4285F4,
    this.badgeCount = 0,
    this.folderItems = const [],
    this.previewItemIds = const [],
    this.folderCountX = 2,
    this.folderCountY = 2,
  });

  final int id;
  final String title;
  final int itemType;
  final int container;
  final int screenId;
  final int cellX;
  final int cellY;
  final int spanX;
  final int spanY;
  final int minSpanX;
  final int minSpanY;
  final int rank;
  final String? packageName;
  final String? url;
  final String? iconBase64;
  final IconData? iconData;
  final int colorValue;

  /// Placeholder for future Android NotificationListenerService badge counts.
  final int badgeCount;

  final List<LauncherItem> folderItems;
  final List<int> previewItemIds;
  final int folderCountX;
  final int folderCountY;

  LauncherItemType get type {
    switch (itemType) {
      case AospFavorites.itemTypeApplication:
        return LauncherItemType.app;
      case AospFavorites.itemTypeFolder:
        return LauncherItemType.folder;
      case AospFavorites.itemTypeAppWidget:
      case AospFavorites.itemTypeCustomAppWidget:
        return LauncherItemType.webWidget;
      case AospFavorites.itemTypeDeepShortcut:
      default:
        return LauncherItemType.webShortcut;
    }
  }

  bool get isWidget => type == LauncherItemType.webWidget;
  bool get isFolder => type == LauncherItemType.folder;
  bool get isInHotseat => container == AospFavorites.containerHotseat;

  /// Whether this item is the pinned AOSP At a Glance / Smartspace widget at row 0
  /// (mirrors `CellLayoutLayoutParams.canReorder = false` in AOSP Launcher3).
  bool get isPinnedSmartspace => isWidget && widgetKind == 'clock_weather';

  /// Normalized widget placeholder kind derived from [url] (`widget://...`)
  /// or [packageName] (`widget....`), e.g. `clock_weather`, `analog_clock`,
  /// `digital_clock`, `weather_forecast`, `calendar_agenda`, `search_bar`, `quick_note`.
  String? get widgetKind {
    if (!isWidget) return null;
    final u = url;
    if (u != null && u.startsWith('widget://')) {
      return u.substring('widget://'.length);
    }
    final pkg = packageName;
    if (pkg != null && pkg.startsWith('widget.')) {
      return pkg.substring('widget.'.length);
    }
    return null;
  }

  Color get accentColor => Color(colorValue);

  IconData get resolvedIcon {
    if (iconData != null) {
      return iconData!;
    }
    if (type == LauncherItemType.folder) {
      return Icons.folder_rounded;
    }
    if (type == LauncherItemType.webWidget) {
      switch (widgetKind) {
        case 'bodock_big_clock':
        case 'bodock_remaining_time':
          return Icons.timer_rounded;
        case 'bodock_daily_timetable':
        case 'bodock_current_class':
          return Icons.calendar_view_week_rounded;
        case 'bodock_meal_today':
        case 'bodock_meal_tomorrow':
          return Icons.restaurant_rounded;
        case 'bodock_cloud_storage':
          return Icons.cloud_queue_rounded;
        case 'analog_clock':
        case 'digital_clock':
          return Icons.access_time_rounded;
        case 'clock_weather':
        case 'weather_forecast':
          return Icons.wb_sunny_rounded;
        case 'calendar_agenda':
          return Icons.calendar_today_rounded;
        case 'search_bar':
          return Icons.search_rounded;
        case 'quick_note':
          return Icons.note_alt_rounded;
        default:
          return Icons.widgets_rounded;
      }
    }
    if (packageName == 'bodock.module.sys-store' || url == 'bodock://sys-store') {
      return Icons.storefront_rounded;
    }
    if ((packageName?.startsWith('bodock.module.') ?? false) ||
        (url?.startsWith('bodock://') ?? false)) {
      return Icons.extension_rounded;
    }
    final known = _iconForPackageOrTitle(packageName, title);
    if (known != null) {
      return known;
    }
    switch (type) {
      case LauncherItemType.app:
        return Icons.android_rounded;
      case LauncherItemType.folder:
        return Icons.folder_rounded;
      case LauncherItemType.webWidget:
        return Icons.widgets_rounded;
      case LauncherItemType.webShortcut:
        return Icons.public_rounded;
    }
  }

  static IconData? _iconForPackageOrTitle(String? packageName, String title) {
    switch (packageName) {
      case 'com.android.dialer':
        return Icons.call_rounded;
      case 'com.google.android.apps.messaging':
        return Icons.chat_bubble_rounded;
      case 'com.android.chrome':
        return Icons.public_rounded;
      case 'com.android.camera2':
        return Icons.camera_alt_rounded;
      case 'com.android.settings':
        return Icons.settings_rounded;
      case 'com.android.deskclock':
        return Icons.access_time_rounded;
      case 'com.android.calculator2':
        return Icons.calculate_rounded;
      case 'com.android.contacts':
        return Icons.contacts_rounded;
      case 'com.android.documentsui':
        return Icons.folder_open_rounded;
      case 'com.google.android.apps.photos':
      case 'com.android.gallery3d':
        return Icons.photo_library_rounded;
      case 'com.android.vending':
        return Icons.shop_rounded;
      case 'com.google.android.gm':
        return Icons.mail_rounded;
      case 'com.google.android.apps.maps':
        return Icons.map_rounded;
      case 'com.google.android.youtube':
        return Icons.play_arrow_rounded;
      case 'com.google.android.calendar':
      case 'com.android.calendar':
        return Icons.calendar_today_rounded;
      case 'com.google.android.googlequicksearchbox':
        return Icons.search_rounded;
      case 'com.google.android.keep':
        return Icons.note_alt_rounded;
      case 'com.google.android.apps.docs':
        return Icons.cloud_rounded;
      case 'com.google.android.apps.weather':
        return Icons.wb_sunny_rounded;
    }

    switch (title.toLowerCase()) {
      case 'phone':
        return Icons.call_rounded;
      case 'messages':
        return Icons.chat_bubble_rounded;
      case 'chrome':
        return Icons.public_rounded;
      case 'camera':
        return Icons.camera_alt_rounded;
      case 'settings':
        return Icons.settings_rounded;
      case 'clock':
        return Icons.access_time_rounded;
      case 'calculator':
        return Icons.calculate_rounded;
      case 'contacts':
        return Icons.contacts_rounded;
      case 'files':
        return Icons.folder_open_rounded;
      case 'photos':
      case 'gallery':
        return Icons.photo_library_rounded;
      case 'play store':
        return Icons.shop_rounded;
      case 'gmail':
        return Icons.mail_rounded;
      case 'maps':
        return Icons.map_rounded;
      case 'youtube':
        return Icons.play_arrow_rounded;
      case 'calendar':
        return Icons.calendar_today_rounded;
      case 'google':
      case 'search':
        return Icons.search_rounded;
      case 'notes':
      case 'keep notes':
        return Icons.note_alt_rounded;
      case 'drive':
        return Icons.cloud_rounded;
      case 'weather':
        return Icons.wb_sunny_rounded;
      default:
        return null;
    }
  }

  factory LauncherItem.fromJson(Map<String, dynamic> json) {
    final rawChildren = json['folderItems'] as List<dynamic>? ?? const [];
    final rawPreview = json['previewItemIds'] as List<dynamic>? ?? const [];
    return LauncherItem(
      id: (json['id'] as num?)?.toInt() ?? -1,
      title: (json['title'] as String?) ?? '',
      itemType:
          (json['itemType'] as num?)?.toInt() ?? AospFavorites.itemTypeDeepShortcut,
      container: (json['container'] as num?)?.toInt() ??
          AospFavorites.containerDesktop,
      screenId: (json['screenId'] as num?)?.toInt() ?? 0,
      cellX: (json['cellX'] as num?)?.toInt() ?? 0,
      cellY: (json['cellY'] as num?)?.toInt() ?? 0,
      spanX: (json['spanX'] as num?)?.toInt() ?? 1,
      spanY: (json['spanY'] as num?)?.toInt() ?? 1,
      minSpanX: (json['minSpanX'] as num?)?.toInt() ?? 1,
      minSpanY: (json['minSpanY'] as num?)?.toInt() ?? 1,
      rank: (json['rank'] as num?)?.toInt() ?? 0,
      packageName: json['packageName'] as String?,
      url: json['url'] as String?,
      iconBase64: json['iconBase64'] as String?,
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFF4285F4,
      badgeCount: (json['badgeCount'] as num?)?.toInt() ?? 0,
      folderItems: rawChildren
          .whereType<Map>()
          .map((e) => LauncherItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      previewItemIds: rawPreview.whereType<num>().map((e) => e.toInt()).toList(),
      folderCountX: (json['folderCountX'] as num?)?.toInt() ?? 2,
      folderCountY: (json['folderCountY'] as num?)?.toInt() ?? 2,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'itemType': itemType,
      'container': container,
      'screenId': screenId,
      'cellX': cellX,
      'cellY': cellY,
      'spanX': spanX,
      'spanY': spanY,
      'minSpanX': minSpanX,
      'minSpanY': minSpanY,
      'rank': rank,
      'packageName': packageName,
      'url': url,
      'iconBase64': iconBase64,
      'colorValue': colorValue,
      'badgeCount': badgeCount,
      if (itemType == AospFavorites.itemTypeFolder) ...{
        'folderItems': folderItems.map((e) => e.toJson()).toList(),
        'previewItemIds': previewItemIds,
        'folderCountX': folderCountX,
        'folderCountY': folderCountY,
      },
    };
  }

  LauncherItem copyWith({
    int? id,
    String? title,
    int? itemType,
    int? container,
    int? screenId,
    int? cellX,
    int? cellY,
    int? spanX,
    int? spanY,
    int? minSpanX,
    int? minSpanY,
    int? rank,
    String? packageName,
    String? url,
    String? iconBase64,
    IconData? iconData,
    int? colorValue,
    int? badgeCount,
    List<LauncherItem>? folderItems,
    List<int>? previewItemIds,
    int? folderCountX,
    int? folderCountY,
  }) {
    return LauncherItem(
      id: id ?? this.id,
      title: title ?? this.title,
      itemType: itemType ?? this.itemType,
      container: container ?? this.container,
      screenId: screenId ?? this.screenId,
      cellX: cellX ?? this.cellX,
      cellY: cellY ?? this.cellY,
      spanX: spanX ?? this.spanX,
      spanY: spanY ?? this.spanY,
      minSpanX: minSpanX ?? this.minSpanX,
      minSpanY: minSpanY ?? this.minSpanY,
      rank: rank ?? this.rank,
      packageName: packageName ?? this.packageName,
      url: url ?? this.url,
      iconBase64: iconBase64 ?? this.iconBase64,
      iconData: iconData ?? this.iconData,
      colorValue: colorValue ?? this.colorValue,
      badgeCount: badgeCount ?? this.badgeCount,
      folderItems: folderItems ?? this.folderItems,
      previewItemIds: previewItemIds ?? this.previewItemIds,
      folderCountX: folderCountX ?? this.folderCountX,
      folderCountY: folderCountY ?? this.folderCountY,
    );
  }
}

/// Snapshot returned by the AOSP Java/Kotlin engine.
class EngineWorkspaceState {
  const EngineWorkspaceState({
    required this.countX,
    required this.countY,
    required this.cellWidth,
    required this.cellHeight,
    required this.screenOrder,
    required this.items,
    required this.hotseatItems,
    required this.backend,
    this.hasVerticalHotseat = false,
    this.hotseatCount = 4,
  });

  final int countX;
  final int countY;
  final int cellWidth;
  final int cellHeight;
  final List<int> screenOrder;
  final List<LauncherItem> items;
  final List<LauncherItem> hotseatItems;
  final EngineBackend backend;

  /// Mirrors AOSP `DeviceProfile.isVerticalBarLayout()` and `CellPosMapper(hasVerticalHotseat, ...)`.
  final bool hasVerticalHotseat;

  /// Active Hotseat slot capacity (`4`, `5`, or `6`).
  final int hotseatCount;

  factory EngineWorkspaceState.fromJson(
    Map<String, dynamic> json,
    EngineBackend backend,
  ) {
    final rawScreens = json['screenOrder'] as List<dynamic>? ?? const [0];
    final rawItems = json['items'] as List<dynamic>? ?? const [];
    final rawHotseat = json['hotseatItems'] as List<dynamic>? ?? const [];
    final parsedHotseat = rawHotseat
        .whereType<Map>()
        .map((e) => LauncherItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final parsedScreens = rawScreens.whereType<num>().map((e) => e.toInt()).toList();

    return EngineWorkspaceState(
      countX: (json['countX'] as num?)?.toInt() ?? 4,
      countY: (json['countY'] as num?)?.toInt() ?? 5,
      cellWidth: (json['cellWidth'] as num?)?.toInt() ?? 96,
      cellHeight: (json['cellHeight'] as num?)?.toInt() ?? 110,
      screenOrder: parsedScreens.isNotEmpty ? parsedScreens : const [0],
      items: rawItems
          .whereType<Map>()
          .map((e) => LauncherItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      hotseatItems: parsedHotseat,
      backend: backend,
      hasVerticalHotseat: (json['hasVerticalHotseat'] as bool?) ?? false,
      hotseatCount:
          (json['hotseatCount'] as num?)?.toInt() ?? parsedHotseat.length,
    );
  }

  /// Hotseat items in visual presenter order:
  /// - Vertical-bar layout (`hasVerticalHotseat == true`): top-to-bottom by `cellY`
  ///   (`cellY == 0` is highest rank at top; `cellY == hotseatCount - 1` is rank 0 at bottom).
  /// - Horizontal layout (`hasVerticalHotseat == false`): left-to-right by `cellX`.
  List<LauncherItem> get orderedHotseatItems {
    final copy = List<LauncherItem>.from(hotseatItems);
    if (hasVerticalHotseat) {
      copy.sort((a, b) => a.cellY.compareTo(b.cellY));
    } else {
      copy.sort((a, b) => a.cellX.compareTo(b.cellX));
    }
    return copy;
  }

  List<LauncherItem> itemsForScreen(int screenId) {
    return items.where((item) => item.screenId == screenId).toList();
  }

  LauncherItem? findItemById(int id) {
    for (final item in items) {
      if (item.id == id) return item;
      for (final child in item.folderItems) {
        if (child.id == id) return child;
      }
    }
    for (final item in hotseatItems) {
      if (item.id == id) return item;
    }
    return null;
  }
}

/// Placement preview computed by AOSP ReorderAlgorithm during drag hover.
class ReorderPreviewResult {
  const ReorderPreviewResult({
    required this.isSolution,
    this.targetCellX = -1,
    this.targetCellY = -1,
    this.targetSpanX = 1,
    this.targetSpanY = 1,
    this.placements = const {},
  });

  final bool isSolution;
  final int targetCellX;
  final int targetCellY;
  final int targetSpanX;
  final int targetSpanY;
  final Map<int, ({int cellX, int cellY, int spanX, int spanY})> placements;

  factory ReorderPreviewResult.fromJson(Map<String, dynamic> json) {
    int? asInt(Object? v) => v is num && v.isFinite ? v.toInt() : null;
    final rawIsSol = json['isSolution'];
    final isSol = rawIsSol is bool ? rawIsSol : false;
    if (!isSol) {
      return const ReorderPreviewResult(isSolution: false);
    }
    final map = <int, ({int cellX, int cellY, int spanX, int spanY})>{};
    final rawPlacements = json['placements'];
    final rawList = rawPlacements is List ? rawPlacements : const <dynamic>[];
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final m = Map<String, dynamic>.from(entry);
      final id = asInt(m['id']);
      final cellX = asInt(m['cellX']);
      final cellY = asInt(m['cellY']);
      final spanX = asInt(m['spanX']);
      final spanY = asInt(m['spanY']);
      if (id == null || cellX == null || cellY == null || spanX == null || spanY == null) {
        continue;
      }
      map[id] = (cellX: cellX, cellY: cellY, spanX: spanX, spanY: spanY);
    }
    return ReorderPreviewResult(
      isSolution: true,
      targetCellX: asInt(json['targetCellX']) ?? 0,
      targetCellY: asInt(json['targetCellY']) ?? 0,
      targetSpanX: asInt(json['targetSpanX']) ?? 1,
      targetSpanY: asInt(json['targetSpanY']) ?? 1,
      placements: map,
    );
  }
}
