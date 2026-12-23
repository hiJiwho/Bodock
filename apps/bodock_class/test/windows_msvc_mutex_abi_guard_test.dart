import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Windows MSVC std::mutex ABI crash guard (Y-1)', () {
    test(
      'CMakeLists.txt defines _DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR before runner/plugins and bundles MSVC runtime DLLs',
      () {
        final cmakeFile = File('windows/CMakeLists.txt');
        expect(cmakeFile.existsSync(), isTrue);
        final content = cmakeFile.readAsStringSync();

        final mutexGuardIdx = content.indexOf(
          'add_compile_definitions(_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR)',
        );
        final runnerIdx = content.indexOf('add_subdirectory("runner")');
        final pluginsIdx = content.indexOf(
          'include(flutter/generated_plugins.cmake)',
        );

        expect(
          mutexGuardIdx,
          greaterThanOrEqualTo(0),
          reason:
              'Must define _DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR to prevent 0xC0000005 in MSVCP140.dll < 14.40 (_Mtx_lock)',
        );
        expect(
          mutexGuardIdx,
          lessThan(runnerIdx),
          reason: 'Must apply to runner target',
        );
        expect(
          mutexGuardIdx,
          lessThan(pluginsIdx),
          reason: 'Must apply to bundled native plugins (e.g. webview_windows)',
        );
        expect(
          content,
          contains('include(InstallRequiredSystemLibraries)'),
          reason: 'Must bundle matching MSVC runtime DLLs in Release builds',
        );
      },
    );
  });
}
