/**
 * zscripts server — a script key–value store on Cloudflare Workers + R2.
 *
 * Flow: authors push files from the repo root (pushScripts.js / CI) via
 * authenticated PUTs; end users fetch them with public GETs. The R2 object
 * key is exactly the URL path, so there is no mapping layer in between.
 * See server/README.md for the full picture.
 */
import { Hono } from 'hono'

const app = new Hono<{ Bindings: Env }>()

// Constant-time string comparison, so response timing can't leak the key.
function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false
  let mismatch = 0
  for (let i = 0; i < a.length; i++) mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i)
  return mismatch === 0
}

// GET /health → liveness probe; CI polls it after a deploy to know when the
// fresh worker version is actually serving. Registered before the catch-all.
app.get('/health', (c) => c.json({ ok: true }))

// GET /:os/install → friendly alias for the OS toolkit's installer:
// `curl -fsSL <domain>/cachyos/install | bash` installs zsc on that OS.
// Serves the canonical R2 key `scripts/<os>/functions/install-zsc.sh` with
// a small prologue prepended that defaults BASE_URL to THIS server's origin
// — so the installer downloads zsc.sh from the same server the user curled
// (dev installs from dev, staging from staging, prod from prod), with no
// BASE_URL needed on the command line. An explicit BASE_URL still wins.
// The canonical path itself stays untouched (the "URL path = R2 key"
// contract for stored content is preserved; injection only on the alias).
// Registered before the catch-all so it takes precedence.
const OS_NAME_PATTERN = /^[a-z0-9-]+$/
const ORIGIN_PATTERN = /^https?:\/\/[A-Za-z0-9.-]+(:[0-9]+)?$/

app.get('/:os/install', async (c) => {
  const os = c.req.param('os')
  if (!OS_NAME_PATTERN.test(os)) return c.notFound()

  const object = await c.env.BUCKET.get(`scripts/${os}/functions/install-zsc.sh`)
  if (object === null) {
    return c.notFound()
  }

  // Only inject when the origin looks like a plain http(s)://host[:port] —
  // the value lands inside a shell double-quoted string, and the Host header
  // is client-controlled, so anything odd gets no prologue (the script then
  // falls back to its own BASE_URL resolution).
  const origin = new URL(c.req.url).origin
  const prologue = ORIGIN_PATTERN.test(origin)
    ? `# injected by the server: default download source = this server\n` +
      `BASE_URL="\${BASE_URL:-${origin}}"\n` +
      `export BASE_URL\n`
    : ''

  const headers = new Headers()
  object.writeHttpMetadata(headers)
  headers.set('etag', object.httpEtag)

  const text = await new Response(object.body).text()
  return c.body(prologue + text, { headers })
})

// GET /<path> → returns the object stored at key `<path>` in R2 (any path, no fixed prefix)
app.get('/:path{.*}', async (c) => {
  const key = c.req.param('path')
  const object = await c.env.BUCKET.get(key)
  if (object === null) {
    return c.notFound()
  }

  const headers = new Headers()
  object.writeHttpMetadata(headers)
  headers.set('etag', object.httpEtag)

  return c.body(object.body, { headers })
})

// Key policy for writes: keys double as public URLs, so they must stay
// path-safe — segments of [A-Za-z0-9._-], each starting alphanumeric (no
// dotfiles, no leading dash/slash), 1..KEY_MAX_LENGTH chars, no empty
// segments. This also rejects traversal-ish names ("..", "a//b") by
// construction.
const KEY_MAX_LENGTH = 200
const KEY_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._-]*(?:\/[A-Za-z0-9][A-Za-z0-9._-]*)*$/

// Best-effort upload cap — these are scripts, they are tiny. Enforced via the
// Content-Length header (clean 413); a chunked body without it is not capped,
// which is acceptable because only API-key holders can write.
const MAX_BODY_BYTES = 1024 * 1024 // 1 MiB

// PUT /<path> → stores the request body at key `<path>` in R2 (any path, no fixed prefix).
// Writes are restricted twice over: the X-API-Key header must match the API_KEY
// secret (else 401; fail closed when the secret is unset), and the key itself
// must satisfy the policy above (else 400). Oversized declared bodies get 413.
app.put('/:path{.*}', async (c) => {
  const expected = c.env.API_KEY
  const provided = c.req.header('x-api-key')
  if (!expected || !provided || !timingSafeEqual(provided, expected)) {
    return c.json({ error: 'Unauthorized' }, 401)
  }

  const key = c.req.param('path')
  if (key.length > KEY_MAX_LENGTH || !KEY_PATTERN.test(key)) {
    return c.json({ error: 'Invalid key' }, 400)
  }

  const declared = Number(c.req.header('content-length') ?? 0)
  if (Number.isFinite(declared) && declared > MAX_BODY_BYTES) {
    return c.json({ error: 'Payload too large' }, 413)
  }

  await c.env.BUCKET.put(key, c.req.raw.body, {
    httpMetadata: { contentType: c.req.header('content-type') },
  })
  return c.body(null, 204)
})

export default app
