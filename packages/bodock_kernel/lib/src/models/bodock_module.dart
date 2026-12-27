import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../evc/bodock_bdm_spec.dart';
import '../runtime/bodock_domains.dart';
import 'bodock_native_modules.dart';

enum BodockLayer {
  sysmod,
  firstmod,
  secondmod,
  thirdmod;

  static BodockLayer fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'sysmod':
      case 'system':
      case 'sys':
        return BodockLayer.sysmod;
      case 'secondmod':
      case 'second':
      case 'second-party':
      case 'second_party':
      case 'thirdparty':
      case 'third-party':
      case 'third_party':
      case 'community':
        return BodockLayer.secondmod;
      case 'thirdmod':
      case 'third':
      case 'web':
        return BodockLayer.thirdmod;
      case 'firstmod':
      case 'first':
      default:
        return BodockLayer.firstmod;
    }
  }

  static BodockLayer fromTier(BodockTier tier) {
    switch (tier) {
      case BodockTier.system:
        return BodockLayer.sysmod;
      case BodockTier.first:
        return BodockLayer.firstmod;
      case BodockTier.second:
        return BodockLayer.secondmod;
      case BodockTier.third:
        return BodockLayer.thirdmod;
    }
  }

  BodockTier toTier() {
    switch (this) {
      case BodockLayer.sysmod:
        return BodockTier.system;
      case BodockLayer.firstmod:
        return BodockTier.first;
      case BodockLayer.secondmod:
        return BodockTier.second;
      case BodockLayer.thirdmod:
        return BodockTier.third;
    }
  }
}

enum BodockPresentationMode {
  modal,
  fullScreen,
}

class BodockWidgetSpec {
  const BodockWidgetSpec({
    this.enabled = false,
    this.entry,
    this.defaultSpanX = 2,
    this.defaultSpanY = 2,
    this.minSpanX = 1,
    this.minSpanY = 1,
    this.maxSpanX = 6,
    this.maxSpanY = 4,
    this.refreshSec = 0,
  });

  final bool enabled;
  final String? entry;
  final int defaultSpanX;
  final int defaultSpanY;
  final int minSpanX;
  final int minSpanY;
  final int maxSpanX;
  final int maxSpanY;
  final int refreshSec;

