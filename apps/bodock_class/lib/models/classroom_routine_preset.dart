import 'dart:math' as math;

import 'package:bodock_kernel/bodock_kernel.dart';

import 'launcher_item.dart';

/// A single widget or app shortcut specification inside a [ClassroomRoutinePreset].
class PresetItemSpec {
  const PresetItemSpec({
    required this.title,
    required this.itemType,
    this.container = AospFavorites.containerDesktop,
    this.screenId = 0,
    this.cellX = 0,
    this.cellY = 0,
    this.spanX = 1,
    this.spanY = 1,
    this.minSpanX = 1,
    this.minSpanY = 1,
    this.rank = 0,
    this.packageName,
    this.url,
    this.iconBase64,
    this.colorValue = 0xFF4285F4,
    this.requiredModuleId,
    this.teacherOnly = false,
    this.folderItems = const <PresetItemSpec>[],
  });

  final String title;
  final int itemType;
  final int container;
  final int screenId;
  final int cellX;
  final int cellY;
  final int spanX;
  final int spanY;
  final int minSpanX;
  final int minSpanY;
  final int rank;
  final String? packageName;
  final String? url;
  final String? iconBase64;
  final int colorValue;

  /// Canonical Bodock module ID required for this item (e.g. `'clock'`,
  /// `'timetable'`, `'meal'`, `'pendock'`, `'pomodoro-timer'`).
  /// When non-null, uninstalled modules are skipped cleanly on apply.
  final String? requiredModuleId;

  /// When true, only included in teacher mode.
  final bool teacherOnly;

  final List<PresetItemSpec> folderItems;

  factory PresetItemSpec.fromLauncherItem(LauncherItem item) {
    return PresetItemSpec(
      title: item.title,
      itemType: item.itemType,
      container: item.container,
      screenId: item.screenId,
      cellX: item.cellX,
      cellY: item.cellY,
      spanX: item.spanX,
      spanY: item.spanY,
      minSpanX: item.minSpanX,
      minSpanY: item.minSpanY,
      rank: item.rank,
      packageName: item.packageName,
      url: item.url,
      iconBase64: item.iconBase64,
      colorValue: item.colorValue,
      requiredModuleId: inferRequiredModuleId(
        packageName: item.packageName,
        url: item.url,
      ),
      folderItems: item.folderItems
          .map(PresetItemSpec.fromLauncherItem)
          .toList(growable: false),
    );
  }

  /// Infers a canonical module ID from a launcher item's `url` or `packageName`.
  static String? inferRequiredModuleId({String? packageName, String? url}) {
    final u = (url ?? '').trim().toLowerCase();
    if (u.startsWith('bodock://')) {
      final raw = u.substring('bodock://'.length).split('?').first;
      return normalizePresetModuleId(raw);
    }
    if (u.startsWith('widget://bodock_mod/')) {
      final raw = u.substring('widget://bodock_mod/'.length).split('?').first;
      return normalizePresetModuleId(raw);
    }
    if (u.startsWith('widget://bodock_')) {
      final kind = u.substring('widget://'.length).split('?').first;
      return switch (kind) {
        'bodock_big_clock' || 'bodock_remaining_time' => 'clock',
        'bodock_daily_timetable' ||
        'bodock_timetable_today' ||
        'bodock_current_class' =>
          'timetable',
        'bodock_meal_today' ||
        'bodock_meal_daily' ||
        'bodock_meal_tomorrow' =>
          'meal',
        'bodock_pendock_shortcut' => 'pendock',
        'bodock_cloud_storage' => 'cloud',
        'bodock_random_picker' => 'random',
        'bodock_assessment_list' => 'assessment',
        'bodock_teacher_mealcall' => 'meal-call',
        'bodock_teacher_msg' => 'class-msg',
        'bodock_teacher_timetable' => 'teacher-hub',
        'bodock_teacher_otp' => 'otp-passkey',
        _ => null,
      };
    }
    final pkg = (packageName ?? '').trim().toLowerCase();
    if (pkg.startsWith('bodock.module.')) {
      return normalizePresetModuleId(pkg.substring('bodock.module.'.length));
    }
    return null;
  }

  /// Normalizes any Bodock module ID (`mod-meal`, `eatdock`, `meal`, etc.)
  /// to a single canonical identifier matching [BodockStoreCuration.normalizeId].
  static String normalizePresetModuleId(String rawId) =>
      BodockStoreCuration.normalizeId(rawId);

  static const int maxFolderDepth = 4;
  static const int maxFolderItemsCount = 50;
  static const int maxGridDimension = 32;

