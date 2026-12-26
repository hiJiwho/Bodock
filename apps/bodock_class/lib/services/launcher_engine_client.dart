import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/launcher_item.dart';
import 'platform_io_bridge.dart';

typedef EngineRpcTransport = Future<String> Function(String requestJson);

/// Connects Flutter UI to the verbatim AOSP Launcher3 Java/Kotlin engine:
/// - Android: MethodChannel('com.launcher3.flutter/engine')
/// - macOS / Windows / Linux: stdio JSON-RPC to launcher3-engine.jar
/// - Web / Fallback: deterministic AOSP-mirroring in-memory workspace
class LauncherEngineClient {
  LauncherEngineClient({
    MethodChannel? channel,
    EngineRpcTransport? rpcTransport,
    PlatformIoBridge? ioBridge,
    this.enableProcessSpawn = true,
    this.seedDefaultSystemApps = true,
    Duration connectTimeout = const Duration(seconds: 8),
    Duration rpcTimeout = const Duration(seconds: 5),
  })  : _channel = channel ?? const MethodChannel('com.launcher3.flutter/engine'),
        _customTransport = rpcTransport,
        _ioBridge = ioBridge ?? createPlatformIoBridge(),
        _connectTimeout = connectTimeout,
        _rpcTimeout = rpcTimeout,
        _fallback = _FallbackWorkspaceMirror(
          seedDefaultSystemApps: seedDefaultSystemApps,
        );

  final MethodChannel _channel;
  final EngineRpcTransport? _customTransport;
  final PlatformIoBridge _ioBridge;
  final bool enableProcessSpawn;
  final bool seedDefaultSystemApps;
  final Duration _connectTimeout;
  final Duration _rpcTimeout;

  EngineBackend _backend = EngineBackend.standaloneFallback;
  JvmEngineProcess? _jvmProcess;
  final _FallbackWorkspaceMirror _fallback;
  bool _initialized = false;
  int _lifecycleEpoch = 0;
  Future<EngineWorkspaceState>? _connectInFlight;

  EngineBackend get backend => _backend;

  Future<EngineWorkspaceState> connect() {
    if (_initialized) {
      return getState();
    }
    final existing = _connectInFlight;
    if (existing != null) {
      return existing;
    }
    final epoch = _lifecycleEpoch;
    late final Future<EngineWorkspaceState> work;
    work = _connectInternal(epoch).whenComplete(() {
      if (identical(_connectInFlight, work)) {
        _connectInFlight = null;
      }
    });
    _connectInFlight = work;
    return work;
  }

  Future<EngineWorkspaceState> _connectInternal(int epoch) async {
    if (_customTransport != null) {
      if (epoch != _lifecycleEpoch) {
        return _fallback.state(EngineBackend.standaloneFallback);
      }
      _backend = EngineBackend.androidJava;
      _initialized = true;
      return getState();
    }

    if (!kIsWeb && _ioBridge.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<String>(
          'callEngine',
          {'request': jsonEncode({'method': 'ping'})},
        ).timeout(_connectTimeout);
        if (epoch != _lifecycleEpoch) {
          return _fallback.state(EngineBackend.standaloneFallback);
        }
        if (raw != null) {
          final parsed = _decodeJsonObject(raw);
          if (parsed != null && parsed['ok'] == true) {
            _backend = EngineBackend.androidJava;
            _initialized = true;
            return await getState();
          }
        }
      } on PlatformException {
        // Fallback below.
      } on MissingPluginException {
        // Fallback below.
      } on TimeoutException {
        // Fallback below.
      }
    }

    if (enableProcessSpawn && !kIsWeb && _ioBridge.isDesktop) {
      JvmEngineProcess? started;
      var timedOutOrFailed = false;
      final startFuture = _ioBridge.startJvmEngine();
      unawaited(
        startFuture.then((proc) {
          if (timedOutOrFailed && proc != null) {
            unawaited(proc.dispose());
          }
        }, onError: (_) {}),
      );
      try {
        started = await startFuture.timeout(_connectTimeout);
      } catch (_) {
        timedOutOrFailed = true;
        started = null;
      }
      if (started != null) {
        if (epoch != _lifecycleEpoch) {
          await started.dispose();
          return _fallback.state(EngineBackend.standaloneFallback);
        }
        _jvmProcess = started;
        _backend = EngineBackend.jvmStdio;
        _initialized = true;
        return getState();
      }
    }