  factory BodockWidgetSpec.fromJson(Map<String, dynamic> json) {
    return BodockWidgetSpec(
      enabled: json['enabled'] == true,
      entry: json['entry']?.toString(),
      defaultSpanX: (json['defaultSpanX'] as num?)?.toInt() ?? 2,
      defaultSpanY: (json['defaultSpanY'] as num?)?.toInt() ?? 2,
      minSpanX: (json['minSpanX'] as num?)?.toInt() ?? 1,
      minSpanY: (json['minSpanY'] as num?)?.toInt() ?? 1,
      maxSpanX: (json['maxSpanX'] as num?)?.toInt() ?? 6,
      maxSpanY: (json['maxSpanY'] as num?)?.toInt() ?? 6,
      refreshSec: (json['refreshSec'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        if (entry != null) 'entry': entry,
        'defaultSpanX': defaultSpanX,
        'defaultSpanY': defaultSpanY,
        'minSpanX': minSpanX,
        'minSpanY': minSpanY,
        'maxSpanX': maxSpanX,
        'maxSpanY': maxSpanY,
        'refreshSec': refreshSec,
      };
}

class BodockUiSpec {
  const BodockUiSpec({
    this.widgetFile,
    this.appFile,
    this.defaultSpanX = 2,
    this.defaultSpanY = 2,
  });

  final String? widgetFile;
  final String? appFile;
  final int defaultSpanX;
  final int defaultSpanY;

  factory BodockUiSpec.fromJson(Map<String, dynamic> json) {
    return BodockUiSpec(
      widgetFile: json['widget'] as String?,
      appFile: json['app'] as String?,
      defaultSpanX: (json['defaultSpanX'] as num?)?.toInt() ?? 2,
      defaultSpanY: (json['defaultSpanY'] as num?)?.toInt() ?? 2,
    );
  }

  Map<String, dynamic> toJson() => {
        if (widgetFile != null) 'widget': widgetFile,
        if (appFile != null) 'app': appFile,
        'defaultSpanX': defaultSpanX,
        'defaultSpanY': defaultSpanY,
      };
}

class BodockModuleManifest {
  static const List<String> defaultRoles = ['teacher', 'student', 'class'];

  /// Extracts a clean displayable developer name from a raw manifest field
  /// (`String` or `Map` with `'name'`, `'github'`, `'contact'`, `'url'`).
  static String parseDeveloperName(dynamic raw) =>
      parseBodockDeveloperName(raw);
  static const List<String> defaultModes = ['classroom', 'teacher'];

  const BodockModuleManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.layer,
    required this.entry,
    this.tier,
    this.format,
    this.modes = defaultModes,
    this.entryLibrary,
    this.hasUi = true,
    this.hasBoot = false,
    this.hasWidgetFlag,
    this.widget,
    this.category = 'tools',
    this.subjects = const <String>[],
    this.gradeBands = const <String>[],
    this.lessonPhases = const <String>[],
    this.description = '',
    this.ui,
    this.icon = 'widgets',
    this.accentColor = '#00F5D4',
    this.permissions = const [],
    this.developer = '',
    this.website = '',
    this.minKernelVersion = '',
    this.roles = defaultRoles,
    this.url,
    this.webUrl,
    this.downloadUrl,
    this.sha256,
    this.size = 0,
    this.localPath,
    this.presentation,
    this.pending = false,
    this.raw = const {},
  });

  final String id;
  final String name;
  final String version;
  final BodockLayer layer;
  final String entry;
  final BodockTier? tier;
  final String? format;
  final List<String> modes;
  final String? entryLibrary;
  final bool hasUi;
  final bool hasBoot;
  final bool? hasWidgetFlag;
  final BodockWidgetSpec? widget;
  static List<String> _parseStringList(dynamic raw) {
    if (raw is! List) return const <String>[];
    return raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList(growable: false);
  }

  final String category;
  final List<String> subjects;
  final List<String> gradeBands;
  final List<String> lessonPhases;
  final String description;
  final BodockUiSpec? ui;
  final String icon;
  final String accentColor;
  final List<String> permissions;
  final String developer;
  final String website;
  final String minKernelVersion;
  final List<String> roles;
  final String? url;
  final String? webUrl;
  final String? downloadUrl;
  final String? sha256;
  final int size;
  final String? localPath;
  final String? presentation;
  final bool pending;
  final Map<String, dynamic> raw;

  /// True when the registry marks this module entry as `pending: true`.
  bool get isPending =>
      pending ||
      raw['pending'] == true ||
      raw['pending']?.toString().trim().toLowerCase() == 'true';

  /// True when the registry manifest explicitly marks `required: false`.
  bool get isExplicitlyOptional =>
      raw['required'] == false ||
      raw['required']?.toString().trim().toLowerCase() == 'false';

  /// True for OOBE module IDs, which are always rendered natively in Flutter
  /// (`BodockOobeFallback`) rather than downloaded as `.sys.BDM` binaries.
  bool get isNativeOobeModule {
    final norm = id.trim().toLowerCase();
    return norm == 'oobe' || norm == 'sys-oobe' || norm == 'mod-oobe';
  }

  /// True when a system module should be skipped during mandatory bootstrap
  /// download (`pending: true`, `required: false`, or native `oobe`).
  bool get shouldSkipBootstrapDownload =>
      isPending || isExplicitlyOptional || isNativeOobeModule;

  /// Resolved displayable developer name from [developer] or [raw] metadata,
  /// never stringifying raw `Map` objects.
  String get resolvedDeveloperName {
    final direct = parseBodockDeveloperName(developer);
    if (direct.isNotEmpty) return direct;
    final rawDev = parseBodockDeveloperName(raw['developer']);
    if (rawDev.isNotEmpty) return rawDev;
    return parseBodockDeveloperName(raw['author']);
  }

  /// Canonical prefix-free module ID (e.g. `'mod-clock'` -> `'clock'`).
  String get canonicalId => BodockModuleIds.canonicalize(id);

  /// Resolved 4-tier classification (uses explicit [tier], or derives from [layer]).
  BodockTier get resolvedTier => tier ?? layer.toTier();

  /// Schema v3 alias for [size].
  int get sizeBytes => size;

  /// Resolved `.BDM` package URL (prefers [downloadUrl], falls back to [url] if `.BDM`).
  String? get packageUrl {
    if (downloadUrl != null && downloadUrl!.isNotEmpty) return downloadUrl;
    if (url != null && url!.isNotEmpty && BodockModKind.isBdmPackageFile(url!)) {
      return url;
    }
    return null;
  }

  /// Whether this manifest points to a `.BDM` / `.bdec` binary package.
  bool get isBdmPackage {
    if (format != null && format!.toLowerCase().contains('bdm')) return true;
    final pkg = packageUrl;
    if (pkg != null && BodockModKind.isBdmPackageFile(pkg)) return true;
    return false;
  }

  bool get isService => resolvedTier == BodockTier.system;
  bool get isThirdParty => resolvedTier.isExternal;

  /// Home screen widgets are enabled for `first`, `second`, and `third` tiers.
  /// System tier widgets are STRICTLY FORBIDDEN (`hasWidget == false`).
  bool get hasWidget {
    if (resolvedTier == BodockTier.system) return false;
    if (widget != null) return widget!.enabled;
    return hasWidgetFlag ?? (ui?.widgetFile != null);
  }
  bool get isUrlOnly =>
      !isBdmPackage &&
      (downloadUrl == null || downloadUrl!.isEmpty) &&
      url != null &&
      url!.isNotEmpty;

  BodockPresentationMode get presentationMode {
    final explicit =
        (presentation ?? raw['presentation']?.toString())?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      final lower = explicit.toLowerCase();
      if (lower == 'modal') return BodockPresentationMode.modal;
      if (lower == 'fullscreen') return BodockPresentationMode.fullScreen;
    }
    return BodockPresentationMode.fullScreen;
  }

