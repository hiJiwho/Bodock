import '../ui/bodock_tbp_package_stub.dart' show BodockTbpPackageInfo;

/// Result of creating a local `.tbp` folder (and optional `.bsttbp` Store
/// Level 0 ZIP archive) via [BodockTbpStorageService.createTbpPackage].
class BodockTbpCreateResult {
  const BodockTbpCreateResult({
    required this.id,
    required this.title,
    required this.webUrl,
    required this.pageTurnMode,
    required this.folderPath,
    this.archivePath,
    this.grade,
  });

  final String id;
  final String title;
  final String webUrl;
  final String pageTurnMode;
  final String folderPath;
  final String? archivePath;
  final int? grade;

  /// Primary path to open in [BodockTbpViewerDialog] (archive if packaged,
  /// otherwise `.tbp` folder).
  String get primaryPath =>
      (archivePath != null && archivePath!.isNotEmpty) ? archivePath! : folderPath;
}

Future<BodockTbpPackageInfo?> loadTbpPackageStorageImpl(String path) async =>
    null;

Future<BodockTbpCreateResult?> createTbpPackageStorageImpl({
  required String id,
  required String title,
  required String webUrl,
  required String targetDir,
  required String pageTurnMode,
  int? grade,
  bool packageAsBstTbp = false,
}) async =>
    null;

Future<bool> packageBstTbpStorageImpl({
  required String sourceFolderPath,
  required String outputBstTbpPath,
}) async =>
    false;

Future<String?> loadTbpStrokeJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  String? classId,
}) async =>
    null;

Future<void> saveTbpStrokeJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  String? classId,
  required String strokeJson,
}) async {}

Future<List<Map<String, dynamic>>> loadTbpHotspotsJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
}) async =>
    const <Map<String, dynamic>>[];

Future<void> saveTbpHotspotsJsonStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  required List<Map<String, dynamic>> hotspots,
}) async {}

Future<bool> checkExistingTbpDownloadStorageImpl({
  required String tbpFolderPath,
  required String dHash,
  required String filename,
}) async =>
    false;

Future<int> cleanupOldTbpExtractCacheStorageImpl({
  Duration maxAge = const Duration(days: 1),
}) async =>
    0;

Future<String?> resolveDefaultTbpTargetDirImpl() async => null;
