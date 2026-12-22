import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

/// Strips `//` line comments and `/* ... */` block comments from Dart source
/// while preserving string literals so hardcoded URLs in executable code are
/// always detected.
String _stripDartComments(String source) {
  final out = StringBuffer();
  var i = 0;
  final n = source.length;
  while (i < n) {
    final ch = source[i];
    final next = i + 1 < n ? source[i + 1] : '';

    // Single-quoted or double-quoted strings (including raw/triple quotes).
    if (ch == '\'' || ch == '"') {
      final quote = ch;
      final isTriple =
          i + 2 < n && source[i + 1] == quote && source[i + 2] == quote;
      if (isTriple) {
        out.write(source.substring(i, i + 3));
        i += 3;
        while (i < n) {
          if (i + 2 < n &&
              source[i] == quote &&
              source[i + 1] == quote &&
              source[i + 2] == quote) {
            out.write(source.substring(i, i + 3));
            i += 3;
            break;
          }
          out.write(source[i]);
          i++;
        }
      } else {
        out.write(ch);
        i++;
        while (i < n) {
          final c = source[i];
          out.write(c);
          if (c == '\\' && i + 1 < n) {
            out.write(source[i + 1]);
            i += 2;
            continue;
          }
          i++;
          if (c == quote) break;
        }
      }
      continue;
    }

    // Line comment
    if (ch == '/' && next == '/') {
      i += 2;
      while (i < n && source[i] != '\n') {
        i++;
      }
      continue;
    }

    // Block comment
    if (ch == '/' && next == '*') {
      i += 2;
      while (i + 1 < n && !(source[i] == '*' && source[i + 1] == '/')) {
        if (source[i] == '\n') out.write('\n');
        i++;
      }
      i += 2;
      continue;
    }

    out.write(ch);
    i++;
  }
  return out.toString();
}

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var depth = 0; depth < 6; depth++) {
    final kernelDir = Directory('${dir.path}/packages/bodock_kernel/lib');
    if (kernelDir.existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repository root from ${Directory.current.path}');
}

void main() {
  group('BodockDomains — canonical *.753210.xyz defaults', () {
    test('Primary hosting endpoints default to *.753210.xyz', () {
      expect(BodockDomains.portalBaseUrl, 'https://bodock.753210.xyz');
      expect(BodockDomains.webLauncherBaseUrl, 'https://fast.bodock.753210.xyz');
      expect(BodockDomains.loginPortalBaseUrl, 'https://login.bodock.753210.xyz');
      expect(BodockDomains.cdnBaseUrl, 'https://bdo.753210.xyz');
      expect(BodockDomains.teacherConsoleBaseUrl, 'https://teach.753210.xyz');
      expect(BodockDomains.cloudConnectPortalUrl, 'https://clouddock.753210.xyz/connect/');
      expect(BodockDomains.brandLogoUrl, 'https://bodock.753210.xyz/favicon.png');
      expect(BodockDomains.brandIdentityUrl, 'https://bodock.753210.xyz/brand/identity.json');
      expect(BodockDomains.storeRegistryMirrorUrl, 'https://bodock.753210.xyz/store/registry.json');
      expect(BodockDomains.sysmodRegistryUrl, 'https://bdo.753210.xyz/sysmod/registry.json');
      expect(BodockDomains.kernelVersionUrl, 'https://bdo.753210.xyz/kernel/version.json');
      expect(BodockDomains.standaloneMealModuleUrl, 'https://bodock.753210.xyz/web-modules/meal/');
      expect(BodockDomains.standaloneMsgDockModuleUrl, 'https://bodock.753210.xyz/web-modules/msgdock/');
      expect(BodockDomains.pdfPenViewerUrl, 'https://bdo.753210.xyz/pdf-pen/');
      expect(BodockDomains.textbookProViewerUrl, 'https://bdo.753210.xyz/textbookpro/');
      expect(BodockDomains.hwpViewerUrl, 'https://bdo.753210.xyz/hwp-viewer/');
    });

    test('URL builders generate canonical *.753210.xyz links', () {
      expect(
        BodockDomains.moduleWebUrl('clock'),
        'https://fast.bodock.753210.xyz/?module=clock',
      );
      expect(
        BodockDomains.moduleWebUrl('clock', role: 'teacher'),
        'https://fast.bodock.753210.xyz/?role=teacher&module=clock',
      );
      expect(
        BodockDomains.classroomLinkPreview(schoolId: '', dedicatedRoom: false),
        '학교를 선택하면 연동 주소가 생성됩니다 (https://fast.bodock.753210.xyz)',
      );
      expect(
        BodockDomains.classroomLinkPreview(
          schoolId: '7041143',
          dedicatedRoom: false,
          classCode: '302',
        ),
        'https://fast.bodock.753210.xyz/7041143/302',
      );
      expect(
        BodockDomains.classroomLinkPreview(
          schoolId: '7041143',
          dedicatedRoom: true,
          roomId: 'science-1',
        ),
        'https://fast.bodock.753210.xyz/7041143/science-1',
      );
    });

    test('Legacy *.web.app alias canonicalization & local dev passthrough', () {
      expect(
        BodockDomains.canonicalizeLegacyAliasUrl(
          'https://bodock.web.app/web-modules/meal/?school=7041143',
        ),
        'https://bodock.753210.xyz/web-modules/meal/?school=7041143',
      );
      expect(
        BodockDomains.canonicalizeLegacyAliasUrl(
          'https://bodock-class-753210.web.app/?module=clock#timer',
        ),
        'https://fast.bodock.753210.xyz/?module=clock#timer',
      );
      expect(
        BodockDomains.canonicalizeLegacyAliasUrl(
          'https://bodock-login.web.app/?target=web&port=1217',
        ),
        'https://login.bodock.753210.xyz/?target=web&port=1217',
      );
      expect(
        BodockDomains.canonicalizeLegacyAliasUrl('http://127.0.0.2:8080/?module=clock'),
        'http://127.0.0.2:8080/?module=clock',
      );
      expect(
        BodockDomains.canonicalizeLegacyAliasUrl('http://localhost:3000/'),
        'http://localhost:3000/',
      );
      expect(
        BodockDomains.canonicalizeLegacyAliasUrl(
          'https://bodock.753210.xyz/api/comcigan/by-neis?office=B10',
        ),
        'https://bodock.753210.xyz/api/comcigan/by-neis?office=B10',
      );
      expect(
        BodockDomains.isDeprecatedSystemModuleUrl(
          'https://oobe.sys.mod.bodock.753210.xyz/',
        ),
        isTrue,
      );
      expect(
        BodockDomains.isDeprecatedSystemModuleUrl(
          'https://fast.bodock.753210.xyz/?module=clock',
        ),
        isFalse,
      );
      expect(BodockDomains.isLegacyAliasHost('bodock-class-753210.web.app'), isTrue);
      expect(BodockDomains.isLegacyAliasHost('bodock.753210.xyz'), isFalse);
    });
  });

  group('Hardcoded domain guard (prevents new 753210.xyz / *.web.app literals)', () {
    test('No Dart library file outside bodock_domains.dart hardcodes 753210.xyz or https://*.web.app', () {
      final repoRoot = _findRepoRoot();
      final scanDirs = <String>[
        'packages/bodock_kernel/lib',
        'apps/bodock_class/lib',
        'apps/bodock_teacher_web/lib',
        'apps/boteach/lib',
      ];
      final xyzPattern = RegExp(r'753210\.xyz', caseSensitive: false);
      final webAppUrlPattern = RegExp(
        r'(?:https?://)?[a-z0-9.-]+\.web\.app',
        caseSensitive: false,
      );

      final violations = <String>[];
      for (final relDir in scanDirs) {
        final dir = Directory('${repoRoot.path}/$relDir');
        if (!dir.existsSync()) continue;
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final relPath = entity.path
              .substring(repoRoot.path.length + 1)
              .replaceAll('\\', '/');
          if (relPath ==
              'packages/bodock_kernel/lib/src/runtime/bodock_domains.dart') {
            continue;
          }
          final codeOnly = _stripDartComments(entity.readAsStringSync());
          final lines = codeOnly.split('\n');
          for (var idx = 0; idx < lines.length; idx++) {
            final line = lines[idx];
            if (xyzPattern.hasMatch(line)) {
              violations.add('$relPath:${idx + 1} [753210.xyz]: ${line.trim()}');
            }
            if (webAppUrlPattern.hasMatch(line)) {
              violations.add('$relPath:${idx + 1} [web.app]: ${line.trim()}');
            }
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason:
            'Hardcoded domain literals must be centralized in BodockDomains '
            '(packages/bodock_kernel/lib/src/runtime/bodock_domains.dart).\n'
            'Violations:\n${violations.join('\n')}',
      );
    });
  });
}
