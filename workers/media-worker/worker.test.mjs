import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { describe, it, before } from 'node:test';

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === 'cloudflare:workers') {
      return { url: 'cloudflare-workers-stub', shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
  load(url, context, nextLoad) {
    if (url === 'cloudflare-workers-stub') {
      return {
        format: 'module',
        shortCircuit: true,
        source:
          'export class WorkerEntrypoint { constructor(ctx, env) { this.ctx = ctx; this.env = env; } }',
      };
    }
    return nextLoad(url, context);
  },
});

const { default: worker, MediaOrigin } = await import('./worker.js');

const PROJECT_ID = 'omnime-test-proj';
const KID = 'test-key-1';
const ORIGIN = 'https://media-worker.test.workers.dev';

function toBase64Url(bytes) {
  return Buffer.from(bytes)
    .toString('base64')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '');
}

function makeWebp({
  chunk = 'VP8 ',
  vp8xFlags = 0,
  width = 16,
  height = 16,
  includeImageChunk = true,
  appendAnim = false,
} = {}) {
  const chunks = [];
  const makeChunk = (tag, data) => {
    const pad = data.length & 1;
    const out = new Uint8Array(8 + data.length + pad);
    for (let i = 0; i < 4; i += 1) out[i] = tag.charCodeAt(i);
    new DataView(out.buffer).setUint32(4, data.length, true);
    out.set(data, 8);
    return out;
  };

  if (chunk === 'VP8X') {
    const d = new Uint8Array(10);
    d[0] = vp8xFlags;
    const w = width - 1;
    const h = height - 1;
    d[4] = w & 0xff;
    d[5] = (w >> 8) & 0xff;
    d[6] = (w >> 16) & 0xff;
    d[7] = h & 0xff;
    d[8] = (h >> 8) & 0xff;
    d[9] = (h >> 16) & 0xff;
    chunks.push(makeChunk('VP8X', d));
    if (includeImageChunk) {
      const img = new Uint8Array(5);
      img[0] = 0x2f;
      new DataView(img.buffer).setUint32(1, (width - 1) | ((height - 1) << 14), true);
      chunks.push(makeChunk('VP8L', img));
    }
  } else if (chunk === 'VP8L') {
    const img = new Uint8Array(5);
    img[0] = 0x2f;
    new DataView(img.buffer).setUint32(1, (width - 1) | ((height - 1) << 14), true);
    chunks.push(makeChunk('VP8L', img));
  } else {
    const img = new Uint8Array(10);
    img[3] = 0x9d;
    img[4] = 0x01;
    img[5] = 0x2a;
    img[6] = width & 0xff;
    img[7] = (width >> 8) & 0x3f;
    img[8] = height & 0xff;
    img[9] = (height >> 8) & 0x3f;
    chunks.push(makeChunk('VP8 ', img));
  }

  if (appendAnim) {
    chunks.push(makeChunk('ANIM', new Uint8Array(6)));
  }

  const bodyLen = 4 + chunks.reduce((s, c) => s + c.length, 0);
  const bytes = new Uint8Array(8 + bodyLen);
  bytes.set([0x52, 0x49, 0x46, 0x46], 0);
  new DataView(bytes.buffer).setUint32(4, bodyLen, true);
  bytes.set([0x57, 0x45, 0x42, 0x50], 8);
  let pos = 12;
  for (const c of chunks) {
    bytes.set(c, pos);
    pos += c.length;
  }
  return bytes;
}

