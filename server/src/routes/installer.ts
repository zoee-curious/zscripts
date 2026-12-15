/**
 * GET /:os/install — friendly alias route for the per-OS toolkit installers.
 */
import type { Hono } from 'hono'
import { isOnlyChars } from '../lib/strings.ts'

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

export function registerInstallerRoutes(app: Hono<{ Bindings: Env }>): void {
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
}