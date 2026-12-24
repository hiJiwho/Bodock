import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bdo/index.html').existsSync() &&
        File('${dir.path}/hosting/bdo/pdf-pen/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

void main() {
  late Directory root;

  setUpAll(() {
    root = _findRepoRoot();
  });

  group('hosting/bdo/index.html DOM & session hardening', () {
    late String html;

    setUpAll(() {
      html = File('${root.path}/hosting/bdo/index.html').readAsStringSync();
    });

    test('avoids innerHTML and creates widget iframes via DOM API with no-referrer', () {
      expect(html, isNot(contains('.innerHTML')));
      expect(html, contains("document.createElement('iframe')"));
      expect(html, contains("iframe.referrerPolicy = 'no-referrer'"));
    });

    test('validates session roles and school/class inputs before saving', () {
      expect(html, contains('VALID_ROLES'));
      expect(html, contains('SAFE_SCHOOL_ID_RE'));
      expect(html, contains('SAFE_CLASS_NUM_RE'));
      expect(html, contains('function validateClassInputs'));
    });

    test('guards localStorage write and clear operations', () {
      expect(html, contains('try { localStorage.setItem(STORAGE_KEY'));
      expect(html, contains('try { localStorage.removeItem(STORAGE_KEY)'));
    });
  });

  group('hosting/bdo/pdf-pen/index.html size & lifecycle hardening', () {
    late String html;

    setUpAll(() {
      html = File('${root.path}/hosting/bdo/pdf-pen/index.html').readAsStringSync();
    });

    test('enforces 64MB PDF file size cap before arrayBuffer()', () {
      expect(html, contains('const MAX_PDF_BYTES = 64 * 1024 * 1024;'));
      expect(html, contains('if (f.size > MAX_PDF_BYTES)'));
    });

    test('destroys previous pdfDoc, guards concurrent renderAll, and avoids innerHTML', () {
      expect(html, contains('pdfDoc.destroy()'));
      expect(html, contains('const seq = ++renderSeq;'));
      expect(html, contains('if (seq !== renderSeq) return;'));
      expect(html, isNot(contains('.innerHTML')));
    });
  });
}
