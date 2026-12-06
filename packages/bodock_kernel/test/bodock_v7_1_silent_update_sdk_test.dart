import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Builds an in-memory `.bodock` ZIP archive with the given [entries]
/// (map of archive entry path -> UTF-8 string content) and writes it to [path].
Future<File> _writeBodockZip(String path, Map<String, String> entries) async {
  final archive = Archive();
  for (final entry in entries.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final zipBytes = ZipEncoder().encode(archive);
  final file = File(path);
  await file.writeAsBytes(zipBytes, flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempSupportDir;
  late Directory tempWorkDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempSupportDir = await Directory.systemTemp.createTemp(
      'bodock_v7_1_support_',
    );
    tempWorkDir = await Directory.systemTemp.createTemp('bodock_v7_1_work_');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      switch (call.method) {
        case 'getApplicationSupportDirectory':
        case 'getApplicationDocumentsDirectory':
        case 'getTemporaryDirectory':
          return tempSupportDir.path;
        default:
          return tempSupportDir.path;
      }
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (await tempWorkDir.exists()) {
      await tempWorkDir.delete(recursive: true);
    }
    if (await tempSupportDir.exists()) {
      await tempSupportDir.delete(recursive: true);
    }
  });

  group('BodockModuleManifest third-party metadata', () {
    test(
      'parses permissions, developer, website, minKernelVersion, and isThirdParty from JSON',
      () {
        final json = <String, dynamic>{
          'id': 'ext-classroom-quiz',
          'name': 'Classroom Quiz',
          'version': '1.2.3',
          'layer': 'secondmod',
          'entry': 'logic.js',
          'category': 'thirdparty',
          'description': 'Interactive quiz plugin',
          'permissions': ['kv', 'toast', 'net'],
          'developer': 'Bo-dock Community Lab',
          'website': 'https://plugins.bodock.dev/quiz',
          'minKernelVersion': '7.1.0',
        };

        final manifest = BodockModuleManifest.fromJson(json);

        expect(manifest.id, 'ext-classroom-quiz');
        expect(manifest.name, 'Classroom Quiz');
        expect(manifest.version, '1.2.3');
        expect(manifest.layer, BodockLayer.secondmod);
        expect(manifest.isThirdParty, isTrue);
        expect(manifest.isService, isFalse);
        expect(manifest.permissions, ['kv', 'toast', 'net']);
        expect(manifest.developer, 'Bo-dock Community Lab');
        expect(manifest.website, 'https://plugins.bodock.dev/quiz');
        expect(manifest.minKernelVersion, '7.1.0');
      },
    );

    test(
      'supports author/homepage aliases and distinguishes first-party vs third-party layers',
      () {
        final community = BodockModuleManifest.fromJson({
          'id': 'ext-alias-test',
          'name': 'Alias Test',
          'version': '0.9.0',
          'layer': 'third-party',
          'author': 'Indie Dev',
          'homepage': 'https://indie.example.com',
          'permissions': ['kv'],
        });
        expect(community.layer, BodockLayer.secondmod);
        expect(community.isThirdParty, isTrue);
        expect(community.developer, 'Indie Dev');
        expect(community.website, 'https://indie.example.com');

        final firstParty = BodockModuleManifest.fromJson({
          'id': 'mod-clock',
          'name': 'ClockDock',
          'version': '2.0.0',
          'layer': 'firstmod',
        });
        expect(firstParty.isThirdParty, isFalse);

        final sysMod = BodockModuleManifest.fromJson({
          'id': 'sys-store',
          'name': 'Store',
          'version': '1.0.0',
          'layer': 'sysmod',
        });
        expect(sysMod.isThirdParty, isFalse);
        expect(sysMod.isService, isTrue);
      },
    );

    test('round-trips third-party metadata via toJson() and copyWith()', () {
      final original = BodockModuleManifest.fromJson({
        'id': 'ext-roundtrip',
        'name': 'Roundtrip Plugin',
        'version': '2.1.0',
        'layer': 'secondmod',
        'entry': 'logic.js',
        'permissions': ['kv', 'toast'],
        'developer': 'Origin Dev',
        'website': 'https://origin.example.com',
        'minKernelVersion': '7.0.0',
      });

      final serialized = original.toJson();
      expect(serialized['permissions'], ['kv', 'toast']);
      expect(serialized['developer'], 'Origin Dev');
      expect(serialized['website'], 'https://origin.example.com');
      expect(serialized['minKernelVersion'], '7.0.0');
      expect(serialized['layer'], 'secondmod');

      final restored = BodockModuleManifest.fromJson(serialized);
      expect(restored.id, original.id);
      expect(restored.name, original.name);
      expect(restored.version, original.version);
      expect(restored.layer, BodockLayer.secondmod);
      expect(restored.isThirdParty, isTrue);
      expect(restored.permissions, ['kv', 'toast']);
      expect(restored.developer, 'Origin Dev');
      expect(restored.website, 'https://origin.example.com');
      expect(restored.minKernelVersion, '7.0.0');

      final updated = restored.copyWith(
        version: '2.2.0',
        permissions: ['kv', 'toast', 'fs'],
        developer: 'Updated Dev',
        website: 'https://updated.example.com',
        minKernelVersion: '7.1.0',
        localPath: '/tmp/ext-roundtrip',
      );
      expect(updated.id, 'ext-roundtrip');
      expect(updated.version, '2.2.0');
      expect(updated.isThirdParty, isTrue);
      expect(updated.permissions, ['kv', 'toast', 'fs']);
      expect(updated.developer, 'Updated Dev');
      expect(updated.website, 'https://updated.example.com');
      expect(updated.minKernelVersion, '7.1.0');
      expect(updated.localPath, '/tmp/ext-roundtrip');

      final promotedToFirstParty = updated.copyWith(
        layer: BodockLayer.firstmod,
      );
      expect(promotedToFirstParty.isThirdParty, isFalse);
      expect(promotedToFirstParty.developer, 'Updated Dev');
      expect(promotedToFirstParty.minKernelVersion, '7.1.0');
    });
  });

  group('Version-agnostic BodockModuleManager.findModuleById', () {
    const coreModuleIds = [
      'mod-pendock',
      'mod-randomdock',
      'mod-filesdock',
      'mod-noisedock',
      'mod-clock',
      'mod-cloud',
      'mod-teacher',
    ];

    test(
      'always returns a valid manifest for core Dock modules even when not installed locally',
      () {
        final manager = BodockModuleManager();
        expect(manager.installedModules, isEmpty);

        for (final id in coreModuleIds) {
          final found = manager.findModuleById(id);
          expect(
            found,
            isNotNull,
            reason: 'Expected findModuleById($id) to return a fallback manifest',
          );
          expect(found!.id, id);
          expect(found.name, isNotEmpty);
          expect(found.version, isNotEmpty);
        }

        expect(manager.findModuleById('mod-nonexistent-unknown'), isNull);
      },
    );

    test(
      'resolves core Dock modules regardless of differing installed version strings',
      () async {
        final seeded = [
          for (var i = 0; i < coreModuleIds.length; i++)
            BodockModuleManifest(
              id: coreModuleIds[i],
              name: coreModuleIds[i],
              version: i.isEven ? '0.1.$i-legacy' : '9.9.$i-nightly',
              layer: BodockLayer.firstmod,
              entry: 'logic.js',
            ),
        ];

        SharedPreferences.setMockInitialValues({
          'bodock_installed_modules_v1': BodockModuleManifest.encodeList(seeded),
        });

        final manager = BodockModuleManager();
        await manager.loadLocalState();

        for (var i = 0; i < coreModuleIds.length; i++) {
          final id = coreModuleIds[i];
          final expectedVersion = i.isEven ? '0.1.$i-legacy' : '9.9.$i-nightly';
          final found = manager.findModuleById(id);
          expect(
            found,
            isNotNull,
            reason: 'Expected findModuleById($id) to resolve with version $expectedVersion',
          );
          expect(found!.id, id);
          expect(found.version, expectedVersion);
        }
      },
    );
  });

  group('Third-party SDK sideloading (installThirdPartyFromLocalFile)', () {
    test(
      'extracts and installs a valid .bodock ZIP archive end-to-end',
      () async {
        final zipPath =
            '${tempWorkDir.path}${Platform.pathSeparator}ext-unit-test.bodock';
        final manifestJson = jsonEncode({
          'id': 'ext-unit-test',
          'name': '유닛 테스트 모듈',
          'version': '1.0.0',
          'layer': 'secondmod',
          'entry': 'logic.js',
          'developer': 'Test Dev',
          'website': 'https://testdev.example.com',
          'minKernelVersion': '7.1.0',
          'permissions': ['kv', 'toast'],
        });
        await _writeBodockZip(zipPath, {
          'manifest.json': manifestJson,
          'logic.js': 'export function main() { return "hello-bodock"; }\n',
        });

        final manager = BodockModuleManager();
        final installed = await manager.installThirdPartyFromLocalFile(zipPath);

        expect(installed.id, 'ext-unit-test');
        expect(installed.name, '유닛 테스트 모듈');
        expect(installed.version, '1.0.0');
        expect(installed.layer, BodockLayer.secondmod);
        expect(installed.isThirdParty, isTrue);
        expect(installed.developer, 'Test Dev');
        expect(installed.permissions, ['kv', 'toast']);
        expect(installed.localPath, isNotNull);

        // Verify extracted files exist on disk.
        final extractedDir = Directory(installed.localPath!);
        expect(await extractedDir.exists(), isTrue);
        expect(
          await File(
            '${extractedDir.path}${Platform.pathSeparator}manifest.json',
          ).exists(),
          isTrue,
        );
        expect(
          await File(
            '${extractedDir.path}${Platform.pathSeparator}logic.js',
          ).exists(),
          isTrue,
        );

        // Verify registration in installedModules and version-agnostic lookup.
        expect(
          manager.installedModules.any((m) => m.id == 'ext-unit-test'),
          isTrue,
        );
        final lookedUp = manager.findModuleById('ext-unit-test');
        expect(lookedUp, isNotNull);
        expect(lookedUp!.isThirdParty, isTrue);
        expect(lookedUp.developer, 'Test Dev');
        expect(lookedUp.permissions, ['kv', 'toast']);

        // Clean up installed directory if path_provider resolved outside tempSupportDir.
        addTearDown(() async {
          if (await extractedDir.exists()) {
            await extractedDir.delete(recursive: true);
          }
        });
      },
    );

    test('rejects malicious ZIP archive containing zip-slip ../evil.txt', () async {
      final evilZipPath =
          '${tempWorkDir.path}${Platform.pathSeparator}evil-zipslip.bodock';
      final manifestJson = jsonEncode({
        'id': 'ext-evil-zipslip',
        'name': 'Evil Module',
        'version': '1.0.0',
        'layer': 'secondmod',
        'developer': 'Attacker',
        'permissions': ['kv'],
      });
      await _writeBodockZip(evilZipPath, {
        'manifest.json': manifestJson,
        '../evil.txt': 'malicious traversal payload',
      });

      final manager = BodockModuleManager();
      await expectLater(
        () => manager.installThirdPartyFromLocalFile(evilZipPath),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Zip-slip'),
          ),
        ),
      );

      expect(manager.getInstalled('ext-evil-zipslip'), isNull);
      expect(manager.findModuleById('ext-evil-zipslip'), isNull);
      expect(
        await File(
          '${tempSupportDir.path}${Platform.pathSeparator}bodock_modules${Platform.pathSeparator}evil.txt',
        ).exists(),
        isFalse,
      );
    });
  });

  group('Silent auto-update (silentSyncAndForceUpdateAll)', () {
    test('handles unreachable registries gracefully without throwing', () async {
      final manager = BodockModuleManager(
        registryUrl: 'http://127.0.0.1:1/registry.json',
        sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
      );

      final updated = await manager.silentSyncAndForceUpdateAll(
        timeout: const Duration(milliseconds: 500),
      );

      expect(updated, greaterThanOrEqualTo(0));
    });
  });

  group('Pre-beta 4-part version constants & isNewerVersion', () {
    test('exposes 0.7.3.0 kernel and app version constants', () {
      expect(kBodockAppVersion, '0.7.3.0');
      expect(BodockKernelUpdateService.kBodockAppVersion, '0.7.3.0');
      expect(BodockKernelUpdateService.kernelVersion, '0.7.3.0');
      expect(BodockKernelUpdateService.currentVersion, '0.7.3.0');
      expect(BodockModuleManager.kBodockAppVersion, '0.7.3.0');
      expect(BodockModuleManager.kernelVersion, '0.7.3.0');
    });

    test('cleanly compares 4-part version strings', () {
      expect(BodockModuleManager.isNewerVersion('0.8.0.0', '0.7.0.0'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0.0', '0.8.0.0'), isTrue);
      expect(BodockModuleManager.isNewerVersion('1.0.0.0', '0.7.0.0'), isTrue);
      expect(BodockModuleManager.isNewerVersion('0.7.0.1', '0.7.0.0'), isTrue);
      expect(BodockModuleManager.isNewerVersion('v0.7.0.1', '0.7.0.0'), isTrue);

      expect(BodockModuleManager.isNewerVersion('0.7.0.0', '0.7.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('0.7.0.0', '0.8.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('0.8.0.0', '1.0.0.0'), isFalse);
      expect(BodockModuleManager.isNewerVersion('0.7.0.0', '0.7.0.1'), isFalse);
      expect(BodockModuleManager.isNewerVersion('0.7.0.0', '0.7.0'), isFalse);
    });
  });

  group('Migration Blocker v0.7.1.0 utilities', () {
    test('BodockBellScheduleCalculator honors 50-min periods, lunch split & weekend guard', () {
      final settings = BodockTimeSettings.fromJson({
        'firstPeriodStart': '08:30',
        'lessonDuration': 50,
        'breakDuration': 10,
        'lunchDuration': 60,
        'lunchAfterPeriod': 4,
      });
      final slots = BodockBellScheduleCalculator.generatePeriodRanges(
        settings,
        periodCount: 8,
      );
      expect(slots.where((s) => s.period >= 1 && s.period <= 8).length, 8);
      expect(slots.any((s) => s.isLunchPrepBreak), isTrue);
      // Saturday -> weekend guard
      final sat = BodockBellScheduleCalculator.evaluateNow(
        DateTime(2026, 12, 5, 10, 0),
        settings,
      );
      expect(sat.isWeekend, isTrue);
    });

    test('BodockMealDishParser parses all 19 statutory allergens & legacy Boardest aliases', () {
      expect(BodockAllergenCatalog.names.length, 19);
      final parsed = BodockMealDishParser.parse('돼지갈비찜(5.6.10.16)');
      expect(parsed.name, '돼지갈비찜');
      expect(parsed.allergyCodes, containsAll([5, 6, 10, 16]));
      final legacy = BodockMealDishParser.parse({
        'name': '해물파전',
        'allergies': ['갑각', '조개', '아황산'],
      });
      expect(legacy.allergyCodes, containsAll([8, 9, 13, 18]));
    });

    test('BodockQrMatrix encodes CloudDock pairing URL locally without network', () {
      final matrix = BodockQrMatrix.encode(
        'https://clouddock.web.app/connect?key=bst_0123456789abcdef01234567&c=fedcba9876543210&school=Test&t=1733443200000',
      );
      expect(matrix.size, greaterThanOrEqualTo(21));
      expect(matrix.modules[0][0], isTrue); // Top-left finder corner
    });
  });
}