  static String roleToMode(String role) {
    switch (role.trim().toLowerCase()) {
      case 'class':
      case 'classroom':
        return 'classroom';
      case 'teacher':
        return 'teacher';
      case 'student':
        return 'student';
      default:
        return role.trim().toLowerCase();
    }
  }

  static String modeToRole(String mode) {
    switch (mode.trim().toLowerCase()) {
      case 'classroom':
      case 'class':
        return 'class';
      case 'teacher':
        return 'teacher';
      case 'student':
        return 'student';
      default:
        return mode.trim().toLowerCase();
    }
  }

  bool supportsRole(String role) {
    final normRole = modeToRole(role);
    final normMode = roleToMode(role);
    final roleAllowed =
        roles.isEmpty || roles.any((r) => modeToRole(r) == normRole);
    final modeAllowed =
        modes.isEmpty || modes.any((m) => roleToMode(m) == normMode);
    return roleAllowed && modeAllowed;
  }

  bool supportsMode(String mode) {
    final normMode = roleToMode(mode);
    final normRole = modeToRole(mode);
    final modeAllowed =
        modes.isEmpty || modes.any((m) => roleToMode(m) == normMode);
    final roleAllowed =
        roles.isEmpty || roles.any((r) => modeToRole(r) == normRole);
    return modeAllowed && roleAllowed;
  }

  /// True when this module is exclusively for Teacher mode inside `bodock_class`.
  bool get isTeacherOnly =>
      modes.isNotEmpty &&
      modes.contains('teacher') &&
      !modes.contains('classroom') &&
      !modes.contains('student');

  /// True when this module is exclusively for Classroom launcher (`bodock_class`).
  bool get isClassroomOnly =>
      modes.isNotEmpty &&
      modes.contains('classroom') &&
      !modes.contains('teacher') &&
      !modes.contains('student');

  /// True when this module is exclusively for Student mode.
  bool get isStudentOnly =>
      modes.isNotEmpty &&
      modes.contains('student') &&
      !modes.contains('teacher') &&
      !modes.contains('classroom');

  /// Human-readable mode badge for Launcher3 / Store / Web UI.
  String get modeBadgeLabel {
    if (isTeacherOnly) return '교사용';
    if (isClassroomOnly) return '교실용';
    if (isStudentOnly) return '학생용';
    return '공용';
  }

