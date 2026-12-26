@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_windows/webview_windows.dart' as ww;

/// Strips Dart string literals (raw/triple/single/double quoted) while
/// preserving line comments and line structure so embedded PowerShell/JS
/// `catch {}` strings never trigger false positives.
String _stripDartStrings(String src) {
  final out = StringBuffer();
  var i = 0;
  final n = src.length;
  while (i < n) {
    final c = src[i];
    if (c == '/' && i + 1 < n && src[i + 1] == '/') {
      final end = src.indexOf('\n', i);
      if (end == -1) {
        out.write(src.substring(i));
        break;
      }
      out.write(src.substring(i, end + 1));
      i = end + 1;
      continue;
    }
    if (c == '/' && i + 1 < n && src[i + 1] == '*') {
      var depth = 1;
      final start = i;
      i += 2;
      while (i < n && depth > 0) {
        if (src[i] == '/' && i + 1 < n && src[i + 1] == '*') {
          depth++;
          i += 2;
        } else if (src[i] == '*' && i + 1 < n && src[i + 1] == '/') {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      out.write(src.substring(start, i));
      continue;
    }
    final isRaw =
        c == 'r' && i + 1 < n && (src[i + 1] == "'" || src[i + 1] == '"');
    if (isRaw || c == "'" || c == '"') {
      final q = isRaw ? src[i + 1] : c;
      final qStart = isRaw ? i + 1 : i;
      final isTriple =
          qStart + 2 < n && src[qStart + 1] == q && src[qStart + 2] == q;
      final delim = isTriple ? q * 3 : q;
      i = qStart + delim.length;
      out.write('""');
      while (i < n) {
        if (!isRaw && src[i] == r'\') {
          i += 2;
          continue;
        }
        if (src.startsWith(delim, i)) {
          i += delim.length;
          break;
        }
        if (src[i] == '\n') out.write('\n');
        i++;
      }
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/apps/bodock_class/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_module_sdk/lib').existsSync() &&
        Directory('${dir.path}/apps/bodock_standalone/lib').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BDK-R45-01 (P1 A1): App + Kernel full empty Dart catch hygiene guard', () {
    test('zero empty Dart catch blocks across apps/bodock_class/lib and packages/bodock_kernel/lib', () {
      final repoRoot = _findRepoRoot();
      final emptyCatchRe = RegExp(r'\bcatch\s*(\([^)]*\))?\s*\{\s*\}');

      for (final relRoot in const [
        'apps/bodock_class/lib',
        'packages/bodock_kernel/lib',
        'packages/bodock_module_sdk/lib',
        'apps/bodock_standalone/lib',
      ]) {
        final dir = Directory('${repoRoot.path}/$relRoot');
        expect(dir.existsSync(), isTrue, reason: 'Missing $relRoot');
        final offenders = <String>[];
        for (final file in dir.listSync(recursive: true).whereType<File>()) {
          if (!file.path.endsWith('.dart')) continue;
          final stripped = _stripDartStrings(file.readAsStringSync());
          final m = emptyCatchRe.firstMatch(stripped);
          if (m != null) {
            final rel = file.path.replaceFirst('${repoRoot.path}/', '');
            offenders.add('$rel: ${m.group(0)}');
          }
        }
        expect(
          offenders,
          isEmpty,
          reason: 'Found empty Dart catch blocks in $relRoot: $offenders',
        );
      }
    });

    test('stripDartStrings ignores PowerShell/JS catch {} inside raw string literals', () {
      const sample = "const ps = r'''try { foo } catch {}''';\n"
          "void ok() { try { a(); } catch (e) { debugPrint('\$e'); } }";
      final stripped = _stripDartStrings(sample);
      expect(RegExp(r'\bcatch\s*(\([^)]*\))?\s*\{\s*\}').hasMatch(stripped), isFalse);
    });
  });

  group('BDK-R45-02 (P1 A2): Native WebView navigation allowlist & JS bridge nonce', () {
    test('isAllowedNavigationUrl enforces exact loopback port, scheme, and origin allowlist', () {
      final loopback = Uri.parse('http://127.0.0.1:54321/index.html');
      final allowed = <String>{'https://trusted.bodock.edu', 'http://example.org:8080'};

      // Allowed
      expect(isAllowedNavigationUrl('about:blank', loopbackOrigin: loopback), isTrue);
      expect(isAllowedNavigationUrl('data:text/html,<h1>Hi</h1>', loopbackOrigin: loopback), isTrue);
      expect(
        isAllowedNavigationUrl('http://127.0.0.1:54321/index.html', loopbackOrigin: loopback),
        isTrue,
      );
      expect(
        isAllowedNavigationUrl('http://127.0.0.1:54321/assets/app.js', loopbackOrigin: loopback),
        isTrue,
      );
      expect(
        isAllowedNavigationUrl('https://trusted.bodock.edu/page', allowedOrigins: allowed),
        isTrue,
      );
      expect(
        isAllowedNavigationUrl('https://trusted.bodock.edu:443/page', allowedOrigins: allowed),
        isTrue,
      );
      expect(
        isAllowedNavigationUrl('http://example.org:8080/a', allowedOrigins: allowed),
        isTrue,
      );

      // Denied: port mismatch, localhost vs 127.0.0.1, scheme mismatch, lookalike hosts, dangerous schemes
      expect(
        isAllowedNavigationUrl('http://127.0.0.1:54322/index.html', loopbackOrigin: loopback),
        isFalse,
      );
      expect(
        isAllowedNavigationUrl('http://localhost:54321/index.html', loopbackOrigin: loopback),
        isFalse,
      );
      expect(
        isAllowedNavigationUrl('https://127.0.0.1:54321/index.html', loopbackOrigin: loopback),
        isFalse,
      );
      expect(
        isAllowedNavigationUrl('http://evil.127.0.0.1:54321/', loopbackOrigin: loopback),
        isFalse,
      );
      expect(
        isAllowedNavigationUrl('http://127.0.0.1.evil.com:54321/', loopbackOrigin: loopback),
        isFalse,
      );
      expect(
        isAllowedNavigationUrl('http://trusted.bodock.edu/page', allowedOrigins: allowed),
        isFalse,
      );
      expect(
        isAllowedNavigationUrl('https://evil.example/phish', allowedOrigins: allowed, loopbackOrigin: loopback),
        isFalse,
      );
      expect(isAllowedNavigationUrl('javascript:alert(1)', loopbackOrigin: loopback), isFalse);
      expect(isAllowedNavigationUrl('JAVASCRIPT:void(0)', loopbackOrigin: loopback), isFalse);
      expect(isAllowedNavigationUrl('file:///etc/passwd', loopbackOrigin: loopback), isFalse);
      expect(isAllowedNavigationUrl('vbscript:msgbox(1)', loopbackOrigin: loopback), isFalse);
      expect(isAllowedNavigationUrl('blob:https://trusted.bodock.edu/1', allowedOrigins: allowed), isFalse);
      expect(
        isAllowedNavigationUrl('http://127.0.0.1:54321@evil.com/', loopbackOrigin: loopback),
        isFalse,
      );
    });

    test('verifyJsMessageNonce & dispatchJsMessage reject missing/mismatched nonce and unwrap valid payloads', () {
      final ctrl = BodockNativeWebViewController();
      addTearDown(ctrl.dispose);
      final received = <String>[];
      ctrl.onJsMessage = received.add;
      final nonce = ctrl.rotateJsBridgeNonce(enforce: true);

      // Raw unauthenticated payload dropped
      ctrl.dispatchJsMessage('{"method":"kvSet","key":"pwn"}');
      expect(received, isEmpty);

      // Mismatched nonce dropped
      ctrl.dispatchJsMessage(jsonEncode({
        kBodockJsBridgeNonceKey: 'deadbeef',
        kBodockJsBridgePayloadKey: '{"ok":false}',
      }));
      expect(received, isEmpty);

      // Invalid JSON dropped
      ctrl.dispatchJsMessage('not-json');
      expect(received, isEmpty);

      // Valid nonce envelope passes & unwraps original payload verbatim
      const original = '{"id":1,"method":"kvGet","params":{"k":"v"}}';
      ctrl.dispatchJsMessage(jsonEncode({
        kBodockJsBridgeNonceKey: nonce,
        kBodockJsBridgePayloadKey: original,
      }));
      expect(received, [original]);
    });

    test('Windows parked slot reuse clears old nonce and isolates sessions', () async {
      BodockNativeWebViewController.resetWindowsPoolForTest();
      BodockNativeWebViewController.windowsParkOpOverride = (op, wc) async {};
      addTearDown(() {
        BodockNativeWebViewController.windowsParkOpOverride = null;
        BodockNativeWebViewController.resetWindowsPoolForTest();
      });

      final wc = ww.WebviewController();
      final ctrlA = BodockNativeWebViewController()..enforceJsBridgeNonce = true;
      final receivedA = <String>[];
      ctrlA.onJsMessage = receivedA.add;
      final nonceA = ctrlA.rotateJsBridgeNonce(enforce: true);
      ctrlA.attachWindowsForTest(wc);
      expect(BodockNativeWebViewController.windowsSlotNonceForTest(wc), nonceA);

      // Park slot via detachWindowsForBackgroundDispose
      await ctrlA.detachWindowsForBackgroundDispose();
      await BodockNativeWebViewController.awaitPendingWindowsDispose();
      expect(BodockNativeWebViewController.windowsSlotNonceForTest(wc), isNull);

      // Reuse same controller slot in session B with rotated nonce
      final ctrlB = BodockNativeWebViewController()..enforceJsBridgeNonce = true;
      final receivedB = <String>[];
      ctrlB.onJsMessage = receivedB.add;
      final nonceB = ctrlB.rotateJsBridgeNonce(enforce: true);
      expect(nonceB, isNot(equals(nonceA)));
      ctrlB.attachWindowsForTest(wc);
      expect(BodockNativeWebViewController.windowsSlotNonceForTest(wc), nonceB);

      // Stale message from session A is dropped by session B
      ctrlB.dispatchJsMessage(jsonEncode({
        kBodockJsBridgeNonceKey: nonceA,
        kBodockJsBridgePayloadKey: '{"stale":true}',
      }));
      expect(receivedB, isEmpty);

      // Fresh message from session B succeeds
      ctrlB.dispatchJsMessage(jsonEncode({
        kBodockJsBridgeNonceKey: nonceB,
        kBodockJsBridgePayloadKey: '{"fresh":true}',
      }));
      expect(receivedB, ['{"fresh":true}']);

      ctrlA.dispose();
      ctrlB.dispose();
    });
  });

  group('BDK-R45-05 (P2 A5): Numeric & hex parsing overflow hardening', () {
    test('BodockMessageAck handles 40-digit and out-of-range grade/class without FormatException', () {
      final huge = '${'9' * 40}-1';
      final hugeKor = '${'9' * 40}학년 1반';
      expect(BodockMessageAck.canonicalClassKey(huge), huge);
      expect(BodockMessageAck.canonicalClassKey(hugeKor), hugeKor);
      expect(BodockMessageAck.canonicalClassKey('0-1'), '0-1');
      expect(BodockMessageAck.canonicalClassKey('100-1'), '100-1');
      expect(BodockMessageAck.canonicalClassKey('01-02'), '1-2');
      expect(BodockMessageAck.canonicalClassKey('6학년 12반'), '6-12');

      final ackHuge = BodockMessageAck(
        classKey: huge,
        classLabel: huge,
        response: 'ok',
        responseText: '확인',
        respondedAtMs: 1700000000000,
        schoolCode: 'S1',
      );
      expect(ackHuge.displayLabel, huge);

      final ackNormal = BodockMessageAck(
        classKey: '02-03',
        classLabel: '02-03',
        response: 'ok',
        responseText: '확인',
        respondedAtMs: 1700000000000,
        schoolCode: 'S1',
      );
      expect(ackNormal.displayLabel, '2학년 3반');

      // RTDB parsing survives mixed 40-digit malformed keys + valid entries
      final parsed = BodockMessageAck.parseFromRtdb(
        <String, dynamic>{
          'byClass': <String, dynamic>{
            huge: <String, dynamic>{
              'classLabel': huge,
              'response': 'ok',
              'respondedAt': 1700000000000,
              'schoolCode': 'S1',
            },
            '2-3': <String, dynamic>{
              'classLabel': '02-03',
              'response': 'ok',
              'respondedAt': 1700000001000,
              'schoolCode': 'S1',
            },
          },
        },
        expectedSchoolCode: 'S1',
      );
      expect(parsed.length, 2);
    });

    test('Comcigan hexToBytes rejects odd-length, non-hex, empty, and oversized strings', () {
      expect(() => bodockComciganHexToBytesForTest(''), throwsFormatException);
      expect(() => bodockComciganHexToBytesForTest('   '), throwsFormatException);
      expect(() => bodockComciganHexToBytesForTest('abc'), throwsFormatException);
      expect(() => bodockComciganHexToBytesForTest('zzzz'), throwsFormatException);
      expect(() => bodockComciganHexToBytesForTest('+a00'), throwsFormatException);
      expect(() => bodockComciganHexToBytesForTest('-100'), throwsFormatException);
      expect(() => bodockComciganHexToBytesForTest('a' * 2048), throwsFormatException);

      final valid64 = List<String>.filled(32, 'ab').join();
      final bytes = bodockComciganHexToBytesForTest(valid64);
      expect(bytes.length, 32);
      expect(bytes.every((b) => b == 0xab), isTrue);
    });
  });

  group('BDK-R45-07 & 08: AB Slot Store CAS rollback & pumpAndSettle guard', () {
    test('BodockAbSlotStore.rollback respects expectedUpdatedAtMs CAS guard', () async {
      final tmp = await Directory.systemTemp.createTemp('bodock_r45_ab_cas_');
      addTearDown(() async {
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      });
      final store = BodockAbSlotStore(tmp);
      await store.init();
      await store.silentAbUpdate(
        moduleId: 'mod-cas',
        tier: 'std',
        version: '1.0.0',
        encryptedBytes: Uint8List.fromList(utf8.encode('v1-bytes')),
      );
      await store.silentAbUpdate(
        moduleId: 'mod-cas',
        tier: 'std',
        version: '2.0.0',
        encryptedBytes: Uint8List.fromList(utf8.encode('v2-bytes')),
      );
      final rec = store.getRecord('mod-cas')!;
      expect(rec.activeVersion, '2.0.0');

      // Stale expectedUpdatedAtMs must NOT revert v2 back to v1
      final staleResult = await store.rollback(
        'mod-cas',
        expectedUpdatedAtMs: rec.updatedAtMs - 1,
      );
      expect(staleResult, isFalse);
      expect(store.getRecord('mod-cas')!.activeVersion, '2.0.0');

      // Matching expectedUpdatedAtMs rolls back normally
      final exactResult = await store.rollback(
        'mod-cas',
        expectedUpdatedAtMs: rec.updatedAtMs,
      );
      expect(exactResult, isTrue);
      expect(store.getRecord('mod-cas')!.activeVersion, '1.0.0');
    });

    test('R45 new & migrated test files contain zero pumpAndSettle() calls', () {
      final repoRoot = _findRepoRoot();
      final guardedFiles = const [
        'packages/bodock_kernel/test/bodock_r45_deep_audit_test.dart',
        'apps/bodock_class/test/bodock_r45_class_audit_test.dart',
        'apps/bodock_class/test/mobile_responsive_regression_test.dart',
        'apps/bodock_class/test/home_routine_preset_button_regression_test.dart',
        'apps/bodock_class/test/clouddock_drawer_fallback_regression_test.dart',
      ];
      final re = RegExp(r'\bpumpAndSettle\s*\(');
      for (final rel in guardedFiles) {
        final f = File('${repoRoot.path}/$rel');
        if (!f.existsSync()) continue;
        final stripped = _stripDartStrings(f.readAsStringSync());
        expect(
          re.hasMatch(stripped),
          isFalse,
          reason: '$rel must not contain pumpAndSettle()',
        );
      }
    });
  });
}
