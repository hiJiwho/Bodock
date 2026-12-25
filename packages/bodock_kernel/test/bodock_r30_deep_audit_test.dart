import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/src/runtime/bodock_kernel_update_service.dart';
import 'package:bodock_kernel/src/runtime/bodock_sub_window_args.dart';
import 'package:bodock_kernel/src/services/bodock_error_sanitizer.dart';
import 'package:bodock_kernel/src/standalone/bodock_bdm_package_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Directory _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync() &&
        File('${dir.path}/.github/workflows/build.yml').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  return Directory.current;
}

void main() {
  group('BDK-R30-01: Updater SHA-256 fail-closed integrity verification', () {
    test('normalizeSha256Digest & isValidSha256 validate strict 64-hex digests', () {
      final good = 'A' * 64;
      expect(BodockKernelUpdateService.normalizeSha256Digest('sha256:$good'), 'a' * 64);
      expect(BodockKernelUpdateService.isValidSha256('sha256:$good'), isTrue);
      expect(BodockKernelUpdateService.isValidSha256('short'), isFalse);
      expect(BodockKernelUpdateService.isValidSha256('g' * 64), isFalse);
      expect(BodockKernelUpdateService.isValidSha256(null), isFalse);
    });

    test('parseSha256Sums parses GNU coreutils checksum files safely', () {
      final digest1 = '1' * 64;
      final digest2 = '2' * 64;
      final content = '''
# comment line
$digest1  bodock-launcher-windows.zip
$digest2 *./bodock-launcher-macos.zip
not-a-valid-line
''';
      final parsed = BodockKernelUpdateService.parseSha256Sums(content);
      expect(parsed['bodock-launcher-windows.zip'], digest1);
      expect(parsed['bodock-launcher-macos.zip'], digest2);
      expect(parsed['./bodock-launcher-macos.zip'], digest2);
      expect(parsed.containsKey('not-a-valid-line'), isFalse);
      expect(parsed.length, 3);
    });

    test('downloadAndInstall fails closed when sha256 is missing', () async {
      const info = BodockKernelUpdateInfo(
        latestVersion: '9.9.9',
        buildNumber: 999,
        downloadUrl: 'https://github.com/hiJiwho/Bodock-releases/releases/download/v9.9.9/bodock-launcher-windows.zip',
        releaseNotes: 'test',
        sha256: null,
      );
      final ok = await BodockKernelUpdateService.downloadAndInstall(info);
      expect(ok, isFalse);
    });

    test('downloadAssetToTempForTest verifies SHA-256 when enforceSha256 is true', () async {
      final payload = Uint8List.fromList(utf8.encode('bodock-r30-test-payload'));
      final goodDigest = sha256.convert(payload).toString();
      final badDigest = '0' * 64;

      final mockClient = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream<List<int>>.value(payload),
          200,
          contentLength: payload.length,
        );
      });

      final testUri = Uri.parse(
        'https://github.com/hiJiwho/Bodock-releases/releases/download/v0.9.7/bodock-launcher-windows.zip',
      );
      final goodInfo = BodockKernelUpdateInfo(
        latestVersion: '0.9.7',
        buildNumber: 97,
        downloadUrl: testUri.toString(),
        releaseNotes: 'good',
        sha256: goodDigest,
      );
      final badInfo = BodockKernelUpdateInfo(
        latestVersion: '0.9.7',
        buildNumber: 97,
        downloadUrl: testUri.toString(),
        releaseNotes: 'bad',
        sha256: badDigest,
      );

      final tmpDir = await Directory.systemTemp.createTemp('bodock_r30_upd_');
      try {
        final saved = await BodockKernelUpdateService.downloadAssetToTempForTest(
          goodInfo,
          testUri,
          client: mockClient,
          tempDirOverride: tmpDir,
          enforceSha256: true,
        );
        expect(saved.existsSync(), isTrue);

        await expectLater(
          () => BodockKernelUpdateService.downloadAssetToTempForTest(
            badInfo,
            testUri,
            client: mockClient,
            tempDirOverride: tmpDir,
            enforceSha256: true,
          ),
          throwsA(isA<StateError>()),
        );
      } finally {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      }
    });

    test('Windows PowerShell updater script includes SHA-256 and zip-bomb/ADS guards', () {
      final root = _repoRoot();
      final src = File('${root.path}/packages/bodock_kernel/lib/src/runtime/bodock_kernel_update_service.dart')
          .readAsStringSync();
      expect(src, contains(r'Get-FileHash -LiteralPath \$zipPath -Algorithm SHA256'));
      expect(src, contains(r'$maxEntries = 4096'));
      expect(src, contains(r'$maxTotalBytes = 536870912'));
    });
  });

  group('BDK-R30-02 & BDK-R30-06: Legacy passkey cleanup & Firebase rules hardening', () {
    test('BoardestLegacyMigrationLoader scrubs sensitive passkey/otp/refresh keys', () {
      final root = _repoRoot();
      final src = File('${root.path}/packages/bodock_kernel/lib/src/services/boardest_migration_loader.dart')
          .readAsStringSync();
      expect(src, contains('passkey|totp|otp|pin|refresh|jwt|auth_?code|bearer|pair'));
      expect(src, contains("legacyKey == 'auth_refresh_token'"));
      expect(src, contains('await prefs.remove(legacyKey)'));
    });

    test('database.rules.json requires email_verified and blocks .bodock.local on passkey paths', () {
      final root = _repoRoot();
      final raw = File('${root.path}/database.rules.json').readAsStringSync();
      final parsed = jsonDecode(raw) as Map<String, dynamic>;
      expect(parsed['rules'], isA<Map<String, dynamic>>());
      expect(raw, contains('auth.token.email_verified == true'));
      expect(raw, contains("newData.child('ownerUid').val() == data.child('ownerUid').val()"));
      expect(raw, contains("newData.child('meta/teacherUid').val() == data.child('meta/teacherUid').val()"));
    });

    test('firestore.rules broadens classroom email matcher and binds audit_logs uid', () {
      final root = _repoRoot();
      final raw = File('${root.path}/firestore.rules').readAsStringSync();
      expect(raw, contains(r"matches('^[^@]+@[a-z0-9._-]+\\.bodock\\.local$')"));
      expect(raw, contains('request.resource.data.uid == request.auth.uid'));
    });
  });

  group('BDK-R30-04 & BDK-R30-08: Release pipeline, sanitizer, sub-window & BDM reader', () {
    test('build.yml generates SHA256SUMS.txt, release-manifest.json, and cleans signing artifacts', () {
      final root = _repoRoot();
      final yml = File('${root.path}/.github/workflows/build.yml').readAsStringSync();
      expect(yml, contains('SHA256SUMS.txt'));
      expect(yml, contains('release-manifest.json'));
      expect(yml, contains('sha256sum -c SHA256SUMS.txt'));
      expect(yml, contains('WINDOWS_SIGN_CERT_BASE64'));
      expect(yml, contains('MACOS_SIGN_CERT_BASE64'));
      expect(yml, contains('security delete-keychain'));
    });

    test('BodockErrorSanitizer redacts Cookie and Set-Cookie header values', () {
      const raw = 'HTTP error\nCookie: bodock_sso=secret123; sid=abc\nSet-Cookie: session=xyz; HttpOnly\nend';
      final sanitized = BodockErrorSanitizer.sanitize(raw);
      expect(sanitized, isNot(contains('secret123')));
      expect(sanitized, isNot(contains('session=xyz')));
      expect(sanitized, contains('Cookie: ***'));
      expect(sanitized, contains('Set-Cookie: ***'));
    });

    test('BodockSubWindowArgs.tryParse drops disallowed URLs', () {
      final parsed = BodockSubWindowArgs.tryParse(<String>[
        '--bodock-subwindow=1',
        '--module=clock',
        '--title=Clock',
        '--url=javascript:alert(1)',
      ]);
      expect(parsed, isNotNull);
      expect(parsed!.url, isNull);
    });

    test('BodockBdmPackageReader rejects truncated central directory entries', () {
      final badZip = Uint8List.fromList(<int>[
        0x50, 0x4B, 0x05, 0x06,
        0x00, 0x00, 0x00, 0x00,
        0x01, 0x00, 0x01, 0x00,
        0x10, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00,
        0x00, 0x00,
      ]);
      expect(
        () => BodockBdmPackageReader.readZipBytes(badZip),
        throwsA(isA<BodockBdmPackageException>()),
      );
    });
  });
}
