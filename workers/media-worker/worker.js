import { WorkerEntrypoint } from 'cloudflare:workers';

const JWKS_URL =
  'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
const UPLOAD_COOLDOWN_MS = 10_000; // 10s per-user cooldown per asset kind
const UID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const MEDIA_PATH_RE = /^\/media\/(banners|avatars)\/([A-Za-z0-9_-]{1,128})\.webp$/;
const ALLOWED_WEBP_CHUNKS = new Set(['VP8 ', 'VP8L', 'VP8X']);
const MAX_WEBP_DIMENSION = 2048;

const MEDIA_SECURITY_HEADERS = {
  'Content-Type': 'image/webp',
  'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy': "default-src 'none'",
  'Cross-Origin-Resource-Policy': 'cross-origin',
  'Cache-Control': 'public, max-age=300, s-maxage=300',
};

const ASSET_CONFIGS = {
  '/banner': { prefix: 'banners', maxBytes: 512_000 }, // 500 KB
  '/avatar': { prefix: 'avatars', maxBytes: 153_600 }, // 150 KB
};

let jwksCache = { keys: new Map(), expiresAt: 0, lastRefetchAt: 0 };

function logEvent(event, fields = {}, level = 'log') {
  const payload = JSON.stringify({ event, ...fields });
  if (level === 'error') {
    console.error(payload);
  } else {
    console.log(payload);
  }
}

function errorMessage(err) {
  return err instanceof Error ? err.message : String(err);
}

function parseMediaPath(pathname) {
  const match = MEDIA_PATH_RE.exec(pathname);
  if (!match) return null;
  const prefix = match[1];
  const id = match[2];
  return { prefix, id, key: `${prefix}/${id}.webp`, tag: `media:${prefix}:${id}` };
}

function normalizeEtag(value) {
  return value.trim().replace(/^W\//i, '');
}

function etagMatches(ifNoneMatch, etag) {
  if (!ifNoneMatch || !etag) return false;
  const target = normalizeEtag(etag);
  return ifNoneMatch
    .split(',')
    .map((part) => part.trim())
    .some((candidate) => candidate === '*' || normalizeEtag(candidate) === target);
}

function copyMediaHeaders(sourceHeaders, includeBodyHeaders = true) {
  const out = new Headers();
  for (const name of [
    'X-Content-Type-Options',
    'Content-Security-Policy',
    'Cross-Origin-Resource-Policy',
    'Cache-Control',
    'ETag',
  ]) {
    const val = sourceHeaders.get(name);
    if (val) out.set(name, val);
  }
  if (includeBodyHeaders) {
    const ct = sourceHeaders.get('Content-Type');
    if (ct) out.set('Content-Type', ct);
  }
  return out;
}

function resolvePublicBase(env, origin) {
  const configured = String(env.MEDIA_PUBLIC_BASE_URL || '')
    .trim()
    .replace(/\/+$/, '');
  if (!configured) {
    return { baseUrl: `${origin}/media`, isCustomDomain: false };
  }
  if (/\s|\\/.test(configured)) {
    return null;
  }
  let parsed;
  try {
    parsed = new URL(configured);
  } catch {
    return null;
  }
  if (
    parsed.protocol !== 'https:' ||
    !parsed.hostname ||
    parsed.username ||
    parsed.password ||
    parsed.search ||
    parsed.hash ||
    (parsed.port && parsed.port !== '443')
  ) {
    return null;
  }
  return { baseUrl: configured, isCustomDomain: true };
}

function base64UrlToBytes(input) {
  const normalized = input.replace(/-/g, '+').replace(/_/g, '/');
  const padded = normalized + '='.repeat((4 - (normalized.length % 4)) % 4);
  const raw = atob(padded);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) {
    out[i] = raw.charCodeAt(i);
  }
  return out;
}

function decodeJsonSegment(segment) {
  const text = new TextDecoder().decode(base64UrlToBytes(segment));
  return JSON.parse(text);
}

function parseMaxAgeSeconds(headerValue) {
  if (!headerValue) return 300;
  const match = headerValue.match(/max-age=(\d+)/i);
  if (!match) return 300;
  return Math.max(60, Math.min(3600, Number(match[1]) || 300));
}

