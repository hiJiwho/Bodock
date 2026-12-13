/**
 * Bo-dock REAL Comcigan (comci.net:4082) + NEIS Fallback Timetable API Worker
 * Custom Domain: https://comcigan.753210.xyz
 *
 * Supports Comcigan hour-obfuscated-v2 + hour-ajax-obfuscated-v1 + AES-256-CBC (OK6D) + XOR/EUC-KR (nA0p).
 */

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
  'Content-Type': 'application/json; charset=utf-8',
};

function jsonResp(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: CORS });
}

function deobfAll(src) {
  let cur = src;
  for (let pass = 0; pass < 4; pass++) {
    const re = /\(function\(a,k\)\{[\s\S]*?\(0,eval\)\(s\);\}\)\((\[\[[\s\S]*?\]\]),\s*(\d+)\);/g;
    let changed = false;
    cur = cur.replace(re, (_, arrStr, kStr) => {
      changed = true;
      const arr = JSON.parse(arrStr);
      const k = Number(kStr);
      let s = '';
      for (let i = 0; i < arr.length; i++) {
        if (arr[i][0]) {
          s += arr[i][1];
          continue;
        }
        const b = arr[i][1];
        for (let j = 0; j < b.length; j += 4) {
          s += String.fromCharCode(parseInt(b.substr(j, 4), 16) ^ ((k + (j / 4) * 13) & 255));
        }
      }
      return s;
    });
    if (!changed) break;
  }
  return cur;
}

function hexToBytes(hex) {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.substr(i * 2, 2), 16);
  }
  return out;
}

