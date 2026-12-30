#!/usr/bin/env node
/**
 * Comcigan proxy health & endpoint diagnostic script (Node built-in fetch only).
 *
 * Usage:
 *   node scripts/check_comcigan_proxy.mjs
 *   node scripts/check_comcigan_proxy.mjs --base-url https://bodock.753210.xyz
 */

import { fileURLToPath } from 'node:url';

export const DEFAULT_BASE_URL = 'https://bodock.753210.xyz';

export const DEFAULT_ENDPOINTS = [
  { name: 'health', path: '/api/comcigan/health' },
  { name: 'search', path: '/api/comcigan/search?school=%EC%96%91%EB%8F%99%EC%A4%91%ED%95%99%EA%B5%90' },
  {
    name: 'by-school',
    path: '/api/comcigan/by-school?region=%EC%84%9C%EC%9A%B8&school=%EC%96%91%EB%8F%99%EC%A4%91%ED%95%99%EA%B5%90&grade=1&class=1&offset=0',
  },
  {
    name: 'by-neis',
    path: '/api/comcigan/by-neis?office=B10&neisCode=7081508&grade=1&class=1&offset=0',
  },
];

/**
 * Classifies a single HTTP response from the Comcigan proxy.
 */
export function evaluateProxyResponse({ status, contentType, body }) {
  const ct = String(contentType || '').toLowerCase();
  const trimmed = String(body || '').trimLeft();
  const looksHtml =
    ct.includes('text/html') ||
    ct.includes('application/xhtml') ||
    trimmed.toLowerCase().startsWith('<!doctype') ||
    trimmed.toLowerCase().startsWith('<html') ||
    trimmed.startsWith('<');

  let parsedJson = false;
  if (!looksHtml && trimmed.length > 0 && (trimmed.startsWith('{') || trimmed.startsWith('['))) {
    try {
      JSON.parse(trimmed);
      parsedJson = true;
    } catch {
      parsedJson = false;
    }
  }

  const ok = status >= 200 && status < 300 && parsedJson;
  let reason = 'OK (JSON)';
  if (status === 404 && looksHtml) {
    reason = 'FAIL: HTTP 404 HTML ("Page not found") — comcigan 함수 또는 hosting rewrite 미배포 의심';
  } else if (status === 404) {
    reason = 'FAIL: HTTP 404 Not Found';
  } else if (looksHtml) {
    reason = `FAIL: HTTP ${status} HTML/비-JSON 응답 (content-type: ${contentType || 'none'})`;
  } else if (status < 200 || status >= 300) {
    reason = `FAIL: HTTP ${status}`;
  } else if (!parsedJson) {
    reason = `FAIL: HTTP ${status} 이지만 유효한 JSON이 아님`;
  }

  return { ok, status, contentType: contentType || '', looksHtml, parsedJson, reason };
}

export async function checkComciganProxy({
  baseUrl = DEFAULT_BASE_URL,
  endpoints = DEFAULT_ENDPOINTS,
  fetchImpl = globalThis.fetch,
  timeoutMs = 10000,
} = {}) {
  const normalizedBase = baseUrl.replace(/\/+$/, '');
  const results = [];

  for (const ep of endpoints) {
    const url = `${normalizedBase}${ep.path}`;
    try {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), timeoutMs);
      const resp = await fetchImpl(url, {
        method: 'GET',
        headers: { Accept: 'application/json' },
        signal: controller.signal,
      }).finally(() => clearTimeout(timer));

      const body = await resp.text();
      const contentType = resp.headers.get('content-type') || '';
      const evalRes = evaluateProxyResponse({
        status: resp.status,
        contentType,
        body,
      });
      results.push({ name: ep.name, url, ...evalRes });
    } catch (err) {
      results.push({
        name: ep.name,
        url,
        ok: false,
        status: 0,
        contentType: '',
        looksHtml: false,
        parsedJson: false,
        reason: `FAIL: 요청 실패 (${err?.message || err})`,
      });
    }
  }

  const allOk = results.every((r) => r.ok);
  return { allOk, baseUrl: normalizedBase, results };
}

function parseCliArgs(argv) {
  let baseUrl = DEFAULT_BASE_URL;
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--base-url' && argv[i + 1]) {
      baseUrl = argv[i + 1];
      i += 1;
    } else if (argv[i].startsWith('--base-url=')) {
      baseUrl = argv[i].slice('--base-url='.length);
    }
  }
  return { baseUrl };
}

const isMain = process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1];
if (isMain) {
  const { baseUrl } = parseCliArgs(process.argv.slice(2));
  const summary = await checkComciganProxy({ baseUrl });
  console.log(`[check_comcigan_proxy] target: ${summary.baseUrl}`);
  for (const r of summary.results) {
    const tag = r.ok ? 'PASS' : 'FAIL';
    console.log(
      `  [${tag}] ${r.name} -> HTTP ${r.status} | content-type=${r.contentType || 'none'} | json=${r.parsedJson} | ${r.reason}`
    );
  }
  if (!summary.allOk) {
    console.error(
      '\n[check_comcigan_proxy] 컴시간 프록시 점검 실패. docs/COMCIGAN_PROXY_DEPLOY.md 절차를 확인해 주세요.'
    );
    process.exit(1);
  }
  console.log('\n[check_comcigan_proxy] 모든 컴시간 프록시 엔드포인트 정상 (JSON 2xx).');
  process.exit(0);
}
