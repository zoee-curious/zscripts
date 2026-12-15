/**
 * GET /relay/strata-app/:name — stream the Strata desktop AppImage through
 * Cloudflare (see the route comment below for why, and for the allowlist
 * that keeps this from ever becoming an open proxy).
 */
import type { Hono } from 'hono'

// --- Strata app relay -----------------------------------------------------------
// GET /relay/strata-app/:name → streams the Strata desktop AppImage of the
// LATEST GitHub release through THIS server, so clients can download it over
// Cloudflare's network instead of GitHub's release CDN. Why: some ISPs shape
// traffic to that CDN down to a crawl (measured ~100 KB/s, while the same
// line reaches Cloudflare at ~34 MB/s) — routing the download through
// Cloudflare sidesteps the shaping. The toolkit command
// `zsc install strata-app` uses this route when RELAY_URL is set.
//
// Deliberately narrow — this must never become an open proxy:
//   * the upstream host/path is hardcoded below (github.com/Niko1221/Strata)
//   * the file name must be EXACTLY Strata-<version>-linux-x86_64.AppImage
//     with a version of digits and dots only (isStrataAppImageName, plain
//     character checks — no regex); anything else 404s before any fetch
// The name embeds the version, so responses are immutable and cacheable:
// the edge CDN serves repeat downloads without invoking the Worker again.
//
// Pure pass-through: the upstream body is streamed to the client, never
// buffered, and nothing is stored in R2. Per download this costs ~1 Worker
// request + ~2 subrequests — far inside the Free plan (100k requests/day,
// 50 subrequests/invocation, no HTTP duration limit, no response-size
// limit, 128 MB memory — all safe with streaming).
const STRATA_UPSTREAM = 'https://github.com/Niko1221/Strata/releases/latest/download/'

// True when `name` is exactly Strata-<version>-linux-x86_64.AppImage, with a
// non-empty version made only of digits and dots (no leading/trailing dot,
// no double dots). Plain loops — no regex.
function isStrataAppImageName(name: string): boolean {
  const prefix = 'Strata-'
  const suffix = '-linux-x86_64.AppImage'
  if (!name.startsWith(prefix) || !name.endsWith(suffix)) return false
  const version = name.slice(prefix.length, name.length - suffix.length)
  if (version.length === 0) return false
  if (version.startsWith('.') || version.endsWith('.')) return false
  if (version.includes('..')) return false
  for (const ch of version) {
    if (!((ch >= '0' && ch <= '9') || ch === '.')) return false
  }
  return true
}

// Registered before the catch-all so it takes precedence (same pattern as
// the /:os/install route in installer.ts).
export function registerRelayRoutes(app: Hono<{ Bindings: Env }>): void {
  app.get('/relay/strata-app/:name', async (c) => {
    const name = c.req.param('name')
    if (!isStrataAppImageName(name)) return c.notFound()

    // GitHub resolves "releases/latest/download/<asset>" to the newest
    // release's asset — no API call needed; a missing asset 404s upstream.
    let upstream: Response
    try {
      upstream = await fetch(STRATA_UPSTREAM + encodeURIComponent(name), {
        redirect: 'follow',
      })
    } catch {
      return c.json({ error: 'Upstream fetch failed' }, 502)
    }
    if (upstream.status === 404) {
      return c.json({ error: 'Asset not found in the latest release' }, 404)
    }
    if (!upstream.ok) {
      return c.json({ error: 'Upstream error' }, 502)
    }

    // Stream the body through untouched; forward the size, pin the content
    // type, and mark the response immutable so the edge CDN caches it (the
    // file name carries the version, so a cached copy can never go stale).
    const headers = new Headers()
    headers.set(
      'content-type',
      upstream.headers.get('content-type') ?? 'application/octet-stream',
    )
    const length = upstream.headers.get('content-length')
    if (length !== null) headers.set('content-length', length)
    headers.set('cache-control', 'public, max-age=31536000, immutable')
    return new Response(upstream.body, { status: 200, headers })
  })
}