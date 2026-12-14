/**
 * zscripts server — a script key–value store on Cloudflare Workers + R2.
 *
 * Flow: authors push files from the repo root (pushScripts.js / CI) via
 * authenticated PUTs; end users fetch them with public GETs. The R2 object
 * key is exactly the URL path, so there is no mapping layer in between.
 * See server/README.md for the full picture.
 */
import { Hono } from 'hono'
import type { Context } from 'hono'

const app = new Hono<{ Bindings: Env }>()

// Streams the R2 object stored at `key` (with its saved content-type + etag),
// or returns null when the key does not exist. Shared by the short-path GET
// resolution below.
async function serveObject(
  c: Context<{ Bindings: Env }>,
  key: string,
): Promise<Response | null> {
  const object = await c.env.BUCKET.get(key)
  if (object === null) return null
  const headers = new Headers()
  object.writeHttpMetadata(headers)
  headers.set('etag', object.httpEtag)
  return c.body(object.body, { headers })
}

// Constant-time string comparison, so response timing can't leak the key.
function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false
  let mismatch = 0
  for (let i = 0; i < a.length; i++) mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i)
  return mismatch === 0
}

// --- Plain-string helpers instead of regular expressions -----------------------
// Every check below is an ordinary loop, so it can be read, stepped through in
// a debugger, and reasoned about without regex syntax.

// The characters allowed inside one URL path segment (keys double as URLs).
const SEGMENT_CHARS = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-'

// True when `s` is non-empty and every character of `s` is in `allowed`.
function isOnlyChars(s: string, allowed: string): boolean {
  if (s.length === 0) return false
  for (const ch of s) {
    if (!allowed.includes(ch)) return false
  }
  return true
}

// True when the first character is a letter or a digit (no dotfiles, no
// leading dash/underscore/dot — same rule the old key regex enforced).
function startsAlphanumeric(s: string): boolean {
  const first = s[0]
  return (
    (first >= 'a' && first <= 'z') ||
    (first >= 'A' && first <= 'Z') ||
    (first >= '0' && first <= '9')
  )
}

// The write-key policy, spelled out segment by segment: a key is one or more
// "/"-separated segments; each segment must be non-empty (no "a//b", no
// leading/trailing "/"), use only SEGMENT_CHARS, and start alphanumeric.
// Together these reject dotfiles ("../", ".hidden") and traversal-ish names
// ("..", "a/..") by construction.
function isValidKey(key: string): boolean {
  for (const segment of key.split('/')) {
    if (segment.length === 0) return false
    if (!isOnlyChars(segment, SEGMENT_CHARS)) return false
    if (!startsAlphanumeric(segment)) return false
  }
  return true
}

// GET /health → liveness probe; CI polls it after a deploy to know when the
// fresh worker version is actually serving. Registered before the catch-all.
app.get('/health', (c) => c.json({ ok: true }))

// GET /:os/install → friendly alias for the OS toolkit's installer:
// `curl -fsSL <domain>/cachyos/install | bash` installs zsc on that OS.
// Serves the OS's stored installer (see INSTALLER_DIALECTS below) with a
// small prologue prepended that defaults BASE_URL to THIS server's origin
// — so the installer downloads the toolkit from the same server the user
// curled (dev installs from dev, staging from staging, prod from prod), with
// no BASE_URL needed on the command line. An explicit BASE_URL still wins.
// The canonical paths themselves stay untouched (the "URL path = R2 key"
// contract for stored content is preserved; injection only on the alias).
// Registered before the catch-all so it takes precedence.
const OS_NAME_CHARS = 'abcdefghijklmnopqrstuvwxyz0123456789-'

