import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var depth = 0; depth < 6; depth++) {
    if (Directory('${dir.path}/.github/workflows').existsSync() &&
        File('${dir.path}/database.rules.json').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      break;
    }
    dir = parent;
  }
  fail('Could not locate repository root containing .github/workflows');
}

String _extractStepBlock(String yaml, String stepName) {
  final marker = '- name: $stepName';
  final start = yaml.indexOf(marker);
  expect(start, isNot(-1), reason: 'Missing workflow step: $stepName');

  final afterHeader = start + marker.length;
  final nextStep = yaml.indexOf('\n      - ', afterHeader);
  final nextJob = RegExp(r'\n  [a-zA-Z0-9_-]+:\n').firstMatch(yaml.substring(afterHeader));

  var end = yaml.length;
  if (nextStep != -1 && nextStep < end) {
    end = nextStep;
  }
  if (nextJob != null && (afterHeader + nextJob.start) < end) {
    end = afterHeader + nextJob.start;
  }
  return yaml.substring(start, end);
}

void main() {
  group('CI workflow BODOCK_FIREBASE_API_KEY dart-define invariants', () {
    test('build.yml passes BODOCK_FIREBASE_API_KEY only to bodock_class builds and excludes bodock_tools', () {
      final root = _findRepoRoot();
      final buildYml = File('${root.path}/.github/workflows/build.yml').readAsStringSync();

      const bodockClassSteps = <String>[
        'Build Bo-dock Launcher APK',
        'Build Bo-dock Launcher Windows',
        'Build Bo-dock Launcher macOS',
      ];
      for (final stepName in bodockClassSteps) {
        final block = _extractStepBlock(buildYml, stepName);
        expect(
          block,
          contains('working-directory: apps/bodock_class'),
          reason: '$stepName must target apps/bodock_class',
        );
        expect(
          block,
          contains(r'BODOCK_FIREBASE_API_KEY: ${{ secrets.BODOCK_FIREBASE_API_KEY }}'),
          reason: '$stepName must bind secrets.BODOCK_FIREBASE_API_KEY via env',
        );
        expect(
          block,
          contains('--dart-define="BODOCK_FIREBASE_API_KEY='),
          reason: '$stepName must pass --dart-define for BODOCK_FIREBASE_API_KEY',
        );
      }

      const bodockToolsSteps = <String>[
        'Build Bo-dock Tools APK',
        'Build Bo-dock Tools Windows',
        'Build Bo-dock Tools macOS',
      ];
      for (final stepName in bodockToolsSteps) {
        final block = _extractStepBlock(buildYml, stepName);
        expect(
          block,
          contains('working-directory: apps/bodock_tools'),
          reason: '$stepName must target apps/bodock_tools',
        );
        expect(
          block,
          isNot(contains('BODOCK_FIREBASE_API_KEY')),
          reason: '$stepName must NOT receive BODOCK_FIREBASE_API_KEY (out of scope)',
        );
      }
    });

    test('deploy-web.yml passes BODOCK_FIREBASE_API_KEY to Bo-dock Web build and safely verifies main.dart.js', () {
      final root = _findRepoRoot();
      final deployWebYml =
          File('${root.path}/.github/workflows/deploy-web.yml').readAsStringSync();

      final buildWebBlock =
          _extractStepBlock(deployWebYml, 'Build Bo-dock Web (teach & fast.bodock)');
      expect(buildWebBlock, contains('working-directory: Bodock/apps/bodock_class'));
      expect(
        buildWebBlock,
        contains(r'BODOCK_FIREBASE_API_KEY: ${{ secrets.BODOCK_FIREBASE_API_KEY }}'),
      );
      expect(
        buildWebBlock,
        contains('--dart-define="BODOCK_FIREBASE_API_KEY='),
      );

      final verifyWebBlock = _extractStepBlock(
        deployWebYml,
        'Verify BODOCK_FIREBASE_API_KEY in Bo-dock Web bundle',
      );
      expect(verifyWebBlock, contains('working-directory: Bodock/apps/bodock_class'));
      expect(
        verifyWebBlock,
        contains(r'BODOCK_FIREBASE_API_KEY: ${{ secrets.BODOCK_FIREBASE_API_KEY }}'),
      );
      expect(verifyWebBlock, contains('build/web/main.dart.js'));
      expect(verifyWebBlock, contains('grep -Fqf - build/web/main.dart.js'));
      expect(
        verifyWebBlock,
        isNot(contains(r'echo "$BODOCK_FIREBASE_API_KEY"')),
        reason: 'Verification step must never echo the secret value to CI logs',
      );
    });
  });
}
