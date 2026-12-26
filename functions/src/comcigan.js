/**
 * Bo-dock REAL Comcigan (comci.net:4082) + NEIS Fallback Timetable API Worker
 * Custom Domain: https://comcigan.753210.xyz
 *
 * Supports Comcigan hour-obfuscated-v2 + hour-ajax-obfuscated-v1 + AES-256-CBC (OK6D) + XOR/EUC-KR (nA0p).
 * Hardened with (length - 1) anonymous teacher name matching and zero-crash HTTP 200 fallback.
 */

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
  'Content-Type': 'application/json; charset=utf-8',
  'X-Content-Type-Options': 'nosniff',
};

const UPSTREAM_TIMEOUT_MS = 5500;
const SESSION_CACHE_TTL_MS = 10 * 60 * 1000;
const SEARCH_CACHE_TTL_MS = 10 * 60 * 1000;
const TIMETABLE_CACHE_TTL_MS = 3 * 60 * 1000;
const MAX_DATA_CACHE_ENTRIES = 200;
const RATE_LIMIT_WINDOW_MS = 60 * 1000;
const RATE_LIMIT_MAX_REQUESTS = 60;
const MAX_RATE_LIMIT_CLIENTS = 1000;
const MAX_QUERY_LEN = 128;

let cachedSession = null;
let cachedSessionAt = 0;
let cachedSessionInFlight = null;
const searchCache = new Map();
const timetableCache = new Map();
const rateLimitBuckets = new Map();

export function clearComciSessionCache() {
  cachedSession = null;
  cachedSessionAt = 0;
  cachedSessionInFlight = null;
  searchCache.clear();
  timetableCache.clear();
}

export function clearComciDataCache() {
  searchCache.clear();
  timetableCache.clear();
}

export function clearComciRateLimit() {
  rateLimitBuckets.clear();
}

function readTtlCache(cache, key, ttlMs) {
  const entry = cache.get(key);
  if (!entry) return null;
  if (Date.now() - entry.at >= ttlMs) {
    cache.delete(key);
    return null;
  }
  // Refresh insertion order for simple LRU eviction.
  cache.delete(key);
  cache.set(key, entry);
  return entry.value;
}

function writeTtlCache(cache, key, value, maxEntries = MAX_DATA_CACHE_ENTRIES) {
  if (cache.has(key)) cache.delete(key);
  while (cache.size >= maxEntries) {
    const oldestKey = cache.keys().next().value;
    if (oldestKey === undefined) break;
    cache.delete(oldestKey);
  }
  cache.set(key, { value, at: Date.now() });
}

export function resolveClientKey(request) {
  const socketIp = (request.headers.get('x-bodock-socket-ip') || '').trim();
  if (socketIp) return socketIp.slice(0, 128);
  const fwd = request.headers.get('x-forwarded-for') || '';
  if (fwd.trim()) {
    const parts = fwd.split(',').map((s) => s.trim()).filter(Boolean);
    if (parts.length > 0) return parts[parts.length - 1].slice(0, 128);
  }
  return 'unknown';
}

export function checkComciRateLimit(clientKey, nowMs = Date.now()) {
  const key = String(clientKey || 'unknown').slice(0, 128);
  let bucket = rateLimitBuckets.get(key);
  if (bucket && nowMs - bucket.windowStart < RATE_LIMIT_WINDOW_MS) {
    rateLimitBuckets.delete(key);
    rateLimitBuckets.set(key, bucket);
  } else {
    if (bucket) rateLimitBuckets.delete(key);
    if (rateLimitBuckets.size >= MAX_RATE_LIMIT_CLIENTS) {
      for (const [k, b] of rateLimitBuckets.entries()) {
        if (nowMs - b.windowStart >= RATE_LIMIT_WINDOW_MS) {
          rateLimitBuckets.delete(k);
        }
      }
      if (rateLimitBuckets.size >= MAX_RATE_LIMIT_CLIENTS) {
        const oldest = rateLimitBuckets.keys().next().value;
        if (oldest !== undefined) rateLimitBuckets.delete(oldest);
      }
    }
    bucket = { windowStart: nowMs, count: 0 };
    rateLimitBuckets.set(key, bucket);
  }
  bucket.count += 1;
  if (bucket.count > RATE_LIMIT_MAX_REQUESTS) {
    const retryAfter = Math.max(1, Math.ceil((RATE_LIMIT_WINDOW_MS - (nowMs - bucket.windowStart)) / 1000));
    return { allowed: false, retryAfter };
  }
  return { allowed: true, retryAfter: 0 };
}

export function sanitizeFallbackWarning(err) {
  if (err?.name === 'TimeoutError' || err?.name === 'AbortError') {
    return '컴시간 서버 응답 시간이 초과되었습니다.';
  }
  return '컴시간 서버 연결에 일시적인 오류가 발생했습니다.';
}
const DAY_NAMES = ['월', '화', '수', '목', '금'];

function jsonResp(data, status = 200) {
  const headers = (status >= 400 || data?.fallback === true)
    ? { ...CORS, 'Cache-Control': 'no-store' }
    : CORS;
  return new Response(JSON.stringify(data), { status, headers });
}

export function buildFallbackPayload(warning, extra = {}) {
  return {
    ok: true,
    fallback: true,
    degraded: true,
    source: 'comcigan-fallback',
    periods: [],
    timetable: [],
    warning: String(warning || 'Comcigan upstream unavailable; returning empty fallback.'),
    ...extra,
  };
}

export function buildFallbackResponse(warning, extra = {}) {
  return jsonResp(buildFallbackPayload(warning, extra), 200);
}

/**
 * Strips honorifics ("선생님") and whitespace while optionally preserving "*" wildcards.
 */
export function normalizeTeacherName(raw, { preserveWildcard = false } = {}) {
  if (raw == null) return '';
  let s = String(raw)
    .replace(/\u0000/g, '')
    .replace(/선생님/g, '')
    .replace(/\s+/g, '')
    .trim();
  if (!preserveWildcard) {
    s = s.replace(/\*/g, '');
  }
  return s;
}

/**
 * Converts a teacher name into its Comcigan (length - 1) anonymous matching key.
 * - "김철수" (3자) -> "김철" (2자)
 * - "홍길동" (3자) -> "홍길" (2자)
 * - "남궁민수" (4자) -> "남궁민" (3자)
 * - "이산" (2자) -> "이" (1자)
 * - "김*" -> "김", "김철*" -> "김철" (already wildcarded)
 */
export function toAnonymousTeacherKey(raw) {
  const withWildcard = normalizeTeacherName(raw, { preserveWildcard: true });
  if (!withWildcard) return '';
  if (withWildcard.includes('*')) {
    return withWildcard.replace(/\*+/g, '').trim();
  }
  const chars = Array.from(withWildcard);
  if (chars.length <= 1) return withWildcard;
  return chars.slice(0, chars.length - 1).join('');
}

