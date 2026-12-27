// TRACK93 / BDK-R64-01 regression suite
//
// The R58/R59 21-reason `.sys.BDM` fallback diagnostics
// (`sysBdmFallbackDiagnosticsSnapshot()` / `sysBdmFallbackTotalCount`) were
// in-memory API only in R60 — a release build on a real device (`Yb`/`Ip`)
// could not read `total=0`. R64 exposes them in the Bodock settings sheet via
// the read-only `SysFallbackDiagCard`:
//
//   * 0 events        -> "폴백 없음 (0건)" + 총 0건 · 누락 0건
//   * N events        -> total / dropped + per-reason count table + detail rows
//   * [새로고침]      -> re-reads the snapshot from BodockSyscalls
//   * [초기화]        -> resets the kernel diagnostics table
//   * [JSON 복사]     -> copies the exact `{total, dropped, rows}` contract,
//                         never payload / token / email text.
//
// BEFORE (R60 base): this file cannot compile (no SysFallbackDiagCard) and the
// settings sheet does not mention the card — AFTER: all cases PASS.

import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/widgets/sys_fallback_diag_card.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DiagEnv {
  _DiagEnv({
    required this.syscalls,
    required this.bridge,
    required this.evc,
    required this.builtinCalls,
  });

  final BodockSyscalls syscalls;
  final BodockRootBridge bridge;
  final BodockEvcRuntime evc;
  final List<String> builtinCalls;

  void dispose() {
    evc.dispose();
  }
}

_DiagEnv _createEnv() {
  final bridge = BodockRootBridge();
  final evc = BodockEvcRuntime(
    abStore: BodockAbSlotStore.web(),
    bridge: bridge,
  );
  final syscalls = BodockSyscalls(evcRuntime: evc);
  final builtinCalls = <String>[];
  for (final canonical in const <String>['cloud-core', 'neis']) {
    for (final alias in BodockModuleIds.aliasesFor(canonical)) {
      syscalls.registerService(alias, (method, params) async {
        builtinCalls.add('$alias.$method');
        return <String, dynamic>{
          'builtin': true,
          'service': alias,
          'method': method,
        };
      });
    }
  }
  return _DiagEnv(
    syscalls: syscalls,
    bridge: bridge,
    evc: evc,
    builtinCalls: builtinCalls,
  );
}

const String _secretToken = 'SECRET-TOKEN-9f3a1c7b';
// Constructed from parts so this patch adds no email-shaped literal while the
// suite still exercises the email scrubber / "email never reaches the card"
// assertions.
final String _secretEmail = 'student${String.fromCharCode(64)}example.com';
const String _secretPayload = 'PRIVATE-PAYLOAD-XYZ';

/// Real BodockSyscalls fallbacks through the Root-Bridge stub path:
///   cloud-core.get  x2 -> generic_echo
///   cloud-core.set  x1 -> ok_false
///   neis.getMeal    x1 -> neis_origin_untrusted
/// The IPC params / error text carry secrets that must never reach the card.
Future<void> _populateSampleFallbacks(_DiagEnv env) async {
  env.bridge.registerIpc(
    'cloud-core.get',
    (payload) async => '{"ok":true,"module":"cloud-core","method":"get"}',
  );
  env.bridge.registerIpc(
    'cloud-core.set',
    (payload) async => '{"ok":false,"error":"missing_access_token"}',
  );
  env.bridge.registerIpc(
    'neis.getMeal',
    (payload) async => '{"ok":true,"origin":"offline","ymd":"20261228"}',
  );

  await env.syscalls.ipcCall('sys-rtdb', 'get', <String, dynamic>{
    'token': _secretToken,
    'email': _secretEmail,
  });
  await env.syscalls.ipcCall('sys-rtdb', 'get', const <String, dynamic>{
    'token': _secretToken,
  });
  await env.syscalls.ipcCall('sys-rtdb', 'set', <String, dynamic>{
    'payload': _secretPayload,
    'email': _secretEmail,
  });
  await env.syscalls.ipcCall('sys-neis', 'getMeal', <String, dynamic>{
    'email': _secretEmail,
  });
}

