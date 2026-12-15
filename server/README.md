# zscripts server

A tiny key–value store for scripts, built as a Cloudflare Worker (Hono) on top of R2.

Anyone can **read** a script with `GET`; only holders of the API key can **write** with `PUT`.
The whole point of the repo: author a script in `scripts/<os>/` (repo root), and one command
(`npm run push` locally, or any push to `main`/`staging` via CI) publishes it at
`https://<DOMAIN>/scripts/<os>/...`, ready to be `curl | bash`-ed by end users.

## The flow, end to end

```
 author's machine                          Cloudflare
 ┌─────────────────────┐                ┌──────────────────────────────┐
 │ scripts/<os>/       │  PUT /<path>   │  Worker (Hono, src/index.ts) │
 │   compile.sh ──►    │  X-API-Key ───►│    ├─ GET  /health           │
 │   zsc.sh            │                │    ├─ GET  /<path>  ──► R2   │
 │ pushScripts.js      │                │    └─ PUT  /<path>  ──► R2   │
 └─────────────────────┘                │         (auth required)      │
                                        └──────────────┬───────────────┘
 end user                                              │ reads
 ──────────────────────────────────────────────────────┴────────────────
 curl -fsSL https://<DOMAIN>/scripts/cachyos/zsc.sh | bash
```

1. **Author** adds/edits files under `scripts/<os>/` in this repo.
2. **Publish** — `pushScripts.js` (repo root) compiles each OS toolkit (`compile.sh` → `zsc.sh`)
   and `PUT`s every file, keyed by its repo-relative path (`scripts/cachyos/zsc.sh`, …),
   with an `X-API-Key` header. The same thing happens in CI on push to `main`/`staging`
   (`.github/workflows/deploy.yml`: verify (typecheck + tests + shellcheck) →
   deploy worker → wait for `/health` → push scripts).