/**
 * Hardened (length - 1) anonymous teacher name matcher.
 * Supports full names, (length - 1) anonymized names, and "*" wildcard forms ("김*", "김철*").
 * Avoids false positives between distinct full names of the same length (e.g. "김철수" vs "김철호").
 */
export function matchesTeacherName(candidateRaw, queryRaw) {
  const candRaw = normalizeTeacherName(candidateRaw, { preserveWildcard: true });
  const queryNorm = normalizeTeacherName(queryRaw, { preserveWildcard: true });
  if (!candRaw || !queryNorm) return false;

  const candHasWildcard = candRaw.includes('*');
  const queryHasWildcard = queryNorm.includes('*');
  const candClean = candRaw.replace(/\*/g, '');
  const queryClean = queryNorm.replace(/\*/g, '');
  if (!candClean || !queryClean) return false;

  // 1. Exact cleaned match ("김철수"=="김철수", "김철*"=="김철")
  if (candClean === queryClean) return true;

  const candChars = Array.from(candClean);
  const queryChars = Array.from(queryClean);

  // 2. Wildcard prefix matching ("김*" / "김철*")
  if (queryHasWildcard && candClean.startsWith(queryClean)) return true;
  if (candHasWildcard && queryClean.startsWith(candClean)) return true;

  // 3. Two distinct full names (no wildcards, same length >= 2) must not falsely match
  if (!candHasWildcard && !queryHasWildcard && candChars.length === queryChars.length) {
    return false;
  }

  // 4. Exact (length - 1) anonymous key matching in either direction
  const candKey = toAnonymousTeacherKey(candRaw);
  const queryKey = toAnonymousTeacherKey(queryNorm);
  if (candClean === queryKey) return true;
  if (queryClean === candKey) return true;

  return false;
}

export function deobfAll(src) {
  if (!src || typeof src !== 'string') return '';
  if (src.length > 512_000 || !src.includes('(0,eval)(s);})')) return src;
  const PREFIX = '(function(a,k){';
  const MID = '(0,eval)(s);})(';
  let cur = src;
  for (let pass = 0; pass < 4; pass++) {
    if (!cur.includes(MID)) break;
    let changed = false;
    let out = '';
    let pos = 0;
    let ops = 0;
    while (pos < cur.length && ops < 128) {
      const midIdx = cur.indexOf(MID, pos);
      if (midIdx < 0) {
        out += cur.slice(pos);
        pos = cur.length;
        break;
      }
      const startIdx = cur.lastIndexOf(PREFIX, midIdx);
      if (startIdx < pos) {
        out += cur.slice(pos, midIdx + MID.length);
        pos = midIdx + MID.length;
        continue;
      }
      const arrStart = midIdx + MID.length;
      if (!cur.startsWith('[[', arrStart)) {
        out += cur.slice(pos, midIdx + MID.length);
        pos = midIdx + MID.length;
        continue;
      }
      let arrEnd = -1;
      let depth = 0;
      let inStr = false;
      let escaped = false;
      for (let idx = arrStart; idx < cur.length; idx++) {
        const ch = cur[idx];
        if (inStr) {
          if (escaped) {
            escaped = false;
          } else if (ch === '\\') {
            escaped = true;
          } else if (ch === '"') {
            inStr = false;
          }
          continue;
        }
        if (ch === '"') {
          inStr = true;
        } else if (ch === '[') {
          depth++;
        } else if (ch === ']') {
          depth--;
          if (depth === 0) {
            arrEnd = idx + 1;
            break;
          }
        }
      }
      if (arrEnd < 0) {
        out += cur.slice(pos);
        pos = cur.length;
        break;
      }
      const tail = cur.slice(arrEnd, Math.min(cur.length, arrEnd + 32));
      const kMatch = tail.match(/^,\s*(\d+)\);?/);
      if (!kMatch) {
        out += cur.slice(pos, arrEnd);
        pos = arrEnd;
        continue;
      }
      out += cur.slice(pos, startIdx);
      const arrStr = cur.slice(arrStart, arrEnd);
      const k = Number(kMatch[1]);
      try {
        const arr = JSON.parse(arrStr);
        if (!Array.isArray(arr)) throw new Error('Expected array');
        changed = true;
        let s = '';
        for (let i = 0; i < arr.length; i++) {
          if (arr[i][0]) {
            s += arr[i][1];
            continue;
          }
          const b = String(arr[i][1] || '');
          for (let j = 0; j < b.length; j += 4) {
            s += String.fromCharCode(parseInt(b.substr(j, 4), 16) ^ ((k + (j / 4) * 13) & 255));
          }
        }
        out += s;
      } catch {
        // Ignore malformed deobfuscation blocks safely.
      }
      pos = arrEnd + kMatch[0].length;
      ops++;
    }
    if (pos < cur.length) out += cur.slice(pos);
    cur = out;
    if (!changed) break;
  }
  return cur;
}

function hexToBytes(hex) {
  if (!hex || typeof hex !== 'string') return new Uint8Array(0);
  const clean = hex.trim();
  const len = Math.floor(clean.length / 2);
  const out = new Uint8Array(len);
  for (let i = 0; i < len; i++) {
    out[i] = parseInt(clean.substr(i * 2, 2), 16) || 0;
  }
  return out;
}

function b64ToBytes(b64) {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function safeDecodeEucKr(buf) {
  try {
    return new TextDecoder('euc-kr').decode(buf);
  } catch {
    try {
      return new TextDecoder('utf-8').decode(buf);
    } catch {
      return '';
    }
  }
}

function safeJsonParse(text) {
  if (!text || typeof text !== 'string') return null;
  const cleaned = text.replace(/\0+$/, '').trim();
  if (!cleaned) return null;
  try {
    return JSON.parse(cleaned);
  } catch {
    const first = cleaned.indexOf('{');
    const last = cleaned.lastIndexOf('}');
    if (first !== -1 && last > first) {
      try {
        return JSON.parse(cleaned.slice(first, last + 1));
      } catch {
        return null;
      }
    }
    return null;
  }
}

export function decodeXorEucKr(b64, xorKey) {
  if (!b64 || typeof b64 !== 'string') return '';
  if (!xorKey || /[^\x20-\x7E]/.test(b64)) return b64;
  try {
    const bytes = b64ToBytes(b64);
    const out = new Uint8Array(bytes.length);
    for (let i = 0; i < bytes.length; i++) {
      out[i] = bytes[i] ^ xorKey.charCodeAt(i % xorKey.length);
    }
    return safeDecodeEucKr(out);
  } catch {
    return b64;
  }
}

export async function decryptComciPayload(rawText, aesHexKey) {
  if (!rawText || typeof rawText !== 'string') return '';
  const cleaned = rawText.replace(/\0+$/, '').trim();
  const parts = cleaned.split(':');
  if (parts.length !== 4) return cleaned;
  try {
    const useBase64 = parts[0] !== 'enc1';
    const iv = useBase64 ? b64ToBytes(parts[1]) : hexToBytes(parts[1]);
    const ct = useBase64 ? b64ToBytes(parts[2]) : hexToBytes(parts[2]);
    const keyBytes = hexToBytes(aesHexKey);
    if (!keyBytes.length || !iv.length || !ct.length) return cleaned;
    const cryptoKey = await crypto.subtle.importKey('raw', keyBytes, { name: 'AES-CBC' }, false, ['decrypt']);
    const plainBuf = await crypto.subtle.decrypt({ name: 'AES-CBC', iv }, cryptoKey, ct);
    return new TextDecoder('utf-8').decode(plainBuf);
  } catch {
    return '';
  }
}

async function readResponseBytesCapped(res, maxBytes) {
  if (res.body && typeof res.body.getReader === 'function') {
    const reader = res.body.getReader();
    const chunks = [];
    let total = 0;
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        if (!value) continue;
        const u8 = value instanceof Uint8Array ? value : new Uint8Array(value);
        total += u8.byteLength;
        if (total > maxBytes) {
          await reader.cancel().catch(() => {});
          throw new Error(`Upstream response exceeded ${maxBytes} bytes`);
        }
        chunks.push(u8);
      }
    } finally {
      try { reader.releaseLock(); } catch {}
    }
    const merged = new Uint8Array(total);
    let offset = 0;
    for (const c of chunks) {
      merged.set(c, offset);
      offset += c.byteLength;
    }
    return merged;
  }
  const ab = await res.arrayBuffer();
  if (ab.byteLength > maxBytes) {
    throw new Error(`Upstream response exceeded ${maxBytes} bytes`);
  }
  return new Uint8Array(ab);
}

