/**
 * zscripts server — a script key–value store on Cloudflare Workers + R2.
 *
 * Flow: authors push files from the repo root (pushScripts.js / CI) via
 * authenticated PUTs; end users fetch them with public GETs. The R2 object
 * key is exactly the URL path, so there is no mapping layer in between.
 * See server/README.md for the full picture.
 *
 * Layout — this file only assembles the app; everything else lives in
 * modules:
 *   routes/    one file per route group (health, installer alias, Strata
 *              relay, public object reads, authenticated writes)
 *   lib/       shared plain-string helpers and the write-key policy
 * Registration order matters: the specific GET routes (/health,
 * /:os/install, /relay/...) are registered before the catch-all GET /:path.
 */
import { Hono } from 'hono'
import { registerHealthRoutes } from './routes/health.ts'
import { registerInstallerRoutes } from './routes/installer.ts'
import { registerRelayRoutes } from './routes/relay.ts'
import { registerObjectReadRoutes } from './routes/objects.ts'
import { registerPutRoutes } from './routes/put.ts'

const app = new Hono<{ Bindings: Env }>()

registerHealthRoutes(app)
registerInstallerRoutes(app)
registerRelayRoutes(app)
registerObjectReadRoutes(app) // catch-all — last among the GET routes
registerPutRoutes(app)

export default app