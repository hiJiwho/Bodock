import 'dart:convert';
import 'dart:io';

import 'bodock_safe_prefs_io.dart';
import 'bodock_tbp_link_service.dart';

/// Dedicated file-backed store for `.tbp` links so cross-process writes to
/// `shared_preferences.json` (Main Home vs CloudDock sub-window) cannot
/// clobber saved TBP links.
///
/// On Windows this resolves to `%APPDATA%\com.launcher3\Bo-dock\tbp_links.json`
/// and writes atomically via [BodockSafePrefsGuard.writeJsonAtomic].
class BodockTbpLinkStore {
  BodockTbpLinkStore({
    String? filePathOverride,
    Map<String, String>? envOverride,
    bool forceWindows = false,
  }) : _resolvedPath = filePathOverride ??
            resolveDefaultFilePath(
              envOverride: envOverride,
              forceWindows: forceWindows,
            );

  static const String defaultFileName = 'tbp_links.json';

  final String? _resolvedPath;

  String? get resolvedFilePath => _resolvedPath;

  bool get isFileBacked => _resolvedPath != null && _resolvedPath.isNotEmpty;

  /// Resolves `%APPDATA%\com.launcher3\Bo-dock\tbp_links.json` on Windows.
  static String? resolveDefaultFilePath({
    Map<String, String>? envOverride,
    bool forceWindows = false,
  }) {
    final prefsPath = BodockSafePrefsGuard.resolveDefaultWindowsPrefsPath(
      envOverride: envOverride,
      forceWindows: forceWindows,
    );
    if (prefsPath == null || prefsPath.isEmpty) return null;
    final lastSep = prefsPath.lastIndexOf(RegExp(r'[/\\]'));
    if (lastSep < 0) return defaultFileName;
    final parent = prefsPath.substring(0, lastSep);
    final sep = prefsPath[lastSep];
    return '$parent$sep$defaultFileName';
  }

  Future<bool> hasStoredFile() async {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) return false;
    return File(path).exists();
  }

  Future<List<BodockTbpLink>> loadLinks() async {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) return const <BodockTbpLink>[];
    try {
      final file = File(path);
      if (!await file.exists()) return const <BodockTbpLink>[];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const <BodockTbpLink>[];
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final linksRaw = decoded['links'];
        if (linksRaw is List) {
          return _parseList(linksRaw);
        }
        return const <BodockTbpLink>[];
      }
      if (decoded is List) {
        return _parseList(decoded);
      }
      return const <BodockTbpLink>[];
    } catch (_) {
      return const <BodockTbpLink>[];
    }
  }

  Future<void> saveAll(List<BodockTbpLink> links) async {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) return;
    final payload = jsonEncode(<String, dynamic>{
      'version': 1,
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
      'links': links.map((e) => e.toJson()).toList(growable: false),
    });
    await BodockSafePrefsGuard.writeJsonAtomic(path, payload);
  }

  /// Read-merge-write upsert so two separate processes sharing `tbp_links.json`
  /// preserve each other's links without lost updates.
  Future<List<BodockTbpLink>> upsertLink(BodockTbpLink link) async {
    final existing = (await loadLinks()).toList();
    final idx = existing.indexWhere((e) => e.id == link.id);
    if (idx >= 0) {
      existing[idx] = link;
    } else {
      existing.insert(0, link);
    }
    await saveAll(existing);
    return existing;
  }

  /// Read-merge-write delete so concurrent process updates are preserved.
  Future<List<BodockTbpLink>> deleteLink(String id) async {
    final existing = (await loadLinks()).toList();
    existing.removeWhere((e) => e.id == id);
    await saveAll(existing);
    return existing;
  }

  static List<BodockTbpLink> _parseList(List<dynamic> rawList) {
    final out = <BodockTbpLink>[];
    final seen = <String>{};
    for (final item in rawList) {
      if (item is Map) {
        final parsed = BodockTbpLink.fromJson(Map<String, dynamic>.from(item));
        if (parsed != null && seen.add(parsed.id)) {
          out.add(parsed);
        }
      }
    }
    return out;
  }
}
