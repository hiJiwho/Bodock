bool get supportsBrowserDownload => false;

Future<bool> triggerBrowserDownload({
  required String filename,
  required String content,
  required String mimeType,
}) async {
  return false;
}