  static int _safeInt(dynamic v, int fallback, {int? min, int? max}) {
    if (v is! num || !v.isFinite) return fallback;
    var result = v.toInt();
    if (min != null && result < min) result = min;
    if (max != null && result > max) result = max;
    return result;
  }

  static String? _safeNullableString(dynamic v) => v is String ? v : null;

  static String _safeString(dynamic v, [String fallback = '']) =>
      v is String ? v : fallback;

  static bool _safeBool(dynamic v, [bool fallback = false]) =>
      v is bool ? v : fallback;

  factory PresetItemSpec.fromJson(Map<String, dynamic> json, {int depth = 0}) {
    final rawChildren = json['folderItems'] is List<dynamic>
        ? (json['folderItems'] as List<dynamic>)
        : const <dynamic>[];
    final parsedFolderItems = depth >= maxFolderDepth
        ? const <PresetItemSpec>[]
        : rawChildren
            .whereType<Map>()
            .take(maxFolderItemsCount)
            .map(
              (e) => PresetItemSpec.fromJson(
                Map<String, dynamic>.from(e),
                depth: depth + 1,
              ),
            )
            .toList(growable: false);
    return PresetItemSpec(
      title: _safeString(json['title']),
      itemType: _safeInt(json['itemType'], AospFavorites.itemTypeDeepShortcut),
      container: _safeInt(json['container'], AospFavorites.containerDesktop),
      screenId: _safeInt(json['screenId'], 0, min: 0, max: 99),
      cellX: _safeInt(json['cellX'], 0, min: 0, max: maxGridDimension),
      cellY: _safeInt(json['cellY'], 0, min: 0, max: maxGridDimension),
      spanX: _safeInt(json['spanX'], 1, min: 1, max: maxGridDimension),
      spanY: _safeInt(json['spanY'], 1, min: 1, max: maxGridDimension),
      minSpanX: _safeInt(json['minSpanX'], 1, min: 1, max: maxGridDimension),
      minSpanY: _safeInt(json['minSpanY'], 1, min: 1, max: maxGridDimension),
      rank: _safeInt(json['rank'], 0, min: 0, max: 999),
      packageName: _safeNullableString(json['packageName']),
      url: _safeNullableString(json['url']),
      iconBase64: _safeNullableString(json['iconBase64']),
      colorValue: _safeInt(json['colorValue'], 0xFF4285F4),
      requiredModuleId: _safeNullableString(json['requiredModuleId']),
      teacherOnly: _safeBool(json['teacherOnly']),
      folderItems: parsedFolderItems,
    );
  }

  Map<String, dynamic> toJson({
    int id = -1,
    int? overrideScreenId,
    int? overrideCellX,
    int? overrideCellY,
    int? overrideSpanX,
    int? overrideSpanY,
    int? overrideRank,
  }) =>
      <String, dynamic>{
        'id': id,
        'title': title,
        'itemType': itemType,
        'container': container,
        'screenId': overrideScreenId ?? screenId,
        'cellX': overrideCellX ?? cellX,
        'cellY': overrideCellY ?? cellY,
        'spanX': overrideSpanX ?? spanX,
        'spanY': overrideSpanY ?? spanY,
        'minSpanX': minSpanX,
        'minSpanY': minSpanY,
        'rank': overrideRank ?? rank,
        if (packageName != null) 'packageName': packageName,
        if (url != null) 'url': url,
        if (iconBase64 != null) 'iconBase64': iconBase64,
        'colorValue': colorValue,
        if (requiredModuleId != null) 'requiredModuleId': requiredModuleId,
        if (teacherOnly) 'teacherOnly': true,
        if (folderItems.isNotEmpty)
          'folderItems': [
            for (var i = 0; i < folderItems.length; i++)
              folderItems[i].toJson(id: -(i + 1)),
          ],
      };
}

/// Resolved layout plan produced when applying a [ClassroomRoutinePreset] to
/// the active workspace grid and installed module set.
class PresetApplyPlan {
  const PresetApplyPlan({
    required this.restoreMap,
    required this.appliedItemCount,
    required this.appliedHotseatCount,
    required this.skippedModuleIds,
  });

  final Map<String, dynamic> restoreMap;
  final int appliedItemCount;
  final int appliedHotseatCount;
  final List<String> skippedModuleIds;

  int get skippedModuleCount => skippedModuleIds.length;
}