async function fetchWithTimeout(url, options = {}, timeoutMs = UPSTREAM_TIMEOUT_MS) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await fetch(url, { redirect: 'error', ...options, signal: controller.signal });
    if (!res || !res.ok) {
      await res?.body?.cancel?.().catch(() => {});
      throw new Error(`Upstream HTTP ${res ? res.status : 'NO_RESPONSE'} from ${url}`);
    }
    return res;
  } finally {
    clearTimeout(timer);
  }
}

async function bootstrapComciSession() {
  const res = await fetchWithTimeout('http://comci.net:4082/st', {
    headers: { 'User-Agent': 'Mozilla/5.0' },
  });
  const html = safeDecodeEucKr((await readResponseBytesCapped(res, 512 * 1024)).buffer);
  if (!html) {
    throw new Error('Empty Comcigan bootstrap HTML');
  }
  const token = html.match(/window\.__HourRequestToken=['"]([^'"]+)['"]/)?.[1] || '';
  const deobf = deobfAll(html);

  const route = deobf.match(/url:'\.\/(\d+)'/)?.[1] || '359227';
  const searchPrefix = deobf.match(/var\s+s7='(\d+l)'\+encodeURIComponent/)?.[1] || '21019l';
  const tag = deobf.match(/btoa\(s7\+'_(\d+)'\)/)?.[1] || '7949';
  const ttPrefix = deobf.match(/(\d+_)['"]\s*,\s*storage\.sc/)?.[1] || '85875_';

  const xorMatch = deobf.match(/String\.fromCharCode\(([0-9,\s]+)\)/);
  const xorKey = xorMatch
    ? String.fromCharCode(...xorMatch[1].split(',').map((n) => Number(n.trim())))
    : String.fromCharCode(48, 108, 41, 62, 40, 117, 86, 78, 121, 63, 67, 60);

  const aesMatch = deobf.match(
    /\(function\(a\)\{return\s+a\[(\d+)\]\+a\[(\d+)\]\+a\[(\d+)\]\+a\[(\d+)\];\}\)\(\[([^\]]+)\]\)/
  );
  let aesHexKey = '';
  if (aesMatch) {
    const idx = [Number(aesMatch[1]), Number(aesMatch[2]), Number(aesMatch[3]), Number(aesMatch[4])];
    const matches = aesMatch[5].match(/['"]([0-9a-fA-F]+)['"]/g) || [];
    const arr = matches.map((s) => s.slice(1, -1));
    aesHexKey = idx.map((i) => arr[i] || '').join('');
  }

  const { schoolCodeDiv, schoolCodeOffset } = extractSchoolCodeDecoder(deobf);

  return { token, route, searchPrefix, tag, ttPrefix, xorKey, aesHexKey, schoolCodeDiv, schoolCodeOffset };
}

export function extractSchoolCodeDecoder(deobf) {
  if (!deobf || typeof deobf !== 'string') {
    return { schoolCodeDiv: 0, schoolCodeOffset: 2 };
  }
  const varDivMatch = deobf.match(
    /(?:var|let|const)\s+(\w+)\s*=\s*(\d+)\s*;\s*(?:var|let|const)\s+\w+\s*=\s*Math\.floor\(\s*\w+\[\w+\]\[0\]\s*\/\s*\1\s*\)\s*\+\s*(\d+)/
  );
  if (varDivMatch) {
    return {
      schoolCodeDiv: Number(varDivMatch[2]) || 0,
      schoolCodeOffset: Number(varDivMatch[3]) || 2,
    };
  }
  const inlineDivMatch = deobf.match(
    /Math\.floor\(\s*\w+\[\w+\]\[0\]\s*\/\s*(\d+)\s*\)\s*\+\s*(\d+)/
  );
  if (inlineDivMatch) {
    return {
      schoolCodeDiv: Number(inlineDivMatch[1]) || 0,
      schoolCodeOffset: Number(inlineDivMatch[2]) || 2,
    };
  }
  return { schoolCodeDiv: 0, schoolCodeOffset: 2 };
}

export function parseSchoolSearchRows(rows, { xorKey = '', schoolCodeDiv = 0, schoolCodeOffset = 2 } = {}) {
  if (!Array.isArray(rows)) return [];
  const schools = [];
  for (const r of rows) {
    if (!Array.isArray(r) || r.length < 4) continue;
    const tagVal = Number(r[0]);
    if (!Number.isFinite(tagVal)) continue;

    let rawCode;
    if (schoolCodeDiv > 0) {
      // Current Comcigan obfuscated row format:
      // r[0] === 0 is a non-selectable notice/header row; valid rows encode the
      // school-code column index via Math.floor(r[0] / k) + offset, and the
      // cell value itself is XOR+EUC-KR+Base64 encoded.
      if (tagVal === 0) continue;
      const codeIdx = Math.floor(tagVal / schoolCodeDiv) + schoolCodeOffset;
      if (codeIdx < 3 || codeIdx >= r.length) continue;
      rawCode = r[codeIdx];
    } else {
      // Legacy Comcigan row format: [0, region, name, code]
      if (tagVal !== 0) continue;
      rawCode = r[3];
    }

    let code = NaN;
    if (typeof rawCode === 'number') {
      code = rawCode;
    } else if (typeof rawCode === 'string') {
      const decoded = decodeXorEucKr(rawCode, xorKey);
      const parsedDecoded = Number(String(decoded).trim());
      if (Number.isFinite(parsedDecoded) && parsedDecoded > 0) {
        code = parsedDecoded;
      } else if (/^\d+$/.test(rawCode.trim())) {
        code = Number(rawCode.trim());
      }
    }
    if (!Number.isFinite(code) || code <= 0) continue;

    schools.push({
      region: decodeXorEucKr(r[1], xorKey),
      name: decodeXorEucKr(r[2], xorKey),
      code,
    });
  }
  return schools;
}

async function getComciSession({ forceRefresh = false } = {}) {
  const now = Date.now();
  if (!forceRefresh && cachedSession && now - cachedSessionAt < SESSION_CACHE_TTL_MS) {
    return { ctx: cachedSession, fromCache: true };
  }
  if (!forceRefresh && cachedSessionInFlight) {
    const ctx = await cachedSessionInFlight;
    return { ctx, fromCache: true };
  }
  const pending = bootstrapComciSession().then((ctx) => {
    cachedSession = ctx;
    cachedSessionAt = Date.now();
    return ctx;
  });
  cachedSessionInFlight = pending;
  try {
    const ctx = await pending;
    return { ctx, fromCache: false };
  } finally {
    if (cachedSessionInFlight === pending) {
      cachedSessionInFlight = null;
    }
  }
}

async function postComciJson(buildBody, invalidJsonMessage) {
  let { ctx, fromCache } = await getComciSession();
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const body = buildBody(ctx);
      const res = await fetchWithTimeout(`http://comci.net:4082/${ctx.route}`, {
        method: 'POST',
        headers: {
          'Content-Type': 'text/plain; charset=UTF-8',
          'X-Hour-Token': ctx.token,
          Referer: 'http://comci.net:4082/st',
        },
        body,
      });
      const raw = new TextDecoder('utf-8').decode(await readResponseBytesCapped(res, 2 * 1024 * 1024));
      const decrypted = await decryptComciPayload(raw, ctx.aesHexKey);
      const json = safeJsonParse(decrypted);
      if (!json || typeof json !== 'object') {
        throw new Error(invalidJsonMessage);
      }
      return { json, ctx };
    } catch (err) {
      const isTransientTimeout =
        err && (err.name === 'AbortError' || err.name === 'TimeoutError');
      if (!isTransientTimeout) {
        cachedSession = null;
        cachedSessionAt = 0;
        cachedSessionInFlight = null;
      }
      if (isTransientTimeout || !fromCache || attempt > 0) {
        throw err;
      }
      const refreshed = await getComciSession({ forceRefresh: true });
      ctx = refreshed.ctx;
      fromCache = false;
    }
  }
  throw new Error(invalidJsonMessage);
}

async function searchComciganSchools(query) {
  const cacheKey = String(query || '').trim().toLowerCase();
  const cached = cacheKey ? readTtlCache(searchCache, cacheKey, SEARCH_CACHE_TTL_MS) : null;
  if (cached) return cached;
  const { json, ctx } = await postComciJson(
    (c) => encodeURIComponent(btoa(`${c.searchPrefix}${encodeURIComponent(query)}_${c.tag}`)),
    'Invalid JSON from Comcigan school search'
  );
  const rows = Array.isArray(json['학교검색']) ? json['학교검색'] : [];
  const parsed = parseSchoolSearchRows(rows, ctx);
  if (cacheKey && parsed.length > 0) {
    writeTtlCache(searchCache, cacheKey, parsed);
  }
  return parsed;
}

async function fetchComciganRawTimetable(schoolCode, weekOffset = 0) {
  const weekNum = Math.max(1, Number(weekOffset || 0) + 1);
  const cacheKey = `${Number(schoolCode)}:${weekNum}`;
  const cached = readTtlCache(timetableCache, cacheKey, TIMETABLE_CACHE_TTL_MS);
  if (cached) return cached;
  const { json, ctx } = await postComciJson(
    (c) => btoa(`${c.ttPrefix}${schoolCode}_0_${weekNum}_${c.tag}`),
    'Invalid JSON from Comcigan timetable endpoint'
  );
  const result = { tt: json, ctx };
  const structure = resolveComciganStructure(json, ctx?.xorKey || '');
  if (structure && structure.primaryGrid) {
    writeTtlCache(timetableCache, cacheKey, result);
  }
  return result;
}

export function decodeCellIndices(n, sep = 1000) {
  if (sep === 100) {
    if (n >= 10000) {
      return { subjIdx: Math.floor(n / 1000), teacherIdx: n % 100, groupPrefix: '' };
    }
    return { teacherIdx: Math.floor(n / 100), subjIdx: n % 100, groupPrefix: '' };
  }
  const sb = Math.floor(n / sep);
  const groupIdx = Math.floor(sb / sep);
  const groupPrefix =
    groupIdx >= 1 && groupIdx <= 26 ? `${String.fromCharCode(groupIdx + 64)}_` : '';
  return {
    subjIdx: sb % sep,
    teacherIdx: n % sep,
    groupPrefix,
  };
}

const BELL_TIME_RE = /^\d+\(\d{1,2}:\d{2}\)$/;
const UPDATED_AT_RE = /^\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}(?::\d{2})?$/;
const KNOWN_FIXED_META_KEYS = new Set([
  '교사수',
  '학급수',
  '요일별시수',
  '전일제',
  '버젼',
  '동시수업수',
  '담임',
  '가상학급수',
  '전체학년',
  '특별실수',
  '열람제한일',
  '학기시작일자',
  '학교명',
  '지역명',
  '학년도',
  '분리',
  '강의실',
  '소규모학급',
  '변경알림',
  '오늘r',
  '동시그룹',
]);

