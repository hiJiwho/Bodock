/// Canonical 4-tier BoDockMod (`.BDM`) module tier classification.
///
/// - [system]: Privileged Layer 1A System Modules (`*.sys.BDM`)
/// - [first]:  Official First-Party Flutter Modules (`*.flutter.BDM`, `tier: 'first'`)
/// - [second]: External Second-Party Flutter Modules (`*.flutter.BDM`, `tier: 'second'`)
/// - [third]:  External Third-Party Web Modules (`*.web.BDM`, `tier: 'third'`)
enum BodockTier {
  system,
  first,
  second,
  third;

  /// Canonical `.BDM` package kind for this tier.
  BodockModKind get modKind {
    switch (this) {
      case BodockTier.system:
        return BodockModKind.sys;
      case BodockTier.first:
      case BodockTier.second:
        return BodockModKind.flutter;
      case BodockTier.third:
        return BodockModKind.web;
    }
  }

  /// Canonical file extension including leading dot.
  String get extension => modKind.extension;

  /// Whether this tier has full OS / privileged system access.
  bool get isPrivileged => this == BodockTier.system;

  /// Whether this tier is published officially by Bo-dock (`system` or `first`).
  bool get isOfficial => this == BodockTier.system || this == BodockTier.first;

  /// Whether this tier is an external community module (`second` or `third`).
  bool get isExternal => this == BodockTier.second || this == BodockTier.third;

  /// Parses a tier or legacy layer string into [BodockTier].
  static BodockTier fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'system':
      case 'sys':
      case 'sysmod':
        return BodockTier.system;
      case 'second':
      case 'secondmod':
      case 'second-party':
      case 'second_party':
        return BodockTier.second;
      case 'third':
      case 'thirdmod':
      case 'thirdparty':
      case 'third-party':
      case 'third_party':
      case 'web':
      case 'community':
        return BodockTier.third;
      case 'first':
      case 'firstmod':
      case 'flutter':
      default:
        return BodockTier.first;
    }
  }
}

/// Canonical BoDockMod (`.BDM`) module packaging specification.
///
/// Extension mapping by 4-tier architecture:
/// - System modules (`tier == 'system'`)            -> `*.sys.BDM`
/// - First-party Flutter (`tier == 'first'`)        -> `*.flutter.BDM`
/// - Second-party Flutter (`tier == 'second'`)      -> `*.flutter.BDM`
/// - Third-party Web (`tier == 'third'`)            -> `*.web.BDM`
enum BodockModKind {
  sys,
  flutter,
  web;

  /// Canonical file extension including leading dot.
  String get extension {
    switch (this) {
      case BodockModKind.sys:
        return '.sys.BDM';
      case BodockModKind.flutter:
        return '.flutter.BDM';
      case BodockModKind.web:
        return '.web.BDM';
    }
  }

  /// Default canonical tier identifier for this package kind.
  String get tier {
    switch (this) {
      case BodockModKind.sys:
        return 'system';
      case BodockModKind.flutter:
        return 'first';
      case BodockModKind.web:
        return 'third';
    }
  }

  /// Maps a manifest/store tier string (`system` | `first` | `second` | `third`)
  /// to [BodockModKind].
  static BodockModKind fromTier(String tier) {
    switch (tier.trim().toLowerCase()) {
      case 'system':
      case 'sys':
      case 'sysmod':
        return BodockModKind.sys;
      case 'third':
      case 'thirdmod':
      case 'thirdparty':
      case 'third-party':
      case 'third_party':
      case 'web':
        return BodockModKind.web;
      case 'second':
      case 'secondmod':
      case 'first':
      case 'firstmod':
      case 'flutter':
      default:
        return BodockModKind.flutter;
    }
  }

  /// Parses [BodockModKind] from a module filename or path, or returns `null`
  /// if it does not match a canonical `.BDM` extension.
  static BodockModKind? parseFileName(String fileName) {
    final lower = fileName.trim().toLowerCase();
    // Strip query string / fragment if a URL is passed.
    final clean = lower.split('?').first.split('#').first;
    if (clean.endsWith('.sys.bdm')) return BodockModKind.sys;
    if (clean.endsWith('.flutter.bdm')) return BodockModKind.flutter;
    if (clean.endsWith('.web.bdm')) return BodockModKind.web;
    return null;
  }

  /// Whether [fileName] is a supported BoDockMod package (`.sys.BDM`,
  /// `.flutter.BDM`, `.web.BDM`) or legacy `.bdec` / `.bodock`.
  static bool isSupportedModuleFile(String fileName) {
    if (parseFileName(fileName) != null) return true;
    final clean = fileName.trim().toLowerCase().split('?').first.split('#').first;
    return clean.endsWith('.bdec') || clean.endsWith('.bodock');
  }

  /// Whether [fileName] is specifically a binary `.BDM` / `.bdec` payload
  /// (as opposed to a legacy `.bodock` zip bundle).
  static bool isBdmPackageFile(String fileName) {
    if (parseFileName(fileName) != null) return true;
    final clean = fileName.trim().toLowerCase().split('?').first.split('#').first;
    return clean.endsWith('.bdec') || clean.endsWith('.bdm');
  }

  /// Builds the canonical `.BDM` filename for a module [id].
  String fileNameFor(String id) => '$id$extension';

  /// Builds the A/B slot filename for [slot] (`a` or `b`).
  String slotFileName(String slot) => 'slot_$slot$extension';
}

/// Canonical prefix-free Bo-dock module IDs and backwards-compatible alias
/// resolution for legacy `sys-*` / `mod-*` identifiers.
class BodockModuleIds {
  BodockModuleIds._();

