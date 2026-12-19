import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildSampleWebBdmZip({
  required String indexHtml,
  String? widgetHtml,
}) {
  final archive = Archive()
    ..addFile(
      ArchiveFile(
        'index.html',
        utf8.encode(indexHtml).length,
        utf8.encode(indexHtml),
      ),
    );
  if (widgetHtml != null) {
    final wBytes = utf8.encode(widgetHtml);
    archive.addFile(ArchiveFile('widget.html', wBytes.length, wBytes));
  }
  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}

void main() {
  group('Web .web.BDM widgetHtml extraction & BodockModuleView resolution', () {
    test('extractWidgetHtmlFromWebBdmBytes extracts widget.html and resolveWebStoredHtml prioritizes it in widget mode', () {
      const manifest = BodockModuleManifest(
        id: 'codock-timer',
        name: '코독 타이머',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        entry: 'index.html',
        format: 'web.BDM',
        hasWidgetFlag: true,
        widget: BodockWidgetSpec(
          enabled: true,
          entry: 'widget.html',
          defaultSpanX: 2,
          defaultSpanY: 2,
        ),
      );

      final zipBytes = _buildSampleWebBdmZip(
        indexHtml: '<!doctype html><html><body>FULL APP</body></html>',
        widgetHtml: '<!doctype html><html><body>WIDGET CARD</body></html>',
      );

      final html = BodockModuleManager.extractInlineHtmlFromWebBdmBytes(zipBytes);
      final widgetHtml =
          BodockModuleManager.extractWidgetHtmlFromWebBdmBytes(manifest, zipBytes);

      expect(html, contains('FULL APP'));
      expect(widgetHtml, contains('WIDGET CARD'));

      final stored = <String, Object?>{
        'id': manifest.id,
        'html': html,
        'widgetHtml': widgetHtml,
      };
      expect(
        BodockModuleView.resolveWebStoredHtml(stored, isWidgetMode: true),
        contains('WIDGET CARD'),
      );
      expect(
        BodockModuleView.resolveWebStoredHtml(stored, isWidgetMode: false),
        contains('FULL APP'),
      );
    });

    test('falls back cleanly to index.html when widget.entry is index.html and widget.html is absent', () {
      const manifest = BodockModuleManifest(
        id: 'codock-empty-widget',
        name: '빈 위젯 앱',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        entry: 'index.html',
        format: 'web.BDM',
        hasWidgetFlag: true,
        widget: BodockWidgetSpec(
          enabled: true,
          entry: 'index.html',
          defaultSpanX: 2,
          defaultSpanY: 2,
        ),
      );

      final zipBytes = _buildSampleWebBdmZip(
        indexHtml: '<!doctype html><html><body>APP FALLBACK</body></html>',
      );

      final html = BodockModuleManager.extractInlineHtmlFromWebBdmBytes(zipBytes);
      final widgetHtml =
          BodockModuleManager.extractWidgetHtmlFromWebBdmBytes(manifest, zipBytes);

      expect(html, contains('APP FALLBACK'));
      expect(widgetHtml, isNull);
      expect(
        BodockModuleView.resolveWebStoredHtml({'html': html}, isWidgetMode: true),
        contains('APP FALLBACK'),
      );
    });
  });
}
