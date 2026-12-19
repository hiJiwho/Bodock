/**
 * Bo-dock Direct Module Link Router (*.mod.bodock.753210.xyz / *.first.mod.bodock.753210.xyz)
 *
 * Routing contract (Track 1):
 * - Meal / MealCall direct links -> standalone HTML web version (no Flutter boot)
 * - MsgDock direct links         -> standalone HTML web version (no Flutter boot)
 * - System modules (*.sys.mod.*) -> HTTP 410 JSON API-only notice (pure Dart / API only)
 * - General modules              -> 302 redirect to https://fast.bodock.753210.xyz/?module=<id>
 */

const MEAL_IDS = new Set([
  'meal',
  'eat',
  'eatdock',
  'meal-call',
  'mealcall',
  'eat-call',
  'eatcall',
  'mealcalldock',
]);

const MSG_IDS = new Set([
  'class-msg',
  'msgdock',
  'msg',
]);

const SYSTEM_IDS = new Set([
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
  'tbp-viewer',
  'webview',
  'rtdb',
  'drive',
]);

function normalizeModuleId(raw) {
  return String(raw || '')
    .trim()
    .toLowerCase()
    .replace(/^(mod-|sys-|first-)/, '')
    .replace(/-(teacher|student|class)$/, '');
}

function extractModuleIdFromHost(hostname) {
  const host = String(hostname || '').toLowerCase();
  const suffix = '.mod.bodock.753210.xyz';
  if (!host.endsWith(suffix)) return { id: '', isSysHost: false };
  const prefix = host.slice(0, -suffix.length); // e.g. "meal.first", "clock", "oobe.sys"
  const parts = prefix.split('.').filter(Boolean);
  if (parts.length === 0) return { id: '', isSysHost: false };
  const isSysHost = parts.includes('sys');
  const firstPart = parts[0];
  if (firstPart === 'sys' || firstPart === 'first' || firstPart === 'all' ||
      firstPart === 'class' || firstPart === 'teacher' || firstPart === 'student') {
    return { id: '', isSysHost };
  }
  return { id: normalizeModuleId(firstPart), isSysHost };
}

export default {
  async fetch(request) {
    const url = new URL(request.url);
    const { id: hostModId, isSysHost } = extractModuleIdFromHost(url.hostname);
    const queryModId = normalizeModuleId(url.searchParams.get('module') || '');
    const modId = hostModId || queryModId;

    if (isSysHost || SYSTEM_IDS.has(modId)) {
      return new Response(
        JSON.stringify({
          ok: false,
          code: 'SYSTEM_MODULE_API_ONLY',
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

    const search = url.search || '';
    if (MEAL_IDS.has(modId)) {
      return Response.redirect(
        `https://bodock.753210.xyz/web-modules/meal/${search}`,
        302
      );
    }
    if (MSG_IDS.has(modId)) {
      return Response.redirect(
        `https://bodock.753210.xyz/web-modules/msgdock/${search}`,
        302
      );
    }

    const target = new URL('https://fast.bodock.753210.xyz/');
    if (modId) {
      target.searchParams.set('module', modId);
    }
    for (const [k, v] of url.searchParams.entries()) {
      if (k !== 'module') target.searchParams.set(k, v);
    }
    return Response.redirect(target.toString(), 302);
  },
};
