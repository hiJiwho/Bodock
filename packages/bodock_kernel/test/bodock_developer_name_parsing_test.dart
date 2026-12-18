import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseBodockDeveloperName & BodockModuleManifest.fromJson', () {
    Map<String, dynamic> baseManifestJson({
      Object? developer,
      Object? author,
      bool includeDeveloper = true,
      bool includeAuthor = false,
    }) {
      return <String, dynamic>{
        'id': 'com.hijiwho.sample',
        'name': 'Sample Module',
        'version': '1.0.0',
        'tier': 'third',
        'modes': ['classroom', 'teacher'],
        if (includeDeveloper) 'developer': developer,
        if (includeAuthor) 'author': author,
      };
    }

    test('parses Map developer with name and github without Map.toString()', () {
      final manifest = BodockModuleManifest.fromJson(
        baseManifestJson(
          developer: {'name': 'hiJiwho', 'github': 'hiJiwho'},
        ),
      );
      expect(manifest.developer, 'hiJiwho');
      expect(manifest.resolvedDeveloperName, 'hiJiwho');
      expect(manifest.developer, isNot(contains('{')));
    });

    test('parses Map developer with only name', () {
      final manifest = BodockModuleManifest.fromJson(
        baseManifestJson(developer: {'name': 'hiJiwho'}),
      );
      expect(manifest.developer, 'hiJiwho');
      expect(manifest.developer, isNot(contains('{')));
    });

    test('parses String developer and trims whitespace', () {
      final manifest = BodockModuleManifest.fromJson(
        baseManifestJson(developer: '  hiJiwho  '),
      );
      expect(manifest.developer, 'hiJiwho');
      expect(manifest.developer, isNot(contains('{')));
    });

    test('falls back to author when developer is absent', () {
      final manifest = BodockModuleManifest.fromJson(
        baseManifestJson(
          includeDeveloper: false,
          includeAuthor: true,
          author: 'hiJiwho',
        ),
      );
      expect(manifest.developer, 'hiJiwho');
      expect(manifest.developer, isNot(contains('{')));
    });

    test('falls back to author when developer is an empty Map', () {
      final manifest = BodockModuleManifest.fromJson(
        baseManifestJson(
          developer: <String, dynamic>{},
          includeAuthor: true,
          author: 'hiJiwho',
        ),
      );
      expect(manifest.developer, 'hiJiwho');
      expect(manifest.developer, isNot(contains('{')));
    });

    test('checks Map keys in priority order: name, github, contact, url', () {
      final byGithub = BodockModuleManifest.fromJson(
        baseManifestJson(developer: {'github': 'hiJiwho'}),
      );
      final byContact = BodockModuleManifest.fromJson(
        baseManifestJson(developer: {'contact': 'hiJiwho@example.com'}),
      );
      final byUrl = BodockModuleManifest.fromJson(
        baseManifestJson(developer: {'url': 'https://github.com/hiJiwho'}),
      );
      final blankNameFallsToGithub = BodockModuleManifest.fromJson(
        baseManifestJson(developer: {'name': '   ', 'github': 'hiJiwho'}),
      );

      expect(byGithub.developer, 'hiJiwho');
      expect(byContact.developer, 'hiJiwho@example.com');
      expect(byUrl.developer, 'https://github.com/hiJiwho');
      expect(blankNameFallsToGithub.developer, 'hiJiwho');

      for (final m in [
        byGithub,
        byContact,
        byUrl,
        blankNameFallsToGithub,
      ]) {
        expect(m.developer, isNot(contains('{')));
      }
    });

    test('returns empty string for null, empty Map, unknown keys, or non-string', () {
      final samples = <dynamic>[
        null,
        '',
        '   ',
        <String, dynamic>{},
        {'unknown': 'value'},
        {'name': 123},
        42,
        ['hiJiwho'],
      ];
      for (final raw in samples) {
        final topLevel = parseBodockDeveloperName(raw);
        final viaStatic = BodockModuleManifest.parseDeveloperName(raw);
        expect(topLevel, '');
        expect(viaStatic, '');
        expect(topLevel, isNot(contains('{')));
      }
    });

    test('resolvedDeveloperName safely parses raw Map even if developer field is empty', () {
      const manifest = BodockModuleManifest(
        id: 'com.hijiwho.rawonly',
        name: 'Raw Only',
        version: '1.0.0',
        layer: BodockLayer.thirdmod,
        entry: 'index.html',
        developer: '',
        raw: <String, dynamic>{
          'developer': {'name': 'hiJiwho', 'github': 'hiJiwho'},
        },
      );
      expect(manifest.resolvedDeveloperName, 'hiJiwho');
      expect(manifest.resolvedDeveloperName, isNot(contains('{')));
    });
  });

  group('BodockStoreView developer label rendering', () {
    testWidgets(
      'renders hiJiwho and never {name: ...} on store card for Map developer JSON',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final thirdPartyMod = BodockModuleManifest.fromJson({
          'id': 'com.hijiwho.quiz',
          'name': 'QuizBoard',
          'version': '1.2.0',
          'tier': 'third',
          'description': 'Interactive quiz module',
          'modes': ['classroom', 'teacher'],
          'developer': {'name': 'hiJiwho', 'github': 'hiJiwho'},
        });
        manager.seedStoreStateForTest(
          installedModules: [thirdPartyMod],
          registryModules: [thirdPartyMod],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BodockStoreView(manager: manager),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('hiJiwho'), findsWidgets);
        expect(find.textContaining('{name:'), findsNothing);
      },
    );
  });
}
