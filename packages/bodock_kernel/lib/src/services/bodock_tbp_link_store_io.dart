import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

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

  Future<void> _opQueue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opQueue = _opQueue.catchError((Object err) {
      debugPrint('[BodockTbpLinkStore] prior op error ignored: $err');
    }).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<List<BodockTbpLink>> _readLinksStrict() async {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) return const <BodockTbpLink>[];
    if (BodockSafePrefsGuard.hasSymlinkInHierarchySync(path)) {
      throw FileSystemException(
        'Refusing to read tbp_links.json through symlink',
        path,
      );
    }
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
      throw const FormatException('Unexpected tbp_links.json map schema (missing links list)');
    }
    if (decoded is List) {
      return _parseList(decoded);
    }
    throw const FormatException('Unexpected tbp_links.json root JSON type');
  }

  Future<List<BodockTbpLink>> loadLinks() async {
    try {
      return await _readLinksStrict();
    } catch (e) {
      debugPrint('[BodockTbpLinkStore] loadLinks failed: $e');
      return const <BodockTbpLink>[];
    }
  }

  Future<void> _saveAllUnlocked(List<BodockTbpLink> links) async {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) return;
    final payload = jsonEncode(<String, dynamic>{
      'version': 1,
      'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
      'links': links.map((e) => e.toJson()).toList(growable: false),
    });
    await BodockSafePrefsGuard.writeJsonAtomic(path, payload);
  }

  Future<void> saveAll(List<BodockTbpLink> links) =>
      _serialized(() => _saveAllUnlocked(links));

  Future<List<BodockTbpLink>> _readLinksForMutation() async {
    try {
      return (await _readLinksStrict()).toList();
    } on FormatException catch (e) {
      debugPrint('[BodockTbpLinkStore] corrupt JSON on mutation, quarantining: $e');
      await _quarantineCorruptFile();
      return <BodockTbpLink>[];
    } on FileSystemException catch (e) {
      debugPrint('[BodockTbpLinkStore] unreadable file on mutation, quarantining: $e');
      await _quarantineCorruptFile();
      return <BodockTbpLink>[];
    }
  }

  Future<void> _quarantineCorruptFile() async {
    final path = _resolvedPath;
    if (path == null || path.isEmpty) return;
    try {
      if (BodockSafePrefsGuard.hasSymlinkInHierarchySync(path)) {
        debugPrint('[BodockTbpLinkStore] refusing to quarantine symlink: $path');
        return;
      }
      final file = File(path);
      if (await file.exists()) {
        final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
        final baseBackup = '$path.corrupt-$ts';
        var backupPath = baseBackup;
        if (File(backupPath).existsSync()) {
          for (var i = 1; i <= 999; i++) {
            final candidate = '$baseBackup-${i.toString().padLeft(3, '0')}';
            if (!File(candidate).existsSync()) {
              backupPath = candidate;
              break;
            }
          }
        }
        if (FileSystemEntity.isLinkSync(backupPath)) {
          debugPrint('[BodockTbpLinkStore] refusing to overwrite symlink backup: $backupPath');
          return;
        }
        await file.copy(backupPath);
        final parent = file.parent;
        final baseName = file.uri.pathSegments.isNotEmpty
            ? file.uri.pathSegments.last
            : 'tbp_links.json';
        final prefix = '$baseName.corrupt-';
        final backups = parent
            .listSync(followLinks: false)
            .whereType<File>()
            .where((f) {
              final segs = f.uri.pathSegments;
              return segs.isNotEmpty && segs.last.startsWith(prefix);
            })
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
        for (final stale in backups.skip(5)) {
          try {
            await stale.delete();
          } catch (delErr) {
            debugPrint(
              '[BodockTbpLinkStore] prune old quarantine failed (${stale.path}): $delErr',
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[BodockTbpLinkStore] corrupt quarantine copy skipped: $e');
    }
  }

  /// Read-merge-write upsert serialized in-process so concurrent calls preserve
  /// each other's links and corrupt files are quarantined before recovery.
  Future<List<BodockTbpLink>> upsertLink(BodockTbpLink link) =>
      _serialized(() async {
        final existing = await _readLinksForMutation();
        final idx = existing.indexWhere((e) => e.id == link.id);
        if (idx >= 0) {
          existing[idx] = link;
        } else {
          existing.insert(0, link);
        }
        await _saveAllUnlocked(existing);
        return existing;
      });

  /// Read-merge-write delete serialized in-process so concurrent updates are preserved.
  Future<List<BodockTbpLink>> deleteLink(String id) =>
      _serialized(() async {
        final existing = await _readLinksForMutation();
        existing.removeWhere((e) => e.id == id);
        await _saveAllUnlocked(existing);
        return existing;
      });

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
