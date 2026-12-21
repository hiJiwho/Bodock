import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Directory _findRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 8; i++) {
    if (File('${dir.path}/firebase.json').existsSync() &&
        Directory('${dir.path}/packages/bodock_kernel').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError('Could not locate Bodock repo root from ${Directory.current}');
}

Future<String> _captureNavScript({
  required bool isNext,
  int? targetPage,
}) async {
  String? captured;
  final ctrl = BodockNativeWebViewController();
  ctrl.headlessJsEvaluator = (script) async {
    if (script.contains('return JSON.stringify({ acted: acted });')) {
      captured = script;
    }
    return '{"acted": true}';
  };
  final engine = BodockTbpDhashEngine(
    onDhashChanged: (_) {},
    pollingInterval: const Duration(hours: 1),
  );
  addTearDown(() {
    engine.dispose();
    ctrl.dispose();
  });
  engine.attachController(ctrl);
  await Future<void>.delayed(Duration.zero);
  await engine.navigatePage(isNext: isNext, targetPage: targetPage);
  expect(captured, isNotNull);
  return captured!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
  });

  tearDown(() {
    BodockTbpViewerDialog.debugForceWebTbpBlock = null;
  });

  group('Track AB-1: TBP direct page jump & cover detection', () {
    test('ui_home* cover hashes never parse as page 1', () {
      expect(BodockTbpDhashEngine.tryParsePageNumber('ui_home'), isNull);
      expect(BodockTbpDhashEngine.tryParsePageNumber('ui_home_1_1000_1'), isNull);
      expect(BodockTbpDhashEngine.tryParsePageNumber('ui_ebook_120_3002_1'), 120);
      expect(BodockTbpDhashEngine.tryParsePageNumber('ui_ebook_100_2003_1'), 100);
    });

    test('onDhashMessage ignores explicit page on ui_home* cover hash', () {
      String? lastHash;
      final engine = BodockTbpDhashEngine(
        onDhashChanged: (h) => lastHash = h,
        pollingInterval: const Duration(hours: 1),
      );
      addTearDown(engine.dispose);

      engine.onDhashMessage(jsonEncode({
        'type': 'dhashResult',
        'hash': 'ui_home_1_1000_1',
        'page': 1,
      }));
      expect(lastHash, 'ui_home_1_1000_1');
      expect(engine.lastDetectedPage, isNull);
    });

    test('generated JS supports Jihak T-sol Ui.switchScene, Ebk.goPage, and .go_page', () async {
      final script = await _captureNavScript(isNext: true, targetPage: 120);
      expect(script, contains("Ui.switchScene('ebook'"));
      expect(script, contains("Ebk.goPage("));
      expect(script, contains('[class~="go_page" i]'));
      expect(script, contains('#home_go_ebook input'));
      expect(script, contains('#page_go_ebook input'));
      // Must preserve Track Y anti-wildcard rule
      expect(script, isNot(contains('[class*="go" i]')));
      expect(script, isNot(contains('[id*="go" i]')));
    });

    test('executes T-sol Ui/Ebk jump paths in Node DOM harness', () async {
      final nodeCheck = Process.runSync('node', ['--version']);
      if (nodeCheck.exitCode != 0) {
        markTestSkipped('node is not installed in this environment');
        return;
      }

      final script120 = await _captureNavScript(isNext: true, targetPage: 120);
      final script100 = await _captureNavScript(isNext: true, targetPage: 100);

      final harness = r'''
const vm = require('vm');
const assert = require('assert');
const payloads = JSON.parse(require('fs').readFileSync(0, 'utf8'));

function runInSandbox(script, sandbox) {
  const ctx = vm.createContext(sandbox);
  const raw = vm.runInContext(script, ctx);
  return JSON.parse(raw);
}

function makeBaseDoc(extra = {}) {
  return Object.assign({
    body: { dispatchEvent() { return true; } },
    querySelector() { return null; },
    querySelectorAll() { return []; },
  }, extra);
}

// Case 1: T-sol home scene -> ebook page 120 via Ui.switchScene('ebook', { pno: 120 })
{
  const log = [];
  const pno2mcode = { ebook: new Array(226).fill([0, 0, 0]) };
  pno2mcode.ebook[0] = 1;
  const win = {
    Ui: {
      scene: 'home',
      now: { ebook_pno: 1 },
      goDirect() { log.push('BAD_GODIRECT'); return false; },
      switchScene(scene, opts) {
        log.push(`switchScene:${scene}:${opts && opts.pno}`);
        win.Ui.scene = scene;
        win.Ui.now.ebook_pno = opts.pno;
        win.Ebk.mode = scene;
        win.Ebk.pno = opts.pno;
      },
    },
    Ebk: {
      mode: null,
      pno: 1,
      pno2mcode,
      goPage(p, mode) {
        log.push(`goPage:${p}:${mode}`);
        win.Ebk.mode = mode;
        win.Ebk.pno = p;
        win.Ui.now.ebook_pno = p;
      },
    },
    Home: {
      clearUnitMenu() { log.push('clearUnitMenu'); },
    },
    document: makeBaseDoc(),
    setTimeout() {},
  };
  win.window = win;
  win.document.defaultView = win;
  const res = runInSandbox(payloads.s120, win);
  assert.strictEqual(res.acted, true);
  assert.strictEqual(win.Ui.scene, 'ebook');
  assert.strictEqual(win.Ui.now.ebook_pno, 120);
  assert.ok(log.includes('switchScene:ebook:120'));
  assert.ok(log.includes('clearUnitMenu'));
  assert.ok(!log.includes('BAD_GODIRECT'));
}

// Case 2: T-sol ebook scene -> page 100 via Ebk.goPage(100, 'ebook')
{
  const log = [];
  const pno2mcode = { ebook: new Array(226).fill([0, 0, 0]) };
  pno2mcode.ebook[0] = 1;
  const win = {
    Ui: {
      scene: 'ebook',
      now: { ebook_pno: 12 },
      switchScene(scene, opts) { log.push(`switchScene:${scene}:${opts && opts.pno}`); },
    },
    Ebk: {
      mode: 'ebook',
      pno: 12,
      pno2mcode,
      goPage(p, mode) {
        log.push(`goPage:${p}:${mode}`);
        win.Ebk.pno = p;
        win.Ui.now.ebook_pno = p;
      },
    },
    document: makeBaseDoc(),
    setTimeout() {},
  };
  win.window = win;
  win.document.defaultView = win;
  const res = runInSandbox(payloads.s100, win);
  assert.strictEqual(res.acted, true);
  assert.strictEqual(win.Ui.now.ebook_pno, 100);
  assert.ok(log.includes('goPage:100:ebook'));
}

// Case 3: #page_go_ebook input + button.go_page DOM fallback
{
  let page = 10;
  const log = [];
  class FakeEvent {
    constructor(type, init = {}) {
      this.type = type;
      Object.assign(this, init);
      this.defaultPrevented = false;
    }
    preventDefault() { this.defaultPrevented = true; }
  }
  const goBtn = {
    nodeType: 1,
    tagName: 'BUTTON',
    disabled: false,
    offsetParent: {},
    classList: { contains(c) { return c === 'go_page'; } },
    getAttribute() { return null; },
    hasAttribute() { return false; },
    getClientRects() { return [{ width: 32, height: 24 }]; },
    getBoundingClientRect() { return { width: 32, height: 24 }; },
    dispatchEvent() { return true; },
    click() {
      page = Number(inp.value);
      log.push(`goPageBtn:${page}`);
    },
  };
  const scope = {
    querySelector(sel) {
      if (sel.includes('[class~="go_page" i]')) return goBtn;
      return null;
    },
    querySelectorAll() { return [goBtn]; },
  };
  const inp = {
    nodeType: 1,
    tagName: 'INPUT',
    type: 'number',
    value: '10',
    disabled: false,
    readOnly: false,
    offsetParent: {},
    getClientRects() { return [{ width: 48, height: 24 }]; },
    getBoundingClientRect() { return { width: 48, height: 24 }; },
    focus() {},
    closest(sel) { return sel.includes('#page_go_ebook') ? scope : null; },
    dispatchEvent() { return true; },
  };
  const win = {
    Event: FakeEvent,
    InputEvent: FakeEvent,
    FocusEvent: FakeEvent,
    KeyboardEvent: FakeEvent,
    MouseEvent: FakeEvent,
    PointerEvent: FakeEvent,
    Ui: { scene: 'ebook', now: { get ebook_pno() { return page; } } },
    document: makeBaseDoc({
      querySelectorAll(sel) {
        if (sel.includes('#page_go_ebook input')) return [inp];
        return [];
      },
    }),
    setTimeout() {},
  };
  win.window = win;
  win.document.defaultView = win;
  const res = runInSandbox(payloads.s100, win);
  assert.strictEqual(res.acted, true);
  assert.strictEqual(page, 100);
  assert.ok(log.includes('goPageBtn:100'));
}

console.log('ALL_TSOL_HARNESS_OK');
''';

      final proc = await Process.start('node', ['-e', harness]);
      proc.stdin.write(jsonEncode({'s120': script120, 's100': script100}));
      await proc.stdin.close();
      final stdoutText = await proc.stdout.transform(utf8.decoder).join();
      final stderrText = await proc.stderr.transform(utf8.decoder).join();
      final exitCode = await proc.exitCode;
      expect(exitCode, 0, reason: 'stdout=$stdoutText stderr=$stderrText');
      expect(stdoutText, contains('ALL_TSOL_HARNESS_OK'));
    });

    testWidgets('GO button and Enter both submit targetPage and honor acted=false', (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final webCtrl = BodockNativeWebViewController();
      final navTargets = <int>[];
      webCtrl.headlessJsEvaluator = (script) async {
        final m = RegExp(r'var targetPage = (\d+);').firstMatch(script);
        if (m != null) {
          navTargets.add(int.parse(m.group(1)!));
          return '{"acted": false}';
        }
        return '{"acted": true}';
      };
      addTearDown(webCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BodockTbpViewerDialog(
              title: 'Kor2-1.tbp',
              url: 'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
              webViewController: webCtrl,
              onOpenExternal: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // GO button click
      await tester.enterText(find.byKey(const Key('bodock_tbp_page_input')), '100');
      await tester.tap(find.byKey(const Key('bodock_tbp_page_go_button')));
      await tester.pumpAndSettle();
      expect(navTargets, contains(100));
      expect(find.textContaining('100쪽으로 이동하지 못했습니다.'), findsOneWidget);

      // Enter submit
      await tester.enterText(find.byKey(const Key('bodock_tbp_page_input')), '120');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(navTargets, contains(120));
      expect(find.textContaining('120쪽으로 이동하지 못했습니다.'), findsOneWidget);
    });
  });

  group('Track AB-2: SubWindow Esc isolation, reopen & focus reclaim', () {
    testWidgets('Esc closes only TBP dialog and keeps CloudDock subwindow open', (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final manager = BodockModuleManager();
      var subWindowClosed = false;
      final webCtrl = BodockNativeWebViewController()
        ..headlessJsEvaluator = (_) async => '{"acted": true}';
      addTearDown(webCtrl.dispose);

      final args = BodockSubWindowArgs(
        moduleId: 'mod-clouddock',
        title: 'CloudDock',
      );

      await tester.pumpWidget(
        BodockModuleSubWindowApp(
          args: args,
          manager: manager,
          onCloseOverride: () => subWindowClosed = true,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final ctx = tester.element(find.byType(Scaffold).first);
      unawaited(
        showDialog<void>(
          context: ctx,
          builder: (_) => BodockTbpViewerDialog(
            title: 'Kor2-1.tbp',
            url: 'https://s3.ap-northeast-2.amazonaws.com/tsol.jihak.co.kr/tsol/22_m/kor2-1/korm2_1.html',
            webViewController: webCtrl,
            onOpenExternal: () async {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('bodock_tbp_viewer_dialog')), findsNothing);
      expect(subWindowClosed, isFalse);
      expect(find.byType(BodockModuleSubWindowApp), findsOneWidget);
      expect(find.byType(BodockCustomTitleBar), findsOneWidget);
    });

    test('AB-2 source contracts: focusFlutterView, WebView2 dispose queue, Escape guard', () {
      final root = _findRepoRoot();
      final cpp = File('${root.path}/apps/bodock_class/windows/runner/flutter_window.cpp')
          .readAsStringSync();
      expect(cpp, contains('AttachThreadInput'));
      expect(cpp, contains('EnsureWindowInputReady(hwnd, child, this->is_sub_window_)'));

      final wv = File('${root.path}/packages/bodock_kernel/lib/src/evc/bodock_native_webview.dart')
          .readAsStringSync();
      expect(wv, contains('_pendingWindowsDispose'));
      expect(wv, contains('_enqueueWindowsDispose'));
      final focusIdx = wv.indexOf("invokeMethod<bool>('focusFlutterView')");
      final blurIdx = wv.indexOf('document.activeElement.blur');
      expect(focusIdx, greaterThan(0));
      expect(blurIdx, greaterThan(focusIdx),
          reason: 'Native focusFlutterView must run BEFORE async JS blur IPC');

      final dlg = File('${root.path}/packages/bodock_kernel/lib/src/ui/bodock_tbp_viewer_dialog.dart')
          .readAsStringSync();
      expect(dlg, contains('e.preventDefault(); e.stopPropagation();'));
      expect(dlg, contains('bodock_tbp_loading_overlay'));
      expect(dlg, contains('loadTimeout:'));
      expect(dlg, isNot(contains('rootNav.pop()')));
    });
  });

  group('Track AB-3: firebase.json root no-cache & zero external Google Fonts', () {
    test('bodock-teacher and bodock-by-jiwho set no-cache on /', () {
      final root = _findRepoRoot();
      final json = jsonDecode(
        File('${root.path}/firebase.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final hosting = (json['hosting'] as List<dynamic>).cast<Map<String, dynamic>>();

      for (final targetName in const ['bodock-teacher', 'bodock-by-jiwho']) {
        final target = hosting.firstWhere((t) => t['target'] == targetName);
        final headersList = (target['headers'] as List<dynamic>).cast<Map<String, dynamic>>();
        String? effectiveCacheControl;
        for (final rule in headersList) {
          final src = rule['source']?.toString();
          if (src == '/' || src == '**') {
            for (final h in (rule['headers'] as List<dynamic>).cast<Map<String, dynamic>>()) {
              if (h['key']?.toString().toLowerCase() == 'cache-control') {
                effectiveCacheControl = h['value']?.toString();
              }
            }
          }
        }
        expect(
          effectiveCacheControl,
          'no-cache, no-store, must-revalidate',
          reason: 'Target $targetName must serve no-cache on /',
        );
      }

      final classHeaders = File('${root.path}/apps/bodock_class/web/_headers')
          .readAsStringSync();
      expect(classHeaders, contains('/\n  Cache-Control: no-cache, no-store, must-revalidate'));
    });

    test('apps/*/web and hosting/**/index.html contain zero Google Fonts CDN links', () {
      final root = _findRepoRoot();
      final htmlFiles = <File>[
        File('${root.path}/apps/bodock_class/web/index.html'),
        File('${root.path}/apps/bodock_teacher_web/web/index.html'),
        File('${root.path}/apps/boteach/web/index.html'),
      ];
      final hostingDir = Directory('${root.path}/hosting');
      for (final entity in hostingDir.listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('index.html')) {
          htmlFiles.add(entity);
        }
      }
      final offenders = <String>[];
      for (final file in htmlFiles) {
        final content = file.readAsStringSync();
        if (content.contains('fonts.googleapis.com') ||
            content.contains('fonts.gstatic.com')) {
          offenders.add(file.path);
        }
      }
      expect(offenders, isEmpty, reason: 'Found external Google Fonts links in: $offenders');
    });
  });
}
