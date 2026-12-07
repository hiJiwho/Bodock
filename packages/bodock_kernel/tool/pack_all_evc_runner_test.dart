// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pack_evc.dart';

void main() {
  test('Compile, encrypt (.bdec), package, and verify ALL 19 System + First-Party EVC modules',
      () async {
    SharedPreferences.setMockInitialValues({});

    final workspaceRoot = Directory('/Users/jiwho/Documents/bo_dock');
    final sysmodDir = Directory('${workspaceRoot.path}/Bodock-sysmod/evc_modules');
    final firstmodDir = Directory('${workspaceRoot.path}/Bodock-firstmod/evc_modules');
    final storeDir = Directory('${workspaceRoot.path}/Bodock-store');

    final registry = await packAllBodockModules(
      sysmodDir: sysmodDir,
      firstmodDir: firstmodDir,
      storeDir: storeDir,
    );

    final counts = registry['counts'] as Map<String, dynamic>;
    expect(counts['system'], 10);
    expect(counts['first'], 9);
    expect(counts['second'], 2);

    // Now verify EVERY encrypted .bdec file loads via BodockAbSlotStore + BodockEvcRuntime!
    final tmpAbDir = await Directory.systemTemp.createTemp('bodock_verify_all_');
    addTearDown(() => tmpAbDir.delete(recursive: true));

    final abStore = BodockAbSlotStore(tmpAbDir);
    await abStore.init();
    final bridge = BodockRootBridge();
    await bridge.init();
    final runtime = BodockEvcRuntime(abStore: abStore, bridge: bridge);

    final modules = (registry['modules'] as List).cast<Map<String, dynamic>>();
    for (final mod in modules) {
      final tier = mod['tier'] as String;
      if (tier == 'second') continue;

      final id = mod['id'] as String;
      final version = mod['version'] as String;
      final sha = mod['sha256'] as String;
      final entryLib = mod['entryLibrary'] as String;
      final bdecFile = File('${storeDir.path}/$tier/$id.bdec');
      expect(await bdecFile.exists(), isTrue, reason: 'Missing $id.bdec');

      final bytes = await bdecFile.readAsBytes();
      expect(BodockModuleCrypto.isEncryptedEnvelope(bytes), isTrue);

      final staged = await abStore.silentAbUpdate(
        moduleId: id,
        tier: tier,
        version: version,
        encryptedBytes: bytes,
        expectedSha256: sha,
      );
      expect(staged, isTrue, reason: 'Failed A/B stage for $id');

      final idRes = await runtime.executeFunction(
        moduleId: id,
        libraryUri: entryLib,
        functionName: 'getModuleId',
      );
      expect(idRes.ok, isTrue, reason: 'getModuleId failed for $id: ${idRes.error}');
      expect(idRes.value, id);

      if (mod['hasBoot'] == true) {
        final bootRes = await runtime.executeFunction(
          moduleId: id,
          libraryUri: entryLib,
          functionName: 'onBoot',
        );
        expect(bootRes.ok, isTrue, reason: 'onBoot failed for $id: ${bootRes.error}');
        expect(bootRes.value.toString(), contains('"ok":true'));
      }

      if (mod['hasUi'] == true) {
        final w = await runtime.buildModuleWidget(
          moduleId: id,
          libraryUri: entryLib,
        );
        expect(w, isA<Widget>(), reason: 'buildRoot did not return Widget for $id');
      }

      runtime.unload(id);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