// One entry per OS toolkit dialect, tried in order; the first key that
// exists in R2 wins. The extension carries both pieces of information the
// alias needs: which R2 key to read, and which shell dialect the injected
// prologue must use. R2's get() is an exact-key lookup only (no wildcards),
// so the candidates are listed explicitly instead of globbed — deterministic,
// cheap, and each new OS toolkit is one entry here and nothing else.
// When the Windows toolkit lands, add e.g.:
//   { suffix: '.ps1',
//     unsafeChars: ["'"],   // a PowerShell single-quoted string is only ended by '
//     prologue: (origin) =>
//       `# injected by the server: default download source = this server\n` +
//       `if (-not $env:BASE_URL) { $env:BASE_URL = '${origin}' }\n` },
const INSTALLER_DIALECTS: {
  suffix: string
  // Characters that could close or expand the quoted string the origin is
  // placed into. The Host header is client-controlled, so an origin holding
  // any of them gets no prologue at all (the script then falls back to its
  // own BASE_URL resolution). No scheme check needed: c.req.url on a Worker
  // is always http(s).
  unsafeChars: string[]
  prologue: (origin: string) => string
}[] = [
  {
    suffix: '.sh',
    // bash: the origin sits inside a double-quoted string — " closes it,
    // $ and ` expand it, \ escapes the next character.
    unsafeChars: ['"', '$', '`', '\\'],
    prologue: (origin) =>
      `# injected by the server: default download source = this server\n` +
      `BASE_URL="\${BASE_URL:-${origin}}"\n` +
      `export BASE_URL\n`,
  },
]

app.get('/:os/install', async (c) => {
  const os = c.req.param('os')
  if (!isOnlyChars(os, OS_NAME_CHARS)) return c.notFound()

  const origin = new URL(c.req.url).origin

  // Walk the dialects in order, trying each exact key.
  for (const dialect of INSTALLER_DIALECTS) {
    const object = await c.env.BUCKET.get(
      `scripts/${os}/functions/install/zsc${dialect.suffix}`,
    )
    if (object === null) continue

    let originIsSafe = true
    for (const ch of dialect.unsafeChars) {
      if (origin.includes(ch)) originIsSafe = false
    }
    const prologue = originIsSafe ? dialect.prologue(origin) : ''

    const headers = new Headers()
    object.writeHttpMetadata(headers)
    headers.set('etag', object.httpEtag)

    const text = await new Response(object.body).text()
    return c.body(prologue + text, { headers })
  }

  // No dialect's installer is stored for this OS.
  return c.notFound()
})

// GET /<path> → returns a stored script, resolved from two spellings:
//   - canonical: the key is the URL path exactly (`scripts/cachyos/zsc.sh`)
//   - short:     without the `scripts/` prefix, `<os>/<rest>` resolves to
//                `scripts/<os>/<rest>` first (directly under the OS dir —
//                e.g. the compiled `zsc.sh`), then `scripts/<os>/functions/<rest>`
//                (the command files); first hit wins, miss → 404.
// So `<domain>/cachyos/install/zsc.sh` serves the same object as
// `<domain>/scripts/cachyos/functions/install/zsc.sh`. Reads are public by
// design; writes always use canonical keys (see PUT). Plain string handling,
// no regex.
app.get('/:path{.*}', async (c) => {
  const path = c.req.param('path')

  // Canonical spelling: key = path exactly.
  if (path.startsWith('scripts/')) {
    const res = await serveObject(c, path)
    return res ?? c.notFound()
  }

  // Short spelling: split off the OS name (first segment) and the rest.
  const slash = path.indexOf('/')
  if (slash <= 0) return c.notFound() // no os/rest boundary (e.g. "/cachyos")
  const os = path.slice(0, slash)
  const rest = path.slice(slash + 1)

  const direct = await serveObject(c, `scripts/${os}/${rest}`)
  if (direct) return direct
  const inFunctions = await serveObject(c, `scripts/${os}/functions/${rest}`)
  return inFunctions ?? c.notFound()
})

// Key policy for writes: keys double as public URLs, so they must stay
// path-safe — see `isValidKey` above (the policy in code, no regex).
const KEY_MAX_LENGTH = 200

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
  if (key.length > KEY_MAX_LENGTH || !isValidKey(key)) {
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
