import 'package:bodock_standalone/src/standalone_web_drop_validation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BDK-R34-06: bodockValidateDroppedBdmFile edge-case hardening', () {
    test('accepts valid .web.BDM and .flutter.BDM filenames', () {
      expect(
        bodockValidateDroppedBdmFile(fileName: 'clock_widget.web.BDM', sizeBytes: 1024),
        isNull,
      );
      expect(
        bodockValidateDroppedBdmFile(fileName: 'my-module.flutter.bdm', sizeBytes: 2048),
        isNull,
      );
    });

    test('rejects Windows ADS colons, reserved device names, BiDi overrides, and empty stems', () {
      for (final bad in const [
        'evil.bdm:hidden.bdm',
        'CON.bdm',
        'CON .flutter.bdm',
        'nul.web.BDM',
        'COM0.bdm',
        'LPT\u00B9.bdm',
        'evil\u202Emdb.bdm',
        '.bdm',
        '.flutter.bdm',
        '.web.bdm',
        '../escape.bdm',
        'sub/dir.bdm',
        'sub\\dir.bdm',
        'bad<name>.bdm',
        'ctrl\x07.bdm',
      ]) {
        expect(
          bodockValidateDroppedBdmFile(fileName: bad, sizeBytes: 1024),
          isNotNull,
          reason: 'Expected "$bad" to be rejected',
        );
      }
    });
  });
}
