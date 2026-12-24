import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Hosting HTML XSS escaping hardening', () {
    late Directory repoRoot;

    setUpAll(() {
      repoRoot = Directory.current.path.endsWith('bodock_kernel')
          ? Directory.current.parent.parent
          : Directory.current;
    });

    test('hosting/clouddock/connect/index.html escapes dynamic values passed to setStatus', () {
      final html = File('${repoRoot.path}/hosting/clouddock/connect/index.html')
          .readAsStringSync();

      expect(html, contains('function escapeHtml(value)'));
      expect(html, contains(r'${escapeHtml(signed.teacherName)}'));
      expect(html, contains(r'${escapeHtml(decoded.cloudId)}'));
      expect(html, contains(r'${escapeHtml(decoded.minuteBucket)}'));
      expect(html, contains('escapeHtml(err && err.message'));
      expect(html.contains(r'${signed.teacherName}'), isFalse);
    });

    test('hosting/bdm/index.html escapes timetable cell and URL-derived classCode input values', () {
      final html =
          File('${repoRoot.path}/hosting/bdm/index.html').readAsStringSync();

      expect(html, contains('function escapeHtml(value)'));
      expect(html, contains('const safeVal = escapeHtml(val);'));
      expect(html, contains(r'value="${escapeHtml(defOffice)}"'));
      expect(html, contains(r'value="${escapeHtml(defSchool)}"'));
      expect(html, contains(r'value="${escapeHtml(defGrade)}"'));
      expect(html, contains(r'value="${escapeHtml(defClass)}"'));
    });

    test('hosting/boteach/index.html escapes registry metadata in innerHTML templates', () {
      final html = File('${repoRoot.path}/hosting/boteach/index.html')
          .readAsStringSync();

      expect(html, contains('function escapeHtml(value)'));
      expect(html, contains(r'${escapeHtml(data.schemaVersion || 3)}'));
      expect(html, contains('const safeId = escapeHtml(id);'));
      expect(html, contains(r'${escapeHtml(m.name)}'));
      expect(html, contains(r'${escapeHtml(m.icon || '));
      expect(html, contains(r'${escapeHtml(m.color || '));
    });
  });
}
