import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';

const root = process.cwd();
const bodockHtml = fs.readFileSync(path.join(root, 'hosting/bodock/index.html'), 'utf8');
const codockHtml = fs.readFileSync(path.join(root, 'hosting/codock/index.html'), 'utf8');

for (const [name, html] of [['bodock', bodockHtml], ['codock', codockHtml]]) {
  assert.ok(html.includes('<!DOCTYPE html>') || html.includes('<!doctype html>'), `${name}: missing DOCTYPE`);
  assert.ok(!/\b(?!jamo\.)[a-z0-9-]+\.web\.app\b/i.test(html), `${name}: must not reference legacy *.web.app`);
  assert.ok(!html.includes('workers.dev'), `${name}: must not reference legacy workers.dev`);
  assert.ok(html.includes('753210.xyz'), `${name}: must reference canonical 753210.xyz`);
}

assert.ok(bodockHtml.includes('Bodock') || bodockHtml.includes('Bo-dock'), 'bodock landing must mention Bodock');
assert.ok(codockHtml.includes('Codock'), 'codock landing must mention Codock');

// --- Fix 1: apps/bodock_class/web/index.html ROUTES redirect guard & .firebaserc deduplication ---
const classIndexHtml = fs.readFileSync(path.join(root, 'apps/bodock_class/web/index.html'), 'utf8');
const headMatch = classIndexHtml.match(/<head>([\s\S]*?)<\/head>/i);
assert.ok(headMatch, 'apps/bodock_class/web/index.html must contain <head>');
const headHtml = headMatch[1];

const requiredRouteHosts = [
  'teacher.login.bodock.753210.xyz',
  'student.login.bodock.753210.xyz',
  'teacher.mod.bodock.753210.xyz',
  'student.mod.bodock.753210.xyz',
  'class.mod.bodock.753210.xyz',
  'all.mod.bodock.753210.xyz',
  'class.fast.bodock.753210.xyz',
  'teacher.fast.bodock.753210.xyz',
];

for (const host of requiredRouteHosts) {
  assert.ok(headHtml.includes(`'${host}'`), `apps/bodock_class/web/index.html <head> missing ROUTES host: ${host}`);
}

const guardScriptMatch = headHtml.match(/<script>([\s\S]*?ROUTES[\s\S]*?)<\/script>/);
assert.ok(guardScriptMatch, 'apps/bodock_class/web/index.html <head> must contain inline ROUTES redirect script');
const guardScript = guardScriptMatch[1];

function runRouteGuard(rawUrl) {
  const parsed = new URL(rawUrl);
  let replacedWith = null;
  const sandbox = {
    URL,
    URLSearchParams,
    location: {
      origin: parsed.origin,
      hostname: parsed.hostname,
      pathname: parsed.pathname,
      search: parsed.search,
      hash: parsed.hash,
      replace(target) {
        replacedWith = target;
      },
    },
    window: {},
  };
  sandbox.window.location = sandbox.location;
  vm.runInNewContext(guardScript, sandbox);
  return replacedWith;
}

// Verify all 8 subdomain mappings & defaultRole / pathPrefix / ?role preservation
assert.equal(
  runRouteGuard('https://teacher.login.bodock.753210.xyz/'),
  'https://login.bodock.753210.xyz/?role=teacher',
);
assert.equal(
  runRouteGuard('https://student.login.bodock.753210.xyz/'),
  'https://login.bodock.753210.xyz/?role=student',
);
assert.equal(
  runRouteGuard('https://teacher.mod.bodock.753210.xyz/clock'),
  'https://bdm.753210.xyz/mod/clock?role=teacher',
);
assert.equal(
  runRouteGuard('https://student.mod.bodock.753210.xyz/'),
  'https://bdm.753210.xyz/?role=student',
);
assert.equal(
  runRouteGuard('https://class.mod.bodock.753210.xyz/'),
  'https://bdm.753210.xyz/?role=class',
);
assert.equal(
  runRouteGuard('https://all.mod.bodock.753210.xyz/store-item'),
  'https://bdm.753210.xyz/mod/store-item',
);
assert.equal(
  runRouteGuard('https://class.fast.bodock.753210.xyz/'),
  'https://fast.bodock.753210.xyz/?role=class',
);
assert.equal(
  runRouteGuard('https://teacher.fast.bodock.753210.xyz/'),
  'https://teach.753210.xyz/?role=teacher',
);
// Existing ?role query parameter must be preserved
assert.equal(
  runRouteGuard('https://teacher.fast.bodock.753210.xyz/?role=class&foo=1#top'),
  'https://teach.753210.xyz/?role=class&foo=1#top',
);
// Primary app hosts must NOT redirect
assert.equal(runRouteGuard('https://fast.bodock.753210.xyz/'), null);
assert.equal(runRouteGuard('https://teach.753210.xyz/'), null);
assert.equal(runRouteGuard('https://bodock-teacher.web.app/'), null);
assert.equal(runRouteGuard('http://localhost:8080/'), null);

