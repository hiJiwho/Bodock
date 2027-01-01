import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../services/bodock_safe_prefs.dart';

import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import 'bodock_bdm_spec.dart';
import 'bodock_module_crypto.dart';

/// Defensive numeric parser for persisted A/B slot index records (BDK-R55-03).
/// Accepts finite numbers and numeric strings; returns 0 for anything else.
int _bodockAbAsInt(dynamic raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.isFinite ? raw.toInt() : 0;
  if (raw is String) {
    final trimmed = raw.trim();
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(trimmed);
    if (asDouble != null && asDouble.isFinite) return asDouble.toInt();
  }
  return 0;
}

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

  String? get inactiveSha256 => inactiveSlot == 'a' ? slotASha256 : slotBSha256;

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
      updatedAtMs: _bodockAbAsInt(json['updatedAtMs']),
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
/// 5. Auto-rollback to previous slot if the new active slot fails integrity/boot.
class BodockAbSlotStore {
  static const String _webIndexKey = 'bodock_ab_index_v1';

  final Directory? rootDir;
  final Map<String, BodockAbModuleRecord> _records = {};
  final Set<String> _inUseModules = {};
  final Map<String, Uint8List> _decryptedCache = {};
  final Map<String, Uint8List> _webSlotBytes = {};
  final Map<String, Future<void>> _moduleOpChains = {};
  Future<void>? _indexPersistChain;
  int _tmpWriteSeq = 0;

  /// Optional test hook invoked immediately before persisting `ab_index.json`
  /// (or web index), enabling deterministic simulation of partial-write / I/O
  /// failures in unit tests.
  @visibleForTesting
  Future<void> Function(String encoded)? onBeforePersistIndex;

  /// Optional test hook overriding web durable package persistence.
  @visibleForTesting
  Future<bool> Function(String key, String payload)? webSavePackageOverride;

  Future<bool> _saveWebPackage(String key, String payload) {
    final override = webSavePackageOverride;
    if (override != null) {
      return override(key, payload);
    }
    return bodockWebSaveModulePackage(key, payload);
  }

  BodockAbSlotStore(Directory this.rootDir);

  /// Web/in-memory A/B slot store backed by memory cache + browser IndexedDB.
  BodockAbSlotStore.web() : rootDir = null;

  bool get isWebStore => rootDir == null || kIsWeb;

  String _webSlotKey(String moduleId, String slot) {
    final safe = moduleId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return 'bodock_ab_slot_v1:${safe}_$slot';
  }

  File get _indexFile =>
      File('${rootDir!.path}${Platform.pathSeparator}ab_index.json');

