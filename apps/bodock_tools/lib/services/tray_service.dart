import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Menu actions exposed by the desktop system tray resident icon.
enum BodockTrayAction {
  showWindow,
  hideToTray,
  syncNow,
  openCloudDock,
  openMealCall,
  quitApp,
}

/// System tray residency state & controller for `bodock_tools` (`tray_service` parity).
/// Persists minimize-to-tray preference, tracks tray active status, and dispatches
/// tray menu actions to the teacher hub shell.
class BodockTrayService extends ChangeNotifier {
  static const String _prefTrayEnabled = 'bodock_tools_tray_resident_v1';
  static const String _prefStartMinimized = 'bodock_tools_start_minimized_v1';

  bool _residentEnabled = true;
  bool _startMinimized = false;
  bool _isHiddenInTray = false;
  void Function(BodockTrayAction action)? _onAction;

  bool get isDesktopSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
  bool get residentEnabled => _residentEnabled;
  bool get startMinimized => _startMinimized;
  bool get isHiddenInTray => _isHiddenInTray;

  Future<void> initialize({
    void Function(BodockTrayAction action)? onAction,
  }) async {
    _onAction = onAction;
    try {
      final prefs = await SharedPreferences.getInstance();
      _residentEnabled = prefs.getBool(_prefTrayEnabled) ?? true;
      _startMinimized = prefs.getBool(_prefStartMinimized) ?? false;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setResidentEnabled(bool value) async {
    _residentEnabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefTrayEnabled, value);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setStartMinimized(bool value) async {
    _startMinimized = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefStartMinimized, value);
    } catch (_) {}
    notifyListeners();
  }

  void triggerAction(BodockTrayAction action) {
    if (action == BodockTrayAction.hideToTray) {
      _isHiddenInTray = true;
    } else if (action == BodockTrayAction.showWindow) {
      _isHiddenInTray = false;
    }
    notifyListeners();
    _onAction?.call(action);
  }
}
