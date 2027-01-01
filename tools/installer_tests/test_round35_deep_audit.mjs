import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '../..');

function sha256Csp(text) {
  return `'sha256-${crypto.createHash('sha256').update(text, 'utf8').digest('base64')}'`;
}

function extractInlineTags(html, tag) {
  const re = new RegExp(`<${tag}(?![^>]*\\bsrc=)[^>]*>([\\s\\S]*?)<\\/${tag}>`, 'gi');
  const out = [];
  let m;
  while ((m = re.exec(html)) !== null) out.push(m[1]);
  return out;
}

function makeStubDom() {
  const noop = () => {};
  const makeEl = (id = '') => ({
    id,
    value: '',
    textContent: '',
    innerHTML: '',
    style: {},
    dataset: {},
    disabled: false,
    classList: { add: noop, remove: noop, toggle: noop, contains: () => false },
    addEventListener: noop,
    removeEventListener: noop,
    setAttribute: noop,
    getAttribute: () => null,
    appendChild: noop,
    replaceChildren: noop,
    remove: noop,
    insertAdjacentHTML: noop,
    focus: noop,
    select: noop,
    querySelector: () => makeEl(),
    querySelectorAll: () => [],
  });
  const elements = new Map();
  const getById = (id) => {
    if (!elements.has(id)) elements.set(id, makeEl(id));
    return elements.get(id);
  };
  const doc = {
    documentElement: makeEl('html'),
    body: makeEl('body'),
    head: makeEl('head'),
    getElementById: getById,
    querySelector: () => makeEl(),
    querySelectorAll: () => [],
    createElement: (tag) => makeEl(tag),
    createTextNode: (t) => ({ textContent: String(t) }),
    createDocumentFragment: () => makeEl("frag"),
    addEventListener: noop,
    cookie: '',
    title: '',
  };
  const storage = { getItem: () => null, setItem: noop, removeItem: noop, clear: noop };
  const loc = {
    href: 'https://bodock.753210.xyz/',
    origin: 'https://bodock.753210.xyz',
    hostname: 'bodock.753210.xyz',
    pathname: '/',
    search: '',
    hash: '',
    assign: noop,
    replace: noop,
  };
  const firebaseStub = {
    apps: [],
    initializeApp: () => ({}),
    auth: Object.assign(
      () => ({
        onAuthStateChanged: noop,
        signInWithPopup: async () => ({ user: null, credential: null }),
        signOut: async () => {},
      }),
      {
        GoogleAuthProvider: class {
          addScope() {}
          setCustomParameters() {}
        },
      }
    ),
    database: () => ({ ref: () => ({ on: noop, once: async () => ({ val: () => null }), set: async () => {} }) }),
    firestore: () => ({ collection: () => ({ doc: () => ({ get: async () => ({ exists: false }) }) }) }),
  };
  const ctx = {
    window: null,
    self: null,
    document: doc,
    location: loc,
    navigator: { userAgent: 'Mozilla/5.0', clipboard: { writeText: async () => {} }, serviceWorker: null },
    localStorage: storage,
    sessionStorage: storage,
    URLSearchParams,
    URL,
    console,
    setTimeout: () => 0,
    clearTimeout: noop,
    setInterval: () => 0,
    clearInterval: noop,
    fetch: async () => ({ ok: true, status: 200, json: async () => ({}), text: async () => '' }),
    alert: noop,
    confirm: () => false,
    firebase: firebaseStub,
    addEventListener: noop,
    removeEventListener: noop,
    postMessage: noop,
    open: () => null,
    close: noop,
    opener: null,
    parent: null,
    top: null,
    history: { replaceState: noop, pushState: noop },
  };
  ctx.window = ctx;
  ctx.self = ctx;
  ctx.parent = ctx;
  ctx.top = ctx;
  return { ctx, getById };
}