/// Classroom routine widget & shortcut preset (built-in or user-saved).
class ClassroomRoutinePreset {
  const ClassroomRoutinePreset({
    required this.id,
    required this.name,
    required this.countX,
    required this.countY,
    required this.screenOrder,
    required this.items,
    required this.hotseatItems,
    this.isBuiltIn = false,
    this.hasVerticalHotseat = false,
    this.hotseatCount = 6,
    this.description,
    this.iconName,
    this.updatedAtIso,
  });

  final String id;
  final String name;
  final bool isBuiltIn;
  final int countX;
  final int countY;
  final bool hasVerticalHotseat;
  final int hotseatCount;
  final List<int> screenOrder;
  final List<PresetItemSpec> items;
  final List<PresetItemSpec> hotseatItems;
  final String? description;
  final String? iconName;
  final String? updatedAtIso;

  /// Counts how many distinct required modules in this preset are missing from
  /// [installedModuleIds] (normalized canonical IDs).
  int countMissingModules(
    Set<String>? installedModuleIds, {
    bool isTeacherMode = false,
  }) {
    if (installedModuleIds == null) return 0;
    final missing = <String>{};
    for (final spec in <PresetItemSpec>[...items, ...hotseatItems]) {
      if (spec.teacherOnly && !isTeacherMode) continue;
      final req = spec.requiredModuleId;
      if (req == null || req.isEmpty) continue;
      final norm = PresetItemSpec.normalizePresetModuleId(req);
      if (_alwaysAvailableSystemIds.contains(norm)) continue;
      if (!installedModuleIds.contains(norm)) {
        missing.add(norm);
      }
    }
    return missing.length;
  }

  static const Set<String> _alwaysAvailableSystemIds = <String>{
    'store',
  };

