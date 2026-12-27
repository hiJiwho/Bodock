import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../evc/bodock_native_pen_engine.dart';

/// Legacy SharedPreferences key used to persist a single PenDock document as JSON.
/// Kept in sync with the active slot for backward compatibility.
const String kBodockPenDockStorageKey = 'pendock_doc_v1';

/// SharedPreferences key storing the JSON array of [BodockPenSlotMeta] entries.
const String kBodockPenDockSlotIndexKey = 'pendock_slots_index_v1';

/// SharedPreferences key prefix for each saved slot payload.
const String kBodockPenDockSlotPrefix = 'pendock_slot_v1_';

/// SharedPreferences key tracking the currently active slot ID.
const String kBodockPenDockActiveSlotKey = 'pendock_active_slot_v1';

/// Default name assigned when migrating legacy `pendock_doc_v1` or auto-creating
/// the first slot.
const String kBodockPenDockDefaultSlotName = '기본 판서';

/// Maximum number of independent panes supported by PenDock split-screen mode.
const int kBodockPenDockMaxPanes = 4;

/// Defensive numeric parser for persisted PenDock JSON fields (BDK-R55-01).
/// Accepts finite numbers and numeric strings; returns `null` for anything else.
int? _bodockPenAsInt(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.isFinite ? raw.toInt() : null;
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(trimmed);
    return (asDouble != null && asDouble.isFinite) ? asDouble.toInt() : null;
  }
  return null;
}

/// Canvas background presets for PenDock.
enum BodockPenBackground {
  white,
  grid,
  lined,
  chalkboard,
}

/// Split-screen layout mode for PenDock (1, 2, or 4 independent boards).
enum BodockPenSplitMode {
  single(1, '1분할'),
  split2(2, '2분할'),
  split4(4, '4분할');

  const BodockPenSplitMode(this.paneCount, this.label);

  final int paneCount;
  final String label;

  static BodockPenSplitMode fromPaneCount(int count) => switch (count) {
        2 => BodockPenSplitMode.split2,
        4 => BodockPenSplitMode.split4,
        _ => BodockPenSplitMode.single,
      };
}

/// Returns the solid background fill color for [bg].
Color bodockPenBackgroundFillColor(BodockPenBackground bg) => switch (bg) {
      BodockPenBackground.white => const Color(0xFFFFFFFF),
      BodockPenBackground.grid => const Color(0xFFFAFAFC),
      BodockPenBackground.lined => const Color(0xFFFFFDF7),
      BodockPenBackground.chalkboard => const Color(0xFF14352A),
    };

/// Returns the CSS/SVG hex string (`#RRGGBB`) for [bg].
String bodockPenBackgroundHex(BodockPenBackground bg) => switch (bg) {
      BodockPenBackground.white => '#FFFFFF',
      BodockPenBackground.grid => '#FAFAFC',
      BodockPenBackground.lined => '#FFFDF7',
      BodockPenBackground.chalkboard => '#14352A',
    };

/// Returns the Korean label for [bg].
String bodockPenBackgroundLabel(BodockPenBackground bg) => switch (bg) {
      BodockPenBackground.white => '흰색',
      BodockPenBackground.grid => '모눈',
      BodockPenBackground.lined => '줄노트',
      BodockPenBackground.chalkboard => '칠판',
    };

/// Parses a [BodockPenBackground] from its enum [name], defaulting to chalkboard.
BodockPenBackground bodockPenBackgroundFromName(String? name) {
  for (final bg in BodockPenBackground.values) {
    if (bg.name == name) return bg;
  }
  return BodockPenBackground.chalkboard;
}

/// Serializable state of a single board pane (background + pages + strokes).
class BodockPenPaneDoc {
  final BodockPenBackground background;
  final int currentPage;
  final List<List<BodockPenStroke>> pages;

  const BodockPenPaneDoc({
    required this.background,
    required this.currentPage,
    required this.pages,
  });

  factory BodockPenPaneDoc.empty({
    BodockPenBackground background = BodockPenBackground.chalkboard,
  }) {
    return BodockPenPaneDoc(
      background: background,
      currentPage: 0,
      pages: const <List<BodockPenStroke>>[<BodockPenStroke>[]],
    );
  }

  Map<String, dynamic> toJson() => {
        'bg': background.name,
        'page': pages.isEmpty ? 0 : currentPage.clamp(0, pages.length - 1),
        'pages': pages
            .map((pg) => pg.map((s) => s.toJson()).toList(growable: false))
            .toList(growable: false),
      };