test('BDK-R35-01 & BDK-R35-12: hosting/boteach & apps/bodock_teacher_web removed; all remaining hosting HTML inline scripts parse & boot cleanly without ReferenceError', () => {
  assert.equal(fs.existsSync(path.join(REPO_ROOT, 'hosting/boteach')), false, 'hosting/boteach must be removed');
  assert.equal(fs.existsSync(path.join(REPO_ROOT, 'apps/bodock_teacher_web')), false, 'apps/bodock_teacher_web must be removed');
  assert.equal(fs.existsSync(path.join(REPO_ROOT, 'apps/boteach')), false, 'apps/boteach must be removed');

  const htmlTargets = [
    'hosting/bodock/index.html',
    'hosting/codock/index.html',
    'hosting/bodock-login/index.html',
    'hosting/bodock-login/sso.html',
    'hosting/bdm/index.html',
    'hosting/bdo/index.html',
    'hosting/bodock-shell/index.html',
    'hosting/clouddock/connect/index.html',
  ];

  for (const rel of htmlTargets) {
    const html = fs.readFileSync(path.join(REPO_ROOT, rel), 'utf8');
    const scripts = extractInlineTags(html, 'script');
    const { ctx } = makeStubDom();
    vm.createContext(ctx);
    for (let i = 0; i < scripts.length; i++) {
      assert.doesNotThrow(
        () => vm.runInContext(scripts[i], ctx, { filename: `${rel}#script${i}` }),
        `${rel} inline script #${i} must boot without ReferenceError/SyntaxError`,
      );
    }
  }
});

test('BDK-R35-10: Google OAuth login/signup is strictly popup-only (zero signInWithRedirect / getRedirectResult) and preserves form inputs on popup block', async () => {
  const loginHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock-login/index.html'), 'utf8');
  const connectHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/clouddock/connect/index.html'), 'utf8');
  const webPlatform = fs.readFileSync(
    path.join(REPO_ROOT, 'packages/bodock_kernel/lib/src/runtime/bodock_web_platform_web.dart'),
    'utf8',
  );

  for (const [name, content] of [
    ['hosting/bodock-login/index.html', loginHtml],
    ['hosting/clouddock/connect/index.html', connectHtml],
  ]) {
    assert.ok(!content.includes('signInWithRedirect'), `${name} must not call signInWithRedirect`);
    assert.ok(!content.includes('getRedirectResult'), `${name} must not call getRedirectResult`);
    assert.ok(content.includes('signInWithPopup'), `${name} must use signInWithPopup`);
  }
  assert.ok(webPlatform.includes('bool usePopup = true'), 'bodock_web_platform_web.dart must default usePopup to true');
  assert.ok(!webPlatform.includes('window.location.assign(loginUrl)'), 'bodock_web_platform_web.dart must not redirect away on popup block');

  // Runtime stub test: popup blocked keeps DOM signup inputs intact and displays guidance
  const { ctx, getById } = makeStubDom();
  let popupCalls = 0;
  ctx.firebase.auth = Object.assign(
    () => ({
      onAuthStateChanged: () => {},
      signInWithPopup: async () => {
        popupCalls += 1;
        const err = new Error('Popup blocked');
        err.code = 'auth/popup-blocked';
        throw err;
      },
    }),
    {
      GoogleAuthProvider: class {
        addScope() {}
        setCustomParameters() {}
      },
    }
  );
  vm.createContext(ctx);
  for (const sc of extractInlineTags(loginHtml, 'script')) {
    vm.runInContext(sc, ctx);
  }
  getById('signupName').value = '홍길동 선생님';
  getById('signupSchool').value = '보독고등학교';
  await ctx.runGoogleOAuthPopup({ isSignup: true, name: '홍길동 선생님' });
  assert.equal(popupCalls, 1, 'signInWithPopup must be invoked');
  assert.equal(getById('signupName').value, '홍길동 선생님', 'DOM input must be preserved on popup block');
  assert.equal(getById('signupSchool').value, '보독고등학교', 'DOM school input must be preserved on popup block');
  assert.ok(getById('status').textContent.includes('팝업'), 'Status must instruct user to allow popups');
});

