import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('BodockTbpLinkStore resolves Windows APPDATA tbp_links.json path', () {
    final resolved = BodockTbpLinkStore.resolveDefaultFilePath(
      envOverride: const {'APPDATA': r'C:\Users\Teacher\AppData\Roaming'},
      forceWindows: true,
    );
    expect(
      resolved,
      r'C:\Users\Teacher\AppData\Roaming\com.launcher3\Bo-dock\tbp_links.json',
    );
  });

  test('BodockTbpLinkStore save -> reload -> list round-trip and cross-instance merge', () async {
    final tmpDir = await Directory.systemTemp.createTemp('bodock_tbp_link_store_');
    try {
      final storePath = '${tmpDir.path}${Platform.pathSeparator}tbp_links.json';
      final storeA = BodockTbpLinkStore(filePathOverride: storePath);
      final storeB = BodockTbpLinkStore(filePathOverride: storePath);

      const link1 = BodockTbpLink(
        id: 'tbp_1001',
        title: '과학 5학년',
        url: 'https://example.com/science5.html',
        createdAtMs: 1001,
      );
      const link2 = BodockTbpLink(
        id: 'tbp_1002',
        title: '수학 5학년',
        url: 'https://example.com/math5.html',
        createdAtMs: 1002,
        localPath: r'C:\tbp\math5.html',
      );

      await storeA.upsertLink(link1);
      final afterB = await storeB.upsertLink(link2);

      expect(afterB.map((e) => e.id), containsAll(['tbp_1001', 'tbp_1002']));

      final freshStore = BodockTbpLinkStore(filePathOverride: storePath);
      final reloaded = await freshStore.loadLinks();
      expect(reloaded.length, 2);
      expect(reloaded.map((e) => e.id).toSet(), {'tbp_1001', 'tbp_1002'});
      expect(
        reloaded.firstWhere((e) => e.id == 'tbp_1002').localPath,
        r'C:\tbp\math5.html',
      );

      final leftovers = tmpDir
          .listSync()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });

  test('SharedPreferences overwrite in another process does not clobber file-backed TBP links', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final tmpDir = await Directory.systemTemp.createTemp('bodock_tbp_mgr_store_');
    try {
      final storePath = '${tmpDir.path}${Platform.pathSeparator}tbp_links.json';

      final cloudDockMgr = BodockModuleManager();
      addTearDown(cloudDockMgr.dispose);
      cloudDockMgr.configureTbpLinkStore(
        BodockTbpLinkStore(filePathOverride: storePath),
      );
      final saveRes = await cloudDockMgr.syscalls.ipcCall(
        'sys-cloud',
        'saveTbpLink',
        const <String, dynamic>{
          'title': '사회 6학년',
          'url': 'https://example.com/social6.html',
        },
      );
      expect((saveRes as Map)['ok'], isTrue);

      // Simulate Main Home overwriting SharedPreferences without the TBP key.
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      await prefs.setString('school_name', '테스트초');

      // New manager instance still loads the saved TBP link from tbp_links.json.
      final homeMgr = BodockModuleManager();
      addTearDown(homeMgr.dispose);
      homeMgr.configureTbpLinkStore(
        BodockTbpLinkStore(filePathOverride: storePath),
      );
      final entries = await homeMgr.loadSavedTbpLinkEntries();
      expect(entries.length, 1);
      expect(entries.first['tbpUrl'], 'https://example.com/social6.html');
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });
}
