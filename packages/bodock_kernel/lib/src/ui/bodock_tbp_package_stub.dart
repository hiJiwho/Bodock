import 'package:http/http.dart' as http;

/// Parsed metadata and resolved `webUrl` extracted from a local `.tbp` /
/// `.bsttbp` package directory, ZIP archive, or JSON descriptor.
class BodockTbpPackageInfo {
  const BodockTbpPackageInfo({
    required this.webUrl,
    required this.folderPath,
    this.title,
    this.metadata = const <String, dynamic>{},
  });

  final String webUrl;
  final String folderPath;
  final String? title;
  final Map<String, dynamic> metadata;
}

/// Outcome status of handling a WebView `downloadRequest` message.
enum BodockTbpDownloadStatus {
  cached,
  downloaded,
  external,
  failed,
}

/// Result returned after intercepting a textbook download request.
class BodockTbpDownloadResult {
  const BodockTbpDownloadResult({
    required this.status,
    required this.filename,
    required this.url,
    this.filePath,
    this.error,
  });

  final BodockTbpDownloadStatus status;
  final String filename;
  final String url;
  final String? filePath;
  final String? error;

  bool get opensInternally =>
      (status == BodockTbpDownloadStatus.cached ||
          status == BodockTbpDownloadStatus.downloaded) &&
      filePath != null &&
      filePath!.isNotEmpty;
}

/// Web stub: local `.tbp` package extraction is desktop-only.
Future<BodockTbpPackageInfo?> resolveTbpPackageInfoImpl(
  String pathOrDescriptor,
) async {
  return null;
}

/// Web stub: local download caching is desktop-only.
Future<BodockTbpDownloadResult> handleTbpDownloadRequestImpl({
  required String tbpFolderPath,
  required String currentDhash,
  required String downloadUrl,
  required String filename,
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
}) async {
  return BodockTbpDownloadResult(
    status: BodockTbpDownloadStatus.external,
    filename: filename,
    url: downloadUrl,
  );
}

/// Web stub: reads image bytes from a local file path (unavailable on Web).
Future<List<int>?> readLocalTbpFileBytesImpl(String filePath) async => null;
