/// Single source of truth for Bo-dock's default Firebase Realtime Database URL.
///
/// Shared across:
/// - `BodockModuleManager` (`sys-rtdb`, classroom alert polling/SSE, CloudDock QR)
/// - `BodockTimetableAdjustmentService`, `BodockSpecialRoomService`,
///   `BodockMealVoteService` (`teacher_parity_service.dart`)
/// - `TeacherConsoleConstants.rtdbBaseUrl` (`apps/bodock_teacher_web`)
///
/// NOTE: Keep this value synchronized with the Firebase project where
/// `database.rules.json` is deployed (see `docs/RTDB_RULES_DEPLOYMENT.md`).
const String kBodockDefaultRtdbBaseUrl =
    'https://jiwhosboardest-default-rtdb.firebaseio.com';
