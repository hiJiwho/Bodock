import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ThrowingLoadStateManager extends BodockModuleManager {
  _ThrowingLoadStateManager() : super();

  int loadCalls = 0;

  @override
  Future<void> loadLocalState() async {
    loadCalls++;
    throw const FormatException('Unexpected character (at character 1)');
  }

  @override
  Future<void> installRequiredSystemModules({
    void Function(String status, double progress, int completed, int total)?
        onProgress,
  }) async {
    throw StateError('offline in test');
  }
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bodock_safe_prefs_test_');
    BodockSafePrefsGuard.clearDiagnosticsForTesting();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  String prefsPath() =>
      '${tempDir.path}${Platform.pathSeparator}shared_preferences.json';

  String logPath() =>
      '${tempDir.path}${Platform.pathSeparator}shared_preferences_recovery.log';

  DateTime fixedNow() => DateTime.utc(2026, 12, 23, 1, 35, 11);

  group('BodockSafePrefsGuard validation & quarantine', () {
    test('resolves default Windows APPDATA prefs path', () {
      final resolved = BodockSafePrefsGuard.resolveDefaultWindowsPrefsPath(
        envOverride: const {'APPDATA': r'C:\Users\Classroom\AppData\Roaming'},
        forceWindows: true,
      );
      expect(
        resolved,
        r'C:\Users\Classroom\AppData\Roaming\com.launcher3\Bo-dock\shared_preferences.json',
      );
      expect(
        BodockSafePrefsGuard.resolveDefaultWindowsPrefsPath(
          envOverride: const {'APPDATA': ''},
          forceWindows: true,
        ),
        isNull,
      );
    });

    test('quarantines 21,859-byte all-NUL (0x00) file and logs recovery', () {
      final path = prefsPath();
      final zeroBytes = Uint8List(21859);
      File(path).writeAsBytesSync(zeroBytes, flush: true);

      final event = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        path,
        now: fixedNow,
        recoveryLogPath: logPath(),
      );

      expect(event, isNotNull);
      expect(event!.reason, 'all_nul');
      expect(event.byteLength, 21859);
      expect(event.backupPath, endsWith('shared_preferences.json.corrupt-20261223T013511Z'));

      // Original corrupt file moved out of the way and evidence preserved.
      expect(File(path).existsSync(), isFalse);
      final backupFile = File(event.backupPath!);
      expect(backupFile.existsSync(), isTrue);
      expect(backupFile.readAsBytesSync().length, 21859);
      expect(backupFile.readAsBytesSync().every((b) => b == 0), isTrue);

      // In-memory diagnostics & JSONL recovery log recorded.
      expect(BodockSafePrefsGuard.lastRecovery, same(event));
      expect(BodockSafePrefsGuard.recoveryHistory, hasLength(1));
      final logLines = File(logPath()).readAsLinesSync();
      expect(logLines, hasLength(1));
      final parsedLog = jsonDecode(logLines.single) as Map<String, dynamic>;
      expect(parsedLog['reason'], 'all_nul');
      expect(parsedLog['byteLength'], 21859);
      expect(parsedLog['backupPath'], event.backupPath);
    });

    test('quarantines empty and whitespace-only files', () {
      final path = prefsPath();
      File(path).writeAsBytesSync(const <int>[], flush: true);

      final emptyEvent = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        path,
        now: fixedNow,
      );
      expect(emptyEvent, isNotNull);
      expect(emptyEvent!.reason, 'empty');
      expect(File(path).existsSync(), isFalse);

      File(path).writeAsStringSync('   \n\t  ', flush: true);
      final wsEvent = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        path,
        now: fixedNow,
      );
      expect(wsEvent, isNotNull);
      expect(wsEvent!.reason, 'empty');
      expect(wsEvent.backupPath, isNot(equals(emptyEvent.backupPath)));
      expect(File(wsEvent.backupPath!).existsSync(), isTrue);
    });

    test('quarantines truncated/invalid JSON and partial NUL bytes', () {
      final path = prefsPath();
      File(path).writeAsStringSync('{"flutter.oobe": tru', flush: true);

      final invalidEvent = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        path,
        now: fixedNow,
      );
      expect(invalidEvent, isNotNull);
      expect(invalidEvent!.reason, 'invalid_json');
      expect(File(path).existsSync(), isFalse);

      final partialNul = <int>[...utf8.encode('{"a":1}'), 0];
      File(path).writeAsBytesSync(partialNul, flush: true);
      final nulEvent = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        path,
        now: fixedNow,
      );
      expect(nulEvent, isNotNull);
      expect(nulEvent!.reason, 'contains_nul');
      expect(File(path).existsSync(), isFalse);
    });

    test('quarantines valid JSON that is not an object', () {
      final path = prefsPath();
      File(path).writeAsStringSync('["not", "an", "object"]', flush: true);

      final event = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        path,
        now: fixedNow,
      );
      expect(event, isNotNull);
      expect(event!.reason, 'non_object_json');
      expect(File(path).existsSync(), isFalse);
    });

    test('leaves valid JSON object completely untouched', () {
      final path = prefsPath();
      const validJson = '{"flutter.oobe_completed":true,"flutter.count":3}';
      File(path).writeAsStringSync(validJson, flush: true);

      final event = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        path,
        now: fixedNow,
        recoveryLogPath: logPath(),
      );

      expect(event, isNull);
      expect(File(path).existsSync(), isTrue);
      expect(File(path).readAsStringSync(), validJson);
      expect(File(logPath()).existsSync(), isFalse);
      expect(BodockSafePrefsGuard.lastRecovery, isNull);
      expect(BodockSafePrefsGuard.recoveryHistory, isEmpty);
    });

    test('returns null when prefs file does not exist', () {
      final event = BodockSafePrefsGuard.validateAndQuarantineFileSync(
        prefsPath(),
        now: fixedNow,
      );
      expect(event, isNull);
      expect(BodockSafePrefsGuard.recoveryHistory, isEmpty);
    });
  });

  group('BodockSafePrefsGuard atomic writes', () {
    test('writeJsonAtomic writes valid JSON via tmp+rename with no leftover .tmp', () async {
      final path = prefsPath();
      const v1 = '{"flutter.version":1}';
      const v2 = '{"flutter.version":2,"flutter.ok":true}';

      await BodockSafePrefsGuard.writeJsonAtomic(path, v1);
      expect(File(path).readAsStringSync(), v1);
      expect(File('$path.tmp').existsSync(), isFalse);

      await BodockSafePrefsGuard.writeJsonAtomic(path, v2);
      expect(File(path).readAsStringSync(), v2);
      expect(File('$path.tmp').existsSync(), isFalse);
    });

    test('writeJsonAtomicSync refuses invalid JSON and preserves existing valid file', () {
      final path = prefsPath();
      const good = '{"flutter.safe":true}';
      BodockSafePrefsGuard.writeJsonAtomicSync(path, good);

      expect(
        () => BodockSafePrefsGuard.writeJsonAtomicSync(path, '{broken'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => BodockSafePrefsGuard.writeJsonAtomicSync(path, '[]'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => BodockSafePrefsGuard.writeJsonAtomicSync(path, ''),
        throwsA(isA<FormatException>()),
      );
      expect(File(path).readAsStringSync(), good);
      expect(File('$path.tmp').existsSync(), isFalse);
    });
  });

  group('BodockSafePrefsGuard safeGetInstance & fallback boot', () {
    test('safeGetInstance quarantines corrupt file and retries successfully', () async {
      final path = prefsPath();
      File(path).writeAsBytesSync(Uint8List(1024), flush: true);

      var attempts = 0;
      final prefs = await BodockSafePrefsGuard.safeGetInstance(
        prefsPathOverride: path,
        recoveryLogPath: logPath(),
        now: fixedNow,
        getter: () async {
          attempts++;
          if (File(path).existsSync()) {
            throw const FormatException('Unexpected character (at character 1)');
          }
          return SharedPreferences.getInstance();
        },
      );

      expect(attempts, 2);
      expect(prefs, isNotNull);
      expect(File(path).existsSync(), isFalse);
      expect(BodockSafePrefsGuard.lastRecovery?.reason, 'all_nul');
    });

    test('safeGetInstance returns null when retry still throws', () async {
      final path = prefsPath();
      var attempts = 0;
      final prefs = await BodockSafePrefsGuard.safeGetInstance(
        prefsPathOverride: path,
        now: fixedNow,
        getter: () async {
          attempts++;
          throw const FormatException('Still corrupt');
        },
      );

      expect(attempts, 2);
      expect(prefs, isNull);
      expect(BodockSafePrefsGuard.lastRecovery?.reason, 'init_retry_failed');
    });

    testWidgets('BodockOobeFallback does not hang when loadLocalState throws', (
      tester,
    ) async {
      final manager = _ThrowingLoadStateManager();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockOobeFallback(
              manager: manager,
              presetId: 'class',
              title: 'Bo-dock',
              onReady: () {},
              skipRemoteBootstrap: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Actually called loadLocalState, caught FormatException, and moved past splash.
      expect(manager.loadCalls, 1);
      expect(BodockSafePrefsGuard.lastRecovery?.reason, 'load_local_state_exception');
      expect(find.text('로컬 모듈 상태 불러오는 중...'), findsNothing);
    });
  });
}
