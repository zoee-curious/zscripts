/**
 * GET /:path — the public read route: serves stored scripts from R2 under
 * the canonical and short URL spellings.
 */
import type { Context, Hono } from 'hono'

// Streams the R2 object stored at `key` (with its saved content-type + etag),
// or returns null when the key does not exist. Used by the short-path GET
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

// GET /<path> → returns a stored script, resolved from two spellings:
//   - canonical: the key is the URL path exactly (`scripts/cachyos/zsc.sh`)
//   - short:     without the `scripts/` prefix, `<os>/<rest>` resolves to
//                `scripts/<os>/<rest>` first (directly under the OS dir —
//                e.g. the compiled `zsc.sh`), then `scripts/<os>/functions/<rest>`
//                (the command files); first hit wins, miss → 404.
// So `<domain>/cachyos/install/zsc.sh` serves the same object as
// `<domain>/scripts/cachyos/functions/install/zsc.sh`. Reads are public by
// design; writes always use canonical keys (see routes/put.ts). Plain string
// handling, no regex. Registered last among the GET routes (catch-all).
export function registerObjectReadRoutes(app: Hono<{ Bindings: Env }>): void {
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
}