test('BDK-R35-11 & BDK-R35-12 & BDK-R35-13: Bodock/Codock landing pages include Download sections, remove 교사 웹 콘솔, and unify display name to Bodock', () => {
  const bodockHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock/index.html'), 'utf8');
  const codockHtml = fs.readFileSync(path.join(REPO_ROOT, 'hosting/codock/index.html'), 'utf8');

  assert.ok(!bodockHtml.includes('교사 웹 콘솔'), 'hosting/bodock/index.html must not link to removed 교사 웹 콘솔');
  assert.ok(!bodockHtml.includes('teach.753210.xyz'), 'hosting/bodock/index.html must not link to teach.753210.xyz');
  assert.ok(bodockHtml.includes('통합 Flutter 앱(Bodock)'), 'hosting/bodock/index.html must unify display name to Bodock');
  assert.ok(bodockHtml.includes('id="downloads"'), 'hosting/bodock/index.html must include #downloads section');
  assert.ok(bodockHtml.includes('BoDock-Install.exe'), 'Bodock downloads must include Windows installer');
  assert.ok(bodockHtml.includes('bodock-launcher-android.apk'), 'Bodock downloads must include Android APK');
  assert.ok(bodockHtml.includes('bodock-standalone-web.zip'), 'Bodock downloads must include standalone web ZIP');
  assert.ok(bodockHtml.includes('bodock-launcher-macos.zip'), 'Bodock downloads must include macOS ZIP');

  assert.ok(codockHtml.includes('id="downloads"'), 'hosting/codock/index.html must include #downloads section');
  assert.ok(codockHtml.includes('https://github.com/hiJiwho/Codock/releases/latest'), 'Codock downloads must link to Codock releases');
  const codockHdr = fs.readFileSync(path.join(REPO_ROOT, 'hosting/codock/_headers'), 'utf8');
  for (const sc of extractInlineTags(codockHtml, 'script')) {
    assert.ok(codockHdr.includes(sha256Csp(sc)), 'hosting/codock/_headers must match inline script SHA-256');
  }
});

test('BDK-R35-16 (J & K): Registry preserves 38-module store mirror (incl. pending oobe) and keeps optional tools in 2nd-party', () => {
  const regMain = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock/registry.json'), 'utf8'));
  const regStore = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'hosting/bodock/store/registry.json'), 'utf8'));
  assert.deepEqual(regMain, regStore, 'hosting/bodock/registry.json and store/registry.json must match');

  assert.equal(regMain.modules.length, 38, 'Store mirror registry must contain all 38 confirmed modules');
  const byId = new Map(regMain.modules.map((m) => [m.id, m]));
  assert.equal(byId.size, 38, 'All 38 registry module IDs must be unique');
  for (const officialId of ['class-routine-timer', 'drive-manager', 'files', 'pdf-pen', 'pomodoro-timer', 'timer-web']) {
    assert.equal(byId.has(officialId), true, `Official store module ${officialId} must be preserved in registry mirror`);
  }
  assert.equal(byId.get('oobe')?.pending, true, 'oobe module must remain pending=true');
  assert.equal(byId.get('oobe')?.url, '', 'oobe module url must remain empty string');
  for (const secondId of ['noise', 'calculator', 'random', 'search', 'video']) {
    assert.equal(byId.get(secondId)?.tier, 'second', `Optional module ${secondId} must be tier=second`);
  }
  for (const coreFirst of ['clock', 'meal', 'memo', 'cloud', 'pendock', 'assessment', 'calendar', 'class-msg']) {
    assert.equal(byId.get(coreFirst)?.tier, 'first', `Core classroom module ${coreFirst} must remain tier=first`);
  }
});
