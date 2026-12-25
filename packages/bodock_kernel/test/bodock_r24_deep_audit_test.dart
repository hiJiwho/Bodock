import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib/src/ui').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');

  group('BDK-R24-01: 15 src/ui files have 0 empty catch blocks', () {
    const zeroEmptyCatchFiles = [
      'packages/bodock_kernel/lib/src/ui/bodock_bootstrap_host.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_clock_chime_web.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_clock_timer_panel.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_module_launcher.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_module_sub_window_app.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_noise_audio_web.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_noise_meter_panel.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_pen_dock_file_saver_io.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_pen_dock_view.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_search_panel.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_tbp_capture_io.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_tbp_close_diag_io.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_tbp_package_io.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_team_scoreboard_panel.dart',
      'packages/bodock_kernel/lib/src/ui/bodock_video_player_panel.dart',
    ];

    for (final relPath in zeroEmptyCatchFiles) {
      test('$relPath has 0 empty catch blocks', () {
        final src = File('${repoRoot.path}/$relPath').readAsStringSync();
        final match = emptyCatchRe.firstMatch(src);
        expect(
          match,
          isNull,
          reason: '$relPath still contains empty catch: ${match?.group(0)}',
        );
      });
    }
  });
}
