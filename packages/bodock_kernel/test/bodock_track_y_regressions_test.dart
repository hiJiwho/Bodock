import 'dart:convert';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter_test/flutter_test.dart';

String _findRepoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final csproj = File(
      '${dir.path}/tools/windows_installer/BodockInstaller.csproj',
    );
    if (csproj.existsSync()) return dir.path;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('Could not locate repo root from ${Directory.current.path}');
    }
    dir = parent;
  }
}

void main() {
  group('Track Y-1: Windows Install.exe self-contained contracts', () {
    test('BodockInstaller.csproj is self-contained single-file win-x64 without trimming', () {
      final root = _findRepoRoot();
      final csproj = File('$root/tools/windows_installer/BodockInstaller.csproj')
          .readAsStringSync();

      expect(csproj, contains('<SelfContained>true</SelfContained>'));
      expect(csproj, isNot(contains('<SelfContained>false</SelfContained>')));
      expect(csproj, contains('<PublishSingleFile>true</PublishSingleFile>'));
      expect(csproj, contains('<RuntimeIdentifier>win-x64</RuntimeIdentifier>'));
      expect(
        csproj,
        contains(
          '<IncludeNativeLibrariesForSelfExtract>true</IncludeNativeLibrariesForSelfExtract>',
        ),
      );
      expect(csproj, contains('<PublishTrimmed>false</PublishTrimmed>'));
    });

    test('build.yml publishes Install.exe with --self-contained true and logs size', () {
      final root = _findRepoRoot();
      final yml = File('$root/.github/workflows/build.yml').readAsStringSync();

      expect(
        yml,
        contains(
          'dotnet publish tools/windows_installer/BodockInstaller.csproj -c Release -r win-x64 --self-contained true',
        ),
      );
      expect(yml, isNot(contains('--self-contained false')));
      expect(yml, contains('release-assets/BoDock-Install.exe'));
      expect(yml, contains('release-assets/Codock-Install.exe'));
      expect(yml, contains('release-assets/Install.exe'));
    });

    test('docs/INSTALLERS_DEPLOY.md documents self-contained Install.exe', () {
      final root = _findRepoRoot();
      final doc =
          File('$root/docs/INSTALLERS_DEPLOY.md').readAsStringSync();

      expect(doc, contains('self-contained'));
      expect(doc, contains('별도 .NET 런타임'));
    });
  });

  group('Track Y-2: TBP GO/Enter navigation engine regressions', () {
    Future<String> captureNavScript({
      required bool isNext,
      int? targetPage,
    }) async {
      String? captured;
      final ctrl = BodockNativeWebViewController();
      ctrl.headlessJsEvaluator = (script) async {
        captured = script;
        return '{"acted": true}';
      };
      final engine = BodockTbpDhashEngine(onDhashChanged: (_) {});
      addTearDown(engine.dispose);
      engine.attachController(ctrl);
      await engine.navigatePage(isNext: isNext, targetPage: targetPage);
      expect(captured, isNotNull);
      return captured!;
    }

    test('generated JS includes hardened cross-realm GO/Enter helpers', () async {
      final script = await captureNavScript(isNext: true, targetPage: 100);
      expect(script, contains('var targetPage = 100;'));
      expect(script, contains('function setInputValue('));
      expect(script, contains('function makeKeyEvent('));
      expect(script, contains('function synthesizeClick('));
      expect(script, contains('function getControlLabel('));
      expect(script, contains('function parsePageNum('));
      expect(script, contains('var GO_LABEL_RE ='));
      expect(script, contains('[class~="go" i]'));
      expect(script, isNot(contains('[class*="go" i]')));
      expect(script, isNot(contains('[id*="go" i]')));
    });

    test('direct targetPage jump does not block immediate step navigation cooldown', () async {
      final calls = <String>[];
      final ctrl = BodockNativeWebViewController();
      ctrl.headlessJsEvaluator = (script) async {
        calls.add(script);
        return '{"acted": true}';
      };
      final engine = BodockTbpDhashEngine(onDhashChanged: (_) {});
      addTearDown(engine.dispose);
      engine.attachController(ctrl);

      final jumpOk = await engine.navigatePage(isNext: true, targetPage: 100);
      final stepOk = await engine.navigatePage(isNext: true);

      expect(jumpOk, isTrue);
      expect(stepOk, isTrue);
      final navCalls = calls.where((s) => s.contains('return JSON.stringify({ acted: acted });')).toList();
      expect(navCalls.length, 2);
    });

    test('executes real generated navigatePage JS in Node DOM harness', () async {
      final nodeCheck = Process.runSync('node', ['--version']);
      if (nodeCheck.exitCode != 0) {
        markTestSkipped('node is not installed in this environment');
        return;
      }

      final script100 = await captureNavScript(isNext: true, targetPage: 100);
      final script120 = await captureNavScript(isNext: true, targetPage: 120);

      final harness = r'''
const vm = require('vm');
const assert = require('assert');
const payloads = JSON.parse(require('fs').readFileSync(0, 'utf8'));

function makeSandbox(opts) {
  let page = opts.initialPage || 1;
  const log = [];

  class FakeEvent {
    constructor(type, init = {}) {
      this.type = type;
      Object.assign(this, init);
      this.defaultPrevented = false;
    }
    preventDefault() { this.defaultPrevented = true; }
  }
  class FakeKeyboardEvent extends FakeEvent {}
  class FakeMouseEvent extends FakeEvent {}
  class FakePointerEvent extends FakeEvent {}
  class FakeFocusEvent extends FakeEvent {}
  class FakeInputEvent extends FakeEvent {}

  function makeEl(tag, extra = {}) {
    const listeners = {};
    return Object.assign({
      nodeType: 1,
      tagName: tag.toUpperCase(),
      disabled: false,
      readOnly: false,
      offsetParent: {},
      classList: {
        _set: new Set(extra.classes || []),
        contains(c) { return this._set.has(c); }
      },
      getAttribute(k) {
        if (extra.attrs && Object.prototype.hasOwnProperty.call(extra.attrs, k)) return extra.attrs[k];
        return null;
      },
      hasAttribute(k) {
        return !!(extra.attrs && Object.prototype.hasOwnProperty.call(extra.attrs, k));
      },
      getClientRects() { return [{ left: 10, top: 10, width: 40, height: 24 }]; },
      getBoundingClientRect() { return { left: 10, top: 10, width: 40, height: 24 }; },
      focus() { log.push(`focus:${tag}`); },
      querySelector() { return null; },
      querySelectorAll() { return []; },
      closest() { return null; },
      addEventListener(type, fn) {
        (listeners[type] = listeners[type] || []).push(fn);
      },
      dispatchEvent(evt) {
        log.push(`evt:${tag}:${evt.type}:${evt.key || ''}:${evt.keyCode || ''}`);
        for (const fn of (listeners[evt.type] || [])) fn(evt);
        if (this.onDispatch) this.onDispatch(evt);
        return !evt.defaultPrevented;
      },
      click() {
        log.push(`click:${extra.name || tag}`);
        if (extra.onClick) extra.onClick();
      }
    }, extra);
  }

  const inputProto = {};
  Object.defineProperty(inputProto, 'value', {
    get() { return this._value || ''; },
    set(v) { this._value = String(v); log.push(`nativeSet:${v}`); }
  });

  const inp = makeEl('input', {
    type: 'number',
    _value: String(page),
    classes: ['page'],
    attrs: { 'aria-label': '쪽 번호' },
    onDispatch(evt) {
      if (opts.onEnterJump && evt.type === 'keydown' && evt.keyCode === 13 && evt.which === 13) {
        page = Number(this._value);
        if (opts.onPageChange) opts.onPageChange(page);
        log.push(`enterJump:${page}`);
        evt.preventDefault();
      }
    }
  });
  Object.setPrototypeOf(inp, inputProto);

  const logoDecoy = makeEl('a', {
    name: 'logo',
    classes: ['logo'],
    textContent: 'LOGO',
    onClick() { log.push('DECOY_LOGO_CLICKED'); }
  });

  const goBtn = opts.hasGoButton ? makeEl('button', {
    name: 'go',
    textContent: opts.goLabel || 'GO',
    onClick() {
      if (opts.goMovesPage !== false) {
        page = Number(inp._value);
        if (opts.onPageChange) opts.onPageChange(page);
        log.push(`goJump:${page}`);
      } else {
        log.push('goNoop');
      }
    }
  }) : null;

  const scope = makeEl('div', {
    classes: ['toolbar'],
    querySelector(sel) {
      // Simulate buggy wildcard matching if engine still used [class*="go" i]
      if (sel.includes('[class*="go" i]')) return logoDecoy;
      return null;
    },
    querySelectorAll(sel) {
      if (sel.includes('button')) {
        const list = [logoDecoy];
        if (goBtn) list.push(goBtn);
        return list;
      }
      return [];
    }
  });
  inp.closest = (sel) => (sel && (sel.includes('.toc') || sel.includes('#sidebar'))) ? null : scope;
  inp.parentElement = scope;

  const win = {
    location: { hostname: opts.hostname || 'tsol.jihak.co.kr' },
    HTMLInputElement: { prototype: inputProto },
    Event: FakeEvent,
    InputEvent: FakeInputEvent,
    KeyboardEvent: FakeKeyboardEvent,
    MouseEvent: FakeMouseEvent,
    PointerEvent: FakePointerEvent,
    FocusEvent: FakeFocusEvent,
    getComputedStyle() { return { display: 'block', visibility: 'visible', pointerEvents: 'auto' }; },
    Ui: opts.ui || null,
    setTimeout() {}
  };
  const doc = {
    defaultView: win,
    body: makeEl('body'),
    querySelector() { return null; },
    querySelectorAll(sel) {
      if (sel === 'iframe') return [];
      if (sel.includes('input')) return opts.hasInput === false ? [] : [inp];
      return [];
    }
  };
  win.document = doc;
  win.window = win;

  const ctx = vm.createContext(Object.assign({
    document: doc,
    window: win,
    HTMLInputElement: win.HTMLInputElement,
    Event: FakeEvent,
    InputEvent: FakeInputEvent,
    KeyboardEvent: FakeKeyboardEvent,
    MouseEvent: FakeMouseEvent,
    PointerEvent: FakePointerEvent,
    FocusEvent: FakeFocusEvent,
    setTimeout() {}
  }, opts.extraGlobals || {}));

  return {
    run(script) { return JSON.parse(vm.runInContext(script, ctx)); },
    getPage() { return page; },
    log,
    win
  };
}

// Case A: logo decoy + real GO button -> clicks real GO, NOT logo
{
  const s = makeSandbox({ initialPage: 1, hasGoButton: true, goMovesPage: true });
  const res = s.run(payloads.script100);
  assert.strictEqual(res.acted, true, 'Case A page=' + s.getPage() + ' log=' + JSON.stringify(s.log));
  assert.strictEqual(s.getPage(), 100, 'Case A page log=' + JSON.stringify(s.log));
  assert.ok(!s.log.includes('DECOY_LOGO_CLICKED'), 'must not click logo decoy');
  assert.ok(s.log.includes('goJump:100'), 'must trigger real GO button');
}

// Case B: Enter-only input (no GO button) -> keyCode/which 13 jumps to 120
{
  const s = makeSandbox({ initialPage: 100, hasGoButton: false, onEnterJump: true });
  const res = s.run(payloads.script120);
  assert.strictEqual(res.acted, true);
  assert.strictEqual(s.getPage(), 120);
  assert.ok(s.log.includes('enterJump:120'), 'must jump via Enter keydown');
}

// Case C: window.Ui.gotoPage succeeds directly
{
  let uiPage = 1;
  const s = makeSandbox({
    initialPage: 1,
    hasGoButton: true,
    ui: {
      scene: 'ebook',
      now: { get ebook_pno() { return uiPage; } },
      gotoPage(p) { uiPage = p; }
    }
  });
  const res = s.run(payloads.script100);
  assert.strictEqual(res.acted, true);
  assert.strictEqual(uiPage, 100);
  assert.ok(!s.log.includes('goJump:100'), 'gotoPage should run before DOM input');
}

// Case D: window.Ui.gotoPage silent no-op -> falls through to tryGotoInput GO
{
  let uiPage = 1;
  const s = makeSandbox({
    initialPage: 1,
    hasGoButton: true,
    goMovesPage: true,
    onPageChange(p) { uiPage = p; },
    ui: {
      scene: 'ebook',
      now: { get ebook_pno() { return uiPage; } },
      gotoPage() { /* silent no-op */ }
    }
  });
  const res = s.run(payloads.script100);
  assert.strictEqual(res.acted, true);
  assert.strictEqual(s.getPage(), 100);
  assert.ok(s.log.includes('goJump:100'));
}

// Case E: GO button is a no-op -> falls through to Enter handler and jumps to 120
{
  let uiPage = 100;
  const s = makeSandbox({
    initialPage: 100,
    hasGoButton: true,
    goMovesPage: false,
    onEnterJump: true,
    onPageChange(p) { uiPage = p; },
    ui: {
      scene: 'ebook',
      now: { get ebook_pno() { return uiPage; } }
    }
  });
  const res = s.run(payloads.script120);
  assert.strictEqual(res.acted, true);
  assert.strictEqual(s.getPage(), 120);
  assert.ok(s.log.includes('goNoop'));
  assert.ok(s.log.includes('enterJump:120'));
}

// Case F: Canva page counter NOT spoofed when acted === false
{
  const s = makeSandbox({
    hostname: 'www.canva.com',
    hasInput: false,
    hasGoButton: false
  });
  const res = s.run(payloads.script100);
  assert.strictEqual(res.acted, false);
  assert.strictEqual(s.win.__bstCanvaPage, undefined);
}

console.log('ALL_NODE_DOM_CASES_PASSED');
''';

      final proc = await Process.start('node', ['-e', harness]);
      proc.stdin.write(jsonEncode({
        'script100': script100,
        'script120': script120,
      }));
      await proc.stdin.close();
      final stdoutStr = await proc.stdout.transform(utf8.decoder).join();
      final stderrStr = await proc.stderr.transform(utf8.decoder).join();
      final exitCode = await proc.exitCode;

      expect(
        exitCode,
        0,
        reason: 'Node DOM harness failed.\nstdout: $stdoutStr\nstderr: $stderrStr',
      );
      expect(stdoutStr, contains('ALL_NODE_DOM_CASES_PASSED'));
    });
  });
}
