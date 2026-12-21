import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _resolveRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/hosting').existsSync() &&
        Directory('${dir.path}/packages').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  return Directory.current;
}

void main() {
  final root = _resolveRepoRoot();

  group('Track U T10 & U-2 — Hosting favicons and HTML hygiene', () {
    test('all hosting sites provide valid favicon.ico and bodock favicon.png', () {
      const sites = [
        'hosting/bodock',
        'hosting/clouddock',
        'hosting/bdm',
        'hosting/bdo',
        'hosting/bodock-login',
        'hosting/bodock-admin',
        'hosting/bodock-shell',
        'hosting/boteach',
        'hosting/codock',
      ];
      for (final site in sites) {
        final ico = File('${root.path}/$site/favicon.ico');
        expect(ico.existsSync(), isTrue, reason: 'Missing $site/favicon.ico');
        final bytes = ico.readAsBytesSync();
        expect(bytes.length, greaterThan(22), reason: 'Invalid ICO $site');
        // ICO header: reserved=0, type=1
        expect(bytes[0], equals(0));
        expect(bytes[1], equals(0));
        expect(bytes[2], equals(1));
        expect(bytes[3], equals(0));
      }
      final png = File('${root.path}/hosting/bodock/favicon.png');
      expect(png.existsSync(), isTrue);
      expect(png.readAsBytesSync().take(4).toList(), equals([0x89, 0x50, 0x4E, 0x47]));
    });

    test('primary hosting HTML entrypoints include rel="icon"', () {
      const htmls = [
        'hosting/bodock/index.html',
        'hosting/clouddock/index.html',
        'hosting/bdm/index.html',
        'hosting/bdo/index.html',
        'hosting/codock/index.html',
      ];
      for (final rel in htmls) {
        final content = File('${root.path}/$rel').readAsStringSync();
        expect(content, contains('rel="icon"'), reason: 'Missing icon link in $rel');
      }
    });
  });

  group('Track U U-3 & U-4 — Full .bodock module & sysmod archive integrity', () {
    test('all hosting/bdo/modules/*.bodock archives are valid with manifest and entry', () {
      final dir = Directory('${root.path}/hosting/bdo/modules');
      expect(dir.existsSync(), isTrue);
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.bodock'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(files.length, greaterThanOrEqualTo(80));

      for (final f in files) {
        final archive = ZipDecoder().decodeBytes(f.readAsBytesSync());
        final names = archive.files.map((e) => e.name).toSet();
        expect(names, contains('manifest.json'), reason: '${f.path} missing manifest.json');
        final mFile = archive.files.firstWhere((e) => e.name == 'manifest.json');
        final manifest = jsonDecode(utf8.decode(mFile.content as List<int>)) as Map<String, dynamic>;
        expect(manifest['id'], isA<String>());
        expect((manifest['id'] as String).isNotEmpty, isTrue);
        expect(manifest['version'], isA<String>());
        final entry = (manifest['entry'] ?? 'logic.js').toString();
        expect(names, contains(entry), reason: '${f.path} missing entry $entry');
      }
    });

    test('all hosting/bdo/sysmod/*.bodock archives are valid and 0.7.1.0 SHA-256 matches registry', () {
      final dir = Directory('${root.path}/hosting/bdo/sysmod');
      expect(dir.existsSync(), isTrue);
      final reg = jsonDecode(
        File('${dir.path}/registry.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final regModules = (reg['modules'] as List).cast<Map<String, dynamic>>();
      final shaById = <String, String>{
        for (final m in regModules)
          if (m['sha256'] is String) m['id'].toString(): m['sha256'].toString(),
      };

      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.bodock'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(files.length, equals(16));

      var matchedCount = 0;
      for (final f in files) {
        final raw = f.readAsBytesSync();
        final archive = ZipDecoder().decodeBytes(raw);
        final names = archive.files.map((e) => e.name).toSet();
        expect(names, contains('manifest.json'));
        final mFile = archive.files.firstWhere((e) => e.name == 'manifest.json');
        final manifest = jsonDecode(utf8.decode(mFile.content as List<int>)) as Map<String, dynamic>;
        final id = manifest['id'].toString();
        final entry = (manifest['entry'] ?? 'service.js').toString();
        expect(names, contains(entry));
        if (f.path.endsWith('-0.7.1.0.bodock') && shaById.containsKey(id)) {
          final digest = sha256.convert(raw).toString();
          expect(digest, equals(shaById[id]), reason: 'SHA-256 mismatch for $id');
          matchedCount++;
        }
      }
      expect(matchedCount, equals(8));
    });
  });

  group('Track U T8 — Win32 runner regression guards', () {
    test('bodock_class preserves active child capture and guards no-op EnumChildProc', () {
      final cpp = File(
        '${root.path}/apps/bodock_class/windows/runner/flutter_window.cpp',
      ).readAsStringSync();
      expect(cpp, contains('captured != child'));
      expect(cpp, contains('next_ex != ex'));
      expect(cpp, isNot(contains('PostMessage(child, WM_CANCELMODE')));
    });

    test('bodock_tools Win32 WM_ACTIVATE delegates to DefWindowProc', () {
      final cpp = File(
        '${root.path}/apps/bodock_tools/windows/runner/win32_window.cpp',
      ).readAsStringSync();
      final idx = cpp.indexOf('case WM_ACTIVATE:');
      expect(idx, greaterThan(-1));
      final block = cpp.substring(idx, idx + 180);
      expect(block, contains('break;'));
      expect(block, isNot(contains('return 0;')));
    });
  });
}
