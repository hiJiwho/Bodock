/// Shared classification and ID normalization for first-party modules that ship
/// complete native Dart UIs inside the Bo-dock shell.
///
/// Used by both [BodockModuleView] (in-app rendering) and web popup routing
/// ([BodockModuleLauncher] / `bodockWebModulePopupUrl`) so native-integrated
/// modules such as TimetableDock are never routed to external
/// `*.sys.mod.bodock.753210.xyz` hosts.
library;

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
