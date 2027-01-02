import 'package:flutter/foundation.dart';

/// Pure-Dart storage coordination engine shared by `bodock_web_platform_web.dart`
/// for L1 memory cache + L2 IndexedDB + quota-safe `localStorage` fallback.
///
/// Enforces bidirectional stale-tier protection:
/// - When IndexedDB write fails and `localStorage` fallback succeeds, `load()`
///   reads the non-marker `localStorage` payload before IndexedDB (and `save()`
///   best-effort deletes any older IndexedDB entry).
/// - When IndexedDB write succeeds, `save()` overwrites or removes any prior
///   non-marker `localStorage` fallback payload. If both writing the marker AND
///   removing the stale `localStorage` key fail while a stale non-marker value
///   remains readable in `localStorage`, `save()` fails closed (`false`) and
///   does not pollute the in-memory cache so a reload cannot silently regress
///   to the shadowed `localStorage` payload.
class BodockWebPackageStoreEngine {
  BodockWebPackageStoreEngine({
    required this.idbPut,
    required this.idbGet,
    required this.idbDelete,
    required this.lsGet,
    required this.lsSet,
    required this.lsRemove,
    required this.lsKeys,
    this.storagePrefix = 'bodock_web_bdm_pkg_v1:',
    this.indexKey = 'bodock_web_bdm_index_v1',
    this.memMarker = '{"memOnly":true}',
    this.maxSingleLocalStorageBytes = 48 * 1024,
    this.maxTotalLocalStorageBytes = 1200 * 1024,
    Map<String, String>? memCache,
  }) : memCache = memCache ?? <String, String>{};

  final Future<bool> Function(String moduleId, String payload) idbPut;
  final Future<String?> Function(String moduleId) idbGet;
  final Future<bool> Function(String moduleId) idbDelete;
  final String? Function(String key) lsGet;
  final void Function(String key, String value) lsSet;
  final void Function(String key) lsRemove;
  final Iterable<String> Function() lsKeys;

  final String storagePrefix;
  final String indexKey;
  final String memMarker;
  final int maxSingleLocalStorageBytes;
  final int maxTotalLocalStorageBytes;
  final Map<String, String> memCache;

  int estimateLocalStorageBytes() {
    var total = 0;
    try {
      for (final key in lsKeys()) {
        if (key.startsWith(storagePrefix)) {
          total += (lsGet(key) ?? '').length;
        }
      }
    } catch (e) {
      debugPrint(
        '[BodockWebPlatform] failed to estimate localStorage size: $e',
      );
    }
    return total;
  }

  Future<bool> save(String moduleId, String payload) async {
    final savedIdb = await idbPut(moduleId, payload);
    var persistedDurably = savedIdb;
    var savedToLocalStorageFallback = false;
    final existingKey = '$storagePrefix$moduleId';

    try {
      final existingSize = (lsGet(existingKey) ?? '').length;
      final projectedTotal =
          estimateLocalStorageBytes() - existingSize + payload.length;
      if (!savedIdb &&
          payload.length <= maxSingleLocalStorageBytes &&
          projectedTotal <= maxTotalLocalStorageBytes) {
        lsSet(existingKey, payload);
        persistedDurably = true;
        savedToLocalStorageFallback = true;
      } else if (savedIdb) {
        lsSet(existingKey, memMarker);
      }
      if (persistedDurably) {
        final existing = (lsGet(indexKey) ?? '')
            .split(',')
            .where((e) => e.isNotEmpty)
            .toSet();
        existing.add(moduleId);
        lsSet(indexKey, existing.join(','));
      }
    } catch (e) {
      debugPrint(
        '[BodockWebPlatform] localStorage persistence failed for $moduleId (idb=$savedIdb): $e',
      );
      if (savedIdb) {
        // Ensure no stale localStorage fallback payload shadows the newly committed IDB copy.
        try {
          lsRemove(existingKey);
        } catch (rmErr) {
          debugPrint(
            '[BodockWebPlatform] failed to clear stale localStorage fallback for $moduleId: $rmErr',
          );
        }
        // Verify whether a stale non-marker payload is still readable in localStorage.
        // If it is, load() after reload would return the stale localStorage copy instead
        // of the new IDB copy -> fail closed so callers never report false success.
        var staleLocalStorageShadowsIdb = false;
        try {
          final remaining = lsGet(existingKey);
          if (remaining != null &&
              remaining.isNotEmpty &&
              remaining != memMarker &&
              remaining != payload) {
            staleLocalStorageShadowsIdb = true;
          }
        } catch (probeErr) {
          debugPrint('[BodockWebPlatform] localStorage stale probe skipped: $probeErr');
          // localStorage is completely unreadable (e.g., restricted browser mode);
          // load() will also bypass localStorage and read directly from IndexedDB.
          staleLocalStorageShadowsIdb = false;
        }
        if (staleLocalStorageShadowsIdb) {
          persistedDurably = false;
          try {
            await idbDelete(moduleId);
          } catch (probeErr) {
          debugPrint('[BodockWebPlatform] localStorage stale probe skipped: $probeErr');}
        }
      }
    }

    if (savedToLocalStorageFallback) {
      // Best-effort clear any older IndexedDB copy so stale IDB data cannot linger.
      try {
        await idbDelete(moduleId);
      } catch (delErr) {
        debugPrint('[BodockWebPlatform] stale IDB cleanup after fallback failed: $delErr');
      }
    }
    if (persistedDurably) {
      memCache[moduleId] = payload;
    }
    return persistedDurably;
  }

  Future<String?> load(String moduleId) async {
    final mem = memCache[moduleId];
    if (mem != null && mem.isNotEmpty) {
      return mem;
    }
    try {
      final ls = lsGet('$storagePrefix$moduleId');
      if (ls != null && ls.isNotEmpty && ls != memMarker) {
        memCache[moduleId] = ls;
        return ls;
      }
    } catch (e) {
      debugPrint(
        '[BodockWebPlatform] failed to load localStorage module package $moduleId: $e',
      );
    }
    final idbVal = await idbGet(moduleId);
    if (idbVal != null && idbVal.isNotEmpty) {
      memCache[moduleId] = idbVal;
      return idbVal;
    }
    return null;
  }

  Future<bool> delete(String moduleId) async {
    memCache.remove(moduleId);
    final deletedIdb = await idbDelete(moduleId);
    var deletedLs = false;
    try {
      lsRemove('$storagePrefix$moduleId');
      final existing = (lsGet(indexKey) ?? '')
          .split(',')
          .where((e) => e.isNotEmpty && e != moduleId)
          .toSet();
      lsSet(indexKey, existing.join(','));
      deletedLs = true;
    } catch (e) {
      debugPrint('[BodockWebPlatform] failed to update module index: $e');
    }
    return deletedIdb && deletedLs;
  }
}
