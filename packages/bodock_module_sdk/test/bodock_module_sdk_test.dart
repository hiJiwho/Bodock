@Timeout(Duration(seconds: 60))
library;

import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bodock_module_sdk/bodock_module_sdk.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BodockManifest parses v3 schema, validates canonical IDs, and compares semver', () {
    final m = BodockManifest.fromJson({
      'id': 'neis',
      'name': 'NEIS Service',
      'description': 'Meals & Academic Calendar',
      'version': '2.1.0',
      'tier': 'system',
      'modes': ['classroom', 'teacher'],
      'hasUi': true,
      'hasBoot': true,
      'permissions': ['net', 'kv', 'ipc'],
    });
    expect(m.tier, BodockTier.system);
    expect(m.bdmFileName, 'neis.sys.BDM');
    expect(BodockManifest.isValidCanonicalId('neis'), isTrue);
    expect(BodockManifest.isValidCanonicalId('sys-neis'), isFalse);
    expect(BodockManifest.isValidCanonicalId('mod-clock'), isFalse);
    expect(BodockManifest.compareSemver('2.1.0', '2.0.9'), greaterThan(0));
    expect(BodockManifest.compareSemver('1.0.0', '1.0.0'), 0);

    // System tier MUST force hasWidget=false even if manifest requests widget
    final sysWithWidget = BodockManifest.fromJson({
      'id': 'neis',
      'name': 'NEIS',
      'version': '2.0.0',
      'tier': 'system',
      'hasWidget': true,
      'widget': {'enabled': true, 'defaultSpanX': 2, 'defaultSpanY': 2},
    });
    expect(sysWithWidget.hasWidget, isFalse);
    expect(sysWithWidget.widget, isNull);

    // First/Second/Third tiers support BodockWidgetSpec
    final firstWithWidget = BodockManifest.fromJson({
      'id': 'clock',
      'name': 'ClockDock',
      'version': '2.0.0',
      'tier': 'first',
      'hasWidget': true,
      'widget': {'enabled': true, 'defaultSpanX': 2, 'defaultSpanY': 1, 'refreshSec': 60},
    });
    expect(firstWithWidget.hasWidget, isTrue);
    expect(firstWithWidget.widget?.defaultSpanX, 2);
    expect(BodockWidgetSize.fromSpans(1, 1), BodockWidgetSize.micro);
    expect(BodockWidgetSize.fromSpans(2, 1), BodockWidgetSize.small);
    expect(BodockWidgetSize.fromSpans(2, 2), BodockWidgetSize.medium);
    expect(BodockWidgetSize.fromSpans(4, 2), BodockWidgetSize.large);
  });

  test('Standalone context crypto RFC6238 TOTP, ZIP roundtrip, KV & IPC work', () async {
    final ctx = BodockModuleContext.standalone(moduleId: 'auth');

    // TOTP generate & verify
    final code = ctx.crypto.generateTotp(
      secret: 'JBSWY3DPEHPK3PXP',
      timestampMs: 1700000000000,
    );
    expect(code.length, 6);
    expect(
      ctx.crypto.verifyTotp(
        secret: 'JBSWY3DPEHPK3PXP',
        code: code,
        timestampMs: 1700000000000,
      ),
      isTrue,
    );

    // ZIP create & extract
    final zipBytes = await ctx.zip.createBytes({
      'meta.json': Uint8List.fromList(utf8.encode('{"ok":true}')),
    });
    final extracted = await ctx.zip.extractBytes(zipBytes);
    expect(utf8.decode(extracted['meta.json']!), '{"ok":true}');

    // KV & IPC
    await ctx.kv.setJson('k1', {'v': 42});
    expect((await ctx.kv.getJson('k1'))?['v'], 42);

    ctx.ipc.register('echo', (payload) => payload);
    final resp = await ctx.ipc.callJson('echo', {'hello': 'bodock'});
    expect(resp['hello'], 'bodock');

    // Pen controller multi-page JSON roundtrip
    final pen = BodockSdkPenController();
    pen.beginStroke(const Offset(10, 20));
    pen.appendPoint(const Offset(30, 40));
    pen.endStroke();
    expect(pen.strokes.length, 1);
    final rawPen = pen.exportJson(source: 'test.pdf');
    final pen2 = BodockSdkPenController()..importJson(rawPen);
    expect(pen2.strokes.length, 1);
  });

  group('BDK-R46-01 & BDK-R46-03: SDK empty-catch hygiene, tier gate & loopback nonce', () {
    test('BodockKvApi.getJson handles corrupt JSON and EventApi.emit isolates listener errors', () async {
      final kv = MemoryBodockKvApi();
      await kv.set('broken', '{not-valid-json');
      expect(await kv.getJson('broken'), isNull);

      final events = DefaultBodockEventApi();
      var secondCalled = false;
      events.on('ping', (_) => throw StateError('boom'));
      events.on('ping', (_) => secondCalled = true);
      events.emit('ping', '{}');
      expect(secondCalled, isTrue);
    });

    test('DefaultBodockOsApi enforces system tier for launchProcess and startLoopback', () async {
      final thirdCtx = BodockModuleContext.standalone(
        moduleId: 'third-party-mod',
        tier: BodockTier.third,
      );
      final proc = await thirdCtx.os.launchProcess('echo', ['hi']);
      expect(proc.ok, isFalse);
      expect(proc.error, contains('system tier'));

      expect(
        () => thirdCtx.os.startLoopback(onCallback: (_) {}),
        throwsA(isA<StateError>()),
      );
    });

    test('DefaultBodockOsApi.startLoopbackSession enforces path nonce, Origin, Host, and Sec-Fetch', () async {
      final os = DefaultBodockOsApi();
      var callbacks = 0;
      final session = await os.startLoopbackSession(
        port: 0,
        onCallback: (_) => callbacks++,
      );
      expect(session['ok'], isTrue);
      final port = session['port'] as int;
      final nonce = session['nonce'] as String;
      final callbackUrl = session['callbackUrl'] as String;
      expect(port, greaterThan(0));
      expect(RegExp(r'^[a-f0-9]{32}$').hasMatch(nonce), isTrue);
      expect(callbackUrl, equals('http://127.0.0.1:$port/callback/$nonce'));

      final client = HttpClient();
      try {
        // Missing/wrong nonce -> 403
        final badNonceReq = await client.getUrl(Uri.parse('http://127.0.0.1:$port/callback/deadbeef'));
        final badNonceRes = await badNonceReq.close();
        await badNonceRes.drain<void>();
        expect(badNonceRes.statusCode, HttpStatus.forbidden);

        // Arbitrary path -> 403
        final arbitraryReq = await client.getUrl(Uri.parse('http://127.0.0.1:$port/x?code=ATTACKER'));
        final arbitraryRes = await arbitraryReq.close();
        await arbitraryRes.drain<void>();
        expect(arbitraryRes.statusCode, HttpStatus.forbidden);

        // Origin: null -> 403
        final nullOriginReq = await client.getUrl(Uri.parse('$callbackUrl?code=1'));
        nullOriginReq.headers.set('Origin', 'null');
        final nullOriginRes = await nullOriginReq.close();
        await nullOriginRes.drain<void>();
        expect(nullOriginRes.statusCode, HttpStatus.forbidden);

        // Sec-Fetch-Site: cross-site -> 403
        final crossSiteReq = await client.getUrl(Uri.parse('$callbackUrl?code=2'));
        crossSiteReq.headers.set('Sec-Fetch-Site', 'cross-site');
        final crossSiteRes = await crossSiteReq.close();
        await crossSiteRes.drain<void>();
        expect(crossSiteRes.statusCode, HttpStatus.forbidden);

        // Spoofed Host -> 403
        final badHostReq = await client.getUrl(Uri.parse('$callbackUrl?code=3'));
        badHostReq.headers.set(HttpHeaders.hostHeader, 'evil.example:$port');
        final badHostRes = await badHostReq.close();
        await badHostRes.drain<void>();
        expect(badHostRes.statusCode, HttpStatus.forbidden);

        // /favicon.ico -> 204
        final favReq = await client.getUrl(Uri.parse('http://127.0.0.1:$port/favicon.ico'));
        final favRes = await favReq.close();
        await favRes.drain<void>();
        expect(favRes.statusCode, HttpStatus.noContent);

        expect(callbacks, 0);

        // Valid callback URL -> 200 and callback fired exactly once
        final okReq = await client.getUrl(Uri.parse('$callbackUrl?code=valid'));
        final okRes = await okReq.close();
        await okRes.drain<void>();
        expect(okRes.statusCode, HttpStatus.ok);
        expect(callbacks, 1);
      } finally {
        client.close(force: true);
        await os.stopLoopback(port);
      }
    });
  });
}
