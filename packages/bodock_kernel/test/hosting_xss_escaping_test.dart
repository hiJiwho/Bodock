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
      expect(
        RegExp(r'on(click|input|change|submit)="[^"]*\$\{').hasMatch(html),
        isFalse,
      );
    });

    test('hosting/bdm/index.html escapes timetable and meal URL-derived input values', () {
      final html =
          File('${repoRoot.path}/hosting/bdm/index.html').readAsStringSync();

      expect(html, contains('function escapeHtml(value)'));
      expect(html, contains('const safeVal = escapeHtml(val);'));
      expect(html, contains(r'value="${escapeHtml(defOffice)}"'));
      expect(html, contains(r'value="${escapeHtml(defSchool)}"'));
      expect(html, contains(r'value="${escapeHtml(defGrade)}"'));
      expect(html, contains(r'value="${escapeHtml(defClass)}"'));
      expect(html, contains(r'value="${escapeHtml(office)}"'));
      expect(html, contains(r'value="${escapeHtml(school)}"'));
      expect(html.contains(r'value="${office}"'), isFalse);
      expect(html.contains(r'value="${school}"'), isFalse);
      expect(
        RegExp(r'on(click|input|change|submit)="[^"]*\$\{').hasMatch(html),
        isFalse,
      );
    });

    test('hosting/boteach/index.html escapes registry metadata in innerHTML templates', () {
      final f = File('${repoRoot.path}/hosting/boteach/index.html');
      if (!f.existsSync()) return;
      final html = f.readAsStringSync();

      expect(html, contains('function escapeHtml(value)'));
      expect(html, contains(r'${escapeHtml(data.schemaVersion || 3)}'));
      expect(html, contains('const safeId = escapeHtml(id);'));
      expect(html, contains('const safeId = escapeHtml(m.id);'));
      expect(html, contains('const safeHrefId = escapeHtml(encodeURIComponent(m.id));'));
      expect(html, contains(r'${escapeHtml(m.name)}'));
      expect(html, contains(r'${escapeHtml(m.description || '));
      expect(html, contains(r'${escapeHtml(m.icon || '));
      expect(html, contains(r'${escapeHtml(sanitizeHexColor(m.color'));
      expect(html, contains(r'${escapeHtml(m.tier || '));
      expect(html, contains(r'${escapeHtml(m.format || '));
      expect(html, contains(r'${escapeHtml(m.version || '));
      expect(html, contains(r'value="${escapeHtml(catalogQuery)}"'));
      expect(html, contains(r'${escapeHtml(a.subject)}'));
      expect(html, contains(r'${escapeHtml(a.title)}'));
      expect(html, contains(r'${escapeHtml(a.target)}'));
      expect(html, contains(r'${escapeHtml(a.due)}'));
      expect(html.contains(r'<h4>${m.name}</h4>'), isFalse);
      expect(html.contains(r'<p>${m.description || '), isFalse);
      expect(html.contains(r'href="boteach://module/${m.id}"'), isFalse);
      expect(html.contains(r'<strong>${m.name}</strong>'), isFalse);
      expect(html.contains(r'(${m.id})</h4>'), isFalse);
      expect(html.contains(r'버전 v${m.version || '), isFalse);
      expect(html.contains(r'포맷 ${m.format || '), isFalse);
    });

    test('hosting/boteach/index.html avoids interpolated inline event handlers and uses delegation', () {
      final f = File('${repoRoot.path}/hosting/boteach/index.html');
      if (!f.existsSync()) return;
      final html = f.readAsStringSync();

      expect(
        RegExp(r'on(click|input|change|submit)="[^"]*\$\{').hasMatch(html),
        isFalse,
      );
      expect(html.contains("onclick=\"selectModule('"), isFalse);
      expect(html.contains("onclick=\"togglePin('"), isFalse);
      expect(html.contains("onclick=\"removeAssessment('"), isFalse);
      expect(html, contains('data-action="select-module"'));
      expect(html, contains('data-action="toggle-pin"'));
      expect(html, contains('data-action="remove-assessment"'));
      expect(html, contains('data-action="set-monitor-grade"'));
      expect(html, contains('data-action="quick-action"'));
      expect(html, contains('data-action="set-drive-folder"'));
      expect(html, contains('data-action="set-drive-ext"'));
      expect(html, contains('data-module-id="'));
      expect(html, contains("workspaceEl.addEventListener('click'"));
      expect(
        RegExp(r'if\s*\(\s*stopEl\s*\)\s*\{\s*ev\.stopPropagation\(\);\s*return;\s*\}')
            .hasMatch(html),
        isTrue,
        reason: 'data-stop-prop clicks must return early before handling ancestor data-action',
      );
    });
  });
}
