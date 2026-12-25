/// Single source of truth for Bo-dock's default Firebase Realtime Database URL.
///
/// Shared across:
/// - `BodockModuleManager` (`sys-rtdb`, classroom alert polling/SSE, CloudDock QR)
/// - `BodockTimetableAdjustmentService`, `BodockSpecialRoomService`,
///   `BodockMealVoteService` (`teacher_parity_service.dart`)
///
/// NOTE: Keep this value synchronized with the Firebase project where
/// `database.rules.json` is deployed (see `docs/RTDB_RULES_DEPLOYMENT.md`).
const String kBodockDefaultRtdbBaseUrl =
    'https://jiwhosboardest-default-rtdb.firebaseio.com';

/// Optional Firebase Web API key supplied at build time via
/// `--dart-define=BODOCK_FIREBASE_API_KEY=<key>` for automatic hidden classroom
/// Firebase Auth ID token issuance (`BodockClassroomIdentityService`).
const String kBodockFirebaseApiKey = String.fromEnvironment(
  'BODOCK_FIREBASE_API_KEY',
);

/// Builds a Firebase RTDB REST URI for [path] under [baseUrl], appending
/// `?auth=<idToken>` when [idToken] is non-empty.
///
/// R36 (BDK-R36-N7): Rejects path-traversal segments (`.` / `..`) and query/fragment
/// injection (`?` / `#`) in [path].
Uri buildBodockRtdbUri(
  String baseUrl,
  String path, {
  String? idToken,
}) {
  final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  var cleanPath = path.trim().replaceAll(RegExp(r'^/+|/+$'), '');
  if (cleanPath.contains('?') ||
      cleanPath.contains('#') ||
      cleanPath.contains('\\')) {
    throw ArgumentError.value(
      path,
      'path',
      'RTDB path must not contain ?, #, or backslashes',
    );
  }
  final segments = cleanPath.split('/');
  for (final seg in segments) {
    if (seg == '.' || seg == '..') {
      throw ArgumentError.value(
        path,
        'path',
        'RTDB path must not contain traversal segments',
      );
    }
  }
  if (!cleanPath.endsWith('.json')) {
    cleanPath = '$cleanPath.json';
  }
  final baseUri = Uri.parse('$cleanBase/$cleanPath');
  final token = idToken?.trim();
  if (token == null || token.isEmpty) {
    return baseUri;
  }
  return baseUri.replace(
    queryParameters: <String, String>{
      ...baseUri.queryParameters,
      'auth': token,
    },
  );
}

/// String convenience wrapper around [buildBodockRtdbUri].
String buildBodockRtdbUrl(
  String baseUrl,
  String path, {
  String? idToken,
}) =>
    buildBodockRtdbUri(baseUrl, path, idToken: idToken).toString();