  /// Resolves this preset into a [LauncherEngineClient.restoreSavedLayout]
  /// map for [targetCountX] x [targetCountY], filtering out uninstalled
  /// modules cleanly and reflowing/clamping positions so narrow mobile
  /// (`9x15`, 360-480px) and wide classroom (`15x9`) grids never overflow.
  PresetApplyPlan resolveForGrid({
    required int targetCountX,
    required int targetCountY,
    required bool hasVerticalHotseat,
    required int hotseatCount,
    Set<String>? installedModuleIds,
    bool isTeacherMode = false,
  }) {
    final skipped = <String>{};
    bool isSpecAllowed(PresetItemSpec spec) {
      if (spec.teacherOnly && !isTeacherMode) return false;
      final req = spec.requiredModuleId;
      if (req == null || req.isEmpty || installedModuleIds == null) return true;
      final norm = PresetItemSpec.normalizePresetModuleId(req);
      if (_alwaysAvailableSystemIds.contains(norm)) return true;
      if (!installedModuleIds.contains(norm)) {
        skipped.add(norm);
        return false;
      }
      return true;
    }

    final keptItems = items.where(isSpecAllowed).toList(growable: false);
    final keptHotseat = hotseatItems.where(isSpecAllowed).toList(growable: false);

    final safeTargetX = targetCountX.clamp(1, PresetItemSpec.maxGridDimension);
    final safeTargetY = targetCountY.clamp(1, PresetItemSpec.maxGridDimension);
    final safeSourceX = countX.clamp(1, PresetItemSpec.maxGridDimension);
    final safeSourceY = countY.clamp(1, PresetItemSpec.maxGridDimension);
    final sameGrid = safeSourceX == safeTargetX && safeSourceY == safeTargetY;
    final placedItems = <Map<String, dynamic>>[];
    final usedScreens = <int>{0};
    var nextId = 100;

    if (sameGrid) {
      for (final spec in keptItems) {
        final sx = spec.spanX.clamp(1, safeTargetX);
        final sy = spec.spanY.clamp(1, safeTargetY);
        final cx = spec.cellX.clamp(0, math.max(0, safeTargetX - sx)).toInt();
        final cy = spec.cellY.clamp(0, math.max(0, safeTargetY - sy)).toInt();
        final safeScreenId = math.max(0, spec.screenId);
        usedScreens.add(safeScreenId);
        placedItems.add(
          spec.toJson(
            id: nextId++,
            overrideScreenId: safeScreenId,
            overrideCellX: cx,
            overrideCellY: cy,
            overrideSpanX: sx,
            overrideSpanY: sy,
          ),
        );
      }
    } else {
      // Responsive reflow for narrow/portrait or differently sized grids.
      final occupiedByScreen = <int, List<List<bool>>>{};
      List<List<bool>> gridFor(int screen) => occupiedByScreen.putIfAbsent(
            screen,
            () => List<List<bool>>.generate(
              safeTargetY,
              (_) => List<bool>.filled(safeTargetX, false),
            ),
          );

      bool canFit(List<List<bool>> grid, int x, int y, int sx, int sy) {
        if (x + sx > safeTargetX || y + sy > safeTargetY) return false;
        for (var dy = 0; dy < sy; dy++) {
          for (var dx = 0; dx < sx; dx++) {
            if (grid[y + dy][x + dx]) return false;
          }
        }
        return true;
      }

      void occupy(List<List<bool>> grid, int x, int y, int sx, int sy) {
        for (var dy = 0; dy < sy; dy++) {
          for (var dx = 0; dx < sx; dx++) {
            grid[y + dy][x + dx] = true;
          }
        }
      }

      for (final spec in keptItems) {
        // Scale down wide spans proportionally on narrower grids while keeping
        // readable minimums (at least 2x2 for widgets on fine grids).
        final isWidget = spec.itemType == AospFavorites.itemTypeAppWidget ||
            spec.itemType == AospFavorites.itemTypeCustomAppWidget;
        final scaledX = isWidget
            ? math.min(
                safeTargetX,
                math.max(spec.minSpanX, (spec.spanX * safeTargetX / safeSourceX).round()),
              )
            : spec.spanX.clamp(1, safeTargetX);
        final scaledY = isWidget
            ? math.min(
                safeTargetY,
                math.max(spec.minSpanY, spec.spanY.clamp(2, math.max(2, safeTargetY ~/ 2))),
              )
            : spec.spanY.clamp(1, safeTargetY);
        final sx = scaledX.clamp(1, safeTargetX).toInt();
        final sy = scaledY.clamp(1, safeTargetY).toInt();

        var placed = false;
        for (var screen = 0; screen < 4 && !placed; screen++) {
          final grid = gridFor(screen);
          for (var y = 0; y <= targetCountY - sy && !placed; y++) {
            for (var x = 0; x <= targetCountX - sx && !placed; x++) {
              if (canFit(grid, x, y, sx, sy)) {
                occupy(grid, x, y, sx, sy);
                usedScreens.add(screen);
                placedItems.add(
                  spec.toJson(
                    id: nextId++,
                    overrideScreenId: screen,
                    overrideCellX: x,
                    overrideCellY: y,
                    overrideSpanX: sx,
                    overrideSpanY: sy,
                  ),
                );
                placed = true;
              }
            }
          }
        }
      }
    }

    final placedHotseat = <Map<String, dynamic>>[];
    final maxHotseat = math.max(1, hotseatCount);
    for (var i = 0; i < keptHotseat.length && i < maxHotseat; i++) {
      final spec = keptHotseat[i];
      placedHotseat.add(
        spec.toJson(
          id: nextId++,
          overrideScreenId: i,
          overrideCellX: hasVerticalHotseat ? 0 : i,
          overrideCellY: hasVerticalHotseat ? i : 0,
          overrideSpanX: 1,
          overrideSpanY: 1,
          overrideRank: i,
        ),
      );
    }

    final sortedScreens = usedScreens.toList()..sort();
    return PresetApplyPlan(
      restoreMap: <String, dynamic>{
        'countX': targetCountX,
        'countY': targetCountY,
        'hasVerticalHotseat': hasVerticalHotseat,
        'hotseatCount': hotseatCount,
        'screenOrder': sortedScreens,
        'items': placedItems,
        'hotseat': placedHotseat,
      },
      appliedItemCount: placedItems.length,
      appliedHotseatCount: placedHotseat.length,
      skippedModuleIds: skipped.toList(growable: false),
    );
  }

  factory ClassroomRoutinePreset.fromWorkspaceState({
    required String id,
    required String name,
    required EngineWorkspaceState state,
    String? description,
  }) {
    return ClassroomRoutinePreset(
      id: id,
      name: name,
      description: description ?? '사용자 저장 레이아웃',
      iconName: 'bookmark',
      isBuiltIn: false,
      countX: state.countX,
      countY: state.countY,
      hasVerticalHotseat: state.hasVerticalHotseat,
      hotseatCount: state.hotseatCount,
      screenOrder: List<int>.from(state.screenOrder),
      items: state.items
          .map(PresetItemSpec.fromLauncherItem)
          .toList(growable: false),
      hotseatItems: state.hotseatItems
          .map(PresetItemSpec.fromLauncherItem)
          .toList(growable: false),
      updatedAtIso: DateTime.now().toIso8601String(),
    );
  }

  static const int maxPresetItems = 200;
  static const int maxHotseatItems = 20;

