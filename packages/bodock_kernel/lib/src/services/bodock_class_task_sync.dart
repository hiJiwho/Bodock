/// Pure-Dart helpers for TaskDock classroom RTDB sharing, lossless merge,
/// tombstone deletion sync, and local-to-RTDB migration.
///
/// Canonical RTDB path:
/// `class_tasks/{schoolCode}/{grade}-{classNo}`
///
/// Mirrors the MsgDock classroom RTDB path convention
/// (`messages/{schoolCode}/{grade}-{classNo}/latest`).
class BodockClassTasksSnapshot {
  const BodockClassTasksSnapshot({
    required this.exists,
    required this.items,
    required this.tombstones,
    this.updatedAt = 0,
    this.updatedBy = '',
  });

  final bool exists;
  final List<Map<String, dynamic>> items;
  final Map<String, int> tombstones;
  final int updatedAt;
  final String updatedBy;
}

class BodockClassTaskMergeResult {
  const BodockClassTaskMergeResult({
    required this.items,
    required this.tombstones,
    required this.changedLocal,
    required this.needsRemotePush,
  });

  final List<Map<String, dynamic>> items;
  final Map<String, int> tombstones;
  final bool changedLocal;
  final bool needsRemotePush;
}

class BodockClassTaskSync {
  static const int _tombstoneMaxAgeMs = 30 * 24 * 60 * 60 * 1000;
  static const int _tombstoneMaxEntries = 200;

  /// Normalizes a school identifier to lowercase for RTDB path keys.
  static String normalizeSchoolCode(String raw) => raw.trim().toLowerCase();

  /// Builds `class_tasks/{schoolCode}/{grade}-{classNo}` when classroom identity
  /// is configured; returns `null` in unconfigured / single-user local mode.
  static String? buildRtdbPath({
    required String schoolId,
    required int grade,
    required int classNo,
  }) {
    final school = normalizeSchoolCode(schoolId);
    if (school.isEmpty || grade <= 0 || classNo <= 0) return null;
    return 'class_tasks/$school/$grade-$classNo';
  }

  /// Sanitizes an arbitrary task ID into a valid Firebase RTDB key.
  static String sanitizeRtdbKey(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[.#$\[\]/\s]+'), '_');
    if (cleaned.isEmpty) {
      return 'task_${raw.hashCode.abs()}';
    }
    return cleaned;
  }

  /// Deterministic 32-bit FNV-1a hash stable across VM/Web isolates.
  static int _fnv1a32(String input) {
    var hash = 0x811c9dc5;
    for (var i = 0; i < input.length; i++) {
      hash ^= input.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  static int _parseInt(dynamic v) {
    if (v is int) return v;
    if (v is num) {
      if (v.isNaN || v.isInfinite) return 0;
      return v.toInt();
    }
    if (v is String) return int.tryParse(v.trim()) ?? 0;
    return 0;
  }

  /// Normalizes a single TaskDock item map while preserving all fields.
  static Map<String, dynamic> normalizeItem(
    Map raw, {
    String? fallbackId,
    int defaultUpdatedAtMs = 0,
  }) {
    final map = raw.map((k, v) => MapEntry(k.toString(), v));
    final rawId = (map['id'] ?? fallbackId ?? '').toString().trim();
    final id = rawId.isNotEmpty
        ? rawId
        : 'task_${_fnv1a32('${map['subject'] ?? ''}|${map['title'] ?? map['name'] ?? ''}|${map['dday'] ?? ''}')}';
    map['id'] = id;
    map['subject'] = (map['subject'] ?? '공통').toString();
    map['title'] = (map['title'] ?? map['name'] ?? '').toString();
    map['dday'] = (map['dday'] ?? '').toString();
    final priority = (map['priority'] ?? '보통').toString();
    map['priority'] =
        const ['높음', '보통', '낮음'].contains(priority) ? priority : '보통';
    map['done'] = map['done'] == true;
    final updatedAt = _parseInt(map['updatedAt']);
    map['updatedAt'] = updatedAt > 0 ? updatedAt : defaultUpdatedAtMs;
    return map;
  }

  /// Parses TaskDock items from either a JSON List (local KV) or Map (RTDB).
  static List<Map<String, dynamic>> parseItems(
    dynamic raw, {
    int defaultUpdatedAtMs = 0,
  }) {
    final result = <Map<String, dynamic>>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is Map) {
          result.add(
            normalizeItem(entry, defaultUpdatedAtMs: defaultUpdatedAtMs),
          );
        }
      }
    } else if (raw is Map) {
      raw.forEach((k, v) {
        if (v is Map) {
          result.add(
            normalizeItem(
              v,
              fallbackId: k.toString(),
              defaultUpdatedAtMs: defaultUpdatedAtMs,
            ),
          );
        }
      });
    }
    return result;
  }

