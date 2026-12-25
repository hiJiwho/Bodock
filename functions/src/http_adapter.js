import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';

/**
 * Adapts a Web Fetch API handler `(Request, env) => Promise<Response>` to
 * Firebase Functions v2 `onRequest(req, res)` (Express-compatible req/res).
 */
export function adaptFetchHandler(handler, envProvider = () => process.env) {
  return async (req, res) => {
    try {
      const rawProto = (req.headers['x-forwarded-proto'] || req.protocol || 'https').toString().split(',')[0].trim().toLowerCase();
      const proto = rawProto === 'http' ? 'http' : 'https';
      const rawHost = (req.headers['x-forwarded-host'] || req.headers.host || 'bodock.753210.xyz').toString().split(',')[0].trim();
      const hostMatch = /^((?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(?:\.(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?))*)(?::(\d{1,5}))?$/.exec(rawHost);
      const hostPort = hostMatch && hostMatch[2] ? Number(hostMatch[2]) : null;
      const host = hostMatch && (hostPort === null || (hostPort >= 1 && hostPort <= 65535))
        ? rawHost
        : 'bodock.753210.xyz';
      const pathAndQuery = (req.originalUrl || req.url || '/').toString();
      const url = `${proto}://${host}${pathAndQuery.startsWith('/') ? pathAndQuery : '/' + pathAndQuery}`;

      const headers = new Headers();
      for (const [key, value] of Object.entries(req.headers || {})) {
        if (value === undefined) continue;
        if (key.toLowerCase() === 'x-bodock-socket-ip') continue;
        if (Array.isArray(value)) {
          for (const v of value) headers.append(key, String(v));
        } else {
          headers.set(key, String(value));
        }
      }
      const socketIp = String(req.ip || req.socket?.remoteAddress || '').trim();
      if (socketIp) {
        headers.set('x-bodock-socket-ip', socketIp);
      }

      const method = (req.method || 'GET').toUpperCase();
      let body;
      if (method !== 'GET' && method !== 'HEAD') {
        if (Buffer.isBuffer(req.rawBody)) {
          body = req.rawBody;
        } else if (typeof req.body === 'string' || Buffer.isBuffer(req.body)) {
          body = req.body;
        } else if (req.body !== undefined && req.body !== null) {
          body = JSON.stringify(req.body);
          if (!headers.has('content-type')) {
            headers.set('content-type', 'application/json; charset=utf-8');
          }
        }
      }

      const fetchRequest = new Request(url, { method, headers, body });
      const env = typeof envProvider === 'function' ? envProvider() : envProvider || {};
      const fetchResponse = await handler.fetch(fetchRequest, env);

      res.status(fetchResponse.status);
      fetchResponse.headers.forEach((val, key) => {
        res.setHeader(key, val);
      });

      if (fetchResponse.status === 204 || fetchResponse.status === 304) {
        res.end();
        return;
      }

      if (!fetchResponse.body) {
        res.end();
        return;
      }

      if (typeof res.write === 'function' && typeof res.on === 'function' && typeof Readable.fromWeb === 'function') {
        const nodeStream = Readable.fromWeb(fetchResponse.body);
        await pipeline(nodeStream, res);
        return;
      }

      const arrayBuffer = await fetchResponse.arrayBuffer();
      res.send(Buffer.from(arrayBuffer));
    } catch (err) {
      if (res.headersSent) {
        if (err?.code !== 'ERR_STREAM_PREMATURE_CLOSE') {
          console.error('[http_adapter] Stream error after headersSent:', {
            name: err?.name || 'Error',
            code: err?.code || null,
            message: String(err?.message || '').slice(0, 200),
          });
        }
        if (typeof res.end === 'function') res.end();
        return;
      }
      console.error('[http_adapter] Unhandled error:', {
        name: err?.name || 'Error',
        code: err?.code || null,
        message: String(err?.message || '').slice(0, 200),
      });
      res.setHeader('Cache-Control', 'no-store');
      res.setHeader('X-Content-Type-Options', 'nosniff');
      res.status(500).json({
        ok: false,
        error: 'INTERNAL_ERROR',
        message: 'Internal server error',
      });
    }
  };
}
