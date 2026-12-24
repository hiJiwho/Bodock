import 'dart:convert';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Formats an epoch millisecond timestamp into a compact Korean relative time
/// label (e.g. `방금 전`, `5분 전`, `2시간 전`, `3일 전`, `2026-12-24`).
String bodockFormatRelativeTime(int openedAtMs, {DateTime? now}) {
  if (openedAtMs <= 0) return '';
  final reference = now ?? DateTime.now();
  final opened = DateTime.fromMillisecondsSinceEpoch(openedAtMs);
  final diff = reference.difference(opened);
  if (diff.isNegative || diff.inMinutes < 1) {
    return '방금 전';
  }
  if (diff.inHours < 1) {
    return '${diff.inMinutes}분 전';
  }
  if (diff.inDays < 1) {
    return '${diff.inHours}시간 전';
  }
  if (diff.inDays < 7) {
    return '${diff.inDays}일 전';
  }
  final y = opened.year.toString().padLeft(4, '0');
  final m = opened.month.toString().padLeft(2, '0');
  final d = opened.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Metadata for a recently opened `.BDM` module in Standalone mode.
///
/// Raw `.BDM` bytes are never persisted here; only safe metadata plus an
/// optional local [filePath] (desktop) or validated HTTPS [url] are stored.
class StandaloneRecentBdmEntry {
  const StandaloneRecentBdmEntry({
    required this.fileName,
    required this.moduleId,
    required this.moduleName,
    required this.modKind,
    required this.openedAtMs,
    this.filePath,
    this.url,
  });

  final String fileName;
  final String moduleId;
  final String moduleName;
  final String modKind; // 'flutter' or 'web'
  final int openedAtMs;
  final String? filePath;
  final String? url;

  String get dedupeKey {
    final u = url?.trim();
    if (u != null && u.isNotEmpty) return 'url:$u';
    final p = filePath?.trim();
    if (p != null && p.isNotEmpty) return 'file:$p';
    final id = moduleId.trim();
    if (id.isNotEmpty) return 'id:$id';
    return 'name:${fileName.trim()}';
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'fileName': fileName,
        'moduleId': moduleId,
        'moduleName': moduleName,
        'modKind': modKind,
        'openedAtMs': openedAtMs,
        if (filePath != null && filePath!.trim().isNotEmpty)
          'filePath': filePath!.trim(),
        if (url != null && url!.trim().isNotEmpty) 'url': url!.trim(),
      };

  static StandaloneRecentBdmEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final fileName = (raw['fileName'] ?? '').toString().trim();
    final moduleId = (raw['moduleId'] ?? '').toString().trim();
    final moduleName = (raw['moduleName'] ?? '').toString().trim();
    if (fileName.isEmpty && moduleId.isEmpty && moduleName.isEmpty) {
      return null;
    }
    final rawKind = (raw['modKind'] ?? 'flutter').toString().trim().toLowerCase();
    final modKind = rawKind == 'web' ? 'web' : 'flutter';
    final openedAtMs = raw['openedAtMs'] is int
        ? raw['openedAtMs'] as int
        : int.tryParse('${raw['openedAtMs'] ?? ''}') ?? 0;
    final rawPath = raw['filePath']?.toString().trim();
    final filePath =
        (rawPath != null && rawPath.isNotEmpty && !rawPath.contains('\u0000'))
            ? rawPath
            : null;

    String? validatedUrl;
    final rawUrl = raw['url']?.toString().trim();
    if (rawUrl != null && rawUrl.isNotEmpty && !rawUrl.contains('\u0000')) {
      try {
        validatedUrl =
            BodockStandaloneBdmSource.resolveBdmUri(rawUrl).toString();
      } catch (_) {
        validatedUrl = null;
      }
    }

    return StandaloneRecentBdmEntry(
      fileName: fileName.isNotEmpty ? fileName : moduleId,
      moduleId: moduleId,
      moduleName: moduleName.isNotEmpty ? moduleName : fileName,
      modKind: modKind,
      openedAtMs: openedAtMs,
      filePath: filePath,
      url: validatedUrl,
    );
  }
}

/// Persistent store for recently opened `.BDM` modules in `apps/bodock_standalone`.
class StandaloneRecentStore {
  const StandaloneRecentStore({
    this.prefsKey = defaultPrefsKey,
    this.maxEntries = 5,
  });

  static const String defaultPrefsKey = 'bodock_standalone_recent_bdms_v1';

  final String prefsKey;
  final int maxEntries;

  Future<List<StandaloneRecentBdmEntry>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.trim().isEmpty) {
        return const <StandaloneRecentBdmEntry>[];
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <StandaloneRecentBdmEntry>[];
      final entries = <StandaloneRecentBdmEntry>[];
      for (final item in decoded) {
        final parsed = StandaloneRecentBdmEntry.fromJson(item);
        if (parsed != null) {
          entries.add(parsed);
        }
      }
      return entries.take(maxEntries).toList(growable: false);
    } catch (_) {
      return const <StandaloneRecentBdmEntry>[];
    }
  }

  Future<List<StandaloneRecentBdmEntry>> record(
    StandaloneRecentBdmEntry entry,
  ) async {
    String? safeUrl;
    final rawUrl = entry.url?.trim();
    if (rawUrl != null && rawUrl.isNotEmpty && !rawUrl.contains('\u0000')) {
      try {
        safeUrl = BodockStandaloneBdmSource.resolveBdmUri(rawUrl).toString();
      } catch (_) {
        safeUrl = null;
      }
    }
    final rawPath = entry.filePath?.trim();
    final safePath =
        (rawPath != null && rawPath.isNotEmpty && !rawPath.contains('\u0000'))
            ? rawPath
            : null;
    final sanitized = StandaloneRecentBdmEntry(
      fileName: entry.fileName.trim(),
      moduleId: entry.moduleId.trim(),
      moduleName: entry.moduleName.trim(),
      modKind: entry.modKind == 'web' ? 'web' : 'flutter',
      openedAtMs: entry.openedAtMs,
      filePath: safePath,
      url: safeUrl,
    );

    final existing = await load();
    final next = <StandaloneRecentBdmEntry>[
      sanitized,
      for (final item in existing)
        if (item.dedupeKey != sanitized.dedupeKey) item,
    ].take(maxEntries).toList(growable: false);

    await _save(next);
    return next;
  }

  Future<List<StandaloneRecentBdmEntry>> remove(String dedupeKey) async {
    final existing = await load();
    final next = existing
        .where((item) => item.dedupeKey != dedupeKey)
        .toList(growable: false);
    await _save(next);
    return next;
  }

  Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsKey);
    } catch (_) {}
  }

  Future<void> _save(List<StandaloneRecentBdmEntry> entries) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode(entries.map((e) => e.toJson()).toList(growable: false)),
      );
    } catch (_) {}
  }
}
