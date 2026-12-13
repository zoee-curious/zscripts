# PROJECT_CONTEXT — zscripts

_Built by `/learn` — overwritten each run. Changelog at the bottom._

## Project summary

**zscripts** is a script storage & distribution system: a **Cloudflare Worker** (Hono over R2) that stores scripts under their repo-relative paths, plus the **per-OS toolkits** authored in this repo. Authors edit files under `scripts/<os>/`, then publish via `pushScripts.js` (local) or GitHub Actions (push to `main` → prod `sc.zoee.fun`, `staging` → staging `staging.sc.zoee.fun`); end users consume with `curl -fsSL https://<DOMAIN>/<path> | bash`. `PUT /<path>` requires an `X-API-Key` header (fail-closed if the secret is unset); `GET /<path>` is public by design. Implemented today: the `zsc` shell toolkit for CachyOS (`scripts/cachyos/`, three commands: `zsc install update`, `zsc install zsc`, `zsc disk mount`). Windows (`scripts/windows/`) is a scaffold (`functions/.gitkeep` + a README documenting the planned shape and open decisions). Repo: **`github.com/zoee-curious/zscripts`** (private). Status: server core, toolkit, and branch-based CI done and staging-verified in earlier runs; this run re-verified locally — **11/11 route tests pass and `tsc` exits clean**. Neutral git state: `dev` is ahead of `origin/dev` (under user review), `disk-mount.sh` is a new untracked file, and local `main` is still at "first commit" (a first release means fast-forwarding `main` to `dev`'s contents — explicit user request only).

## Structure tree

```
zscripts/
├── package.json           # root tooling: push / push:dev / push:staging / push:dry + server:* passthroughs
├── pushScripts.js         # publisher: compile each OS dir, then PUT files to dev (localhost) / staging / prod (X-API-Key)
├── .gitignore             # ignores generated artifacts scripts/*/zsc.*
├── README.md              # big-picture docs; deep detail lives in the scoped files it links to
├── AGENTS.md              # root agent rules not yet in CONVENTIONS.md (env-var naming: common names, no project prefix)
├── .github/
│   ├── deploy.yml         # CI: verify (typecheck+tests+shellcheck) → main→prod / dev→staging; deploy → poll /health → push
│   ├── deploy-setup.md    # one-time repo+vars+secrets setup via gh CLI
│   └── deploy.env.example # checklist of repo Variables/Secrets (checklist only, not read by CI)
├── scripts/               # one directory per OS — multi-OS by design
│   ├── cachyos/           # `zsc` shell toolkit (implemented, reference implementation)
│   │   ├── start.sh       # globals + helpers (log/info/warn/error/die, require_root, COMMANDS); LOADED guard
│   │   ├── main.sh        # CLI dispatcher; longest-match on command words; dev mode sources functions/
│   │   ├── compile.sh     # merges start.sh + functions/*.sh + main.sh → zsc.sh (COMPILED=1 header)
│   │   ├── .rules/        # toolkit rules docs (more topics planned, e.g. TESTING.md)
│   │   │   └── FUNCTIONS.md  # rules + template for functions/*.sh
│   │   ├── zsc.sh         # COMPILE OUTPUT — gitignored, never edit by hand
│   │   └── functions/
│   │       ├── disk-mount.sh      # `zsc disk mount`: interactive wizard — hierarchical disk table (partitions indented
│   │       │                      # under their parent disk via PKNAME) with MOUNTED YES/NO (only NO rows selectable,
│   │       │                      # by # or device name/path; prompts read /dev/tty so `curl | bash` works) → fstab
│   │       │                      # template per fstype (ntfs3/exfat/btrfs/ext4, else defaults) → confirm (Enter = NO)
│   │       │                      # → register by UUID (retries: sudo blkid, blkid -p; fallback LABEL=, then device
│   │       │                      # path) with dup-safe logic — valid fstab lines only (comments never count), matches
│   │       │                      # UUID OR LABEL OR device path for "already registered", distinguishes re-mount
│   │       │                      # (same disk, same mount point) from refuse (mount point used by another disk)
│   │       │                      # → sudo mount -a; rollback from backup on mount failure
│   │       ├── install-update.sh  # `zsc install update`: rate-mirrors + pacman -Syu (yay, paru)
│   │       │                      # + pacs/yays/parus shell helpers for bash/zsh/fish (idempotent blocks)
│   │       └── install-zsc.sh     # `zsc install zsc`: install/reinstall zsc itself → /usr/local/bin/zsc;
│   │                              # source = BASE_URL env → ~/.config/zsc/base_url → https://sc.zoee.fun
│   └── windows/           # scaffold: functions/.gitkeep + README.md (planned shape, open decisions)
├── .skills/
│   ├── CONVENTIONS.md     # repo-wide agent rules (English-only content, git permissions, context trust, context maintenance)
│   └── learn/             # this skill (SKILL.md + PROJECT_CONTEXT.md)
└── server/                # the Cloudflare Worker app
    ├── src/index.ts       # Hono app: GET /health, GET /:path (public R2 read), PUT /:path (X-API-Key + key policy + size cap)
    ├── cloudflare.config.ts  # cf/config defineConfig: worker name, domain, R2 binding, API_KEY secret; .env loader
    ├── package.json       # cf CLI (beta) + hono 5 + vite 8 + @cloudflare/vite-plugin; typecheck = cf workers types && tsc
    ├── tsconfig.json      # strict, module Preserve, types: [], includes .cloudflare/types
    ├── vite.config.ts     # @cloudflare/vite-plugin, minified build
    ├── test/index.test.mjs  # route/smoke tests — Node's built-in runner, mocked R2, zero deps (11 tests)
    ├── README.md / AGENTS.md  # full server docs / agent rules (cf CLI not wrangler, Hono CLI, generated Env)
    ├── .gitignore         # ignores dist/, .cloudflare/, node_modules/, .env, .dev.vars, logs, .DS_Store
    ├── .env               # real DOMAIN/WORKER_NAME/R2_BUCKET_NAME/API_KEY — gitignored (exists locally)
    ├── .env.example       # template (committed); .dev.vars is a symlink → .env (gitignored)
    └── .cloudflare/       # miniflare local state + generated types — gitignored
```

## Architecture & main flows

- **Server** (`server/src/index.ts`, default-export Hono app `new Hono<{ Bindings: Env }>()`; `Env` generated by `cf workers types`, never hand-written):
  - `GET /health` → `{ ok: true }`; liveness probe, registered before the catch-all; CI polls it after deploy.
  - `GET /:path{.*}` → `c.env.BUCKET.get(key)`, streams body + saved content-type + etag, else 404. Public, unlimited, no path validation.
  - `PUT /:path{.*}` → requires `X-API-Key` matching the `API_KEY` secret (constant-time `timingSafeEqual`; **fail-closed** when the secret is unset → 401; auth checked before validation). Then a **key policy**: path-safe segments `[A-Za-z0-9._-]*`, each starting alphanumeric, ≤ 200 chars, no empty segments (dotfiles/traversal/junk keys → 400), and a declared `Content-Length` over 1 MiB → 413 (best-effort cap; chunked-without-header not capped). Valid → stores body in R2 with the request content-type as metadata; 204. R2 key = URL path exactly; no mapping layer, no DB. Covered by `server/test/index.test.mjs` (11 tests).
- **Worker declaration** (`server/cloudflare.config.ts`): `defineConfig` from `cf/config`; entrypoint imported with `with { type: 'cf-worker' }`; ownership values (`WORKER_NAME`, `DOMAIN`, `R2_BUCKET_NAME`) read from `server/.env` via a local `loadEnvFile` helper (env vars override the file; missing → throws pointing at `.env.example`); bindings `BUCKET` = `bindings.r2({name})`, `API_KEY` = `bindings.secret()`; compatibility date 2026-10-06. Build/run via the **`cf` CLI (beta), not wrangler**.
- **Publisher** (`pushScripts.js`): for each OS dir under `scripts/` (or `--os <name>`): run `compile.sh` if present (warn for `compile.ps1` on non-Windows / no compile script), then `PUT` every file under `functions/` plus compiled `zsc.*` artifacts, keyed by repo-relative path, `X-API-Key` header, 30s timeout, exit 1 on any failure. Values from env or `server/.env` (`DEV_URL` default `http://localhost:5173`; `STAGING_URL` default `https://staging.$DOMAIN`; `PROD_URL` overrides `https://$DOMAIN`). Options: `--target dev|staging|prod` (required; dev = local dev server), `--os`, `--dry-run`, `--no-compile`.
- **CI** (`.github/workflows/deploy.yml`): push to `main`/`staging` (paths: server/, scripts/, pushScripts.js, package.json, the workflow) or `workflow_dispatch`. Branch picks environment: `main` → prod; `staging` → staging (`staging.$DOMAIN`, `-staging` worker/bucket). Separate concurrency groups, queued never cancelled. Steps: `npm ci --prefix server` → **verification gate: typecheck + `npm test` + shellcheck on the toolkit scripts** → resolve target (fail fast if Variables unset) → (staging) auto-create staging R2 bucket via CF API (tolerates "already exists") → `cf deploy` with `API_KEY` passed via `--secrets-file` (JSON, jq-escaped — first-deploy chicken-and-egg fix) → poll `/health` (36 × 5s) → `npm run push` (prod) / `npm run push:staging` with `STAGING_URL`. Repo Variables: `DOMAIN`, `WORKER_NAME`, `R2_BUCKET_NAME`; Secrets: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `API_KEY`. Node 26. (Earlier runs reported Variables/Secrets set in the old repo and a green staging deploy under the previous `dev` branch / `*-dev` naming; not re-verified this run.)
- **Toolkit** (`scripts/cachyos/`): `main.sh` dispatches by the longest matching run of command words (`install-update.sh` → `zsc install update`; `declare -F` check, remaining args passed through); built-in `help`/`version`. Each command file works in three run modes (.rules/FUNCTIONS.md): standalone, `curl | bash` remote (body must be plain bash — no start.sh helpers/globals), compiled into `zsc.sh`. `install_update()`: `sudo -v` once + keep-alive loop stopped by a `RETURN` trap → `cachyos-rate-mirrors` (skipped if absent) → `pacman -Syu --needed --noconfirm yay paru` → idempotent managed blocks (`_zsc_upsert_block`, `# >>> zsc updaters` markers) installing `pacs`/`yays`/`parus` into bash/zsh/fish configs + prints `source` hints for the current session. `install_zsc()` (functions/install-zsc.sh): installs/reinstalls the toolkit itself — resolves the source base URL (**`BASE_URL` env → `~/.config/zsc/base_url` provenance file → default `https://sc.zoee.fun`**; staging = `https://staging.sc.zoee.fun`, local = `http://localhost:5173` via the env var), downloads `<base>/scripts/cachyos/zsc.sh`, sanity-checks it (bash shebang + `COMPILED=1` marker + `bash -n`), `sudo install -Dm 0755` to `/usr/local/bin/zsc` (PATH-visible from bash/fish/zsh with no shell config), records the base URL for the next reinstall, then prints the installed version. `disk_mount()` (functions/disk-mount.sh): interactive fstab-mount wizard — hierarchical lsblk table (parent from `PKNAME`, partitions indented), MOUNTED YES/NO computed from findmnt **or** fstab registration (valid lines only; UUID/LABEL/device-path match), row-number or device-name selection, mount-point prompt (default `/mnt/<slug>`, absolute-path validated, refuses existing mount points), fstype-specific fstab template, y/N confirm (Enter = NO), UUID-first registration with retries (`sudo blkid`, `blkid -p`) then LABEL then device path, dup detection distinguishing re-mount vs refuse, `sudo mount -a` with **fstab rollback from a pre-change backup on failure**. All prompts read `/dev/tty` so `curl | bash` works.

## Feature inventory

- HTTP API: `GET /health`, `GET /<path>` (public script download), `PUT /<path>` (key-authenticated write).
- CLI: `pushScripts.js` (publish toolkits to dev/prod; dry-run; per-OS filter).
- Toolkit: `zsc help | version | install update | install zsc | disk mount` (+ `pacs`/`yays`/`parus` shell helpers after `install update`; self-install/reinstall to `/usr/local/bin/zsc` via `install zsc`; interactive fstab registration + mount via `disk mount`).
- Tests: server route tests (`npm test --prefix server`, 11 cases, zero deps).
- CI: deploy worker + auto-push scripts for prod (main) and staging (dev); staging bucket auto-provisioning.

## Conventions & tooling

- **Everything committed is English** (`.skills/CONVENTIONS.md`); other languages only in chat.
- **Git**: never commit/push without explicit user permission; push to `staging` only while testing (triggers staging deploy); never push `main` unless explicitly asked (prod release); no force-push/history rewrite. Conventional commits (`feat(server): …`, `fix(ci): …`).
- **Verification**: `npm run server:typecheck`, `npm test --prefix server` (Node built-in runner, 11 route tests, zero deps), and `shellcheck` on the toolkit scripts — all three run as a CI gate before deploy and pass locally (re-verified this run: 11/11 tests, tsc clean). `npm run push:dry` = compile + plan (safe). App exercise via Hono CLI (`npx hono fetch …`) from `server/`, not a dev server. `cf` is beta → `npx cf --help` / `cf cli search`.
- **Generated files**: `scripts/*/zsc.*` (gitignored; regenerate via `compile.sh`, deterministic); `Env` type in `server/.cloudflare/types` (regenerate via typecheck); `.dev.vars` symlink → `.env`.
- **Secrets**: `server/.env` (local, gitignored) + worker secret + GitHub secret must all agree; rotating `API_KEY` touches 3 places.
- Naming: one file per command; function name = filename with `-`/spaces → `_`; the dispatcher joins words with `IFS=-`.
- Doc scoping: root README = big picture only; server docs in `server/README.md`/`AGENTS.md`; toolkit rules in `scripts/cachyos/.rules/` (`FUNCTIONS.md` for command files; more topics may be added there); CI checklist in `.github/deploy.env.example`.
- **PROJECT_CONTEXT maintenance** (`.skills/CONVENTIONS.md` → "Project context: maintenance rules"): update after any activity (structure tree included, whenever files change); changelog capped at three past entries + the one new entry; uncommitted/unpushed state = under user review → never in recommendations or dangerous things; executed items are deleted outright.
- Package manager: npm (`server/package-lock.json`).

## Important / dangerous things

- `GET` is public and unlimited — never store anything private. No rate limiting on either route. PUT keys/bodies are validated (policy + 1 MiB declared cap — see Architecture); the cap is best-effort for chunked bodies without `Content-Length` (accepted: only key holders write).
- `GET /health` shadows a hypothetical R2 key named `health` (static route wins) — trivial; documented in server/README gotchas.
- `PUT` fails closed when the `API_KEY` secret is unset; wrong/missing key → 401 by design.
- `zsc.sh` and `.cloudflare/types` are generated — never hand-edit. The server only ever sees what pushScripts.js uploads.
- `install_update()` performs a real system update and `disk_mount()` edits `/etc/fstab` — stub pacman/sudo (or use a VM) when testing; `disk_mount()` rolls back the fstab edit if `mount -a` fails.
- CI deploys only after the verification gate (typecheck + tests + shellcheck) passes.
- Toolkit source files carry targeted shellcheck disable directives (deliberate quoting / cross-file vars) — don't remove them without understanding why they exist.
- `timingSafeEqual` early-returns on length mismatch (leaks key length only — negligible for hex keys).
- Skipped files: `server/package-lock.json` (lockfile), `server/.cloudflare/` + `node_modules/` (gitignored state), compiled `zsc.sh` (generated; header verified only).

## Recommendations & next steps

- **P2 — zsc-dispatcher smoke test**: the server has route tests, but the toolkit dispatcher (`main.sh` longest-match, argument passthrough) has no automated test yet.
- **P2 — First Windows command**: needs the user's decisions first (PowerShell version floor, remote run mode — see `scripts/windows/README.md`), then implement `start.ps1`/`main.ps1`/`compile.ps1` + one command.

## Changelog

Three past entries + the latest one (per the maintenance rules); older history is summarized in the last line.

- 2026-12-14 05:20 — Post-run (not a full /learn): **staging rename `dev` → `staging`** (user decision: `--target dev|staging|prod`, branch `dev` renamed to `staging`, all CF resources renamed). `pushScripts.js` gained the `staging` target (default `https://staging.$DOMAIN`, `STAGING_URL` override; `dev` stays = localhost); `package.json` gained `push:staging`; CI triggers on `main`/`staging`, derives `staging.$DOMAIN` + `*-staging` worker/bucket, pushes via `push:staging`/`push` with the matching URL override; docs updated (README, server/README, deploy-setup, deploy.env.example, CONVENTIONS, install-zsc.sh staging hints; `zsc.sh` recompiled). Verified: dry-run resolves all three targets, invalid target rejected, `bash -n` clean. **Pending (infra, needs user action):** create GitHub branch `staging` (from `dev`), Cloudflare rename of worker/bucket/custom-domain `dev.*`→`staging.*` + cleanup of old `-dev` resources.
- 2026-12-14 05:10 — **Full `/learn` run**: re-read every tracked file + `disk-mount.sh`; verified server code against the previous context (no drift). Re-verified locally: 11/11 route tests pass, `tsc` exits clean. Summary/tree/architecture refreshed (disk-mount wizard details, feature inventory, verification status); git-state notes normalized per maintenance rules (uncommitted/unpushed work kept as a neutral status mention only).
- 2026-12-14 04:40 — Post-run (not a full /learn): `disk-mount.sh` accuracy fix from the user's third VM test (sda1 registered as `/dev/sda1` but table said NO) — fstab matching moved into two helpers (`_disk_mount_fstab_source` / `_disk_mount_fstab_mountpoint`) that match **field-exact on valid lines only**: commented-out entries (`#UUID=…`, indented comments, comments with the mountpoint in field 2) never count as duplicates nor as "registered". The table's YES check now matches UUID **or** LABEL **or** device path (fixes UUID-less disks showing NO while registered); the duplicate logic distinguishes "same disk, different identifier, same mount point" (→ re-mount) from "mount point used by another disk" (→ refuse). Unit-tested against a fake fstab with comment traps + the real local fstab.
- Earlier: `disk-mount.sh` improve rounds 2–3 (04:15/04:16 — hierarchical table, `lsblk -s` bug fix, UUID-first registration with retries, mount-point dup logic); `install-zsc.sh` added (03:05); first `curl | bash` VM test fixes (04:00); `disk-mount.sh` created (03:45); audit-vs-rules pass (02:55); root `AGENTS.md` env-var naming rule, `ZSC_BASE_URL`→`BASE_URL` (03:15); toolkit rules moved to `.rules/` (02:45); maintenance rules formalized in CONVENTIONS (00:20); hardening session 00:15 (PUT policy + tests + CI gate); full `/learn` run 2026-12-13 23:59; rules/docs rework, repo move to `zoee-curious/zscripts` + branch-based CI (staging verified green), runs 1–14 (toolkit, `.env` ownership, PUT auth, CI + `/health`, English normalization, re-verifications).