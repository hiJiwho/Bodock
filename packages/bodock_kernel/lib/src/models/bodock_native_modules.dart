/// Shared classification and ID normalization for first-party modules that ship
/// complete native Dart UIs inside the Bo-dock shell.
///
/// Used by both [BodockModuleView] (in-app rendering) and web popup routing
/// ([BodockModuleLauncher] / `bodockWebModulePopupUrl`) so native-integrated
/// modules such as TimetableDock are never routed to external
/// `*.sys.mod.bodock.753210.xyz` hosts.
library;

import '../runtime/bodock_domains.dart';

/// Canonical set of normalized module IDs that render natively in Dart via
/// `BodockIntegratedModuleView` rather than external `.sys.mod` hosts or
/// incomplete `.BDM` scaffolds.
const Set<String> bodockNativeIntegratedModuleIds = <String>{
  'clock',
  'clockdock',
  'timer',
  'timetable',
  'timetabledock',
  'assessment',
  'taskdock',
  'meal',
  'eat',
  'eatdock',
  'meal-call',
  'mealcall',
  'eat-call',
  'eatcall',
  'mealcalldock',
  'class-msg',
  'msgdock',
  'teacher',
  'teacherdock',
  'teacher-hub',
  'pendock',
  'pen-dock',
  'board-tools',
  'boardest',
  'whiteboard',
  'cloud',
  'clouddock',
  'files',
  'drive-manager',
  'filesdock',
  'random',
  'randomdock',
  'noise',
  'noisedock',
  'calendar',
  'calendardock',
  'memo',
  'memodock',
  'search',
  'searchdock',
  'video',
  'videodock',
};

/// Normalizes [rawId] for native-integrated module lookup:
/// trims whitespace, lowercases, strips a leading `mod-`, `sys-`, or `first-`
/// prefix, and strips a trailing `-teacher`, `-student`, or `-class` suffix.
String bodockNormalizeNativeModuleId(String rawId) {
  return rawId
      .trim()
      .toLowerCase()
      .replaceFirst(RegExp(r'^(mod-|sys-|first-)'), '')
      .replaceAll(RegExp(r'-(teacher|student|class)$'), '');
}

/// Returns `true` when [rawId] resolves to a first-party native-integrated
/// module listed in [bodockNativeIntegratedModuleIds].
bool bodockIsNativeIntegratedModule(String rawId) {
  return bodockNativeIntegratedModuleIds.contains(
    bodockNormalizeNativeModuleId(rawId),
  );
}

/// Normalized module IDs that serve standalone HTML web pages when opened via
/// direct module links (`*.mod.bodock.753210.xyz`, `{app}.first.mod...`).
const Set<String> bodockStandaloneMealHtmlIds = <String>{
  'meal',
  'eat',
  'eatdock',
  'meal-call',
  'mealcall',
  'eat-call',
  'eatcall',
  'mealcalldock',
};

const Set<String> bodockStandaloneMsgHtmlIds = <String>{
  'class-msg',
  'msgdock',
  'msg',
};

/// System modules that run purely as Dart / L0 Syscall APIs (no external web
/// or iframe page; OOBE is also Flutter-native only).
const Set<String> bodockSystemApiOnlyModuleIds = <String>{
  'oobe',
  'auth',
  'class-messaging',
  'cloud-core',
  'files-core',
  'neis',
  'office-overlay',
  'pdf-viewer',
  'pen-tools',
  'scheduler',
  'school',
  'tbp-viewer',
  'webview',
  'rtdb',
  'storage',
  'store',
  'drive',
};

/// Returns the standalone HTML web URL when [rawId] is a Meal/MealCall or
/// MsgDock direct link; returns `null` for all other modules.
String? bodockStandaloneHtmlModuleUrl(String rawId) {
  final norm = bodockNormalizeNativeModuleId(rawId);
  if (bodockStandaloneMealHtmlIds.contains(norm)) {
    return BodockDomains.standaloneMealModuleUrl;
  }
  if (bodockStandaloneMsgHtmlIds.contains(norm)) {
    return BodockDomains.standaloneMsgDockModuleUrl;
  }
  return null;
}

/// Returns `true` when [rawId] is an API-only system module (or Flutter-native
/// OOBE) that must never open as an external `*.sys.mod` web/iframe page.
bool bodockIsSystemApiOnlyModule(String rawId) {
  final norm = bodockNormalizeNativeModuleId(rawId);
  return bodockSystemApiOnlyModuleIds.contains(norm);
}

/// Resolves a direct external module link (`*.mod.bodock.753210.xyz` etc.):
/// - System modules & OOBE -> `''` (API-only / Flutter-native only)
/// - Meal/MealCall & MsgDock -> standalone HTML web version (`bodock.web.app`)
/// - General modules -> `https://bodock-class-753210.web.app/?module=<id>`
String bodockResolveDirectModuleLink(String rawId) {
  final norm = bodockNormalizeNativeModuleId(rawId);
  if (norm.isEmpty || bodockIsSystemApiOnlyModule(norm)) {
    return '';
  }
  final htmlUrl = bodockStandaloneHtmlModuleUrl(norm);
  if (htmlUrl != null) return htmlUrl;
  return BodockDomains.moduleWebUrl(norm);
}
