// BDK-R52-02 / BDK-R52-10 / BDK-R53-03 / BDK-R53-04 regression canon.
// Draft: Track 6 `R52_EXTRA_TEST_NOTES.md` §2.1 (never executed without an SDK).
// Verified with Flutter 3.50.4 / Dart 3.14.4 on hiJiwho/Bodock main@50d803c5 in Track 43:
//   - the picker source-contract assertions were aligned to the merged R52 wording
//     (`BodockLocalFilePickResult.unavailable(` / `.failed(`, not `...Status.*` literals),
//   - a BDK-R53-03/R53-04 version-consistency group was added.
@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String read(String rel) =>
      File('${repoRoot.path}/$rel').readAsStringSync();

  group('BDK-R52-02 pickLocalFileForUpload keeps cancel separate from failure', () {
    final managerSrc = read(
      'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart',
    );
    final pickedFileSrc =
        read('packages/bodock_kernel/lib/src/runtime/bodock_picked_file.dart');

    test('picker path has no silent catch-all or empty catch and logs sanitized', () {
      final start = managerSrc.indexOf(
        'Future<BodockLocalFilePickResult> pickLocalFileForUploadResult(',
      );
      final end = managerSrc.indexOf('static bool _isFilePickerCancelExit(', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final body = managerSrc.substring(start, end);
      expect(RegExp(r'catch\s*\(\s*_\s*\)').hasMatch(body), isFalse);
      expect(RegExp(r'catch\s*(?:\([^)]*\))?\s*\{\s*\}').hasMatch(body), isFalse);
      expect(body, contains('on ProcessException catch (e)'));
      expect(body, contains('file picker unavailable'));
      expect(body, contains('file picker failed'));
      expect(body, contains('picked file read failed'));
      expect(body, contains('BodockErrorSanitizer.sanitize(e)'));
      expect(body, contains('BodockLocalFilePickResult.unavailable('));
      expect(body, contains('BodockLocalFilePickResult.failed('));
    });

    test('cancel-exit heuristic keeps zenity/osascript cancel distinct from errors', () {
      expect(
        managerSrc,
        contains("if (executable == 'zenity') return stderr.isEmpty;"),
      );
      expect(managerSrc, contains("lower.contains('-128')"));
      expect(managerSrc, contains("args = [\n        '--file-selection',"));
    });

    test('result model exposes picked/cancelled/unavailable/failed', () {
      expect(pickedFileSrc, contains('enum BodockLocalFilePickStatus'));
      final file = BodockPickedFile(
        name: 'a.pdf',
        bytes: Uint8List.fromList(utf8.encode('x')),
      );
      final picked = BodockLocalFilePickResult.picked(file);
      expect(picked.isPicked, isTrue);
      expect(picked.isFailure, isFalse);
      expect(picked.file, same(file));

      const cancelled = BodockLocalFilePickResult.cancelled();
      expect(cancelled.isCancelled, isTrue);
      expect(cancelled.isFailure, isFalse);
      expect(cancelled.file, isNull);

      const unavailable = BodockLocalFilePickResult.unavailable('zenity 없음');
      expect(unavailable.status, BodockLocalFilePickStatus.unavailable);
      expect(unavailable.isFailure, isTrue);
      expect(unavailable.message, 'zenity 없음');

      const failed = BodockLocalFilePickResult.failed('읽기 실패');
      expect(failed.status, BodockLocalFilePickStatus.failed);
      expect(failed.isFailure, isTrue);
    });

    test('pickLocalFileForUpload delegates to detailed result; cancel stays null', () async {
      final manager = BodockModuleManager(
        registryUrl: 'http://127.0.0.1:1/registry.json',
        fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
        sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
      );
      addTearDown(manager.dispose);

      manager.debugPickLocalFile = () async => BodockPickedFile(
            name: '활동지.pdf',
            bytes: Uint8List.fromList(utf8.encode('%PDF-1.4')),
          );
      final ok = await manager.pickLocalFileForUploadResult();
      expect(ok.status, BodockLocalFilePickStatus.picked);
      expect(ok.file?.name, '활동지.pdf');
      expect((await manager.pickLocalFileForUpload())?.name, '활동지.pdf');

      manager.debugPickLocalFile = () async => null;
      final cancel = await manager.pickLocalFileForUploadResult();
      expect(cancel.status, BodockLocalFilePickStatus.cancelled);
      expect(cancel.isFailure, isFalse);
      expect(await manager.pickLocalFileForUpload(), isNull);
    });
  });

  group('BDK-R52-10 SSO allowlist drops boteach but keeps live aliases', () {
    final loginHtml = read('hosting/bodock-login/index.html');
    final ssoHtml = read('hosting/bodock-login/sso.html');
    final assetlinks =
        read('hosting/clouddock/.well-known/assetlinks.json');

    test('ALLOWED_FIREBASE_SITE_IDS no longer contains boteach', () {
      final start =
          loginHtml.indexOf('const ALLOWED_FIREBASE_SITE_IDS = new Set([');
      final end = loginHtml.indexOf(']);', start);
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final block = loginHtml.substring(start, end);
      expect(block, isNot(contains("'boteach'")));
      expect(loginHtml, isNot(contains('boteach')));
    });

    test('live bodock-teacher aliases are preserved', () {
      expect(loginHtml, contains("'bodock-teacher',"));
      expect(ssoHtml, contains('https://bodock-teacher.web.app'));
      expect(ssoHtml, contains('https://teach.753210.xyz'));
      expect(assetlinks, contains('https://bodock-teacher.web.app'));
    });
  });

  group('BDK-R53-03 / BDK-R53-04 version consistency (0.9.8)', () {
    test('landing static fallback shows v0.9.8 with no stray v0.9.7', () {
      final landing = read('hosting/bodock/index.html');
      expect(
        landing,
        contains(
          '<span id="bodockLatestVersion">v0.9.8</span>',
        ),
      );
      expect(landing, isNot(contains('v0.9.7')));
    });

    test('kernel pubspec and both app lockfiles report bodock_kernel 0.9.8', () {
      final kernelPubspec = read('packages/bodock_kernel/pubspec.yaml');
      expect(kernelPubspec, contains('version: 0.9.8'));
      for (final rel in <String>[
        'apps/bodock_class/pubspec.lock',
        'apps/bodock_standalone/pubspec.lock',
      ]) {
        final lock = read(rel);
        final start = lock.indexOf('  bodock_kernel:');
        expect(start, greaterThan(0), reason: '$rel must list bodock_kernel');
        final block = lock.substring(start, start + 400);
        expect(block, contains('version: "0.9.8"'), reason: rel);
        expect(block, isNot(contains('version: "0.9.7"')), reason: rel);
      }
    });
  });
}