  factory ClassroomRoutinePreset.fromJson(Map<String, dynamic> json) {
    final rawScreens = json['screenOrder'] is List<dynamic>
        ? (json['screenOrder'] as List<dynamic>)
        : const <dynamic>[0];
    final parsedScreens = rawScreens
        .where((e) => e is num && e.isFinite)
        .take(32)
        .map((e) => math.max(0, (e as num).toInt()))
        .toList(growable: false);
    final rawItems = json['items'] is List<dynamic>
        ? (json['items'] as List<dynamic>)
        : const <dynamic>[];
    final rawHotseat = json['hotseat'] is List<dynamic>
        ? (json['hotseat'] as List<dynamic>)
        : (json['hotseatItems'] is List<dynamic>
            ? (json['hotseatItems'] as List<dynamic>)
            : const <dynamic>[]);
    return ClassroomRoutinePreset(
      id: PresetItemSpec._safeString(json['id']),
      name: PresetItemSpec._safeString(json['name']),
      description: PresetItemSpec._safeNullableString(json['description']),
      iconName: PresetItemSpec._safeNullableString(json['iconName']),
      isBuiltIn: PresetItemSpec._safeBool(json['isBuiltIn']),
      countX: PresetItemSpec._safeInt(
        json['countX'],
        15,
        min: 1,
        max: PresetItemSpec.maxGridDimension,
      ),
      countY: PresetItemSpec._safeInt(
        json['countY'],
        9,
        min: 1,
        max: PresetItemSpec.maxGridDimension,
      ),
      hasVerticalHotseat: PresetItemSpec._safeBool(json['hasVerticalHotseat']),
      hotseatCount: PresetItemSpec._safeInt(
        json['hotseatCount'],
        6,
        min: 1,
        max: maxHotseatItems,
      ),
      screenOrder: parsedScreens.isEmpty ? const [0] : parsedScreens,
      items: rawItems
          .whereType<Map>()
          .take(maxPresetItems)
          .map((e) => PresetItemSpec.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
      hotseatItems: rawHotseat
          .whereType<Map>()
          .take(maxHotseatItems)
          .map((e) => PresetItemSpec.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
      updatedAtIso: PresetItemSpec._safeNullableString(json['updatedAtIso']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        if (description != null) 'description': description,
        if (iconName != null) 'iconName': iconName,
        'isBuiltIn': isBuiltIn,
        'countX': countX,
        'countY': countY,
        'hasVerticalHotseat': hasVerticalHotseat,
        'hotseatCount': hotseatCount,
        'screenOrder': screenOrder,
        'items': items.map((e) => e.toJson()).toList(growable: false),
        'hotseat': hotseatItems.map((e) => e.toJson()).toList(growable: false),
        if (updatedAtIso != null) 'updatedAtIso': updatedAtIso,
      };

  ClassroomRoutinePreset copyWith({String? name, String? description}) {
    return ClassroomRoutinePreset(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      iconName: iconName,
      isBuiltIn: isBuiltIn,
      countX: countX,
      countY: countY,
      hasVerticalHotseat: hasVerticalHotseat,
      hotseatCount: hotseatCount,
      screenOrder: screenOrder,
      items: items,
      hotseatItems: hotseatItems,
      updatedAtIso: DateTime.now().toIso8601String(),
    );
  }

  /// 5 built-in classroom routine presets (15x9 classroom default; automatically
  /// reflows onto 9x15 / mobile screens via [resolveForGrid]).
  ///
  /// Strictly separated from Codock and omits desktop-only TBP shortcuts.
  static const List<ClassroomRoutinePreset> builtInPresets =
      <ClassroomRoutinePreset>[
    // 1. 아침조회: 시계 · 시간표 · 급식 · 학사일정 · 메모
    ClassroomRoutinePreset(
      id: 'routine_morning',
      name: '아침조회',
      description: '시간표 · 급식 · 학사일정 · 시계 · 알림 메모',
      iconName: 'wb_sunny',
      isBuiltIn: true,
      countX: 15,
      countY: 9,
      screenOrder: <int>[0],
      items: <PresetItemSpec>[
        PresetItemSpec(
          title: 'ClockDock · 디지털 시계',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 0,
          spanX: 6,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-clock',
          url: 'widget://bodock_big_clock',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'clock',
        ),
        PresetItemSpec(
          title: 'TimetableDock · 오늘 시간표',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 6,
          cellY: 0,
          spanX: 4,
          spanY: 5,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-timetable',
          url: 'widget://bodock_daily_timetable',
          colorValue: 0xFF6366F1,
          requiredModuleId: 'timetable',
        ),
        PresetItemSpec(
          title: 'EatDock · 오늘 급식',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 0,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-meal',
          url: 'widget://bodock_meal_today',
          colorValue: 0xFFF59E0B,
          requiredModuleId: 'meal',
        ),
        PresetItemSpec(
          title: '학사일정 · 공지',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 3,
          spanX: 6,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.calendar',
          url: 'widget://bodock_mod/calendar',
          colorValue: 0xFF0EA5E9,
          requiredModuleId: 'calendar',
        ),
        PresetItemSpec(
          title: 'MemoDock · 알림 메모',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 4,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.memo',
          url: 'widget://bodock_mod/memo',
          colorValue: 0xFFF97316,
          requiredModuleId: 'memo',
        ),
      ],
      hotseatItems: <PresetItemSpec>[
        PresetItemSpec(
          title: 'Bodock 스토어',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 0,
          packageName: 'bodock.module.sys-store',
          url: 'bodock://sys-store',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'store',
        ),
        PresetItemSpec(
          title: 'EatDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 1,
          packageName: 'bodock.module.mod-meal',
          url: 'bodock://meal',
          colorValue: 0xFFF59E0B,
          requiredModuleId: 'meal',
        ),
        PresetItemSpec(
          title: '학사일정',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 2,
          packageName: 'bodock.module.calendar',
          url: 'bodock://calendar',
          colorValue: 0xFF0EA5E9,
          requiredModuleId: 'calendar',
        ),
      ],
    ),

    // 2. 수업중: 타이머/포모도로 · 메모 · 판서 · 시계 · 현재 수업 · 클라우드
    ClassroomRoutinePreset(
      id: 'routine_lesson',
      name: '수업중',
      description: '타이머/포모도로 · 메모 · 판서(PenDock) · 시계 · 클라우드',
      iconName: 'menu_book',
      isBuiltIn: true,
      countX: 15,
      countY: 9,
      screenOrder: <int>[0],
      items: <PresetItemSpec>[
        PresetItemSpec(
          title: 'ClockDock · 남은 시간',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 0,
          spanX: 4,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-clock',
          url: 'widget://bodock_remaining_time',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'clock',
        ),
        PresetItemSpec(
          title: '포모도로 교실 타이머',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 4,
          cellY: 0,
          spanX: 4,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.pomodoro-timer',
          url: 'widget://bodock_mod/pomodoro-timer',
          colorValue: 0xFFEF4444,
          requiredModuleId: 'pomodoro-timer',
        ),
        PresetItemSpec(
          title: '수업 루틴 타이머',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 8,
          cellY: 0,
          spanX: 4,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.class-routine-timer',
          url: 'widget://bodock_mod/class-routine-timer',
          colorValue: 0xFF8B5CF6,
          requiredModuleId: 'class-routine-timer',
        ),
        PresetItemSpec(
          title: 'PenDock · 칠판 판서',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 12,
          cellY: 0,
          spanX: 3,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-pendock',
          url: 'widget://bodock_pendock_shortcut',
          colorValue: 0xFF10B981,
          requiredModuleId: 'pendock',
        ),
        PresetItemSpec(
          title: 'TimetableDock · 현재 수업',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 2,
          spanX: 5,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-timetable',
          url: 'widget://bodock_current_class',
          colorValue: 0xFF6366F1,
          requiredModuleId: 'timetable',
        ),
        PresetItemSpec(
          title: 'MemoDock · 수업 메모',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 5,
          cellY: 2,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.memo',
          url: 'widget://bodock_mod/memo',
          colorValue: 0xFFF97316,
          requiredModuleId: 'memo',
        ),
        PresetItemSpec(
          title: 'CloudDock · 수업 자료',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 2,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-cloud',
          url: 'widget://bodock_cloud_storage',
          colorValue: 0xFF2563EB,
          requiredModuleId: 'cloud',
        ),
      ],
      hotseatItems: <PresetItemSpec>[
        PresetItemSpec(
          title: 'PenDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 0,
          packageName: 'bodock.module.mod-pendock',
          url: 'bodock://pendock',
          colorValue: 0xFF10B981,
          requiredModuleId: 'pendock',
        ),
        PresetItemSpec(
          title: 'SearchDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 1,
          packageName: 'bodock.module.search',
          url: 'bodock://search',
          colorValue: 0xFF0EA5E9,
          requiredModuleId: 'search',
        ),
        PresetItemSpec(
          title: 'VideoDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 2,
          packageName: 'bodock.module.video',
          url: 'bodock://video',
          colorValue: 0xFFEF4444,
          requiredModuleId: 'video',
        ),
        PresetItemSpec(
          title: 'Bodock 스토어',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 3,
          packageName: 'bodock.module.sys-store',
          url: 'bodock://sys-store',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'store',
        ),
      ],
    ),

    // 3. 모둠활동: 랜덤 뽑기 · 모둠 점수판 · 소음계 · 타이머 · 판서
    ClassroomRoutinePreset(
      id: 'routine_group',
      name: '모둠활동',
      description: '랜덤 뽑기 · 모둠 점수판 · 소음계 · 활동 타이머',
      iconName: 'groups',
      isBuiltIn: true,
      countX: 15,
      countY: 9,
      screenOrder: <int>[0],
      items: <PresetItemSpec>[
        PresetItemSpec(
          title: 'RandomDock · 랜덤 뽑기',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 0,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-randomdock',
          url: 'widget://bodock_random_picker',
          colorValue: 0xFF8B5CF6,
          requiredModuleId: 'random',
        ),
        PresetItemSpec(
          title: '모둠 점수판 & 보상 보드',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 5,
          cellY: 0,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.team-scoreboard',
          url: 'widget://bodock_mod/team-scoreboard',
          colorValue: 0xFFEC4899,
          requiredModuleId: 'team-scoreboard',
        ),
        PresetItemSpec(
          title: 'ClockDock · 남은 시간',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 0,
          spanX: 5,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-clock',
          url: 'widget://bodock_remaining_time',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'clock',
        ),
        PresetItemSpec(
          title: '수업 루틴 타이머',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 2,
          spanX: 5,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.class-routine-timer',
          url: 'widget://bodock_mod/class-routine-timer',
          colorValue: 0xFF6366F1,
          requiredModuleId: 'class-routine-timer',
        ),
        PresetItemSpec(
          title: 'PenDock · 칠판 판서',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 4,
          spanX: 5,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-pendock',
          url: 'widget://bodock_pendock_shortcut',
          colorValue: 0xFF10B981,
          requiredModuleId: 'pendock',
        ),
        PresetItemSpec(
          title: 'MemoDock · 활동 규칙',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 5,
          cellY: 4,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.memo',
          url: 'widget://bodock_mod/memo',
          colorValue: 0xFFF97316,
          requiredModuleId: 'memo',
        ),
      ],
      hotseatItems: <PresetItemSpec>[
        PresetItemSpec(
          title: 'NoiseDock · 소음계',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 0,
          packageName: 'bodock.module.noise',
          url: 'bodock://noise',
          colorValue: 0xFFEF4444,
          requiredModuleId: 'noise',
        ),
        PresetItemSpec(
          title: 'RandomDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 1,
          packageName: 'bodock.module.mod-randomdock',
          url: 'bodock://random',
          colorValue: 0xFF8B5CF6,
          requiredModuleId: 'random',
        ),
        PresetItemSpec(
          title: 'PenDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 2,
          packageName: 'bodock.module.mod-pendock',
          url: 'bodock://pendock',
          colorValue: 0xFF10B981,
          requiredModuleId: 'pendock',
        ),
        PresetItemSpec(
          title: 'Bodock 스토어',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 3,
          packageName: 'bodock.module.sys-store',
          url: 'bodock://store',
          colorValue: 0xFF6366F1,
          requiredModuleId: 'store',
        ),
      ],
    ),

    // 4. 쉬는시간: 카운트다운 타이머 · 급식/급식호출 · 할일 · 학급메시지
    ClassroomRoutinePreset(
      id: 'routine_break',
      name: '쉬는시간',
      description: '카운트다운 타이머 · 급식/급식호출 · 할일 · 다음 수업',
      iconName: 'coffee',
      isBuiltIn: true,
      countX: 15,
      countY: 9,
      screenOrder: <int>[0],
      items: <PresetItemSpec>[
        PresetItemSpec(
          title: 'ClockDock · 쉬는시간 카운트다운',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 0,
          spanX: 5,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-clock',
          url: 'widget://bodock_remaining_time',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'clock',
        ),
        PresetItemSpec(
          title: '포모도로 교실 타이머',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 5,
          cellY: 0,
          spanX: 5,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.pomodoro-timer',
          url: 'widget://bodock_mod/pomodoro-timer',
          colorValue: 0xFFEF4444,
          requiredModuleId: 'pomodoro-timer',
        ),
        PresetItemSpec(
          title: 'EatCall · 급식 호출기',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 0,
          spanX: 5,
          spanY: 2,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-mealcall-teacher',
          url: 'widget://bodock_teacher_mealcall',
          colorValue: 0xFFF59E0B,
          requiredModuleId: 'meal-call',
          teacherOnly: true,
        ),
        PresetItemSpec(
          title: 'EatDock · 오늘 급식',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 2,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-meal',
          url: 'widget://bodock_meal_today',
          colorValue: 0xFFF59E0B,
          requiredModuleId: 'meal',
        ),
        PresetItemSpec(
          title: 'TaskDock · 할일/수행평가',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 5,
          cellY: 2,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-assessment',
          url: 'widget://bodock_assessment_list',
          colorValue: 0xFFEC4899,
          requiredModuleId: 'assessment',
        ),
        PresetItemSpec(
          title: 'ClassMsg · 학급 알림',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 2,
          spanX: 5,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.class-msg',
          url: 'widget://bodock_mod/class-msg',
          colorValue: 0xFF0EA5E9,
          requiredModuleId: 'class-msg',
        ),
      ],
      hotseatItems: <PresetItemSpec>[
        PresetItemSpec(
          title: 'EatDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 0,
          packageName: 'bodock.module.mod-meal',
          url: 'bodock://meal',
          colorValue: 0xFFF59E0B,
          requiredModuleId: 'meal',
        ),
        PresetItemSpec(
          title: 'TaskDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 1,
          packageName: 'bodock.module.mod-assessment',
          url: 'bodock://assessment',
          colorValue: 0xFFEC4899,
          requiredModuleId: 'assessment',
        ),
        PresetItemSpec(
          title: 'Bodock 스토어',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 2,
          packageName: 'bodock.module.sys-store',
          url: 'bodock://sys-store',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'store',
        ),
      ],
    ),

    // 5. 정리/종례: TaskDock · 학사일정 · 메모 · 내일 급식 · 시계
    ClassroomRoutinePreset(
      id: 'routine_closing',
      name: '정리/종례',
      description: 'TaskDock 수행평가 · 학사일정 · 알림장 메모 · 내일 급식',
      iconName: 'checklist',
      isBuiltIn: true,
      countX: 15,
      countY: 9,
      screenOrder: <int>[0],
      items: <PresetItemSpec>[
        PresetItemSpec(
          title: 'TaskDock · 수행평가/과제',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 0,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-assessment',
          url: 'widget://bodock_assessment_list',
          colorValue: 0xFFEC4899,
          requiredModuleId: 'assessment',
        ),
        PresetItemSpec(
          title: '학사일정 · 공지',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 5,
          cellY: 0,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.calendar',
          url: 'widget://bodock_mod/calendar',
          colorValue: 0xFF0EA5E9,
          requiredModuleId: 'calendar',
        ),
        PresetItemSpec(
          title: 'MemoDock · 종례 알림장',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 0,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.memo',
          url: 'widget://bodock_mod/memo',
          colorValue: 0xFFF97316,
          requiredModuleId: 'memo',
        ),
        PresetItemSpec(
          title: 'EatDock · 내일 급식',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 0,
          cellY: 4,
          spanX: 5,
          spanY: 4,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-meal',
          url: 'widget://bodock_meal_tomorrow',
          colorValue: 0xFFF59E0B,
          requiredModuleId: 'meal',
        ),
        PresetItemSpec(
          title: 'ClockDock · 디지털 시계',
          itemType: AospFavorites.itemTypeCustomAppWidget,
          cellX: 10,
          cellY: 4,
          spanX: 5,
          spanY: 3,
          minSpanX: 2,
          minSpanY: 2,
          packageName: 'bodock.module.mod-clock',
          url: 'widget://bodock_big_clock',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'clock',
        ),
      ],
      hotseatItems: <PresetItemSpec>[
        PresetItemSpec(
          title: 'TaskDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 0,
          packageName: 'bodock.module.mod-assessment',
          url: 'bodock://assessment',
          colorValue: 0xFFEC4899,
          requiredModuleId: 'assessment',
        ),
        PresetItemSpec(
          title: 'MemoDock',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 1,
          packageName: 'bodock.module.memo',
          url: 'bodock://memo',
          colorValue: 0xFFF97316,
          requiredModuleId: 'memo',
        ),
        PresetItemSpec(
          title: 'Bodock 스토어',
          itemType: AospFavorites.itemTypeApplication,
          container: AospFavorites.containerHotseat,
          rank: 2,
          packageName: 'bodock.module.sys-store',
          url: 'bodock://sys-store',
          colorValue: 0xFF3B82F6,
          requiredModuleId: 'store',
        ),
      ],
    ),
  ];
}
