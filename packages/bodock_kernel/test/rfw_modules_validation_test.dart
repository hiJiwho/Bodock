import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rfw/formats.dart' show parseLibraryFile;

void main() {
  test('All Bodock-firstmod & Bodock-sysmod .rfwtxt files parse cleanly with Google RFW', () {
    final roots = [
      Directory('/working_dir/c_b29d0e9dc9c23834/Bodock-firstmod/modules'),
      Directory('/working_dir/c_b29d0e9dc9c23834/Bodock-sysmod/modules'),
    ];
    int parsedCount = 0;
    for (final root in roots) {
      if (!root.existsSync()) continue;
      for (final entity in root.listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.rfwtxt')) {
          final src = entity.readAsStringSync();
          final lib = parseLibraryFile(src);
          expect(lib.widgets.isNotEmpty, isTrue, reason: 'No widgets in ${entity.path}');
          parsedCount++;
        }
      }
    }
    expect(parsedCount, greaterThan(0));
  });
}
