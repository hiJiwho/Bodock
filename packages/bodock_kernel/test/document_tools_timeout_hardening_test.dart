import 'dart:async';
import 'dart:io';

import 'package:bodock_kernel/src/services/document_tools_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('document_tools_service subprocess timeout & -NonInteractive hardening', () {
    test('BodockPowerPointBridge passes -NonInteractive and handles timeout cleanly', () async {
      final capturedArgs = <List<String>>[];
      final okBridge = BodockPowerPointBridge(
        isWindowsOverride: true,
        commandTimeout: const Duration(seconds: 1),
        processRunner: (exe, args) async {
          expect(exe, 'powershell');
          capturedArgs.add(args);
          return ProcessResult(
            1,
            0,
            capturedArgs.length == 1 ? '{"isRunning":false}' : 'OK',
            '',
          );
        },
      );

      final state = await okBridge.getSlideShowState();
      expect(state.isRunning, isFalse);
      expect(await okBridge.nextSlide(), isTrue);
      expect(capturedArgs, hasLength(2));
      for (final args in capturedArgs) {
        expect(args, contains('-NoProfile'));
        expect(args, contains('-NonInteractive'));
      }

      final hungBridge = BodockPowerPointBridge(
        isWindowsOverride: true,
        commandTimeout: const Duration(milliseconds: 30),
        processRunner: (_, _) => Completer<ProcessResult>().future,
      );
      final timedOutState = await hungBridge.getSlideShowState();
      expect(timedOutState.isRunning, isFalse);
      expect(timedOutState.error, isNotNull);
      expect(await hungBridge.nextSlide(), isFalse);
    });

    test('BodockDocumentConverter falls back to soffice when HWP COM times out and bounds soffice timeout', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_doc_tools_');
      addTearDown(() async {
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      });

      final inputFile = File('${tmp.path}${Platform.pathSeparator}sample.hwp');
      await inputFile.writeAsString('dummy');
      final outDir = Directory('${tmp.path}${Platform.pathSeparator}out');
      final expectedPdf =
          File('${outDir.path}${Platform.pathSeparator}sample.pdf');

      final invokedExes = <String>[];
      List<String>? psArgs;
      final fallbackConverter = BodockDocumentConverter(
        isWindowsOverride: true,
        commandTimeout: const Duration(milliseconds: 30),
        processRunner: (exe, args) async {
          invokedExes.add(exe);
          if (exe == 'powershell') {
            psArgs = args;
            return Completer<ProcessResult>().future;
          }
          final outIdx = args.indexOf('--outdir');
          final targetDir = outIdx >= 0 && outIdx + 1 < args.length
              ? args[outIdx + 1]
              : outDir.path;
          await File('$targetDir${Platform.pathSeparator}sample.pdf').writeAsString('%PDF-1.4');
          return ProcessResult(2, 0, '', '');
        },
      );

      final converted = await fallbackConverter.convertHwpToPdf(
        hwpPath: inputFile.path,
        outputDir: outDir.path,
      );
      expect(invokedExes, ['powershell', 'soffice']);
      expect(psArgs, contains('-NonInteractive'));
      expect(converted, expectedPdf.path);

      // When both HWP COM and soffice hang, returns null cleanly without hanging.
      final hungConverter = BodockDocumentConverter(
        isWindowsOverride: true,
        commandTimeout: const Duration(milliseconds: 30),
        processRunner: (_, _) => Completer<ProcessResult>().future,
      );
      final failed = await hungConverter.convertHwpToPdf(
        hwpPath: inputFile.path,
        outputDir: '${tmp.path}${Platform.pathSeparator}out2',
      );
      expect(failed, isNull);
    });
  });
}
