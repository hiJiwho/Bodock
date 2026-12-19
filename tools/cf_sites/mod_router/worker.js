/**
 * Bo-dock Direct Module Link Router (*.mod.bodock.753210.xyz / *.first.mod.bodock.753210.xyz)
 *
 * Routing contract (Track 1 / Track 2):
 * - Meal / MealCall direct links -> standalone HTML web version (no Flutter boot)
 * - MsgDock direct links         -> standalone HTML web version (no Flutter boot)
 * - System modules (*.sys.mod.*) & deprecated system hosts (neis.basic.all.mod.*)
 *                                -> HTTP 410 JSON API-only notice (pure Dart / API only)
 * - General modules              -> 302 redirect to https://fast.bodock.753210.xyz/?module=<id>
 */

export const MEAL_IDS = new Set([
  'meal',
  'eat',
  'eatdock',
  'meal-call',
  'mealcall',
  'eat-call',
  'eatcall',
  'mealcalldock',
]);

export const MSG_IDS = new Set([
  'class-msg',
  'msgdock',
  'msg',
]);

export const SYSTEM_IDS = new Set([
  'oobe',
  'auth',
  'class-messaging',
  'cloud-core',
  'files-core',
  'neis',
  'office-overlay',
  'pdf-viewer',
  'pen-tools',
  'scheduler',
  'school',
  'storage',
  'store',
  'tbp-viewer',
  'webview',
  'rtdb',
  'drive',
]);

export const RESERVED_LABELS = new Set([
  'sys',
  'first',
  'all',
  'class',
  'teacher',
  'student',
  'basic',
]);

export const DEPRECATED_SYSTEM_HOSTS = new Set([
  'neis.basic.all.mod.bodock.753210.xyz',
]);

export function normalizeModuleId(raw) {
  return String(raw || '')
    .trim()
    .toLowerCase()
    .replace(/^(mod-|sys-|first-)/, '')
    .replace(/-(teacher|student|class)$/, '');
}

export function extractModuleIdFromHost(hostname) {
  const host = String(hostname || '').toLowerCase();
  const suffix = '.mod.bodock.753210.xyz';
  if (!host.endsWith(suffix)) {
    return { id: '', isSysHost: false, isDeprecatedHost: false };
  }
  const isDeprecatedHost = DEPRECATED_SYSTEM_HOSTS.has(host);
  const prefix = host.slice(0, -suffix.length); // e.g. "meal.first", "clock", "oobe.sys", "timetable.basic.all"
  const parts = prefix.split('.').filter(Boolean);
  if (parts.length === 0) {
    return { id: '', isSysHost: false, isDeprecatedHost };
  }
  const isSysHost = parts.includes('sys');
  const firstPart = parts[0];
  if (RESERVED_LABELS.has(firstPart)) {
    return { id: '', isSysHost, isDeprecatedHost };
  }
  return { id: normalizeModuleId(firstPart), isSysHost, isDeprecatedHost };
}

function buildRedirectTarget(baseUrl, incomingUrl, { moduleId = '' } = {}) {
  const target = new URL(baseUrl);
  if (incomingUrl.pathname && incomingUrl.pathname !== '/') {
    const basePath = target.pathname.replace(/\/$/, '');
    target.pathname = `${basePath}${incomingUrl.pathname}`;
  }
  if (moduleId) {
    target.searchParams.set('module', moduleId);
  }
  for (const [k, v] of incomingUrl.searchParams.entries()) {
    if (moduleId && k === 'module') continue;
    target.searchParams.append(k, v);
  }
  if (incomingUrl.hash) {
    target.hash = incomingUrl.hash;
  }
  return target.toString();
}

export function routeModuleRequest(rawUrl) {
  const url = rawUrl instanceof URL ? rawUrl : new URL(rawUrl);
  const { id: hostModId, isSysHost, isDeprecatedHost } =
    extractModuleIdFromHost(url.hostname);
  const queryModId = normalizeModuleId(url.searchParams.get('module') || '');
  const modId = hostModId || queryModId;

  if (isSysHost || isDeprecatedHost || SYSTEM_IDS.has(modId)) {
    return new Response(
      JSON.stringify({
        ok: false,
        code: isDeprecatedHost
          ? 'DEPRECATED_SYSTEM_HOST'
          : 'SYSTEM_MODULE_API_ONLY',
        module: modId || 'system',
        message:
          'Bo-dock system modules and OOBE run natively in Dart/Flutter APIs and do not serve external web/iframe pages.',
        docs: 'https://bodock.753210.xyz/',
      }),
      {
        status: 410,
        headers: {
          'Content-Type': 'application/json; charset=utf-8',
          'Cache-Control': 'public, max-age=300',
        },
      }
    );
  }

  if (MEAL_IDS.has(modId)) {
    return Response.redirect(
      buildRedirectTarget('https://bodock.753210.xyz/web-modules/meal/', url),
      302
    );
  }
  if (MSG_IDS.has(modId)) {
    return Response.redirect(
      buildRedirectTarget('https://bodock.753210.xyz/web-modules/msgdock/', url),
      302
    );
  }

  const target = buildRedirectTarget('https://fast.bodock.753210.xyz/', url, {
    moduleId: modId,
  });
  return Response.redirect(target, 302);
}

export default {
  async fetch(request) {
    return routeModuleRequest(request.url);
  },
};
