# PROJECT_CONTEXT — zscripts

_Built by `/learn` — overwritten each run. Changelog at the bottom._

## Project summary

**zscripts** is a script storage & distribution system: a **Cloudflare Worker** (Hono over R2) that stores scripts under their repo-relative paths, plus the **per-OS toolkits** authored in this repo. Authors edit files under `scripts/<os>/`, then publish via `pushScripts.js` (local) or GitHub Actions (push to `main` → prod, `staging` → `staging.<DOMAIN>`); end users consume with `curl -fsSL https://<DOMAIN>/<path> | bash`. `PUT /<path>` requires an `X-API-Key` header (fail-closed if the secret is unset); `GET /<path>` is public by design. Implemented today: the `zsc` shell toolkit for CachyOS (`scripts/cachyos/`, four commands: `zsc install update`, `zsc install qemu`, `zsc install zsc`, `zsc disk mount`). Windows (`scripts/windows/`) is a scaffold (`functions/.gitkeep` + a README documenting the planned shape and open decisions). Repo: **`github.com/zoee-curious/zscripts`** (private). Status: server core, toolkit, and branch-based CI done. This run re-verified locally: **11/11 route tests pass, `tsc` exits clean, `bash -n` clean on all seven toolkit scripts**; shellcheck is not installed on this machine (CI gates it). The `install qemu` guest-internet fix (ufw virbr0 rules + IPv4 forwarding) was verified end-to-end by the user in a nested-VM test (VM inside a VM on the default NAT network). Git state: on branch `feat/install-qemu` at `staging`'s commit `7481ca8`; the uncommitted work is `scripts/cachyos/functions/install-qemu.sh` (untracked), `.github/workflows/deploy.yml` (comment fix), and this file (under user review); local `staging` matches `origin/staging`; `origin/main` is still at the initial commit.

## Structure tree

```
zscripts/
├── package.json           # root tooling: push / push:dev / push:staging / push:dry + server:* passthroughs
├── pushScripts.js         # publisher: compile each OS dir, then PUT files to dev (localhost) / staging / prod (X-API-Key)
├── .gitignore             # ignores generated artifacts scripts/*/zsc.*
├── README.md              # big-picture docs; deep detail lives in the scoped files it links to
├── AGENTS.md              # root agent rules not yet in CONVENTIONS.md (env-var naming: common names, no project prefix)
├── .github/
│   ├── workflows/
│   │   └── deploy.yml     # CI: verify (typecheck+tests+shellcheck) → main→prod / staging→staging; deploy → poll /health → push
│   ├── deploy-setup.md    # one-time repo+vars+secrets setup via gh CLI
│   └── deploy.env.example # checklist of repo Variables/Secrets (checklist only, not read by CI)
├── scripts/               # one directory per OS — multi-OS by design
│   ├── cachyos/           # `zsc` shell toolkit (implemented, reference implementation)
│   │   ├── start.sh       # globals + helpers (log/info/warn/error/die, require_root, COMMANDS); LOADED guard
│   │   ├── main.sh        # CLI dispatcher; longest-match on command words; dev mode sources functions/
│   │   ├── compile.sh     # merges start.sh + functions/*.sh + main.sh → zsc.sh (COMPILED=1 header)
│   │   ├── .rules/        # toolkit rules docs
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
│   │       ├── install-qemu.sh    # `zsc install qemu`: QEMU/KVM setup from 0 — pacman -Syu --needed --noconfirm with
│   │       │                      # qemu-full virt-manager virt-install edk2-ovmf swtpm dnsmasq dmidecode; KVM module
│   │       │                      # load; libvirtd (or modular daemons) enable+start; guest-internet plumbing: IPv4
│   │       │                      # forwarding ensured+persisted (/etc/sysctl.d/99-qemu-ip-forward.conf) and, when ufw
│   │       │                      # is active, virbr0 allow/route rules + reload (firewall verdict always printed);
│   │       │                      # default NAT network define/start/autostart; user → libvirt group; verification
│   │       │                      # summary. Idempotent.
│   │       ├── install-update.sh  # `zsc install update`: rate-mirrors + pacman -Syu (yay, paru)
│   │       │                      # + pacs/yays/parus shell helpers for bash/zsh/fish (idempotent blocks)
│   │       └── install-zsc.sh     # `zsc install zsc`: install/reinstall zsc itself → /usr/local/bin/zsc;
│   │                              # source = BASE_URL env → ~/.config/zsc/base_url → https://sc.zoee.fun
│   └── windows/           # scaffold: functions/.gitkeep + README.md (planned shape, open decisions)
├── .skills/
│   ├── CONVENTIONS.md     # repo-wide agent rules (English-only content, git permissions, context trust, context maintenance)
│   └── learn/             # this skill (SKILL.md + PROJECT_CONTEXT.md)
└── server/                # the Cloudflare Worker app
    ├── src/index.ts       # Hono app: GET /health, GET /:os/install (alias: serve + BASE_URL origin injection), GET /:path (public R2 read), PUT /:path (X-API-Key + key policy + size cap)
    ├── cloudflare.config.ts  # cf/config defineConfig: worker name, domain, R2 binding, API_KEY secret; .env loader
    ├── package.json       # cf CLI (beta) + hono 5 + vite 8 + @cloudflare/vite-plugin; typecheck = cf workers types && tsc
    ├── tsconfig.json      # strict, module Preserve, types: [], includes .cloudflare/types
    ├── vite.config.ts     # @cloudflare/vite-plugin, minified build
    ├── test/index.test.mjs  # route/smoke tests — Node's built-in runner, mocked R2, zero deps (14 tests)
    ├── README.md / AGENTS.md  # full server docs / agent rules (cf CLI not wrangler, Hono CLI, generated Env)
    ├── .gitignore         # ignores dist/, .cloudflare/, node_modules/, .env, .dev.vars, logs, .DS_Store
    ├── .env               # real DOMAIN/WORKER_NAME/R2_BUCKET_NAME/API_KEY — gitignored (exists locally)
    ├── .env.example       # template (committed); .dev.vars is a symlink → .env (gitignored)
    └── .cloudflare/       # miniflare local state + generated types — gitignored
```

