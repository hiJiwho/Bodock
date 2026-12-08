/// Canonical BoDockMod (`.BDM`) module packaging specification.
///
/// Extension mapping by module tier:
/// - System modules (`tier == 'system'`)       -> `*.sys.BDM`
/// - First-party Flutter/EVC (`tier == 'first'`) -> `*.flutter.BDM`
/// - Second-party Web (`tier == 'second'`)     -> `*.web.BDM`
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

  /// Canonical tier identifier used in manifests and A/B slot storage.
  String get tier {
    switch (this) {
      case BodockModKind.sys:
        return 'system';
      case BodockModKind.flutter:
        return 'first';
      case BodockModKind.web:
        return 'second';
    }
  }

  /// Maps a manifest/store tier string (`system` | `first` | `second`) to [BodockModKind].
  static BodockModKind fromTier(String tier) {
    switch (tier.trim().toLowerCase()) {
      case 'system':
      case 'sys':
        return BodockModKind.sys;
      case 'second':
      case 'web':
      case 'third':
        return BodockModKind.web;
      case 'first':
      case 'flutter':
      default:
        return BodockModKind.flutter;
    }
  }

  /// Parses [BodockModKind] from a module filename or path, or returns `null`
  /// if it does not match a canonical `.BDM` extension.
  static BodockModKind? parseFileName(String fileName) {
    final lower = fileName.trim().toLowerCase();
    if (lower.endsWith('.sys.bdm')) return BodockModKind.sys;
    if (lower.endsWith('.flutter.bdm')) return BodockModKind.flutter;
    if (lower.endsWith('.web.bdm')) return BodockModKind.web;
    return null;
  }

  /// Whether [fileName] is a supported BoDockMod package (`.sys.BDM`,
  /// `.flutter.BDM`, `.web.BDM`) or legacy `.bdec` / `.bodock`.
  static bool isSupportedModuleFile(String fileName) {
    if (parseFileName(fileName) != null) return true;
    final lower = fileName.trim().toLowerCase();
    return lower.endsWith('.bdec') || lower.endsWith('.bodock');
  }

  /// Builds the canonical `.BDM` filename for a module [id].
  String fileNameFor(String id) => '$id$extension';

  /// Builds the A/B slot filename for [slot] (`a` or `b`).
  String slotFileName(String slot) => 'slot_$slot$extension';
}
