import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/src/evc/bodock_module_crypto.dart';
import 'package:dart_eval/dart_eval.dart';
import 'package:flutter_eval/flutter_eval.dart';

/// Bo-dock Mac Local EVC Compiler & Encrypted Packager.
///
/// Compiles Dart source modules in `Bodock-sysmod/evc_modules` and
/// `Bodock-firstmod/evc_modules` into `.evc` bytecode, encrypts each payload
/// with [BodockModuleCrypto] into `.bdec`, writes outputs into `Bodock-store`
/// (`system/`, `first/`), scans `Bodock-store/second/` HTML modules, and emits
/// a unified `Bodock-store/registry.json`.
///
/// Usage (from `Bodock/packages/bodock_kernel`):
///   flutter test tool/pack_evc_runner_test.dart
///   (or run via `dart run` when pure-Dart; flutter_eval requires flutter_test runner)
Future<Map<String, dynamic>> packAllBodockModules({
  required Directory sysmodDir,
  required Directory firstmodDir,
  required Directory storeDir,
  String baseUrl = 'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main',
  String? masterKey,
}) async {
  final systemOut = Directory('${storeDir.path}${Platform.pathSeparator}system');
  final firstOut = Directory('${storeDir.path}${Platform.pathSeparator}first');
  final secondOut = Directory('${storeDir.path}${Platform.pathSeparator}second');

  await systemOut.create(recursive: true);
  await firstOut.create(recursive: true);
  await secondOut.create(recursive: true);

  final entries = <Map<String, dynamic>>[];

  Future<void> packTier({
    required Directory sourceRoot,
    required Directory outDir,
    required String tier,
    required bool requiredModule,
  }) async {
    if (!await sourceRoot.exists()) return;
    final subdirs = sourceRoot
        .listSync()
        .whereType<Directory>()
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

    for (final modDir in subdirs) {
      final manifestFile =
          File('${modDir.path}${Platform.pathSeparator}manifest.json');
      if (!await manifestFile.exists()) continue;

      final manifest =
          jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
      final moduleId = manifest['id']?.toString() ??
          modDir.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final pkgName = moduleId.replaceAll('-', '_');
      final version = manifest['version']?.toString() ?? '1.0.0';

      final dartFiles = <String, String>{};
      for (final entity in modDir.listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.dart')) {
          final rel = entity.path
              .substring(modDir.path.length + 1)
              .replaceAll('\\', '/');
          dartFiles[rel] = await entity.readAsString();
        }
      }
      if (dartFiles.isEmpty) {
        throw StateError('No .dart files found in ${modDir.path}');
      }

      final compiler = Compiler()..addPlugin(flutterEvalPlugin);
      final program = compiler.compile({pkgName: dartFiles});
      final rawEvc = program.write().buffer.asUint8List();

      final encrypted = BodockModuleCrypto.encrypt(
        plaintext: rawEvc,
        moduleId: moduleId,
        masterKey: masterKey,
      );

      // Self-verify decryption before writing to store!
      final verified = BodockModuleCrypto.decrypt(
        envelope: encrypted,
        moduleId: moduleId,
        masterKey: masterKey,
      );
      if (verified.length != rawEvc.length) {
        throw StateError('Round-trip decryption mismatch for $moduleId');
      }

      final bdecFile = File('${outDir.path}${Platform.pathSeparator}$moduleId.bdec');
      await bdecFile.writeAsBytes(encrypted, flush: true);

      final sha = BodockModuleCrypto.sha256Hex(encrypted);
      final entry = <String, dynamic>{
        'id': moduleId,
        'package': pkgName,
        'name': manifest['name'] ?? moduleId,
        'description': manifest['description'] ?? '',
        'version': version,
        'tier': tier,
        'format': 'bdec',
        'encrypted': true,
        'required': requiredModule,
        'modes': manifest['modes'] ?? const ['classroom', 'teacher'],
        'entryLibrary': 'package:$pkgName/main.dart',
        'hasUi': manifest['hasUi'] ?? (tier != 'system'),
        'hasBoot': manifest['hasBoot'] ?? (tier == 'system'),
        'permissions': manifest['permissions'] ?? const [],
        'url': '$baseUrl/$tier/$moduleId.bdec',
        'sha256': sha,
        'sizeBytes': encrypted.length,
        'rawEvcBytes': rawEvc.length,
      };
      entries.add(entry);
    }
  }

  await packTier(
    sourceRoot: sysmodDir,
    outDir: systemOut,
    tier: 'system',
    requiredModule: true,
  );
  await packTier(
    sourceRoot: firstmodDir,
    outDir: firstOut,
    tier: 'first',
    requiredModule: false,
  );

  // Scan Second-Party HTML modules in Bodock-store/second/
  if (await secondOut.exists()) {
    final secondDirs = secondOut
        .listSync()
        .whereType<Directory>()
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final modDir in secondDirs) {
      final manifestFile =
          File('${modDir.path}${Platform.pathSeparator}manifest.json');
      final indexFile =
          File('${modDir.path}${Platform.pathSeparator}index.html');
      if (!await indexFile.exists()) continue;
      final manifest = await manifestFile.exists()
          ? jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>
          : <String, dynamic>{};
      final moduleId = manifest['id']?.toString() ??
          modDir.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final htmlBytes = await indexFile.readAsBytes();
      entries.add({
        'id': moduleId,
        'name': manifest['name'] ?? moduleId,
        'description': manifest['description'] ?? '',
        'version': manifest['version']?.toString() ?? '1.0.0',
        'tier': 'second',
        'format': 'html',
        'encrypted': false,
        'required': false,
        'modes': manifest['modes'] ?? const ['classroom', 'teacher'],
        'permissions': manifest['permissions'] ?? const ['sdk.basic'],
        'url': '$baseUrl/second/$moduleId/index.html',
        'sha256': BodockModuleCrypto.sha256Hex(htmlBytes),
        'sizeBytes': htmlBytes.length,
      });
    }
  }

  final registry = <String, dynamic>{
    'schemaVersion': 2,
    'generatedAt': DateTime.now().toUtc().toIso8601String(),
    'bootstrapModuleId': 'sys-store',
    'bootstrapUrl': '$baseUrl/system/sys-store.bdec',
    'counts': {
      'system': entries.where((e) => e['tier'] == 'system').length,
      'first': entries.where((e) => e['tier'] == 'first').length,
      'second': entries.where((e) => e['tier'] == 'second').length,
    },
    'modules': entries,
  };

  final registryFile =
      File('${storeDir.path}${Platform.pathSeparator}registry.json');
  await registryFile.writeAsString(
    const JsonEncoder.withIndent('  ').convert(registry),
    flush: true,
  );
  return registry;
}