  Future<void> init({bool createDirIfMissing = true}) async {
    if (isWebStore) {
      try {
        final rawStr = await bodockWebLoadModulePackage(_webIndexKey);
        if (rawStr != null && rawStr.isNotEmpty) {
          final raw = jsonDecode(rawStr);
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
        }
      } catch (e) {
        debugPrint('[BodockAbSlotStore] Failed to load web ab_index: $e');
      }
      return;
    }
    if (!await rootDir!.exists()) {
      if (!createDirIfMissing) return;
      await rootDir!.create(recursive: true);
    }
    // Best-effort GC for orphaned *.tmp files left by crashes.
    try {
      for (final entity in rootDir!.listSync(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.tmp')) {
          try {
            await entity.delete();
          } catch (delErr) {
            debugPrint(
              '[BodockAbSlotStore] orphan tmp cleanup skipped (${entity.path}): $delErr',
            );
          }
        }
      }
    } catch (gcErr) {
      debugPrint('[BodockAbSlotStore] tmp GC skipped: $gcErr');
    }

    final indexBakFile = File('${_indexFile.path}.bak');
    bool tryLoadIndexFrom(String jsonText) {
      if (jsonText.trim().isEmpty) return false;
      final raw = jsonDecode(jsonText);
      if (raw is! Map) return false;
      final parsed = <String, BodockAbModuleRecord>{};
      for (final entry in raw.entries) {
        if (entry.value is Map) {
          final rec = BodockAbModuleRecord.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
          if (rec.id.isNotEmpty) parsed[rec.id] = rec;
        }
      }
      _records
        ..clear()
        ..addAll(parsed);
      return true;
    }

    var loadedPrimary = false;
    if (await _indexFile.exists()) {
      try {
        loadedPrimary = tryLoadIndexFrom(await _indexFile.readAsString());
        if (!loadedPrimary) {
          throw const FormatException('ab_index.json is empty or non-object');
        }
      } catch (e) {
        debugPrint('[BodockAbSlotStore] Failed to parse ab_index.json: $e');
        try {
          if (!BodockSafePrefsGuard.hasSymlinkInHierarchySync(_indexFile.path)) {
            final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
            final baseBackup = '${_indexFile.path}.corrupt-$ts';
            var backupPath = baseBackup;
            if (File(backupPath).existsSync()) {
              var found = false;
              for (var i = 1; i <= 999; i++) {
                final candidate = '$baseBackup-${i.toString().padLeft(3, '0')}';
                if (!File(candidate).existsSync()) {
                  backupPath = candidate;
                  found = true;
                  break;
                }
              }
              if (!found) {
                backupPath = '$baseBackup-${DateTime.now().toUtc().microsecondsSinceEpoch}';
              }
            }
            await _indexFile.rename(backupPath);
            final parent = _indexFile.parent;
            const prefix = 'ab_index.json.corrupt-';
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
                debugPrint('[BodockAbSlotStore] prune old corrupt index failed (${stale.path}): $delErr');
              }
            }
          }
        } catch (qErr) {
          debugPrint('[BodockAbSlotStore] corrupt ab_index quarantine failed: $qErr');
        }
      }
    }
    if (!loadedPrimary &&
        await indexBakFile.exists() &&
        !BodockSafePrefsGuard.hasSymlinkInHierarchySync(indexBakFile.path)) {
      try {
        final bakText = await indexBakFile.readAsString();
        final recovered = tryLoadIndexFrom(bakText);
        if (recovered) {
          debugPrint(
            '[BodockAbSlotStore] Recovered ${_records.length} records from ab_index.json.bak',
          );
          try {
            await _persistIndex();
          } catch (persistErr) {
            debugPrint(
              '[BodockAbSlotStore] Failed to re-materialize ab_index.json after bak recovery: $persistErr',
            );
          }
        }
      } catch (bakErr) {
        debugPrint('[BodockAbSlotStore] Failed to parse ab_index.json.bak: $bakErr');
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
      '${rootDir!.path}${Platform.pathSeparator}${safe}_slot_$slot${kind.extension}',
    );
  }

  File _legacySlotFile(String moduleId, String slot) {
    final safe = moduleId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File(
      '${rootDir!.path}${Platform.pathSeparator}${safe}_slot_$slot.bdec',
    );
  }

  Future<File?> _resolveExistingSlotFile(
    String moduleId,
    String slot, {
    String? tier,
  }) async {
    Future<bool> isNonEmptyFile(File f) async {
      try {
        if (!await f.exists()) return false;
        final stat = await f.stat();
        return stat.size > 0;
      } catch (e) {
        debugPrint('[BodockAbSlotStore] slot stat failed (${f.path}): $e');
        return false;
      }
    }

    final bdm = _slotFile(moduleId, slot, tier: tier);
    if (await isNonEmptyFile(bdm)) return bdm;
    final legacy = _legacySlotFile(moduleId, slot);
    if (await isNonEmptyFile(legacy)) return legacy;
    return null;
  }

  /// BDK-R42-01: Verifies that [moduleId] has an enabled A/B record AND its
  /// backing active slot payload actually exists on disk (or web storage).
  Future<bool> hasValidActiveSlotFile(String moduleId) async {
    final rec = _records[moduleId];
    if (rec == null || !rec.enabled) return false;
    if (isWebStore) {
      final key = _webSlotKey(moduleId, rec.activeSlot);
      if (_webSlotBytes.containsKey(key)) return true;
      try {
        final persisted = await bodockWebLoadModulePackage(key);
        return persisted != null && persisted.isNotEmpty;
      } catch (e) {
        debugPrint('[BodockAbSlotStore] web slot check failed for $moduleId: $e');
        return false;
      }
    }
    if (rootDir == null) return false;
    final file = await _resolveExistingSlotFile(
      moduleId,
      rec.activeSlot,
      tier: rec.tier,
    );
    return file != null;
  }

  /// Stages an encrypted `.bdec` payload into the inactive slot, verifies SHA-256
  /// and BDEC decryption, and atomically swaps active slots.
  ///
  /// If [skipIfInUse] is true and the module is currently running, returns `false`
  /// so `sys-store` can retry on next idle window.
  Future<T> _runSerializedForModule<T>(
    String moduleId,
    Future<T> Function() action,
  ) async {
    final prev = _moduleOpChains[moduleId];
    final gate = Completer<void>();
    _moduleOpChains[moduleId] = gate.future;
    if (prev != null) {
      await prev;
    }
    try {
      return await action();
    } finally {
      if (identical(_moduleOpChains[moduleId], gate.future)) {
        _moduleOpChains.remove(moduleId);
      }
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }

  Future<bool> silentAbUpdate({
    required String moduleId,
    required String tier,
    required String version,
    required Uint8List encryptedBytes,
    String? expectedSha256,
    String? masterKey,
    bool skipIfInUse = true,
  }) {
    return _runSerializedForModule(moduleId, () async {
      return _silentAbUpdateUnlocked(
        moduleId: moduleId,
        tier: tier,
        version: version,
        encryptedBytes: encryptedBytes,
        expectedSha256: expectedSha256,
        masterKey: masterKey,
        skipIfInUse: skipIfInUse,
      );
    });
  }

  Future<bool> _silentAbUpdateUnlocked({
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
    if (encryptedBytes.isEmpty) {
      throw FormatException('Empty module payload for $moduleId');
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
    final prevCached = _decryptedCache[moduleId];
    final targetSlot = existing == null ? 'a' : existing.inactiveSlot;

    // Temporarily disable idle module during swap.
    if (existing != null) {
      _records[moduleId] = existing.copyWith(enabled: false);
      try {
        await _persistIndex();
      } catch (_) {
        _records[moduleId] = existing;
        rethrow;
      }
    }

    try {
      if (isWebStore) {
        final slotKey = _webSlotKey(moduleId, targetSlot);
        final saved = await _saveWebPackage(slotKey, base64Encode(encryptedBytes));
        if (!saved) {
          throw StateError(
            'Web durable storage write failed for module slot $slotKey',
          );
        }
        _webSlotBytes[slotKey] = Uint8List.fromList(encryptedBytes);
      } else {
        final file = _slotFile(moduleId, targetSlot, tier: tier);
        await _atomicWriteBytes(file, encryptedBytes);
      }
    } catch (_) {
      // Roll back enabled flag so the previous active slot remains usable.
      if (existing != null) {
        _records[moduleId] = existing;
        try {
          await _persistIndex();
        } catch (rollbackErr) {
          debugPrint(
            '[BodockAbSlotStore] Failed to persist rollback index for $moduleId: $rollbackErr',
          );
        }
      }
      rethrow;
    }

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
    try {
      await _persistIndex();
    } catch (_) {
      // Roll back in-memory state if index persistence fails so memory does not
      // diverge from disk/IndexedDB and the previous active slot remains usable.
      if (existing != null) {
        _records[moduleId] = existing;
      } else {
        _records.remove(moduleId);
      }
      if (prevCached != null) {
        _decryptedCache[moduleId] = prevCached;
      } else {
        _decryptedCache.remove(moduleId);
      }
      if (existing != null) {
        try {
          await _persistIndex();
        } catch (rollbackErr) {
          debugPrint(
            '[BodockAbSlotStore] Failed to restore previous index for $moduleId: $rollbackErr',
          );
        }
      }
      rethrow;
    }
    return true;
  }

  Future<Uint8List?> _readRawSlotBytes(
    String moduleId,
    String slot, {
    required String tier,
  }) async {
    if (isWebStore) {
      final slotKey = _webSlotKey(moduleId, slot);
      final inMem = _webSlotBytes[slotKey];
      if (inMem != null) return inMem;
      final b64 = await bodockWebLoadModulePackage(slotKey);
      if (b64 == null || b64.isEmpty) return null;
      try {
        final decoded = Uint8List.fromList(base64Decode(b64));
        _webSlotBytes[slotKey] = decoded;
        return decoded;
      } catch (e) {
        debugPrint(
          '[BodockAbSlotStore] Corrupt base64 in web slot $slotKey: $e',
        );
        return null;
      }
    }
    final file = await _resolveExistingSlotFile(moduleId, slot, tier: tier);
    if (file == null) return null;
    try {
      return await file.readAsBytes();
    } catch (e) {
      debugPrint(
        '[BodockAbSlotStore] Failed to read slot file ${file.path}: $e',
      );
      return null;
    }
  }

  Uint8List? _verifyAndDecryptSlotBytes(
    String moduleId,
    Uint8List raw, {
    required String? expectedSha256,
    String? masterKey,
  }) {
    if (expectedSha256 != null && expectedSha256.isNotEmpty) {
      final actualSha = BodockModuleCrypto.sha256Hex(raw);
      if (actualSha.toLowerCase() != expectedSha256.toLowerCase()) {
        debugPrint(
          '[BodockAbSlotStore] SHA-256 mismatch reading $moduleId: '
          'expected $expectedSha256, got $actualSha',
        );
        return null;
      }
    }
    if (!BodockModuleCrypto.isEncryptedEnvelope(raw)) {
      return raw;
    }
    try {
      return BodockModuleCrypto.decrypt(
        envelope: raw,
        moduleId: moduleId,
        masterKey: masterKey,
      );
    } catch (e) {
      debugPrint(
        '[BodockAbSlotStore] Failed to decrypt slot for $moduleId: $e',
      );
      return null;
    }
  }

  /// Reads and decrypts the active slot bytecode for [moduleId].
  ///
  /// Verifies the stored SHA-256 digest and decryption integrity on cache miss.
  /// If the active slot is missing or corrupted and a valid rollback slot
  /// exists, automatically rolls back to the previous slot and returns its
  /// verified bytecode.
  Future<Uint8List?> readActiveBytecode(
    String moduleId, {
    String? masterKey,
  }) async {
    final rec = _records[moduleId];
    if (rec == null || !rec.enabled) return null;
    final cached = _decryptedCache[moduleId];
    if (cached != null) return cached;

    final raw = await _readRawSlotBytes(
      moduleId,
      rec.activeSlot,
      tier: rec.tier,
    );
    if (raw != null) {
      final verified = _verifyAndDecryptSlotBytes(
        moduleId,
        raw,
        expectedSha256: rec.activeSha256,
        masterKey: masterKey,
      );
      if (verified != null) {
        if (!identical(_records[moduleId], rec)) return null;
        _decryptedCache[moduleId] = verified;
        return verified;
      }
    }

    // Active slot is missing or corrupted — attempt automatic rollback
    // guarded by expectedUpdatedAtMs CAS so a concurrent update is never reverted.
    if (rec.canRollback) {
      final rolledBack = await rollback(
        moduleId,
        expectedUpdatedAtMs: rec.updatedAtMs,
      );
      if (rolledBack) {
        final fallbackRec = _records[moduleId];
        if (fallbackRec != null && fallbackRec.enabled) {
          final fallbackRaw = await _readRawSlotBytes(
            moduleId,
            fallbackRec.activeSlot,
            tier: fallbackRec.tier,
          );
          if (fallbackRaw != null) {
            final fallbackVerified = _verifyAndDecryptSlotBytes(
              moduleId,
              fallbackRaw,
              expectedSha256: fallbackRec.activeSha256,
              masterKey: masterKey,
            );
            if (fallbackVerified != null) {
              if (!identical(_records[moduleId], fallbackRec)) return null;
              _decryptedCache[moduleId] = fallbackVerified;
              return fallbackVerified;
            }
          }
        }
      }
    }

    return null;
  }

  /// Rolls back [moduleId] to the previous slot if available and intact.
  /// When [expectedUpdatedAtMs] is provided, aborts if the record was updated
  /// concurrently (CAS guard against stale auto-rollback).
  Future<bool> rollback(String moduleId, {int? expectedUpdatedAtMs}) {
    return _runSerializedForModule(
      moduleId,
      () => _rollbackUnlocked(
        moduleId,
        expectedUpdatedAtMs: expectedUpdatedAtMs,
      ),
    );
  }

  Future<bool> _rollbackUnlocked(
    String moduleId, {
    int? expectedUpdatedAtMs,
  }) async {
    final rec = _records[moduleId];
    if (rec == null || !rec.canRollback) return false;
    if (expectedUpdatedAtMs != null && rec.updatedAtMs != expectedUpdatedAtMs) {
      return false;
    }
    final prevSlot = rec.inactiveSlot;
    final prevRaw = await _readRawSlotBytes(
      moduleId,
      prevSlot,
      tier: rec.tier,
    );
    if (prevRaw == null) return false;

    final expectedPrevSha = rec.inactiveSha256;
    if (expectedPrevSha != null && expectedPrevSha.isNotEmpty) {
      final actualPrevSha = BodockModuleCrypto.sha256Hex(prevRaw);
      if (actualPrevSha.toLowerCase() != expectedPrevSha.toLowerCase()) {
        debugPrint(
          '[BodockAbSlotStore] Refusing rollback for $moduleId: previous slot '
          '$prevSlot SHA-256 mismatch',
        );
        return false;
      }
    }

    final prevCached = _decryptedCache.remove(moduleId);
    _records[moduleId] = rec.copyWith(
      activeSlot: prevSlot,
      enabled: true,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    try {
      await _persistIndex();
    } catch (_) {
      _records[moduleId] = rec;
      if (prevCached != null) {
        _decryptedCache[moduleId] = prevCached;
      }
      rethrow;
    }
    return true;
  }

  /// Removes all A/B slot records, cached bytecode, and slot files for [moduleId].
  Future<void> removeModule(String moduleId) {
    return _runSerializedForModule(moduleId, () async {
      final rec = _records.remove(moduleId);
      _decryptedCache.remove(moduleId);
      if (isWebStore) {
        _webSlotBytes.remove(_webSlotKey(moduleId, 'a'));
        _webSlotBytes.remove(_webSlotKey(moduleId, 'b'));
      } else {
        for (final slot in const ['a', 'b']) {
          if (rec != null) {
            try {
              final f = _slotFile(moduleId, slot, tier: rec.tier);
              if (await f.exists()) await f.delete();
            } catch (e) {
              debugPrint(
                '[BodockAbSlotStore] Failed to delete slot $slot for $moduleId: $e',
              );
            }
          }
          try {
            final legacy = _legacySlotFile(moduleId, slot);
            if (await legacy.exists()) await legacy.delete();
          } catch (e) {
            debugPrint(
              '[BodockAbSlotStore] Failed to delete legacy slot $slot for $moduleId: $e',
            );
          }
        }
      }
      try {
        await _persistIndex();
      } catch (e) {
        debugPrint(
          '[BodockAbSlotStore] Failed to persist index after removeModule($moduleId): $e',
        );
      }
    });
  }

  Future<void> _atomicWriteBytes(File target, Uint8List bytes) async {
    final tmp = File('${target.path}.$pid.${++_tmpWriteSeq}.tmp');
    var renamed = false;
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      try {
        await tmp.rename(target.path);
        renamed = true;
      } on FileSystemException {
        if (FileSystemEntity.isLinkSync(target.path)) {
          throw const FileSystemException('Refusing to overwrite symlink target');
        }
        await tmp.copy(target.path);
      }
    } finally {
      if (!renamed) {
        try {
          if (await tmp.exists()) {
            await tmp.delete();
          }
        } catch (e) {
          debugPrint(
            '[BodockAbSlotStore] Failed to remove temp byte file ${tmp.path}: $e',
          );
        }
      }
    }
  }

  Future<void> _atomicWriteString(File target, String content) async {
    final tmp = File('${target.path}.$pid.${++_tmpWriteSeq}.tmp');
    var renamed = false;
    try {
      await tmp.writeAsString(content, flush: true);
      try {
        await tmp.rename(target.path);
        renamed = true;
      } on FileSystemException {
        if (FileSystemEntity.isLinkSync(target.path)) {
          throw const FileSystemException('Refusing to overwrite symlink target');
        }
        await tmp.copy(target.path);
      }
    } finally {
      if (!renamed) {
        try {
          if (await tmp.exists()) {
            await tmp.delete();
          }
        } catch (e) {
          debugPrint(
            '[BodockAbSlotStore] Failed to remove temp string file ${tmp.path}: $e',
          );
        }
      }
    }
  }

  Future<void> _persistIndex() async {
    final prev = _indexPersistChain;
    final gate = Completer<void>();
    _indexPersistChain = gate.future;
    if (prev != null) {
      await prev;
    }
    try {
      final map = <String, dynamic>{};
      for (final entry in _records.entries) {
        map[entry.key] = entry.value.toJson();
      }
      final encoded = jsonEncode(map);
      if (onBeforePersistIndex != null) {
        await onBeforePersistIndex!(encoded);
      }
      if (isWebStore) {
        final saved = await _saveWebPackage(_webIndexKey, encoded);
        if (!saved) {
          throw StateError('Web durable storage write failed for $_webIndexKey');
        }
        return;
      }
      await _atomicWriteString(_indexFile, encoded);
      try {
        await _atomicWriteString(File('${_indexFile.path}.bak'), encoded);
      } catch (bakErr) {
        debugPrint('[BodockAbSlotStore] ab_index.json.bak update skipped: $bakErr');
      }
    } finally {
      if (identical(_indexPersistChain, gate.future)) {
        _indexPersistChain = null;
      }
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }
}