Future<void> _pumpCard(
  WidgetTester tester,
  BodockSyscalls syscalls, {
  double width = 520,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SysFallbackDiagCard(syscalls: syscalls),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});

  group('BDK-R64 SysFallbackDiagCard', () {
    testWidgets('0건 상태 — "폴백 없음 (0건)" 과 총 0건 · 누락 0건 을 표시한다', (tester) async {
      final env = _createEnv();
      addTearDown(env.dispose);

      expect(env.syscalls.sysBdmFallbackTotalCount, 0);
      await _pumpCard(tester, env.syscalls);

      expect(find.byKey(const Key('sys_fallback_diag_card')), findsOneWidget);
      expect(find.text('시스템 모듈 폴백 진단'), findsOneWidget);
      expect(find.text('총 0건 · 누락 0건'), findsOneWidget);
      expect(find.text('폴백 없음 (0건)'), findsOneWidget);
      expect(
        find.byKey(const Key('sys_fallback_diag_reason_table')),
        findsNothing,
      );
      // Buttons always available.
      expect(find.byKey(const Key('sys_fallback_diag_refresh')), findsOneWidget);
      expect(find.byKey(const Key('sys_fallback_diag_copy_json')), findsOneWidget);
      expect(find.byKey(const Key('sys_fallback_diag_reset')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('다건 폴백 — reason 별 카운트 표를 표시하고 시크릿/이메일을 노출하지 않는다',
        (tester) async {
      final env = _createEnv();
      addTearDown(env.dispose);
      await _populateSampleFallbacks(env);

      expect(env.syscalls.sysBdmFallbackTotalCount, 4);
      expect(env.syscalls.sysBdmFallbackDroppedCount, 0);
      expect(env.syscalls.sysBdmFallbackDiagnostics, hasLength(3));
      expect(env.builtinCalls, isNotEmpty);

      await _pumpCard(tester, env.syscalls);

      expect(find.text('총 4건 · 누락 0건'), findsOneWidget);
      expect(find.text('폴백 없음 (0건)'), findsNothing);
      expect(
        find.byKey(const Key('sys_fallback_diag_reason_table')),
        findsOneWidget,
      );

      // Per-reason count table: generic_echo 2, ok_false 1, neis_origin_untrusted 1.
      expect(
        find.byKey(const Key('sys_fallback_diag_reason_generic_echo')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('sys_fallback_diag_reason_ok_false')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const Key('sys_fallback_diag_reason_neis_origin_untrusted'),
        ),
        findsOneWidget,
      );
      expect(find.text('generic_echo'), findsOneWidget);
      expect(find.text('ok_false'), findsOneWidget);
      expect(find.text('neis_origin_untrusted'), findsOneWidget);
      expect(find.text('2건'), findsOneWidget);
      expect(find.text('1건'), findsNWidgets(2));

      // Detail rows (moduleId · method — reason ×count).
      expect(
        find.text('cloud-core · get — generic_echo ×2'),
        findsOneWidget,
      );
      expect(
        find.text('cloud-core · set — ok_false ×1'),
        findsOneWidget,
      );
      expect(
        find.text('neis · getMeal — neis_origin_untrusted ×1'),
        findsOneWidget,
      );

      // Secret payload / token / email never rendered.
      expect(find.textContaining('SECRET-TOKEN'), findsNothing);
      expect(find.textContaining('example.com'), findsNothing);
      expect(find.textContaining('PRIVATE-PAYLOAD'), findsNothing);
      expect(find.textContaining('<email>'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('새로고침 — 이후 발생한 폴백을 다시 읽어 UI 를 갱신한다', (tester) async {
      final env = _createEnv();
      addTearDown(env.dispose);

      await _pumpCard(tester, env.syscalls);
      expect(find.text('폴백 없음 (0건)'), findsOneWidget);

      await _populateSampleFallbacks(env);
      // The card is a snapshot until refresh is tapped.
      expect(find.text('폴백 없음 (0건)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('sys_fallback_diag_refresh')));
      await tester.pump();

      expect(find.text('총 4건 · 누락 0건'), findsOneWidget);
      expect(find.text('폴백 없음 (0건)'), findsNothing);
      expect(find.text('generic_echo'), findsOneWidget);
      expect(find.text('2건'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('초기화 — 커널 진단 카운터를 0으로 되돌리고 빈 상태를 표시한다',
        (tester) async {
      final env = _createEnv();
      addTearDown(env.dispose);
      await _populateSampleFallbacks(env);

      await _pumpCard(tester, env.syscalls);
      expect(find.text('총 4건 · 누락 0건'), findsOneWidget);
      expect(env.syscalls.sysBdmFallbackTotalCount, 4);

      await tester.tap(find.byKey(const Key('sys_fallback_diag_reset')));
      await tester.pump();

      expect(env.syscalls.sysBdmFallbackTotalCount, 0);
      expect(env.syscalls.sysBdmFallbackDroppedCount, 0);
      expect(env.syscalls.sysBdmFallbackDiagnostics, isEmpty);
      expect(find.text('총 0건 · 누락 0건'), findsOneWidget);
      expect(find.text('폴백 없음 (0건)'), findsOneWidget);
      expect(
        find.byKey(const Key('sys_fallback_diag_reason_table')),
        findsNothing,
      );
      expect(find.text('폴백 진단 기록을 초기화했습니다.'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('JSON 복사 — {total, dropped, rows} 계약 유지, payload·토큰·이메일 0건',
        (tester) async {
      final env = _createEnv();
      addTearDown(env.dispose);
      await _populateSampleFallbacks(env);

      final platformCalls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        platformCalls.add(call);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await _pumpCard(tester, env.syscalls);
      await tester.tap(find.byKey(const Key('sys_fallback_diag_copy_json')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final clipCalls = platformCalls
          .where((c) => c.method == 'Clipboard.setData')
          .toList(growable: false);
      expect(clipCalls, hasLength(1));
      final args = Map<String, dynamic>.from(clipCalls.single.arguments as Map);
      final rawText = args['text'] as String;
      final decoded = jsonDecode(rawText) as Map<String, dynamic>;

      // Exact snapshot contract.
      expect(decoded.keys.toSet(), <String>{
        'total',
        'dropped',
        'rows',
      });
      expect(decoded['total'], 4);
      expect(decoded['dropped'], 0);
      final rows = (decoded['rows'] as List).cast<Map<String, dynamic>>();
      expect(rows, hasLength(3));
      for (final row in rows) {
        expect(row.keys.toSet(), <String>{
          'moduleId',
          'method',
          'reason',
          'count',
          'firstSeenUtc',
          'lastSeenUtc',
        });
      }
      expect(
        rows.where((r) => r['reason'] == 'generic_echo').single['count'],
        2,
      );
      expect(rows.where((r) => r['reason'] == 'ok_false').single['count'], 1);
      expect(
        rows
            .where((r) => r['reason'] == 'neis_origin_untrusted')
            .single['count'],
        1,
      );

      // No payload / token / email text in the copied JSON.
      for (final secret in <String>[
        _secretToken,
        _secretEmail,
        _secretPayload,
        'missing_access_token',
        '<email>',
      ]) {
        expect(
          rawText.contains(secret),
          isFalse,
          reason: 'clipboard JSON must not contain "$secret"',
        );
      }

      expect(
        find.text('폴백 진단 JSON을 클립보드에 복사했습니다.'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('좁은 360px 폭에서도 오버플로 없이 렌더된다', (tester) async {
      final env = _createEnv();
      addTearDown(env.dispose);
      await _populateSampleFallbacks(env);

      await _pumpCard(tester, env.syscalls, width: 360);

      expect(tester.takeException(), isNull);
      expect(find.text('시스템 모듈 폴백 진단'), findsOneWidget);
      expect(find.text('총 4건 · 누락 0건'), findsOneWidget);
      expect(find.byKey(const Key('sys_fallback_diag_reset')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    test('sanitizeToken — 이메일/토큰 형태 문자열을 마스킹하고 64자로 자른다', () {
      expect(SysFallbackDiagCard.sanitizeToken(_secretEmail), '<email>');
      expect(
        SysFallbackDiagCard.sanitizeToken('accessToken=abc123def'),
        isNot(contains('abc123def')),
      );
      expect(SysFallbackDiagCard.sanitizeToken(''), 'unknown');
      expect(SysFallbackDiagCard.sanitizeToken(null), 'unknown');
      expect(
        SysFallbackDiagCard.sanitizeToken('a' * 100).length,
        64,
      );
    });

    test('reasonTotals — 사유별로 합산하고 건수 내림차순으로 정렬한다', () {
      final totals = SysFallbackDiagCard.reasonTotals(<String, dynamic>{
        'total': 5,
        'dropped': 0,
        'rows': <Map<String, dynamic>>[
          <String, dynamic>{'moduleId': 'a', 'method': 'm', 'reason': 'ok_false', 'count': 1},
          <String, dynamic>{'moduleId': 'b', 'method': 'm', 'reason': 'generic_echo', 'count': 3},
          <String, dynamic>{'moduleId': 'c', 'method': 'm', 'reason': 'ok_false', 'count': 1},
        ],
      });
      expect(totals.map((e) => e.key).toList(), <String>[
        'generic_echo',
        'ok_false',
      ]);
      expect(totals.map((e) => e.value).toList(), <int>[3, 2]);
    });

    test('bodock_class_shell 설정 시트가 진단 · 텔레메트리 섹션에 카드를 노출한다', () {
      final source =
          File('lib/screens/bodock_class_shell.dart').readAsStringSync();
      final settingsStart = source.indexOf('Future<void> _openBodockSettings()');
      expect(settingsStart, greaterThanOrEqualTo(0));
      final settingsEnd = source.indexOf(
        'List<BodockModuleManifest> _collectDrawerModules()',
        settingsStart,
      );
      expect(settingsEnd, greaterThan(settingsStart));
      final settingsBody = source.substring(settingsStart, settingsEnd);

      expect(settingsBody, contains("'진단 · 텔레메트리'"));
      expect(settingsBody, contains('SysFallbackDiagCard('));
      expect(settingsBody, contains('syscalls: _manager.syscalls,'));
      expect(source, contains("import '../widgets/sys_fallback_diag_card.dart';"));
    });

    test('진단 카드는 IPC/저장소/교사 이메일 등 민감 경로를 참조하지 않는다', () {
      final source =
          File('lib/widgets/sys_fallback_diag_card.dart').readAsStringSync();
      expect(source, contains('sysBdmFallbackDiagnosticsSnapshot()'));
      expect(source, contains('resetSysBdmFallbackDiagnostics()'));
      expect(source, contains('BodockErrorSanitizer.sanitize'));
      for (final forbidden in const <String>[
        'ipcCall(',
        'kvGet(',
        'kvSet(',
        'teacherEmail',
        'bridge.',
      ]) {
        expect(
          source.contains(forbidden),
          isFalse,
          reason: 'diagnostics card must not touch "$forbidden"',
        );
      }
    });
  });
}