## Architecture & main flows

- **Server** (`server/src/index.ts`, default-export Hono app `new Hono<{ Bindings: Env }>()`; `Env` generated by `cf workers types`, never hand-written):
  - `GET /health` → `{ ok: true }`; liveness probe, registered before the catch-all; CI polls it after deploy.
  - `GET /:os/install` → friendly installer alias (registered before the catch-all): validates the OS name against `[a-z0-9-]+` (else 404), serves the canonical R2 key `/scripts/<os>/functions/install-zsc.sh` (404 if absent) with a 3-line prologue prepended — `BASE_URL="${BASE_URL:-<origin>}"; export BASE_URL`, origin = `new URL(c.req.url).origin`, injected only when it matches `^https?://[A-Za-z0-9.-]+(:[0-9]+)?$` (Host is client-controlled; odd origins get no prologue) — so `curl -fsSL <server>/<os>/install | bash` downloads zsc.sh **from the server it curled** (dev/staging/prod automatically; explicit `BASE_URL` still wins; no `-L` needed since there is no redirect). Verified under `cf dev`: the injected origin follows the real request host:port, not the `domains:` value in `cloudflare.config.ts`. Canonical path served untouched.
  - `GET /:path{.*}` → `c.env.BUCKET.get(key)`, streams body + saved content-type + etag, else 404. Public, unlimited, no path validation.
  - `PUT /:path{.*}` → requires `X-API-Key` matching the `API_KEY` secret (constant-time `timingSafeEqual`; **fail-closed** when the secret is unset → 401; auth checked before validation). Then a **key policy**: path-safe segments `[A-Za-z0-9._-]`, each starting alphanumeric, ≤ 200 chars, no empty segments (dotfiles/traversal/junk keys → 400) — implemented as plain string loops (`isValidKey`/`isOnlyChars`/`startsAlphanumeric`, no regex) — and a declared `Content-Length` over 1 MiB → 413 (best-effort cap; chunked-without-header not capped). Valid → stores body in R2 with the request content-type as metadata; 204. R2 key = URL path exactly; no mapping layer, no DB. Covered by `server/test/index.test.mjs` (14 tests).
