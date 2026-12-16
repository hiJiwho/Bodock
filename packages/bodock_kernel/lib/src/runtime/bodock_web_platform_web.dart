// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:ui_web' as ui_web;
import 'package:flutter/widgets.dart';

final Set<String> _registeredViews = <String>{};

/// Navigates the current browser tab to [url] (used for real Web Google OAuth redirect).
void bodockWebNavigate(String url) {
  html.window.location.assign(url);
}

/// Embeds a live module directly inside the Flutter Web Launcher3 window via HtmlElementView.
Widget bodockWebEmbedIframe(String url, String viewId) {
  final safeViewId = 'bodock-mod-frame-$viewId-${url.hashCode}';
  if (!_registeredViews.contains(safeViewId)) {
    _registeredViews.add(safeViewId);
    ui_web.platformViewRegistry.registerViewFactory(safeViewId, (int _) {
      final iframe = html.IFrameElement()
        ..src = url
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%'
        ..allow = 'clipboard-read; clipboard-write; microphone; camera';
      return iframe;
    });
  }
  return HtmlElementView(viewType: safeViewId);
}
