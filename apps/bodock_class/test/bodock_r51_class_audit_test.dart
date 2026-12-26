@Timeout(Duration(seconds: 60))
library;

import 'dart:io';

import 'package:bodock_class/services/remote_wallpaper_service.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/apps/bodock_class/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel/lib').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  String read(String rel) => File('${repoRoot.path}/$rel').readAsStringSync();

  final emptyCatchRe = RegExp(r'catch\s*(?:\([^)]*\))?\s*\{\s*\}');
  final silentCatchRe = RegExp(r'catch\s*\(\s*_\s*\)');

  group('BDK-R51-09 [X26] RemoteWallpaperService silent catches log failures', () {
    final src = read('apps/bodock_class/lib/services/remote_wallpaper_service.dart');

    test('no silent catch(_) or empty catch remains', () {
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });

    test('every failure path logs through BodockErrorSanitizer', () {
      for (final tag in <String>[
        'cached path check failed',
        'cache directory scan failed',
        'manifest fetch skipped',
        'atomic wallpaper write failed',
        'cache dir candidate unusable',
        'cached file validation failed',
        'image cache evict skipped',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(
        src,
        contains(
          "import 'package:bodock_kernel/bodock_kernel.dart' show BodockErrorSanitizer;",
        ),
      );
      expect(
        'BodockErrorSanitizer.sanitize(e)'.allMatches(src).length,
        greaterThanOrEqualTo(7),
      );
    });

    test('wallpaper URI allowlist keeps https raw.githubusercontent only', () {
      expect(
        RemoteWallpaperService.isAllowedWallpaperUri(
          Uri.parse('https://raw.githubusercontent.com/hiJiwho/Bodock-releases/main/wallpapers/default.jpg'),
        ),
        isTrue,
      );
      expect(
        RemoteWallpaperService.isAllowedWallpaperUri(
          Uri.parse('http://raw.githubusercontent.com/hiJiwho/Bodock-releases/main/wallpapers/default.jpg'),
        ),
        isFalse,
      );
      expect(
        RemoteWallpaperService.isAllowedWallpaperUri(
          Uri.parse('https://evil.example.com/wallpaper.jpg'),
        ),
        isFalse,
      );
      expect(
        RemoteWallpaperService.isAllowedWallpaperUri(
          Uri.parse('https://user@raw.githubusercontent.com/wallpaper.jpg'),
        ),
        isFalse,
      );
    });
  });
}
