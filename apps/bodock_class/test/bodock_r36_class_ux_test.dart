import 'package:bodock_class/screens/home_screen.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('R36 Clean Install Bento Widget Layout (지시 G)', () {
    test('buildClassroomAutoWidgetSpecs tiles 15x9 grid with 0 overlap and 135/135 cells', () async {
      final manager = BodockModuleManager();
      manager.seedStoreStateForTest(
        installedModules: const [
          BodockModuleManifest(id: 'mod-clock', name: 'ClockDock', version: '1.0.0', layer: BodockLayer.firstmod, entry: 'internal://clock'),
          BodockModuleManifest(id: 'mod-assessment', name: 'TaskDock', version: '1.0.0', layer: BodockLayer.firstmod, entry: 'internal://assessment'),
          BodockModuleManifest(id: 'mod-cloud', name: 'CloudDock', version: '1.0.0', layer: BodockLayer.firstmod, entry: 'internal://cloud'),
          BodockModuleManifest(id: 'mod-timetable', name: 'TimetableDock', version: '1.0.0', layer: BodockLayer.firstmod, entry: 'internal://timetable'),
          BodockModuleManifest(id: 'mod-meal', name: 'EatDock', version: '1.0.0', layer: BodockLayer.firstmod, entry: 'internal://meal'),
        ],
      );
      
      final specs = HomeScreen.buildClassroomAutoWidgetSpecs(manager);
      expect(specs.length, 5);

      final occupied = <String>{};
      for (final s in specs) {
        expect(s.cellX, greaterThanOrEqualTo(0));
        expect(s.cellY, greaterThanOrEqualTo(0));
        expect(s.cellX + s.spanX, lessThanOrEqualTo(15), reason: '${s.title} exceeds 15 cols');
        expect(s.cellY + s.spanY, lessThanOrEqualTo(9), reason: '${s.title} exceeds 9 rows');
        for (var x = s.cellX; x < s.cellX + s.spanX; x++) {
          for (var y = s.cellY; y < s.cellY + s.spanY; y++) {
            final cell = '$x,$y';
            expect(
              occupied.add(cell),
              isTrue,
              reason: 'Overlap at cell $cell for ${s.title}',
            );
          }
        }
      }
      expect(occupied.length, 15 * 9);
    });
  });
}
