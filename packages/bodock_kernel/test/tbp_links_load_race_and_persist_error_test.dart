import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('concurrent saveTbpLink before initial load finishes preserves existing + new links', () async {
    const existingLink = BodockTbpLink(
      id: 'tbp_existing_1',
      title: '기존 국어 교과서',
      url: 'https://example.com/korean.html',
      createdAtMs: 1000,
    );
    SharedPreferences.setMockInitialValues(<String, Object>{
      'bodock_saved_tbp_links_v1': BodockTbpLink.encodeList([existingLink]),
    });

    final realPrefs = await SharedPreferences.getInstance();
    final loadGate = Completer<SharedPreferences>();

    final mgr = BodockModuleManager();
    addTearDown(mgr.dispose);
    mgr.tbpPrefsLoaderOverride = () => loadGate.future;

    // Kick off initial load (in-flight) and concurrently invoke saveTbpLink.
    final initialLoad = mgr.loadSavedTbpLinkEntries();
    final concurrentSave = mgr.syscalls.ipcCall(
      'sys-cloud',
      'saveTbpLink',
      const <String, dynamic>{
        'title': '신규 과학 교과서',
        'url': 'https://example.com/science.html',
      },
    );

    // Release delayed SharedPreferences loader.
    loadGate.complete(realPrefs);

    await initialLoad;
    final saveRes = await concurrentSave as Map;
    expect(saveRes['ok'], isTrue);

    final entries = await mgr.loadSavedTbpLinkEntries();
    expect(entries.length, 2);
    expect(
      entries.map((e) => e['tbpUrl']).toSet(),
      {'https://example.com/korean.html', 'https://example.com/science.html'},
    );
  });

  test('failed getInstance keeps loaded=false, records error, and retries cleanly on next call', () async {
    const existingLink = BodockTbpLink(
      id: 'tbp_retry_1',
      title: '재시도 교과서',
      url: 'https://example.com/retry.html',
      createdAtMs: 2000,
    );
    SharedPreferences.setMockInitialValues(<String, Object>{
      'bodock_saved_tbp_links_v1': BodockTbpLink.encodeList([existingLink]),
    });

    var attempts = 0;
    final mgr = BodockModuleManager();
    addTearDown(mgr.dispose);
    mgr.tbpPrefsLoaderOverride = () async {
      attempts++;
      if (attempts == 1) {
        throw StateError('prefs unavailable');
      }
      return SharedPreferences.getInstance();
    };

    // First attempt fails -> empty list + error recorded, NOT locked into loaded=true.
    final first = await mgr.loadSavedTbpLinkEntries();
    expect(first, isEmpty);
    expect(mgr.tbpLinksLoadError, contains('prefs unavailable'));

    // Second attempt retries and succeeds.
    final second = await mgr.loadSavedTbpLinkEntries();
    expect(second.length, 1);
    expect(second.first['id'], 'tbp_retry_1');
    expect(mgr.tbpLinksLoadError, isNull);
  });

  test('saveTbpLink propagates {ok: false, error} when _persistTbpLinks fails', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    var failWrites = false;
    final mgr = BodockModuleManager();
    addTearDown(mgr.dispose);
    mgr.tbpPrefsLoaderOverride = () async {
      if (failWrites) {
        throw StateError('disk full');
      }
      return SharedPreferences.getInstance();
    };

    // Initial load succeeds.
    await mgr.loadSavedTbpLinkEntries();

    // Next prefs call (inside _persistTbpLinks) fails.
    failWrites = true;
    final res = await mgr.syscalls.ipcCall(
      'sys-cloud',
      'saveTbpLink',
      const <String, dynamic>{
        'title': '저장 실패 테스트',
        'url': 'https://example.com/fail.html',
      },
    ) as Map;

    expect(res['ok'], isFalse);
    expect(res['error'].toString(), contains('disk full'));
  });
}
