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
}