export function parseCellValue(rawCell) {
  if (typeof rawCell === 'number') {
    return { value: Number.isFinite(rawCell) ? rawCell : 0, explicitChange: false };
  }
  if (typeof rawCell === 'string') {
    const trimmed = rawCell.trim();
    if (!trimmed) return { value: 0, explicitChange: false };
    if (trimmed.startsWith('>')) {
      const parsed = Number(trimmed.slice(1));
      return { value: Number.isFinite(parsed) ? parsed : 0, explicitChange: true };
    }
    const parsed = Number(trimmed);
    return { value: Number.isFinite(parsed) ? parsed : 0, explicitChange: false };
  }
  return { value: 0, explicitChange: false };
}

function isFlatArray(arr) {
  return Array.isArray(arr) && arr.length >= 2 && !arr.some((el) => Array.isArray(el));
}

function isBellTimeArray(decodedArr) {
  const nonEmpty = decodedArr.filter((s) => typeof s === 'string' && s.trim().length > 0);
  if (nonEmpty.length === 0) return false;
  const matches = nonEmpty.filter((s) => BELL_TIME_RE.test(s.trim())).length;
  return matches >= Math.max(1, Math.ceil(nonEmpty.length * 0.6));
}

function decodeStringArray(arr, xorKey) {
  if (!Array.isArray(arr)) return [];
  return arr.map((item) => (typeof item === 'string' ? decodeXorEucKr(item, xorKey) : ''));
}

