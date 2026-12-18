import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/all_apps_drawer.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AllAppsDrawer developer label parsing', () {
    testWidgets(
      'renders hiJiwho and never {name: ...} for Map developer metadata',
      (tester) async {
        final manager = BodockModuleManager();
        addTearDown(manager.dispose);

        final parsedFromJson = BodockModuleManifest.fromJson({
          'id': 'com.hijiwho.quiz',
          'name': 'QuizBoard',
          'tier': 'third',
          'version': '1.0.0',
          'modes': ['classroom', 'teacher'],
          'developer': {'name': 'hiJiwho', 'github': 'hiJiwho'},
        });

        const rawFallbackOnly = BodockModuleManifest(
          id: 'com.hijiwho.rawmap',
          name: 'RawMapApp',
          version: '1.0.0',
          layer: BodockLayer.thirdmod,
          entry: 'index.html',
          developer: '',
          raw: <String, dynamic>{
            'developer': {'name': 'hiJiwho', 'github': 'hiJiwho'},
          },
        );

        manager.seedStoreStateForTest(
          installedModules: [parsedFromJson, rawFallbackOnly],
        );

        const apps = <LauncherItem>[
          LauncherItem(
            id: 1,
            title: 'QuizBoard',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.com.hijiwho.quiz',
            url: 'bodock://com.hijiwho.quiz',
          ),
          LauncherItem(
            id: 2,
            title: 'RawMapApp',
            itemType: AospFavorites.itemTypeApplication,
            packageName: 'bodock.module.com.hijiwho.rawmap',
            url: 'bodock://com.hijiwho.rawmap',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AllAppsDrawer(
                apps: apps,
                settings: const LauncherVisualSettings(),
                showSuggestions: false,
                bodockManager: manager,
                onLaunch: (_) {},
                onPinToHome: (_) {},
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('QuizBoard'), findsOneWidget);
        expect(find.text('RawMapApp'), findsOneWidget);
        expect(find.text('hiJiwho'), findsNWidgets(2));
        expect(find.textContaining('{name:'), findsNothing);
      },
    );
  });
}
