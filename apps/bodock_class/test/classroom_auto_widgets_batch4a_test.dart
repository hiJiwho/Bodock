import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeInstalledManager extends BodockModuleManager {
  _FakeInstalledManager(this._mods);
  final List<BodockModuleManifest> _mods;

  @override
  List<BodockModuleManifest> get installedModules => _mods;
}

BodockModuleManifest _mkInstalled(String id, String name) {
  return BodockModuleManifest(
    id: id,
    name: name,
    version: '2.0.0',
    layer: BodockLayer.firstmod,
    entry: 'main.dart',
    description: name,
    modes: const ['classroom', 'teacher'],
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Batch 4A — WEB-17 (Classroom Dashboard Auto Widgets)', () {
    test('returns empty list when manager is null or has no installed classroom modules', () {
      expect(HomeScreen.buildClassroomAutoWidgetSpecs(null), isEmpty);

      final emptyManager = BodockModuleManager();
      addTearDown(emptyManager.dispose);
      expect(HomeScreen.buildClassroomAutoWidgetSpecs(emptyManager), isEmpty);
    });

    test('places ClockDock, TimetableDock, EatDock, TaskDock, CloudDock widgets matching installed OOBE modules', () {
      final manager = _FakeInstalledManager([
        _mkInstalled('clock', 'ClockDock'),
        _mkInstalled('timetable', 'TimetableDock'),
        _mkInstalled('meal', 'EatDock'),
        _mkInstalled('assessment', 'TaskDock'),
        _mkInstalled('cloud', 'CloudDock'),
        _mkInstalled('pendock', 'PenDock'),
      ]);
      addTearDown(manager.dispose);

      final specs = HomeScreen.buildClassroomAutoWidgetSpecs(manager);
      final urls = specs.map((s) => s.url).toList();
      expect(
        urls,
        containsAllInOrder(<String>[
          'widget://bodock_big_clock',
          'widget://bodock_daily_timetable',
          'widget://bodock_meal_today',
          'widget://bodock_assessment_list',
          'widget://bodock_cloud_storage',
        ]),
      );
    });

    test('only generates widgets for actually installed modules', () {
      final manager = _FakeInstalledManager([
        _mkInstalled('mod-clock', 'ClockDock'),
        _mkInstalled('mod-meal', 'EatDock'),
      ]);
      addTearDown(manager.dispose);

      final specs = HomeScreen.buildClassroomAutoWidgetSpecs(manager);
      final urls = specs.map((s) => s.url).toSet();
      expect(
        urls,
        equals(<String>{
          'widget://bodock_big_clock',
          'widget://bodock_meal_today',
        }),
      );
    });
  });
}