// Verify .firebaserc has no duplicate site targets per project and no bodock-shell target
const firebaserc = JSON.parse(fs.readFileSync(path.join(root, '.firebaserc'), 'utf8'));
for (const [projectName, projectCfg] of Object.entries(firebaserc.targets || {})) {
  const hostingTargets = projectCfg.hosting || {};
  assert.ok(!Object.prototype.hasOwnProperty.call(hostingTargets, 'bodock-shell'),
    `.firebaserc (${projectName}) must not contain duplicate bodock-shell target`);
  const seenSites = new Map();
  for (const [targetName, sites] of Object.entries(hostingTargets)) {
    for (const site of sites) {
      assert.ok(
        !seenSites.has(site),
        `.firebaserc (${projectName}) maps duplicate site '${site}' across targets '${seenSites.get(site)}' and '${targetName}'`,
      );
      seenSites.set(site, targetName);
    }
  }
}

// Verify firebase.json has no bodock-shell target and bodock-teacher points to apps/bodock_class/build/web
const firebaseJson = JSON.parse(fs.readFileSync(path.join(root, 'firebase.json'), 'utf8'));
assert.ok(
  !firebaseJson.hosting.some((h) => h.target === 'bodock-shell'),
  'firebase.json must not contain bodock-shell target',
);
const teacherHosting = firebaseJson.hosting.find((h) => h.target === 'bodock-teacher');
assert.ok(teacherHosting, 'firebase.json must contain bodock-teacher target');
assert.equal(teacherHosting.public, 'apps/bodock_class/build/web');

// Verify web workflows do not deploy hosting:bodock-shell
const deployWebYml = fs.readFileSync(path.join(root, '.github/workflows/deploy-web.yml'), 'utf8');
const ciBodockWebYml = fs.readFileSync(path.join(root, '.github/workflows/ci-bodock-web.yml'), 'utf8');
const cdBodockHostingYml = fs.readFileSync(path.join(root, '.github/workflows/cd-bodock-hosting.yml'), 'utf8');
for (const [name, yml] of [['deploy-web.yml', deployWebYml], ['ci-bodock-web.yml', ciBodockWebYml], ['cd-bodock-hosting.yml', cdBodockHostingYml]]) {
  assert.ok(!yml.includes('hosting:bodock-shell'), `${name} must not deploy hosting:bodock-shell`);
}

// --- Fix 4: bodock-login dead 404 origin removal & boteach/clouddock responsive CSS ---
const loginHtml = fs.readFileSync(path.join(root, 'hosting/bodock-login/index.html'), 'utf8');
assert.ok(!loginHtml.includes('bodock-login-os.web.app'), 'hosting/bodock-login/index.html must not reference dead bodock-login-os.web.app');

// hosting/boteach removed in R35 (BDK-R35-12)

const clouddockHtml = fs.readFileSync(path.join(root, 'hosting/clouddock/index.html'), 'utf8');
const ctaBtnMatch = clouddockHtml.match(/\.cta-btn\s*\{([^}]*)\}/);
assert.ok(ctaBtnMatch, 'hosting/clouddock/index.html must define .cta-btn');
assert.ok(ctaBtnMatch[1].includes('flex-wrap: wrap;'), 'hosting/clouddock/index.html .cta-btn must include flex-wrap: wrap;');
assert.ok(ctaBtnMatch[1].includes('gap: 8px;'), 'hosting/clouddock/index.html .cta-btn must include gap: 8px;');
assert.ok(ctaBtnMatch[1].includes('justify-content: center;'), 'hosting/clouddock/index.html .cta-btn must include justify-content: center;');

// --- /brand/** CORS headers for fast.bodock.753210.xyz -> bodock.753210.xyz/brand/identity.json ---
// The landing site (bodock.753210.xyz) is hosted in the `bodock` project as site
// `bodock-landing-753210` (target name == site id), never in the legacy project.
const BODOCK_LANDING_TARGET = 'bodock-landing-753210';
const bodockHosting = firebaseJson.hosting.find((h) => h.target === BODOCK_LANDING_TARGET);
assert.ok(bodockHosting, `firebase.json must contain ${BODOCK_LANDING_TARGET} target`);
assert.equal(bodockHosting.public, 'hosting/bodock');
assert.equal(
  bodockHosting.rewrites,
  undefined,
  `${BODOCK_LANDING_TARGET} target must not declare function rewrites: the functions (bdmCloud, comcigan, cloudAuth) do not exist in the bodock project and Hosting API rejects unresolved function rewrites`,
);
const brandHeaderRule = bodockHosting.headers.find((r) => r.source === '/brand/**');
assert.ok(brandHeaderRule, `firebase.json ${BODOCK_LANDING_TARGET} target must include /brand/** header rule`);
const brandHeaderMap = Object.fromEntries(brandHeaderRule.headers.map((h) => [h.key, h.value]));
assert.equal(brandHeaderMap['Access-Control-Allow-Origin'], '*');
assert.equal(brandHeaderMap['Cache-Control'], 'public, max-age=3600');