  factory BodockPenPaneDoc.fromJson(Map<String, dynamic> json) {
    final rawBg = json['bg'];
    final bg = bodockPenBackgroundFromName(rawBg is String ? rawBg : null);
    final rawPages = json['pages'];
    final parsedPages = <List<BodockPenStroke>>[];
    if (rawPages is List) {
      for (final pg in rawPages) {
        if (pg is List) {
          parsedPages.add(
            pg
                .whereType<Map>()
                .map((m) =>
                    BodockPenStroke.fromJson(Map<String, dynamic>.from(m)))
                .toList(),
          );
        }
      }
    }
    if (parsedPages.isEmpty) {
      parsedPages.add(<BodockPenStroke>[]);
    }
    // BDK-R48-X1: tolerate malformed page values instead of throwing TypeError.
    final rawPage = json['page'];
    final parsedPage = rawPage is num
        ? rawPage.toInt()
        : (rawPage is String ? int.tryParse(rawPage.trim()) : null);
    final pageIdx = (parsedPage ?? 0).clamp(0, parsedPages.length - 1);
    return BodockPenPaneDoc(
      background: bg,
      currentPage: pageIdx,
      pages: parsedPages,
    );
  }
}

/// Full multi-pane PenDock document (v2), backward compatible with legacy v1
/// `{page, pages}` and raw stroke list `[...]` payloads.
class BodockPenDocument {
  final int version;
  final BodockPenSplitMode splitMode;
  final int activePane;
  final List<BodockPenPaneDoc> panes;

  const BodockPenDocument({
    this.version = 2,
    this.splitMode = BodockPenSplitMode.single,
    this.activePane = 0,
    required this.panes,
  });

  /// Returns a normalized pane list of exactly [kBodockPenDockMaxPanes] panes.
  List<BodockPenPaneDoc> get normalizedPanes {
    final result = <BodockPenPaneDoc>[
      for (var i = 0; i < kBodockPenDockMaxPanes; i++)
        i < panes.length ? panes[i] : BodockPenPaneDoc.empty(),
    ];
    return result;
  }

  /// Active pane's page count (used for slot summary metadata).
  int get activePageCount {
    if (panes.isEmpty) return 1;
    final idx = activePane.clamp(0, panes.length - 1);
    return math.max(1, panes[idx].pages.length);
  }

  Map<String, dynamic> toJson() {
    final allPanes = normalizedPanes;
    final primary = allPanes.first;
    final safeActive = activePane.clamp(0, splitMode.paneCount - 1);
    return {
      'v': version,
      'split': splitMode.paneCount,
      'activePane': safeActive,
      // Mirror pane 0 top-level for backward compatibility with legacy v1 readers.
      'page': primary.pages.isEmpty
          ? 0
          : primary.currentPage.clamp(0, primary.pages.length - 1),
      'pages': primary.pages
          .map((pg) => pg.map((s) => s.toJson()).toList(growable: false))
          .toList(growable: false),
      'panes': allPanes.map((p) => p.toJson()).toList(growable: false),
    };
  }

  String toJsonString() => jsonEncode(toJson());

  /// Parses v2 multi-pane JSON, legacy v1 `{page, pages}` JSON, or a raw
  /// stroke list `[...]`. Returns `null` if [raw] is empty or invalid.
  static BodockPenDocument? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        if (map['panes'] is List && (map['panes'] as List).isNotEmpty) {
          final parsedPanes = <BodockPenPaneDoc>[];
          for (final item in (map['panes'] as List)) {
            if (item is Map) {
              parsedPanes.add(
                BodockPenPaneDoc.fromJson(Map<String, dynamic>.from(item)),
              );
            }
          }
          if (parsedPanes.isNotEmpty) {
            final split = BodockPenSplitMode.fromPaneCount(
              _bodockPenAsInt(map['split']) ?? 1,
            );
            final active = (_bodockPenAsInt(map['activePane']) ?? 0)
                .clamp(0, split.paneCount - 1);
            return BodockPenDocument(
              version: _bodockPenAsInt(map['v']) ?? 2,
              splitMode: split,
              activePane: active,
              panes: parsedPanes,
            );
          }
        }
        if (map['pages'] is List) {
          final pane0 = BodockPenPaneDoc.fromJson(map);
          return BodockPenDocument(
            version: 1,
            splitMode: BodockPenSplitMode.single,
            activePane: 0,
            panes: <BodockPenPaneDoc>[pane0],
          );
        }
      } else if (decoded is List) {
        final strokes = decoded
            .whereType<Map>()
            .map((m) => BodockPenStroke.fromJson(Map<String, dynamic>.from(m)))
            .toList();
        return BodockPenDocument(
          version: 1,
          splitMode: BodockPenSplitMode.single,
          activePane: 0,
          panes: <BodockPenPaneDoc>[
            BodockPenPaneDoc(
              background: BodockPenBackground.chalkboard,
              currentPage: 0,
              pages: <List<BodockPenStroke>>[strokes],
            ),
          ],
        );
      }
    } catch (e) {
      debugPrint('[BodockPenDockModels] document JSON decode failed: $e');
      return null;
    }
    return null;
  }
}

