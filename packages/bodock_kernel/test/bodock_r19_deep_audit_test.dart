import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel').existsSync() &&
        Directory('${dir.path}/sdk/bodock-sdk').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');

  group('BDK-R19-01: BodockKernelUpdateService HTTPS enforcement and marker ordering', () {
    test('rejects non-HTTPS download URLs without attempting download', () async {
      for (final badUrl in [
        'http://example.com/update.zip',
        'file:///tmp/update.zip',
        'ftp://example.com/update.zip',
        'https:///missing-host.zip',
        'not-a-url',
      ]) {
        final ok = await BodockKernelUpdateService.downloadAndInstall(
          BodockKernelUpdateInfo(
            latestVersion: '9.9.9',
            buildNumber: 999,
            releaseNotes: 'test',
            downloadUrl: badUrl,
          ),
        );
        expect(ok, isFalse, reason: 'Should reject update URL: $badUrl');
      }
    });

    test('persists _lastPublishedAtPrefKey only after _launchPlatformInstaller returns true', () {
      final src = File(
        '${repoRoot.path}/packages/bodock_kernel/lib/src/runtime/bodock_kernel_update_service.dart',
      ).readAsStringSync();

      expect(src, contains("uri.scheme.toLowerCase() != 'https'"));
      expect(src, contains('final launched = await _launchPlatformInstaller(downloadedFile, info);'));
      expect(src, contains('if (launched && info.publishedAt != null && info.publishedAt!.isNotEmpty)'));
    });
  });

  group('BDK-R18-02 & BDK-R19-02: zero empty catch blocks in audited kernel/SDK files', () {
    const zeroEmptyCatchFiles = [
      'sdk/bodock-sdk/templates/rfw-module/logic.js',
      'packages/bodock_kernel/lib/src/evc/bodock_ab_slot_store.dart',
      'packages/bodock_kernel/lib/src/evc/bodock_evc_runtime.dart',
      'packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart',
      'packages/bodock_kernel/lib/src/services/bodock_backup_io_io.dart',
      'packages/bodock_kernel/lib/src/services/bodock_classroom_identity_service.dart',
      'packages/bodock_kernel/lib/src/services/bodock_safe_prefs_io.dart',
      'packages/bodock_kernel/lib/src/services/bodock_connectivity_service.dart',
      'packages/bodock_kernel/lib/src/syscalls/bodock_syscalls.dart',
      'packages/bodock_kernel/lib/src/models/bodock_module.dart',
      'packages/bodock_kernel/lib/src/runtime/bodock_kernel_update_service.dart',
    ];

    for (final relPath in zeroEmptyCatchFiles) {
      test('$relPath has 0 empty catch blocks', () {
        final src = File('${repoRoot.path}/$relPath').readAsStringSync();
        final match = emptyCatchRe.firstMatch(src);
        expect(
          match,
          isNull,
          reason: '$relPath still contains empty catch: ${match?.group(0)}',
        );
      });
    }
  });
}