function is4DGrid(arr) {
  if (!Array.isArray(arr) || arr.length < 2) return false;
  for (let g = 1; g < arr.length; g++) {
    const gradeArr = arr[g];
    if (!Array.isArray(gradeArr)) continue;
    for (let c = 1; c < gradeArr.length; c++) {
      const classArr = gradeArr[c];
      if (!Array.isArray(classArr)) continue;
      for (let d = 1; d < classArr.length; d++) {
        if (Array.isArray(classArr[d])) return true;
      }
    }
  }
  return false;
}

function score4DGrid(arr) {
  let validCells = 0;
  let changedCells = 0;
  let roomLikeCells = 0;
  for (let g = 1; g < arr.length; g++) {
    const gradeArr = arr[g];
    if (!Array.isArray(gradeArr)) continue;
    for (let c = 1; c < gradeArr.length; c++) {
      const classArr = gradeArr[c];
      if (!Array.isArray(classArr)) continue;
      for (let d = 1; d <= 5 && d < classArr.length; d++) {
        const dayArr = classArr[d];
        if (!Array.isArray(dayArr)) continue;
        for (let p = 1; p < dayArr.length; p++) {
          const raw = dayArr[p];
          if (typeof raw === 'string' && raw.includes('_')) {
            roomLikeCells++;
            continue;
          }
          const parsed = parseCellValue(raw);
          if (parsed.explicitChange) changedCells++;
          if (parsed.value >= 100) validCells++;
        }
      }
    }
  }
  return { validCells, changedCells, roomLikeCells };
}

/**
 * Dynamically detects Comcigan's obfuscated keys (both legacy 자료NNN and
 * hourly-rotated [A-Z]{3}\d{3} keys) from the decoded timetable JSON structure.
 * Never throws; returns empty arrays/nulls safely on malformed inputs.
 */
export function resolveComciganStructure(tt, xorKey = '') {
  if (!tt || typeof tt !== 'object') {
    return {
      subjects: [],
      teachers: [],
      primaryGrid: null,
      fallbackGrid: null,
      updatedAt: '',
      keys: { subjectsKey: null, teachersKey: null, dailyKey: null, origKey: null, updatedAtKey: null },
    };
  }

  const entries = Object.entries(tt);

  // 1. Detect subjects array (legacy keys first, then structural [len-1, ...strings] signature)
  let subjectsKey = null;
  for (const k of ['자료492', '긴과목명', '자료133']) {
    if (Array.isArray(tt[k]) && tt[k].length > 1) {
      subjectsKey = k;
      break;
    }
  }
  if (!subjectsKey) {
    const candidates = [];
    for (const [k, v] of entries) {
      if (KNOWN_FIXED_META_KEYS.has(k) || !isFlatArray(v)) continue;
      const tail = v.slice(1);
      const stringCount = tail.filter((x) => typeof x === 'string' && x.trim().length > 0).length;
      if (stringCount === 0 || stringCount < Math.ceil(tail.length * 0.5)) continue;
      const decoded = decodeStringArray(v, xorKey);
      if (isBellTimeArray(decoded)) continue;
      const hasCountHeader = typeof v[0] === 'number' && v[0] === v.length - 1;
      candidates.push({ key: k, hasCountHeader, len: v.length });
    }
    const countHeaderMatch = candidates.find((c) => c.hasCountHeader);
    if (countHeaderMatch) {
      subjectsKey = countHeaderMatch.key;
    }
  }

  // 2. Detect teachers array (legacy keys first, then 교사수+1 match, then ['', ...strings] match)
  let teachersKey = null;
  for (const k of ['자료446', '자료131']) {
    if (Array.isArray(tt[k]) && tt[k].length > 1) {
      teachersKey = k;
      break;
    }
  }
  if (!teachersKey) {
    const teacherCount = typeof tt['교사수'] === 'number' && tt['교사수'] > 0 ? tt['교사수'] : 0;
    const candidates = [];
    for (const [k, v] of entries) {
      if (k === subjectsKey || KNOWN_FIXED_META_KEYS.has(k) || !isFlatArray(v)) continue;
      const tail = v.slice(1);
      const stringCount = tail.filter((x) => typeof x === 'string' && x.trim().length > 0).length;
      if (stringCount === 0 || stringCount < Math.ceil(tail.length * 0.5)) continue;
      const decoded = decodeStringArray(v, xorKey);
      if (isBellTimeArray(decoded)) continue;
      const exactTeacherCountMatch = teacherCount > 0 && v.length === teacherCount + 1;
      const emptyHeaderMatch = v[0] === '' || v[0] === null || v[0] === undefined;
      candidates.push({ key: k, exactTeacherCountMatch, emptyHeaderMatch, len: v.length });
    }
    const exact = candidates.find((c) => c.exactTeacherCountMatch);
    const emptyHeader = candidates.find((c) => c.emptyHeaderMatch);
    teachersKey = (exact || emptyHeader || candidates[0] || {}).key || null;
  }

  // Secondary fallback for subjects if subjects[0] was '' instead of count header
  if (!subjectsKey) {
    for (const [k, v] of entries) {
      if (k === teachersKey || KNOWN_FIXED_META_KEYS.has(k) || !isFlatArray(v)) continue;
      const tail = v.slice(1);
      const stringCount = tail.filter((x) => typeof x === 'string' && x.trim().length > 0).length;
      if (stringCount === 0 || stringCount < Math.ceil(tail.length * 0.5)) continue;
      const decoded = decodeStringArray(v, xorKey);
      if (isBellTimeArray(decoded)) continue;
      subjectsKey = k;
      break;
    }
  }

  const subjects = subjectsKey ? decodeStringArray(tt[subjectsKey], xorKey) : [];
  const teachers = teachersKey ? decodeStringArray(tt[teachersKey], xorKey) : [];

  // 3. Detect 4D timetable grids (daily primary + orig fallback), excluding room grids
  let dailyKey = is4DGrid(tt['자료147']) ? '자료147' : null;
  let origKey = is4DGrid(tt['자료481']) ? '자료481' : null;

  if (!dailyKey && !origKey) {
    const scored = [];
    for (const [k, v] of entries) {
      if (KNOWN_FIXED_META_KEYS.has(k) || !is4DGrid(v)) continue;
      const stats = score4DGrid(v);
      if (stats.validCells === 0 || stats.roomLikeCells > stats.validCells) continue;
      scored.push({ key: k, ...stats });
    }
    if (scored.length === 1) {
      dailyKey = scored[0].key;
    } else if (scored.length >= 2) {
      const withChanges = scored
        .filter((s) => s.changedCells > 0)
        .sort((a, b) => b.changedCells - a.changedCells || b.validCells - a.validCells);
      if (withChanges.length > 0) {
        dailyKey = withChanges[0].key;
        const remaining = scored
          .filter((s) => s.key !== dailyKey)
          .sort((a, b) => b.validCells - a.validCells);
        origKey = remaining[0]?.key || null;
      } else {
        scored.sort((a, b) => b.validCells - a.validCells);
        dailyKey = scored[0].key;
        origKey = scored[1].key;
      }
    }
  }

  const primaryGrid = dailyKey ? tt[dailyKey] : origKey ? tt[origKey] : null;
  const fallbackGrid = dailyKey && origKey ? tt[origKey] : null;

  // 4. Detect updatedAt timestamp (legacy 자료244 first, then decoded YYYY-MM-DD HH:mm[:ss])
  let updatedAtKey = null;
  let updatedAt = '';
  if (typeof tt['자료244'] === 'string' && tt['자료244'].trim()) {
    updatedAtKey = '자료244';
    updatedAt = decodeXorEucKr(tt['자료244'], xorKey).trim();
  } else {
    for (const [k, v] of entries) {
      if (KNOWN_FIXED_META_KEYS.has(k) || typeof v !== 'string' || !v.trim()) continue;
      const decoded = decodeXorEucKr(v, xorKey).trim();
      if (UPDATED_AT_RE.test(decoded)) {
        updatedAtKey = k;
        updatedAt = decoded;
        break;
      }
    }
  }

  return {
    subjects,
    teachers,
    primaryGrid,
    fallbackGrid,
    updatedAt,
    keys: { subjectsKey, teachersKey, dailyKey, origKey, updatedAtKey },
  };
}

