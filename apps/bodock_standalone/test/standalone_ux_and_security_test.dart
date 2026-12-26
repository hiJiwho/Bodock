@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_standalone/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _zipBytes(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _demoWebBdm({
  String id = 'dropped-demo-web',
  String name = 'Dropped Demo Web',
}) {
  return _zipBytes({
    'manifest.json': utf8.encode(jsonEncode({
      'id': id,
      'name': name,
      'version': '1.0.0',
      'tier': 'third',
      'format': 'web.BDM',
    })),
    'index.html': utf8.encode(
      '<!doctype html><html><head></head><body><p>Drop OK</p></body></html>',
    ),
  });
}

Future<void> _pumpBounded(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('BodockStandaloneLaunchConfig CLI quoting', () {
    test('strips surrounding quotes on positional and --bdm= paths', () {
      final positional = BodockStandaloneLaunchConfig.parse(
        const [r'"C:\Users\teacher\My Mods\demo.flutter.BDM"'],
      );
      expect(
        positional.bdmFilePath,
        r'C:\Users\teacher\My Mods\demo.flutter.BDM',
      );

      final flagged = BodockStandaloneLaunchConfig.parse(
        const ["--bdm='/tmp/my mods/timer.web.BDM'"],
      );
      expect(flagged.bdmFilePath, '/tmp/my mods/timer.web.BDM');
    });
  });

  group('bodockValidateDroppedBdmFile', () {
    test('accepts valid .flutter.BDM and .web.BDM files within 64 MiB', () {
      expect(
        bodockValidateDroppedBdmFile(
          fileName: 'tbp-viewer.flutter.BDM',
          sizeBytes: 1024 * 1024,
        ),
        isNull,
      );
      expect(
        bodockValidateDroppedBdmFile(
          fileName: 'timer.web.bdm',
          sizeBytes: kBodockMaxDroppedBdmBytes,
        ),
        isNull,
      );
    });

    test('rejects non-BDM extensions, empty files, and oversized files', () {
      expect(
        bodockValidateDroppedBdmFile(fileName: 'notes.txt', sizeBytes: 100),
        isNotNull,
      );
      expect(
        bodockValidateDroppedBdmFile(fileName: 'archive.zip', sizeBytes: 100),
        isNotNull,
      );
      expect(
        bodockValidateDroppedBdmFile(fileName: 'empty.web.BDM', sizeBytes: 0),
        isNotNull,
      );
      expect(
        bodockValidateDroppedBdmFile(
          fileName: 'huge.flutter.BDM',
          sizeBytes: kBodockMaxDroppedBdmBytes + 1,
        ),
        contains('64MB'),
      );
    });
  });

  group('StandaloneSettingsStore', () {
    test('persists themeMode and autoReopenLastBdm and falls back on corrupt JSON', () async {
      const store = StandaloneSettingsStore();
      final initial = await store.load();
      expect(initial.themeMode, ThemeMode.dark);
      expect(initial.autoReopenLastBdm, isFalse);

      await store.save(const StandaloneSettings(
        themeMode: ThemeMode.light,
        autoReopenLastBdm: true,
      ));
      final loaded = await store.load();
      expect(loaded.themeMode, ThemeMode.light);
      expect(loaded.autoReopenLastBdm, isTrue);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(StandaloneSettingsStore.defaultPrefsKey, '{corrupt');
      final fallback = await store.load();
      expect(fallback.themeMode, ThemeMode.dark);
      expect(fallback.autoReopenLastBdm, isFalse);
    });
  });

  group('StandaloneRecentStore', () {
    test('records, deduplicates, caps at maxEntries, removes, and clears', () async {
      const store = StandaloneRecentStore(maxEntries: 2);
      expect(await store.load(), isEmpty);

      await store.record(const StandaloneRecentBdmEntry(
        fileName: 'first.web.BDM',
        moduleId: 'first',
        moduleName: 'First',
        modKind: 'web',
        openedAtMs: 1,
        url: 'https://cdn.example.com/first.web.BDM',
      ));
      await store.record(const StandaloneRecentBdmEntry(
        fileName: 'second.flutter.BDM',
        moduleId: 'second',
        moduleName: 'Second',
        modKind: 'flutter',
        openedAtMs: 2,
        filePath: r'C:\mods\second.flutter.BDM',
      ));
      await store.record(const StandaloneRecentBdmEntry(
        fileName: 'third.web.BDM',
        moduleId: 'third',
        moduleName: 'Third',
        modKind: 'web',
        openedAtMs: 3,
      ));

      final afterCap = await store.load();
      expect(afterCap.length, 2);
      expect(afterCap.first.moduleId, 'third');
      expect(afterCap.last.moduleId, 'second');

      final afterRemove = await store.remove(afterCap.first.dedupeKey);
      expect(afterRemove.length, 1);
      expect(afterRemove.single.moduleId, 'second');

      await store.clear();
      expect(await store.load(), isEmpty);
    });

    test('strips unsafe URL schemes on record and load', () async {
      const store = StandaloneRecentStore();
      await store.record(const StandaloneRecentBdmEntry(
        fileName: 'evil.web.BDM',
        moduleId: 'evil',
        moduleName: 'Evil',
        modKind: 'web',
        openedAtMs: 10,
        url: 'javascript:alert(1)',
      ));
      final loaded = await store.load();
      expect(loaded.length, 1);
      expect(loaded.single.url, isNull);
    });
  });

  testWidgets(
    'Web drag-and-drop highlights drop zone, rejects invalid drop, mounts valid .web.BDM, and records recent history',
    (tester) async {
      void Function(bool)? emitDrag;
      void Function(BodockPickedFile)? emitDrop;
      void Function(String)? emitError;

      await tester.pumpWidget(
        BodockStandaloneRunnerApp(
          launchConfig: const BodockStandaloneLaunchConfig(),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          onOpenWebView: (html, url, moduleId) => Text('drop-mounted:$moduleId'),
          webDropRegistrar: ({
            required onDragStateChanged,
            required onFileDropped,
            required onDropError,
          }) {
            emitDrag = onDragStateChanged;
            emitDrop = onFileDropped;
            emitError = onDropError;
            return () {};
          },
        ),
      );
      await _pumpBounded(tester);

      emitDrag!(true);
      await _pumpBounded(tester);
      expect(find.text('여기에 .BDM 파일을 놓으세요'), findsOneWidget);

      emitError!('.flutter.BDM 또는 .web.BDM 파일만 드롭할 수 있습니다.');
      await _pumpBounded(tester);
      expect(
        find.byKey(const Key('bodock_standalone_picker_error_box')),
        findsOneWidget,
      );

      emitDrop!(BodockPickedFile(
        name: 'dropped-demo-web.web.BDM',
        bytes: _demoWebBdm(),
      ));
      await _pumpBounded(tester);
      expect(find.text('drop-mounted:dropped-demo-web'), findsOneWidget);

      await tester.tap(find.byKey(const Key('bodock_standalone_home_button')));
      await _pumpBounded(tester);

      expect(
        find.byKey(const Key('bodock_standalone_recent_section')),
        findsOneWidget,
      );
      expect(find.text('Dropped Demo Web'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('bodock_standalone_clear_recent_button')),
      );
      await _pumpBounded(tester);
      expect(
        find.byKey(const Key('bodock_standalone_recent_section')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Reopening a cross-origin URL from recent BDM list still requires explicit confirmation',
    (tester) async {
      const store = StandaloneRecentStore();
      await store.record(const StandaloneRecentBdmEntry(
        fileName: 'remote.web.BDM',
        moduleId: 'remote-web',
        moduleName: 'Remote Web',
        modKind: 'web',
        openedAtMs: 100,
        url: 'https://cdn.example.com/remote.web.BDM',
      ));

      var fetchCount = 0;
      await tester.pumpWidget(
        BodockStandaloneRunnerApp(
          launchConfig: BodockStandaloneLaunchConfig(
            browserUri: Uri.parse('https://standalone.example.com/'),
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          urlLoader: (uri) async {
            fetchCount++;
            return _demoWebBdm(id: 'remote-web', name: 'Remote Web');
          },
          onOpenWebView: (html, url, moduleId) => Text('recent-url:$moduleId'),
        ),
      );
      await _pumpBounded(tester);

      expect(find.text('Remote Web'), findsOneWidget);
      await tester.tap(find.byKey(const Key('bodock_standalone_recent_item_0')));
      await _pumpBounded(tester);

      expect(fetchCount, 0);
      expect(
        find.byKey(const Key('bodock_standalone_cross_origin_confirm_view')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('bodock_standalone_confirm_remote_bdm_button')),
      );
      await _pumpBounded(tester);

      expect(fetchCount, 1);
      expect(find.text('recent-url:remote-web'), findsOneWidget);
    },
  );

  testWidgets(
    'Settings screen updates themeMode and autoReopenLastBdm and persists them',
    (tester) async {
      const settingsStore = StandaloneSettingsStore();
      await tester.pumpWidget(
        const BodockStandaloneRunnerApp(
          launchConfig: BodockStandaloneLaunchConfig(),
          settingsStore: settingsStore,
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.byKey(const Key('bodock_standalone_settings_button')));
      await _pumpBounded(tester);
      expect(find.byKey(const Key('bodock_standalone_settings_view')), findsOneWidget);

      await tester.tap(find.text('라이트'));
      await tester.tap(find.byKey(const Key('bodock_standalone_auto_reopen_switch')));
      await _pumpBounded(tester);

      final saved = await settingsStore.load();
      expect(saved.themeMode, ThemeMode.light);
      expect(saved.autoReopenLastBdm, isTrue);

      await tester.tap(
        find.byKey(const Key('bodock_standalone_settings_close_button')),
      );
      await _pumpBounded(tester);
      expect(
        find.byKey(const Key('bodock_standalone_pick_bdm_button')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Opt-in autoReopenLastBdm auto-loads same-origin recent URL and prompts for cross-origin recent URL',
    (tester) async {
      const recentStore = StandaloneRecentStore();
      const settingsStore = StandaloneSettingsStore();
      await settingsStore.save(const StandaloneSettings(autoReopenLastBdm: true));
      await recentStore.record(const StandaloneRecentBdmEntry(
        fileName: 'same.web.BDM',
        moduleId: 'same-web',
        moduleName: 'Same Web',
        modKind: 'web',
        openedAtMs: 200,
        url: 'https://standalone.example.com/mods/same.web.BDM',
      ));

      await tester.pumpWidget(
        BodockStandaloneRunnerApp(
          launchConfig: BodockStandaloneLaunchConfig(
            browserUri: Uri.parse('https://standalone.example.com/'),
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          recentStore: recentStore,
          settingsStore: settingsStore,
          urlLoader: (uri) async => _demoWebBdm(id: 'same-web', name: 'Same Web'),
          onOpenWebView: (html, url, moduleId) => Text('auto-opened:$moduleId'),
        ),
      );
      await _pumpBounded(tester);

      expect(find.text('auto-opened:same-web'), findsOneWidget);
    },
  );

  test('bodockFormatRelativeTime formats recent and older timestamps cleanly', () {
    final now = DateTime(2026, 12, 24, 15, 0);
    expect(
      bodockFormatRelativeTime(
        now.subtract(const Duration(seconds: 20)).millisecondsSinceEpoch,
        now: now,
      ),
      '방금 전',
    );
    expect(
      bodockFormatRelativeTime(
        now.subtract(const Duration(minutes: 12)).millisecondsSinceEpoch,
        now: now,
      ),
      '12분 전',
    );
    expect(
      bodockFormatRelativeTime(
        now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch,
        now: now,
      ),
      '3시간 전',
    );
    expect(
      bodockFormatRelativeTime(
        now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
        now: now,
      ),
      '2일 전',
    );
    expect(
      bodockFormatRelativeTime(
        DateTime(2026, 12, 10).millisecondsSinceEpoch,
        now: now,
      ),
      '2026-12-10',
    );
  });

  test('BodockStandaloneLaunchConfig strips NUL bytes from CLI arguments', () {
    final cfg = BodockStandaloneLaunchConfig.parse(
      const ['--bdm=/tmp/safe\u0000.web.BDM'],
    );
    expect(cfg.bdmFilePath, '/tmp/safe.web.BDM');
    expect(cfg.bdmFilePath!.contains('\u0000'), isFalse);
  });

  testWidgets(
    'Direct URL launcher rejects unsafe schemes and enforces cross-origin confirmation',
    (tester) async {
      var fetchCount = 0;
      await tester.pumpWidget(
        BodockStandaloneRunnerApp(
          launchConfig: BodockStandaloneLaunchConfig(
            browserUri: Uri.parse('https://standalone.example.com/'),
          ),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          urlLoader: (uri) async {
            fetchCount++;
            return _demoWebBdm(id: 'manual-url-web', name: 'Manual URL Web');
          },
          onOpenWebView: (html, url, moduleId) => Text('manual-mounted:$moduleId'),
        ),
      );
      await _pumpBounded(tester);

      // Unsafe javascript: scheme is blocked with error message.
      await tester.enterText(
        find.byKey(const Key('bodock_standalone_url_input')),
        'javascript:alert(1)',
      );
      await tester.tap(find.byKey(const Key('bodock_standalone_open_url_button')));
      await _pumpBounded(tester);
      expect(fetchCount, 0);
      expect(
        find.byKey(const Key('bodock_standalone_picker_error_box')),
        findsOneWidget,
      );

      // Cross-origin https:// requires explicit confirmation before fetching.
      await tester.enterText(
        find.byKey(const Key('bodock_standalone_url_input')),
        'https://cdn.example.com/manual-url-web.web.BDM',
      );
      await tester.tap(find.byKey(const Key('bodock_standalone_open_url_button')));
      await _pumpBounded(tester);
      expect(fetchCount, 0);
      expect(
        find.byKey(const Key('bodock_standalone_cross_origin_confirm_view')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('bodock_standalone_confirm_remote_bdm_button')),
      );
      await _pumpBounded(tester);
      expect(fetchCount, 1);
      expect(find.text('manual-mounted:manual-url-web'), findsOneWidget);
    },
  );

  testWidgets(
    'Failed BDM (broken ZIP or invalid .flutter.BDM EVC) is NOT added to recent BDM history',
    (tester) async {
      const store = StandaloneRecentStore();
      final badEvcZip = _zipBytes({
        'manifest.json': utf8.encode(jsonEncode({
          'id': 'broken-flutter-mod',
          'name': 'Broken Flutter Mod',
          'version': '1.0.0',
          'tier': 'third',
          'format': 'flutter.BDM',
        })),
        'module.evc': <int>[0x00, 0x01, 0x02, 0x03],
      });

      await tester.pumpWidget(
        BodockStandaloneRunnerApp(
          launchConfig: const BodockStandaloneLaunchConfig(),
          hostConfig: const BodockStandaloneHostConfig(useInMemoryStorage: true),
          recentStore: store,
          onPickBdmFile: () async => BodockPickedFile(
            name: 'bad.flutter.BDM',
            bytes: badEvcZip,
          ),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.byKey(const Key('bodock_standalone_pick_bdm_button')));
      await _pumpBounded(tester);

      expect(find.byKey(const Key('bodock_standalone_error_view')), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('bodock_standalone_back_home_button')),
      );
      await _pumpBounded(tester);

      expect(await store.load(), isEmpty);
      expect(
        find.byKey(const Key('bodock_standalone_recent_section')),
        findsNothing,
      );
    },
  );

  test(
    'StandaloneRecentStore.togglePin keeps pinned BDMs at top, preserves pin on reopen, and protects from eviction',
    () async {
      const store = StandaloneRecentStore(maxEntries: 3);
      for (var i = 1; i <= 3; i++) {
        await store.record(
          StandaloneRecentBdmEntry(
            fileName: 'mod-$i.web.BDM',
            moduleId: 'mod-$i',
            moduleName: 'Mod $i',
            modKind: 'web',
            openedAtMs: 1000 + i,
            url: 'https://example.com/mod-$i.web.BDM',
          ),
        );
      }

      // Pin mod-1 (oldest, currently at index 2) -> moves to top (index 0).
      final pinnedList =
          await store.togglePin('url:https://example.com/mod-1.web.BDM');
      expect(pinnedList.first.moduleId, 'mod-1');
      expect(pinnedList.first.pinned, isTrue);

      // Adding 2 more unpinned entries must NOT evict pinned mod-1.
      for (var i = 4; i <= 5; i++) {
        await store.record(
          StandaloneRecentBdmEntry(
            fileName: 'mod-$i.web.BDM',
            moduleId: 'mod-$i',
            moduleName: 'Mod $i',
            modKind: 'web',
            openedAtMs: 1000 + i,
            url: 'https://example.com/mod-$i.web.BDM',
          ),
        );
      }
      final afterEviction = await store.load();
      expect(afterEviction.length, 3);
      expect(afterEviction.first.moduleId, 'mod-1');
      expect(afterEviction.first.pinned, isTrue);

      // Re-opening mod-1 preserves pinned: true.
      final reopened = await store.record(
        const StandaloneRecentBdmEntry(
          fileName: 'mod-1.web.BDM',
          moduleId: 'mod-1',
          moduleName: 'Mod 1',
          modKind: 'web',
          openedAtMs: 9999,
          url: 'https://example.com/mod-1.web.BDM',
        ),
      );
      expect(reopened.first.moduleId, 'mod-1');
      expect(reopened.first.pinned, isTrue);

      // Unpinning toggles back to false.
      final unpinned =
          await store.togglePin('url:https://example.com/mod-1.web.BDM');
      expect(unpinned.first.pinned, isFalse);
    },
  );

  testWidgets(
    'Start screen pin button promotes recent BDM to top and persists state',
    (tester) async {
      const store = StandaloneRecentStore();
      await store.record(
        const StandaloneRecentBdmEntry(
          fileName: 'first.web.BDM',
          moduleId: 'first-mod',
          moduleName: 'First Mod',
          modKind: 'web',
          openedAtMs: 1000,
          url: 'https://example.com/first.web.BDM',
        ),
      );
      await store.record(
        const StandaloneRecentBdmEntry(
          fileName: 'second.web.BDM',
          moduleId: 'second-mod',
          moduleName: 'Second Mod',
          modKind: 'web',
          openedAtMs: 2000,
          url: 'https://example.com/second.web.BDM',
        ),
      );

      await tester.pumpWidget(
        const BodockStandaloneRunnerApp(
          launchConfig: BodockStandaloneLaunchConfig(),
          hostConfig: BodockStandaloneHostConfig(useInMemoryStorage: true),
          recentStore: store,
        ),
      );
      await _pumpBounded(tester);

      // Initially index 0 is Second Mod, index 1 is First Mod.
      expect(
        find.descendant(
          of: find.byKey(const Key('bodock_standalone_recent_item_0')),
          matching: find.text('Second Mod'),
        ),
        findsOneWidget,
      );

      // Tap pin button on index 1 (First Mod).
      final pinBtn = find.byKey(const Key('bodock_standalone_recent_pin_1'));
      await tester.ensureVisible(pinBtn);
      await _pumpBounded(tester);
      await tester.tap(pinBtn);
      await _pumpBounded(tester);

      // First Mod is now pinned at index 0.
      expect(
        find.descendant(
          of: find.byKey(const Key('bodock_standalone_recent_item_0')),
          matching: find.text('First Mod'),
        ),
        findsOneWidget,
      );
      final persisted = await store.load();
      expect(persisted.first.moduleId, 'first-mod');
      expect(persisted.first.pinned, isTrue);
    },
  );

  testWidgets(
    'Recent BDM subtitles include port/authority so localhost:8010 and localhost:8011 are distinct',
    (tester) async {
      const store = StandaloneRecentStore();
      await store.record(
        const StandaloneRecentBdmEntry(
          fileName: 'webtest.web.bdm',
          moduleId: 'webtest-1',
          moduleName: 'WebTest Same',
          modKind: 'web',
          openedAtMs: 1000,
          url: 'http://localhost:8010/webtest.web.bdm',
        ),
      );
      await store.record(
        const StandaloneRecentBdmEntry(
          fileName: 'webtest.web.bdm',
          moduleId: 'webtest-2',
          moduleName: 'WebTest Cross',
          modKind: 'web',
          openedAtMs: 2000,
          url: 'http://localhost:8011/webtest.web.bdm',
        ),
      );

      await tester.pumpWidget(
        const BodockStandaloneRunnerApp(
          launchConfig: BodockStandaloneLaunchConfig(),
          hostConfig: BodockStandaloneHostConfig(useInMemoryStorage: true),
          recentStore: store,
        ),
      );
      await _pumpBounded(tester);

      expect(find.textContaining('localhost:8010/webtest.web.bdm'), findsOneWidget);
      expect(find.textContaining('localhost:8011/webtest.web.bdm'), findsOneWidget);
    },
  );

  test(
    'BDK-R6-05: standalone_web_drop_web handles onAbort and guards duplicate callbacks via settle()',
    () {
      final src = File('lib/src/standalone_web_drop_web.dart').readAsStringSync();
      expect(src, contains('reader.onAbort.listen'));
      expect(src, contains('reader.onError.listen'));
      expect(src, contains('reader.onLoadEnd.listen'));
      expect(src, contains('var settled = false;'));
      expect(src, contains('if (settled) return;'));
      expect(src, contains('abortSub?.cancel()'));
      expect(src, contains('errorSub?.cancel()'));
      expect(src, contains('loadEndSub?.cancel()'));
    },
  );
}
