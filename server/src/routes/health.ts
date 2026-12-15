/**
 * GET /health — liveness probe.
 */
import type { Hono } from 'hono'

// GET /health → liveness probe; CI polls it after a deploy to know when the
// fresh worker version is actually serving. Registered before the catch-all.
export function registerHealthRoutes(app: Hono<{ Bindings: Env }>): void {
  app.get('/health', (c) => c.json({ ok: true }))
}