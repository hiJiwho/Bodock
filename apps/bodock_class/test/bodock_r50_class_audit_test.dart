@Timeout(Duration(seconds: 60))
library;

import 'dart:convert';
import 'dart:io';

import 'package:bodock_class/models/launcher_item.dart';
import 'package:bodock_class/theme/aosp_theme.dart';
import 'package:bodock_class/widgets/web_widget_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 8; i++) {
    if (Directory('${dir.path}/apps/bodock_class/lib').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel/lib').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current.path}');
}

Future<void> _pumpRandomPicker(
  WidgetTester tester, {
  Size size = const Size(280, 220),
}) async {
  final item = LauncherItem(
    id: 501,
    title: 'RandomDock 뽑기',
    itemType: AospFavorites.itemTypeCustomAppWidget,
    spanX: 3,
    spanY: 3,
    url: 'widget://bodock_random_picker',
    packageName: 'widget.bodock_random_picker',
    colorValue: 0xFFA855F7,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: WebWidgetCard(
              item: item,
              settings: const LauncherVisualSettings(),
              isResizing: false,
              onOpen: () {},
              onSecondaryTap: null,
              onResizeDelta: (_, _) {},
              onExitResize: () {},
              now: DateTime(2026, 12, 27, 9, 0),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final repoRoot = _findRepoRoot();
  String read(String rel) => File('${repoRoot.path}/$rel').readAsStringSync();
  final emptyCatchRe = RegExp(r'catch\s*(\([^)]*\))?\s*\{\s*\}');
  final silentCatchRe = RegExp(r'catch\s*\(\s*_\s*\)');

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('BDK-R50-03 [X16] web_widget_card state guards & silent catch cleanup', () {
    final src = read('apps/bodock_class/lib/widgets/web_widget_card.dart');

    test('source pins: defensive parsing, load-race guard, and lifetime fixes', () {
      expect(src, contains('bool _stateMutated = false;'));
      expect(src, contains('static int? _asIntValue(Object? raw)'));
      expect(src, contains('if (mounted && !_stateMutated && decoded is Map)'));
      expect(src, contains('if (!mounted || _stateMutated || raw is! Map) return;'));
      expect(
        '_stateMutated = true;'.allMatches(src).length,
        greaterThanOrEqualTo(5),
      );
      expect(src, isNot(contains("(decoded['maxNumber'] as num?)")));
      expect(src, isNot(contains('(rawDice.first as num?)')));
      expect(src, contains('Future<void> _copyOtpToClipboard(String otp) async'));
      expect(
        src,
        contains('didUpdateWidget(covariant _BodockTeacherOtpBody oldWidget)'),
      );
      for (final tag in <String>[
        'load classroom tasks failed',
        'dispatch meal call failed',
        'cancel meal call failed',
        'send quick phrase failed',
        'special room pill settings load failed',
        'copy OTP to clipboard failed',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });

    testWidgets('wrongly typed stored maxNumber still loads pick history', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_randomdock_state_v1': jsonEncode(<String, dynamic>{
          'maxNumber': '42',
          'pickHistory': <dynamic>['7번', '없음', <String, dynamic>{'x': 1}],
          'mode': 'picker',
        }),
      });
      await _pumpRandomPicker(tester);
      await tester.pump(const Duration(milliseconds: 60));

      expect(tester.takeException(), isNull);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('발표자'), findsOneWidget);
    });

    testWidgets('string maxNumber alone survives the load and shows 1~42', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_randomdock_state_v1': jsonEncode(<String, dynamic>{
          'maxNumber': '42',
          'pickHistory': <dynamic>[],
          'mode': 'picker',
        }),
      });
      await _pumpRandomPicker(tester);
      await tester.pump(const Duration(milliseconds: 60));

      expect(tester.takeException(), isNull);
      expect(find.text('1~42'), findsOneWidget);
    });

    testWidgets('stored history loads, then a draw replaces it with a 1..50 pick', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'bodock_randomdock_state_v1': jsonEncode(<String, dynamic>{
          'maxNumber': 50,
          'pickHistory': <dynamic>['99번'],
          'mode': 'picker',
        }),
      });
      await _pumpRandomPicker(tester);
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('99'), findsOneWidget);

      final spin = find.text('발표자 뽑기');
      expect(spin, findsOneWidget);
      await tester.tap(spin);
      await tester.pump();

      // Finish the bounded spin animation (11 ticks * 55ms) and confirm no crash.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('발표자'), findsOneWidget);
      expect(find.text('99'), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      final decoded = jsonDecode(prefs.getString('bodock_randomdock_state_v1')!) as Map;
      final picks = (decoded['pickHistory'] as List).cast<String>();
      expect(picks.first, isNot('99번'));
      final drawn = int.parse(RegExp(r'^\d+').firstMatch(picks.first)!.group(0)!);
      expect(drawn, inInclusiveRange(1, 50));
    });
  });

  group('BDK-R50-05 [X18] bodock_class_shell silent catch cleanup', () {
    final src = read('apps/bodock_class/lib/screens/bodock_class_shell.dart');

    test('all four silent catches now log sanitized diagnostics', () {
      for (final tag in <String>[
        'special room notice KV lookup(',
        'boot auto-start preference load failed',
        'school profile load failed',
        'native image picker failed',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });

  group('BDK-R50-07 [X20] home_screen handler hardening', () {
    final src = read('apps/bodock_class/lib/screens/home_screen.dart');

    test('handlers log failures, guard folder re-entry, and parse widget extras safely', () {
      for (final tag in <String>[
        'AOSP label sort failed',
        'routine preset sheet failed to open',
        'folder child remove failed',
        'folder rename failed',
        'third-party module uninstall failed',
        'Android widget add failed',
      ]) {
        expect(src, contains(tag), reason: 'Missing log tag: $tag');
      }
      expect(src, contains('if (_isFolderOpen) return;'));
      expect(src, contains('static int? _asIntInfo(Object? raw)'));
      expect(src, contains('Android 위젯을 홈 화면에 추가하지 못했습니다.'));
      expect(src, isNot(contains("(info['minWidth'] as num?)")));
      expect(src, isNot(contains("(info['minHeight'] as num?)")));
      expect(silentCatchRe.hasMatch(src), isFalse);
      expect(emptyCatchRe.hasMatch(src), isFalse);
    });
  });
}
