import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/models/launcher_preferences.dart';
import 'package:bodock_class/services/launcher_engine_client.dart';
import 'package:bodock_class/widgets/launcher_icon.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('v0.8.0 Grid Profiles & 6-Widget Boardest Class Dashboard Preset', () {
    test('supports 15×9 landscape and 9×15 portrait fine-grid profiles', () {
      expect(LauncherGridOption.grid15x9.columns, 15);
      expect(LauncherGridOption.grid15x9.rows, 9);
      expect(LauncherGridOption.grid15x9.label, '15×9');
      expect(LauncherGridOption.grid15x9.isLandscapeProfile, isTrue);
      expect(LauncherGridOption.grid15x9.isFineGrid, isTrue);
      expect(LauncherGridOption.defaultLandscape, LauncherGridOption.grid15x9);
      expect(
        LauncherGridOption.fromDimensions(15, 9),
        LauncherGridOption.grid15x9,
      );

      expect(LauncherGridOption.grid9x15.columns, 9);
      expect(LauncherGridOption.grid9x15.rows, 15);
      expect(LauncherGridOption.grid9x15.label, '9×15');
      expect(LauncherGridOption.grid9x15.isLandscapeProfile, isFalse);
      expect(LauncherGridOption.grid9x15.isFineGrid, isTrue);
      expect(LauncherGridOption.defaultPortrait, LauncherGridOption.grid9x15);
      expect(
        LauncherGridOption.fromDimensions(9, 15),
        LauncherGridOption.grid9x15,
      );
    });

    test(
      'default Boardest Class dashboard preset populates all 6 core widgets',
      () async {
        final client = LauncherEngineClient(enableProcessSpawn: false);
        final state = await client.connect();
        final widgets = state.items
            .where((i) => i.itemType == AospFavorites.itemTypeCustomAppWidget)
            .toList();
        final widgetUrls = widgets.map((i) => i.url ?? '').toList();

        expect(widgets.length, greaterThanOrEqualTo(6));
        expect(
          widgetUrls,
          containsAll(<String>[
            'widget://bodock_big_clock',
            'widget://bodock_current_class',
            'widget://bodock_meal_today',
            'widget://bodock_daily_timetable',
            'widget://bodock_assessment_list',
            'widget://bodock_cloud_storage',
          ]),
        );
      },
    );
  });

  group('v0.8.0 Launcher-Independent Plugin Auto-Update', () {
    test(
      'silentSyncAndForceUpdateAll detects newer registry.json version without launcher binary update and findModuleById resolves version-agnostically',
      () async {
        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        try {
          var registryHits = 0;
          server.listen((HttpRequest req) async {
            if (req.uri.path == '/registry.json') {
              registryHits++;
              final payload = jsonEncode(<String, dynamic>{
                'portalUrl': 'http://127.0.0.1:${server.port}',
                'cdnBaseUrl': 'http://127.0.0.1:${server.port}/modules',
                'presets': <String, dynamic>{},
                'modules': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'mod-clock',
                    'name': 'ClockDock',
                    'version': '0.8.1.0',
                    'layer': 'firstmod',
                    'entry': 'logic.js',
                    'category': 'classroom',
                    'description': '교실 시계 · 타이머 · 스톱워치',
                    'roles': <String>['class', 'teacher'],
                  },
                  <String, dynamic>{
                    'id': 'com.edu.quizmaster',
                    'name': 'QuizMaster',
                    'version': '0.8.1.0',
                    'layer': 'secondmod',
                    'entry': 'index.html',
                    'url': 'https://quizmaster.example.edu',
                    'developer': 'EduLabs',
                    'category': 'education',
                    'description': '3rd-party interactive classroom quiz',
                    'roles': <String>['class', 'teacher'],
                  },
                ],
              });
              req.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..write(payload);
              await req.response.close();
            } else if (req.uri.path == '/sysmod/registry.json') {
              final payload = jsonEncode(<String, dynamic>{
                'portalUrl': 'http://127.0.0.1:${server.port}',
                'cdnBaseUrl': 'http://127.0.0.1:${server.port}/sysmod',
                'presets': <String, dynamic>{},
                'modules': const <Map<String, dynamic>>[],
              });
              req.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..write(payload);
              await req.response.close();
            } else {
              req.response.statusCode = HttpStatus.notFound;
              await req.response.close();
            }
          });

          final baseUrl = 'http://127.0.0.1:${server.port}';
          final manager = BodockModuleManager(
            registryUrl: '$baseUrl/registry.json',
            sysmodRegistryUrl: '$baseUrl/sysmod/registry.json',
          );
          addTearDown(manager.dispose);

          // Pre-install older 0.7.0.0 versions of both a first-party and 3rd-party module.
          await manager.installModule(
            const BodockModuleManifest(
              id: 'mod-clock',
              name: 'ClockDock',
              version: '0.7.0.0',
              layer: BodockLayer.firstmod,
              entry: 'logic.js',
              roles: ['class', 'teacher'],
            ),
          );
          await manager.installModule(
            const BodockModuleManifest(
              id: 'com.edu.quizmaster',
              name: 'QuizMaster',
              version: '0.7.0.0',
              layer: BodockLayer.secondmod,
              entry: 'index.html',
              url: 'https://quizmaster.example.edu',
              developer: 'EduLabs',
              roles: ['class', 'teacher'],
            ),
          );

          expect(manager.findModuleById('mod-clock')?.version, '0.7.0.0');
          expect(
            manager.findModuleById('com.edu.quizmaster')?.version,
            '0.7.0.0',
          );

          // Silent boot-time sync detects newer 0.8.1.0 modules and updates them
          // independently of the launcher binary version.
          final updatedCount = await manager.silentSyncAndForceUpdateAll(
            timeout: const Duration(seconds: 5),
          );

          expect(registryHits, greaterThanOrEqualTo(1));
          expect(updatedCount, greaterThanOrEqualTo(2));

          // findModuleById resolves updated modules purely by ID (version-agnostically).
          final updatedClock = manager.findModuleById('mod-clock');
          final updatedThirdParty = manager.findModuleById('com.edu.quizmaster');
          expect(updatedClock, isNotNull);
          expect(updatedClock!.version, '0.8.1.0');
          expect(updatedThirdParty, isNotNull);
          expect(updatedThirdParty!.version, '0.8.1.0');
        } finally {
          await server.close(force: true);
          HttpOverrides.global = prevOverrides;
        }
      },
    );
  });

  group('v0.8.0 LauncherIcon 3rd-Party Visual Distinction', () {
    testWidgets(
      'renders custom accent color and 3RD badge for non-first-party bodock:// items while keeping official BodockPluginLogo for first-party modules',
      (tester) async {
        const thirdPartyItem = LauncherItem(
          id: 901,
          title: 'QuizMaster',
          itemType: AospFavorites.itemTypeApplication,
          packageName: 'bodock.module.com.edu.quizmaster',
          url: 'bodock://com.edu.quizmaster',
          colorValue: 0xFFEC4899,
        );
        const firstPartyItem = LauncherItem(
          id: 902,
          title: 'ClockDock',
          itemType: AospFavorites.itemTypeApplication,
          packageName: 'bodock.module.mod-clock',
          url: 'bodock://mod-clock',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 84,
                    height: 92,
                    child: LauncherIcon(
                      item: thirdPartyItem,
                      onTap: () {},
                    ),
                  ),
                  SizedBox(
                    width: 84,
                    height: 92,
                    child: LauncherIcon(
                      item: firstPartyItem,
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('bodock_third_party_badge_com.edu.quizmaster')),
          findsOneWidget,
        );
        expect(find.text('3RD'), findsOneWidget);
        expect(find.byType(BodockPluginLogo), findsOneWidget);
      },
    );
  });
}
