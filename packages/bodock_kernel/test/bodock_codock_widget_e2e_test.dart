import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildCodockWebBdmZip() {
  final archive = Archive();
  void addText(String name, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  addText(
    'manifest.json',
    jsonEncode({
      'id': 'sample-codock-widget',
      'name': '샘플 위젯',
      'version': '0.9.7',
      'tier': 'third',
      'format': 'web.BDM',
      'entry': 'index.html',
      'hasWidget': true,
      'widget': {
        'id': 'default',
        'name': '샘플 위젯',
        'enabled': true,
        'entry': 'widget.html',
        'defaultSpanX': 2,
        'defaultSpanY': 2,
        'minSpanX': 1,
        'minSpanY': 1,
        'maxSpanX': 6,
        'maxSpanY': 6,
        'refreshSec': 300,
      },
    }),
  );
  addText(
    'index.html',
    '<!DOCTYPE html><html><head><link rel="stylesheet" href="./styles.css"></head>'
        '<body><h1>Full App</h1><script src="./main.js"></script></body></html>',
  );
  addText('styles.css', 'body { color: #111; }');
  addText(
    'widget.html',
    '<!DOCTYPE html><html><head><link rel="stylesheet" href="./widget.css">'
        '<script>window.__BODOCK_WIDGET_MODE__=true;</script></head>'
        '<body><div class="w">Home Widget Card</div><script src="./main.js"></script></body></html>',
  );
  addText('widget.css', '.w { border-radius: 16px; }');
  addText('main.js', 'console.log("codock-widget-ready");');

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('Codock -> Bo-dock home widget E2E reception', () {
    test('parses Codock manifest widget spec with 6x6 max span defaults', () {
      final manifest = BodockModuleManifest.fromJson({
        'id': 'sample-codock-widget',
        'name': '샘플 위젯',
        'version': '0.9.7',
        'tier': 'third',
        'format': 'web.BDM',
        'entry': 'index.html',
        'hasWidget': true,
        'widget': {
          'enabled': true,
          'entry': 'widget.html',
          'defaultSpanX': 2,
          'defaultSpanY': 2,
        },
      });
      expect(manifest.hasWidget, isTrue);
      expect(manifest.widget?.entry, 'widget.html');
      expect(manifest.widget?.maxSpanX, 6);
      expect(manifest.widget?.maxSpanY, 6);
    });

    test(
      'buildWebBdmRuntimePayloadBytes extracts both index.html and widget.html with inlined CSS/JS',
      () {
        final zipBytes = _buildCodockWebBdmZip();
        final manifest = BodockModuleManifest.fromJson({
          'id': 'sample-codock-widget',
          'name': '샘플 위젯',
          'version': '0.9.7',
          'tier': 'third',
          'format': 'web.BDM',
          'entry': 'index.html',
          'hasWidget': true,
          'widget': {
            'enabled': true,
            'entry': 'widget.html',
            'defaultSpanX': 2,
            'defaultSpanY': 2,
            'maxSpanX': 6,
            'maxSpanY': 6,
          },
        });

        final payloadBytes = BodockModuleManager.buildWebBdmRuntimePayloadBytes(
          manifest,
          zipBytes,
        );
        final decoded =
            jsonDecode(utf8.decode(payloadBytes)) as Map<String, dynamic>;

        expect(decoded['widgetEntry'], 'widget.html');
        expect(decoded['html'], contains('Full App'));
        expect(decoded['html'], contains('color: #111'));
        expect(decoded['widgetHtml'], isNotNull);
        expect(decoded['widgetHtml'], contains('Home Widget Card'));
        expect(decoded['widgetHtml'], contains('border-radius: 16px'));
        expect(decoded['widgetHtml'], contains('__BODOCK_WIDGET_MODE__=true'));
        expect(decoded['widgetHtml'], contains('codock-widget-ready'));
      },
    );
  });
}