/// Metadata entry for a named PenDock save slot.
class BodockPenSlotMeta {
  final String id;
  final String name;
  final int updatedAtMs;
  final int pageCount;
  final int splitCount;

  const BodockPenSlotMeta({
    required this.id,
    required this.name,
    required this.updatedAtMs,
    this.pageCount = 1,
    this.splitCount = 1,
  });

  BodockPenSlotMeta copyWith({
    String? name,
    int? updatedAtMs,
    int? pageCount,
    int? splitCount,
  }) {
    return BodockPenSlotMeta(
      id: id,
      name: name ?? this.name,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      pageCount: pageCount ?? this.pageCount,
      splitCount: splitCount ?? this.splitCount,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'updatedAtMs': updatedAtMs,
        'pageCount': pageCount,
        'splitCount': splitCount,
      };

  factory BodockPenSlotMeta.fromJson(Map<String, dynamic> json) {
    return BodockPenSlotMeta(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? kBodockPenDockDefaultSlotName,
      updatedAtMs: _bodockPenAsInt(json['updatedAtMs']) ?? 0,
      pageCount: math.max(1, _bodockPenAsInt(json['pageCount']) ?? 1),
      splitCount: _bodockPenAsInt(json['splitCount']) ?? 1,
    );
  }
}

/// Persistence store managing multiple named PenDock slots in [SharedPreferences],
/// including seamless migration from legacy `pendock_doc_v1`.
class BodockPenSlotStore {
  BodockPenSlotStore(this._prefs);

  final SharedPreferences _prefs;
  static int _idCounter = 0;

  static String _slotKey(String id) => '$kBodockPenDockSlotPrefix$id';

  static String _generateId(int nowMs) {
    _idCounter++;
    return 'slot_${nowMs}_$_idCounter';
  }

  List<BodockPenSlotMeta> _readIndex() {
    final raw = _prefs.getString(kBodockPenDockSlotIndexKey);
    if (raw == null || raw.trim().isEmpty) return <BodockPenSlotMeta>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <BodockPenSlotMeta>[];
      return decoded
          .whereType<Map>()
          .map((m) => BodockPenSlotMeta.fromJson(Map<String, dynamic>.from(m)))
          .where((s) => s.id.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('[BodockPenDockModels] slot index decode failed: $e');
      return <BodockPenSlotMeta>[];
    }
  }

  Future<void> _writeIndex(List<BodockPenSlotMeta> slots) async {
    final written = await _prefs.setString(
      kBodockPenDockSlotIndexKey,
      jsonEncode(slots.map((s) => s.toJson()).toList(growable: false)),
    );
    if (!written) {
      debugPrint('[BodockPenDockModels] slot index write returned false');
    }
  }

  /// Loads all saved slots and transparently migrates legacy `pendock_doc_v1`
  /// into the first slot if the slot index has not been initialized yet.
  Future<List<BodockPenSlotMeta>> loadSlots() async {
    final hasIndex = _prefs.containsKey(kBodockPenDockSlotIndexKey);
    if (hasIndex) {
      return _readIndex();
    }
    final legacyRaw = _prefs.getString(kBodockPenDockStorageKey);
    if (legacyRaw == null || legacyRaw.trim().isEmpty) {
      return <BodockPenSlotMeta>[];
    }
    final parsed = BodockPenDocument.tryParse(legacyRaw);
    if (parsed == null) {
      return <BodockPenSlotMeta>[];
    }
    const migratedId = 'slot_migrated_v1';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final meta = BodockPenSlotMeta(
      id: migratedId,
      name: kBodockPenDockDefaultSlotName,
      updatedAtMs: nowMs,
      pageCount: parsed.activePageCount,
      splitCount: parsed.splitMode.paneCount,
    );
    await _prefs.setString(_slotKey(migratedId), parsed.toJsonString());
    await _writeIndex(<BodockPenSlotMeta>[meta]);
    await _prefs.setString(kBodockPenDockActiveSlotKey, migratedId);
    return <BodockPenSlotMeta>[meta];
  }

  /// Returns the currently active slot ID, or `null` if none is set.
  String? getActiveSlotId() {
    final id = _prefs.getString(kBodockPenDockActiveSlotKey);
    if (id == null || id.trim().isEmpty) return null;
    return id;
  }

  Future<void> setActiveSlotId(String? id) async {
    if (id == null || id.trim().isEmpty) {
      await _prefs.remove(kBodockPenDockActiveSlotKey);
    } else {
      await _prefs.setString(kBodockPenDockActiveSlotKey, id);
    }
  }