function resolveCellNumber(dayArr, fallbackDayArr, periodIdx) {
  const primary = parseCellValue(dayArr[periodIdx]);
  if (primary.explicitChange) {
    return primary.value;
  }
  if (primary.value > 0) {
    return primary.value;
  }
  const fb = parseCellValue(fallbackDayArr[periodIdx]);
  return fb.value;
}

export function parseTimetableGrid(tt, grade, classNo, xorKey = '') {
  if (!tt || typeof tt !== 'object') return null;
  if (!Number.isInteger(grade) || grade < 1 || !Number.isInteger(classNo) || classNo < 1) {
    return null;
  }
  const sep = Number(tt['분리'] || 1000);
  const { subjects, teachers, primaryGrid, fallbackGrid, updatedAt } = resolveComciganStructure(
    tt,
    xorKey
  );

  const hasClass = (grid) =>
    Array.isArray(grid) && Array.isArray(grid[grade]) && Array.isArray(grid[grade][classNo]);
  const activePrimary = hasClass(primaryGrid)
    ? primaryGrid
    : hasClass(fallbackGrid)
      ? fallbackGrid
      : null;
  if (!activePrimary) return null;
  const activeFallback = activePrimary === primaryGrid && hasClass(fallbackGrid) ? fallbackGrid : null;

  const cls = activePrimary[grade][classNo];
  const fallbackCls = activeFallback ? activeFallback[grade][classNo] : null;
  const timetable = {};
  for (let d = 1; d <= 5; d++) {
    const dayArr = Array.isArray(cls[d]) ? cls[d] : [];
    const fallbackDayArr = fallbackCls && Array.isArray(fallbackCls[d]) ? fallbackCls[d] : [];
    const maxLen = Math.max(dayArr.length, fallbackDayArr.length);
    const periods = [];
    for (let p = 1; p < maxLen; p++) {
      const n = resolveCellNumber(dayArr, fallbackDayArr, p);
      if (!n) {
        periods.push({ period: p, subject: '', teacher: '', teacherKey: '' });
        continue;
      }
      const { subjIdx, teacherIdx, groupPrefix } = decodeCellIndices(n, sep);
      const rawSubject = (subjects[subjIdx] || '').trim();
      const teacher = (teachers[teacherIdx] || '').trim();
      periods.push({
        period: p,
        subject: rawSubject ? `${groupPrefix}${rawSubject}` : String(subjIdx),
        teacher,
        teacherKey: toAnonymousTeacherKey(teacher),
      });
    }
    timetable[DAY_NAMES[d - 1]] = periods;
  }

  return { timetable, updatedAt };
}

export function extractTeacherPeriodsFromRaw(tt, teacherQuery, xorKey = '') {
  const anonymousMatchKey = toAnonymousTeacherKey(teacherQuery);
  const emptyTimetable = { 월: [], 화: [], 수: [], 목: [], 금: [] };
  if (!tt || typeof tt !== 'object' || !anonymousMatchKey) {
    return { anonymousMatchKey, periods: [], timetable: emptyTimetable };
  }

  const sep = Number(tt['분리'] || 1000);
  const { subjects, teachers, primaryGrid, fallbackGrid } = resolveComciganStructure(tt, xorKey);

  if (!Array.isArray(primaryGrid)) {
    return { anonymousMatchKey, periods: [], timetable: emptyTimetable };
  }

  const periods = [];
  const timetable = { 월: [], 화: [], 수: [], 목: [], 금: [] };

  for (let g = 1; g < primaryGrid.length; g++) {
    const gradeArr = primaryGrid[g];
    if (!Array.isArray(gradeArr)) continue;
    for (let c = 1; c < gradeArr.length; c++) {
      const classArr = gradeArr[c];
      if (!Array.isArray(classArr)) continue;
      const fbClassArr =
        fallbackGrid && Array.isArray(fallbackGrid[g]) && Array.isArray(fallbackGrid[g][c])
          ? fallbackGrid[g][c]
          : null;
      for (let d = 1; d <= 5; d++) {
        const dayArr = Array.isArray(classArr[d]) ? classArr[d] : [];
        const fbDayArr = fbClassArr && Array.isArray(fbClassArr[d]) ? fbClassArr[d] : [];
        const maxLen = Math.max(dayArr.length, fbDayArr.length);
        const dayName = DAY_NAMES[d - 1];
        for (let p = 1; p < maxLen; p++) {
          const n = resolveCellNumber(dayArr, fbDayArr, p);
          if (!n) continue;
          const { subjIdx, teacherIdx, groupPrefix } = decodeCellIndices(n, sep);
          const teacherName = (teachers[teacherIdx] || '').trim();
          if (!teacherName || !matchesTeacherName(teacherName, teacherQuery)) continue;
          const rawSubject = (subjects[subjIdx] || '').trim();
          const entry = {
            day: dayName,
            weekday: d,
            period: p,
            grade: g,
            classNo: c,
            classLabel: `${g}-${c}`,
            subject: rawSubject ? `${groupPrefix}${rawSubject}` : String(subjIdx),
            teacher: teacherName,
            anonymousMatchKey: toAnonymousTeacherKey(teacherName),
          };
          periods.push(entry);
          timetable[dayName].push(entry);
        }
      }
    }
  }

  for (const dayName of DAY_NAMES) {
    timetable[dayName].sort((a, b) => a.period - b.period);
  }
  periods.sort((a, b) => a.weekday - b.weekday || a.period - b.period);

  return { anonymousMatchKey, periods, timetable };
}

