# zscripts

A script storage & distribution server: a **Cloudflare Worker** (Hono + R2) that
accepts scripts via `PUT` (API key required) and serves them back via public
`GET`, ready for end users to `curl | bash`.

This repo also hosts the **per-OS script toolkits** under `scripts/<os>/` — one
directory per operating system, all published to that server. The project is
built for multiple OSes: **CachyOS** is implemented today (the `zsc` shell
toolkit), **Windows** is scaffolded and next (`scripts/windows/`).

The big picture:

```
 author (this repo)                     Cloudflare                    end user
 ┌──────────────────────┐   PUT /<path>   ┌────────────────────┐
 │ scripts/<os>/        │  ── X-API-Key ─►│ Worker (Hono)      │
 │   compile.sh → zsc.sh│                 │  R2 = backend      │   curl -fsSL
 │   pushScripts.js ────┼── or via CI ───►└─────────┬──────────┼──► | bash
 └──────────────────────┘                GET /<path> (public) │
                                          https://<DOMAIN>/...  └──────────
```

The URL on the server is exactly the repo-relative path of the file (e.g.
`scripts/cachyos/zsc.sh` → `https://<DOMAIN>/scripts/cachyos/zsc.sh`).

This README is the big picture on purpose — the detail lives in scoped files:

| Topic | Where |
| --- | --- |
| Server behavior, routes, security, deploy | [`server/README.md`](server/README.md) |
| Server rules for AI agents (cf CLI, bindings) | [`server/AGENTS.md`](server/AGENTS.md) |
| Toolkit rules docs (cachyos reference; command rules + template) | [`scripts/cachyos/.rules/FUNCTIONS.md`](scripts/cachyos/.rules/FUNCTIONS.md) |
| GitHub repo + CI setup via `gh` CLI (no website) | [`.github/deploy-setup.md`](.github/deploy-setup.md) |
| CI variables & secrets checklist (values & permissions) | [`.github/deploy.env.example`](.github/deploy.env.example) |
| Repo-wide agent rules (language, git, context trust) | [`.skills/CONVENTIONS.md`](.skills/CONVENTIONS.md) |
| Deep project context (built by `/learn`) | [`.skills/learn/PROJECT_CONTEXT.md`](.skills/learn/PROJECT_CONTEXT.md) |

---

## Prerequisites

- **Node.js ≥ 20**; a **Cloudflare account** with one R2 bucket, one
  domain/zone, an API token (`Workers Scripts:Edit`, `R2:Edit`, `DNS:Edit`),
  and your Account ID.
- Build/deploy uses the **`cf` CLI** (beta; a devDependency of `server/`),
  not wrangler. **GitHub CLI (`gh`)** is optional, for the deploy setup.

## Developing

One-time setup: copy `server/.env.example` → `server/.env` (fill in `DOMAIN`,
`WORKER_NAME`, `R2_BUCKET_NAME`, and generate an `API_KEY`), symlink it to
`server/.dev.vars`, then `npm ci --prefix server`. All of those are gitignored.

```sh
npm run server:dev         # cf dev — for humans, own terminal (server:dev:host exposes it on the LAN)
npm run server:typecheck   # TS typecheck (route tests: `npm test --prefix server`)
```

To exercise the app without a dev server, use the Hono CLI from `server/`
(`npx hono fetch GET /health`, `npx hono fetch PUT /test.txt --header 'X-API-Key: …'`).

Toolkit scripts live in `scripts/<os>/` — one directory per OS, so new
operating systems just add a new directory. **CachyOS** is the implemented
reference (toolkit name `zsc`); **Windows** is scaffolded and next. A command
file must work in three modes (standalone, `curl | bash`, compiled) — the full
rules and template are in [`scripts/cachyos/.rules/FUNCTIONS.md`](scripts/cachyos/.rules/FUNCTIONS.md)
(written for bash toolkits; adapt per OS). Quick checks (cachyos):
`./scripts/cachyos/main.sh help` (dev mode), or compile and run
`./scripts/cachyos/zsc.sh <command>`.

## Deploying

Deploys run in **GitHub Actions**
([`.github/workflows/deploy.yml`](.github/workflows/deploy.yml)): on pushes
that touch `server/`, `scripts/`, `pushScripts.js`, `package.json`, or the
workflow — deploy the worker → wait until `/health` is live → push all
scripts. **The branch picks the environment:**

| branch | environment | domain | worker / bucket |
| --- | --- | --- | --- |
| `main` | production | `DOMAIN` | `WORKER_NAME` / `R2_BUCKET_NAME` |
| `staging` | staging | `staging.DOMAIN` | `*-staging` (created automatically on first deploy) |

One-time GitHub setup — repo creation plus all Variables & Secrets, done
entirely with the GitHub CLI (**no website clicking**), in the order that
keeps the first Actions run green (set everything *before* the first push):
[`.github/deploy-setup.md`](.github/deploy-setup.md). What each value means
and its permissions: [`.github/deploy.env.example`](.github/deploy.env.example).

The same thing CI does, manually: `npm run push:dry` (plan only),
`npm run push:dev` (local dev server), `npm run push:staging` (staging),
`npm run push` (production).

## Gotchas (the big ones)

- **`GET` is public and unlimited** — never store anything private. `PUT`
  requires a valid `X-API-Key` and **fails closed** if the secret is unset.
- **`scripts/*/zsc.sh` is generated** — never edit by hand; regenerate with
  `compile.sh`.
- Rotating `API_KEY` means updating **3 places** at once: the worker secret,
  `server/.env`, and the GitHub secret.
- Verification runs as a **CI gate before any deploy**: typecheck + route
  tests (`npm test --prefix server`, Node built-in runner) + shellcheck on
  the toolkit scripts. No TS/JS linter yet.

## Where things live

```
.github/     CI workflow + gh-CLI setup guide (deploy-setup.md) + values checklist
.skills/     agent conventions (CONVENTIONS.md) + /learn skill (PROJECT_CONTEXT.md)
scripts/     per-OS toolkits — cachyos (zsc, implemented), windows (scaffolded)
server/      the Cloudflare Worker app (Hono + R2) — README.md + AGENTS.md
pushScripts.js   compile + upload scripts to the server
```