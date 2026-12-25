/**
 * Bo-dock BDM Cloud Public REST API Worker (v1)
 *
 * Exposes teacher-authenticated Google Drive (`appDataFolder`) resources,
 * TBP (TextbookPro) links, `.web.BDM` / `.flutter.BDM` package metadata,
 * and class-shared materials over a standard CORS-enabled HTTP JSON surface.
 *
 * Auth:
 *   Authorization: Bearer <Google OAuth access_token with drive.appdata scope>
 *   (issued via https://bodock-login.web.app)
 *
 * Endpoints:
 *   GET  /health
 *   GET  /api/bdm-cloud/health
 *   GET  /api/bdm-cloud/files
 *   GET  /api/bdm-cloud/files/:id          (?alt=meta | ?alt=media | ?download=1)
 *   POST /api/bdm-cloud/files              (application/json or multipart/form-data)
 *   GET  /api/bdm-cloud/tbp-links
 *   GET  /api/bdm-cloud/classes/:school/:classId/shared
 */

export const API_VERSION = '1.0.0';
export const DRIVE_API_BASE = 'https://www.googleapis.com/drive/v3';
export const DRIVE_UPLOAD_API_BASE = 'https://www.googleapis.com/upload/drive/v3';
export const DEFAULT_RTDB_BASE_URL = 'https://jiwhosboardest-default-rtdb.firebaseio.com';
export const MAX_UPLOAD_BYTES = 10 * 1024 * 1024; // 10 MiB

export const DEFAULT_ALLOWED_ORIGINS = [
  'https://bodock.web.app',
  'https://bodock-by-jiwho.web.app',
  'https://bodock-class-753210.web.app',
  'https://bodock-login.web.app',
  'https://bodock-teacher.web.app',
  'https://clouddock.web.app',
  'https://bdo.web.app',
  'https://bdm.web.app',
  'https://bodock.753210.xyz',
  'https://fast.bodock.753210.xyz',
  'https://teach.753210.xyz',
  'https://login.bodock.753210.xyz',
  'https://bdm.753210.xyz',
  'https://clouddock.753210.xyz',
  'https://codock.753210.xyz',
  'https://edit.codock.753210.xyz',
];

export const DEFAULT_UPSTREAM_TIMEOUT_MS = 12_000;
const LOCAL_DEV_ORIGIN_RE = /^https?:\/\/(localhost|127\.0\.0\.1|127\.0\.0\.2)(:\d{1,5})?$/i;
const DRIVE_FILE_ID_RE = /^[A-Za-z0-9._-]{1,128}$/;
const SCHOOL_ID_RE = /^[A-Za-z0-9가-힣_-]{1,64}$/;
const CLASS_ID_RE = /^[A-Za-z0-9가-힣_-]{1,64}$/;
const BASE64_RE = /^[A-Za-z0-9+/]*={0,2}$/;
const DRIVE_FILE_FIELDS =
  'id,name,mimeType,size,modifiedTime,createdTime,description,appProperties,parents';

/**
 * Checks whether an HTTP Origin header is permitted by CORS policy.
 */
export function isAllowedOrigin(origin, env = {}) {
  if (!origin || typeof origin !== 'string') return false;
  const normalized = origin.trim().toLowerCase();
  if (!normalized) return false;
  const localMatch = /^https?:\/\/(localhost|127\.0\.0\.1|127\.0\.0\.2)(?::(\d{1,5}))?$/i.exec(normalized);
  if (localMatch) {
    if (!localMatch[2]) return true;
    const port = Number(localMatch[2]);
    return port >= 1 && port <= 65535;
  }

  const customList = typeof env?.ALLOWED_ORIGINS === 'string' && env.ALLOWED_ORIGINS.trim()
    ? env.ALLOWED_ORIGINS.split(',').map((s) => s.trim().toLowerCase()).filter(Boolean)
    : DEFAULT_ALLOWED_ORIGINS.map((s) => s.toLowerCase());

  return customList.includes(normalized);
}

/**
 * Builds CORS headers for a given Origin and worker env.
 * Allowed origins are echoed back verbatim with `Vary: Origin`.
 * Disallowed origins receive no `Access-Control-Allow-Origin` header so
 * browsers enforce cross-origin isolation.
 */
export function buildCorsHeaders(origin, env = {}) {
  const headers = {
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Bodock-Client',
    'Access-Control-Expose-Headers': 'Content-Disposition, Content-Type, Retry-After, X-Bodock-Api-Version',
    'Access-Control-Max-Age': '86400',
    'X-Bodock-Api-Version': API_VERSION,
    'Vary': 'Origin',
  };
  if (isAllowedOrigin(origin, env)) {
    headers['Access-Control-Allow-Origin'] = origin.trim();
  }
  return headers;
}

/**
 * Creates a standard JSON response.
 */
export function jsonResponse(payload, status = 200, corsHeaders = {}) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
      ...corsHeaders,
    },
  });
}

/**
 * Creates a standard BDM Cloud error JSON response.
 */
export function errorResponse(
  code,
  message,
  status = 400,
  corsHeaders = {},
  details = undefined,
  extraHeaders = undefined
) {
  const error = { code, message, status };
  if (details !== undefined) {
    error.details = details;
    if (typeof details?.retryAfter === 'number' && Number.isFinite(details.retryAfter)) {
      error.retryAfter = details.retryAfter;
    }
  }
  const mergedHeaders = extraHeaders ? { ...corsHeaders, ...extraHeaders } : corsHeaders;
  return jsonResponse({ ok: false, error }, status, mergedHeaders);
}

/**
 * Extracts and validates the `Authorization: Bearer <token>` header.
 */
export function extractBearerToken(request) {
  const raw = request.headers.get('Authorization') || request.headers.get('authorization') || '';
  const match = raw.match(/^\s*Bearer\s+(\S+)\s*$/i);
  if (!match) return null;
  const token = match[1].trim();
  return token.length > 0 ? token : null;
}

/**
 * Validates an http(s) TBP URL.
 */
export function isValidTbpUrl(raw) {
  if (typeof raw !== 'string') return false;
  const trimmed = raw.trim();
  if (!trimmed) return false;
  try {
    const parsed = new URL(trimmed);
    return (parsed.protocol === 'https:' || parsed.protocol === 'http:') && Boolean(parsed.hostname);
  } catch {
    return false;
  }
}

/**
 * Parses a `bodock.tbp.v1` JSON string or bare URL into a normalized TBP descriptor.
 */
export function parseTbpDescriptor(raw, fallbackTitle = '스마트 교과서') {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;

  if (isValidTbpUrl(trimmed)) {
    return {
      schema: 'bodock.tbp.v1',
      title: fallbackTitle.replace(/\.tbp$/i, '').trim() || '스마트 교과서',
      url: trimmed,
      pageTurnMode: null,
    };
  }

  try {
    const parsed = JSON.parse(trimmed);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
    const url = String(parsed.url || parsed.tbpUrl || '').trim();
    if (!isValidTbpUrl(url)) return null;
    const title = String(parsed.title || parsed.name || fallbackTitle)
      .replace(/\.tbp$/i, '')
      .trim() || '스마트 교과서';
    const pageTurnMode = typeof parsed.pageTurnMode === 'string' && parsed.pageTurnMode.trim()
      ? parsed.pageTurnMode.trim()
      : null;
    return {
      schema: typeof parsed.schema === 'string' ? parsed.schema : 'bodock.tbp.v1',
      title,
      url,
      pageTurnMode,
    };
  } catch {
    return null;
  }
}