  /// 14 canonical System Module IDs (`*.sys.BDM`).
  static const List<String> systemModules = [
    'store',
    'auth',
    'school',
    'neis',
    'timetable',
    'cloud-core',
    'class-messaging',
    'files-core',
    'scheduler',
    'pen-tools',
    'webview',
    'pdf-viewer',
    'tbp-viewer',
    'office-overlay',
  ];

  /// Canonical First-Party Module IDs (`*.flutter.BDM`).
  static const List<String> firstPartyModules = [
    'clock',
    'meal',
    'assessment',
    'dday',
    'cloud',
    'pendock',
    'files',
    'calendar',
    'random',
    'noise',
    'poll',
    'video',
    'search',
    'teacher-hub',
    'seat-chart',
    'scoreboard',
    'memo',
    'calculator',
    'dictionary',
    'class-msg',
    'meal-call',
  ];

  /// Legacy `sys-*` / `mod-*` IDs mapped to their canonical prefix-free ID.
  static const Map<String, String> legacyToCanonical = {
    // System modules
    'sys-store': 'store',
    'sys-auth': 'auth',
    'sys-school': 'school',
    'sys-neis': 'neis',
    'sys-timetable': 'timetable',
    'sys-comcigan': 'timetable',
    'sys-drive': 'cloud-core',
    'sys-rtdb': 'cloud-core',
    'sys-cloud': 'cloud-core',
    'sys-messaging': 'class-messaging',
    'sys-files': 'files-core',
    'sys-scheduler': 'scheduler',
    'sys-pen-tools': 'pen-tools',
    'second-layer': 'webview',
    'sys-webview': 'webview',
    'sys-pdf': 'pdf-viewer',
    'sys-tbp': 'tbp-viewer',
    'sys-ppt-overlay': 'office-overlay',
    'sys-hwp': 'office-overlay',
    // First-party modules
    'mod-clock': 'clock',
    'mod-timetable': 'timetable',
    'mod-meal': 'meal',
    'mod-assessment': 'assessment',
    'mod-assessment-teacher': 'assessment',
    'timetabledock': 'timetable',
    'taskdock': 'assessment',
    'eatdock': 'meal',
    'eat': 'meal',
    'filesdock': 'files',
    'clouddock': 'cloud',
    'mod-clouddock': 'cloud',
    'drive-manager': 'cloud',
    'mod-drive-manager': 'cloud',
    'drive_manager': 'cloud',
    'mod_drive_manager': 'cloud',
    'drivemanager': 'cloud',
    'mod-drivemanager': 'cloud',
    'teacherdock': 'teacher-hub',
    'mealcalldock': 'meal-call',
    'mealcall': 'meal-call',
    'eatcall': 'meal-call',
    'eat-call': 'meal-call',
    'pen-dock': 'pendock',
    'boardest': 'pendock',
    'whiteboard': 'pendock',
    'mod-dday': 'dday',
    'mod-cloud': 'cloud',
    'mod-pendock': 'pendock',
    'mod-board-tools': 'pendock',
    'mod-filesdock': 'files',
    'mod-files': 'files',
    'mod-calendar': 'calendar',
    'mod-randomdock': 'random',
    'mod-random': 'random',
    'mod-noisedock': 'noise',
    'mod-noise': 'noise',
    'mod-poll': 'poll',
    'mod-video': 'video',
    'mod-search': 'search',
    'mod-teacher': 'teacher-hub',
    'mod-mealcall-teacher': 'meal-call',
    'mod-msgdock-teacher': 'class-msg',
    'msgdock': 'class-msg',
    'classmsg': 'class-msg',
    'msg': 'class-msg',
    'clockdock': 'clock',
    'noisedock': 'noise',
    'randomdock': 'random',
    'calendardock': 'calendar',
    'searchdock': 'search',
    'videodock': 'video',
    'calcdock': 'calculator',
    'board-tools': 'pendock',
    'mod-seat-chart': 'seat-chart',
    'mod-scoreboard': 'scoreboard',
    'team-scoreboard': 'scoreboard',
    'mod-team-scoreboard': 'scoreboard',
    'mod-memo': 'memo',
    'memodock': 'memo',
    'mod-calculator': 'calculator',
    'mod-dictionary': 'dictionary',
  };

  /// Returns the canonical prefix-free ID for [id] (e.g. `'mod-clock'` -> `'clock'`,
  /// `'sys-auth'` -> `'auth'`, `'clock'` -> `'clock'`). Legacy lookups are
  /// case-insensitive; an already-canonical ID keeps its original casing.
  static String canonicalize(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return trimmed;
    final lower = trimmed.toLowerCase();
    final mapped = legacyToCanonical[lower];
    if (mapped != null) return mapped;
    return trimmed;
  }

  /// Returns all known equivalent IDs (original, canonical, and any legacy aliases)
  /// ordered by priority: `[id, canonical, ...legacyAliases]`.
  static List<String> aliasesFor(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return const [];
    final canonical = canonicalize(trimmed);
    final result = <String>[trimmed];
    if (!result.contains(canonical)) {
      result.add(canonical);
    }
    for (final entry in legacyToCanonical.entries) {
      if (entry.value == canonical && !result.contains(entry.key)) {
        result.add(entry.key);
      }
    }
    return result;
  }

  /// Whether [id] refers to a canonical System Module (directly or via legacy alias).
  /// Case-insensitive (`'SCHOOL'`, `'Sys-School'` → `school`).
  static bool isSystemModule(String id) =>
      systemModules.contains(canonicalize(id).toLowerCase());
}