async function fetchComciganTimetable(schoolCode, grade, classNo, weekOffset = 0) {
  const { tt, ctx } = await fetchComciganRawTimetable(schoolCode, weekOffset);
  const parsed = parseTimetableGrid(tt, grade, classNo, ctx.xorKey);
  if (!parsed) {
    return buildFallbackPayload('해당 학년/반 시간표 데이터를 찾을 수 없습니다.', {
      schoolCode: Number(schoolCode),
      grade: Number(grade),
      classNo: Number(classNo),
    });
  }

  return {
    ok: true,
    fallback: false,
    degraded: false,
    source: 'comcigan-v2',
    schoolCode: Number(schoolCode),
    grade: Number(grade),
    classNo: Number(classNo),
    updatedAt: parsed.updatedAt,
    timetable: parsed.timetable,
  };
}


function parsePositiveInt(raw, fallback = 0) {
  if (raw === null || raw === undefined) return fallback;
  const trimmed = String(raw).trim();
  if (trimmed === '') return fallback;
  if (!/^[0-9]+$/.test(trimmed)) return fallback;
  const n = Number(trimmed);
  return Number.isInteger(n) && n > 0 ? n : fallback;
}

function parseBoundedIntParam(raw, { defaultVal, min, max }) {
  if (raw === null || raw === undefined) return defaultVal;
  const trimmed = String(raw).trim();
  if (trimmed === '') return defaultVal;
  if (!/^[0-9]+$/.test(trimmed)) return null;
  const n = Number(trimmed);
  if (!Number.isInteger(n) || n < min || n > max) return null;
  return n;
}

function parseWeekOffsetParam(raw) {
  if (raw === null || raw === undefined) return 0;
  const trimmed = String(raw).trim();
  if (trimmed === '') return 0;
  if (!/^[+-]?[0-9]+$/.test(trimmed)) return 0;
  const rawOffset = Number(trimmed);
  return Number.isInteger(rawOffset) ? Math.max(-2, Math.min(12, rawOffset)) : 0;
}