/**
 * Classifies a file and extracts `.web.BDM` / `.flutter.BDM` / `.sys.BDM` metadata
 * plus `.tbp` descriptor metadata when available.
 */
export function classifyAndEnrichFile(rawFile, space = 'appDataFolder') {
  const file = rawFile && typeof rawFile === 'object' ? rawFile : {};
  const name = String(file.name || '').trim();
  const lower = name.toLowerCase();
  const mimeType = String(file.mimeType || 'application/octet-stream').trim();
  const appProps =
    file.appProperties && typeof file.appProperties === 'object' && !Array.isArray(file.appProperties)
      ? file.appProperties
      : {};

  let kind = 'other';
  let bdmMeta = null;
  let tbp = null;

  if (lower.endsWith('.tbp') || mimeType.toLowerCase() === 'application/vnd.bodock.tbp') {
    kind = 'tbp';
    const fromAppPropsUrl = typeof appProps.tbpUrl === 'string' ? appProps.tbpUrl.trim() : '';
    if (isValidTbpUrl(fromAppPropsUrl)) {
      tbp = {
        schema: 'bodock.tbp.v1',
        title: String(appProps.tbpTitle || name).replace(/\.tbp$/i, '').trim() || '스마트 교과서',
        url: fromAppPropsUrl,
        pageTurnMode: appProps.pageTurnMode ? String(appProps.pageTurnMode) : null,
      };
    } else if (typeof file.description === 'string' && file.description.trim()) {
      tbp = parseTbpDescriptor(file.description, name);
    }
  } else if (lower.endsWith('.web.bdm')) {
    kind = 'bdm-web';
    const moduleId = name.slice(0, -'.web.bdm'.length).trim() || appProps.moduleId || null;
    bdmMeta = {
      packageKind: 'web',
      extension: '.web.BDM',
      tier: String(appProps.tier || 'third'),
      moduleId: appProps.moduleId ? String(appProps.moduleId) : moduleId,
      version: appProps.version ? String(appProps.version) : null,
    };
  } else if (lower.endsWith('.flutter.bdm')) {
    kind = 'bdm-flutter';
    const moduleId = name.slice(0, -'.flutter.bdm'.length).trim() || appProps.moduleId || null;
    bdmMeta = {
      packageKind: 'flutter',
      extension: '.flutter.BDM',
      tier: String(appProps.tier || 'second'),
      moduleId: appProps.moduleId ? String(appProps.moduleId) : moduleId,
      version: appProps.version ? String(appProps.version) : null,
    };
  } else if (lower.endsWith('.sys.bdm')) {
    kind = 'bdm-sys';
    const moduleId = name.slice(0, -'.sys.bdm'.length).trim() || appProps.moduleId || null;
    bdmMeta = {
      packageKind: 'system',
      extension: '.sys.BDM',
      tier: 'system',
      moduleId: appProps.moduleId ? String(appProps.moduleId) : moduleId,
      version: appProps.version ? String(appProps.version) : null,
    };
  } else if (
    lower.endsWith('.pdf') ||
    lower.endsWith('.hwp') ||
    lower.endsWith('.hwpx') ||
    lower.endsWith('.pptx') ||
    lower.endsWith('.docx') ||
    lower.endsWith('.pen') ||
    mimeType === 'application/pdf'
  ) {
    kind = 'document';
  }

  const parsedSize = file.size != null && file.size !== '' && Number.isFinite(Number(file.size))
    ? Number(file.size)
    : null;

  const entry = {
    id: String(file.id || ''),
    name,
    mimeType,
    size: parsedSize,
    modifiedTime: file.modifiedTime || null,
    createdTime: file.createdTime || null,
    space,
    kind,
  };

  if (typeof file.description === 'string' && file.description.length > 0) {
    entry.description = file.description;
  }
  if (Object.keys(appProps).length > 0) {
    entry.appProperties = appProps;
  }
  if (bdmMeta) {
    entry.bdmMeta = bdmMeta;
  }
  if (tbp) {
    entry.tbp = tbp;
    entry.tbpUrl = tbp.url;
  }
  return entry;
}

/**
 * Escapes single quotes and backslashes for Google Drive `q` filter strings.
 */
