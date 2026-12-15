/**
 * PUT /:path — the authenticated write route: stores the request body in R2
 * under the requested key (key = URL path).
 */
import type { Hono } from 'hono'
import { timingSafeEqual } from '../lib/strings.ts'
import { isValidKey, KEY_MAX_LENGTH } from '../lib/keys.ts'

// Best-effort upload cap — these are scripts, they are tiny. Enforced via the
// Content-Length header (clean 413); a chunked body without it is not capped,
// which is acceptable because only API-key holders can write.
const MAX_BODY_BYTES = 1024 * 1024 // 1 MiB

// PUT /<path> → stores the request body at key `<path>` in R2 (any path, no fixed prefix).
// Writes are restricted twice over: the X-API-Key header must match the API_KEY
// secret (else 401; fail closed when the secret is unset), and the key itself
// must satisfy the policy in lib/keys.ts (else 400). Oversized declared
// bodies get 413.
export function registerPutRoutes(app: Hono<{ Bindings: Env }>): void {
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
}