async function getGoogleKey(kid) {
  const now = Date.now();
  if (jwksCache.expiresAt > now && jwksCache.keys.has(kid)) {
    return jwksCache.keys.get(kid);
  }
  if (jwksCache.expiresAt > now && now - jwksCache.lastRefetchAt < 10_000) {
    return null;
  }
  const res = await fetch(JWKS_URL, {
    method: 'GET',
    signal: AbortSignal.timeout(5000),
  });
  if (!res.ok) throw new Error('jwks_fetch_failed');
  const data = await res.json();
  if (!data || !Array.isArray(data.keys)) throw new Error('jwks_invalid');
  const nextKeys = new Map();
  for (const jwk of data.keys) {
    if (
      jwk &&
      typeof jwk.kid === 'string' &&
      jwk.kty === 'RSA' &&
      (!jwk.use || jwk.use === 'sig') &&
      (!jwk.alg || jwk.alg === 'RS256')
    ) {
      try {
        const cryptoKey = await crypto.subtle.importKey(
          'jwk',
          jwk,
          { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
          false,
          ['verify'],
        );
        nextKeys.set(jwk.kid, cryptoKey);
      } catch {
        continue;
      }
    }
  }
  const ttlSec = parseMaxAgeSeconds(res.headers.get('Cache-Control'));
  jwksCache = {
    keys: nextKeys,
    expiresAt: now + ttlSec * 1000,
    lastRefetchAt: now,
  };
  return nextKeys.get(kid) || null;
}

async function verifyFirebaseIdToken(authHeader, projectId) {
  if (!projectId || typeof projectId !== 'string') return null;
  if (!authHeader || !authHeader.startsWith('Bearer ')) return null;
  const token = authHeader.slice(7).trim();
  const parts = token.split('.');
  if (parts.length !== 3) return null;

  let header;
  let payload;
  let signature;
  try {
    header = decodeJsonSegment(parts[0]);
    payload = decodeJsonSegment(parts[1]);
    signature = base64UrlToBytes(parts[2]);
  } catch {
    return null;
  }

  if (!header || header.alg !== 'RS256' || typeof header.kid !== 'string') {
    return null;
  }
  const key = await getGoogleKey(header.kid);
  if (!key) return null;

  const signingInput = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  const ok = await crypto.subtle.verify(
    'RSASSA-PKCS1-v1_5',
    key,
    signature,
    signingInput,
  );
  if (!ok) return null;

  const nowSec = Math.floor(Date.now() / 1000);
  const expectedIss = `https://securetoken.google.com/${projectId}`;
  if (
    !payload ||
    payload.aud !== projectId ||
    payload.iss !== expectedIss ||
    typeof payload.sub !== 'string' ||
    !UID_RE.test(payload.sub) ||
    typeof payload.exp !== 'number' ||
    payload.exp <= nowSec ||
    typeof payload.iat !== 'number' ||
    payload.iat > nowSec + 60
  ) {
    return null;
  }
  if (typeof payload.auth_time === 'number' && payload.auth_time > nowSec + 60) {
    return null;
  }
  if (payload.firebase?.sign_in_provider === 'anonymous') {
    return null;
  }
  return payload.sub;
}

async function readBodyWithCap(request, maxBytes) {
  const reader = request.body?.getReader();
  if (!reader) return new Uint8Array(0);
  const chunks = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > maxBytes) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return merged;
}

function isStaticWebP(bytes) {
  if (!bytes || bytes.byteLength < 20) return false;
  const asc = (start, len) =>
    String.fromCharCode(...bytes.subarray(start, start + len));
  if (asc(0, 4) !== 'RIFF' || asc(8, 4) !== 'WEBP') return false;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (view.getUint32(4, true) + 8 !== bytes.byteLength) return false;

  const firstTag = asc(12, 4);
  if (!ALLOWED_WEBP_CHUNKS.has(firstTag)) return false;

  let offset = 12;
  let hasImageChunk = false;
  let canvasW = 0;
  let canvasH = 0;
  while (offset < bytes.byteLength) {
    if (offset + 8 > bytes.byteLength) return false;
    const tag = asc(offset, 4);
    const size = view.getUint32(offset + 4, true);
    const dataStart = offset + 8;
    const padded = size + (size & 1);
    if (dataStart + padded > bytes.byteLength) return false;
    if (tag === 'ANIM' || tag === 'ANMF') return false;

    if (tag === 'VP8X') {
      if (offset !== 12 || size !== 10) return false;
      if ((bytes[dataStart] & 0x02) !== 0) return false;
      canvasW =
        1 +
        (bytes[dataStart + 4] |
          (bytes[dataStart + 5] << 8) |
          (bytes[dataStart + 6] << 16));
      canvasH =
        1 +
        (bytes[dataStart + 7] |
          (bytes[dataStart + 8] << 8) |
          (bytes[dataStart + 9] << 16));
      if (
        canvasW < 1 ||
        canvasH < 1 ||
        canvasW > MAX_WEBP_DIMENSION ||
        canvasH > MAX_WEBP_DIMENSION
      ) {
        return false;
      }
    } else if (tag === 'VP8 ') {
      if (size < 10) return false;
      if (
        bytes[dataStart + 3] !== 0x9d ||
        bytes[dataStart + 4] !== 0x01 ||
        bytes[dataStart + 5] !== 0x2a
      ) {
        return false;
      }
      const w = (bytes[dataStart + 6] | (bytes[dataStart + 7] << 8)) & 0x3fff;
      const h = (bytes[dataStart + 8] | (bytes[dataStart + 9] << 8)) & 0x3fff;
      if (
        w < 1 ||
        h < 1 ||
        w > MAX_WEBP_DIMENSION ||
        h > MAX_WEBP_DIMENSION
      ) {
        return false;
      }
      hasImageChunk = true;
    } else if (tag === 'VP8L') {
      if (size < 5 || bytes[dataStart] !== 0x2f) return false;
      const bits = view.getUint32(dataStart + 1, true);
      const w = (bits & 0x3fff) + 1;
      const h = ((bits >>> 14) & 0x3fff) + 1;
      if (
        w < 1 ||
        h < 1 ||
        w > MAX_WEBP_DIMENSION ||
        h > MAX_WEBP_DIMENSION
      ) {
        return false;
      }
      hasImageChunk = true;
    }

    offset = dataStart + padded;
  }

  return hasImageChunk;
}

