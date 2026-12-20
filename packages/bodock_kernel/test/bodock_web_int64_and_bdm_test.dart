import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:dart_eval/dart_eval.dart';
// ignore: implementation_imports
import 'package:dart_eval/src/eval/runtime/typed/typed_int64.dart';
import 'package:flutter/material.dart';
import 'package:flutter_eval/flutter_eval.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _compileAndEncryptTestBdm(String moduleId) {
  final compiler = Compiler()
    ..addPlugin(flutterEvalPlugin)
    ..addPlugin(const BodockEvalPlugin.compileOnly());
  final program = compiler.compile({
    'bodock_web_test': {
      'main.dart': '''
import 'package:bodock_root/bridge.dart';
import 'package:flutter/material.dart';

Widget buildRoot(String payloadJson) {
  return bodockMaterial(
    0xFF141824,
    0.0,
    0.0,
    Container(
      padding: const EdgeInsets.all(12.0),
      child: Column(
        children: [
          const Icon(Icons.task_alt, color: Color(0xFF38BDF8), size: 24.0),
          Text(
            'Web BDM Root: $moduleId',
            style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 16.0),
          ),
        ],
      ),
    ),
  );
}

Widget buildWidget(String payloadJson) {
  return Container(
    color: const Color(0xFF1E293B),
    child: Text(
      'Web BDM Home Widget: $moduleId',
      style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 14.0),
    ),
  );
}
''',
    },
  });
  return BodockModuleCrypto.encrypt(
    plaintext: Uint8List.fromList(program.write()),
    moduleId: moduleId,
  );
}

void main() {
  group('Web-safe Int64 little-endian codec (dart2js compatibility)', () {
    final testValues = <int>[
      0,
      1,
      -1,
      42,
      -42,
      0x7FFFFFFF,
      0x80000000,
      0xFFFFFFFF,
      0xFF141824, // ARGB Color constant used in Flutter widgets
      -0x80000000,
      -0x100000000,
      0x100000000,
      9007199254740991, // 2^53 - 1 (JS MAX_SAFE_INTEGER)
      -9007199254740991, // -(2^53 - 1) (JS MIN_SAFE_INTEGER)
    ];

    test('readInt64LEWebCompat matches native ByteData.getInt64', () {
      final data = ByteData(8);
      for (final value in testValues) {
        data.setInt64(0, value, Endian.little);
        expect(
          readInt64LEWebCompat(data, 0),
          equals(value),
          reason: 'readInt64LEWebCompat failed for $value',
        );
      }
    });

    test('writeInt64LEWebCompat round-trips with native ByteData.getInt64', () {
      final data = ByteData(8);
      for (final value in testValues) {
        writeInt64LEWebCompat(data, 0, value);
        expect(
          data.getInt64(0, Endian.little),
          equals(value),
          reason: 'writeInt64LEWebCompat failed for $value',
        );
        expect(readInt64LEWebCompat(data, 0), equals(value));
      }
    });
  });

  group('Web .BDM runtime (buildRoot + buildWidget) & hosting .bodock load', () {
    testWidgets('executes compiled .BDM buildRoot and buildWidget via web store',
        (tester) async {
      final store = BodockAbSlotStore.web();
      await store.init();
      final bdmBytes = _compileAndEncryptTestBdm('assessment');
      final updated = await store.silentAbUpdate(
        moduleId: 'assessment',
        tier: 'first',
        version: '1.3.0',
        encryptedBytes: bdmBytes,
        skipIfInUse: false,
      );
      expect(updated, isTrue);

      final bridge = BodockRootBridge();
      final runtime = BodockEvcRuntime(abStore: store, bridge: bridge);

      final rootWidget = await runtime.buildModuleWidget(
        moduleId: 'assessment',
        libraryUri: 'package:bodock_web_test/main.dart',
        entryFunction: 'buildRoot',
        arguments: {'payloadJson': '{}'},
      );
      expect(rootWidget, isNotNull);

      final homeWidget = await runtime.buildModuleWidget(
        moduleId: 'assessment',
        libraryUri: 'package:bodock_web_test/main.dart',
        entryFunction: 'buildWidget',
        arguments: {'payloadJson': '{}'},
      );
      expect(homeWidget, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                rootWidget!,
                homeWidget!,
              ],
            ),
          ),
        ),
      );
      expect(find.text('Web BDM Root: assessment'), findsOneWidget);
      expect(find.text('Web BDM Home Widget: assessment'), findsOneWidget);
    });

    test('loads real hosting/bdo/modules/*.bodock archives when present', () {
      final candidates = [
        File('../../hosting/bdo/modules/mod-assessment-1.3.0.bodock'),
        File('../../hosting/bdo/modules/mod-clock-1.3.0.bodock'),
      ];
      for (final file in candidates) {
        if (!file.existsSync()) continue;
        final bytes = file.readAsBytesSync();
        expect(bytes.length, greaterThan(100));
        final archive = ZipDecoder().decodeBytes(bytes);
        expect(archive.files, isNotEmpty);
      }
    });
  });
}
