/**
 * Route/smoke tests for the zscripts server app (server/src/index.ts).
 *
 * Zero-dependency: Node's built-in test runner + a mocked R2 bucket. The app
 * is imported directly (Node ≥ 23 strips TypeScript types natively), and the
 * bindings are passed as the Env argument to app.fetch() — no dev server, no
 * wrangler/cf needed.
 *
 * Run:  npm test        (from server/)
 */
import { test } from 'node:test'
import assert from 'node:assert/strict'
import app from '../src/index.ts'

const API_KEY = 'test-key-123'

// Minimal in-memory R2 stand-in: get() returns an object-like with the shape
// the route uses (body stream, httpEtag, writeHttpMetadata), put() records.
// Methods close over `objects` (no `this`) — Hono may invoke them detached.
function createMockBucket(initial = new Map()) {
  const objects = initial
  return {
    objects,
    async get(key) {
      if (!objects.has(key)) return null
      const value = objects.get(key)
      return {
        body: new Response(value).body,
        httpEtag: `"${key.length}"`,
        writeHttpMetadata(headers) {
          headers.set('content-type', 'application/x-sh')
        },
      }
    },
    async put(key, body) {
      objects.set(key, await new Response(body).text())
    },
  }
}

const call = (method, path, { headers = {}, body, env = {} } = {}) =>
  app.fetch(
    new Request(`https://example.test${path}`, { method, headers, body }),
    { BUCKET: createMockBucket(), API_KEY, ...env },
  )

// --- GET /health -----------------------------------------------------------------

test('GET /health → 200 { ok: true }', async () => {
  const res = await call('GET', '/health')
  assert.equal(res.status, 200)
  assert.deepEqual(await res.json(), { ok: true })
})

// --- GET /<path> (public reads) ---------------------------------------------------

test('GET /<path> → streams the stored object with its content-type', async () => {
  const bucket = createMockBucket(new Map([['scripts/cachyos/zsc.sh', '#!/usr/bin/env bash\necho hi']]))
  const res = await app.fetch(
    new Request('https://example.test/scripts/cachyos/zsc.sh'),
    { BUCKET: bucket, API_KEY },
  )
  assert.equal(res.status, 200)
  assert.equal(res.headers.get('content-type'), 'application/x-sh')
  assert.ok(res.headers.get('etag'))
  assert.equal(await res.text(), '#!/usr/bin/env bash\necho hi')
})

test('GET /<path> → 404 for a missing key', async () => {
  const res = await call('GET', '/nope/missing.sh')
  assert.equal(res.status, 404)
})

// --- GET /<os>/<path> short form (no "scripts/" prefix) --------------------------

test('short form → serves the canonical key under scripts/', async () => {
  const bucket = createMockBucket(
    new Map([['scripts/cachyos/zsc.sh', '#!/usr/bin/env bash\necho hi']]),
  )
  const res = await app.fetch(
    new Request('https://example.test/cachyos/zsc.sh'),
    { BUCKET: bucket, API_KEY },
  )
  assert.equal(res.status, 200)
  assert.equal(await res.text(), '#!/usr/bin/env bash\necho hi')
})

test('short form → falls through to the functions dir', async () => {
  const bucket = createMockBucket(
    new Map([['scripts/cachyos/functions/profile.sh', 'profile body']]),
  )
  const res = await app.fetch(
    new Request('https://example.test/cachyos/profile.sh'),
    { BUCKET: bucket, API_KEY },
  )
  assert.equal(res.status, 200)
  assert.equal(await res.text(), 'profile body')
})

test('short form priority → the key directly under the OS dir wins', async () => {
  const bucket = createMockBucket(
    new Map([
      ['scripts/cachyos/x.sh', 'direct'],
      ['scripts/cachyos/functions/x.sh', 'in functions'],
    ]),
  )
  const res = await app.fetch(
    new Request('https://example.test/cachyos/x.sh'),
    { BUCKET: bucket, API_KEY },
  )
  assert.equal(res.status, 200)
  assert.equal(await res.text(), 'direct')
})

test('short form → 404 when neither candidate exists (or no os/rest boundary)', async () => {
  const bucket = createMockBucket()
  for (const p of ['/cachyos/nope.sh', '/cachyos', '/cachyos/']) {
    const res = await app.fetch(
      new Request(`https://example.test${p}`),
      { BUCKET: bucket, API_KEY },
    )
    assert.equal(res.status, 404, `${p} should 404`)
  }
})