    if (epoch != _lifecycleEpoch) {
      return _fallback.state(EngineBackend.standaloneFallback);
    }
    _backend = EngineBackend.standaloneFallback;
    _initialized = true;
    return _fallback.state(_backend);
  }

  static Map<String, dynamic>? _decodeJsonObject(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<Map<String, dynamic>> _callRpc(Map<String, dynamic> request) async {
    final encoded = jsonEncode(request);
    if (_customTransport != null) {
      try {
        final raw = await _customTransport(encoded).timeout(_rpcTimeout);
        final parsed = _decodeJsonObject(raw);
        if (parsed != null) return parsed;
      } catch (e) {
        debugPrint('[Class] customTransport RPC failed, using fallback: ${BodockErrorSanitizer.sanitize(e)}');
      }
      return _fallback.handle(request, _backend);
    }

    if (_backend == EngineBackend.androidJava) {
      try {
        final raw = await _channel.invokeMethod<String>(
          'callEngine',
          {'request': encoded},
        ).timeout(_rpcTimeout);
        final parsed = _decodeJsonObject(raw);
        if (parsed != null) return parsed;
      } catch (e) {
        debugPrint('[Class] androidJava RPC failed, using fallback: ${BodockErrorSanitizer.sanitize(e)}');
      }
      return _fallback.handle(request, _backend);
    }

    if (_backend == EngineBackend.jvmStdio) {
      final process = _jvmProcess;
      if (process == null) {
        return _fallback.handle(request, _backend);
      }
      try {
        final raw = await process.sendLine(encoded).timeout(_rpcTimeout);
        final parsed = _decodeJsonObject(raw);
        if (parsed != null) return parsed;
      } catch (e) {
        debugPrint('[Class] jvmStdio RPC failed, using fallback: ${BodockErrorSanitizer.sanitize(e)}');
      }
      return _fallback.handle(request, _backend);
    }

    return _fallback.handle(request, _backend);
  }

  Future<EngineWorkspaceState?> restoreSavedLayout(
    Map<String, dynamic> saved, {
    bool? allowAutoInjectSystemApps,
  }) async {
    final autoInject = allowAutoInjectSystemApps ?? seedDefaultSystemApps;
    try {
      if (_backend == EngineBackend.standaloneFallback) {
        return _fallback.restoreFromMap(
          saved,
          _backend,
          allowAutoInjectSystemApps: autoInject,
        );
      }
      final rawItems = saved['items'] as List<dynamic>?;
      if (rawItems == null) return null;

      var state = await getState();
      final savedCountX = (saved['countX'] as num?)?.toInt();
      final savedCountY = (saved['countY'] as num?)?.toInt();
      final savedVertical = saved['hasVerticalHotseat'] as bool?;
      final savedHotseatCount = (saved['hotseatCount'] as num?)?.toInt();
      if (savedCountX != null &&
          savedCountY != null &&
          (savedCountX != state.countX ||
              savedCountY != state.countY ||
              (savedVertical != null && savedVertical != state.hasVerticalHotseat))) {
        state = await initGrid(
          countX: savedCountX,
          countY: savedCountY,
          cellWidth: (savedVertical ?? false) ? 120 : 96,
          cellHeight: (savedVertical ?? false) ? 104 : 110,
          hotseatCount: savedHotseatCount,
          hasVerticalHotseat: savedVertical ?? false,
        );
      }

      for (final existing in List<LauncherItem>.from(state.items)) {
        state = await removeItem(existing.id);
      }

      final rawScreens = saved['screenOrder'] as List<dynamic>? ?? const [0];
      final desiredScreens =
          rawScreens.whereType<num>().map((e) => e.toInt()).toList();
      while (state.screenOrder.length < desiredScreens.length) {
        state = await addScreen();
      }

      for (final raw in rawItems.whereType<Map>()) {
        final item = LauncherItem.fromJson(Map<String, dynamic>.from(raw));
        final targetScreen = state.screenOrder.contains(item.screenId)
            ? item.screenId
            : (state.screenOrder.isNotEmpty ? state.screenOrder.first : 0);
        if (item.isFolder) {
          final beforeIds = state.items.map((e) => e.id).toSet();
          state = await createFolder(title: item.title, screenId: targetScreen);
          final created = state.items
              .where((e) => !beforeIds.contains(e.id) && e.isFolder)
              .fold<LauncherItem?>(
                null,
                (best, it) => best == null || it.id > best.id ? it : best,
              );
          if (created != null) {
            for (final child in item.folderItems) {
              state = await addToFolder(
                folderId: created.id,
                title: child.title,
                packageName: child.packageName,
                url: child.url,
                iconBase64: child.iconBase64,
                itemType: child.itemType,
                colorValue: child.colorValue,
              );
            }
          }
        } else {
          state = await addItemAtCell(
            title: item.title,
            itemType: item.itemType,
            screenId: targetScreen,
            cellX: item.cellX,
            cellY: item.cellY,
            spanX: item.spanX,
            spanY: item.spanY,
            minSpanX: item.minSpanX,
            minSpanY: item.minSpanY,
            packageName: item.packageName,
            url: item.url,
            iconBase64: item.iconBase64,
            colorValue: item.colorValue,
          );
        }
      }
      final rawHotseat = (saved['hotseat'] as List?) ?? const [];
      if (rawHotseat.isNotEmpty || !autoInject) {
        for (final existing in List<LauncherItem>.from(state.hotseatItems)) {
          state = await removeItem(existing.id);
        }
        for (final entry in rawHotseat) {
          if (entry is! Map) continue;
          final item = LauncherItem.fromJson(Map<String, dynamic>.from(entry));
          state = await addItemAtCell(
            title: item.title,
            itemType: item.itemType,
            screenId: item.rank,
            cellX: item.rank,
            cellY: 0,
            container: AospFavorites.containerHotseat,
            rank: item.rank,
            packageName: item.packageName,
            url: item.url,
            iconBase64: item.iconBase64,
            colorValue: item.colorValue,
          );
        }
      }
      return state;
    } catch (_) {
      return null;
    }
  }

  Future<EngineWorkspaceState> getState() async {
    final res = await _callRpc({'method': 'getState'});
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<EngineWorkspaceState> initGrid({
    required int countX,
    required int countY,
    required int cellWidth,
    required int cellHeight,
    int? hotseatCount,
    bool hasVerticalHotseat = false,
  }) async {
    final resolvedHotseat =
        hotseatCount ?? (countX > countY ? 6 : (countX >= 5 ? 5 : 4));
    final res = await _callRpc({
      'method': 'initGrid',
      'countX': countX,
      'countY': countY,
      'cellWidth': cellWidth,
      'cellHeight': cellHeight,
      'hotseatCount': resolvedHotseat,
      'hasVerticalHotseat': hasVerticalHotseat,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<EngineWorkspaceState> addItem({
    required String title,
    required int itemType,
    int screenId = 0,
    int cellX = -1,
    int cellY = -1,
    int spanX = 1,
    int spanY = 1,
    int minSpanX = 1,
    int minSpanY = 1,
    int container = AospFavorites.containerDesktop,
    int rank = -1,
    String? packageName,
    String? url,
    String? iconBase64,
    int colorValue = 0xFF4285F4,
  }) async {
    final res = await _callRpc({
      'method': 'addItem',
      'title': title,
      'itemType': itemType,
      'screenId': screenId,
      'cellX': cellX,
      'cellY': cellY,
      'spanX': spanX,
      'spanY': spanY,
      'minSpanX': minSpanX,
      'minSpanY': minSpanY,
      'container': container,
      'rank': rank,
      'packageName': packageName,
      'url': url,
      'iconBase64': iconBase64,
      'colorValue': colorValue,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  /// Convenience wrapper for placing an app or widget dragged from All Apps /
  /// Widgets directly onto a specific workspace cell `(cellX, cellY)` on `screenId`,
  /// or into the Hotseat Dock when `container == AospFavorites.containerHotseat`.
  Future<EngineWorkspaceState> addItemAtCell({
    required String title,
    required int itemType,
    required int screenId,
    required int cellX,
    required int cellY,
    int spanX = 1,
    int spanY = 1,
    int minSpanX = 1,
    int minSpanY = 1,
    int container = AospFavorites.containerDesktop,
    int rank = -1,
    String? packageName,
    String? url,
    String? iconBase64,
    int colorValue = 0xFF4285F4,
  }) {
    return addItem(
      title: title,
      itemType: itemType,
      screenId: screenId,
      cellX: cellX,
      cellY: cellY,
      spanX: spanX,
      spanY: spanY,
      minSpanX: minSpanX,
      minSpanY: minSpanY,
      container: container,
      rank: rank,
      packageName: packageName,
      url: url,
      iconBase64: iconBase64,
      colorValue: colorValue,
    );
  }

  Future<EngineWorkspaceState> removeItem(int itemId) async {
    final res = await _callRpc({'method': 'removeItem', 'itemId': itemId});
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<ReorderPreviewResult> previewReorder({
    required int itemId,
    required int targetScreenId,
    required int pixelX,
    required int pixelY,
  }) async {
    final res = await _callRpc({
      'method': 'previewReorder',
      'itemId': itemId,
      'targetScreenId': targetScreenId,
      'pixelX': pixelX,
      'pixelY': pixelY,
    });
    return ReorderPreviewResult.fromJson(res);
  }

  Future<EngineWorkspaceState> commitReorder({
    required int itemId,
    required int targetScreenId,
    required int pixelX,
    required int pixelY,
  }) async {
    final res = await _callRpc({
      'method': 'commitReorder',
      'itemId': itemId,
      'targetScreenId': targetScreenId,
      'pixelX': pixelX,
      'pixelY': pixelY,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<EngineWorkspaceState> resizeItem({
    required int itemId,
    required int spanX,
    required int spanY,
  }) async {
    final res = await _callRpc({
      'method': 'resizeItem',
      'itemId': itemId,
      'spanX': spanX,
      'spanY': spanY,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  /// Resizes [itemId] and shifts its top-left `(cellX, cellY)` anchor atomically
  /// so left/top resize handles can expand or shrink cleanly without drift.
  Future<EngineWorkspaceState> resizeItemBounds({
    required int itemId,
    required int cellX,
    required int cellY,
    required int spanX,
    required int spanY,
  }) async {
    final res = await _callRpc({
      'method': 'resizeItemBounds',
      'itemId': itemId,
      'cellX': cellX,
      'cellY': cellY,
      'spanX': spanX,
      'spanY': spanY,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  /// Drops [draggedItemId] directly onto [targetItemId]:
  /// - If [targetItemId] is a Folder, adds [draggedItemId] into that Folder.
  /// - If both are icons (non-widget, non-folder), combines them into a new Folder
  ///   at [targetItemId]'s exact cell.
  Future<EngineWorkspaceState> dropOnItem({
    required int targetItemId,
    required int draggedItemId,
    String title = 'Folder',
  }) async {
    final res = await _callRpc({
      'method': 'dropOnItem',
      'targetItemId': targetItemId,
      'draggedItemId': draggedItemId,
      'title': title,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<EngineWorkspaceState> createFolder({
    required String title,
    int? targetItemId,
    int? draggedItemId,
    int screenId = 0,
  }) async {
    final res = await _callRpc({
      'method': 'createFolder',
      'title': title,
      'targetItemId': targetItemId ?? -1,
      'draggedItemId': draggedItemId ?? -1,
      'screenId': screenId,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<EngineWorkspaceState> addToFolder({
    required int folderId,
    int? itemId,
    String? title,
    String? packageName,
    String? url,
    String? iconBase64,
    int itemType = AospFavorites.itemTypeApplication,
    int colorValue = 0xFF1A73E8,
  }) async {
    final res = await _callRpc({
      'method': 'addToFolder',
      'folderId': folderId,
      'itemId': itemId ?? -1,
      'title': title ?? 'Shortcut',
      'itemType': itemType,
      'packageName': packageName,
      'url': url,
      'iconBase64': iconBase64,
      'colorValue': colorValue,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<EngineWorkspaceState> renameFolder({
    required int folderId,
    required String title,
  }) async {
    final res = await _callRpc({
      'method': 'renameFolder',
      'folderId': folderId,
      'title': title,
    });
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<EngineWorkspaceState> addScreen() async {
    final res = await _callRpc({'method': 'addScreen'});
    return EngineWorkspaceState.fromJson(res, _backend);
  }

  Future<List<String>> sortLabels(List<String> labels) async {
    final res = await _callRpc({'method': 'sortLabels', 'labels': labels});
    final raw = res['labels'] as List<dynamic>? ?? labels;
    return raw.map((e) => e.toString()).toList();
  }

  Future<void> dispose() async {
    _lifecycleEpoch++;
    _initialized = false;
    _backend = EngineBackend.standaloneFallback;
    _connectInFlight = null;
    final process = _jvmProcess;
    _jvmProcess = null;
    await process?.dispose();
  }
}

/// Deterministic AOSP-mirroring workspace used on Flutter Web and in widget tests
/// when no native Android Java / desktop JVM engine host is present.
class _FallbackWorkspaceMirror {
  _FallbackWorkspaceMirror({this.seedDefaultSystemApps = true}) {
    if (seedDefaultSystemApps) {
      _items.add(
        const LauncherItem(
          id: 16,
          title: 'PenDock · 칠판 판서',
          itemType: AospFavorites.itemTypeAppWidget,
          container: AospFavorites.containerDesktop,
          screenId: 0,
          cellX: 0,
          cellY: 0,
          spanX: 3,
          spanY: 2,
          packageName: 'bodock.module.mod-pendock',
          url: 'widget://bodock_pendock_shortcut',
          colorValue: 0xFF10B981,
        ),
      );
      _hotseat.addAll(const [
        LauncherItem(
          id: 14,
          title: 'Bodock 스토어',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          screenId: 0,
          cellX: 0,
          cellY: 0,
          rank: 0,
          packageName: 'bodock.module.sys-store',
          url: 'bodock://sys-store',
          colorValue: 0xFF3B82F6,
        ),
        LauncherItem(
          id: 15,
          title: 'PenDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          screenId: 0,
          cellX: 1,
          cellY: 0,
          rank: 1,
          packageName: 'bodock.module.mod-pendock',
          url: 'bodock://mod-pendock',
          colorValue: 0xFF10B981,
        ),
      ]);
    }
  }

  final bool seedDefaultSystemApps;
  int _countX = 15;
  int _countY = 9;
  int _cellWidth = 64;
  int _cellHeight = 64;
  bool _hasVerticalHotseat = false;
  int _hotseatCount = 6;
  final List<int> _screenOrder = [0];
  int _nextId = 30;

  bool get _isFineGrid => _countX >= 9 || _countY >= 9;

  /// Workspace items (seeded with PenDock shortcut card only when [seedDefaultSystemApps] is true).
  final List<LauncherItem> _items = [];

  /// Hotseat dock items (seeded with Bodock Store & PenDock only when [seedDefaultSystemApps] is true).
  final List<LauncherItem> _hotseat = [];

  EngineWorkspaceState restoreFromMap(
    Map<String, dynamic> saved,
    EngineBackend backend, {
    bool? allowAutoInjectSystemApps,
  }) {
    final savedCountX = (saved['countX'] as num?)?.toInt();
    final savedCountY = (saved['countY'] as num?)?.toInt();
    if (savedCountX != null && savedCountX >= 2) _countX = savedCountX;
    if (savedCountY != null && savedCountY >= 2) _countY = savedCountY;
    final savedVertical = saved['hasVerticalHotseat'] as bool?;
    if (savedVertical != null) _hasVerticalHotseat = savedVertical;
    final savedHotseatCount = (saved['hotseatCount'] as num?)?.toInt();
    if (savedHotseatCount != null && savedHotseatCount >= 2) {
      _hotseatCount = savedHotseatCount;
    }
    final rawScreens = saved['screenOrder'];
    if (rawScreens is List) {
      final parsed = rawScreens.whereType<num>().map((e) => e.toInt()).toList();
      if (parsed.isNotEmpty) {
        _screenOrder
          ..clear()
          ..addAll(parsed);
      }
    }
    final rawItems = saved['items'] as List<dynamic>?;
    if (rawItems != null) {
      _items
        ..clear()
        ..addAll(rawItems.whereType<Map>().map((e) => LauncherItem.fromJson(Map<String, dynamic>.from(e))));
    }
    final rawHotseat = saved['hotseat'] as List<dynamic>?;
    if (rawHotseat != null) {
      _hotseat
        ..clear()
        ..addAll(rawHotseat.whereType<Map>().map((e) => LauncherItem.fromJson(Map<String, dynamic>.from(e))));
    }
    final autoInject = allowAutoInjectSystemApps ?? seedDefaultSystemApps;
    if (autoInject &&
        !_hotseat.any((h) => h.packageName == 'bodock.module.mod-pendock' || h.url == 'bodock://mod-pendock')) {
      _hotseat.add(
        LauncherItem(
          id: _nextId++,
          title: 'PenDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          screenId: 0,
          cellX: _hotseat.length,
          cellY: 0,
          rank: _hotseat.length,
          packageName: 'bodock.module.mod-pendock',
          url: 'bodock://mod-pendock',
          colorValue: 0xFF10B981,
        ),
      );
    }
    int maxId = _nextId;
    for (final it in [..._items, ..._hotseat]) {
      if (it.id >= maxId) maxId = it.id + 1;
      for (final f in it.folderItems) {
        if (f.id >= maxId) maxId = f.id + 1;
      }
    }
    _nextId = maxId;
    return state(backend);
  }

  EngineWorkspaceState state(EngineBackend backend) {
    return EngineWorkspaceState(
      countX: _countX,
      countY: _countY,
      cellWidth: _cellWidth,
      cellHeight: _cellHeight,
      screenOrder: List<int>.from(_screenOrder),
      items: List<LauncherItem>.from(_items),
      hotseatItems: List<LauncherItem>.from(_hotseat),
      backend: backend,
      hasVerticalHotseat: _hasVerticalHotseat,
      hotseatCount: _hotseatCount,
    );
  }

  Map<String, dynamic> handle(Map<String, dynamic> req, EngineBackend backend) {
    final method = req['method'] as String? ?? '';
    switch (method) {
      case 'initGrid':
        final nextCountX = (req['countX'] as num?)?.toInt() ?? _countX;
        final nextCountY = (req['countY'] as num?)?.toInt() ?? _countY;
        final nextHotseat = (req['hotseatCount'] as num?)?.toInt() ??
            (nextCountX > nextCountY ? 6 : (nextCountX >= 5 ? 5 : 4));
        final nextVertical = (req['hasVerticalHotseat'] as bool?) ?? false;
        _initGrid(
          countX: nextCountX,
          countY: nextCountY,
          cellWidth: (req['cellWidth'] as num?)?.toInt() ?? _cellWidth,
          cellHeight: (req['cellHeight'] as num?)?.toInt() ?? _cellHeight,
          hotseatCount: nextHotseat,
          hasVerticalHotseat: nextVertical,
        );
        break;
      case 'addItem':
        _addItem(req);
        break;
      case 'removeItem':
        final itemId = (req['itemId'] as num?)?.toInt() ?? -1;
        _removeItem(itemId);
        break;
      case 'renameFolder':
        final folderId = (req['folderId'] as num?)?.toInt() ?? -1;
        final title = ((req['title'] as String?) ?? '').trim();
        final fIdx = _items.indexWhere((i) => i.id == folderId);
        if (fIdx >= 0) {
          _items[fIdx] = _items[fIdx].copyWith(
            title: title.isEmpty ? 'Folder' : title,
          );
        } else {
          final hIdx = _hotseat.indexWhere((i) => i.id == folderId);
          if (hIdx >= 0) {
            _hotseat[hIdx] = _hotseat[hIdx].copyWith(
              title: title.isEmpty ? 'Folder' : title,
            );
          }
        }
        break;
      case 'resizeItem':
        _resizeItem(
          itemId: (req['itemId'] as num?)?.toInt() ?? -1,
          spanX: (req['spanX'] as num?)?.toInt() ?? 1,
          spanY: (req['spanY'] as num?)?.toInt() ?? 1,
        );
        break;
      case 'resizeItemBounds':
        _resizeItemBounds(
          itemId: (req['itemId'] as num?)?.toInt() ?? -1,
          cellX: (req['cellX'] as num?)?.toInt() ?? 0,
          cellY: (req['cellY'] as num?)?.toInt() ?? 0,
          spanX: (req['spanX'] as num?)?.toInt() ?? 1,
          spanY: (req['spanY'] as num?)?.toInt() ?? 1,
        );
        break;
      case 'dropOnItem':
        _dropOnItem(
          targetItemId: (req['targetItemId'] as num?)?.toInt() ?? -1,
          draggedItemId: (req['draggedItemId'] as num?)?.toInt() ?? -1,
          title: (req['title'] as String?) ?? 'Folder',
        );
        break;
      case 'createFolder':
        _createFolder(
          title: (req['title'] as String?) ?? 'Folder',
          targetItemId: (req['targetItemId'] as num?)?.toInt() ?? -1,
          draggedItemId: (req['draggedItemId'] as num?)?.toInt() ?? -1,
          screenId: (req['screenId'] as num?)?.toInt() ?? _screenOrder.first,
        );
        break;
      case 'addToFolder':
        _addToFolder(req);
        break;
      case 'addScreen':
        _screenOrder.add(_screenOrder.last + 1);
        break;
      case 'previewReorder':
        return _previewReorder(
          itemId: (req['itemId'] as num?)?.toInt() ?? -1,
          targetScreenId:
              (req['targetScreenId'] as num?)?.toInt() ?? _screenOrder.first,
          pixelX: (req['pixelX'] as num?)?.toInt() ?? 0,
          pixelY: (req['pixelY'] as num?)?.toInt() ?? 0,
        );
      case 'commitReorder':
        _commitReorder(
          itemId: (req['itemId'] as num?)?.toInt() ?? -1,
          targetScreenId:
              (req['targetScreenId'] as num?)?.toInt() ?? _screenOrder.first,
          pixelX: (req['pixelX'] as num?)?.toInt() ?? 0,
          pixelY: (req['pixelY'] as num?)?.toInt() ?? 0,
        );
        break;
      case 'sortLabels':
        final raw = req['labels'] as List<dynamic>? ?? const [];
        final sorted = raw.map((e) => e.toString()).toList()
          ..sort(_compareLabelsAosp);
        return {'ok': true, 'labels': sorted};
    }

    return {
      'ok': true,
      'countX': _countX,
      'countY': _countY,
      'cellWidth': _cellWidth,
      'cellHeight': _cellHeight,
      'hasVerticalHotseat': _hasVerticalHotseat,
      'hotseatCount': _hotseatCount,
      'screenOrder': _screenOrder,
      'items': _items.map((e) => e.toJson()).toList(),
      'hotseatItems': _hotseat.map((e) => e.toJson()).toList(),
    };
  }

  void _initGrid({
    required int countX,
    required int countY,
    required int cellWidth,
    required int cellHeight,
    required int hotseatCount,
    required bool hasVerticalHotseat,
  }) {
    _countX = math.max(2, countX);
    _countY = math.max(2, countY);
    _cellWidth = math.max(24, cellWidth);
    _cellHeight = math.max(24, cellHeight);
    _hasVerticalHotseat = hasVerticalHotseat;
    _hotseatCount = math.max(2, hotseatCount);

    final existing = List<LauncherItem>.from(_items);
    final pinned = existing.where((i) => i.isPinnedSmartspace).toList();
    final movable = existing.where((i) => !i.isPinnedSmartspace).toList();
    _items.clear();

    // Place pinned At a Glance / Smartspace first at (0, 0) spanning the top row(s).
    final smartspaceSpanY = _countY >= 9 ? 2 : 1;
    for (final item in pinned) {
      final screenId =
          _screenOrder.contains(item.screenId) ? item.screenId : _screenOrder.first;
      _items.add(item.copyWith(
        screenId: screenId,
        cellX: 0,
        cellY: 0,
        spanX: _countX,
        spanY: smartspaceSpanY,
        minSpanX: math.min(item.minSpanX, _countX),
        minSpanY: smartspaceSpanY,
      ));
    }

    // Reflow largest items first so multi-cell widgets don't fragment onto extra pages
    // when projecting across 15x9 <-> 9x15 orientations.
    movable.sort((a, b) => (b.spanX * b.spanY).compareTo(a.spanX * a.spanY));

    for (final item in movable) {
      final spanX = math.min(item.spanX, _countX);
      final spanY = math.min(item.spanY, _countY);
      final minSpanX = math.min(item.minSpanX, spanX);
      final minSpanY = math.min(item.minSpanY, spanY);
      final screenId =
          _screenOrder.contains(item.screenId) ? item.screenId : _screenOrder.first;

      if (_isRegionVacant(
        screenId: screenId,
        x: item.cellX,
        y: item.cellY,
        spanX: spanX,
        spanY: spanY,
      )) {
        _items.add(item.copyWith(
          screenId: screenId,
          spanX: spanX,
          spanY: spanY,
          minSpanX: minSpanX,
          minSpanY: minSpanY,
        ));
      } else {
        final spot = _findVacantSpot(screenId, spanX, spanY);
        _items.add(item.copyWith(
          screenId: spot.screenId,
          cellX: spot.cellX,
          cellY: spot.cellY,
          spanX: spanX,
          spanY: spanY,
          minSpanX: minSpanX,
          minSpanY: minSpanY,
        ));
      }
    }

    // Re-organize folders for updated DeviceProfile folder limits.
    for (var i = 0; i < _items.length; i++) {
      if (_items[i].isFolder) {
        _items[i] = _organizeFolder(_items[i]);
      }
    }

    _syncHotseatCount(_hotseatCount, _hasVerticalHotseat);
  }

  /// Mirrors AOSP Hotseat slot sizing (`4x4`/`4x5`: 4 icons, `5x5`: 5 icons, `6x5`: 6 icons)
  /// and verbatim `CellPosMapper(hasVerticalHotseat, numHotseat).mapPresenterToModel(...)`:
  /// - Horizontal: `cellX = rank, cellY = 0, screenId = rank`
  /// - Vertical: `cellX = 0, cellY = numHotseat - rank - 1, screenId = numHotseat - cellY - 1 == rank`
  ///   (rank 0 at bottom, rank numHotseat-1 at top).
  void _syncHotseatCount(int targetHotseatCount, bool hasVerticalHotseat) {
    // Preserve all user hotseat items non-destructively when rotating 15x9 <-> 9x15.
    _hotseatCount = math.max(targetHotseatCount, _hotseat.length);

    final numHotseat = _hotseat.length;
    for (var rank = 0; rank < numHotseat; rank++) {
      final presenterX = hasVerticalHotseat ? 0 : rank;
      final presenterY = hasVerticalHotseat ? (numHotseat - rank - 1) : 0;
      final mappedScreenId =
          hasVerticalHotseat ? (numHotseat - presenterY - 1) : presenterX;
      _hotseat[rank] = _hotseat[rank].copyWith(
        cellX: presenterX,
        cellY: presenterY,
        screenId: mappedScreenId,
        rank: mappedScreenId,
      );
    }
  }


  void _addItem(Map<String, dynamic> req) {
    final container =
        (req['container'] as num?)?.toInt() ?? AospFavorites.containerDesktop;
    if (container == AospFavorites.containerHotseat) {
      final requestedRank = (req['rank'] as num?)?.toInt() ?? -1;
      final usedRanks = _hotseat.map((e) => e.rank).toSet();
      var targetRank = requestedRank >= 0 ? requestedRank : 0;
      if (requestedRank < 0) {
        while (usedRanks.contains(targetRank)) {
          targetRank++;
        }
      }
      final newHotseatItem = LauncherItem(
        id: _nextId++,
        title: (req['title'] as String?) ?? 'Untitled',
        itemType: (req['itemType'] as num?)?.toInt() ??
            AospFavorites.itemTypeApplication,
        container: AospFavorites.containerHotseat,
        screenId: targetRank,
        cellX: _hasVerticalHotseat ? 0 : targetRank,
        cellY: 0,
        spanX: 1,
        spanY: 1,
        rank: targetRank,
        packageName: req['packageName'] as String?,
        url: req['url'] as String?,
        iconBase64: req['iconBase64'] as String?,
        colorValue: (req['colorValue'] as num?)?.toInt() ?? 0xFF4285F4,
      );
      _hotseat.add(newHotseatItem);
      _hotseat.sort((a, b) => a.rank.compareTo(b.rank));
      _syncHotseatCount(
        math.max(_hotseatCount, _hotseat.length),
        _hasVerticalHotseat,
      );
      return;
    }

    final requestedScreen =
        (req['screenId'] as num?)?.toInt() ?? _screenOrder.first;
    final targetScreen = _screenOrder.contains(requestedScreen)
        ? requestedScreen
        : _screenOrder.first;
    final resolvedItemType = (req['itemType'] as num?)?.toInt() ??
        AospFavorites.itemTypeDeepShortcut;
    final isWidgetItem =
        resolvedItemType == AospFavorites.itemTypeAppWidget ||
            resolvedItemType == AospFavorites.itemTypeCustomAppWidget;
    final rawSpanX = (req['spanX'] as num?)?.toInt() ?? 1;
    final rawSpanY = (req['spanY'] as num?)?.toInt() ?? 1;
    final promoteIconTo2x2 =
        _isFineGrid && !isWidgetItem && rawSpanX == 1 && rawSpanY == 1;
    final spanX = (promoteIconTo2x2 ? 2 : rawSpanX).clamp(1, _countX);
    final spanY = (promoteIconTo2x2 ? 2 : rawSpanY).clamp(1, _countY);
    final minSpanX = ((req['minSpanX'] as num?)?.toInt() ?? 1).clamp(1, spanX);
    final minSpanY = ((req['minSpanY'] as num?)?.toInt() ?? 1).clamp(1, spanY);
    final prefX = (req['cellX'] as num?)?.toInt() ?? -1;
    final prefY = (req['cellY'] as num?)?.toInt() ?? -1;

    final newItem = LauncherItem(
      id: _nextId++,
      title: (req['title'] as String?) ?? 'Untitled',
      itemType: resolvedItemType,
      screenId: targetScreen,
      spanX: spanX,
      spanY: spanY,
      minSpanX: minSpanX,
      minSpanY: minSpanY,
      packageName: req['packageName'] as String?,
      url: req['url'] as String?,
      iconBase64: req['iconBase64'] as String?,
      colorValue: (req['colorValue'] as num?)?.toInt() ?? 0xFF4285F4,
    );

    if (prefX >= 0 && prefY >= 0) {
      final cx = prefX.clamp(0, _countX - spanX);
      final cy = prefY.clamp(0, _countY - spanY);
      if (_isRegionVacant(
        screenId: targetScreen,
        x: cx,
        y: cy,
        spanX: spanX,
        spanY: spanY,
      )) {
        _items.add(newItem.copyWith(cellX: cx, cellY: cy));
        return;
      }
      // Push occupying items aside cleanly on targetScreen
      final solution = _solvePushAside(
        draggedItem: newItem,
        targetScreenId: targetScreen,
        targetX: cx,
        targetY: cy,
        targetSpanX: spanX,
        targetSpanY: spanY,
        originX: -1,
        originY: -1,
      );
      if (solution != null) {
        _applyPlacementMap(targetScreen, solution);
        _items.add(newItem.copyWith(screenId: targetScreen, cellX: cx, cellY: cy));
        return;
      }
    }

    final spot = _findVacantSpot(targetScreen, spanX, spanY);
    _items.add(newItem.copyWith(
      screenId: spot.screenId,
      cellX: spot.cellX,
      cellY: spot.cellY,
    ));
  }

  void _removeItem(int itemId) {
    _items.removeWhere((item) => item.id == itemId);
    _hotseat.removeWhere((item) => item.id == itemId);
    for (var i = 0; i < _items.length; i++) {
      final item = _items[i];
      if (item.folderItems.any((c) => c.id == itemId)) {
        final remaining =
            item.folderItems.where((c) => c.id != itemId).toList();
        _items[i] = _organizeFolder(item.copyWith(folderItems: remaining));
      }
    }
    for (var i = 0; i < _hotseat.length; i++) {
      final item = _hotseat[i];
      if (item.folderItems.any((c) => c.id == itemId)) {
        final remaining =
            item.folderItems.where((c) => c.id != itemId).toList();
        _hotseat[i] = _organizeFolder(item.copyWith(folderItems: remaining));
      }
    }
  }

  void _resizeItem({
    required int itemId,
    required int spanX,
    required int spanY,
  }) {
    final idx = _items.indexWhere((i) => i.id == itemId);
    if (idx < 0) return;
    final current = _items[idx];
    if (current.isPinnedSmartspace) return;
    final clampedX = spanX.clamp(1, _countX);
    final clampedY = spanY.clamp(1, _countY);
    final safeX = current.cellX.clamp(0, _countX - clampedX);
    final safeY = current.cellY.clamp(0, _countY - clampedY);

    final solution = _solvePushAside(
      draggedItem: current,
      targetScreenId: current.screenId,
      targetX: safeX,
      targetY: safeY,
      targetSpanX: clampedX,
      targetSpanY: clampedY,
      originX: current.cellX,
      originY: current.cellY,
    );
    if (solution != null) {
      _applyPlacementMap(current.screenId, solution);
      final updatedIdx = _items.indexWhere((i) => i.id == itemId);
      if (updatedIdx >= 0) {
        _items[updatedIdx] = _items[updatedIdx].copyWith(
          cellX: safeX,
          cellY: safeY,
          spanX: clampedX,
          spanY: clampedY,
        );
      }
    }
  }

  void _resizeItemBounds({
    required int itemId,
    required int cellX,
    required int cellY,
    required int spanX,
    required int spanY,
  }) {
    final idx = _items.indexWhere((i) => i.id == itemId);
    if (idx < 0) return;
    final current = _items[idx];
    if (current.isPinnedSmartspace) return;
    final clampedX = spanX.clamp(1, _countX);
    final clampedY = spanY.clamp(1, _countY);
    final safeX = cellX.clamp(0, _countX - clampedX);
    final safeY = cellY.clamp(0, _countY - clampedY);

    final solution = _solvePushAside(
      draggedItem: current,
      targetScreenId: current.screenId,
      targetX: safeX,
      targetY: safeY,
      targetSpanX: clampedX,
      targetSpanY: clampedY,
      originX: current.cellX,
      originY: current.cellY,
    );
    if (solution != null) {
      _applyPlacementMap(current.screenId, solution);
      final updatedIdx = _items.indexWhere((i) => i.id == itemId);
      if (updatedIdx >= 0) {
        _items[updatedIdx] = _items[updatedIdx].copyWith(
          cellX: safeX,
          cellY: safeY,
          spanX: clampedX,
          spanY: clampedY,
        );
      }
    }
  }

  LauncherItem? _findTopLevelItem(int id) {
    for (final i in _items) {
      if (i.id == id) return i;
    }
    for (final h in _hotseat) {
      if (h.id == id) return h;
    }
    return null;
  }

  void _detachTopLevelOrChild(int itemId) {
    _items.removeWhere((i) => i.id == itemId);
    _hotseat.removeWhere((i) => i.id == itemId);
    for (var i = 0; i < _items.length; i++) {
      final f = _items[i];
      if (f.folderItems.any((c) => c.id == itemId)) {
        final remaining = f.folderItems.where((c) => c.id != itemId).toList();
        _items[i] = _organizeFolder(f.copyWith(folderItems: remaining));
      }
    }
  }

  void _dropOnItem({
    required int targetItemId,
    required int draggedItemId,
    required String title,
  }) {
    if (targetItemId < 0 || draggedItemId < 0 || targetItemId == draggedItemId) {
      return;
    }
    final target = _findTopLevelItem(targetItemId);
    final dragged = _findTopLevelItem(draggedItemId);
    if (target == null || dragged == null) return;
    if (target.isWidget || dragged.isWidget || dragged.isFolder) return;

    if (target.isFolder) {
      _addExistingItemToFolder(target.id, dragged);
    } else {
      _createFolder(
        title: title,
        targetItemId: targetItemId,
        draggedItemId: draggedItemId,
        screenId: target.screenId,
      );
    }
  }

  void _createFolder({
    required String title,
    required int targetItemId,
    required int draggedItemId,
    required int screenId,
  }) {
    final cleanTitle = title.trim().isEmpty ? 'Folder' : title.trim();
    if (targetItemId >= 0 && draggedItemId >= 0 && targetItemId != draggedItemId) {
      final target = _findTopLevelItem(targetItemId);
      final dragged = _findTopLevelItem(draggedItemId);
      if (target == null || dragged == null) return;
      if (target.isWidget || dragged.isWidget || dragged.isFolder) return;
      if (target.isFolder) {
        _addExistingItemToFolder(target.id, dragged);
        return;
      }

      _detachTopLevelOrChild(target.id);
      _detachTopLevelOrChild(dragged.id);

      final folderId = _nextId++;
      final folder = _organizeFolder(LauncherItem(
        id: folderId,
        title: cleanTitle,
        itemType: AospFavorites.itemTypeFolder,
        container: target.container,
        screenId: target.screenId,
        cellX: target.cellX,
        cellY: target.cellY,
        spanX: target.spanX,
        spanY: target.spanY,
        rank: target.rank,
        colorValue: target.colorValue,
        folderItems: [
          target.copyWith(container: folderId, screenId: 0),
          dragged.copyWith(container: folderId, screenId: 0),
        ],
      ));

      if (target.container == AospFavorites.containerHotseat) {
        _hotseat.add(folder);
      } else {
        _items.add(folder);
      }
      return;
    }

    final defaultSpan = _isFineGrid ? 2 : 1;
    final spot = _findVacantSpot(screenId, defaultSpan, defaultSpan);
    _items.add(LauncherItem(
      id: _nextId++,
      title: cleanTitle,
      itemType: AospFavorites.itemTypeFolder,
      screenId: spot.screenId,
      cellX: spot.cellX,
      cellY: spot.cellY,
      spanX: defaultSpan,
      spanY: defaultSpan,
      colorValue: 0xFF6366F1,
    ));
  }

  void _addExistingItemToFolder(int folderId, LauncherItem dragged) {
    _detachTopLevelOrChild(dragged.id);
    final child = dragged.copyWith(container: folderId, screenId: 0);
    final idx = _items.indexWhere((i) => i.id == folderId && i.isFolder);
    if (idx >= 0) {
      final updated = [..._items[idx].folderItems, child];
      _items[idx] = _organizeFolder(_items[idx].copyWith(folderItems: updated));
      return;
    }
    final hIdx = _hotseat.indexWhere((i) => i.id == folderId && i.isFolder);
    if (hIdx >= 0) {
      final updated = [..._hotseat[hIdx].folderItems, child];
      _hotseat[hIdx] =
          _organizeFolder(_hotseat[hIdx].copyWith(folderItems: updated));
    }
  }

  void _addToFolder(Map<String, dynamic> req) {
    final folderId = (req['folderId'] as num?)?.toInt() ?? -1;
    final existingId = (req['itemId'] as num?)?.toInt() ?? -1;
    if (existingId >= 0) {
      final existing = _findTopLevelItem(existingId);
      if (existing != null && !existing.isFolder && !existing.isWidget) {
        _addExistingItemToFolder(folderId, existing);
      }
      return;
    }
    final newChild = LauncherItem(
      id: _nextId++,
      title: (req['title'] as String?) ?? 'Shortcut',
      itemType: (req['itemType'] as num?)?.toInt() ??
          AospFavorites.itemTypeApplication,
      container: folderId,
      packageName: req['packageName'] as String?,
      url: req['url'] as String?,
      iconBase64: req['iconBase64'] as String?,
      colorValue: (req['colorValue'] as num?)?.toInt() ?? 0xFF1A73E8,
    );
    final idx = _items.indexWhere((i) => i.id == folderId && i.isFolder);
    if (idx >= 0) {
      final updated = [..._items[idx].folderItems, newChild];
      _items[idx] = _organizeFolder(_items[idx].copyWith(folderItems: updated));
    }
  }

  /// Exact port of AOSP `FolderGridOrganizer.calculateGridSize(int count)`
  /// respecting `device_profiles.xml` folder limits (`4x4`/`4x5`->4x3, `5x5`->4x4, `6x5`->3x3).
  ({int countX, int countY}) _calculateFolderGridSize(int count) {
    final isCompact6x5 = _countX == 6 && _countY == 5;
    final maxCountX = isCompact6x5 ? 3 : 4;
    final maxCountY = isCompact6x5 ? 3 : ((_countX >= 5 || _countY >= 9) ? 4 : 3);
    final maxItemsPerPage = maxCountX * maxCountY;

    if (count <= 0) {
      return (countX: 2, countY: 2);
    }

    int gridCountX = 0;
    int gridCountY = 0;
    bool done;

    if (count >= maxItemsPerPage) {
      gridCountX = maxCountX;
      gridCountY = maxCountY;
      done = true;
    } else {
      done = false;
    }

    while (!done) {
      final oldCountX = gridCountX;
      final oldCountY = gridCountY;
      if (gridCountX * gridCountY < count) {
        if ((gridCountX <= gridCountY || gridCountY == maxCountY) &&
            gridCountX < maxCountX) {
          gridCountX++;
        } else if (gridCountY < maxCountY) {
          gridCountY++;
        }
        if (gridCountY == 0) gridCountY++;
      } else if ((gridCountY - 1) * gridCountX >= count &&
          gridCountY >= gridCountX) {
        gridCountY = math.max(0, gridCountY - 1);
      } else if ((gridCountX - 1) * gridCountY >= count) {
        gridCountX = math.max(0, gridCountX - 1);
      }
      done = gridCountX == oldCountX && gridCountY == oldCountY;
    }

    return (countX: math.max(1, gridCountX), countY: math.max(1, gridCountY));
  }

  LauncherItem _organizeFolder(LauncherItem folder) {
    final count = folder.folderItems.length;
    final dims = _calculateFolderGridSize(count);
    final cx = dims.countX;
    final cy = dims.countY;
    final isCompact6x5 = _countX == 6 && _countY == 5;
    final maxFolderCols = isCompact6x5 ? 3 : 4;
    final maxFolderRows =
        isCompact6x5 ? 3 : ((_countX >= 5 || _countY >= 9) ? 4 : 3);
    final maxPerPage = maxFolderCols * maxFolderRows;
    final organized = <LauncherItem>[];
    for (var i = 0; i < count; i++) {
      final pagePos = i % maxPerPage;
      organized.add(folder.folderItems[i].copyWith(
        container: folder.id,
        rank: i,
        cellX: pagePos % cx,
        cellY: pagePos ~/ cx,
      ));
    }
    return folder.copyWith(
      folderItems: organized,
      previewItemIds: organized.take(4).map((e) => e.id).toList(),
      folderCountX: cx,
      folderCountY: cy,
    );
  }

  ({int cellX, int cellY}) _pixelToCell(
    int pixelX,
    int pixelY,
    int spanX,
    int spanY,
  ) {
    const borderSpace = 8;
    final cellStep = _cellWidth + borderSpace;
    final rowStep = _cellHeight + borderSpace;
    final adjX = pixelX - ((cellStep * (spanX - 1)) / 2).round();
    final adjY = pixelY - ((rowStep * (spanY - 1)) / 2).round();
    final cx = (adjX ~/ cellStep).clamp(0, _countX - spanX);
    final cy = (adjY ~/ rowStep).clamp(0, _countY - spanY);
    return (cellX: cx, cellY: cy);
  }

  ({
    int targetX,
    int targetY,
    Map<int, ({int cellX, int cellY, int spanX, int spanY})> displaced,
  })? _computeReorderSolution({
    required LauncherItem item,
    required int targetScreenId,
    required int pixelX,
    required int pixelY,
  }) {
    if (item.isPinnedSmartspace || !_screenOrder.contains(targetScreenId)) {
      return null;
    }
    final cell = _pixelToCell(pixelX, pixelY, item.spanX, item.spanY);
    final sameScreen = item.container == AospFavorites.containerDesktop &&
        item.screenId == targetScreenId;
    final displaced = _solvePushAside(
      draggedItem: item,
      targetScreenId: targetScreenId,
      targetX: cell.cellX,
      targetY: cell.cellY,
      targetSpanX: item.spanX,
      targetSpanY: item.spanY,
      originX: sameScreen ? item.cellX : -1,
      originY: sameScreen ? item.cellY : -1,
    );
    if (displaced != null) {
      return (targetX: cell.cellX, targetY: cell.cellY, displaced: displaced);
    }

    // Mirror AOSP ReorderAlgorithm.closestEmptySpaceReorder:
    // find the nearest vacant footprint without displacing any pinned/stationary item.
    int? bestX;
    int? bestY;
    double bestDist = double.infinity;
    for (var y = 0; y <= _countY - item.spanY; y++) {
      for (var x = 0; x <= _countX - item.spanX; x++) {
        if (!_isRegionVacant(
          screenId: targetScreenId,
          x: x,
          y: y,
          spanX: item.spanX,
          spanY: item.spanY,
          ignoreItemId: item.id,
        )) {
          continue;
        }
        final dx = (x - cell.cellX).toDouble();
        final dy = (y - cell.cellY).toDouble();
        final dist = math.sqrt(dx * dx + dy * dy);
        if (dist < bestDist) {
          bestDist = dist;
          bestX = x;
          bestY = y;
        }
      }
    }
    if (bestX == null || bestY == null) {
      return null;
    }
    final stationary = <int, ({int cellX, int cellY, int spanX, int spanY})>{
      for (final other in _items)
        if (other.screenId == targetScreenId && other.id != item.id)
          other.id: (
            cellX: other.cellX,
            cellY: other.cellY,
            spanX: other.spanX,
            spanY: other.spanY,
          ),
    };
    return (targetX: bestX, targetY: bestY, displaced: stationary);
  }

  Map<String, dynamic> _previewReorder({
    required int itemId,
    required int targetScreenId,
    required int pixelX,
    required int pixelY,
  }) {
    final item = _findTopLevelItem(itemId);
    if (item == null) {
      return {'ok': true, 'isSolution': false};
    }
    final solution = _computeReorderSolution(
      item: item,
      targetScreenId: targetScreenId,
      pixelX: pixelX,
      pixelY: pixelY,
    );
    if (solution == null) {
      return {'ok': true, 'isSolution': false};
    }

    final placements = <Map<String, dynamic>>[
      for (final entry in solution.displaced.entries)
        {
          'id': entry.key,
          'cellX': entry.value.cellX,
          'cellY': entry.value.cellY,
          'spanX': entry.value.spanX,
          'spanY': entry.value.spanY,
        },
      {
        'id': item.id,
        'cellX': solution.targetX,
        'cellY': solution.targetY,
        'spanX': item.spanX,
        'spanY': item.spanY,
      },
    ];
    return {
      'ok': true,
      'isSolution': true,
      'targetCellX': solution.targetX,
      'targetCellY': solution.targetY,
      'targetSpanX': item.spanX,
      'targetSpanY': item.spanY,
      'placements': placements,
    };
  }

  void _commitReorder({
    required int itemId,
    required int targetScreenId,
    required int pixelX,
    required int pixelY,
  }) {
    final item = _findTopLevelItem(itemId);
    if (item == null) {
      return;
    }
    final solution = _computeReorderSolution(
      item: item,
      targetScreenId: targetScreenId,
      pixelX: pixelX,
      pixelY: pixelY,
    );
    if (solution == null) {
      return;
    }

    _applyPlacementMap(targetScreenId, solution.displaced);

    if (item.container == AospFavorites.containerHotseat) {
      _hotseat.removeWhere((h) => h.id == item.id);
      _items.add(item.copyWith(
        container: AospFavorites.containerDesktop,
        screenId: targetScreenId,
        cellX: solution.targetX,
        cellY: solution.targetY,
      ));
    } else {
      final idx = _items.indexWhere((i) => i.id == item.id);
      if (idx >= 0) {
        _items[idx] = _items[idx].copyWith(
          screenId: targetScreenId,
          cellX: solution.targetX,
          cellY: solution.targetY,
        );
      }
    }
  }

  /// Computes a collision-free placement map for all stationary items on
  /// [targetScreenId] when [draggedItem] occupies `(targetX, targetY, targetSpanX, targetSpanY)`.
  /// Mirrors AOSP `ReorderAlgorithm` by refusing to move `canReorder == false`
  /// pinned Smartspace items and pushing movable overlapping items to nearest vacant cells.
  Map<int, ({int cellX, int cellY, int spanX, int spanY})>? _solvePushAside({
    required LauncherItem draggedItem,
    required int targetScreenId,
    required int targetX,
    required int targetY,
    required int targetSpanX,
    required int targetSpanY,
    required int originX,
    required int originY,
  }) {
    final others = _items
        .where((i) => i.screenId == targetScreenId && i.id != draggedItem.id)
        .toList();

    final grid = List.generate(_countX, (_) => List.filled(_countY, false));

    void mark(int x, int y, int sx, int sy, bool v) {
      for (var ix = x; ix < x + sx && ix < _countX; ix++) {
        for (var iy = y; iy < y + sy && iy < _countY; iy++) {
          if (ix >= 0 && iy >= 0) {
            grid[ix][iy] = v;
          }
        }
      }
    }

    bool vacant(int x, int y, int sx, int sy) {
      if (x < 0 || y < 0 || x + sx > _countX || y + sy > _countY) {
        return false;
      }
      for (var ix = x; ix < x + sx; ix++) {
        for (var iy = y; iy < y + sy; iy++) {
          if (grid[ix][iy]) return false;
        }
      }
      return true;
    }

    // Reserve dragged item's target footprint.
    mark(targetX, targetY, targetSpanX, targetSpanY, true);

    final overlapping = <LauncherItem>[];
    final placements = <int, ({int cellX, int cellY, int spanX, int spanY})>{};

    for (final other in others) {
      final hitsTarget = targetX < other.cellX + other.spanX &&
          targetX + targetSpanX > other.cellX &&
          targetY < other.cellY + other.spanY &&
          targetY + targetSpanY > other.cellY;
      if (hitsTarget) {
        if (other.isPinnedSmartspace) {
          // Mirrors AOSP ReorderAlgorithm: if (!lp.canReorder) return false;
          return null;
        }
        overlapping.add(other);
      } else {
        mark(other.cellX, other.cellY, other.spanX, other.spanY, true);
        placements[other.id] = (
          cellX: other.cellX,
          cellY: other.cellY,
          spanX: other.spanX,
          spanY: other.spanY,
        );
      }
    }

    // Place larger overlapping items first so multi-cell widgets find space reliably.
    overlapping.sort(
      (a, b) => (b.spanX * b.spanY).compareTo(a.spanX * a.spanY),
    );

    for (final item in overlapping) {
      // If a single 1x1 icon was displaced by another icon from (originX, originY),
      // prefer swapping into origin if vacant.
      if (originX >= 0 &&
          originY >= 0 &&
          overlapping.length == 1 &&
          vacant(originX, originY, item.spanX, item.spanY)) {
        mark(originX, originY, item.spanX, item.spanY, true);
        placements[item.id] = (
          cellX: originX,
          cellY: originY,
          spanX: item.spanX,
          spanY: item.spanY,
        );
        continue;
      }

      int? bestX;
      int? bestY;
      double bestDist = double.infinity;

      for (var y = 0; y <= _countY - item.spanY; y++) {
        for (var x = 0; x <= _countX - item.spanX; x++) {
          if (!vacant(x, y, item.spanX, item.spanY)) continue;
          final dx = (x - item.cellX).toDouble();
          final dy = (y - item.cellY).toDouble();
          final dist = math.sqrt(dx * dx + dy * dy);
          if (dist < bestDist) {
            bestDist = dist;
            bestX = x;
            bestY = y;
          }
        }
      }

      if (bestX == null || bestY == null) {
        return null;
      }
      mark(bestX, bestY, item.spanX, item.spanY, true);
      placements[item.id] = (
        cellX: bestX,
        cellY: bestY,
        spanX: item.spanX,
        spanY: item.spanY,
      );
    }

    return placements;
  }

  void _applyPlacementMap(
    int screenId,
    Map<int, ({int cellX, int cellY, int spanX, int spanY})> placements,
  ) {
    for (var i = 0; i < _items.length; i++) {
      final p = placements[_items[i].id];
      if (p != null) {
        _items[i] = _items[i].copyWith(
          screenId: screenId,
          cellX: p.cellX,
          cellY: p.cellY,
          spanX: p.spanX,
          spanY: p.spanY,
        );
      }
    }
  }

  bool _isRegionVacant({
    required int screenId,
    required int x,
    required int y,
    required int spanX,
    required int spanY,
    int? ignoreItemId,
  }) {
    if (x < 0 || y < 0 || x + spanX > _countX || y + spanY > _countY) {
      return false;
    }
    for (final item in _items) {
      if (item.screenId != screenId || item.id == ignoreItemId) continue;
      final overlaps = x < item.cellX + item.spanX &&
          x + spanX > item.cellX &&
          y < item.cellY + item.spanY &&
          y + spanY > item.cellY;
      if (overlaps) return false;
    }
    return true;
  }

  ({int screenId, int cellX, int cellY}) _findVacantSpot(
    int preferredScreen,
    int spanX,
    int spanY,
  ) {
    for (final sid in [
      preferredScreen,
      ..._screenOrder.where((s) => s != preferredScreen),
    ]) {
      for (var y = 0; y <= _countY - spanY; y++) {
        for (var x = 0; x <= _countX - spanX; x++) {
          if (_isRegionVacant(
            screenId: sid,
            x: x,
            y: y,
            spanX: spanX,
            spanY: spanY,
          )) {
            return (screenId: sid, cellX: x, cellY: y);
          }
        }
      }
    }
    final nextScreen = _screenOrder.last + 1;
    _screenOrder.add(nextScreen);
    return (screenId: nextScreen, cellX: 0, cellY: 0);
  }

  /// Mirrors AOSP `LabelComparator`: letters/digits sort before symbols.
  static int _compareLabelsAosp(String a, String b) {
    final aIsAlnum = a.isNotEmpty && _isLetterOrDigit(a.codeUnitAt(0));
    final bIsAlnum = b.isNotEmpty && _isLetterOrDigit(b.codeUnitAt(0));
    if (aIsAlnum && !bIsAlnum) return -1;
    if (!aIsAlnum && bIsAlnum) return 1;
    final cmp = a.toLowerCase().compareTo(b.toLowerCase());
    return cmp != 0 ? cmp : a.compareTo(b);
  }

  static bool _isLetterOrDigit(int codeUnit) {
    return (codeUnit >= 0x30 && codeUnit <= 0x39) || // 0-9
        (codeUnit >= 0x41 && codeUnit <= 0x5A) || // A-Z
        (codeUnit >= 0x61 && codeUnit <= 0x7A) || // a-z
        codeUnit > 0x7F; // non-ASCII linguistic characters (Hangul, CJK, etc.)
  }
}