function jsonResponse(body, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'",
      ...extraHeaders,
    },
  });
}

export class MediaOrigin extends WorkerEntrypoint {
  async fetch(request) {
    if (request.method !== 'GET') {
      return jsonResponse({ ok: false, error: 'method_not_allowed' }, 405);
    }
    const url = new URL(request.url);
    const parsed = parseMediaPath(url.pathname);
    if (!parsed) {
      return jsonResponse({ ok: false, error: 'not_found' }, 404);
    }
    const object = await this.env.MEDIA_BUCKET.get(parsed.key);
    if (!object) {
      return jsonResponse({ ok: false, error: 'not_found' }, 404, {
        'Cache-Control': 'public, max-age=30, s-maxage=30',
        'Cache-Tag': parsed.tag,
      });
    }
    return new Response(object.body, {
      status: 200,
      headers: {
        ...MEDIA_SECURITY_HEADERS,
        'Cache-Tag': parsed.tag,
        ETag: object.httpEtag,
      },
    });
  }
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (request.method === 'GET' && url.pathname === '/health') {
      return jsonResponse({ ok: true, service: 'omnime-media-worker' });
    }

    if (url.pathname.startsWith('/media/')) {
      if (resolvePublicBase(env, url.origin)?.isCustomDomain) {
        return jsonResponse({ ok: false, error: 'not_found' }, 404);
      }
      if (request.method !== 'GET' && request.method !== 'HEAD') {
        return jsonResponse({ ok: false, error: 'method_not_allowed' }, 405);
      }
      const parsed = parseMediaPath(url.pathname);
      if (!parsed) {
        return jsonResponse({ ok: false, error: 'not_found' }, 404);
      }
      const cacheKey = `${url.origin}${url.pathname}`;
      const subReq = new Request(cacheKey, { method: 'GET' });
      let originRes;
      try {
        originRes = await ctx.exports.MediaOrigin.fetch(subReq, {
          cf: { cacheKey },
        });
      } catch (err) {
        logEvent('media_origin_failed', { asset: parsed.prefix, error: errorMessage(err) }, 'error');
        return jsonResponse({ ok: false, error: 'storage_unavailable' }, 502);
      }

      if (originRes.status === 200 && etagMatches(request.headers.get('If-None-Match'), originRes.headers.get('ETag'))) {
        if (originRes.body) ctx.waitUntil(originRes.body.cancel());
        return new Response(null, {
          status: 304,
          headers: copyMediaHeaders(originRes.headers, false),
        });
      }
      if (request.method === 'HEAD') {
        if (originRes.body) ctx.waitUntil(originRes.body.cancel());
        return new Response(null, {
          status: originRes.status,
          headers: copyMediaHeaders(originRes.headers, true),
        });
      }
      return new Response(originRes.body, {
        status: originRes.status,
        headers: copyMediaHeaders(originRes.headers, true),
      });
    }

    const assetConfig = ASSET_CONFIGS[url.pathname];
    if (!assetConfig) {
      return jsonResponse({ ok: false, error: 'not_found' }, 404);
    }

    if (request.method !== 'POST' && request.method !== 'DELETE') {
      return jsonResponse({ ok: false, error: 'method_not_allowed' }, 405);
    }

    const publicConfig = resolvePublicBase(env, url.origin);
    if (!publicConfig) {
      return jsonResponse({ ok: false, error: 'media_not_configured' }, 500);
    }

    let uid;
    try {
      uid = await verifyFirebaseIdToken(
        request.headers.get('Authorization'),
        env.FIREBASE_PROJECT_ID,
      );
    } catch (err) {
      logEvent('jwks_verify_failed', { path: url.pathname, error: errorMessage(err) }, 'error');
      return jsonResponse({ ok: false, error: 'auth_unavailable' }, 503);
    }
    if (!uid) {
      return jsonResponse({ ok: false, error: 'unauthorized' }, 401);
    }

