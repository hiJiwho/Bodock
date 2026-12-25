import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _findRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/database.rules.json').existsSync()) {
      return dir.path;
    }
    dir = dir.parent;
  }
  return Directory.current.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final root = _findRepoRoot();

  group('Track AA-3: Required system module count & offline fallback', () {
    test(
      'requiredSystemModuleIds matches the 8 active required:true modules in hosting/bdo/sysmod/registry.json',
      () {
        final registryJson = jsonDecode(
          File('$root/hosting/bdo/sysmod/registry.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final modules = (registryJson['modules'] as List<dynamic>)
            .cast<Map<String, dynamic>>();

        final activeRequiredIds = modules
            .where((m) => m['required'] == true && m['pending'] != true)
            .map((m) => m['id'].toString())
            .toSet();

        // BDK-R37-01: `timetable` is a built-in native Layer 1A system service
        // registered by `_ensureCoreSystemServicesRegistered()` alongside the 8
        // downloadable bundles in hosting/bdo/sysmod/registry.json.
        expect(BodockModuleManager.requiredSystemModuleIds.length, 9);
        expect(
          BodockModuleManager.requiredSystemModuleIds.toSet(),
          equals({...activeRequiredIds, 'timetable'}),
        );
      },
    );
  });

  group('Track AA-2: RTDB URL unification & XSS hardening', () {
    const canonicalRtdb =
        'https://jiwhosboardest-default-rtdb.firebaseio.com';
    const legacyRtdb = 'https://boardest-default-rtdb.firebaseio.com';

    test('meal, msgdock, and bdm hosting pages use canonical RTDB URL', () {
      for (final rel in const [
        'hosting/bodock/web-modules/meal/index.html',
        'hosting/bodock/web-modules/msgdock/index.html',
        'hosting/bdm/index.html',
      ]) {
        final html = File('$root/$rel').readAsStringSync();
        expect(html, contains(canonicalRtdb), reason: '$rel must use canonical RTDB');
        expect(html, isNot(contains(legacyRtdb)), reason: '$rel must not reference legacy RTDB');
      }
    });

    test('hosting/bdm/index.html uses clouddock QR connect URL and safe DOM rendering', () {
      final html = File('$root/hosting/bdm/index.html').readAsStringSync();
      expect(html, contains('https://clouddock.753210.xyz/connect/'));
      expect(html, contains('class_tasks'));
      expect(html, contains('cloud_notes'));
      expect(html, contains('replaceChildren()'));
      expect(html, isNot(contains('modMeta.innerHTML')));
      expect(html, isNot(contains('listEl.innerHTML')));
      expect(html, isNot(contains('msgLatest.innerHTML')));
    });
  });

  group('Track AA-4: RTDB rules, Firebase cache headers, and role switch', () {
    test('database.rules.json enforces auth != null on all 6 hardened write paths', () {
      final decoded = jsonDecode(
        File('$root/database.rules.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final rules = decoded['rules'] as Map<String, dynamic>;

      expect(
        (((rules['messages'] as Map)[r'$school'] as Map)[r'$class_id']
            as Map)['latest']['.write'].toString(),
        startsWith('auth != null &&'),
      );
      expect(
        ((rules['meal_calls'] as Map)[r'$school'] as Map)['latest']['.write'].toString(),
        startsWith('auth != null &&'),
      );
      expect(
        ((rules['message_responses'] as Map)[r'$resp_key'] as Map)['.write'],
        equals('auth != null'),
      );
      expect(
        ((((rules['message_responses'] as Map)[r'$resp_key'] as Map)['byClass']
            as Map)[r'$class_key'] as Map)['.write'],
        equals('auth != null'),
      );
      expect(
        (((rules['timetable_adjustments'] as Map)[r'$school'] as Map)[r'$class_key']
            as Map)['.write'].toString(),
        startsWith('auth != null &&'),
      );
      expect(
        (((rules['class_tasks'] as Map)[r'$school'] as Map)[r'$class_id']
            as Map)['.write'].toString(),
        startsWith('auth != null &&'),
      );

      // Student no-signup submission paths remain intentionally open
      final sessions =
          (((rules['class_sessions'] as Map)[r'$school'] as Map)[r'$class_id']
              as Map);
      expect((sessions['participants'] as Map)[r'$participant_id']['.write'].toString(), contains("meta/status"));
      expect((sessions['responses'] as Map)[r'$participant_id']['.write'].toString(), contains("meta/status"));
    });

    test('firebase.json includes bodock-teacher target and security headers on main sites', () {
      final config = jsonDecode(
        File('$root/firebase.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final hosting = (config['hosting'] as List<dynamic>)
          .cast<Map<String, dynamic>>();

      final teacherTarget = hosting.firstWhere(
        (h) => h['target'] == 'bodock-teacher',
        orElse: () => <String, dynamic>{},
      );
      expect(teacherTarget, isNotEmpty, reason: 'bodock-teacher hosting target must exist');

      for (final targetName in const ['bodock', 'bodock-teacher', 'bodock-login']) {
        final site = hosting.firstWhere(
          (h) => h['target'] == targetName,
          orElse: () => <String, dynamic>{},
        );
        expect(site, isNotEmpty, reason: '$targetName target must exist');
        final headers = (site['headers'] as List<dynamic>? ?? const [])
            .cast<Map<String, dynamic>>();
        final hasXcto = headers.any((h) {
          final list = (h['headers'] as List<dynamic>? ?? const [])
              .cast<Map<String, dynamic>>();
          return list.any((kv) => kv['key'] == 'X-Content-Type-Options');
        });
        expect(hasXcto, isTrue, reason: '$targetName must set X-Content-Type-Options');
      }
    });

    test('BodockModuleManager.switchUserRole persists role cleanly without wiping profile', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_school_name': '테스트고등학교',
      });
      final manager = BodockModuleManager();
      await manager.switchUserRole('teacher');
      expect(manager.userRole, 'teacher');
      await manager.switchUserRole('class');
      expect(manager.userRole, 'class');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('bodock_school_name'), '테스트고등학교');
    });
  });

  group('Track AA-5: TBP Win32 WebView2 focus & reopen lifecycle guards', () {
    test('Windows runner exposes focusFlutterView and native webview supports disposePlatformWebView', () {
      final cpp = File(
        '$root/apps/bodock_class/windows/runner/flutter_window.cpp',
      ).readAsStringSync();
      expect(cpp, contains('focusFlutterView'));
      expect(cpp, contains('SetFocus('));

      final webviewDart = File(
        '$root/packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart',
      ).readAsStringSync();
      expect(webviewDart, contains('disposePlatformWebView'));
      expect(webviewDart, contains('focusFlutterView'));
    });

    test('TBP viewer routes Esc through JS bridge and disposes platform WebView before closing', () {
      final dartSrc = File(
        '$root/packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart',
      ).readAsStringSync();
      expect(dartSrc, contains('bodock_tbp_escape'));
      expect(dartSrc, contains('disposePlatformWebView'));
    });
  });
}
