import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var depth = 0; depth < 6; depth++) {
    if (File('${dir.path}/sdk/bodock-sdk/bodock-sdk.js').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repository root from ${Directory.current.path}');
}

void main() {
  group('CDX-12/13: Bo-dock SDK v2.0.0 version & docs parity', () {
    test('sdk/bodock-sdk runtime, CLI, package.json, and README all report SDK v2.0.0', () {
      final root = _findRepoRoot();
      final sdkJs = File('${root.path}/sdk/bodock-sdk/bodock-sdk.js').readAsStringSync();
      final cliMjs = File('${root.path}/sdk/bodock-sdk/bodock-cli.mjs').readAsStringSync();
      final pkgJson =
          jsonDecode(File('${root.path}/sdk/bodock-sdk/package.json').readAsStringSync())
              as Map<String, dynamic>;
      final readme = File('${root.path}/sdk/bodock-sdk/README.md').readAsStringSync();

      expect(
        sdkJs,
        contains("var SDK_VERSION = '2.0.0';"),
        reason: 'sdk/bodock-sdk/bodock-sdk.js must declare SDK_VERSION = 2.0.0',
      );
      expect(
        cliMjs,
        contains("export const SDK_VERSION = '2.0.0';"),
        reason: 'sdk/bodock-sdk/bodock-cli.mjs must declare SDK_VERSION = 2.0.0',
      );
      expect(
        pkgJson['version'],
        '2.0.0',
        reason: 'sdk/bodock-sdk/package.json version must be 2.0.0',
      );
      expect(
        readme,
        contains('`bodock-sdk` v2.0.0'),
        reason: 'sdk/bodock-sdk/README.md must report v2.0.0',
      );
      expect(
        readme,
        isNot(contains('`bodock-sdk` v0.9.0')),
        reason: 'sdk/bodock-sdk/README.md must not retain legacy v0.9.0 header',
      );
    });

    test('sdk/bodock-sdk matches hosting/bodock/sdk copies for JS, CLI, d.ts, and package.json', () {
      final root = _findRepoRoot();
      for (final fileName in const <String>[
        'bodock-sdk.js',
        'bodock-cli.mjs',
        'bodock-sdk.d.ts',
        'package.json',
      ]) {
        final sdkContent = File('${root.path}/sdk/bodock-sdk/$fileName').readAsStringSync();
        final hostingContent = File('${root.path}/hosting/bodock/sdk/$fileName').readAsStringSync();
        expect(
          sdkContent,
          hostingContent,
          reason: 'sdk/bodock-sdk/$fileName and hosting/bodock/sdk/$fileName must stay in sync',
        );
      }
    });

    test('neis.getMeal uses live { offsetDays, ymd } signature in SDK and docs', () {
      final root = _findRepoRoot();
      final sdkJs = File('${root.path}/sdk/bodock-sdk/bodock-sdk.js').readAsStringSync();
      final sdkDts = File('${root.path}/sdk/bodock-sdk/bodock-sdk.d.ts').readAsStringSync();
      final thirdPartyGuide =
          File('${root.path}/docs/THIRD_PARTY_SDK_GUIDE.md').readAsStringSync();
      final externalApi = File('${root.path}/docs/EXTERNAL_API.md').readAsStringSync();

      // Live SDK JS & TS definitions accept { offsetDays, ymd }
      expect(sdkJs, contains('offsetDays: typeof opts.offsetDays'));
      expect(sdkDts, contains('offsetDays?: number;'));
      expect(sdkDts, contains('ymd?: string;'));

      // THIRD_PARTY_SDK_GUIDE.md aligns with live SDK v2.0.0 surface
      expect(thirdPartyGuide, contains('**SDK 버전**: 2.0.0'));
      expect(thirdPartyGuide, contains('`BodockSDK.version` (`readonly string`): 현재 SDK 버전 (`"2.0.0"`)'));
      expect(thirdPartyGuide, contains('`BodockSDK.neis.getMeal(options?)`'));
      expect(thirdPartyGuide, contains('`offsetDays`'));
      expect(thirdPartyGuide, contains('`ymd`'));
      expect(thirdPartyGuide, contains('sdk.timetable.getToday('));
      expect(
        thirdPartyGuide,
        isNot(contains('sdk.neis.getTimetable(')),
        reason: 'THIRD_PARTY_SDK_GUIDE.md must not use removed neis.getTimetable in examples',
      );
      expect(
        thirdPartyGuide,
        isNot(contains('### 6.2 `BodockSDK.neis.getTimetable')),
        reason: 'THIRD_PARTY_SDK_GUIDE.md §6.2 must document timetable.getToday/getWeek',
      );
      expect(
        thirdPartyGuide,
        isNot(contains('BodockSDK.ui.openModule')),
        reason: 'THIRD_PARTY_SDK_GUIDE.md must not document removed ui.openModule',
      );
      expect(
        thirdPartyGuide,
        isNot(contains('### 6.6 `BodockSDK.ipc.call')),
        reason: 'THIRD_PARTY_SDK_GUIDE.md must not document removed BodockSDK.ipc.call',
      );

      // EXTERNAL_API.md documents v2.0.0 and explicit getMeal({ offsetDays?, ymd? })
      expect(externalApi, contains('`window.BodockSDK` v2.0.0'));
      expect(externalApi, contains('`getMeal({ offsetDays?, ymd? })`'));
    });

    test('Bo-dock kernel version stays at 0.9.7', () {
      final root = _findRepoRoot();
      final pubspec = File('${root.path}/packages/bodock_kernel/pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 0.9.7'));
    });
  });
}