  /// Resolves the canonical Bo-dock Web URL for this module:
  /// - System: pure Dart / API-only (never external `*.sys.mod`)
  /// - First-party & Store modules: executed internally inside `bodock-class-753210.web.app`
  String resolveWebModuleUrl({String role = 'class', bool embed = true}) {
    final cleanId = id.trim().toLowerCase();
    // System modules & OOBE are pure Dart / API-only (never external *.sys.mod web/iframe).
    if (layer == BodockLayer.sysmod ||
        isService ||
        bodockIsSystemApiOnlyModule(cleanId)) {
      return '';
    }
    final explicitWebUrl = (webUrl ?? raw['webUrl']?.toString() ?? '').trim();
    String resolved;
    if (explicitWebUrl.isNotEmpty &&
        !BodockDomains.isDeprecatedSystemModuleUrl(explicitWebUrl)) {
      resolved = explicitWebUrl;
    } else {
      final htmlUrl = bodockStandaloneHtmlModuleUrl(cleanId);
      if (htmlUrl != null && !embed) {
        resolved = htmlUrl;
      } else {
        resolved = BodockDomains.moduleWebUrl(cleanId, role: role);
      }
    }
    return embed ? appendBodockEmbedParam(resolved) : resolved;
  }

  BodockModuleManifest copyWith({
    String? id,
    String? name,
    BodockLayer? layer,
    BodockTier? tier,
    String? format,
    List<String>? modes,
    String? entryLibrary,
    bool? hasUi,
    bool? hasBoot,
    bool? hasWidgetFlag,
    BodockWidgetSpec? widget,
    String? description,
    List<String>? permissions,
    String? developer,
    String? website,
    String? minKernelVersion,
    String? localPath,
    String? version,
    List<String>? roles,
    String? url,
    String? webUrl,
    String? downloadUrl,
    String? sha256,
    int? size,
    String? presentation,
    bool? pending,
    Map<String, dynamic>? raw,
  }) {
    final nextLayer =
        layer ?? (tier != null ? BodockLayer.fromTier(tier) : this.layer);
    final nextTier =
        tier ?? (layer != null ? layer.toTier() : this.tier);
    return BodockModuleManifest(
      id: id ?? this.id,
      name: name ?? this.name,
      version: version ?? this.version,
      layer: nextLayer,
      entry: entry,
      tier: nextTier,
      format: format ?? this.format,
      modes: modes ?? this.modes,
      entryLibrary: entryLibrary ?? this.entryLibrary,
      hasUi: hasUi ?? this.hasUi,
      hasBoot: hasBoot ?? this.hasBoot,
      hasWidgetFlag: hasWidgetFlag ?? this.hasWidgetFlag,
      widget: widget ?? this.widget,
      category: category,
      subjects: subjects,
      gradeBands: gradeBands,
      lessonPhases: lessonPhases,
      description: description ?? this.description,
      ui: ui,
      icon: icon,
      accentColor: accentColor,
      permissions: permissions ?? this.permissions,
      developer: developer ?? this.developer,
      website: website ?? this.website,
      minKernelVersion: minKernelVersion ?? this.minKernelVersion,
      roles: roles ?? this.roles,
      url: url ?? this.url,
      webUrl: webUrl ?? this.webUrl,
      downloadUrl: downloadUrl ?? this.downloadUrl,
      sha256: sha256 ?? this.sha256,
      size: size ?? this.size,
      localPath: localPath ?? this.localPath,
      presentation: presentation ?? this.presentation,
      pending: pending ?? this.pending,
      raw: raw ?? this.raw,
    );
  }

