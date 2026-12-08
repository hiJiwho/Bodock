import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'bodock_bdm_spec.dart';
import 'bodock_module_crypto.dart';

/// Metadata for an installed Bo-dock `.evc` / `.bdec` module managed in A/B slots.
class BodockAbModuleRecord {
  final String id;
  final String tier; // 'system' | 'first' | 'second'
  final String activeSlot; // 'a' | 'b'
  final String? slotAVersion;
  final String? slotASha256;
  final String? slotBVersion;
  final String? slotBSha256;
  final bool enabled;
  final int updatedAtMs;

  const BodockAbModuleRecord({
    required this.id,
    required this.tier,
    required this.activeSlot,
    this.slotAVersion,
    this.slotASha256,
    this.slotBVersion,
    this.slotBSha256,
    this.enabled = true,
    required this.updatedAtMs,
  });

  String get inactiveSlot => activeSlot == 'a' ? 'b' : 'a';

  String? get activeVersion => activeSlot == 'a' ? slotAVersion : slotBVersion;

  String? get activeSha256 => activeSlot == 'a' ? slotASha256 : slotBSha256;

  bool get canRollback {
    final prev = inactiveSlot == 'a' ? slotASha256 : slotBSha256;
    return prev != null && prev.isNotEmpty;
  }

