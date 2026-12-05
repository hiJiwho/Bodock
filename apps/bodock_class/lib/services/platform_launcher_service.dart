import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import 'platform_io_bridge.dart';

/// Platform abstraction communicating with Android Java [LauncherBridge]
/// for app discovery, launch, App Info, and OS URL handlers across
/// Android, macOS, Windows, Linux, and Flutter Web (zero `dart:io` imports).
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

  /// Fetches installed launchable system & user apps on Android (sorted with
  /// AOSP `LabelComparator`), or returns the curated AOSP Android starter app
  /// catalog on Desktop / Flutter Web.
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
        // Fallback below.
      } on MissingPluginException {
        // Expected in widget tests without Android host.
      }
    }

    return defaultStarterApps();
  }

  /// Launches a [LauncherItem] (Android native package or website URL).
  Future<bool> launchItem(LauncherItem item) async {
    if (isAndroidPlatform &&
        item.packageName != null &&
        item.packageName!.isNotEmpty) {
      try {
        final launched = await _channel.invokeMethod<bool>(
          'launchApp',
          {'packageName': item.packageName},
        );
        if (launched == true) {
          return true;
        }
      } on PlatformException {
        // Fall through to URL fallback if present.
      } on MissingPluginException {
        // Fall through to URL fallback if present.
      }
    }

    if (item.url != null &&
        item.url!.isNotEmpty &&
        !item.url!.startsWith('widget://')) {
      return openUrl(item.url!);
    }

    return false;
  }

  /// Opens the Android system App Info screen (`ACTION_APPLICATION_DETAILS_SETTINGS`)
  /// for [packageName]. Returns `false` on non-Android platforms so the UI can
  /// display an inline AOSP App Info dialog/notice.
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

  /// Opens a website URL using Android Intent, desktop shell opener, or Web tab.
  Future<bool> openUrl(String url) async {
    final normalized = normalizeUrl(url);
    if (normalized.isEmpty) {
      return false;
    }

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

  static String normalizeUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'https://$trimmed';
  }

  /// Default predicted apps row for AOSP All Apps `PredictionRowView`.
  static List<LauncherItem> defaultPredictedApps() {
    return const [
      LauncherItem(
        id: -101,
        title: 'Chrome',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.chrome',
        url: 'https://www.google.com',
        iconData: Icons.public_rounded,
        colorValue: 0xFF4285F4,
      ),
      LauncherItem(
        id: -102,
        title: 'Messages',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.apps.messaging',
        iconData: Icons.chat_bubble_rounded,
        colorValue: 0xFF1A73E8,
      ),
      LauncherItem(
        id: -103,
        title: 'YouTube',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.youtube',
        url: 'https://www.youtube.com',
        iconData: Icons.play_arrow_rounded,
        colorValue: 0xFFFF0000,
      ),
      LauncherItem(
        id: -104,
        title: 'Gmail',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.gm',
        url: 'https://mail.google.com',
        iconData: Icons.mail_rounded,
        colorValue: 0xFFEA4335,
      ),
      LauncherItem(
        id: -105,
        title: 'Camera',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.camera2',
        iconData: Icons.camera_alt_rounded,
        colorValue: 0xFF5F6368,
      ),
    ];
  }

  /// Realistic AOSP Android starter app catalog for Desktop & Web All Apps Drawer.
  static List<LauncherItem> defaultStarterApps() {
    return const [
      LauncherItem(
        id: -1,
        title: 'Calculator',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.calculator2',
        iconData: Icons.calculate_rounded,
        colorValue: 0xFF00796B,
      ),
      LauncherItem(
        id: -2,
        title: 'Calendar',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.calendar',
        url: 'https://calendar.google.com',
        iconData: Icons.calendar_today_rounded,
        colorValue: 0xFF1A73E8,
      ),
      LauncherItem(
        id: -3,
        title: 'Camera',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.camera2',
        iconData: Icons.camera_alt_rounded,
        colorValue: 0xFF5F6368,
      ),
      LauncherItem(
        id: -4,
        title: 'Chrome',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.chrome',
        url: 'https://www.google.com',
        iconData: Icons.public_rounded,
        colorValue: 0xFF4285F4,
      ),
      LauncherItem(
        id: -5,
        title: 'Clock',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.deskclock',
        iconData: Icons.access_time_rounded,
        colorValue: 0xFF1A73E8,
      ),
      LauncherItem(
        id: -6,
        title: 'Contacts',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.contacts',
        iconData: Icons.contacts_rounded,
        colorValue: 0xFF1967D2,
      ),
      LauncherItem(
        id: -7,
        title: 'Drive',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.apps.docs',
        url: 'https://drive.google.com',
        iconData: Icons.cloud_rounded,
        colorValue: 0xFF0F9D58,
      ),
      LauncherItem(
        id: -8,
        title: 'Files',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.documentsui',
        iconData: Icons.folder_open_rounded,
        colorValue: 0xFF1E88E5,
      ),
      LauncherItem(
        id: -9,
        title: 'Gmail',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.gm',
        url: 'https://mail.google.com',
        iconData: Icons.mail_rounded,
        colorValue: 0xFFEA4335,
      ),
      LauncherItem(
        id: -10,
        title: 'Google',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.googlequicksearchbox',
        url: 'https://www.google.com',
        iconData: Icons.search_rounded,
        colorValue: 0xFF4285F4,
      ),
      LauncherItem(
        id: -11,
        title: 'Keep Notes',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.keep',
        url: 'https://keep.google.com',
        iconData: Icons.note_alt_rounded,
        colorValue: 0xFFF9AB00,
      ),
      LauncherItem(
        id: -12,
        title: 'Maps',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.apps.maps',
        url: 'https://maps.google.com',
        iconData: Icons.map_rounded,
        colorValue: 0xFF34A853,
      ),
      LauncherItem(
        id: -13,
        title: 'Messages',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.apps.messaging',
        iconData: Icons.chat_bubble_rounded,
        colorValue: 0xFF1A73E8,
      ),
      LauncherItem(
        id: -14,
        title: 'Phone',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.dialer',
        iconData: Icons.call_rounded,
        colorValue: 0xFF1A73E8,
      ),
      LauncherItem(
        id: -15,
        title: 'Photos',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.apps.photos',
        url: 'https://photos.google.com',
        iconData: Icons.photo_library_rounded,
        colorValue: 0xFF34A853,
      ),
      LauncherItem(
        id: -16,
        title: 'Play Store',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.vending',
        url: 'https://play.google.com',
        iconData: Icons.shop_rounded,
        colorValue: 0xFF01875F,
      ),
      LauncherItem(
        id: -17,
        title: 'Settings',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.android.settings',
        iconData: Icons.settings_rounded,
        colorValue: 0xFF5F6368,
      ),
      LauncherItem(
        id: -18,
        title: 'YouTube',
        itemType: AospFavorites.itemTypeApplication,
        packageName: 'com.google.android.youtube',
        url: 'https://www.youtube.com',
        iconData: Icons.play_arrow_rounded,
        colorValue: 0xFFFF0000,
      ),
    ];
  }
}
