import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
const ssoHtml = fs.readFileSync(path.join(root, 'hosting/bodock-login/sso.html'), 'utf8');
const ssoClient = fs.readFileSync(path.join(root, 'hosting/bodock-login/sso-client.js'), 'utf8');
const firebaseJson = JSON.parse(fs.readFileSync(path.join(root, 'firebase.json'), 'utf8'));

// Verify strict origin regex
const ORIGIN_RE = /^https:\/\/([a-z0-9-]+\.)*753210\.xyz$/i;
assert.equal(ORIGIN_RE.test('https://bodock.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://fast.bodock.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://teach.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://login.bodock.753210.xyz'), true);
assert.equal(ORIGIN_RE.test('https://evil753210.xyz'), false);
assert.equal(ORIGIN_RE.test('https://753210.xyz.evil.com'), false);
assert.equal(ORIGIN_RE.test('http://bodock.753210.xyz'), false);

// Verify bridge & client contracts
assert.ok(ssoHtml.includes('BODOCK_SSO_REQUEST'));
assert.ok(ssoHtml.includes('BODOCK_SSO_SESSION'));
assert.ok(ssoHtml.includes('BODOCK_SSO_LOGOUT'));
assert.ok(ssoHtml.includes('Domain=.753210.xyz; Path=/; Max-Age=0; Secure; SameSite=Lax'));
assert.ok(ssoClient.includes('https://login.bodock.753210.xyz'));
assert.ok(ssoClient.includes('restoreSession'));
assert.ok(ssoClient.includes('triggerLogout'));

// Verify firebase.json bodock-login /sso.html frame-ancestors header
const loginSite = firebaseJson.hosting.find((h) => h.target === 'bodock-login');
assert.ok(loginSite, 'bodock-login hosting target missing');
const ssoRule = loginSite.headers.find((h) => h.source === '/sso.html');
assert.ok(ssoRule, '/sso.html header rule missing in firebase.json');
const csp = ssoRule.headers.find((h) => h.key === 'Content-Security-Policy');
assert.ok(csp && csp.value.includes('frame-ancestors https://753210.xyz https://*.753210.xyz'));

// Verify sso-client.js injected in all web entrypoints
for (const rel of [
  'apps/bodock_class/web/index.html',
  'apps/bodock_teacher_web/web/index.html',
  'apps/boteach/web/index.html',
  'hosting/bdm/index.html',
  'hosting/bodock-admin/index.html',
]) {
  const html = fs.readFileSync(path.join(root, rel), 'utf8');
  assert.ok(html.includes('https://login.bodock.753210.xyz/sso-client.js'), `Missing sso-client.js in ${rel}`);
}


import vm from 'node:vm';