  factory BodockModuleManifest.fromJson(
    Map<String, dynamic> json, {
    String? localPath,
  }) {
    final hasExplicitRoles = json['roles'] is List<dynamic>;
    final hasExplicitModes = json['modes'] is List<dynamic>;
    final rawRoles = hasExplicitRoles
        ? (json['roles'] as List<dynamic>).map((e) => e.toString()).toList()
        : null;
    final rawModes = hasExplicitModes
        ? (json['modes'] as List<dynamic>).map((e) => e.toString()).toList()
        : null;
    final parsedRoles = rawRoles ??
        (rawModes != null
            ? rawModes.map(modeToRole).toSet().toList()
            : defaultRoles);
    final parsedModes = rawModes ??
        (rawRoles != null
            ? rawRoles.map(roleToMode).toSet().toList()
            : defaultModes);

    final rawTier = json['tier']?.toString();
    final rawLayer = json['layer']?.toString();
    final parsedTier = rawTier != null && rawTier.trim().isNotEmpty
        ? BodockTier.fromString(rawTier)
        : (rawLayer != null && rawLayer.trim().isNotEmpty
            ? BodockLayer.fromString(rawLayer).toTier()
            : null);
    final parsedLayer = rawLayer != null && rawLayer.trim().isNotEmpty
        ? BodockLayer.fromString(rawLayer)
        : (parsedTier != null
            ? BodockLayer.fromTier(parsedTier)
            : BodockLayer.firstmod);

    final parsedSize = (json['sizeBytes'] as num?)?.toInt() ??
        (json['size'] as num?)?.toInt() ??
        0;
    final parsedDeveloper = parseBodockDeveloperName(json['developer']);
    final resolvedDeveloper = parsedDeveloper.isNotEmpty
        ? parsedDeveloper
        : parseBodockDeveloperName(json['author']);

    return BodockModuleManifest(
      id: json['id'] as String? ?? 'unknown',
      name: json['name'] as String? ?? (json['id'] as String? ?? 'Module'),
      version: json['version'] as String? ?? '0.7.0.0',
      layer: parsedLayer,
      tier: parsedTier,
      format: json['format']?.toString(),
      modes: parsedModes,
      entryLibrary: json['entryLibrary']?.toString(),
      hasUi: json['hasUi'] is bool ? json['hasUi'] as bool : true,
      hasBoot: json['hasBoot'] is bool ? json['hasBoot'] as bool : false,
      hasWidgetFlag:
          json['hasWidget'] is bool ? json['hasWidget'] as bool : null,
      widget: json['widget'] is Map<String, dynamic>
          ? BodockWidgetSpec.fromJson(json['widget'] as Map<String, dynamic>)
          : null,
      entry: json['entry'] as String? ??
          json['entryLibrary']?.toString() ??
          'logic.js',
      category: json['category'] as String? ?? 'tools',
      subjects: _parseStringList(json['subjects']),
      gradeBands: _parseStringList(json['gradeBands']),
      lessonPhases: _parseStringList(json['lessonPhases']),
      description: json['description'] as String? ?? '',
      ui: json['ui'] is Map<String, dynamic>
          ? BodockUiSpec.fromJson(json['ui'] as Map<String, dynamic>)
          : null,
      icon: json['icon'] as String? ?? 'widgets',
      accentColor: json['accentColor'] as String? ?? '#00F5D4',
      permissions: (json['permissions'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      developer: resolvedDeveloper,
      website: (json['website'] ?? json['homepage'] ?? '').toString(),
      minKernelVersion: (json['minKernelVersion'] ?? '').toString(),
      roles: parsedRoles,
      url: json['url'] as String?,
      webUrl: json['webUrl'] as String?,
      downloadUrl: json['downloadUrl'] as String?,
      sha256: json['sha256'] as String?,
      size: parsedSize,
      localPath: localPath ?? json['localPath'] as String?,
      presentation: json['presentation'] as String?,
      pending: json['pending'] == true,
      raw: Map<String, dynamic>.from(json),
    );
  }

  Map<String, dynamic> toJson() {
    final resolvedPresentation = presentation ?? raw['presentation']?.toString();
    return {
      'id': id,
      'name': name,
      'version': version,
      'layer': layer.name,
      'tier': resolvedTier.name,
      if (format != null) 'format': format,
      'modes': modes,
      if (entryLibrary != null) 'entryLibrary': entryLibrary,
      'hasUi': hasUi,
      'hasBoot': hasBoot,
      if (hasWidgetFlag != null) 'hasWidget': hasWidget,
      if (widget != null) 'widget': widget!.toJson(),
      'entry': entry,
      'category': category,
      'description': description,
      if (ui != null) 'ui': ui!.toJson(),
      'icon': icon,
      'accentColor': accentColor,
      'permissions': permissions,
      if (developer.isNotEmpty) 'developer': developer,
      if (website.isNotEmpty) 'website': website,
      if (minKernelVersion.isNotEmpty) 'minKernelVersion': minKernelVersion,
      'roles': roles,
      if (url != null) 'url': url,
      if (webUrl != null) 'webUrl': webUrl,
      if (downloadUrl != null) 'downloadUrl': downloadUrl,
      if (sha256 != null) 'sha256': sha256,
      'size': size,
      'sizeBytes': size,
      if (localPath != null) 'localPath': localPath,
      'presentation': ?resolvedPresentation,
      if (isPending) 'pending': true,
    };
  }

  static String encodeList(List<BodockModuleManifest> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<BodockModuleManifest> decodeList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <BodockModuleManifest>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          out.add(BodockModuleManifest.fromJson(Map<String, dynamic>.from(item)));
        } catch (e) {
          debugPrint('[BodockModuleManifest] Skipping invalid manifest entry: $e');
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}

class BodockPreset {
  const BodockPreset({
    required this.id,
    required this.name,
    required this.modules,
  });

  final String id;
  final String name;
  final List<String> modules;
}

class BodockRegistry {
  const BodockRegistry({
    required this.portalUrl,
    required this.cdnBaseUrl,
    required this.presets,
    required this.modules,
    this.schemaVersion = 3,
  });

  final String portalUrl;
  final String cdnBaseUrl;
  final Map<String, BodockPreset> presets;
  final List<BodockModuleManifest> modules;
  final int schemaVersion;

  factory BodockRegistry.fromJson(Map<String, dynamic> json) {
    final rawPresetsObj = json['presets'];
    final rawPresets = rawPresetsObj is Map ? rawPresetsObj : const {};
    final presets = <String, BodockPreset>{};
    rawPresets.forEach((rawKey, value) {
      final key = rawKey.toString();
      if (value is Map) {
        final rawMods = value['modules'];
        presets[key] = BodockPreset(
          id: key,
          name: value['name'] is String ? value['name'] as String : key,
          modules: rawMods is List
              ? rawMods.map((e) => e.toString()).toList()
              : const [],
        );
      }
    });
    final rawModulesObj = json['modules'];
    final modules = <BodockModuleManifest>[];
    if (rawModulesObj is List) {
      for (final item in rawModulesObj) {
        if (item is! Map) continue;
        try {
          modules.add(
            BodockModuleManifest.fromJson(Map<String, dynamic>.from(item)),
          );
        } catch (_) {
          // BDK-R40-03c: Skip malformed single entry instead of breaking entire catalog.
        }
      }
    }
    return BodockRegistry(
      portalUrl: json['portalUrl'] is String
          ? json['portalUrl'] as String
          : BodockDomains.portalBaseUrl,
      cdnBaseUrl: json['cdnBaseUrl'] is String
          ? json['cdnBaseUrl'] as String
          : BodockDomains.modulesCdnBaseUrl,
      presets: presets,
      modules: modules,
      // BDK-R56-03: registry metadata may carry a numeric-string schemaVersion;
      // parse defensively so one metadata field cannot abort the whole parse.
      schemaVersion: _bodockRegistryAsInt(json['schemaVersion']) ?? 2,
    );
  }
}

/// Ensures `embed=1` is present on any `http`/`https` module URL so embedded
/// webviews and iframes hide their own top bar and avoid double headers.
String appendBodockEmbedParam(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return trimmed;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return trimmed;
  }
  if (uri.queryParameters['embed'] == '1') {
    return trimmed;
  }
  final nextParams = Map<String, String>.from(uri.queryParameters)
    ..['embed'] = '1';
  return uri.replace(queryParameters: nextParams).toString();
}

/// Parses a module manifest's `developer` or `author` field into a clean,
/// displayable string without ever calling `.toString()` on a `Map`.
///
/// - If [raw] is a `Map`, checks `'name'`, `'github'`, `'contact'`, `'url'` in
///   order and returns the first non-empty trimmed `String`.
/// - If [raw] is a `String`, returns `raw.trim()`.
/// - Otherwise returns `''`.
String parseBodockDeveloperName(dynamic raw) {
  if (raw == null) return '';
  if (raw is String) return raw.trim();
  if (raw is Map) {
    const candidateKeys = ['name', 'github', 'contact', 'url'];
    for (final key in candidateKeys) {
      final value = raw[key];
      if (value is String) {
        final trimmed = value.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    return '';
  }
  return '';
}

/// Defensive nullable int reader for registry metadata such as `schemaVersion`
/// (BDK-R56-03): accepts int, finite num and numeric strings (e.g. `"3"`);
/// returns null for anything else instead of throwing on a raw cast.
int? _bodockRegistryAsInt(dynamic raw) {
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