3. **Consume** — end users (and the toolkit's own functions) `GET` the stored objects.
   The URL path on the server is exactly the repo-relative path of the file.

There is no database and no application logic beyond the store: R2 *is* the backend.

## Routes

| Method | Path       | Auth          | Behavior                                                        |
|--------|------------|---------------|-----------------------------------------------------------------|
| GET    | `/health`  | none          | `{ "ok": true }` — liveness probe; CI polls this after a deploy. |
| GET    | `/:os/install` | none (public) | Friendly alias — serves the OS's stored installer (tried in order from an explicit dialect list: `install/zsc.sh` today; a `.ps1` entry gets added with the Windows toolkit — R2 `get()` is exact-key only, no wildcards) with a prologue prepended that defaults `BASE_URL` to **this server's origin** in that dialect's syntax, so `curl -fsSL <domain>/cachyos/install \| bash` installs zsc from the server it curled (no `-L` needed, no `BASE_URL` needed; an explicit `BASE_URL` still wins). OS names must match `[a-z0-9-]+`, else 404; no stored installer → 404. The canonical paths themselves are served untouched. |
| GET    | `/relay/strata-app/:name` | none (public) | Streams the Strata desktop AppImage of the **latest** GitHub release through the Worker, so clients download over Cloudflare's network instead of GitHub's release CDN (which some ISPs shape down to ~100 KB/s). Not a general proxy: the upstream host/path is hardcoded, and `:name` must be exactly `Strata-<version>-linux-x86_64.AppImage` (version digits/dots only) — anything else 404s before any fetch. Pass-through: the body is streamed (never buffered) and nothing is stored in R2; content-length is forwarded, content-type pinned to `application/octet-stream`, and `cache-control: public, max-age=31536000, immutable` lets the edge CDN serve repeat downloads without the Worker. Upstream 404 → 404; upstream/network failure → 502. Client `Range` headers are not forwarded (always the full immutable body). Consumed by `zsc install strata-app` via `RELAY_URL`. |
| GET    | `/<path>`  | none (public) | Streams a stored script (with its saved content-type + etag), or 404. Two spellings resolve: **canonical** — key = path exactly (`/scripts/cachyos/zsc.sh`); **short** — without the `scripts/` prefix, `/cachyos/<rest>` tries `scripts/cachyos/<rest>` first (directly under the OS dir), then `scripts/cachyos/functions/<rest>` (command files); first hit wins. So `/cachyos/install/zsc.sh` serves the same object as `/scripts/cachyos/functions/install/zsc.sh`. Writes always use canonical keys. |
| PUT    | `/<path>`  | `X-API-Key`   | Stores the request body as R2 key `<path>`; content-type header is saved as metadata. 204 on success; 401 without a valid key; 400 for keys that violate the policy below; 413 for oversized declared bodies. |

**Security model, in one paragraph:** writes require the `X-API-Key` header to match the
worker's `API_KEY` secret, compared in constant time (no timing leak); if the secret is
unset, *every* PUT is rejected (fail closed). On top of auth, PUT keys must satisfy a
path-safe policy — segments of `[A-Za-z0-9._-]`, each starting alphanumeric, max 200
chars, no empty segments (so dotfiles, traversal-ish names, and junk keys are rejected
with 400) — and a declared `Content-Length` over 1 MiB is rejected with 413 (best-effort:
a chunked body without the header is not capped; only key holders can write). Reads are
public by design — these are scripts meant to be downloaded and executed. There is
currently no rate limiting on either route.

## Configuration

All ownership values live in `server/.env` (gitignored; template: `.env.example`):

| Key              | Used by                                                     |
|------------------|-------------------------------------------------------------|
| `DOMAIN`         | custom domain routed to the worker (`cloudflare.config.ts`) |
| `WORKER_NAME`    | worker name                                                 |
| `R2_BUCKET_NAME` | R2 bucket that stores the objects                           |
| `API_KEY`        | secret authorizing PUTs; local value for `cf dev`           |

- `.dev.vars` is a **symlink to `.env`**, so `cf dev` sees `API_KEY` with no duplication.
  Real environment variables (shell/CI) override the file everywhere.
- Bindings are declared in `cloudflare.config.ts` with `bindings.r2(...)` and
  `bindings.secret()` — this project uses the **`cf` CLI, not wrangler**.
- The `Env` type is generated (`npm run typecheck` runs `cf workers types && tsc`);
  never hand-write it. See `AGENTS.md` for agent-focused tooling rules.

## Local development

```sh
cp .env.example .env    # fill in DOMAIN / WORKER_NAME / R2_BUCKET_NAME / API_KEY
npm install
npm run dev             # cf dev — for humans; agents should use the Hono CLI instead
npm run typecheck       # regenerates .cloudflare/types, then tsc
npm test                # route/smoke tests (Node's built-in runner, mocked R2)
npm run build           # cf build
npm run deploy          # cf deploy — needs the API_KEY secret handling (see below)
```

Try it quickly with the Hono CLI (`npx hono --help`), e.g.:

```sh
hono fetch GET  /health
hono fetch PUT  /test.txt --header 'X-API-Key: <key from .env>' --data 'hello'
hono fetch GET  /test.txt
```

### Deploying

`cf deploy` requires every bound secret to exist at deploy time, but `cf workers secrets
update` can't run before the worker exists. So deploys pass the secret with the version:

```sh
printf '{"API_KEY":"%s"}' "$API_KEY" > secrets.json   # JSON or dotenv format
cf deploy --secrets-file secrets.json && rm secrets.json
```

CI does exactly this in `.github/workflows/deploy.yml` (which also needs repo
**variables** `DOMAIN`/`WORKER_NAME`/`R2_BUCKET_NAME` and **secrets**
`CLOUDFLARE_API_TOKEN`/`CLOUDFLARE_ACCOUNT_ID`/`API_KEY` — checklist:
`../.github/deploy.env.example`).

## Gotchas

- `PUT` with a wrong/missing key returns **401 by design** — including when the worker's
  `API_KEY` secret is somehow unset (fail closed).
- `GET` is world-readable. Never store anything private under a served path.
- PUT keys follow the path-safe policy above (400 otherwise); `GET` accepts any key
  (a miss is just a 404). Note `GET /health` shadows a stored object named `health`.
- Rotating `API_KEY`: update the worker secret (`cf workers secrets update API_KEY`),
  the `API_KEY` in your local `.env`, and the GitHub secret — all three must agree.
- `scripts/*/zsc.*` artifacts are generated by `compile.sh` and gitignored; the server
  only ever sees what `pushScripts.js` uploads.