export default {
  async fetch(request) {
    try {
      if (request.method === 'OPTIONS') {
        return new Response(null, { status: 204, headers: CORS });
      }
      if (request.method !== 'GET' && request.method !== 'HEAD') {
        return jsonResp({ ok: false, error: 'Method Not Allowed' }, 405);
      }
      const url = new URL(request.url);
      const path = url.pathname.replace(/\/+$/, '') || '/';

      if (path === '/health' || path === '/api/comcigan/health') {
        return jsonResp({ ok: true, service: 'comcigan', ts: Date.now() });
      }

      if (path === '/') {
        return jsonResp({
          ok: true,
          service: 'Bodock REAL Comcigan v2 API',
          domain: 'comcigan.753210.xyz',
          endpoints: [
            '/api/comcigan/search?school=양동중학교',
            '/api/comcigan/timetable?code=<컴시간학교코드>&grade=2&class=1',
            '/api/comcigan/by-school?region=서울&school=양동중학교&grade=2&class=1',
            '/api/comcigan/by-teacher?region=서울&school=양동중학교&teacher=김철수',
            '/api/comcigan/by-neis?office=B10&neisCode=7081508&grade=2&class=1',
          ],
        });
      }

      if (path.startsWith('/api/comcigan/') && path !== '/api/comcigan/health') {
        const rl = checkComciRateLimit(resolveClientKey(request));
        if (!rl.allowed) {
          return new Response(
            JSON.stringify({
              ok: false,
              fallback: true,
              degraded: true,
              error: 'RATE_LIMITED',
              warning: '요청이 너무 많습니다. 잠시 후 다시 시도해 주세요.',
            }),
            {
              status: 429,
              headers: { ...CORS, 'Retry-After': String(rl.retryAfter), 'Cache-Control': 'no-store' },
            }
          );
        }
      }

      if (path === '/api/comcigan/search') {
        const school = (url.searchParams.get('school') || '').trim().slice(0, MAX_QUERY_LEN);
        if (!school) {
          return buildFallbackResponse('school 파라미터가 필요합니다.', { count: 0, schools: [] });
        }
        try {
          const schools = await searchComciganSchools(school);
          return jsonResp({ ok: true, fallback: false, degraded: false, source: 'comcigan-v2', count: schools.length, schools });
        } catch (err) {
          return buildFallbackResponse(sanitizeFallbackWarning(err), { count: 0, schools: [] });
        }
      }

      if (path === '/api/comcigan/timetable' || path === '/api/comcigan/lookup') {
        const code = parsePositiveInt(url.searchParams.get('code'), 0);
        const grade = parseBoundedIntParam(url.searchParams.get('grade'), { defaultVal: 1, min: 1, max: 12 });
        const classNo = parseBoundedIntParam(url.searchParams.get('class'), { defaultVal: 1, min: 1, max: 60 });
        const offset = parseWeekOffsetParam(url.searchParams.get('offset'));
        if (grade === null || classNo === null) {
          return buildFallbackResponse('학년·반 값이 올바르지 않습니다.', { errorCode: 'INVALID_GRADE_CLASS' });
        }
        if (!code) {
          return buildFallbackResponse('유효한 code(컴시간 학교코드) 양의 정수 파라미터가 필요합니다.');
        }
        try {
          const result = await fetchComciganTimetable(code, grade, classNo, offset);
          return jsonResp(result, 200);
        } catch (err) {
          return buildFallbackResponse(sanitizeFallbackWarning(err), { schoolCode: code, grade, classNo });
        }
      }

      const NEIS_OFFICE_REGION_MAP = {
        B10: '서울', C10: '부산', D10: '대구', E10: '인천', F10: '광주',
        G10: '대전', H10: '울산', I10: '세종', J10: '경기', K10: '강원',
        M10: '충북', N10: '충남', P10: '전북', Q10: '전남', R10: '경북',
        S10: '경남', T10: '제주',
      };
      const normalizeRegionHint = (rawRegion) => {
        const upper = String(rawRegion || '').trim().toUpperCase();
        if (NEIS_OFFICE_REGION_MAP[upper]) return NEIS_OFFICE_REGION_MAP[upper];
        return String(rawRegion || '').replace(/(특별시|광역시|특별자치시|특별자치도|도|교육청)/g, '').trim();
      };

      if (path === '/api/comcigan/by-teacher') {
        const region = (url.searchParams.get('region') || '').trim().slice(0, MAX_QUERY_LEN);
        const regionHint = normalizeRegionHint(region);
        const school = (url.searchParams.get('school') || '').trim().slice(0, MAX_QUERY_LEN);
        const teacher = (url.searchParams.get('teacher') || '').trim().slice(0, MAX_QUERY_LEN);
        const directCode = parsePositiveInt(url.searchParams.get('code'), 0);
        const offset = parseWeekOffsetParam(url.searchParams.get('offset'));
        const anonymousMatchKey = toAnonymousTeacherKey(teacher);
        if ((!school && !directCode) || !teacher) {
          return buildFallbackResponse('school(또는 code), teacher 파라미터가 필요합니다.', {
            teacherQuery: teacher,
            anonymousMatchKey,
          });
        }
        try {
          let matched = directCode > 0 ? { code: directCode, name: school, region } : null;
          if (!matched) {
            const schools = await searchComciganSchools(school);
            matched = schools.find((s) => !regionHint || String(s.region || '').includes(regionHint)) || schools[0] || null;
          }
          if (!matched || !matched.code) {
            return buildFallbackResponse('컴시간 학교 미등록(NEIS 폴백 권장)', {
              teacherQuery: teacher,
              anonymousMatchKey,
            });
          }
          const { tt, ctx } = await fetchComciganRawTimetable(matched.code, offset);
          const extracted = extractTeacherPeriodsFromRaw(tt, teacher, ctx.xorKey);
          return jsonResp(
            {
              ok: true,
              fallback: false,
              degraded: false,
              source: 'comcigan-v2-teacher',
              school: matched,
              teacherQuery: teacher,
              anonymousMatchKey: extracted.anonymousMatchKey,
              periods: extracted.periods,
              timetable: extracted.timetable,
            },
            200
          );
        } catch (err) {
          return buildFallbackResponse(sanitizeFallbackWarning(err), {
            teacherQuery: teacher,
            anonymousMatchKey,
          });
        }
      }

      if (path === '/api/comcigan/by-school') {
        const region = (url.searchParams.get('region') || '').trim().slice(0, MAX_QUERY_LEN);
        const school = (url.searchParams.get('school') || '').trim().slice(0, MAX_QUERY_LEN);
        const grade = parseBoundedIntParam(url.searchParams.get('grade'), { defaultVal: 1, min: 1, max: 12 });
        const classNo = parseBoundedIntParam(url.searchParams.get('class'), { defaultVal: 1, min: 1, max: 60 });
        const offset = parseWeekOffsetParam(url.searchParams.get('offset'));
        if (grade === null || classNo === null || grade < 1 || grade > 12 || classNo < 1 || classNo > 60) {
          return buildFallbackResponse('학년·반 값이 올바르지 않습니다.', { errorCode: 'INVALID_GRADE_CLASS' });
        }
        if (!school) {
          return buildFallbackResponse('school 파라미터가 필요합니다.');
        }
        try {
          const shortName = school.replace(/학교$/, '');
          let candidates = await searchComciganSchools(school);
          if (candidates.length === 0 && shortName !== school) {
            candidates = await searchComciganSchools(shortName);
          }
          const regionShort = normalizeRegionHint(region);
          const filtered = regionShort
            ? candidates.filter((c) => c.region.includes(regionShort) || region.includes(c.region))
            : candidates;
          const matched = filtered.length > 0 ? filtered : candidates;
          if (matched.length === 1) {
            const tt = await fetchComciganTimetable(matched[0].code, grade, classNo, offset);
            return jsonResp({ ...tt, matchedSchool: matched[0] }, 200);
          }
          return buildFallbackResponse(
            matched.length === 0
              ? '일치하는 컴시간 학교를 찾지 못했습니다.'
              : '여러 학교가 검색되어 지역을 더 구체적으로 지정해 주세요.',
            {
              ambiguous: matched.length > 1,
              count: matched.length,
              candidates: matched,
            }
          );
        } catch (err) {
          return buildFallbackResponse(sanitizeFallbackWarning(err), { school, region, grade, classNo });
        }
      }

      if (path === '/api/comcigan/by-neis') {
        const office = (url.searchParams.get('office') || '').trim().slice(0, MAX_QUERY_LEN);
        const neisCode = (url.searchParams.get('neisCode') || url.searchParams.get('code') || '').trim().slice(0, MAX_QUERY_LEN);
        const grade = parseBoundedIntParam(url.searchParams.get('grade'), { defaultVal: 1, min: 1, max: 12 });
        const classNo = parseBoundedIntParam(url.searchParams.get('class'), { defaultVal: 1, min: 1, max: 60 });
        const offset = parseWeekOffsetParam(url.searchParams.get('offset'));
        if (grade === null || classNo === null || grade < 1 || grade > 12 || classNo < 1 || classNo > 60) {
          return buildFallbackResponse('학년·반 값이 올바르지 않습니다.', { errorCode: 'INVALID_GRADE_CLASS' });
        }
        if (!office || !neisCode) {
          return buildFallbackResponse('office 및 neisCode 파라미터가 필요합니다.');
        }
        if (!/^[A-Za-z0-9]{1,8}$/.test(office) || !/^[0-9]{1,16}$/.test(neisCode)) {
          return buildFallbackResponse('office 또는 neisCode 형식이 올바르지 않습니다.');
        }
        try {
          const nRes = await fetchWithTimeout(
            `https://open.neis.go.kr/hub/schoolInfo?Type=json&ATPT_OFCDC_SC_CODE=${encodeURIComponent(office)}&SD_SCHUL_CODE=${encodeURIComponent(neisCode)}`
          );
          const nJson = safeJsonParse(new TextDecoder('utf-8').decode(await readResponseBytesCapped(nRes, 256 * 1024)));
          const row = nJson?.schoolInfo?.[1]?.row?.[0];
          if (!row) {
            return buildFallbackResponse('NEIS에서 해당 학교를 찾을 수 없습니다.', {
              neis: { office, neisCode },
            });
          }
          const region = row.ATPT_OFCDC_SC_NM || '';
          const school = row.SCHUL_NM || '';
          const regionShort = region.replace(/(특별시|광역시|특별자치시|특별자치도|도|교육청)/g, '').trim();
          let candidates = await searchComciganSchools(school);
          if (candidates.length === 0) candidates = await searchComciganSchools(school.replace(/학교$/, ''));
          const matched = regionShort
            ? candidates.filter((c) => String(c?.region || '').includes(regionShort))
            : candidates;
          if (matched.length === 1) {
            const tt = await fetchComciganTimetable(matched[0].code, grade, classNo, offset);
            return jsonResp({ ...tt, neis: { office, neisCode, region, school }, matchedSchool: matched[0] }, 200);
          }
          return buildFallbackResponse('NEIS 학교 정보로 컴시간 단일 매칭에 실패했습니다.', {
            neis: { office, neisCode, region, school },
            candidates: matched.length ? matched : candidates,
          });
        } catch (err) {
          return buildFallbackResponse(sanitizeFallbackWarning(err), {
            neis: { office, neisCode },
          });
        }
      }

      return jsonResp({ ok: false, error: 'Not Found' }, 404);
    } catch (err) {
      return buildFallbackResponse(sanitizeFallbackWarning(err));
    }
  },
};