  static Map<String, int> parseTombstones(dynamic raw) {
    final out = <String, int>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        final key = k.toString().trim();
        final ts = _parseInt(v);
        if (key.isNotEmpty && ts > 0) {
          out[key] = ts;
        }
      });
    }
    return out;
  }

  /// Parses an RTDB payload at `class_tasks/{schoolCode}/{classId}`.
  static BodockClassTasksSnapshot parseRemoteSnapshot(dynamic raw) {
    if (raw == null) {
      return const BodockClassTasksSnapshot(
        exists: false,
        items: <Map<String, dynamic>>[],
        tombstones: <String, int>{},
      );
    }
    if (raw is List) {
      return BodockClassTasksSnapshot(
        exists: true,
        items: parseItems(raw),
        tombstones: const <String, int>{},
      );
    }
    if (raw is Map) {
      if (raw.isNotEmpty &&
          !raw.containsKey('items') &&
          !raw.containsKey('tombstones') &&
          !raw.containsKey('updatedAt') &&
          !raw.containsKey('schoolCode') &&
          !raw.containsKey('classId')) {
        return const BodockClassTasksSnapshot(
          exists: false,
          items: <Map<String, dynamic>>[],
          tombstones: <String, int>{},
        );
      }
      final updatedAt = _parseInt(raw['updatedAt']);
      final updatedBy = (raw['updatedBy'] ?? '').toString();
      final itemsRaw = raw.containsKey('items') ? raw['items'] : null;
      final tombstones = parseTombstones(raw['tombstones']);
      final items = itemsRaw != null
          ? parseItems(itemsRaw, defaultUpdatedAtMs: updatedAt)
          : <Map<String, dynamic>>[];
      return BodockClassTasksSnapshot(
        exists: true,
        items: items,
        tombstones: tombstones,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
      );
    }
    return const BodockClassTasksSnapshot(
      exists: false,
      items: <Map<String, dynamic>>[],
      tombstones: <String, int>{},
    );
  }

  static Map<String, int> pruneTombstones(
    Map<String, int> tombstones, {
    int? nowMs,
  }) {
    if (tombstones.isEmpty) return <String, int>{};
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final cutoff = now - _tombstoneMaxAgeMs;
    final entries = tombstones.entries
        .where((e) => e.key.trim().isNotEmpty && e.value >= cutoff)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (entries.length > _tombstoneMaxEntries) {
      return Map<String, int>.fromEntries(
        entries.take(_tombstoneMaxEntries),
      );
    }
    return Map<String, int>.fromEntries(entries);
  }

  static String _itemExtraSig(Map<String, dynamic> item) {
    const coreKeys = <String>{
      'id',
      'title',
      'subject',
      'dday',
      'dueDate',
      'due_date',
      'date',
      'createdAt',
      'savedAt',
      'priority',
      'done',
      'updatedAt',
    };
    final extraKeys = item.keys
        .where((k) => !coreKeys.contains(k))
        .toList()
      ..sort();
    if (extraKeys.isEmpty) return '';
    return extraKeys.map((k) => '$k=${item[k] ?? ''}').join('&');
  }

  static String _itemTieBreakSig(Map<String, dynamic> item, String id) {
    final extra = _itemExtraSig(item);
    return '${item['title'] ?? ''}|${item['subject'] ?? ''}|${item['dday'] ?? ''}|'
        '${item['dueDate'] ?? ''}|${item['due_date'] ?? ''}|${item['date'] ?? ''}|'
        '${item['createdAt'] ?? ''}|${item['savedAt'] ?? ''}|'
        '${item['priority'] ?? ''}|${item['done'] == true ? 1 : 0}|$id|$extra';
  }

  static bool _isCandidateNewerOrHigherTie(
    Map<String, dynamic> candidate,
    Map<String, dynamic> existing,
    String id,
  ) {
    final candTs = _parseInt(candidate['updatedAt']);
    final existTs = _parseInt(existing['updatedAt']);
    if (candTs != existTs) return candTs > existTs;
    return _itemTieBreakSig(candidate, id)
            .compareTo(_itemTieBreakSig(existing, id)) >=
        0;
  }

  static bool _itemEquals(Map<String, dynamic> a, Map<String, dynamic> b) {
    return (a['id'] ?? '') == (b['id'] ?? '') &&
        (a['subject'] ?? '') == (b['subject'] ?? '') &&
        (a['title'] ?? '') == (b['title'] ?? '') &&
        (a['dday'] ?? '') == (b['dday'] ?? '') &&
        (a['dueDate'] ?? '') == (b['dueDate'] ?? '') &&
        (a['due_date'] ?? '') == (b['due_date'] ?? '') &&
        (a['date'] ?? '') == (b['date'] ?? '') &&
        (a['createdAt'] ?? '') == (b['createdAt'] ?? '') &&
        (a['savedAt'] ?? '') == (b['savedAt'] ?? '') &&
        (a['priority'] ?? '') == (b['priority'] ?? '') &&
        (a['done'] == true) == (b['done'] == true) &&
        _parseInt(a['updatedAt']) == _parseInt(b['updatedAt']) &&
        _itemExtraSig(a) == _itemExtraSig(b);
  }

  /// Losslessly merges local and remote TaskDock items + tombstones.
  ///
  /// - Local-only items (not deleted on remote) are preserved and trigger
  ///   `needsRemotePush = true` for automatic local-to-RTDB migration.
  /// - Remote-only items (not deleted locally) are imported and trigger
  ///   `changedLocal = true`.
  /// - Concurrent edits to the same `id` resolve by last-write-wins (`updatedAt`).
  /// - Deletions propagate via `tombstones[id] >= item.updatedAt`.
  static BodockClassTaskMergeResult merge({
    required List<Map<String, dynamic>> localItems,
    required Map<String, int> localTombstones,
    required BodockClassTasksSnapshot remote,
    int? nowMs,
  }) {
    final effectiveNow = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final localById = <String, Map<String, dynamic>>{};
    final localOrder = <String>[];
    for (final raw in localItems) {
      final item = normalizeItem(raw);
      final id = item['id'].toString();
      final prev = localById[id];
      if (prev == null || _isCandidateNewerOrHigherTie(item, prev, id)) {
        localById[id] = item;
      }
      if (!localOrder.contains(id)) localOrder.add(id);
    }

    final remoteById = <String, Map<String, dynamic>>{};
    final remoteOrder = <String>[];
    for (final raw in remote.items) {
      final item = normalizeItem(raw);
      final id = item['id'].toString();
      final prev = remoteById[id];
      if (prev == null || _isCandidateNewerOrHigherTie(item, prev, id)) {
        remoteById[id] = item;
      }
      if (!remoteOrder.contains(id)) remoteOrder.add(id);
    }

    final sanitizedLocalTombstones = <String, int>{};
    for (final entry in localTombstones.entries) {
      final safeKey = sanitizeRtdbKey(entry.key);
      final prev = sanitizedLocalTombstones[safeKey] ?? 0;
      if (entry.value > prev) {
        sanitizedLocalTombstones[safeKey] = entry.value;
      }
    }
    final sanitizedRemoteTombstones = <String, int>{};
    for (final entry in remote.tombstones.entries) {
      final safeKey = sanitizeRtdbKey(entry.key);
      final prev = sanitizedRemoteTombstones[safeKey] ?? 0;
      if (entry.value > prev) {
        sanitizedRemoteTombstones[safeKey] = entry.value;
      }
    }
    final combinedTombstones = <String, int>{...sanitizedLocalTombstones};
    for (final entry in sanitizedRemoteTombstones.entries) {
      final prev = combinedTombstones[entry.key] ?? 0;
      if (entry.value > prev) {
        combinedTombstones[entry.key] = entry.value;
      }
    }

    final allIds = <String>{...localOrder, ...remoteOrder};
    final mergedById = <String, Map<String, dynamic>>{};
    final mergedOrder = <String>[];

    // Keep remote order first for shared convergence, then local-only items.
    for (final id in [...remoteOrder, ...localOrder]) {
      if (!allIds.remove(id)) continue;
      final local = localById[id];
      final remoteItem = remoteById[id];
      Map<String, dynamic> winner;
      if (local != null && remoteItem != null) {
        final localTs = _parseInt(local['updatedAt']);
        final remoteTs = _parseInt(remoteItem['updatedAt']);
        if (localTs != remoteTs) {
          winner = localTs > remoteTs ? local : remoteItem;
        } else {
          final localSig = _itemTieBreakSig(local, id);
          final remoteSig = _itemTieBreakSig(remoteItem, id);
          winner = localSig.compareTo(remoteSig) >= 0 ? local : remoteItem;
        }
      } else {
        winner = (remoteItem ?? local)!;
      }

      final winnerTs = _parseInt(winner['updatedAt']);
      final safeId = sanitizeRtdbKey(id);
      final t1 = combinedTombstones[id] ?? 0;
      final t2 = combinedTombstones[safeId] ?? 0;
      final tombTs = t1 >= t2 ? t1 : t2;
      if (tombTs > 0 && tombTs >= winnerTs) {
        // Deleted more recently than the item's last edit.
        continue;
      }
      if (tombTs > 0 && winnerTs > tombTs) {
        combinedTombstones.remove(id);
        combinedTombstones.remove(safeId);
      }
      mergedById[id] = Map<String, dynamic>.from(winner);
      mergedOrder.add(id);
    }

    final prunedTombstones = pruneTombstones(
      combinedTombstones,
      nowMs: effectiveNow,
    );
    final mergedItems = [
      for (final id in mergedOrder) mergedById[id]!,
    ];

    bool changedLocal = mergedById.length != localById.length ||
        prunedTombstones.length != sanitizedLocalTombstones.length;
    if (!changedLocal) {
      for (final entry in mergedById.entries) {
        final loc = localById[entry.key];
        if (loc == null || !_itemEquals(loc, entry.value)) {
          changedLocal = true;
          break;
        }
      }
    }
    if (!changedLocal) {
      for (final entry in prunedTombstones.entries) {
        if (sanitizedLocalTombstones[entry.key] != entry.value) {
          changedLocal = true;
          break;
        }
      }
    }

    bool needsRemotePush = false;
    if (!remote.exists) {
      needsRemotePush = mergedItems.isNotEmpty || prunedTombstones.isNotEmpty;
    } else if (mergedById.length != remoteById.length ||
        prunedTombstones.length != sanitizedRemoteTombstones.length) {
      needsRemotePush = true;
    } else {
      for (final entry in mergedById.entries) {
        final rem = remoteById[entry.key];
        if (rem == null || !_itemEquals(rem, entry.value)) {
          needsRemotePush = true;
          break;
        }
      }
      if (!needsRemotePush) {
        for (final entry in prunedTombstones.entries) {
          if (sanitizedRemoteTombstones[entry.key] != entry.value) {
            needsRemotePush = true;
            break;
          }
        }
      }
    }

    return BodockClassTaskMergeResult(
      items: mergedItems,
      tombstones: prunedTombstones,
      changedLocal: changedLocal,
      needsRemotePush: needsRemotePush,
    );
  }

  /// Builds the canonical RTDB payload written to `class_tasks/{school}/{class}`.
  static Map<String, dynamic> buildRtdbPayload({
    required String schoolCode,
    required String classId,
    required List<Map<String, dynamic>> items,
    Map<String, int> tombstones = const <String, int>{},
    String updatedBy = 'bodock',
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final itemsMap = <String, dynamic>{};
    for (final raw in items) {
      final norm = normalizeItem(raw, defaultUpdatedAtMs: ts);
      final key = sanitizeRtdbKey(norm['id'].toString());
      itemsMap[key] = norm;
    }
    final cleanTombstones = <String, int>{};
    tombstones.forEach((k, v) {
      if (v > 0) {
        cleanTombstones[sanitizeRtdbKey(k)] = v;
      }
    });
    return <String, dynamic>{
      'schoolCode': normalizeSchoolCode(schoolCode),
      'classId': classId.trim(),
      'updatedAt': ts,
      'updatedBy': updatedBy.trim().isNotEmpty ? updatedBy.trim() : 'bodock',
      'items': itemsMap,
      if (cleanTombstones.isNotEmpty) 'tombstones': cleanTombstones,
    };
  }
}