  BodockAbModuleRecord copyWith({
    String? tier,
    String? activeSlot,
    String? slotAVersion,
    String? slotASha256,
    String? slotBVersion,
    String? slotBSha256,
    bool? enabled,
    int? updatedAtMs,
  }) {
    return BodockAbModuleRecord(
      id: id,
      tier: tier ?? this.tier,
      activeSlot: activeSlot ?? this.activeSlot,
      slotAVersion: slotAVersion ?? this.slotAVersion,
      slotASha256: slotASha256 ?? this.slotASha256,
      slotBVersion: slotBVersion ?? this.slotBVersion,
      slotBSha256: slotBSha256 ?? this.slotBSha256,
      enabled: enabled ?? this.enabled,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tier': tier,
        'activeSlot': activeSlot,
        'slotAVersion': slotAVersion,
        'slotASha256': slotASha256,
        'slotBVersion': slotBVersion,
        'slotBSha256': slotBSha256,
        'enabled': enabled,
        'updatedAtMs': updatedAtMs,
      };

  factory BodockAbModuleRecord.fromJson(Map<String, dynamic> json) {
    return BodockAbModuleRecord(
      id: json['id']?.toString() ?? '',
      tier: json['tier']?.toString() ?? 'first',
      activeSlot: json['activeSlot']?.toString() == 'b' ? 'b' : 'a',
      slotAVersion: json['slotAVersion']?.toString(),
      slotASha256: json['slotASha256']?.toString(),
      slotBVersion: json['slotBVersion']?.toString(),
      slotBSha256: json['slotBSha256']?.toString(),
      enabled: json['enabled'] != false,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Atomic A/B Slot storage for encrypted Bo-dock modules (`.bdec`).
///
/// Supports silent background updates by `sys-store`:
/// 1. Check if module is currently idle (`!isModuleInUse(id)`).
/// 2. Temporarily disable module while staging into the inactive slot (A <-> B).
/// 3. Verify SHA-256 + BDEC decryption integrity before committing.
/// 4. Atomically swap active slot and re-enable.
/// 5. Auto-rollback to previous slot if the new active slot fails to boot.
class BodockAbSlotStore {
  final Directory rootDir;
  final Map<String, BodockAbModuleRecord> _records = {};
  final Set<String> _inUseModules = {};
  final Map<String, Uint8List> _decryptedCache = {};

  BodockAbSlotStore(this.rootDir);

  File get _indexFile => File('${rootDir.path}${Platform.pathSeparator}ab_index.json');

  Future<void> init() async {
    if (!await rootDir.exists()) {
      await rootDir.create(recursive: true);
    }
    if (await _indexFile.exists()) {
      try {
        final raw = jsonDecode(await _indexFile.readAsString());
        if (raw is Map<String, dynamic>) {
          _records.clear();
          for (final entry in raw.entries) {
            if (entry.value is Map) {
              final rec = BodockAbModuleRecord.fromJson(
                Map<String, dynamic>.from(entry.value as Map),
              );
              if (rec.id.isNotEmpty) _records[rec.id] = rec;
            }
          }
        }
      } catch (e) {
        debugPrint('[BodockAbSlotStore] Failed to parse ab_index.json: $e');
      }
    }
  }

  List<BodockAbModuleRecord> listAll() => _records.values.toList(growable: false);

  BodockAbModuleRecord? getRecord(String moduleId) => _records[moduleId];

  bool isModuleInUse(String moduleId) => _inUseModules.contains(moduleId);

  void markInUse(String moduleId) => _inUseModules.add(moduleId);

  void markIdle(String moduleId) => _inUseModules.remove(moduleId);

  File _slotFile(String moduleId, String slot, {String? tier}) {
    final safe = moduleId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final kind = BodockModKind.fromTier(tier ?? _records[moduleId]?.tier ?? 'first');
    return File(
      '${rootDir.path}${Platform.pathSeparator}${safe}_slot_$slot${kind.extension}',
    );
  }

  File _legacySlotFile(String moduleId, String slot) {
    final safe = moduleId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File(
      '${rootDir.path}${Platform.pathSeparator}${safe}_slot_$slot.bdec',
    );
  }

  Future<File?> _resolveExistingSlotFile(
    String moduleId,
    String slot, {
    String? tier,
  }) async {
    final bdm = _slotFile(moduleId, slot, tier: tier);
    if (await bdm.exists()) return bdm;
    final legacy = _legacySlotFile(moduleId, slot);
    if (await legacy.exists()) return legacy;
    return null;
  }

  /// Stages an encrypted `.bdec` payload into the inactive slot, verifies SHA-256
  /// and BDEC decryption, and atomically swaps active slots.
  ///
  /// If [skipIfInUse] is true and the module is currently running, returns `false`
  /// so `sys-store` can retry on next idle window.
  Future<bool> silentAbUpdate({
    required String moduleId,
    required String tier,
    required String version,
    required Uint8List encryptedBytes,
    String? expectedSha256,
    String? masterKey,
    bool skipIfInUse = true,
  }) async {
    if (skipIfInUse && isModuleInUse(moduleId)) {
      return false;
    }

    final actualSha = BodockModuleCrypto.sha256Hex(encryptedBytes);
    if (expectedSha256 != null &&
        expectedSha256.isNotEmpty &&
        actualSha.toLowerCase() != expectedSha256.toLowerCase()) {
      throw FormatException(
        'SHA-256 mismatch for $moduleId: expected $expectedSha256, got $actualSha',
      );
    }

    // Verify decryptability BEFORE touching the active slot.
    Uint8List decrypted = encryptedBytes;
    if (BodockModuleCrypto.isEncryptedEnvelope(encryptedBytes)) {
      decrypted = BodockModuleCrypto.decrypt(
        envelope: encryptedBytes,
        moduleId: moduleId,
        masterKey: masterKey,
      );
    }

    final existing = _records[moduleId];
    final targetSlot = existing == null ? 'a' : existing.inactiveSlot;

    // Temporarily disable idle module during swap.
    if (existing != null) {
      _records[moduleId] = existing.copyWith(enabled: false);
      await _persistIndex();
    }

    final file = _slotFile(moduleId, targetSlot, tier: tier);
    await file.writeAsBytes(encryptedBytes, flush: true);

    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = existing == null
        ? BodockAbModuleRecord(
            id: moduleId,
            tier: tier,
            activeSlot: targetSlot,
            slotAVersion: targetSlot == 'a' ? version : null,
            slotASha256: targetSlot == 'a' ? actualSha : null,
            slotBVersion: targetSlot == 'b' ? version : null,
            slotBSha256: targetSlot == 'b' ? actualSha : null,
            enabled: true,
            updatedAtMs: now,
          )
        : existing.copyWith(
            tier: tier,
            activeSlot: targetSlot,
            slotAVersion: targetSlot == 'a' ? version : existing.slotAVersion,
            slotASha256: targetSlot == 'a' ? actualSha : existing.slotASha256,
            slotBVersion: targetSlot == 'b' ? version : existing.slotBVersion,
            slotBSha256: targetSlot == 'b' ? actualSha : existing.slotBSha256,
            enabled: true,
            updatedAtMs: now,
          );

    _records[moduleId] = updated;
    _decryptedCache[moduleId] = decrypted;
    await _persistIndex();
    return true;
  }

  /// Reads and decrypts the active slot bytecode for [moduleId].
  Future<Uint8List?> readActiveBytecode(
    String moduleId, {
    String? masterKey,
  }) async {
    final rec = _records[moduleId];
    if (rec == null || !rec.enabled) return null;
    final cached = _decryptedCache[moduleId];
    if (cached != null) return cached;
    final file = await _resolveExistingSlotFile(
      moduleId,
      rec.activeSlot,
      tier: rec.tier,
    );
    if (file == null) return null;
    final raw = await file.readAsBytes();
    final result = BodockModuleCrypto.isEncryptedEnvelope(raw)
        ? BodockModuleCrypto.decrypt(
            envelope: raw,
            moduleId: moduleId,
            masterKey: masterKey,
          )
        : raw;
    _decryptedCache[moduleId] = result;
    return result;
  }

  /// Rolls back [moduleId] to the previous slot if available.
  Future<bool> rollback(String moduleId) async {
    final rec = _records[moduleId];
    if (rec == null || !rec.canRollback) return false;
    final prevSlot = rec.inactiveSlot;
    final prevFile = await _resolveExistingSlotFile(
      moduleId,
      prevSlot,
      tier: rec.tier,
    );
    if (prevFile == null) return false;

    _decryptedCache.remove(moduleId);
    _records[moduleId] = rec.copyWith(
      activeSlot: prevSlot,
      enabled: true,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _persistIndex();
    return true;
  }

  Future<void> _persistIndex() async {
    final map = <String, dynamic>{};
    for (final entry in _records.entries) {
      map[entry.key] = entry.value.toJson();
    }
    final tmp = File('${_indexFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(map), flush: true);
    await tmp.rename(_indexFile.path);
  }
}
