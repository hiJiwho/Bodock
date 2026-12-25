import 'dart:math' as math;
import 'dart:ui';

import '../evc/bodock_bdm_spec.dart';

/// Minimum logical dimensions for a native OS module sub-window.
const double kBodockSubWindowMinWidth = 960.0;
const double kBodockSubWindowMinHeight = 640.0;

/// Maximum fraction of the screen work area a native OS module sub-window may occupy.
const double kBodockSubWindowMaxScreenFraction = 0.90;

/// Returns a module-scoped `SharedPreferences` key (`modwin_<id>_<suffix>`)
/// so concurrent sub-window processes never collide on global preference keys.
String bodockSubWindowPrefKey(String moduleId, String suffix) {
  final canonical = BodockModuleIds.canonicalize(moduleId.trim())
      .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  return 'modwin_${canonical}_$suffix';
}

/// Clamps [desired] size to at least [kBodockSubWindowMinWidth]×[kBodockSubWindowMinHeight]
/// (capped by 90% of [screenSize] on smaller displays) and at most 90% of [screenSize].
Size clampBodockSubWindowSize(Size desired, Size screenSize) {
  final maxW = screenSize.width > 0
      ? screenSize.width * kBodockSubWindowMaxScreenFraction
      : 1600.0;
  final maxH = screenSize.height > 0
      ? screenSize.height * kBodockSubWindowMaxScreenFraction
      : 1000.0;
  final minW = math.min(kBodockSubWindowMinWidth, maxW);
  final minH = math.min(kBodockSubWindowMinHeight, maxH);

  final w = desired.width.clamp(minW, maxW).toDouble();
  final h = desired.height.clamp(minH, maxH).toDouble();
  return Size(w, h);
}

/// Default initial size for a native OS module sub-window.
Size defaultBodockSubWindowSize(Size screenSize) {
  final desired = Size(
    math.min(1280.0, screenSize.width * 0.82),
    math.min(860.0, screenSize.height * 0.82),
  );
  return clampBodockSubWindowSize(desired, screenSize);
}

/// Parsed command-line arguments for launching a standalone Bo-dock module OS window.
///
/// Supported arguments:
/// - `--module=<id>` (required to activate sub-window mode)
/// - `--role=<role>` (optional, e.g. `class`, `teacher`, `classroom`)
/// - `--bare=1` (optional, defaults to `true` when launching from host)
/// - `--title=<displayTitle>` (optional initial title override)
/// - `--url=<url>` (optional URL parameter for URL-only / second-layer modules)
class BodockSubWindowArgs {
  const BodockSubWindowArgs({
    required this.moduleId,
    this.role,
    this.bare = true,
    this.title,
    this.url,
  });

  final String moduleId;
  final String? role;
  final bool bare;
  final String? title;
  final String? url;

  /// Canonicalized module identifier.
  String get canonicalModuleId => BodockModuleIds.canonicalize(moduleId.trim());

  /// Module-scoped geometry preference key (`modwin_<id>_geometry_v1`).
  String get geometryPrefKey => bodockSubWindowPrefKey(moduleId, 'geometry_v1');

  /// Parses [args] and returns a [BodockSubWindowArgs] when `--module=<id>` is present,
  /// or `null` when the process should boot into the normal launcher shell.
  static BodockSubWindowArgs? tryParse(List<String> args) {
    String? moduleId;
    String? role;
    var bare = false;
    String? title;
    String? url;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i].trim();
      if (arg.startsWith('--module=')) {
        moduleId = arg.substring('--module='.length).trim();
      } else if (arg == '--module' && i + 1 < args.length) {
        moduleId = args[++i].trim();
      } else if (arg.startsWith('--role=')) {
        role = arg.substring('--role='.length).trim();
      } else if (arg == '--role' && i + 1 < args.length) {
        role = args[++i].trim();
      } else if (arg == '--bare') {
        bare = true;
      } else if (arg.startsWith('--bare=')) {
        final raw = arg.substring('--bare='.length).trim().toLowerCase();
        bare = raw == '1' || raw == 'true' || raw == 'yes';
      } else if (arg.startsWith('--title=')) {
        title = arg.substring('--title='.length).trim();
      } else if (arg == '--title' && i + 1 < args.length) {
        title = args[++i].trim();
      } else if (arg.startsWith('--url=')) {
        url = arg.substring('--url='.length).trim();
      } else if (arg == '--url' && i + 1 < args.length) {
        url = args[++i].trim();
      }
    }

    final cleanModuleId = moduleId == null ? '' : _sanitizeCliValue(moduleId);
    if (cleanModuleId.isEmpty) {
      return null;
    }
    final cleanRole = role == null ? '' : _sanitizeCliValue(role);
    final cleanTitle = title == null ? '' : _sanitizeCliValue(title);
    final cleanUrl = url == null ? '' : _sanitizeCliValue(url);
    final safeUrl =
        (cleanUrl.isNotEmpty && _isAllowedSubWindowUrl(cleanUrl)) ? cleanUrl : null;

    return BodockSubWindowArgs(
      moduleId: cleanModuleId,
      role: cleanRole.isEmpty ? null : cleanRole,
      bare: bare,
      title: cleanTitle.isEmpty ? null : cleanTitle,
      url: safeUrl,
    );
  }

  static String _sanitizeCliValue(String value) =>
      value.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();

  static bool _isAllowedSubWindowUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') &&
        uri.host.trim().isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  /// Serializes into CLI arguments for `Process.start(Platform.resolvedExecutable, ...)`.
  List<String> toCliArgs() {
    final safeModule = _sanitizeCliValue(moduleId);
    final result = <String>['--module=$safeModule'];
    if (role != null) {
      final safeRole = _sanitizeCliValue(role!);
      if (safeRole.isNotEmpty) {
        result.add('--role=$safeRole');
      }
    }
    if (bare) {
      result.add('--bare=1');
    }
    if (title != null) {
      final safeTitle = _sanitizeCliValue(title!);
      if (safeTitle.isNotEmpty) {
        result.add('--title=$safeTitle');
      }
    }
    if (url != null) {
      final safeUrl = _sanitizeCliValue(url!);
      if (safeUrl.isNotEmpty && _isAllowedSubWindowUrl(safeUrl)) {
        result.add('--url=$safeUrl');
      }
    }
    return result;
  }
}