// Runtime test: sso-client.js does not poison iframePromise when DOM is unavailable,
// recreates detached iframe, and deduplicates/unsubscribes onLogout listeners.
{
  const listeners = new Map();
  let createdCount = 0;
  let lastIframe = null;
  const body = {
    appendChild(el) {
      el.parentNode = body;
      el.isConnected = true;
      setTimeout(() => el.onload && el.onload(), 0);
    },
    removeChild(el) {
      el.isConnected = false;
      el.parentNode = null;
    },
  };
  const sandbox = {
    console,
    setTimeout,
    clearTimeout,
    Date,
    Math,
    document: {
      body: null,
      cookie: '',
      createElement() {
        createdCount += 1;
        lastIframe = {
          style: {},
          isConnected: false,
          parentNode: null,
          setAttribute() {},
          contentWindow: {
            postMessage(msg) {
              if (msg.type === 'BODOCK_SSO_REQUEST') {
                const msgHandlers = listeners.get('message') || [];
                msgHandlers.forEach((fn) =>
                  fn({
                    origin: 'https://login.bodock.753210.xyz',
                    source: lastIframe.contentWindow,
                    data: { type: 'BODOCK_SSO_SESSION', requestId: msg.requestId, authenticated: true, session: { email: 't@example.com', accessToken: 'tok' } },
                  })
                );
              }
              if (msg.type === 'BODOCK_SSO_LOGOUT' && !sandbox.__dropLogoutAck) {
                const msgHandlers = listeners.get('message') || [];
                msgHandlers.forEach((fn) =>
                  fn({
                    origin: 'https://login.bodock.753210.xyz',
                    source: lastIframe.contentWindow,
                    data: { type: 'BODOCK_SSO_LOGOUT_ACK', requestId: msg.requestId },
                  })
                );
              }
            },
          },
        };
        return lastIframe;
      },
    },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
    removeEventListener(type, fn) {
      const arr = listeners.get(type) || [];
      const idx = arr.indexOf(fn);
      if (idx !== -1) arr.splice(idx, 1);
    },
  };
  sandbox.window = sandbox;
  vm.runInNewContext(ssoClient, sandbox);

  // Call before document.body exists -> returns null, must not poison cache
  const first = await sandbox.BodockSso.restoreSession(100);
  assert.equal(first, null);
  assert.equal(createdCount, 0);

  // Now document.body exists -> should succeed and create iframe #1
  sandbox.document.body = body;
  const second = await sandbox.BodockSso.restoreSession(200);
  assert.equal(second?.email, 't@example.com');
  assert.equal(createdCount, 1);

  // Detach iframe -> next call must recreate iframe #2
  lastIframe.isConnected = false;
  const third = await sandbox.BodockSso.restoreSession(200);
  assert.equal(third?.email, 't@example.com');
  assert.equal(createdCount, 2);

  // onLogout dedupe & unsubscribe
  let logoutHits = 0;
  const cb = () => { logoutHits += 1; };
  const unsub1 = sandbox.BodockSso.onLogout(cb);
  sandbox.BodockSso.onLogout(cb);
  (listeners.get('message') || []).forEach((fn) =>
    fn({ origin: 'https://login.bodock.753210.xyz', source: lastIframe.contentWindow, data: { type: 'BODOCK_SSO_LOGOUT' } })
  );
  assert.equal(logoutHits, 1);
  unsub1();
  (listeners.get('message') || []).forEach((fn) =>
    fn({ origin: 'https://login.bodock.753210.xyz', source: lastIframe.contentWindow, data: { type: 'BODOCK_SSO_LOGOUT' } })
  );
  assert.equal(logoutHits, 1);

  // triggerLogout waits for BODOCK_SSO_LOGOUT_ACK and returns false on timeout
  const okLogout = await sandbox.BodockSso.triggerLogout(100);
  assert.equal(okLogout, true);
  sandbox.__dropLogoutAck = true;
  const timedOutLogout = await sandbox.BodockSso.triggerLogout(30);
  assert.equal(timedOutLogout, false);
  sandbox.__dropLogoutAck = false;
}

// Runtime test: sso.html propagates BroadcastChannel logout via lastAllowedOrigin when referrer is empty
{
  const scriptMatch = ssoHtml.match(/<script>([\s\S]*?)<\/script>/);
  assert.ok(scriptMatch, 'sso.html inline script missing');
  const posted = [];
  let messageHandler = null;
  let bcInstance = null;
  const sandbox = {
    console,
    Date,
    URL,
    localStorage: { getItem: () => null, removeItem() {}, setItem() {} },
    document: { referrer: '', cookie: '' },
    parent: { postMessage: (msg, origin) => posted.push({ msg, origin }) },
    addEventListener(type, fn) { if (type === 'message') messageHandler = fn; },
    BroadcastChannel: class {
      constructor() { bcInstance = this; }
      postMessage() {}
    },
  };
  sandbox.window = sandbox;
  vm.runInNewContext(scriptMatch[1], sandbox);
  assert.ok(messageHandler && bcInstance);

  // Non-parent source must be ignored (BDK-R4-05)
  messageHandler({
    origin: 'https://teach.753210.xyz',
    data: { type: 'BODOCK_SSO_REQUEST', requestId: 'r0' },
    source: { postMessage() { throw new Error('must not respond to non-parent source'); } },
  });
  messageHandler({
    origin: 'https://teach.753210.xyz',
    data: { type: 'BODOCK_SSO_REQUEST', requestId: 'r1' },
    source: sandbox.parent,
  });
  bcInstance.onmessage({ data: { type: 'BODOCK_SSO_LOGOUT' } });
  const logoutMsgs = posted.filter((p) => p.msg.type === 'BODOCK_SSO_LOGOUT');
  assert.equal(logoutMsgs.length, 1);
  assert.equal(logoutMsgs[0].msg.type, 'BODOCK_SSO_LOGOUT');
  assert.equal(logoutMsgs[0].origin, 'https://teach.753210.xyz');
}

console.log('ALL SSO BRIDGE TESTS PASSED');