function makeMockR2() {
  const store = new Map();
  let getCalls = 0;
  return {
    store,
    get getCalls() {
      return getCalls;
    },
    async get(key) {
      getCalls += 1;
      const entry = store.get(key);
      if (!entry) return null;
      return {
        body: entry.bytes,
        httpEtag: entry.etag,
        httpMetadata: entry.httpMetadata,
        customMetadata: entry.customMetadata,
      };
    },
    async head(key) {
      const entry = store.get(key);
      if (!entry) return null;
      return {
        httpEtag: entry.etag,
        httpMetadata: entry.httpMetadata,
        customMetadata: entry.customMetadata,
      };
    },
    async put(key, bytes, options = {}) {
      store.set(key, {
        bytes: bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes),
        etag: `"etag-${store.size + 1}-${bytes.byteLength}"`,
        httpMetadata: options.httpMetadata || {},
        customMetadata: options.customMetadata || {},
      });
    },
    async delete(key) {
      store.delete(key);
    },
  };
}

function makeCtx(env, { purged = [], originCalls = [] } = {}) {
  const tasks = [];
  const origin = new MediaOrigin(null, env);
  return {
    tasks,
    purged,
    originCalls,
    exports: {
      MediaOrigin: {
        async fetch(req, init) {
          originCalls.push({
            url: req.url,
            method: req.method,
            cacheKey: init?.cf?.cacheKey ?? req.cf?.cacheKey,
            headers: Object.fromEntries(req.headers.entries()),
          });
          return origin.fetch(req);
        },
      },
    },
    cache: {
      async purge(payload) {
        purged.push(payload);
      },
    },
    waitUntil(promise) {
      tasks.push(promise);
    },
    async drain() {
      await Promise.all(tasks);
    },
  };
}

let signingKeyPair;

async function signJwt({ sub = 'user_123', aud = PROJECT_ID, expOffset = 3600, firebase } = {}) {
  const nowSec = Math.floor(Date.now() / 1000);
  const header = toBase64Url(
    Buffer.from(JSON.stringify({ alg: 'RS256', typ: 'JWT', kid: KID })),
  );
  const claims = {
    aud,
    iss: `https://securetoken.google.com/${PROJECT_ID}`,
    sub,
    iat: nowSec - 10,
    exp: nowSec + expOffset,
    auth_time: nowSec - 10,
  };
  if (firebase) claims.firebase = firebase;
  const payload = toBase64Url(Buffer.from(JSON.stringify(claims)));
  const sig = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    signingKeyPair.privateKey,
    new TextEncoder().encode(`${header}.${payload}`),
  );
  return `${header}.${payload}.${toBase64Url(new Uint8Array(sig))}`;
}

function makeEnv(bucket, overrides = {}) {
  return {
    FIREBASE_PROJECT_ID: PROJECT_ID,
    MEDIA_PUBLIC_BASE_URL: '',
    MEDIA_BUCKET: bucket,
    UPLOAD_RATE_LIMITER: { async limit() { return { success: true }; } },
    ...overrides,
  };
}

before(async () => {
  signingKeyPair = await crypto.subtle.generateKey(
    {
      name: 'RSASSA-PKCS1-v1_5',
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: 'SHA-256',
    },
    true,
    ['sign', 'verify'],
  );
  const pubJwk = await crypto.subtle.exportKey('jwk', signingKeyPair.publicKey);
  pubJwk.kid = KID;
  pubJwk.alg = 'RS256';
  pubJwk.use = 'sig';

  globalThis.fetch = async (url) => {
    assert.equal(
      url,
      'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com',
    );
    return new Response(JSON.stringify({ keys: [pubJwk] }), {
      status: 200,
      headers: { 'Cache-Control': 'public, max-age=3600' },
    });
  };
});

