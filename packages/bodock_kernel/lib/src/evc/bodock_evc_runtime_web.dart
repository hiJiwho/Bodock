// Web entry point for the Bo-dock `dart_eval` EVC runtime.
//
// Re-exports the full [BodockEvcRuntime] (backed by web-safe `dart_eval` +
// `flutter_eval` overrides in `third_party/`) so Web `.BDM` modules (`buildRoot`)
// and home screen widgets (`buildWidget`) execute with full Flutter widget
// parity alongside desktop and mobile.
export 'bodock_evc_runtime.dart';