// --- GET /:os/install (friendly installer alias) ----------------------------------

const INSTALL_KEY = 'scripts/cachyos/functions/install/zsc.sh'
const INSTALL_BODY = '#!/usr/bin/env bash\necho install'

test('GET /:os/install → 200 with the origin-injection prologue + the stored script', async () => {
  const bucket = createMockBucket(new Map([[INSTALL_KEY, INSTALL_BODY]]))
  const res = await app.fetch(new Request('https://example.test/cachyos/install'), {
    BUCKET: bucket,
    API_KEY,
  })
  assert.equal(res.status, 200)
  assert.equal(res.headers.get('content-type'), 'application/x-sh')
  const text = await res.text()
  assert.ok(
    text.startsWith(
      '# injected by the server: default download source = this server\n' +
        'BASE_URL="${BASE_URL:-https://example.test}"\n' +
        'export BASE_URL\n',
    ),
    `expected the origin prologue first, got: ${JSON.stringify(text.slice(0, 120))}`,
  )
  assert.ok(text.endsWith(INSTALL_BODY))
})

test('GET /:os/install → 404 when the OS has no installer script stored', async () => {
  const res = await call('GET', '/cachyos/install')
  assert.equal(res.status, 404)
})

test('GET /:os/install with an invalid OS name → 404', async () => {
  for (const os of ['CachyOS', '..', 'ca.chy', 'a b']) {
    const res = await call('GET', `/${os}/install`)
    assert.equal(res.status, 404, `os "${os}" should be rejected`)
  }
})

// --- PUT /<path> (authenticated writes) -------------------------------------------

test('PUT /<path> with valid key → 204 and the object is stored', async () => {
  const bucket = createMockBucket()
  const res = await app.fetch(
    new Request('https://example.test/scripts/cachyos/zsc.sh', {
      method: 'PUT',
      headers: { 'X-API-Key': API_KEY, 'Content-Type': 'application/x-sh' },
      body: 'echo hello',
    }),
    { BUCKET: bucket, API_KEY },
  )
  assert.equal(res.status, 204)
  assert.equal(bucket.objects.get('scripts/cachyos/zsc.sh'), 'echo hello')
})

test('PUT without or with wrong X-API-Key → 401, nothing stored', async () => {
  for (const headers of [{}, { 'X-API-Key': 'wrong' }]) {
    const bucket = createMockBucket()
    const res = await app.fetch(
      new Request('https://example.test/a.sh', { method: 'PUT', headers, body: 'x' }),
      { BUCKET: bucket, API_KEY },
    )
    assert.equal(res.status, 401)
    assert.equal(bucket.objects.size, 0)
  }
})

test('PUT fails closed when the API_KEY secret is unset → 401', async () => {
  const res = await call('PUT', '/a.sh', {
    headers: { 'X-API-Key': API_KEY },
    body: 'x',
    env: { API_KEY: undefined },
  })
  assert.equal(res.status, 401)
})

test('auth wins over key validation → 401 even for an invalid key', async () => {
  // "a//b" survives URL parsing (unlike "..", which gets normalized away).
  const res = await call('PUT', '/a//b', { body: 'x', env: { API_KEY: undefined } })
  assert.equal(res.status, 401)
})

test('PUT with invalid keys → 400', async () => {
  const invalid = ['..', 'a/..', '.hidden', 'a//b', '/leading', 'trailing/', 'a b', 'a%b']
  for (const key of invalid) {
    const res = await call('PUT', `/${key}`, { headers: { 'X-API-Key': API_KEY }, body: 'x' })
    assert.equal(res.status, 400, `key "${key}" should be rejected`)
  }
})

test('PUT accepts valid keys (nested paths, dots, dashes, underscores)', async () => {
  const valid = ['a.sh', 'scripts/cachyos/zsc.sh', 'x.y_z-w/v1.2.sh']
  for (const key of valid) {
    const res = await call('PUT', `/${key}`, { headers: { 'X-API-Key': API_KEY }, body: 'x' })
    assert.equal(res.status, 204, `key "${key}" should be accepted`)
  }
})

