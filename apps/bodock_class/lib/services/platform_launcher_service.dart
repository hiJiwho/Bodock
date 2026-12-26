import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/launcher_item.dart';
import 'desktop_system_apps_service.dart';
import 'platform_io_bridge.dart';

/// Platform abstraction communicating with Android Java [LauncherBridge],
/// Windows Start Menu + Icon extractor, and macOS /Applications + sips extractor.
/// Zero fake dummy apps: only real OS system apps (with real icons) are returned.
class PlatformLauncherService {
  PlatformLauncherService({
    MethodChannel? channel,
    PlatformIoBridge? ioBridge,
  })  : _channel = channel ?? const MethodChannel('com.launcher3.flutter/bridge'),
        _ioBridge = ioBridge ?? createPlatformIoBridge();

  final MethodChannel _channel;
  final PlatformIoBridge _ioBridge;

  bool get isAndroidPlatform => !kIsWeb && _ioBridge.isAndroid;
  bool get isWebPlatform => kIsWeb || _ioBridge.isWeb;

  /// Optional callback invoked when a stale desktop apps cache completes its
  /// background stale-while-revalidate refresh (BDK-R45-03).
  ValueChanged<List<LauncherItem>>? onDesktopAppsRefreshed;

  /// Fetches real installed system & user apps WITH icons on Android, Windows, and macOS.
  Future<List<LauncherItem>> getInstalledApps() async {
    if (isAndroidPlatform) {
      try {
        final rawApps =
            await _channel.invokeListMethod<dynamic>('getInstalledApps');
        if (rawApps != null && rawApps.isNotEmpty) {
          var tempId = -1000;
          return rawApps.map((entry) {
            final map = Map<String, dynamic>.from(entry as Map);
            final packageName = (map['packageName'] ?? '') as String;
            final title = (map['title'] ?? packageName) as String;
            final iconBase64 = map['iconBase64'] as String?;
            return LauncherItem(
              id: tempId--,
              title: title,
              itemType: AospFavorites.itemTypeApplication,
              packageName: packageName,
              iconBase64: iconBase64,
            );
          }).toList();
        }
      } on PlatformException {
        // Fall through.
      } on MissingPluginException {
        // Expected in headless tests.
      }
    }

    if (!kIsWeb && _ioBridge.isDesktop) {
      return DesktopSystemAppsService.scanDesktopApps(onRefreshed: onDesktopAppsRefreshed);
    }

    return const [];
  }

  /// Launches a real OS app (Android package, Windows .lnk, macOS .app) or external URL.
  Future<bool> launchItem(LauncherItem item) async {
    final pkg = item.packageName;
    if (pkg != null && pkg.startsWith('win:')) {
      return DesktopSystemAppsService.launchDesktopApp(pkg.substring(4));
    }
    if (pkg != null && pkg.startsWith('mac:')) {
      return DesktopSystemAppsService.launchDesktopApp(pkg.substring(4));
    }

    if (isAndroidPlatform && pkg != null && pkg.isNotEmpty) {
      try {
        final launched = await _channel.invokeMethod<bool>(
          'launchApp',
          {'packageName': pkg},
        );
        if (launched == true) return true;
      } on PlatformException {
        // Fall through.
      } on MissingPluginException {
        // Fall through.
      }
    }

    if (item.url != null &&
        item.url!.isNotEmpty &&
        !item.url!.startsWith('widget://') &&
        !item.url!.startsWith('android-widget://') &&
        !item.url!.startsWith('bodock://')) {
      return openUrl(item.url!);
    }

    return false;
  }

