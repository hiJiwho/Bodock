import test from 'node:test';
import assert from 'node:assert/strict';
import worker, {
  extractModuleIdFromHost,
  routeModuleRequest,
} from './worker.js';

test('basic is treated as a reserved label when it is the leading host label', () => {
  const parsed = extractModuleIdFromHost('basic.all.mod.bodock.753210.xyz');
  assert.equal(parsed.id, '');
  assert.equal(parsed.isSysHost, false);
  assert.equal(parsed.isDeprecatedHost, false);

  const res = routeModuleRequest('https://basic.all.mod.bodock.753210.xyz/');
  assert.equal(res.status, 302);
  assert.equal(res.headers.get('location'), 'https://fast.bodock.753210.xyz/');
});

test('neis.basic.all.mod.bodock.753210.xyz returns HTTP 410 deprecated system host', async () => {
  const res = await worker.fetch(
    new Request('https://neis.basic.all.mod.bodock.753210.xyz/')
  );
  assert.equal(res.status, 410);
  const body = await res.json();
  assert.equal(body.ok, false);
  assert.equal(body.code, 'DEPRECATED_SYSTEM_HOST');
  assert.equal(body.module, 'neis');
});

test('non-system module under .basic.all.mod.bodock.753210.xyz still redirects to fast app', () => {
  const res = routeModuleRequest(
    'https://timetable.basic.all.mod.bodock.753210.xyz/?grade=1&class=1&tag=a&tag=b'
  );
  assert.equal(res.status, 302);
  assert.equal(
    res.headers.get('location'),
    'https://fast.bodock.753210.xyz/?module=timetable&grade=1&class=1&tag=a&tag=b'
  );
});

test('oobe.sys.mod and storage/store system modules return HTTP 410', async () => {
  for (const u of [
    'https://oobe.sys.mod.bodock.753210.xyz/',
    'https://storage.sys.mod.bodock.753210.xyz/',
    'https://store.first.mod.bodock.753210.xyz/',
  ]) {
    const res = routeModuleRequest(u);
    assert.equal(res.status, 410, `expected 410 for ${u}`);
    const body = await res.json();
    assert.equal(body.ok, false);
  }
});

test('meal and msgdock direct links redirect to standalone HTML web modules preserving query params', () => {
  const mealRes = routeModuleRequest(
    'https://mealcall.first.mod.bodock.753210.xyz/?school=7081508&grade=1'
  );
  assert.equal(mealRes.status, 302);
  assert.equal(
    mealRes.headers.get('location'),
    'https://bodock.753210.xyz/web-modules/meal/?school=7081508&grade=1'
  );

  const msgRes = routeModuleRequest(
    'https://msgdock.first.mod.bodock.753210.xyz/?school=7081508'
  );
  assert.equal(msgRes.status, 302);
  assert.equal(
    msgRes.headers.get('location'),
    'https://bodock.753210.xyz/web-modules/msgdock/?school=7081508'
  );
});

test('general module redirect preserves pathname, extra query params, and hash', () => {
  const res = routeModuleRequest(
    'https://clock.first.mod.bodock.753210.xyz/timer?preset=5#top'
  );
  assert.equal(res.status, 302);
  assert.equal(
    res.headers.get('location'),
    'https://fast.bodock.753210.xyz/timer?module=clock&preset=5#top'
  );
});