test('PUT with key longer than 200 chars → 400', async () => {
  const key = 'a'.repeat(201)
  const res = await call('PUT', `/${key}`, { headers: { 'X-API-Key': API_KEY }, body: 'x' })
  assert.equal(res.status, 400)
})

test('PUT with a declared Content-Length over the cap → 413', async () => {
  // undici does not set Content-Length on constructed Requests, so declare it
  // explicitly — exactly what the route reads. The body never reaches the
  // bucket because the route rejects before storing.
  const bucket = createMockBucket()
  const res = await app.fetch(
    new Request('https://example.test/big.sh', {
      method: 'PUT',
      headers: { 'X-API-Key': API_KEY, 'Content-Length': String(2 * 1024 * 1024) },
      body: 'small-but-declared-big',
    }),
    { BUCKET: bucket, API_KEY },
  )
  assert.equal(res.status, 413)
  assert.equal(bucket.objects.size, 0)
})
// --- GET /relay/strata-app/:name -------------------------------------------------

// Swap the global fetch for the duration of one test. The relay route is the
// only consumer, and the tests must never touch the network.
async function withFakeFetch(fake, fn) {
  const original = globalThis.fetch
  globalThis.fetch = fake
  try {
    return await fn()
  } finally {
    globalThis.fetch = original
  }
}

test('relay: valid AppImage name streams the upstream body with immutable cache headers', async () => {
  let seenUrl = null
  await withFakeFetch(async (url) => {
    seenUrl = String(url)
    return new Response('BINARY-BYTES', {
      headers: { 'content-type': 'application/octet-stream', 'content-length': '12' },
    })
  }, async () => {
    const res = await call('GET', '/relay/strata-app/Strata-0.2.31-linux-x86_64.AppImage')
    assert.equal(res.status, 200)
    // the upstream is hardcoded — the request can never be pointed elsewhere
    assert.equal(
      seenUrl,
      'https://github.com/Niko1221/Strata/releases/latest/download/Strata-0.2.31-linux-x86_64.AppImage',
    )
    assert.equal(res.headers.get('cache-control'), 'public, max-age=31536000, immutable')
    assert.equal(res.headers.get('content-length'), '12')
    assert.equal(res.headers.get('content-type'), 'application/octet-stream')
    assert.equal(await res.text(), 'BINARY-BYTES')
  })
})

test('relay: invalid names → 404 without touching the network', async () => {
  const invalid = [
    'Strata-0.2.31-linux-aarch64.tar.gz',       // different arch/shape
    'Strata-0.2.31-linux-x86_64.AppImage.sig',  // signature sibling
    'Strata--linux-x86_64.AppImage',            // empty version
    'Strata-.linux-x86_64.AppImage',            // leading dot
    'Strata-0.2.-linux-x86_64.AppImage',        // trailing dot
    'Strata-0..2-linux-x86_64.AppImage',        // double dot
    'Strata-1.0.0rc1-linux-x86_64.AppImage',    // letters in the version
    'StrataX-0.2.31-linux-x86_64.AppImage',     // wrong prefix
  ]
  await withFakeFetch(async () => {
    throw new Error('fetch must not be called for invalid names')
  }, async () => {
    for (const name of invalid) {
      const res = await call('GET', `/relay/strata-app/${name}`)
      assert.equal(res.status, 404, `name "${name}" should be rejected`)
    }
  })
})

test('relay: upstream 404 → 404', async () => {
  await withFakeFetch(async () => new Response('not found', { status: 404 }), async () => {
    const res = await call('GET', '/relay/strata-app/Strata-9.9.9-linux-x86_64.AppImage')
    assert.equal(res.status, 404)
  })
})

test('relay: upstream 500 → 502', async () => {
  await withFakeFetch(async () => new Response('boom', { status: 500 }), async () => {
    const res = await call('GET', '/relay/strata-app/Strata-0.2.31-linux-x86_64.AppImage')
    assert.equal(res.status, 502)
  })
})

test('relay: network failure → 502', async () => {
  await withFakeFetch(async () => {
    throw new Error('network down')
  }, async () => {
    const res = await call('GET', '/relay/strata-app/Strata-0.2.31-linux-x86_64.AppImage')
    assert.equal(res.status, 502)
  })
})
