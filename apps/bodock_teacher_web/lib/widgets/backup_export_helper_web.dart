// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:convert';
import 'dart:html' as html;

bool get supportsBrowserDownload => true;

Future<bool> triggerBrowserDownload({
  required String filename,
  required String content,
  required String mimeType,
}) async {
  try {
    final encoded = base64Encode(utf8.encode(content));
    final anchor = html.AnchorElement(
      href: 'data:$mimeType;charset=utf-8;base64,$encoded',
    )
      ..download = filename
      ..style.display = 'none';
    html.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    return true;
  } catch (_) {
    return false;
  }
}
