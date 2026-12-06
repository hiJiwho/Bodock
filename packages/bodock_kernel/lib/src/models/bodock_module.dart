import 'dart:convert';

enum BodockLayer {
  sysmod,
  firstmod,
  secondmod;

  static BodockLayer fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'sysmod':
        return BodockLayer.sysmod;
      case 'secondmod':
      case 'thirdparty':
      case 'third-party':
      case 'third_party':
      case 'community':
        return BodockLayer.secondmod;
      case 'firstmod':
      default:
        return BodockLayer.firstmod;
    }
  }
}

enum BodockPresentationMode {
  modal,
  fullScreen,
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

  static const Set<String> defaultModalModuleIds = {
    'mod-clock',
    'mod-randomdock',
    'mod-noise',
    'mod-noisedock',
    'mod-mealcall-teacher',
    'mod-msgdock-teacher',
    'mod-assessment-teacher',
    'mod-timetable',
    'mod-meal',
    'mod-assessment',
  };

  const BodockModuleManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.layer,
    required this.entry,
    this.category = 'tools',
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
    this.downloadUrl,
    this.sha256,
    this.size = 0,
    this.localPath,
    this.presentation,
    this.raw = const {},
  });

  final String id;
  final String name;
  final String version;
  final BodockLayer layer;
  final String entry;
  final String category;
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
  final String? downloadUrl;
  final String? sha256;
  final int size;
  final String? localPath;
  final String? presentation;
  final Map<String, dynamic> raw;

  bool get isService => layer == BodockLayer.sysmod;
  bool get isThirdParty =>
      layer != BodockLayer.sysmod && layer != BodockLayer.firstmod;
  bool get hasWidget => ui?.widgetFile != null;
  bool get isUrlOnly =>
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
    if (defaultModalModuleIds.contains(id)) {
      return BodockPresentationMode.modal;
    }
    return BodockPresentationMode.fullScreen;
  }

  bool supportsRole(String role) => roles.isEmpty || roles.contains(role);

  BodockModuleManifest copyWith({
    String? name,
    BodockLayer? layer,
    String? description,
    List<String>? permissions,
    String? developer,
    String? website,
    String? minKernelVersion,
    String? localPath,
    String? version,
    List<String>? roles,
    String? url,
    String? presentation,
    Map<String, dynamic>? raw,
  }) {
    return BodockModuleManifest(
      id: id,
      name: name ?? this.name,
      version: version ?? this.version,
      layer: layer ?? this.layer,
      entry: entry,
      category: category,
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
      downloadUrl: downloadUrl,
      sha256: sha256,
      size: size,
      localPath: localPath ?? this.localPath,
      presentation: presentation ?? this.presentation,
      raw: raw ?? this.raw,
    );
  }

  factory BodockModuleManifest.fromJson(
    Map<String, dynamic> json, {
    String? localPath,
  }) {
    final parsedRoles = json['roles'] is List<dynamic>
        ? (json['roles'] as List<dynamic>).map((e) => e.toString()).toList()
        : defaultRoles;
    return BodockModuleManifest(
      id: json['id'] as String? ?? 'unknown',
      name: json['name'] as String? ?? (json['id'] as String? ?? 'Module'),
      version: json['version'] as String? ?? '0.7.0.0',
      layer: BodockLayer.fromString(json['layer'] as String?),
      entry: json['entry'] as String? ?? 'logic.js',
      category: json['category'] as String? ?? 'tools',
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
      developer: (json['developer'] ?? json['author'] ?? '').toString(),
      website: (json['website'] ?? json['homepage'] ?? '').toString(),
      minKernelVersion: (json['minKernelVersion'] ?? '').toString(),
      roles: parsedRoles,
      url: json['url'] as String?,
      downloadUrl: json['downloadUrl'] as String?,
      sha256: json['sha256'] as String?,
      size: (json['size'] as num?)?.toInt() ?? 0,
      localPath: localPath ?? json['localPath'] as String?,
      presentation: json['presentation'] as String?,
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
      if (downloadUrl != null) 'downloadUrl': downloadUrl,
      if (sha256 != null) 'sha256': sha256,
      'size': size,
      if (localPath != null) 'localPath': localPath,
      'presentation': ?resolvedPresentation,
    };
  }

  static String encodeList(List<BodockModuleManifest> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<BodockModuleManifest> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(BodockModuleManifest.fromJson)
        .toList();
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
  });

  final String portalUrl;
  final String cdnBaseUrl;
  final Map<String, BodockPreset> presets;
  final List<BodockModuleManifest> modules;

  factory BodockRegistry.fromJson(Map<String, dynamic> json) {
    final rawPresets = json['presets'] as Map<String, dynamic>? ?? const {};
    final presets = <String, BodockPreset>{};
    rawPresets.forEach((key, value) {
      if (value is Map<String, dynamic>) {
        presets[key] = BodockPreset(
          id: key,
          name: value['name'] as String? ?? key,
          modules: (value['modules'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const [],
        );
      }
    });
    final modules = (json['modules'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(BodockModuleManifest.fromJson)
        .toList();
    return BodockRegistry(
      portalUrl: json['portalUrl'] as String? ?? 'https://bodock.web.app',
      cdnBaseUrl: json['cdnBaseUrl'] as String? ?? 'https://bdo.web.app/modules',
      presets: presets,
      modules: modules,
    );
  }
}