    const key = `${assetConfig.prefix}/${uid}.webp`;
    const cacheTag = `media:${assetConfig.prefix}:${uid}`;
    if (!env.UPLOAD_RATE_LIMITER && env.ALLOW_UNBOUND_RATE_LIMIT !== 'true') {
      logEvent('rate_limiter_unbound', { asset: assetConfig.prefix }, 'error');
      return jsonResponse({ ok: false, error: 'rate_limiter_unavailable' }, 503);
    }
    if (env.UPLOAD_RATE_LIMITER) {
      let success = false;
      try {
        ({ success } = await env.UPLOAD_RATE_LIMITER.limit({ key }));
      } catch (err) {
        logEvent('rate_limiter_failed', { asset: assetConfig.prefix, error: errorMessage(err) }, 'error');
        return jsonResponse({ ok: false, error: 'rate_limiter_unavailable' }, 503);
      }
      if (!success) {
        logEvent('rate_limited', { asset: assetConfig.prefix, method: request.method });
        return jsonResponse(
          { ok: false, error: 'rate_limited', retry_after: 10 },
          429,
          { 'Retry-After': '10' },
        );
      }
    }

    const purgeMediaCache = async () => {
      if (publicConfig.isCustomDomain || typeof ctx?.cache?.purge !== 'function') {
        return;
      }
      try {
        await ctx.cache.purge({ tags: [cacheTag] });
      } catch (err) {
        logEvent('cache_purge_failed', { asset: assetConfig.prefix, error: errorMessage(err) }, 'error');
      }
    };

    if (request.method === 'DELETE') {
      try {
        await env.MEDIA_BUCKET.delete(key);
      } catch (err) {
        logEvent('r2_delete_failed', { asset: assetConfig.prefix, error: errorMessage(err) }, 'error');
        return jsonResponse({ ok: false, error: 'storage_unavailable' }, 502);
      }
      await purgeMediaCache();
      return jsonResponse({ ok: true });
    }

    const contentType = (request.headers.get('Content-Type') || '')
      .split(';')[0]
      .trim()
      .toLowerCase();
    if (contentType !== 'image/webp') {
      return jsonResponse({ ok: false, error: 'only_webp_allowed' }, 415);
    }

    const contentLength = Number(request.headers.get('Content-Length') || '0');
    if (Number.isFinite(contentLength) && contentLength > assetConfig.maxBytes) {
      return jsonResponse({ ok: false, error: 'file_too_large' }, 413);
    }

    let existing;
    try {
      existing = await env.MEDIA_BUCKET.head(key);
    } catch (err) {
      logEvent('r2_head_failed', { asset: assetConfig.prefix, error: errorMessage(err) }, 'error');
      return jsonResponse({ ok: false, error: 'storage_unavailable' }, 502);
    }
    const nowMs = Date.now();
    const lastUploadedAt = Number(existing?.customMetadata?.uploadedAt || '0');
    if (lastUploadedAt > 0 && nowMs - lastUploadedAt < UPLOAD_COOLDOWN_MS) {
      const retrySec = Math.max(
        1,
        Math.ceil((UPLOAD_COOLDOWN_MS - (nowMs - lastUploadedAt)) / 1000),
      );
      return jsonResponse(
        { ok: false, error: 'rate_limited', retry_after: retrySec },
        429,
        { 'Retry-After': String(retrySec) },
      );
    }

    let bytes;
    try {
      bytes = await readBodyWithCap(request, assetConfig.maxBytes);
    } catch (err) {
      logEvent('body_read_failed', { asset: assetConfig.prefix, error: errorMessage(err) }, 'error');
      return jsonResponse({ ok: false, error: 'invalid_body' }, 400);
    }
    if (!bytes) {
      return jsonResponse({ ok: false, error: 'file_too_large' }, 413);
    }
    if (!isStaticWebP(bytes)) {
      return jsonResponse({ ok: false, error: 'invalid_webp' }, 400);
    }

    try {
      await env.MEDIA_BUCKET.put(key, bytes, {
        httpMetadata: {
          contentType: 'image/webp',
          cacheControl: publicConfig.isCustomDomain
            ? 'public, max-age=31536000, immutable'
            : MEDIA_SECURITY_HEADERS['Cache-Control'],
        },
        customMetadata: {
          uploadedAt: String(nowMs),
        },
      });
    } catch (err) {
      logEvent('r2_put_failed', { asset: assetConfig.prefix, error: errorMessage(err) }, 'error');
      return jsonResponse({ ok: false, error: 'storage_unavailable' }, 502);
    }
    await purgeMediaCache();

    const version = nowMs;
    return jsonResponse({
      ok: true,
      key,
      version,
      url: `${publicConfig.baseUrl}/${key}?v=${version}`,
    });
  },
};
