@Timeout(Duration(seconds: 60))
library;

// BDK-R52-02 regression suite — Linux `zenity` picker result typing.
//
// Target repo path: packages/bodock_kernel/test/bodock_r52_bdk_02_file_picker_linux_test.dart
// Applied-patch baseline: bodock_r52_all_in_one.patch on hiJiwho/Bodock main@291e454d
//
// NOTE (2026-12-27): drafted without a Dart/Flutter SDK in the authoring
// environment. Static checks (bracket balance, symbol/import resolution,
// forbidden patterns) are recorded in static_check_output.txt. The suite has
// NOT been executed yet — PR CI `flutter test` is required.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/hosting').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

BodockModuleManager _offlineManager() => BodockModuleManager(
      registryUrl: 'http://127.0.0.1:1/registry.json',
      fallbackRegistryUrl: 'http://127.0.0.1:1/fallback.json',
      sysmodRegistryUrl: 'http://127.0.0.1:1/sysmod.json',
    );

/// Mirrors how `Process.run('zenity', ...)` resolves the executable from PATH.
bool _zenityOnPath() {
  try {
    final res =
        Process.runSync('sh', const <String>['-c', 'command -v zenity']);
    return res.exitCode == 0 && res.stdout.toString().trim().isNotEmpty;
  } on ProcessException {
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String read(String rel) => File('${repoRoot.path}/$rel').readAsStringSync();

  const managerRelPath =
      'packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart';
  const pickedFileRelPath =
      'packages/bodock_kernel/lib/src/runtime/bodock_picked_file.dart';
  const integratedViewRelPath =
      'packages/bodock_kernel/lib/src/ui/bodock_integrated_module_view.dart';

  final emptyCatchRe = RegExp(r'catch\s*(?:\([^)]*\))?\s*\{\s*\}');
  final silentCatchRe = RegExp(r'catch\s*\(\s*_\s*\)');

  group('BDK-R52-02 result model keeps picker outcomes apart', () {
    test('picked carries the file and is neither cancelled nor a failure', () {
      final file = BodockPickedFile(
        name: '활동지.pdf',
        bytes: Uint8List.fromList(utf8.encode('%PDF-1.4 bodock r52')),
      );
      final picked = BodockLocalFilePickResult.picked(file);
      expect(picked.status, BodockLocalFilePickStatus.picked);
      expect(picked.isPicked, isTrue);
      expect(picked.isCancelled, isFalse);
      expect(picked.isFailure, isFalse);
      expect(picked.file, same(file));
      expect(picked.message, isNull);
    });

    test('cancelled stays distinct from unavailable and failed', () {
      const cancelled = BodockLocalFilePickResult.cancelled();
      expect(cancelled.status, BodockLocalFilePickStatus.cancelled);
      expect(cancelled.isPicked, isFalse);
      expect(cancelled.isCancelled, isTrue);
      expect(cancelled.isFailure, isFalse);
      expect(cancelled.file, isNull);
      expect(cancelled.message, isNull);

      const unavailable = BodockLocalFilePickResult.unavailable('zenity 없음');
      expect(unavailable.status, BodockLocalFilePickStatus.unavailable);
      expect(unavailable.isCancelled, isFalse);
      expect(unavailable.isFailure, isTrue);
      expect(unavailable.file, isNull);
      expect(unavailable.message, 'zenity 없음');

      const failed = BodockLocalFilePickResult.failed('선택한 파일을 읽지 못했습니다');
      expect(failed.status, BodockLocalFilePickStatus.failed);
      expect(failed.isCancelled, isFalse);
      expect(failed.isFailure, isTrue);
      expect(failed.file, isNull);
      expect(failed.message, '선택한 파일을 읽지 못했습니다');
    });

    test('exposes exactly the four picker statuses', () {
      expect(
        BodockLocalFilePickStatus.values,
        const <BodockLocalFilePickStatus>[
          BodockLocalFilePickStatus.picked,
          BodockLocalFilePickStatus.cancelled,
          BodockLocalFilePickStatus.unavailable,
          BodockLocalFilePickStatus.failed,
        ],
      );
    });
  });

  group('BDK-R52-02 picker hook keeps the legacy null contract', () {
    test('picked real file returns name and bytes; cancelled hook returns null',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('bodock_r52_picker_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final realFile =
          File('${tempDir.path}${Platform.pathSeparator}활동지.pdf');
      final sourceBytes =
          utf8.encode('%PDF-1.4 bodock r52 picker regression');
      await realFile.writeAsBytes(sourceBytes, flush: true);

      final manager = _offlineManager();
      addTearDown(manager.dispose);

      manager.debugPickLocalFile = () async => BodockPickedFile(
            name: realFile.uri.pathSegments.last,
            bytes: await realFile.readAsBytes(),
            path: realFile.path,
          );

      final picked = await manager.pickLocalFileForUploadResult();
      expect(picked.status, BodockLocalFilePickStatus.picked);
      expect(picked.isPicked, isTrue);
      expect(picked.isFailure, isFalse);
      expect(picked.file, isNotNull);
      expect(picked.file!.name, '활동지.pdf');
      expect(picked.file!.bytes, sourceBytes);
      expect(picked.file!.path, realFile.path);

      // Legacy entry point still returns the picked file for old call sites.
      final legacyPicked = await manager.pickLocalFileForUpload();
      expect(legacyPicked, isNotNull);
      expect(legacyPicked!.name, '활동지.pdf');
      expect(legacyPicked.bytes, sourceBytes);

      manager.debugPickLocalFile = () async => null;
      final cancelled = await manager.pickLocalFileForUploadResult();
      expect(cancelled.status, BodockLocalFilePickStatus.cancelled);
      expect(cancelled.isCancelled, isTrue);
      expect(cancelled.isFailure, isFalse);
      expect(cancelled.file, isNull);
      expect(await manager.pickLocalFileForUpload(), isNull);
    });
  });

  group('BDK-R52-02 Linux zenity failures are reported instead of a cancel', () {
    test('missing zenity returns unavailable with the install guidance',
        () async {
      if (!Platform.isLinux) return;
      if (_zenityOnPath()) return; // A real dialog would block the test run.

      final manager = _offlineManager();
      addTearDown(manager.dispose);

      final result = await manager.pickLocalFileForUploadResult();
      expect(result.status, BodockLocalFilePickStatus.unavailable);
      expect(result.isFailure, isTrue);
      expect(result.isCancelled, isFalse);
      expect(result.isPicked, isFalse);
      expect(result.file, isNull);
      expect(result.message, isNotNull);
      expect(result.message, contains('zenity'));
      expect(result.message, contains('설치'));

      // Legacy entry point keeps returning null for old call sites.
      expect(await manager.pickLocalFileForUpload(), isNull);
    });

    test('installed zenity without a display is a failure, not a cancel',
        () async {
      if (!Platform.isLinux) return;
      if (!_zenityOnPath()) return;
      final env = Platform.environment;
      final hasDisplay = (env['DISPLAY'] ?? '').isNotEmpty ||
          (env['WAYLAND_DISPLAY'] ?? '').isNotEmpty;
      if (hasDisplay) return; // A real dialog would block the test run.

      final manager = _offlineManager();
      addTearDown(manager.dispose);

      final result = await manager.pickLocalFileForUploadResult();
      expect(
        result.isCancelled,
        isFalse,
        reason: 'zenity stderr (cannot open display) must not be read as cancel',
      );
      expect(result.isFailure, isTrue);
      expect(
        result.status,
        anyOf(
          BodockLocalFilePickStatus.failed,
          BodockLocalFilePickStatus.unavailable,
        ),
      );
      expect(result.file, isNull);
      expect(result.message, isNotNull);
    });
  });

  group('BDK-R52-02 picker source contract (Linux zenity cancel vs failure)', () {
    final managerSrc = read(managerRelPath);
    final pickedFileSrc = read(pickedFileRelPath);
    final integratedViewSrc = read(integratedViewRelPath);

    String slice(String src, String startMarker, String endMarker) {
      final start = src.indexOf(startMarker);
      expect(start, greaterThanOrEqualTo(0),
          reason: 'missing start marker: $startMarker');
      final end = src.indexOf(endMarker, start + startMarker.length);
      expect(end, greaterThan(start),
          reason: 'missing end marker: $endMarker');
      return src.substring(start, end);
    }

    String pickerBody() => slice(
          managerSrc,
          'Future<BodockLocalFilePickResult> pickLocalFileForUploadResult(',
          "/// Whether a picker's non-zero exit code is its normal",
        );

    test('picker method has no silent catch and logs every failure sanitized',
        () {
      final body = pickerBody();
      expect(silentCatchRe.hasMatch(body), isFalse);
      expect(emptyCatchRe.hasMatch(body), isFalse);
      expect(body, contains('Process.run(executable, args)'));
      expect(body, contains('if (result.exitCode == 0) {'));
      expect(
        body,
        contains('_isFilePickerCancelExit(executable, result.exitCode, err)'),
      );
      expect(body, contains('on ProcessException catch (e)'));
      expect(body, contains('BodockErrorSanitizer.sanitize('));
      expect(body, contains('file picker cancelled (exit \${result.exitCode})'));
      expect(
        body,
        contains(
          'file picker failed (\$executable, exit \${result.exitCode}): \$detail',
        ),
      );
      expect(
        body,
        contains('file picker unavailable (\$executable): \$detail'),
      );
      expect(body, contains('picked file not found'));
      expect(body, contains('picked file read failed: \$detail'));
      expect(body, contains('BodockLocalFilePickResult.cancelled()'));
      expect(body, contains('BodockLocalFilePickResult.picked('));
      expect(body, contains('BodockLocalFilePickResult.failed('));
      expect(body, contains('BodockLocalFilePickResult.unavailable('));

      // Cancelled is only returned when the picker exited 0 with empty stdout
      // or when the cancel-exit heuristic matched — never for a failed exit.
      final heuristicCallIdx =
          body.indexOf('_isFilePickerCancelExit(executable, result.exitCode, err)');
      final failedIdx = body.indexOf(
        'file picker failed (\$executable, exit \${result.exitCode})',
      );
      expect(heuristicCallIdx, greaterThan(body.indexOf('if (result.exitCode == 0) {')));
      expect(heuristicCallIdx, lessThan(failedIdx));

      // ProcessException (tool missing / not executable) -> unavailable.
      final processExIdx = body.indexOf('on ProcessException catch (e)');
      expect(processExIdx, greaterThan(failedIdx));
      expect(
        body.indexOf('return BodockLocalFilePickResult.unavailable(', processExIdx),
        greaterThan(processExIdx),
      );
      expect(
        body.indexOf('return BodockLocalFilePickResult.failed(', processExIdx),
        greaterThan(processExIdx),
      );
      expect(body, contains('선택한 파일을 찾을 수 없습니다.'));
      expect(body, contains('선택한 파일을 읽지 못했습니다: \$detail'));
    });

    test('Linux branch runs zenity --file-selection and explains how to install it',
        () {
      final body = pickerBody();
      final linuxStart = body.indexOf('} else if (Platform.isLinux) {');
      expect(linuxStart, greaterThanOrEqualTo(0));
      final linuxEnd = body.indexOf('} else {', linuxStart);
      expect(linuxEnd, greaterThan(linuxStart));
      final linuxBranch = body.substring(linuxStart, linuxEnd);
      expect(linuxBranch, contains("executable = 'zenity';"));
      expect(linuxBranch, contains("'--file-selection',"));
      expect(linuxBranch, contains("'--title=\$dialogTitle',"));
      expect(body, contains('if (Platform.isLinux) {'));
      expect(
        body,
        contains(
          'Linux 파일 선택기(zenity)를 실행할 수 없습니다. zenity가 설치되어 있는지 확인해 주세요. (\$detail)',
        ),
      );
    });

    test('cancel heuristic treats only silent zenity exit 1 / osascript -128 as cancel',
        () {
      final heuristic = slice(
        managerSrc,
        'static bool _isFilePickerCancelExit(',
        '/// Downloads a Google Drive file',
      );
      expect(heuristic, contains('if (exitCode != 1) return false;'));
      expect(
        heuristic,
        contains("if (executable == 'zenity') return stderr.isEmpty;"),
      );
      expect(heuristic, contains("if (executable == 'osascript') {"));
      expect(heuristic, contains("lower.contains('-128')"));
      expect(heuristic, contains("lower.contains('user canceled')"));
      expect(heuristic, contains("lower.contains('user cancelled')"));
      // A zenity exit 1 with stderr (e.g. "cannot open display") falls through
      // to the final `return false` so the caller reports a failure.
      final osascriptIdx = heuristic.indexOf("if (executable == 'osascript') {");
      expect(osascriptIdx, greaterThan(0));
      expect(heuristic.lastIndexOf('return false;'), greaterThan(osascriptIdx));
    });

    test('result model source exposes the four factories and failure getters',
        () {
      expect(pickedFileSrc, contains('enum BodockLocalFilePickStatus {'));
      expect(pickedFileSrc, contains('class BodockLocalFilePickResult {'));
      expect(
        pickedFileSrc,
        contains('const BodockLocalFilePickResult.picked(BodockPickedFile file)'),
      );
      expect(
        pickedFileSrc,
        contains('const BodockLocalFilePickResult.cancelled()'),
      );
      expect(
        pickedFileSrc,
        contains(
          'const BodockLocalFilePickResult.unavailable(String message)',
        ),
      );
      expect(
        pickedFileSrc,
        contains('const BodockLocalFilePickResult.failed(String message)'),
      );
      expect(
        pickedFileSrc,
        contains('bool get isPicked => status == BodockLocalFilePickStatus.picked;'),
      );
      expect(
        pickedFileSrc,
        contains(
          'bool get isCancelled => status == BodockLocalFilePickStatus.cancelled;',
        ),
      );
      expect(
        pickedFileSrc,
        contains('status == BodockLocalFilePickStatus.unavailable ||'),
      );
      expect(
        pickedFileSrc,
        contains('status == BodockLocalFilePickStatus.failed;'),
      );
    });

    test('upload call site shows a sanitized failure snackbar and keeps the hook path',
        () {
      final uploadBody = slice(
        integratedViewSrc,
        'Future<void> _uploadDriveFile({required bool isConnected}) async {',
        'Future<void> _showRenameDriveFileDialog({',
      );
      expect(uploadBody, contains('if (widget.onPickLocalFile != null) {'));
      expect(
        uploadBody,
        contains('final pickResult = await widget.manager.pickLocalFileForUploadResult();'),
      );
      expect(uploadBody, contains('if (pickResult.isFailure) {'));
      expect(uploadBody, contains('bodockSanitizeDisplayText('));
      expect(uploadBody, contains('pickResult.message,'));
      expect(
        uploadBody,
        contains("fallback: '파일 선택기를 실행하지 못했습니다.',"),
      );
      expect(uploadBody, contains('picked = pickResult.file;'));
      // Failure returns before any Drive upload call is made.
      final failureIdx = uploadBody.indexOf('if (pickResult.isFailure) {');
      final sysDriveIdx = uploadBody.indexOf("'sys-drive'");
      expect(failureIdx, greaterThan(0));
      expect(sysDriveIdx, greaterThan(failureIdx));
      expect(
        uploadBody.substring(failureIdx, sysDriveIdx),
        contains('return;'),
      );
    });
  });
}