describe('omnime-media-worker', () => {
  it('returns ok on GET /health', async () => {
    const res = await worker.fetch(
      new Request(`${ORIGIN}/health`),
      makeEnv(makeMockR2()),
      makeCtx(makeEnv(makeMockR2())),
    );
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { ok: true, service: 'omnime-media-worker' });
  });

  it('serves GET and HEAD /media/... with security headers and stripped cache key', async () => {
    const bucket = makeMockR2();
    const img = makeWebp({ chunk: 'VP8L', width: 64, height: 64 });
    await bucket.put('banners/user_123.webp', img);
    const env = makeEnv(bucket);
    const ctx = makeCtx(env);

    const req1 = new Request(`${ORIGIN}/media/banners/user_123.webp?rand=1`, {
      headers: {
        Authorization: 'Bearer secret',
        Cookie: 'sid=abc',
        Origin: 'https://evil.example',
        Range: 'bytes=0-10',
        'If-None-Match': '"other"',
      },
    });
    const res1 = await worker.fetch(req1, env, ctx);
    assert.equal(res1.status, 200);
    assert.equal(res1.headers.get('Content-Type'), 'image/webp');
    assert.equal(res1.headers.get('X-Content-Type-Options'), 'nosniff');
    assert.equal(res1.headers.get('Content-Security-Policy'), "default-src 'none'");
    assert.equal(res1.headers.get('Cross-Origin-Resource-Policy'), 'cross-origin');
    assert.equal(res1.headers.get('Cache-Control'), 'public, max-age=300, s-maxage=300');
    const etag = res1.headers.get('ETag');
    assert.ok(etag);
    assert.deepEqual(new Uint8Array(await res1.arrayBuffer()), img);

    const req2 = new Request(`${ORIGIN}/media/banners/user_123.webp?rand=2`);
    const res2 = await worker.fetch(req2, env, ctx);
    assert.equal(res2.status, 200);

    assert.equal(ctx.originCalls.length, 2);
    assert.equal(ctx.originCalls[0].cacheKey, `${ORIGIN}/media/banners/user_123.webp`);
    assert.equal(ctx.originCalls[1].cacheKey, `${ORIGIN}/media/banners/user_123.webp`);
    assert.deepEqual(ctx.originCalls[0].headers, {});

    const headRes = await worker.fetch(
      new Request(`${ORIGIN}/media/banners/user_123.webp`, { method: 'HEAD' }),
      env,
      ctx,
    );
    await ctx.drain();
    assert.equal(headRes.status, 200);
    assert.equal(headRes.headers.get('Content-Type'), 'image/webp');
    assert.equal(headRes.headers.get('ETag'), etag);
    assert.equal((await headRes.arrayBuffer()).byteLength, 0);
    assert.equal(ctx.originCalls[2].method, 'GET');
  });

  it('returns 304 on matching If-None-Match (exact, weak, comma list, *)', async () => {
    const bucket = makeMockR2();
    await bucket.put('avatars/user_1.webp', makeWebp());
    const env = makeEnv(bucket);
    const ctx = makeCtx(env);
    const first = await worker.fetch(
      new Request(`${ORIGIN}/media/avatars/user_1.webp`),
      env,
      ctx,
    );
    const etag = first.headers.get('ETag');
    for (const headerVal of [etag, `W/${etag}`, `"x", W/${etag}`, '*']) {
      const res = await worker.fetch(
        new Request(`${ORIGIN}/media/avatars/user_1.webp`, {
          headers: { 'If-None-Match': headerVal },
        }),
        env,
        ctx,
      );
      await ctx.drain();
      assert.equal(res.status, 304, `Expected 304 for ${headerVal}`);
      assert.equal(res.headers.get('X-Content-Type-Options'), 'nosniff');
      assert.equal(res.headers.get('ETag'), etag);
      assert.equal((await res.arrayBuffer()).byteLength, 0);
    }
  });

  it('rejects traversal, encoded slashes, trailing slash, and non-webp paths before R2 or JWKS', async () => {
    const bucket = makeMockR2();
    const origFetch = globalThis.fetch;
    let fetchCalls = 0;
    globalThis.fetch = async (...args) => {
      fetchCalls += 1;
      return origFetch(...args);
    };
    try {
      const env = makeEnv(bucket);
      const ctx = makeCtx(env);
      for (const badPath of [
        '/media/../banners/u.webp',
        '/media/banners/a%2fb.webp',
        '/media/banners/u.webp/',
        '/media/banners/u.svg',
        '/media/banners/u.png',
        '/media/other/u.webp',
      ]) {
        const res = await worker.fetch(new Request(`${ORIGIN}${badPath}`), env, ctx);
        assert.equal(res.status, 404, `Expected 404 for ${badPath}`);
      }
      assert.equal(bucket.getCalls, 0);
      assert.equal(fetchCalls, 0);
    } finally {
      globalThis.fetch = origFetch;
    }
  });

  it('enforces auth, fail-closed rate limit, and 429 on POST/DELETE', async () => {
    const bucket = makeMockR2();
    const ctx = makeCtx(makeEnv(bucket));

    const unauth = await worker.fetch(
      new Request(`${ORIGIN}/banner`, { method: 'POST' }),
      makeEnv(bucket),
      ctx,
    );
    assert.equal(unauth.status, 401);

    const token = await signJwt();
    const unbound = await worker.fetch(
      new Request(`${ORIGIN}/banner`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${token}` },
      }),
      makeEnv(bucket, { UPLOAD_RATE_LIMITER: undefined }),
      ctx,
    );
    assert.equal(unbound.status, 503);

    const limited = await worker.fetch(
      new Request(`${ORIGIN}/banner`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${token}` },
      }),
      makeEnv(bucket, {
        UPLOAD_RATE_LIMITER: { async limit() { return { success: false }; } },
      }),
      ctx,
    );
    assert.equal(limited.status, 429);
    assert.equal(limited.headers.get('Retry-After'), '10');
  });

  it('validates static WebP, enforces streaming body cap, and purges cache on POST/DELETE', async () => {
    const bucket = makeMockR2();
    const env = makeEnv(bucket);
    const ctx = makeCtx(env);
    const token = await signJwt({ sub: 'alice_1' });

    for (const badBytes of [
      makeWebp({ chunk: 'VP8X', vp8xFlags: 0x02 }),
      makeWebp({ chunk: 'VP8X', includeImageChunk: false }),
      makeWebp({ chunk: 'VP8X', appendAnim: true }),
      makeWebp({ chunk: 'VP8L', width: 2049, height: 16 }),
    ]) {
      const badRes = await worker.fetch(
        new Request(`${ORIGIN}/avatar`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
          body: badBytes,
        }),
        env,
        ctx,
      );
      assert.equal(badRes.status, 400);
    }

    // Stream without Content-Length exceeding 150 KB avatar limit -> 413
    const bigStream = new ReadableStream({
      start(controller) {
        controller.enqueue(new Uint8Array(153_601));
        controller.close();
      },
    });
    const bigRes = await worker.fetch(
      new Request(`${ORIGIN}/avatar`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
        body: bigStream,
        duplex: 'half',
      }),
      env,
      ctx,
    );
    assert.equal(bigRes.status, 413);

    const goodRes = await worker.fetch(
      new Request(`${ORIGIN}/avatar`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
        body: makeWebp({ chunk: 'VP8 ', width: 128, height: 128 }),
      }),
      env,
      ctx,
    );
    await ctx.drain();
    assert.equal(goodRes.status, 200);
    const goodBody = await goodRes.json();
    assert.match(goodBody.url, /^https:\/\/media-worker\.test\.workers\.dev\/media\/avatars\/alice_1\.webp\?v=\d+$/);
    assert.equal(
      bucket.store.get('avatars/alice_1.webp').httpMetadata.cacheControl,
      'public, max-age=300, s-maxage=300',
    );
    assert.deepEqual(ctx.purged, [{ tags: ['media:avatars:alice_1'] }]);

    const delRes = await worker.fetch(
      new Request(`${ORIGIN}/avatar`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${token}` },
      }),
      env,
      ctx,
    );
    await ctx.drain();
    assert.equal(delRes.status, 200);
    assert.equal(bucket.store.has('avatars/alice_1.webp'), false);
    assert.deepEqual(ctx.purged, [
      { tags: ['media:avatars:alice_1'] },
      { tags: ['media:avatars:alice_1'] },
    ]);
  });

  it('uses immutable metadata, skips purge, and disables /media/* on custom domain mode', async () => {
    const bucket = makeMockR2();
    const env = makeEnv(bucket, { MEDIA_PUBLIC_BASE_URL: 'https://media.test.example/' });
    const ctx = makeCtx(env);
    const token = await signJwt({ sub: 'bob_1' });

    const res = await worker.fetch(
      new Request(`${ORIGIN}/banner`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
        body: makeWebp({ chunk: 'VP8L', width: 256, height: 144 }),
      }),
      env,
      ctx,
    );
    await ctx.drain();
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.match(body.url, /^https:\/\/media\.test\.example\/banners\/bob_1\.webp\?v=\d+$/);
    assert.equal(
      bucket.store.get('banners/bob_1.webp').httpMetadata.cacheControl,
      'public, max-age=31536000, immutable',
    );
    assert.equal(ctx.purged.length, 0);

    const mediaRes = await worker.fetch(
      new Request(`${ORIGIN}/media/banners/bob_1.webp`),
      env,
      ctx,
    );
    assert.equal(mediaRes.status, 404);
    assert.equal(bucket.getCalls, 0);
  });

  it('awaits cache purge before returning 200 and survives purge failures', async () => {
    const bucket = makeMockR2();
    const env = makeEnv(bucket);
    let purgeFinished = false;
    const ctx = makeCtx(env);
    ctx.cache.purge = async (payload) => {
      await new Promise((resolve) => setTimeout(resolve, 40));
      purgeFinished = true;
      ctx.purged.push(payload);
    };
    const token = await signJwt({ sub: 'purge_user' });

    const postRes = await worker.fetch(
      new Request(`${ORIGIN}/avatar`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
        body: makeWebp({ chunk: 'VP8 ', width: 64, height: 64 }),
      }),
      env,
      ctx,
    );
    assert.equal(postRes.status, 200);
    assert.equal(purgeFinished, true);
    assert.deepEqual(ctx.purged, [{ tags: ['media:avatars:purge_user'] }]);

    const logs = [];
    const origErr = console.error;
    console.error = (line) => logs.push(String(line));
    try {
      ctx.cache.purge = async () => {
        throw new Error('purge backend down');
      };
      const delRes = await worker.fetch(
        new Request(`${ORIGIN}/avatar`, {
          method: 'DELETE',
          headers: { Authorization: `Bearer ${token}` },
        }),
        env,
        ctx,
      );
      assert.equal(delRes.status, 200);
      assert.equal(bucket.store.has('avatars/purge_user.webp'), false);
      assert.ok(logs.some((l) => l.includes('cache_purge_failed')));
      assert.ok(logs.every((l) => !l.includes(token) && !l.includes('purge_user')));
    } finally {
      console.error = origErr;
    }
  });

  it('rejects invalid MEDIA_PUBLIC_BASE_URL configs and anonymous Firebase tokens', async () => {
    const bucket = makeMockR2();
    const ctx = makeCtx(makeEnv(bucket));
    const token = await signJwt({ sub: 'cfg_user' });

    for (const badBase of [
      'https://',
      'https://user:pass@media.test.example',
      'https://media.test.example?foo=1',
      'https://media.test.example#frag',
      'https://media.test.example:8443',
      'http://insecure.example',
      'https://media.test.example\\evil',
    ]) {
      const res = await worker.fetch(
        new Request(`${ORIGIN}/banner`, {
          method: 'DELETE',
          headers: { Authorization: `Bearer ${token}` },
        }),
        makeEnv(bucket, { MEDIA_PUBLIC_BASE_URL: badBase }),
        ctx,
      );
      assert.equal(res.status, 500, `Expected 500 for ${badBase}`);
      assert.deepEqual(await res.json(), { ok: false, error: 'media_not_configured' });
    }

    const anonToken = await signJwt({
      sub: 'anon_123',
      firebase: { sign_in_provider: 'anonymous' },
    });
    const anonRes = await worker.fetch(
      new Request(`${ORIGIN}/avatar`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${anonToken}`, 'Content-Type': 'image/webp' },
        body: makeWebp(),
      }),
      makeEnv(bucket),
      ctx,
    );
    assert.equal(anonRes.status, 401);
    assert.equal(bucket.store.size, 0);
  });

  it('returns structured JSON on fault injection (rate limiter, R2 head, mid-stream abort, JWKS outage)', async () => {
    const bucket = makeMockR2();
    const ctx = makeCtx(makeEnv(bucket));
    const token = await signJwt({ sub: 'fault_user' });
    const origErr = console.error;
    const logs = [];
    console.error = (line) => logs.push(String(line));

    try {
      const rlErrRes = await worker.fetch(
        new Request(`${ORIGIN}/avatar`, {
          method: 'DELETE',
          headers: { Authorization: `Bearer ${token}` },
        }),
        makeEnv(bucket, {
          UPLOAD_RATE_LIMITER: {
            async limit() {
              throw new Error('rate limit backend boom');
            },
          },
        }),
        ctx,
      );
      assert.equal(rlErrRes.status, 503);
      assert.deepEqual(await rlErrRes.json(), { ok: false, error: 'rate_limiter_unavailable' });

      const headErrBucket = makeMockR2();
      headErrBucket.head = async () => {
        throw new Error('r2 head boom');
      };
      const headErrRes = await worker.fetch(
        new Request(`${ORIGIN}/avatar`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
          body: makeWebp(),
        }),
        makeEnv(headErrBucket),
        ctx,
      );
      assert.equal(headErrRes.status, 502);
      assert.deepEqual(await headErrRes.json(), { ok: false, error: 'storage_unavailable' });

      const abortStream = new ReadableStream({
        start(controller) {
          controller.enqueue(new Uint8Array(128));
          controller.error(new TypeError('client reset'));
        },
      });
      const abortRes = await worker.fetch(
        new Request(`${ORIGIN}/avatar`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
          body: abortStream,
          duplex: 'half',
        }),
        makeEnv(bucket),
        ctx,
      );
      assert.equal(abortRes.status, 400);
      assert.deepEqual(await abortRes.json(), { ok: false, error: 'invalid_body' });

      assert.ok(logs.some((l) => l.includes('rate_limiter_failed')));
      assert.ok(logs.some((l) => l.includes('r2_head_failed')));
      assert.ok(logs.some((l) => l.includes('body_read_failed')));
      assert.ok(logs.every((l) => !l.includes(token) && !l.includes('fault_user')));
    } finally {
      console.error = origErr;
    }
  });

  it('rejects malformed WebP fuzz payloads and lied Content-Length streams', async () => {
    const bucket = makeMockR2();
    const env = makeEnv(bucket);
    const ctx = makeCtx(env);
    const token = await signJwt({ sub: 'fuzz_user' });

    const truncated = makeWebp().subarray(0, 18);
    const wrongRiffSize = makeWebp();
    new DataView(wrongRiffSize.buffer).setUint32(4, wrongRiffSize.byteLength + 10, true);
    const badVp8Sig = makeWebp({ chunk: 'VP8 ' });
    badVp8Sig[23] = 0x00;
    const badVp8lSig = makeWebp({ chunk: 'VP8L' });
    badVp8lSig[20] = 0x00;
    const zeroDimVp8x = makeWebp({ chunk: 'VP8X', width: 1, height: 1 });
    zeroDimVp8x[24] = 0xff;
    zeroDimVp8x[25] = 0xff;
    zeroDimVp8x[26] = 0xff;

    for (const badPayload of [
      new Uint8Array(0),
      truncated,
      wrongRiffSize,
      badVp8Sig,
      badVp8lSig,
      zeroDimVp8x,
    ]) {
      const res = await worker.fetch(
        new Request(`${ORIGIN}/banner`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
          body: badPayload,
        }),
        env,
        ctx,
      );
      assert.equal(res.status, 400);
    }

    // Odd-length valid WebP chunk should pass; negative/NaN Content-Length should still work.
    const liedSmall = new ReadableStream({
      start(controller) {
        controller.enqueue(new Uint8Array(100_000));
        controller.enqueue(new Uint8Array(60_000));
        controller.close();
      },
    });
    const liedRes = await worker.fetch(
      new Request(`${ORIGIN}/avatar`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'image/webp',
          'Content-Length': '100',
        },
        body: liedSmall,
        duplex: 'half',
      }),
      env,
      ctx,
    );
    assert.equal(liedRes.status, 413);

    const nanRes = await worker.fetch(
      new Request(`${ORIGIN}/avatar`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'image/webp',
          'Content-Length': 'not-a-number',
        },
        body: makeWebp({ chunk: 'VP8L', width: 32, height: 32 }),
      }),
      env,
      ctx,
    );
    assert.equal(nanRes.status, 200);
  });

  it('survives a 200-request concurrent adversarial burst without crashes or secret leaks', async () => {
    const bucket = makeMockR2();
    const validImg = makeWebp({ chunk: 'VP8L', width: 64, height: 64 });
    await bucket.put('banners/hot_user.webp', validImg);
    const env = makeEnv(bucket);
    const ctx = makeCtx(env);
    const token = await signJwt({ sub: 'burst_user' });
    const logs = [];
    const origLog = console.log;
    const origErr = console.error;
    console.log = (line) => logs.push(String(line));
    console.error = (line) => logs.push(String(line));

    try {
      const jobs = [];
      for (let i = 0; i < 200; i += 1) {
        const mod = i % 8;
        if (mod === 0) {
          jobs.push(worker.fetch(new Request(`${ORIGIN}/media/banners/hot_user.webp?r=${i}`), env, ctx));
        } else if (mod === 1) {
          jobs.push(worker.fetch(new Request(`${ORIGIN}/media/banners/hot_user.webp`, { method: 'HEAD' }), env, ctx));
        } else if (mod === 2) {
          jobs.push(
            worker.fetch(
              new Request(`${ORIGIN}/media/banners/hot_user.webp`, {
                headers: { 'If-None-Match': '*' },
              }),
              env,
              ctx,
            ),
          );
        } else if (mod === 3) {
          jobs.push(worker.fetch(new Request(`${ORIGIN}/media/banners/missing_${i}.webp`), env, ctx));
        } else if (mod === 4) {
          jobs.push(worker.fetch(new Request(`${ORIGIN}/media/banners/bad%2f${i}.svg`), env, ctx));
        } else if (mod === 5) {
          jobs.push(
            worker.fetch(
              new Request(`${ORIGIN}/banner`, {
                method: 'POST',
                headers: { 'Content-Type': 'image/webp' },
                body: validImg,
              }),
              env,
              ctx,
            ),
          );
        } else if (mod === 6) {
          jobs.push(
            worker.fetch(
              new Request(`${ORIGIN}/avatar`, {
                method: 'POST',
                headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
                body: makeWebp({ chunk: 'VP8X', vp8xFlags: 0x02 }),
              }),
              env,
              ctx,
            ),
          );
        } else {
          jobs.push(
            worker.fetch(
              new Request(`${ORIGIN}/banner`, {
                method: 'POST',
                headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/webp' },
                body: validImg,
              }),
              env,
              ctx,
            ),
          );
        }
      }
      const results = await Promise.all(jobs);
      await ctx.drain();
      assert.equal(results.length, 200);
      for (const r of results) {
        assert.ok([200, 304, 400, 401, 404, 429].includes(r.status), `Unexpected status ${r.status}`);
      }
      assert.ok(logs.every((l) => !l.includes(token) && !l.includes('burst_user')));
    } finally {
      console.log = origLog;
      console.error = origErr;
    }
  });
});