  Future<bool> openAppInfo(String? packageName) async {
    if (!isAndroidPlatform || packageName == null || packageName.isEmpty) {
      return false;
    }
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openAppInfo',
        {'packageName': packageName},
      );
      return opened ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Triggers Android's system uninstall flow (ACTION_DELETE) for a real system app.
  /// Returns false gracefully on Windows, macOS, Web, or Bo-dock internal modules.
  Future<bool> uninstallApp(String? packageName) async {
    if (!isAndroidPlatform ||
        packageName == null ||
        packageName.isEmpty ||
        packageName.startsWith('bodock.module.') ||
        packageName.startsWith('win:') ||
        packageName.startsWith('mac:')) {
      return false;
    }
    try {
      final started = await _channel.invokeMethod<bool>(
        'uninstallApp',
        {'packageName': packageName},
      );
      return started ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens Android Settings -> Default apps -> Home app (Settings.ACTION_HOME_SETTINGS).
  Future<bool> openHomeSettings() async {
    if (!isAndroidPlatform) {
      return false;
    }
    try {
      final opened = await _channel.invokeMethod<bool>('openHomeSettings');
      return opened ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Lists installed Android system AppWidget providers via [AppWidgetManager].
  /// Each entry contains: `provider`, `label`, `packageName`, `minWidth`, `minHeight`.
  Future<List<Map<String, dynamic>>> listAndroidAppWidgets() async {
    if (!isAndroidPlatform) {
      return const [];
    }
    try {
      final rawWidgets =
          await _channel.invokeListMethod<dynamic>('listAndroidAppWidgets');
      if (rawWidgets == null || rawWidgets.isEmpty) {
        return const [];
      }
      return rawWidgets
          .whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList();
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Allocates and binds a real Android AppWidget ID for [provider]
  /// (`ComponentName.flattenToString()`), prompting system bind permission if needed.
  Future<int?> allocateAndBindAppWidget(String provider) async {
    final trimmed = provider.trim();
    if (!isAndroidPlatform || trimmed.isEmpty) {
      return null;
    }
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'allocateAndBindAppWidget',
        {'provider': trimmed},
      );
      final id = (raw as num?)?.toInt();
      if (id == null || id <= 0) {
        return null;
      }
      return id;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Releases an allocated Android AppWidget ID from [AppWidgetHost].
  Future<bool> deleteAppWidget(int appWidgetId) async {
    if (!isAndroidPlatform || appWidgetId <= 0) {
      return false;
    }
    try {
      final deleted = await _channel.invokeMethod<bool>(
        'deleteAppWidget',
        {'appWidgetId': appWidgetId},
      );
      return deleted ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens Android's native document picker (`ACTION_OPEN_DOCUMENT`, `image/*`),
  /// copies the selected photo to app-private storage, and returns its file path.
  Future<String?> pickWallpaperImage() async {
    if (!isAndroidPlatform) {
      return null;
    }
    try {
      final path = await _channel.invokeMethod<String>('pickWallpaperImage');
      final trimmed = path?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> openUrl(String url) async {
    final normalized = normalizeUrl(url);
    if (normalized.isEmpty) return false;

    if (isAndroidPlatform) {
      try {
        final opened = await _channel.invokeMethod<bool>(
          'openUrl',
          {'url': normalized},
        );
        return opened ?? false;
      } on PlatformException {
        return false;
      } on MissingPluginException {
        return false;
      }
    }

    return _ioBridge.openExternalUrl(normalized);
  }

  /// Opens a Second-Layer URL in Firefox on Android (falling back to default browser).
  Future<bool> openSecondLayerUrl(String url) async {
    final normalized = normalizeUrl(url);
    if (normalized.isEmpty) return false;

    if (isAndroidPlatform) {
      try {
        final opened = await _channel.invokeMethod<bool>(
          'openSecondLayerUrl',
          {'url': normalized},
        );
        return opened ?? false;
      } on PlatformException {
        return false;
      } on MissingPluginException {
        return false;
      }
    }

    return _ioBridge.openExternalUrl(normalized);
  }

  static String normalizeUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final schemeMatch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(trimmed);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      if (scheme == 'http' ||
          scheme == 'https' ||
          scheme == 'mailto' ||
          scheme == 'bodock' ||
          scheme == 'boardest') {
        return trimmed;
      }
      return '';
    }
    return 'https://$trimmed';
  }

  /// No fake dummy predicted apps.
  static List<LauncherItem> defaultPredictedApps() => const [];

  /// No fake dummy starter apps.
  static List<LauncherItem> defaultStarterApps() => const [];
}