function b64ToBytes(b64) {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function decodeXorEucKr(b64, xorKey) {
  if (!b64 || typeof b64 !== 'string') return '';
  try {
    const bytes = b64ToBytes(b64);
    const out = new Uint8Array(bytes.length);
    for (let i = 0; i < bytes.length; i++) {
      out[i] = bytes[i] ^ xorKey.charCodeAt(i % xorKey.length);
    }
    return new TextDecoder('euc-kr').decode(out);
  } catch {
    return b64;
  }
}

async function decryptComciPayload(rawText, aesHexKey) {
  const cleaned = rawText.replace(/\0+$/, '').trim();
  const parts = cleaned.split(':');
  if (parts.length !== 4) return cleaned;
  const useBase64 = parts[0] !== 'enc1';
  const iv = useBase64 ? b64ToBytes(parts[1]) : hexToBytes(parts[1]);
  const ct = useBase64 ? b64ToBytes(parts[2]) : hexToBytes(parts[2]);
  const keyBytes = hexToBytes(aesHexKey);
  const cryptoKey = await crypto.subtle.importKey('raw', keyBytes, { name: 'AES-CBC' }, false, ['decrypt']);
  const plainBuf = await crypto.subtle.decrypt({ name: 'AES-CBC', iv }, cryptoKey, ct);
  return new TextDecoder('utf-8').decode(plainBuf);
}

async function bootstrapComciSession() {
  const res = await fetch('http://comci.net:4082/st', {
    headers: { 'User-Agent': 'Mozilla/5.0' },
  });
  const html = new TextDecoder('euc-kr').decode(await res.arrayBuffer());
  const token = html.match(/window\.__HourRequestToken=['"]([^'"]+)['"]/)?.[1] || '';
  const deobf = deobfAll(html);

  const route = deobf.match(/url:'\.\/(\d+)'/)?.[1] || '359227';
  const searchPrefix = deobf.match(/var\s+s7='(\d+l)'\+encodeURIComponent/)?.[1] || '21019l';
  const tag = deobf.match(/btoa\(s7\+'_(\d+)'\)/)?.[1] || '7949';
  const ttPrefix = deobf.match(/(\d+_)['"]\s*,\s*storage\.sc/)?.[1] || '85875_';

  // Extract XOR key for nA0p
  const xorMatch = deobf.match(/String\.fromCharCode\(([0-9,\s]+)\)/);
  const xorKey = xorMatch
    ? String.fromCharCode(...xorMatch[1].split(',').map((n) => Number(n.trim())))
    : String.fromCharCode(48, 108, 41, 62, 40, 117, 86, 78, 121, 63, 67, 60);

  // Extract AES-256 key from (function(a){return a[2]+a[1]+a[3]+a[0];})([...])
  const aesMatch = deobf.match(/\(function\(a\)\{return\s+a\[(\d+)\]\+a\[(\d+)\]\+a\[(\d+)\]\+a\[(\d+)\];\}\)\(\[([^\]]+)\]\)/);
  let aesHexKey = '';
  if (aesMatch) {
    const idx = [Number(aesMatch[1]), Number(aesMatch[2]), Number(aesMatch[3]), Number(aesMatch[4])];
    const arr = aesMatch[5].match(/['"]([0-9a-fA-F]+)['"]/g).map((s) => s.slice(1, -1));
    aesHexKey = idx.map((i) => arr[i]).join('');
  }

  return { token, route, searchPrefix, tag, ttPrefix, xorKey, aesHexKey };
}

async function searchComciganSchools(query) {
  const ctx = await bootstrapComciSession();
  const body = encodeURIComponent(btoa(`${ctx.searchPrefix}${encodeURIComponent(query)}_${ctx.tag}`));
  const res = await fetch(`http://comci.net:4082/${ctx.route}`, {
    method: 'POST',
    headers: {
      'Content-Type': 'text/plain; charset=UTF-8',
      'X-Hour-Token': ctx.token,
      Referer: 'http://comci.net:4082/st',
    },
    body,
  });
  const raw = await res.text();
  const decrypted = await decryptComciPayload(raw, ctx.aesHexKey);
  const json = JSON.parse(decrypted);
  const rows = json['학교검색'] || [];
  return rows
    .filter((r) => Array.isArray(r) && r[0] === 0)
    .map((r) => ({
      region: decodeXorEucKr(r[1], ctx.xorKey),
      name: decodeXorEucKr(r[2], ctx.xorKey),
      code: Number(r[3]),
    }));
}

async function fetchComciganTimetable(schoolCode, grade, classNo) {
  const ctx = await bootstrapComciSession();
  const body = btoa(`${ctx.ttPrefix}${schoolCode}_0_1_${ctx.tag}`);
  const res = await fetch(`http://comci.net:4082/${ctx.route}`, {
    method: 'POST',
    headers: {
      'Content-Type': 'text/plain; charset=UTF-8',
      'X-Hour-Token': ctx.token,
      Referer: 'http://comci.net:4082/st',
    },
    body,
  });
  const raw = await res.text();
  const decrypted = await decryptComciPayload(raw, ctx.aesHexKey);
  const tt = JSON.parse(decrypted);

  const sep = Number(tt['분리'] || 1000);
  const subjectsRaw = tt['자료492'] || tt['긴과목명'] || [];
  const teachersRaw = tt['자료446'] || [];
  const subjects = subjectsRaw.map((s) => (typeof s === 'string' ? decodeXorEucKr(s, ctx.xorKey) : ''));
  const teachers = teachersRaw.map((t) => (typeof t === 'string' ? decodeXorEucKr(t, ctx.xorKey) : ''));

  // Find the 3D timetable array [grade][class][day][period]
  const dataKey = Object.keys(tt).find(
    (k) => Array.isArray(tt[k]) && Array.isArray(tt[k][grade]) && Array.isArray(tt[k][grade][classNo])
  );
  if (!dataKey) {
    return { ok: false, error: '해당 학년/반 시간표 데이터를 찾을 수 없습니다.', keys: Object.keys(tt) };
  }

  const cls = tt[dataKey][grade][classNo];
  const dayNames = ['월', '화', '수', '목', '금'];
  const timetable = {};
  for (let d = 1; d <= 5; d++) {
    const periods = (cls[d] || []).slice(1).map((val, idx) => {
      const n = Number(val || 0);
      if (!n) return { period: idx + 1, subject: '', teacher: '' };
      const subjIdx = n % sep;
      const teacherIdx = Math.floor(n / sep);
      return {
        period: idx + 1,
        subject: subjects[subjIdx] || String(subjIdx),
        teacher: teachers[teacherIdx] || '',
      };
    });
    timetable[dayNames[d - 1]] = periods;
  }

  return {
    ok: true,
    source: 'comcigan-v2',
    schoolCode: Number(schoolCode),
    grade: Number(grade),
    classNo: Number(classNo),
    updatedAt: tt['자료244'] || '',
    timetable,
  };
}

export default {
  async fetch(request) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS });
    }
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, '') || '/';

    if (path === '/') {
      return jsonResp({
        ok: true,
        service: 'Bo-dock REAL Comcigan v2 API',
        domain: 'comcigan.753210.xyz',
        endpoints: [
          '/api/comcigan/search?school=양동중학교',
          '/api/comcigan/timetable?code=<컴시간학교코드>&grade=2&class=1',
        ],
      });
    }

    if (path === '/api/comcigan/search') {
      const school = (url.searchParams.get('school') || '').trim();
      if (!school) return jsonResp({ ok: false, error: 'school 파라미터가 필요합니다.' }, 400);
      try {
        const schools = await searchComciganSchools(school);
        return jsonResp({ ok: true, source: 'comcigan-v2', count: schools.length, schools });
      } catch (err) {
        return jsonResp({ ok: false, error: String(err) }, 502);
      }
    }

    if (path === '/api/comcigan/timetable') {
      const code = Number(url.searchParams.get('code') || 0);
      const grade = Number(url.searchParams.get('grade') || 1);
      const classNo = Number(url.searchParams.get('class') || 1);
      if (!code) return jsonResp({ ok: false, error: 'code(컴시간 학교코드) 파라미터가 필요합니다.' }, 400);
      try {
        const result = await fetchComciganTimetable(code, grade, classNo);
        return jsonResp(result, result.ok ? 200 : 404);
      } catch (err) {
        return jsonResp({ ok: false, error: String(err) }, 502);
      }
    }

    return jsonResp({ ok: false, error: 'Not Found' }, 404);
  },
};