const bodockHeadersFile = fs.readFileSync(path.join(root, 'hosting/bodock/_headers'), 'utf8');
assert.ok(bodockHeadersFile.includes('/brand/*'), 'hosting/bodock/_headers must include /brand/* block');
assert.match(bodockHeadersFile, /\/brand\/\*[\s\S]*?Access-Control-Allow-Origin:\s*\*/);
assert.match(bodockHeadersFile, /\/brand\/\*[\s\S]*?Cache-Control:\s*public,\s*max-age=3600/);


// --- PR: Remove legacy bodock project hosting targets from .firebaserc & deploy-web.yml ---
const bodockProjectTargets = firebaserc.targets?.bodock?.hosting || {};
assert.deepEqual(
  Object.keys(bodockProjectTargets).sort(),
  ['bdmmod', 'bdmsys', 'bodock-by-jiwho', 'bodock-landing-753210', 'install'],
  '.firebaserc targets.bodock.hosting must keep only bdmsys, bdmmod, bodock-by-jiwho, bodock-landing-753210, and install',
);
assert.deepEqual(
  bodockProjectTargets['bodock-landing-753210'],
  ['bodock-landing-753210'],
  '.firebaserc targets.bodock.hosting.bodock-landing-753210 must map to ["bodock-landing-753210"]',
);
assert.deepEqual(
  bodockProjectTargets.install,
  ['bodock-install'],
  '.firebaserc targets.bodock.hosting.install must map to ["bodock-install"]',
);
for (const removedTarget of ['bodock', 'bdo', 'codock', 'codock-edit', 'bodock-login']) {
  assert.ok(
    !Object.prototype.hasOwnProperty.call(bodockProjectTargets, removedTarget),
    `.firebaserc targets.bodock.hosting must not contain removed target '${removedTarget}'`,
  );
}
const stripYamlComments = (src) => src.split(/\r?\n/).filter((l) => !/^\s*#/.test(l)).join('\n');
assert.ok(
  !stripYamlComments(deployWebYml).includes('firebase-tools') &&
    !stripYamlComments(ciBodockWebYml).includes('firebase-tools'),
  'retired deploy-web.yml and ci-bodock-web.yml must not run live firebase-tools deploys',
);
for (const keptTarget of ['bodock-landing-753210', 'bdo', 'codock', 'codock-edit', 'bodock-login', 'bdmsys', 'bdmmod', 'bodock-by-jiwho']) {
  assert.ok(
    firebaseJson.hosting.some((h) => h.target === keptTarget),
    `firebase.json must keep hosting block for '${keptTarget}'`,
  );
}

// --- PR: Wire hosting/install Firebase Hosting target & .firebaserc.example ---
const installHosting = firebaseJson.hosting.find((h) => h.target === 'install');
assert.ok(installHosting, 'firebase.json must contain install target');
assert.equal(installHosting.public, 'hosting/install');
assert.equal(installHosting.cleanUrls, false);
assert.equal(installHosting.rewrites, undefined, 'firebase.json install target must not have rewrites');
assert.equal(installHosting.redirects, undefined, 'firebase.json install target must not have redirects');
assert.ok(Array.isArray(installHosting.headers) && installHosting.headers.length > 0, 'install target must define headers');

const installPs1Rule = installHosting.headers.find((r) => r.source === '/install.ps1');
assert.ok(installPs1Rule, 'install target headers must include /install.ps1');
const installPs1Headers = Object.fromEntries(installPs1Rule.headers.map((h) => [h.key, h.value]));
assert.ok(
  (installPs1Headers['Content-Type'] || '').includes('text/plain'),
  'install target /install.ps1 Content-Type must include text/plain',
);

const appsJsonRule = installHosting.headers.find((r) => r.source === '/apps.json');
assert.ok(appsJsonRule, 'install target headers must include /apps.json');
const appsJsonHeaders = Object.fromEntries(appsJsonRule.headers.map((h) => [h.key, h.value]));
assert.ok(
  (appsJsonHeaders['Content-Type'] || '').includes('application/json'),
  'install target /apps.json Content-Type must include application/json',
);

const rootInstallRule = installHosting.headers.find((r) => r.source === '/');
assert.ok(rootInstallRule, 'install target headers must include /');
const rootInstallHeaders = Object.fromEntries(rootInstallRule.headers.map((h) => [h.key, h.value]));
assert.ok(
  typeof rootInstallHeaders['Content-Security-Policy'] === 'string' &&
    rootInstallHeaders['Content-Security-Policy'].includes("default-src 'self'"),
  'install target / must include Content-Security-Policy',
);

const firebasercExample = JSON.parse(fs.readFileSync(path.join(root, '.firebaserc.example'), 'utf8'));
assert.deepEqual(
  firebasercExample.targets?.bodock?.hosting?.install,
  ['bodock-install'],
  '.firebaserc.example must include targets.bodock.hosting.install = ["bodock-install"]',
);

// Verify existing landing and bdm hosting targets are unaffected
assert.equal(bodockHosting.public, 'hosting/bodock');
const bdmHosting = firebaseJson.hosting.find((h) => h.target === 'bdm');
assert.ok(bdmHosting, 'firebase.json must contain bdm target');
assert.equal(bdmHosting.public, 'hosting/bdm');

console.log('ALL LANDING PAGE & HOSTING REGRESSION TESTS PASSED');