- **Worker declaration** (`server/cloudflare.config.ts`): `defineConfig` from `cf/config`; entrypoint imported with `with { type: 'cf-worker' }`; ownership values (`WORKER_NAME`, `DOMAIN`, `R2_BUCKET_NAME`) read from `server/.env` via a local `loadEnvFile` helper (env vars override the file; missing → throws pointing at `.env.example`); bindings `BUCKET` = `bindings.r2({name})`, `API_KEY` = `bindings.secret()`; compatibility date 2026-10-06. Build/run via the **`cf` CLI (beta), not wrangler**.
- **Publisher** (`pushScripts.js`): for each OS dir under `scripts/` (or `--os <name>`): run `compile.sh` if present (warn for `compile.ps1` on non-Windows / no compile script), then `PUT` every file under `functions/` plus compiled `zsc.*` artifacts, keyed by repo-relative path, `X-API-Key` header, 30s timeout, exit 1 on any failure. Values from env or `server/.env` (`DEV_URL` default `http://localhost:5173`; `STAGING_URL` default `https://staging.$DOMAIN`; `PROD_URL` overrides `https://$DOMAIN`). Options: `--target dev|staging|prod` (required; dev = local dev server), `--os`, `--dry-run`, `--no-compile`.
- **CI** (`.github/workflows/deploy.yml`): push to `main`/`staging` (paths: server/, scripts/, pushScripts.js, package.json, the workflow) or `workflow_dispatch`. Branch picks environment: `main` → prod; `staging` → staging (`staging.$DOMAIN`, `-staging` worker/bucket). Separate concurrency groups, queued never cancelled. Steps: `npm ci --prefix server` → **verification gate: typecheck + `npm test` + shellcheck on the toolkit scripts** → resolve target (fail fast if Variables unset) → (staging) auto-create staging R2 bucket via CF API (tolerates "already exists") → `cf deploy` with `API_KEY` passed via `--secrets-file` (JSON, jq-escaped — first-deploy chicken-and-egg fix) → poll `/health` (36 × 5s) → `npm run push` (prod) / `npm run push:staging` with `STAGING_URL`. Repo Variables: `DOMAIN`, `WORKER_NAME`, `R2_BUCKET_NAME`; Secrets: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `API_KEY`. Node 26.
- **Toolkit** (`scripts/cachyos/`): `main.sh` dispatches by the longest matching run of command words (`install-update.sh` → `zsc install update`; `declare -F` check, remaining args passed through); built-in `help`/`version`. Each command file works in three run modes (.rules/FUNCTIONS.md): standalone, `curl | bash` remote (body must be plain bash — no start.sh helpers/globals), compiled into `zsc.sh`. `install_update()`: `sudo -v` once + keep-alive loop stopped by a `RETURN` trap → `cachyos-rate-mirrors` (skipped if absent) → `pacman -Syu --needed --noconfirm yay paru` → idempotent managed blocks (`_zsc_upsert_block`, `# >>> zsc updaters` markers) installing `pacs`/`yays`/`parus` into bash/zsh/fish configs + prints `source` hints for the current session. `install_zsc()`: installs/reinstalls the toolkit itself — resolves the source base URL (**`BASE_URL` env → `~/.config/zsc/base_url` provenance file → default `https://sc.zoee.fun`**; staging = `https://staging.sc.zoee.fun`, local = `http://localhost:5173` via the env var), downloads `<base>/scripts/cachyos/zsc.sh`, sanity-checks it (bash shebang + `COMPILED=1` marker + `bash -n`), `sudo install -Dm 0755` to `/usr/local/bin/zsc` (PATH-visible from bash/fish/zsh with no shell config), records the base URL for the next reinstall. `disk_mount()`: interactive fstab-mount wizard — hierarchical lsblk table (parent from `PKNAME`), MOUNTED YES/NO from findmnt **or** fstab registration (valid lines only), fstype-specific fstab template, UUID-first registration with retries then LABEL then device path, dup detection distinguishing re-mount vs refuse, `sudo mount -a` with **fstab rollback from a backup on failure**. `install_qemu()`: QEMU/KVM from zero — warns (never fails) on missing vmx/svm CPU flags → `pacman -Syu --needed --noconfirm qemu-full virt-manager virt-install edk2-ovmf swtpm dnsmasq dmidecode` → `modprobe kvm_intel`/`kvm_amd` if needed → enables the libvirt daemon (`libvirtd.service`, falling back to the modular `virt*qemud`-style units newer Arch ships) → **guest-internet plumbing** (ensures `net.ipv4.ip_forward=1`, persisted via `/etc/sysctl.d/99-qemu-ip-forward.conf` when it was off; when ufw is the active firewall adds `ufw allow in/out on virbr0` + `ufw route allow in/out on virbr0` + `ufw reload` — ufw's default FORWARD policy is DROP, which otherwise silently blocks guest internet, ArchWiki Libvirt § "UFW firewall blocking Libvirt"; firewalld needs no action, libvirt manages its own zone; the firewall verdict — ufw active / installed-but-inactive / absent, firewalld, none — and the forwarding state are always printed for debuggability) → default NAT network (define minimal XML if missing, start + autostart; start failures are warnings) → adds `${SUDO_USER:-$(id -un)}` to the `libvirt` group → prints verification summary + `virt-manager`/`virt-install` next steps. Idempotent; keep-alive sudo trap like `install_update()`. **Guest-internet fix verified end-to-end by the user in a nested-VM test (2026-12-14).**
- **Windows toolkit** (`scripts/windows/`): not implemented; README documents the planned shape (`start.ps1`, `main.ps1`, `compile.ps1`, `functions/*.ps1`) and three open decisions (PowerShell version floor 5.1 vs 7+, remote run mode, first command).

## Feature inventory

- HTTP API: `GET /health`, `GET /<path>` (public script download), `PUT /<path>` (key-authenticated write).
- CLI: `pushScripts.js` (publish toolkits to dev/staging/prod; dry-run; per-OS filter).
- Toolkit: `zsc help | version | install update | install qemu | install zsc | disk mount` (+ `pacs`/`yays`/`parus` shell helpers after `install update`; full QEMU/KVM + libvirt stack with guest internet through NAT via `install qemu`; self-install/reinstall to `/usr/local/bin/zsc` via `install zsc`; interactive fstab registration + mount via `disk mount`).
- Tests: server route tests (`npm test --prefix server`, 11 cases, zero deps).
- CI: deploy worker + auto-push scripts for prod (main) and staging (staging); staging bucket auto-provisioning.

## Conventions & tooling

- **Everything committed is English** (`.skills/CONVENTIONS.md`); other languages only in chat.
- **Git**: never commit/push without explicit user permission; push to `staging` only while testing (triggers staging deploy); never push `main` unless explicitly asked (prod release); no force-push/history rewrite. Conventional commits (`feat(server): …`, `fix(ci): …`).
- **Verification**: `npm run server:typecheck`, `npm test --prefix server` (Node built-in runner, 14 route tests, zero deps), and `shellcheck` on the toolkit scripts — all three run as a CI gate before deploy. Tests + typecheck + `bash -n` re-verified locally this run (11/11, tsc clean, all scripts clean); **shellcheck is not installed on this machine** — rely on CI or install it. `npm run push:dry` = compile + plan (safe). App exercise via Hono CLI (`npx hono fetch …`) from `server/`, not a dev server. `cf` is beta → `npx cf --help` / `cf cli search`.
- **Generated files**: `scripts/*/zsc.*` (gitignored; regenerate via `compile.sh`, deterministic); `Env` type in `server/.cloudflare/types` (regenerate via typecheck); `.dev.vars` symlink → `.env`.
- **Secrets**: `server/.env` (local, gitignored) + worker secret + GitHub secret must all agree; rotating `API_KEY` touches 3 places.
- Naming: one file per command; function name = filename with `-`/spaces → `_`; the dispatcher joins words with `IFS=-`. Env vars: common names without project prefix (`BASE_URL`, not `ZSC_BASE_URL`; root `AGENTS.md`).
- Doc scoping: root README = big picture only; server docs in `server/README.md`/`AGENTS.md`; toolkit rules in `scripts/cachyos/.rules/`; CI checklist in `.github/deploy.env.example`.
- **PROJECT_CONTEXT maintenance** (`.skills/CONVENTIONS.md` → "Project context: maintenance rules"): update after any activity (structure tree included, whenever files change); changelog capped at three past entries + the one new entry; uncommitted/unpushed state = under user review → never in recommendations or dangerous things; executed items are deleted outright.
- Package manager: npm (`server/package-lock.json`).

## Important / dangerous things

- `GET` is public and unlimited — never store anything private. No rate limiting on either route. PUT keys/bodies are validated (policy + 1 MiB declared cap — see Architecture); the cap is best-effort for chunked bodies without `Content-Length` (accepted: only key holders write).
- `GET /health` shadows a hypothetical R2 key named `health` (static route wins) — trivial; documented in server/README gotchas.
- `PUT` fails closed when the `API_KEY` secret is unset; wrong/missing key → 401 by design.
- `zsc.sh` and `.cloudflare/types` are generated — never hand-edit. The server only ever sees what pushScripts.js uploads.
- `install_update()` performs a real system update, `install_qemu()` performs a real `-Syu` + installs system services/groups + (when ufw is active) adds firewall rules and writes `/etc/sysctl.d/`, and `disk_mount()` edits `/etc/fstab` — stub pacman/sudo/ufw/virsh (or use a VM) when testing; `disk_mount()` rolls back the fstab edit if `mount -a` fails.
- CI deploys only after the verification gate (typecheck + tests + shellcheck) passes.
- Toolkit source files carry targeted shellcheck disable directives (deliberate quoting / cross-file vars) — don't remove them without understanding why they exist.
- `timingSafeEqual` early-returns on length mismatch (leaks key length only — negligible for hex keys).
- Skipped files: `server/package-lock.json` (lockfile), `server/.cloudflare/` + `node_modules/` (gitignored state), compiled `zsc.sh` (generated; header verified only).

## Recommendations & next steps

- **P2 — zsc-dispatcher smoke test**: the server has route tests, but the toolkit dispatcher (`main.sh` longest-match, argument passthrough) has no automated test yet.
- **P2 — First Windows command**: needs the user's decisions first (PowerShell version floor, remote run mode — see `scripts/windows/README.md`), then implement `start.ps1`/`main.ps1`/`compile.ps1` + one command.

## Changelog

Three past entries + the latest one (per the maintenance rules); older history is summarized in the last line.

- 2026-12-14 16:25 — Post-run (not a full /learn): **`GET /:os/install` made multi-OS-ready** — the hardcoded `install-zsc.sh` key became an ordered `INSTALLER_DIALECTS` list (suffix + per-dialect unsafe-chars + prologue builder); the route walks the list trying exact R2 keys (R2 `get()` has no wildcards), first hit wins, none → 404. Only `.sh` is registered today; a commented example shows the `.ps1` entry (PowerShell prologue, `'` as the only unsafe char) to add when the Windows toolkit lands. Behavior unchanged: 14/14 tests, `tsc` clean, live dev server still serves the prologue and 404s `/windows/install`. `server/README.md` routes row updated. Not committed (under user review).
- 2026-12-14 16:15 — Post-run (not a full /learn): **repo-wide regex reduction** (user preference: prefer plain, human-debuggable code over regex even when longer). `server/src/index.ts`: the three regexes (OS name, origin guard, key policy) replaced with plain-string helpers (`isOnlyChars`, `startsAlphanumeric`, `isValidKey`, `isSafeInsideShellQuotes` — origin guard is now a denylist of shell-quote-breaking chars `" $ \`` + backslash); `pushScripts.js` + `server/cloudflare.config.ts`: hand-rolled `.env` line parser (`parseEnvLine`), `startsWith('zsc.')`, trailing-slash loop; toolkit scripts: `install-zsc.sh` shebang check → exact string compare + `grep -qxF`, `install-qemu.sh` → fixed-string `grep -e vmx -e svm`, lsmod prefix loop, `_zsc_unit_exists` (awk column equality), ufw verdict via `case` glob, group-membership loop, `install-update.sh` managed-block delete → awk `index()` state machine (verified byte-identical to the old sed on 6 edge cases), `disk-mount.sh` trim (edge-only loops, verified identical) + slug char loop (non-ASCII handling now consistent across locales — the only intentional behavior difference). Remaining greps are fixed-string only. Verified: 14/14 tests, `tsc` clean, `bash -n` clean, `zsc.sh` recompiled, `pushScripts.js --dry-run` OK. Rule recorded in root `AGENTS.md`. Not committed (under user review).
- 2026-12-14 10:12 — Post-run (not a full /learn): **`GET /:os/install` reworked from 302-redirect to serve-with-injection** — the alias now serves `scripts/<os>/functions/install-zsc.sh` directly with a prepended prologue defaulting `BASE_URL` to the request's own origin, so `curl -fsSL <server>/cachyos/install | bash` needs no `BASE_URL` and no `-L` (the redirect version confused VM testing: plain curl showed an empty body). Origin validated against a strict http(s) pattern (Host is client-controlled). Verified live against the running `cf dev`: injected origin tracks the real request host:port (LAN IP / localhost), not the `domains:` config. 14/14 tests pass (3 alias tests rewritten), `tsc` clean; `server/README.md` + this file updated. Not committed (under user review).
- Earlier: added `GET /:os/install` alias route (09:50); fixed stale dev-era CI comments (08:44); full `/learn` run (08:40); `install-qemu.sh` guest-internet fix round 2 (08:25); `install-qemu.sh` guest-internet fix round 1 (07:56); full `/learn` run (06:55); staging rename `dev` → `staging` (05:20); full `/learn` 05:10; `disk-mount.sh` accuracy fix (04:40); improve rounds 2–3 (04:15/04:16); `install-zsc.sh` added (03:05); first `curl | bash` VM test fixes (04:00); `disk-mount.sh` created (03:45); audit-vs-rules pass (02:55); root `AGENTS.md` env-var naming rule, `ZSC_BASE_URL`→`BASE_URL` (03:15); toolkit rules moved to `.rules/` (02:45); maintenance rules formalized in CONVENTIONS (00:20); hardening session 00:15; full `/learn` 2026-12-13 23:59; rules/docs rework, repo move to `zoee-curious/zscripts` + branch-based CI, runs 1–14.