  /// Saves [doc] into a brand-new named slot, sets it active, and mirrors it
  /// into [kBodockPenDockStorageKey] for legacy compatibility.
  Future<BodockPenSlotMeta> saveNewSlot(
    String rawName,
    BodockPenDocument doc, {
    int? nowMs,
  }) async {
    final slots = await loadSlots();
    final name = rawName.trim().isEmpty
        ? kBodockPenDockDefaultSlotName
        : rawName.trim();
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final id = _generateId(ts);
    final payload = doc.toJsonString();
    final meta = BodockPenSlotMeta(
      id: id,
      name: name,
      updatedAtMs: ts,
      pageCount: doc.activePageCount,
      splitCount: doc.splitMode.paneCount,
    );
    await _prefs.setString(_slotKey(id), payload);
    await _prefs.setString(kBodockPenDockStorageKey, payload);
    await _writeIndex(<BodockPenSlotMeta>[meta, ...slots]);
    await setActiveSlotId(id);
    return meta;
  }

  /// Overwrites an existing slot [id] with [doc]. If the slot does not exist,
  /// creates a new slot with [fallbackName].
  Future<BodockPenSlotMeta> overwriteSlot(
    String id,
    BodockPenDocument doc, {
    String fallbackName = kBodockPenDockDefaultSlotName,
    int? nowMs,
  }) async {
    final slots = await loadSlots();
    final idx = slots.indexWhere((s) => s.id == id);
    if (idx < 0) {
      return saveNewSlot(fallbackName, doc, nowMs: nowMs);
    }
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final payload = doc.toJsonString();
    final updated = slots[idx].copyWith(
      updatedAtMs: ts,
      pageCount: doc.activePageCount,
      splitCount: doc.splitMode.paneCount,
    );
    final nextSlots = List<BodockPenSlotMeta>.from(slots)..[idx] = updated;
    await _prefs.setString(_slotKey(id), payload);
    await _prefs.setString(kBodockPenDockStorageKey, payload);
    await _writeIndex(nextSlots);
    await setActiveSlotId(id);
    return updated;
  }

  /// Loads the document stored in slot [id], falling back to the legacy key
  /// when [id] is `null`.
  Future<BodockPenDocument?> loadSlot(String id) async {
    final raw = _prefs.getString(_slotKey(id));
    if (raw == null || raw.trim().isEmpty) return null;
    return BodockPenDocument.tryParse(raw);
  }

  /// Loads the active slot (or first available slot, or legacy `pendock_doc_v1`).
  /// Returns both the matched metadata (if any) and parsed document.
  Future<({BodockPenSlotMeta? meta, BodockPenDocument? doc})>
      loadActiveOrFallback() async {
    final slots = await loadSlots();
    final activeId = getActiveSlotId();
    BodockPenSlotMeta? chosen;
    if (activeId != null) {
      for (final s in slots) {
        if (s.id == activeId) {
          chosen = s;
          break;
        }
      }
    }
    chosen ??= slots.isNotEmpty ? slots.first : null;
    if (chosen != null) {
      final doc = await loadSlot(chosen.id);
      if (doc != null) {
        await setActiveSlotId(chosen.id);
        return (meta: chosen, doc: doc);
      }
    }
    final legacyRaw = _prefs.getString(kBodockPenDockStorageKey);
    if (legacyRaw != null && legacyRaw.trim().isNotEmpty) {
      final doc = BodockPenDocument.tryParse(legacyRaw);
      if (doc != null) return (meta: null, doc: doc);
    }
    return (meta: null, doc: null);
  }

  /// Renames slot [id] to [newName]. Returns updated meta, or `null` if not found
  /// or if [newName] is blank.
  Future<BodockPenSlotMeta?> renameSlot(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return null;
    final slots = await loadSlots();
    final idx = slots.indexWhere((s) => s.id == id);
    if (idx < 0) return null;
    final updated = slots[idx].copyWith(name: trimmed);
    final nextSlots = List<BodockPenSlotMeta>.from(slots)..[idx] = updated;
    await _writeIndex(nextSlots);
    return updated;
  }

  /// Deletes slot [id] and its payload. Updates active slot if deleted.
  Future<bool> deleteSlot(String id) async {
    final slots = await loadSlots();
    final nextSlots = slots.where((s) => s.id != id).toList();
    if (nextSlots.length == slots.length) return false;
    await _prefs.remove(_slotKey(id));
    await _writeIndex(nextSlots);
    if (getActiveSlotId() == id) {
      await setActiveSlotId(nextSlots.isNotEmpty ? nextSlots.first.id : null);
    }
    return true;
  }
}