function escapeDriveQueryLiteral(value) {
  return String(value).replace(/\\/g, '\\\\').replace(/'/g, "\\'");
}

/**
 * Estimates decoded byte length of a cleaned Base64 string before decoding.
 */
export function estimateBase64Bytes(cleanedBase64) {
  if (!cleanedBase64) return 0;
  let padding = 0;
  if (cleanedBase64.endsWith('==')) padding = 2;
  else if (cleanedBase64.endsWith('=')) padding = 1;
  return Math.max(0, Math.floor((cleanedBase64.length * 3) / 4) - padding);
}

/**
 * Decodes a Base64 string into a Uint8Array without Node-only Buffer dependency.
 * Rejects malformed characters or invalid padding and guards maxBytes pre-decode.
 */
export function decodeBase64ToBytes(base64, { maxBytes } = {}) {
  const cleaned = String(base64 || '').replace(/\s+/g, '');
  if (cleaned.length > 0 && (cleaned.length % 4 !== 0 || !BASE64_RE.test(cleaned))) {
    throw new TypeError('Invalid base64 encoding');
  }
  if (typeof maxBytes === 'number' && estimateBase64Bytes(cleaned) > maxBytes) {
    const err = new RangeError(`Payload exceeds max size of ${maxBytes} bytes`);
    err.code = 'PAYLOAD_TOO_LARGE';
    throw err;
  }
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

/**
 * Sanitizes an upload or download filename:
 * - strips ASCII control chars (0x00..0x1F, 0x7F)
 * - replaces path separators (/ and \\) and traversal segments (..)
 * - preserves Korean and other Unicode characters
 */
export function isValidDriveFileId(fileId) {
  return (
    typeof fileId === 'string' &&
    DRIVE_FILE_ID_RE.test(fileId) &&
    fileId !== '.' &&
    fileId !== '..'
  );
}

export function sanitizeFileName(raw) {
  if (typeof raw !== 'string') return '';
  let name = raw.replace(/[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]/g, '').trim();
  if (!name) return '';
  name = name.replace(/[\\/]+/g, '_');
  name = name.replace(/\.\./g, '_');
  name = name.replace(/^\.+$/, '');
  return name.trim().slice(0, 255);
}

/**
 * Sanitizes MIME type to prevent header CRLF injection in multipart bodies.
 */
export function sanitizeMimeType(raw) {
  const cleaned = String(raw || 'application/octet-stream')
    .replace(/[\r\n\u0000-\u001F\u007F]/g, '')
    .trim();
  if (!cleaned || !/^[A-Za-z0-9!#$&^_.+-]+\/[A-Za-z0-9!#$&^_.+-]+(\s*;.*)?$/.test(cleaned)) {
    return 'application/octet-stream';
  }
  return cleaned;
}

/**
 * Builds an RFC 5987 compliant Content-Disposition header supporting Korean/Unicode names.
 */
export function buildContentDisposition(rawName, fallbackId = 'download') {
  const safeName = sanitizeFileName(rawName) || sanitizeFileName(fallbackId) || 'download';
  const isPureSafeAscii = /^[\x20-\x7E]+$/.test(safeName) && !/["\\;]/.test(safeName);
  if (isPureSafeAscii) {
    return `attachment; filename="${safeName}"`;
  }
  const asciiFallback = safeName
    .replace(/[^\x20-\x7E]/g, '_')
    .replace(/["\\;]/g, '_')
    .trim() || 'download';
  const encodedUtf8 = encodeURIComponent(safeName).replace(/['()*]/g, (c) =>
    `%${c.charCodeAt(0).toString(16).toUpperCase()}`
  );
  return `attachment; filename="${asciiFallback}"; filename*=UTF-8''${encodedUtf8}`;
}

/**
 * Parses an HTTP Retry-After header (integer seconds or HTTP-date) into clamped seconds (1..120).
 */
export function parseRetryAfterSeconds(rawHeader, defaultSeconds = 5) {
  if (rawHeader === null || rawHeader === undefined) return defaultSeconds;
  const trimmed = String(rawHeader).trim();
  if (!trimmed) return defaultSeconds;
  if (/^\d+$/.test(trimmed)) {
    const secs = Number.parseInt(trimmed, 10);
    return Math.min(120, Math.max(1, secs));
  }
  const dateMs = Date.parse(trimmed);
  if (Number.isFinite(dateMs)) {
    const diffSecs = Math.ceil((dateMs - Date.now()) / 1000);
    return Math.min(120, Math.max(1, diffSecs));
  }
  return defaultSeconds;
}

/**
 * Deterministic file deduplication/sorting by latest modifiedTime per filename.
 * Tie-breaks deterministically by name asc, then id asc.
 */
export function deduplicateFilesByLatest(files) {
  if (!Array.isArray(files)) return [];
  const byName = new Map();
  for (const file of files) {
    if (!file || typeof file !== 'object') continue;
    const key = String(file.name || file.id || '').trim().toLowerCase();
    const existing = byName.get(key);
    if (!existing) {
      byName.set(key, file);
      continue;
    }
    const existingMs = Date.parse(existing.modifiedTime || '') || 0;
    const candidateMs = Date.parse(file.modifiedTime || '') || 0;
    if (
      candidateMs > existingMs ||
      (candidateMs === existingMs && String(file.id || '') < String(existing.id || ''))
    ) {
      byName.set(key, file);
    }
  }
  return Array.from(byName.values()).sort((a, b) => {
    const aMs = Date.parse(a.modifiedTime || '') || 0;
    const bMs = Date.parse(b.modifiedTime || '') || 0;
    if (bMs !== aMs) return bMs - aMs;
    const nameCmp = String(a.name || '').localeCompare(String(b.name || ''));
    if (nameCmp !== 0) return nameCmp;
    return String(a.id || '').localeCompare(String(b.id || ''));
  });
}

/**
 * Wraps upstream fetch with AbortController timeout so hung upstream calls fail cleanly.
 */
async function fetchWithTimeout(doFetch, url, init = {}, timeoutMs = DEFAULT_UPSTREAM_TIMEOUT_MS) {
  if (!timeoutMs || timeoutMs <= 0) {
    return await doFetch(url, init);
  }
  const controller = new AbortController();
  const timer = setTimeout(() => {
    const err = new Error(`Upstream request timed out after ${timeoutMs}ms`);
    err.name = 'TimeoutError';
    controller.abort(err);
  }, timeoutMs);
  try {
    return await doFetch(url, { ...init, signal: controller.signal });
  } catch (err) {
    if (controller.signal.aborted || err?.name === 'AbortError' || err?.name === 'TimeoutError') {
      const timeoutErr = new Error(`Upstream request timed out after ${timeoutMs}ms`);
      timeoutErr.name = 'TimeoutError';
      throw timeoutErr;
    }
    throw err;
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Encodes a multipart/related body for Google Drive v3 uploads.
 */
function buildMultipartRelatedBody(metadata, contentBytes, mimeType) {
  const safeMime = sanitizeMimeType(mimeType);
  const boundary = `bodock_bdm_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 10)}`;
  const encoder = new TextEncoder();
  const metaPart = encoder.encode(
    `--${boundary}\r\n` +
    `Content-Type: application/json; charset=UTF-8\r\n\r\n` +
    `${JSON.stringify(metadata)}\r\n` +
    `--${boundary}\r\n` +
    `Content-Type: ${safeMime}\r\n\r\n`
  );
  const closing = encoder.encode(`\r\n--${boundary}--\r\n`);

  const merged = new Uint8Array(metaPart.length + contentBytes.length + closing.length);
  merged.set(metaPart, 0);
  merged.set(contentBytes, metaPart.length);
  merged.set(closing, metaPart.length + contentBytes.length);

  return {
    boundary,
    contentType: `multipart/related; boundary=${boundary}`,
    body: merged,
  };
}

/**
 * Maps upstream Google Drive error statuses into standard BDM Cloud error responses.
 */
async function mapDriveError(resp, corsHeaders) {
  let upstreamMessage = `Google Drive API returned HTTP ${resp.status}`;
  let upstreamReason = '';
  try {
    const body = await resp.json();
    if (body?.error?.message) {
      upstreamMessage = String(body.error.message);
    }
    if (Array.isArray(body?.error?.errors) && body.error.errors[0]?.reason) {
      upstreamReason = String(body.error.errors[0].reason);
    }
  } catch {
    // Ignore JSON parse failures on upstream error bodies.
  }

  if (resp.status === 401) {
    return errorResponse(
      'UNAUTHORIZED',
      'Google OAuth access token is expired or invalid.',
      401,
      corsHeaders,
      { upstreamStatus: 401, ...(upstreamReason ? { upstreamReason } : {}) }
    );
  }
  if (resp.status === 403) {
    const quotaReasons = new Set(['storageQuotaExceeded', 'quotaExceeded']);
    const rateReasons = new Set(['rateLimitExceeded', 'userRateLimitExceeded', 'dailyLimitExceeded']);
    if (quotaReasons.has(upstreamReason)) {
      return errorResponse(
        'QUOTA_EXCEEDED',
        'Google Drive storage quota exceeded.',
        403,
        corsHeaders,
        { upstreamStatus: 403, upstreamReason }
      );
    }
    if (rateReasons.has(upstreamReason)) {
      const retryAfter = parseRetryAfterSeconds(resp.headers?.get?.('Retry-After'), 5);
      return errorResponse(
        'RATE_LIMITED',
        'Google Drive API rate limit exceeded. Please retry after backoff.',
        429,
        corsHeaders,
        { upstreamStatus: 403, upstreamReason, retryAfter },
        { 'Retry-After': String(retryAfter) }
      );
    }
    return errorResponse(
      'FORBIDDEN',
      'Insufficient Google Drive permissions (ensure drive.appdata scope is granted).',
      403,
      corsHeaders,
      { upstreamStatus: 403, ...(upstreamReason ? { upstreamReason } : {}) }
    );
  }
  if (resp.status === 404) {
    return errorResponse(
      'NOT_FOUND',
      'Requested BDM Cloud file was not found.',
      404,
      corsHeaders,
      { upstreamStatus: 404, ...(upstreamReason ? { upstreamReason } : {}) }
    );
  }
  if (resp.status === 429) {
    const retryAfter = parseRetryAfterSeconds(resp.headers?.get?.('Retry-After'), 5);
    return errorResponse(
      'RATE_LIMITED',
      'Google Drive API rate limit exceeded. Please retry later.',
      429,
      corsHeaders,
      { upstreamStatus: 429, retryAfter },
      { 'Retry-After': String(retryAfter) }
    );
  }
  if (resp.status === 503) {
    const retryAfter = parseRetryAfterSeconds(resp.headers?.get?.('Retry-After'), 5);
    return errorResponse(
      'SERVICE_UNAVAILABLE',
      'Google Drive service is temporarily unavailable.',
      503,
      corsHeaders,
      { upstreamStatus: 503, retryAfter },
      { 'Retry-After': String(retryAfter) }
    );
  }
  if (resp.status === 504) {
    const retryAfter = parseRetryAfterSeconds(resp.headers?.get?.('Retry-After'), 5);
    return errorResponse(
      'GATEWAY_TIMEOUT',
      'Google Drive request timed out.',
      504,
      corsHeaders,
      { upstreamStatus: 504, retryAfter },
      { 'Retry-After': String(retryAfter) }
    );
  }
  return errorResponse(
    'UPSTREAM_ERROR',
    'Upstream Google Drive API request failed.',
    502,
    corsHeaders,
    { upstreamStatus: resp.status }
  );
}

/**
 * Factory creating the BDM Cloud Worker fetch handler with injectable `fetchImpl`
 * for zero-network unit tests.
 */
const BDM_RATE_LIMIT_WINDOW_MS = 60_000;
const BDM_RATE_LIMIT_MAX = 120;
const BDM_MAX_RATE_LIMIT_CLIENTS = 1000;
const bdmRateLimitBuckets = new Map();

export function clearBdmCloudRateLimit() {
  bdmRateLimitBuckets.clear();
}

function resolveBdmClientKey(request) {
  const socketIp = (request.headers?.get?.('x-bodock-socket-ip') || '').trim();
  if (socketIp) return socketIp.slice(0, 128);
  const xff = (request.headers?.get?.('x-forwarded-for') || '').trim();
  if (xff) {
    const parts = xff.split(',').map((s) => s.trim()).filter(Boolean);
    if (parts.length > 0) return parts[parts.length - 1].slice(0, 128);
  }
  return 'unknown';
}

function checkBdmRateLimit(clientKey, nowMs, { windowMs = BDM_RATE_LIMIT_WINDOW_MS, maxRequests = BDM_RATE_LIMIT_MAX } = {}) {
  if (maxRequests <= 0) return { allowed: true, retryAfterSec: 0 };
  const key = String(clientKey || 'unknown').slice(0, 128);
  let bucket = bdmRateLimitBuckets.get(key);
  if (bucket && nowMs < bucket.resetAt) {
    bdmRateLimitBuckets.delete(key);
    bdmRateLimitBuckets.set(key, bucket);
  } else {
    if (bucket) bdmRateLimitBuckets.delete(key);
    if (bdmRateLimitBuckets.size >= BDM_MAX_RATE_LIMIT_CLIENTS) {
      for (const [k, b] of bdmRateLimitBuckets.entries()) {
        if (nowMs >= b.resetAt) bdmRateLimitBuckets.delete(k);
      }
      if (bdmRateLimitBuckets.size >= BDM_MAX_RATE_LIMIT_CLIENTS) {
        const oldestKey = bdmRateLimitBuckets.keys().next().value;
        if (oldestKey !== undefined) bdmRateLimitBuckets.delete(oldestKey);
      }
    }
    bucket = { count: 0, resetAt: nowMs + windowMs };
    bdmRateLimitBuckets.set(key, bucket);
  }
  bucket.count += 1;
  if (bucket.count > maxRequests) {
    const retryAfterSec = Math.max(1, Math.ceil((bucket.resetAt - nowMs) / 1000));
    return { allowed: false, retryAfterSec };
  }
  return { allowed: true, retryAfterSec: 0 };
}

export function createBdmCloudHandler({ fetchImpl, timeoutMs = DEFAULT_UPSTREAM_TIMEOUT_MS, rateLimit, now } = {}) {
  const rawFetch = (...args) => (fetchImpl || globalThis.fetch)(...args);
  const doFetch = (url, init = {}) => fetchWithTimeout(rawFetch, url, init, timeoutMs);
  const nowFn = typeof now === 'function' ? now : () => Date.now();
  const rateLimitCfg = rateLimit || {};

  return {
    async fetch(request, env = {}) {
      const url = new URL(request.url);
      const origin = request.headers.get('Origin') || '';
      const corsHeaders = buildCorsHeaders(origin, env);
      const pathname = url.pathname.replace(/\/+$/, '') || '/';

      // 1. CORS Preflight
      if (request.method === 'OPTIONS') {
        return new Response(null, {
          status: 204,
          headers: { 'X-Content-Type-Options': 'nosniff', ...corsHeaders },
        });
      }

      // 2. Public health check
      if (pathname === '/health' || pathname === '/api/bdm-cloud/health') {
        if (request.method !== 'GET') {
          return errorResponse('METHOD_NOT_ALLOWED', 'Only GET is allowed on /health.', 405, corsHeaders);
        }
        return jsonResponse(
          {
            ok: true,
            service: 'bodock-bdm-cloud-api',
            version: API_VERSION,
            authScheme: 'Bearer (Google OAuth drive.appdata)',
          },
          200,
          corsHeaders
        );
      }

      // 2.5 Per-IP rate limit on authenticated endpoints
      const rl = checkBdmRateLimit(resolveBdmClientKey(request), nowFn(), rateLimitCfg);
      if (!rl.allowed) {
        return errorResponse(
          'RATE_LIMITED',
          'Too many requests. Please retry later.',
          429,
          corsHeaders,
          { retryAfter: rl.retryAfterSec },
          { 'Retry-After': String(rl.retryAfterSec) }
        );
      }

      // 3. Route matching under /api/bdm-cloud/*
      if (!pathname.startsWith('/api/bdm-cloud/')) {
        return errorResponse('NOT_FOUND', `Unknown endpoint: ${pathname}`, 404, corsHeaders);
      }

      const token = extractBearerToken(request);
      if (!token) {
        return errorResponse(
          'UNAUTHORIZED',
          'Missing or invalid Authorization: Bearer <token> header.',
          401,
          corsHeaders
        );
      }

      const authHeaders = {
        Authorization: `Bearer ${token}`,
        Accept: 'application/json',
      };

      try {
        // 3a. GET /api/bdm-cloud/files | POST /api/bdm-cloud/files
        if (pathname === '/api/bdm-cloud/files') {
          if (request.method === 'GET') {
            return await handleListFiles(url, authHeaders, corsHeaders, doFetch);
          }
          if (request.method === 'POST') {
            return await handleUploadFile(request, authHeaders, corsHeaders, doFetch);
          }
          return errorResponse(
            'METHOD_NOT_ALLOWED',
            'Only GET and POST are allowed on /api/bdm-cloud/files.',
            405,
            corsHeaders
          );
        }

        // 3b. GET /api/bdm-cloud/files/:id
        const fileMatch = pathname.match(/^\/api\/bdm-cloud\/files\/([^/]+)$/);
        if (fileMatch) {
          if (request.method !== 'GET') {
            return errorResponse(
              'METHOD_NOT_ALLOWED',
              'Only GET is allowed on /api/bdm-cloud/files/:id.',
              405,
              corsHeaders
            );
          }
          let fileId;
          try {
            fileId = decodeURIComponent(fileMatch[1]);
          } catch {
            return errorResponse('BAD_REQUEST', 'Malformed percent-encoding in file ID.', 400, corsHeaders);
          }
          if (!isValidDriveFileId(fileId)) {
            return errorResponse('BAD_REQUEST', 'Invalid file ID format.', 400, corsHeaders);
          }
          return await handleGetFile(fileId, url, authHeaders, corsHeaders, doFetch);
        }

        // 3c. GET /api/bdm-cloud/tbp-links
        if (pathname === '/api/bdm-cloud/tbp-links') {
          if (request.method !== 'GET') {
            return errorResponse(
              'METHOD_NOT_ALLOWED',
              'Only GET is allowed on /api/bdm-cloud/tbp-links.',
              405,
              corsHeaders
            );
          }
          return await handleListTbpLinks(url, authHeaders, corsHeaders, doFetch);
        }

        // 3d. GET /api/bdm-cloud/classes/:school/:classId/shared
        const classMatch = pathname.match(/^\/api\/bdm-cloud\/classes\/([^/]+)\/([^/]+)\/shared$/);
        if (classMatch) {
          if (request.method !== 'GET') {
            return errorResponse(
              'METHOD_NOT_ALLOWED',
              'Only GET is allowed on /api/bdm-cloud/classes/:school/:classId/shared.',
              405,
              corsHeaders
            );
          }
          let school;
          let classId;
          try {
            school = decodeURIComponent(classMatch[1]).trim().toLowerCase();
            classId = decodeURIComponent(classMatch[2]).trim();
          } catch {
            return errorResponse('BAD_REQUEST', 'Malformed percent-encoding in path parameters.', 400, corsHeaders);
          }
          if (!SCHOOL_ID_RE.test(school) || !CLASS_ID_RE.test(classId)) {
            return errorResponse(
              'BAD_REQUEST',
              'Invalid school or classId path parameter.',
              400,
              corsHeaders
            );
          }
          return await handleClassSharedFiles(school, classId, url, env, authHeaders, corsHeaders, doFetch);
        }

        return errorResponse('NOT_FOUND', `Unknown endpoint: ${pathname}`, 404, corsHeaders);
      } catch (err) {
        console.error('[bdm_cloud] upstream error:', { name: err?.name || 'Error', code: err?.code || null, message: String(err?.message || '').slice(0, 200) });
        if (err?.name === 'TimeoutError' || err?.name === 'AbortError') {
          return errorResponse(
            'GATEWAY_TIMEOUT',
            'Upstream storage request timed out.',
            504,
            corsHeaders,
            { reason: 'upstream_timeout', retryAfter: 5 },
            { 'Retry-After': '5' }
          );
        }
        return errorResponse(
          'UPSTREAM_ERROR',
          'Failed to communicate with upstream storage service.',
          502,
          corsHeaders,
          { reason: 'upstream_request_failed' }
        );
      }
    },
  };
}

async function handleListFiles(url, authHeaders, corsHeaders, doFetch) {
  const spaceParam = (url.searchParams.get('space') || 'appDataFolder').trim();
  const allowedSpaces = new Set(['appDataFolder', 'drive']);
  if (!allowedSpaces.has(spaceParam)) {
    return errorResponse(
      'BAD_REQUEST',
      'Invalid space parameter. Supported values: appDataFolder, drive.',
      400,
      corsHeaders
    );
  }

  const rawPageSize = url.searchParams.get('pageSize');
  let pageSize = 50;
  if (rawPageSize !== null && rawPageSize !== '') {
    const parsed = Number(rawPageSize);
    if (!Number.isInteger(parsed) || parsed < 1 || parsed > 100) {
      return errorResponse('BAD_REQUEST', 'pageSize must be an integer between 1 and 100.', 400, corsHeaders);
    }
    pageSize = parsed;
  }

  const kindFilter = (url.searchParams.get('kind') || 'all').trim().toLowerCase();
  const nameQuery = (url.searchParams.get('q') || '').trim().slice(0, 256);
  const pageToken = (url.searchParams.get('pageToken') || '').trim().slice(0, 1024);

  const clauses = ['trashed=false'];
  if (nameQuery) {
    clauses.push(`name contains '${escapeDriveQueryLiteral(nameQuery)}'`);
  }

  const params = new URLSearchParams({
    spaces: spaceParam,
    q: clauses.join(' and '),
    fields: `nextPageToken,files(${DRIVE_FILE_FIELDS})`,
    pageSize: String(pageSize),
    orderBy: 'modifiedTime desc',
  });
  if (pageToken) {
    params.set('pageToken', pageToken);
  }

  const resp = await doFetch(`${DRIVE_API_BASE}/files?${params.toString()}`, {
    method: 'GET',
    headers: authHeaders,
  });

  if (!resp.ok) {
    return await mapDriveError(resp, corsHeaders);
  }

  const data = await resp.json();
  const rawFiles = Array.isArray(data?.files) ? data.files : [];
  let files = rawFiles.map((f) => classifyAndEnrichFile(f, spaceParam));

  if (kindFilter && kindFilter !== 'all') {
    if (kindFilter === 'bdm') {
      files = files.filter((f) => f.kind.startsWith('bdm-'));
    } else {
      files = files.filter((f) => f.kind === kindFilter);
    }
  }

  const dedupeMode = (url.searchParams.get('dedupe') || '').trim().toLowerCase();
  if (dedupeMode === 'latest') {
    files = deduplicateFilesByLatest(files);
  }

  return jsonResponse(
    {
      ok: true,
      space: spaceParam,
      count: files.length,
      files,
      nextPageToken: data?.nextPageToken || null,
    },
    200,
    corsHeaders
  );
}

async function handleGetFile(fileId, url, authHeaders, corsHeaders, doFetch) {
  const alt = (url.searchParams.get('alt') || 'meta').trim().toLowerCase();
  const download = url.searchParams.get('download') === '1' || url.searchParams.get('download') === 'true';

  if (alt === 'media' || download) {
    const mediaResp = await doFetch(
      `${DRIVE_API_BASE}/files/${encodeURIComponent(fileId)}?alt=media`,
      { method: 'GET', headers: { Authorization: authHeaders.Authorization } }
    );
    if (!mediaResp.ok) {
      return await mapDriveError(mediaResp, corsHeaders);
    }
    const rawContentType = sanitizeMimeType(mediaResp.headers.get('Content-Type'));
    const lowerMime = rawContentType.split(';')[0].trim().toLowerCase();
    const activeBrowserMimes = new Set([
      'text/html',
      'application/xhtml+xml',
      'image/svg+xml',
      'text/xml',
      'application/xml',
      'text/xsl',
      'application/xslt+xml',
      'text/javascript',
      'application/javascript',
      'application/x-javascript',
      'text/ecmascript',
      'application/ecmascript',
    ]);
    const contentType = activeBrowserMimes.has(lowerMime)
      ? 'application/octet-stream'
      : rawContentType;
    const outHeaders = {
      'Content-Type': contentType,
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'; sandbox",
      ...corsHeaders,
    };
    if (download) {
      const requestedName = url.searchParams.get('filename') || `${fileId}`;
      outHeaders['Content-Disposition'] = buildContentDisposition(requestedName, fileId);
    }
    return new Response(mediaResp.body, { status: 200, headers: outHeaders });
  }

  if (alt !== 'meta') {
    return errorResponse('BAD_REQUEST', 'alt parameter must be "meta" or "media".', 400, corsHeaders);
  }

  const metaParams = new URLSearchParams({ fields: DRIVE_FILE_FIELDS });
  const metaResp = await doFetch(
    `${DRIVE_API_BASE}/files/${encodeURIComponent(fileId)}?${metaParams.toString()}`,
    { method: 'GET', headers: authHeaders }
  );
  if (!metaResp.ok) {
    return await mapDriveError(metaResp, corsHeaders);
  }

  const rawFile = await metaResp.json();
  const file = classifyAndEnrichFile(rawFile, 'appDataFolder');
  return jsonResponse({ ok: true, file }, 200, corsHeaders);
}

async function handleUploadFile(request, authHeaders, corsHeaders, doFetch) {
  const contentType = (request.headers.get('Content-Type') || '').toLowerCase();
  let fileName = '';
  let mimeType = 'application/octet-stream';
  let description = undefined;
  let appProperties = undefined;
  let contentBytes = null;

  const MAX_REQUEST_BODY_BYTES = MAX_UPLOAD_BYTES + 262144;
  const rawContentLenHeader = request.headers?.get?.('content-length');
  if (rawContentLenHeader !== null && rawContentLenHeader !== undefined && rawContentLenHeader !== '') {
    const trimmedLen = String(rawContentLenHeader).trim();
    if (!/^\d+$/.test(trimmedLen)) {
      return errorResponse('BAD_REQUEST', 'Invalid Content-Length header.', 400, corsHeaders);
    }
    const rawContentLen = Number(trimmedLen);
    if (!Number.isSafeInteger(rawContentLen) || rawContentLen < 0) {
      return errorResponse('BAD_REQUEST', 'Invalid Content-Length header.', 400, corsHeaders);
    }
    if (rawContentLen > MAX_REQUEST_BODY_BYTES) {
      return errorResponse(
        'PAYLOAD_TOO_LARGE',
        `File exceeds maximum allowed size (${MAX_UPLOAD_BYTES} bytes).`,
        413,
        corsHeaders
      );
    }
  }

  let boundedBytes = null;
  if (request.body && typeof request.body.getReader === 'function') {
    const reader = request.body.getReader();
    const chunks = [];
    let total = 0;
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        if (!value) continue;
        total += value.byteLength;
        if (total > MAX_REQUEST_BODY_BYTES) {
          await reader.cancel().catch(() => {});
          return errorResponse(
            'PAYLOAD_TOO_LARGE',
            `File exceeds maximum allowed size (${MAX_UPLOAD_BYTES} bytes).`,
            413,
            corsHeaders
          );
        }
        chunks.push(value);
      }
    } finally {
      try {
        reader.releaseLock();
      } catch {
        // ignore
      }
    }
    boundedBytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      boundedBytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
  }

  if (contentType.includes('multipart/form-data')) {
    let form;
    try {
      const formReq = boundedBytes
        ? new Request(request.url || 'https://bodock.local/upload', {
            method: 'POST',
            headers: request.headers,
            body: boundedBytes,
          })
        : request;
      form = await formReq.formData();
    } catch {
      return errorResponse('BAD_REQUEST', 'Invalid multipart/form-data payload.', 400, corsHeaders);
    }
    const uploaded = form.get('file');
    if (!uploaded || typeof uploaded === 'string') {
      return errorResponse('BAD_REQUEST', 'Multipart field "file" (Blob/File) is required.', 400, corsHeaders);
    }
    if (typeof uploaded.size === 'number' && uploaded.size > MAX_UPLOAD_BYTES) {
      return errorResponse(
        'PAYLOAD_TOO_LARGE',
        `File exceeds maximum upload size of ${MAX_UPLOAD_BYTES} bytes.`,
        413,
        corsHeaders
      );
    }
    fileName = sanitizeFileName(String(form.get('name') || uploaded.name || ''));
    mimeType = sanitizeMimeType(String(form.get('mimeType') || uploaded.type || 'application/octet-stream'));
    const descField = form.get('description');
    if (typeof descField === 'string' && descField.trim()) {
      description = descField.trim().slice(0, 4096);
    }
    const appPropsField = form.get('appProperties');
    if (typeof appPropsField === 'string' && appPropsField.trim()) {
      let parsedProps;
      try {
        parsedProps = JSON.parse(appPropsField);
      } catch {
        return errorResponse('BAD_REQUEST', 'appProperties must be valid JSON object.', 400, corsHeaders);
      }
      if (!parsedProps || typeof parsedProps !== 'object' || Array.isArray(parsedProps)) {
        return errorResponse('BAD_REQUEST', 'appProperties must be valid JSON object.', 400, corsHeaders);
      }
      const entries = Object.entries(parsedProps);
      if (entries.length > 30) {
        return errorResponse('BAD_REQUEST', 'appProperties cannot exceed 30 entries.', 400, corsHeaders);
      }
      const cleanProps = Object.create(null);
      for (const [k, v] of entries) {
        if (k === '__proto__' || k === 'constructor' || k === 'prototype') {
          return errorResponse('BAD_REQUEST', 'Invalid key in appProperties.', 400, corsHeaders);
        }
        if (typeof v !== 'string') {
          return errorResponse('BAD_REQUEST', 'appProperties values must be strings.', 400, corsHeaders);
        }
        cleanProps[k.slice(0, 124)] = v.slice(0, 124);
      }
      appProperties = { ...cleanProps };
    }
    contentBytes = new Uint8Array(await uploaded.arrayBuffer());
  } else {
    let body;
    try {
      body = boundedBytes
        ? JSON.parse(new TextDecoder('utf-8').decode(boundedBytes))
        : await request.json();
    } catch {
      return errorResponse('BAD_REQUEST', 'Invalid JSON request body.', 400, corsHeaders);
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) {
      return errorResponse('BAD_REQUEST', 'JSON request body must be an object.', 400, corsHeaders);
    }
    fileName = sanitizeFileName(typeof body.name === 'string' ? body.name : '');
    mimeType = sanitizeMimeType(typeof body.mimeType === 'string' ? body.mimeType : 'application/octet-stream');
    if (typeof body.description === 'string' && body.description.trim()) {
      description = body.description.trim().slice(0, 4096);
    }
    if (body.appProperties !== undefined) {
      if (!body.appProperties || typeof body.appProperties !== 'object' || Array.isArray(body.appProperties)) {
        return errorResponse('BAD_REQUEST', 'appProperties must be a JSON object.', 400, corsHeaders);
      }
      const entries = Object.entries(body.appProperties);
      if (entries.length > 30) {
        return errorResponse('BAD_REQUEST', 'appProperties cannot exceed 30 entries.', 400, corsHeaders);
      }
      const cleanProps = Object.create(null);
      for (const [k, v] of entries) {
        if (k === '__proto__' || k === 'constructor' || k === 'prototype') {
          return errorResponse('BAD_REQUEST', 'Invalid key in appProperties.', 400, corsHeaders);
        }
        if (typeof v !== 'string') {
          return errorResponse('BAD_REQUEST', 'appProperties values must be strings.', 400, corsHeaders);
        }
        cleanProps[k.slice(0, 124)] = v.slice(0, 124);
      }
      appProperties = { ...cleanProps };
    }
    const encoding = String(body.encoding || 'utf8').trim().toLowerCase();
    const rawContent = body.content;
    if (typeof rawContent !== 'string') {
      return errorResponse('BAD_REQUEST', 'Field "content" (string) is required.', 400, corsHeaders);
    }
    if (encoding === 'base64') {
      try {
        contentBytes = decodeBase64ToBytes(rawContent, { maxBytes: MAX_UPLOAD_BYTES });
      } catch (err) {
        if (err?.code === 'PAYLOAD_TOO_LARGE') {
          return errorResponse(
            'PAYLOAD_TOO_LARGE',
            `File exceeds maximum upload size of ${MAX_UPLOAD_BYTES} bytes.`,
            413,
            corsHeaders
          );
        }
        return errorResponse('BAD_REQUEST', 'Invalid base64 content.', 400, corsHeaders);
      }
    } else if (encoding === 'utf8') {
      if (new TextEncoder().encode(rawContent).byteLength > MAX_UPLOAD_BYTES) {
        return errorResponse(
          'PAYLOAD_TOO_LARGE',
          `File exceeds maximum upload size of ${MAX_UPLOAD_BYTES} bytes.`,
          413,
          corsHeaders
        );
      }
      contentBytes = new TextEncoder().encode(rawContent);
    } else {
      return errorResponse('BAD_REQUEST', 'Unsupported encoding. Use "utf8" or "base64".', 400, corsHeaders);
    }
  }

  if (!fileName || fileName.length > 255) {
    return errorResponse('BAD_REQUEST', 'Field "name" (1..255 chars) is required.', 400, corsHeaders);
  }
  if (contentBytes.byteLength > MAX_UPLOAD_BYTES) {
    return errorResponse(
      'PAYLOAD_TOO_LARGE',
      `File exceeds maximum upload size of ${MAX_UPLOAD_BYTES} bytes.`,
      413,
      corsHeaders
    );
  }

  const reqUrl = new URL(request.url);
  const onConflict = (reqUrl.searchParams.get('onConflict') || 'allow').trim().toLowerCase();
  let existingFileId = (reqUrl.searchParams.get('fileId') || '').trim();
  if (existingFileId && !isValidDriveFileId(existingFileId)) {
    return errorResponse('BAD_REQUEST', 'Invalid fileId query parameter.', 400, corsHeaders);
  }

  if (!existingFileId && onConflict === 'replace') {
    const findParams = new URLSearchParams({
      spaces: 'appDataFolder',
      q: `name='${escapeDriveQueryLiteral(fileName)}' and trashed=false`,
      fields: 'files(id,name,modifiedTime)',
      pageSize: '10',
      orderBy: 'modifiedTime desc',
    });
    const findResp = await doFetch(`${DRIVE_API_BASE}/files?${findParams.toString()}`, {
      method: 'GET',
      headers: authHeaders,
    });
    if (!findResp.ok) {
      return await mapDriveError(findResp, corsHeaders);
    }
    const foundData = await findResp.json();
    const candidates = Array.isArray(foundData?.files) ? foundData.files : [];
    if (candidates.length > 0) {
      const winner = deduplicateFilesByLatest(candidates)[0];
      if (winner?.id) existingFileId = String(winner.id);
    }
  }

  const isUpdate = Boolean(existingFileId);
  const metadata = isUpdate
    ? { name: fileName, mimeType }
    : { name: fileName, mimeType, parents: ['appDataFolder'] };
  if (description !== undefined) metadata.description = description;
  if (appProperties !== undefined) metadata.appProperties = appProperties;

  const multipart = buildMultipartRelatedBody(metadata, contentBytes, mimeType);
  const uploadParams = new URLSearchParams({
    uploadType: 'multipart',
    fields: DRIVE_FILE_FIELDS,
  });

  const targetUrl = isUpdate
    ? `${DRIVE_UPLOAD_API_BASE}/files/${encodeURIComponent(existingFileId)}?${uploadParams.toString()}`
    : `${DRIVE_UPLOAD_API_BASE}/files?${uploadParams.toString()}`;

  const resp = await doFetch(targetUrl, {
    method: isUpdate ? 'PATCH' : 'POST',
    headers: {
      Authorization: authHeaders.Authorization,
      'Content-Type': multipart.contentType,
      Accept: 'application/json',
    },
    body: multipart.body,
  });

  if (!resp.ok) {
    return await mapDriveError(resp, corsHeaders);
  }

  const created = await resp.json();
  const file = classifyAndEnrichFile(created, 'appDataFolder');
  return jsonResponse({ ok: true, file, replaced: isUpdate }, isUpdate ? 200 : 201, corsHeaders);
}

const TBP_MEDIA_CONCURRENCY = 4;
const TBP_MEDIA_BUDGET_MS = 12_000;
const MAX_TBP_DESCRIPTOR_BYTES = 64 * 1024;

async function readResponseTextCapped(resp, maxBytes = MAX_TBP_DESCRIPTOR_BYTES) {
  if (resp?.body && typeof resp.body.getReader === 'function') {
    const reader = resp.body.getReader();
    const chunks = [];
    let total = 0;
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        if (!value) continue;
        total += value.byteLength;
        if (total > maxBytes) {
          await reader.cancel().catch(() => {});
          return { text: null, tooLarge: true };
        }
        chunks.push(value);
      }
    } finally {
      reader.releaseLock();
    }
    const merged = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      merged.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return { text: new TextDecoder('utf-8').decode(merged), tooLarge: false };
  }
  const text = await resp.text();
  if (new TextEncoder().encode(text).byteLength > maxBytes) {
    return { text: null, tooLarge: true };
  }
  return { text, tooLarge: false };
}

async function handleListTbpLinks(url, authHeaders, corsHeaders, doFetch) {
  const resolveMedia = url.searchParams.get('resolveMedia') !== 'false';
  const pageToken = (url.searchParams.get('pageToken') || '').trim().slice(0, 1024);
  const params = new URLSearchParams({
    spaces: 'appDataFolder',
    q: "(name contains '.tbp' or mimeType='application/vnd.bodock.tbp') and trashed=false",
    fields: `nextPageToken,files(${DRIVE_FILE_FIELDS})`,
    pageSize: '50',
    orderBy: 'modifiedTime desc',
  });
  if (pageToken) {
    params.set('pageToken', pageToken);
  }

  const resp = await doFetch(`${DRIVE_API_BASE}/files?${params.toString()}`, {
    method: 'GET',
    headers: authHeaders,
  });
  if (!resp.ok) {
    return await mapDriveError(resp, corsHeaders);
  }

  const data = await resp.json();
  const rawFiles = Array.isArray(data?.files) ? data.files : [];
  const links = new Array(rawFiles.length);
  const warnings = [];
  const deadlineMs = Date.now() + TBP_MEDIA_BUDGET_MS;

  let cursor = 0;
  const workerCount = Math.min(TBP_MEDIA_CONCURRENCY, Math.max(1, rawFiles.length));

  async function worker() {
    while (cursor < rawFiles.length) {
      const idx = cursor++;
      const raw = rawFiles[idx];
      const enriched = classifyAndEnrichFile(raw, 'appDataFolder');
      let tbp = enriched.tbp;

      if (!tbp && resolveMedia && enriched.id) {
        const declaredSize = Number(raw?.size);
        if (Number.isFinite(declaredSize) && declaredSize > MAX_TBP_DESCRIPTOR_BYTES) {
          warnings.push({ fileId: enriched.id, reason: 'descriptor_too_large' });
        } else if (Date.now() >= deadlineMs) {
          warnings.push({ fileId: enriched.id, reason: 'resolution_budget_exceeded' });
        } else {
          try {
            const mediaResp = await doFetch(
              `${DRIVE_API_BASE}/files/${encodeURIComponent(enriched.id)}?alt=media`,
              { method: 'GET', headers: { Authorization: authHeaders.Authorization } }
            );
            if (mediaResp.ok) {
              const { text, tooLarge } = await readResponseTextCapped(mediaResp, MAX_TBP_DESCRIPTOR_BYTES);
              if (tooLarge) {
                warnings.push({ fileId: enriched.id, reason: 'descriptor_too_large' });
              } else if (text !== null) {
                tbp = parseTbpDescriptor(text, enriched.name);
              }
            } else {
              await mediaResp.body?.cancel?.().catch(() => {});
              warnings.push({ fileId: enriched.id, reason: `HTTP ${mediaResp.status}` });
            }
          } catch (err) {
            const isTimeout = err?.name === 'TimeoutError' || err?.name === 'AbortError';
            warnings.push({
              fileId: enriched.id,
              reason: isTimeout ? 'timeout' : 'fetch_failed',
            });
          }
        }
      }

      links[idx] = {
        id: enriched.id,
        fileName: enriched.name,
        title: tbp ? tbp.title : enriched.name.replace(/\.tbp$/i, ''),
        url: tbp ? tbp.url : null,
        pageTurnMode: tbp ? tbp.pageTurnMode : null,
        modifiedTime: enriched.modifiedTime,
        space: 'appDataFolder',
      };
    }
  }

  await Promise.all(Array.from({ length: workerCount }, () => worker()));

  return jsonResponse(
    {
      ok: true,
      count: links.length,
      links,
      nextPageToken: data?.nextPageToken || null,
      ...(warnings.length > 0 ? { partialFailure: true, warnings } : {}),
    },
    200,
    corsHeaders
  );
}

async function handleClassSharedFiles(school, classId, url, env, authHeaders, corsHeaders, doFetch) {
  const includeNotes = url.searchParams.get('includeNotes') === '1' || url.searchParams.get('includeNotes') === 'true';
  const pageToken = (url.searchParams.get('pageToken') || '').trim().slice(0, 1024);
  const escapedSchool = escapeDriveQueryLiteral(school);
  const escapedClass = escapeDriveQueryLiteral(classId);

  const q =
    `appProperties has { key='bodockSchool' and value='${escapedSchool}' } ` +
    `and appProperties has { key='bodockClassId' and value='${escapedClass}' } ` +
    `and trashed=false`;

  const params = new URLSearchParams({
    spaces: 'appDataFolder',
    q,
    fields: `nextPageToken,files(${DRIVE_FILE_FIELDS})`,
    pageSize: '50',
    orderBy: 'modifiedTime desc',
  });
  if (pageToken) {
    params.set('pageToken', pageToken);
  }

  const resp = await doFetch(`${DRIVE_API_BASE}/files?${params.toString()}`, {
    method: 'GET',
    headers: authHeaders,
  });
  if (!resp.ok) {
    return await mapDriveError(resp, corsHeaders);
  }

  const data = await resp.json();
  const rawFiles = Array.isArray(data?.files) ? data.files : [];
  const files = rawFiles.map((f) => classifyAndEnrichFile(f, 'appDataFolder'));

  let notes = [];
  let notesStatus = includeNotes ? 'empty' : 'skipped';
  let partialFailure = false;
  if (includeNotes) {
    const rtdbBase = String(env?.RTDB_BASE_URL || DEFAULT_RTDB_BASE_URL).replace(/\/+$/, '');
    const roomKey = encodeURIComponent(`${school}_${classId}`);
    try {
      const notesResp = await doFetch(`${rtdbBase}/cloud_notes/${roomKey}.json`, {
        method: 'GET',
        headers: { Accept: 'application/json' },
      });
      if (notesResp.ok) {
        const { text: notesText, tooLarge: notesTooLarge } = await readResponseTextCapped(
          notesResp,
          512 * 1024
        );
        if (notesTooLarge) {
          notesStatus = 'error';
          partialFailure = true;
        } else {
        const notesData = JSON.parse(notesText);
        if (notesData && typeof notesData === 'object') {
          const hasEnvelopeKeys =
            Object.prototype.hasOwnProperty.call(notesData, 'items') ||
            Object.prototype.hasOwnProperty.call(notesData, 'tombstones') ||
            Object.prototype.hasOwnProperty.call(notesData, 'updatedAt');
          const rawList = Array.isArray(notesData)
            ? notesData
            : (Array.isArray(notesData.items)
              ? notesData.items
              : (notesData.items && typeof notesData.items === 'object'
                ? Object.values(notesData.items)
                : (hasEnvelopeKeys ? [] : Object.values(notesData))));
          notes = rawList.filter(Boolean);
          notesStatus = notes.length > 0 ? 'ok' : 'empty';
        } else {
          notesStatus = 'empty';
        }
        }
      } else {
        await notesResp.body?.cancel?.().catch(() => {});
        notesStatus = 'error';
        partialFailure = true;
      }
    } catch {
      // Non-fatal: RTDB notes are optional enrichment.
      notesStatus = 'error';
      partialFailure = true;
    }
  }

  return jsonResponse(
    {
      ok: true,
      school,
      classId,
      count: files.length,
      files,
      notes,
      notesStatus,
      nextPageToken: data?.nextPageToken || null,
      ...(partialFailure ? { partialFailure: true } : {}),
    },
    200,
    corsHeaders
  );
}

export default createBdmCloudHandler();
