# PROJECT_CONTEXT — zscripts

_Built by `/learn` — overwritten each run. Changelog at the bottom._

## Project summary

**zscripts** is a script storage & distribution system: a **Cloudflare Worker** (Hono over R2) that stores scripts under their repo-relative paths, plus the **per-OS toolkits** authored in this repo. Authors edit files under `scripts/<os>/`, then publish via `pushScripts.js` (local) or GitHub Actions (push to `main` → prod, `staging` → `staging.<DOMAIN>`); end users consume with `curl -fsSL https://<DOMAIN>/<path> | bash`. `PUT /<path>` requires an `X-API-Key` header (fail-closed if the secret is unset); `GET /<path>` is public by design. Implemented today: the `zsc` shell toolkit for CachyOS (`scripts/cachyos/`, seven commands: `zsc install update`, `zsc install qemu`, `zsc install strata-app`, `zsc install strata-cli`, `zsc install zsc`, `zsc disk mount`, `zsc profile <verb>` + the catalog profiles `updaters` and `zoee`). Windows (`scripts/windows/`) is a scaffold (`functions/.gitkeep` + a README documenting the planned shape and open decisions). Repo: **`github.com/zoee-curious/zscripts`** (private). Status: server core, toolkit, and branch-based CI done; PR #1 merged into `staging`; the folder-tree restructure + short-path URLs + profile catalog (commits `e75efbd`, `9e54f78`) are pushed and **staging is verified live and current** this run (`/health` 200; `profile.sh`, `install/zsc.sh` and the compiled `zsc.sh` served from staging are byte-identical to local, including a freshly recompiled `zsc.sh`). Production (`main`) has not been released — `origin/main` is still the initial commit and `sc.zoee.fun` does not answer; releasing is a user decision (push to `main` = prod deploy). This run re-verified locally: **18/18 route tests pass, `tsc` exits clean, shellcheck clean on all toolkit scripts (shellcheck IS installed on this machine now — `~/.local/bin/shellcheck`), `bash -n` clean, `pushScripts.js --dry-run` plans 8 files**. Git state: on branch `staging` (clean tree) at `9e54f78` == `origin/staging`; nothing under review.

## Structure tree

```
zscripts/
├── package.json           # root tooling: push / push:dev / push:staging / push:dry + server:* passthroughs
├── pushScripts.js         # publisher: compile each OS dir, then PUT files to dev (localhost) / staging / prod (X-API-Key)
├── .gitignore             # ignores generated artifacts scripts/*/zsc.*, dist/, node_modules/, .env, .dev.vars
├── README.md              # big-picture docs; deep detail lives in the scoped files it links to
├── AGENTS.md              # root agent rules not yet in CONVENTIONS.md (env-var naming: common names, no project prefix; minimize regex)
├── .github/
│   ├── workflows/
│   │   └── deploy.yml     # CI: verify (typecheck+tests+shellcheck) → main→prod / staging→staging; deploy → poll /health → push
│   ├── deploy-setup.md    # one-time repo+vars+secrets setup via gh CLI
│   └── deploy.env.example # checklist of repo Variables/Secrets (checklist only, not read by CI)
├── scripts/               # one directory per OS — multi-OS by design
│   ├── cachyos/           # `zsc` shell toolkit (implemented, reference implementation)
│   │   ├── start.sh       # globals + helpers (log/info/warn/error/die, require_root, COMMANDS); LOADED guard
│   │   ├── main.sh        # CLI dispatcher; longest-match on command words; dev mode sources functions/ recursively
│   │   ├── compile.sh     # merges start.sh + functions/** (recursive, sorted by path) + main.sh → zsc.sh (COMPILED=1 header)
│   │   ├── .rules/        # toolkit rules docs
│   │   │   └── FUNCTIONS.md  # rules + template for command files (three run modes, five sections, hard rules;
│   │   │                     # path-relative naming: segments = command words; sudo rules; shell helper rules)
│   │   ├── zsc.sh         # COMPILE OUTPUT — gitignored, never edit by hand
│   │   ├── functions/     # one folder per command group — the path relative to here defines the command words
│   │       ├── install/
│   │       │   ├── update.sh    # `zsc install update`: pure system update — rate-mirrors → pacman -Syu (yay paru) →
│   │       │   │                # full AUR update via yay/paru -Syu (failures = warnings, not fatal); touches no
│   │       │   │                # shell config (the pacs/yays/parus helpers moved to the profile catalog)
│   │       │   ├── qemu.sh      # `zsc install qemu`: QEMU/KVM setup from 0 — pacman -Syu --needed --noconfirm with
│   │       │   │                # qemu-full virt-manager virt-install edk2-ovmf swtpm dnsmasq dmidecode; KVM module
│   │       │   │                # load; libvirtd (or modular daemons) enable+start; guest-internet plumbing: IPv4
│   │       │   │                # forwarding ensured+persisted (/etc/sysctl.d/99-qemu-ip-forward.conf) and, when ufw
│   │       │   │                # is active, virbr0 allow/route rules + reload (firewall verdict always printed);
│   │       │   │                # default NAT network define/start/autostart; user → libvirt group; verification
│   │       │   │                # summary. Idempotent. Guest-internet fix verified end-to-end by the user (nested VM).
│   │       │   ├── strata-app.sh # `zsc install strata-app`: install the Strata DESKTOP APP (AppImage) for the
│   │       │   │                # current user — fetches the latest release from the GitHub API, strips the
│   │       │   │                # leading v from the tag, matches the asset whose file name is EXACTLY
│   │       │   │                # Strata-<version>-linux-x86_64.AppImage (plain string equality; the .sig
│   │       │   │                # sibling can never match), downloads to a temp file in PARALLEL RANGES
│   │       │   │                # (~300 MB; 16 MB chunks × 4 flows with retries, assembly verified against
│   │       │   │                # Content-Length — mitigates ISP shaping of the GitHub release CDN: ~159
│   │       │   │                # KB/s parallel vs ~100 KB/s single-stream WITHOUT VPN (the shaper caps the
│   │       │   │                # per-destination total and varies over time; with a VPN the same download
│   │       │   │                # measured ~2.6 MB/s); optional RELAY_URL routes the download through the
│   │       │   │                # server's /relay/strata-app route instead; single-stream fallback
│   │       │   │                # when ranges unsupported), prunes older Strata-*-linux-x86_64.AppImage,
│   │       │   │                # moves the new one into ~/.local/bin (XDG user bin) + chmod +x (non-fatal
│   │       │   │                # FUSE-missing warning), registers idempotent managed blocks defining
│   │       │   │                # `strata-run` and `strata-web` (= AppImage --browser) in ~/.bashrc / ~/.zshrc
│   │       │   │                # / fish conf.d (zsc-strata-app.fish; own awk upsert copy; no sudo)
│   │       │   ├── strata-cli.sh # `zsc install strata-cli`: install the Strata control CLI for the current user —
│   │       │   │                # fetches the latest release of Niko1221/Strata from the GitHub API (releases/latest JSON — rate-limit-friendly),
│   │       │   │                # picks the asset by NAME SHAPE strata-control-*-linux-x86_64.tar.gz (case glob,
│   │       │   │                # no regex — the control version can differ from the release tag), downloads to a
│   │       │   │                # temp file (~100 MB, 30-min cap), extracts fresh into ~/.local/opt/strata
│   │       │   │                # (re-run = update), resolves bin/strata (one-level fallback search), registers
│   │       │   │                # idempotent managed alias blocks `strata-cli` in ~/.bashrc, ~/.zshrc and fish
│   │       │   │                # conf.d (own awk upsert copy; no sudo)
│   │       │   ├── zsc.sh       # `zsc install zsc`: install/reinstall zsc itself → /usr/local/bin/zsc;
│   │       │                    # source = BASE_URL env → ~/.config/zsc/base_url → https://sc.zoee.fun
│   │       ├── disk/
│   │       │   └── mount.sh     # `zsc disk mount`: interactive wizard — hierarchical disk table (partitions indented
│   │       │                    # under their parent disk via PKNAME) with MOUNTED YES/NO (only NO rows selectable,
│   │       │                    # by # or device name/path; prompts read /dev/tty so `curl | bash` works) → fstab
│   │       │                    # template per fstype (ntfs3/exfat/btrfs/ext4, else defaults) → confirm (Enter = NO)
│   │       │                    # → register by UUID (retries: sudo blkid, blkid -p; fallback LABEL=, then device
│   │       │                    # path) with dup-safe logic — valid fstab lines only (comments never count), matches
│   │       │                    # UUID OR LABEL OR device path for "already registered", distinguishes re-mount
│   │       │                    # (same disk, same mount point) from refuse (mount point used by another disk)
│   │       │                    # → sudo mount -a; rollback from backup on mount failure
│   │       └── profile.sh       # `zsc profile <verb>` (single-word command, stays at the functions/ root):
│   │                              # verbs — create <name> (FILE PAIR from templates, never overwrites:
│   │                              # <name>.sh bash/zsh + <name>.fish fish syntax), install <name> (fetch the
│   │                              # catalog profile from <base>/scripts/cachyos/profiles/<name>.{sh,fish};
│   │                              # BASE_URL resolution = same as install zsc; bash -n / fish -n sanity check
│   │                              # before placing), edit <name> (open in $EDITOR: VISUAL → EDITOR → nano → vi),
│   │                              # list (default verb); name validated (same policy as the server PUT keys,
│   │                              # plain loops); registers per-profile managed source blocks in ~/.bashrc /
│   │                              # ~/.zshrc / fish conf.d (own copy of the awk marker-block upsert — files
│   │                              # stay independent), no sudo
│   │   └── profiles/      # catalog profiles shipped to the server — installed by `zsc profile install <name>`
│   │       ├── updaters.sh    # pacs/yays/parus helpers (bash/zsh) — moved out of install update
│   │       ├── updaters.fish  # fish counterparts
│   │       ├── zoee.sh        # personal profile (zoee): pacs/yays/parus helpers — duplicates "updaters",
│   │       │                  # install one of the two, not both (commented in the file)
│   │       └── zoee.fish      # fish counterparts + CachyOS welcome-banner disable (empty fish_greeting)
│   └── windows/           # scaffold: functions/.gitkeep + README.md (planned shape, open decisions)
├── .skills/
│   ├── CONVENTIONS.md     # repo-wide agent rules (English-only content, git permissions, context trust, context maintenance)
│   └── learn/             # this skill (SKILL.md + PROJECT_CONTEXT.md)
└── server/                # the Cloudflare Worker app
    ├── src/index.ts       # Hono app: GET /health, GET /:os/install (alias: serve + BASE_URL origin injection), GET /:path (public R2 read — canonical + short spellings), GET /relay/strata-app/:name (stream the Strata AppImage of the latest GitHub release through Cloudflare — hardcoded upstream + strict name allowlist, immutable cache headers, no R2), PUT /:path (X-API-Key + key policy + size cap)
    ├── cloudflare.config.ts  # cf/config defineConfig: worker name, domain, R2 binding, API_KEY secret; hand-rolled .env loader
    ├── package.json       # cf CLI (beta) + hono 5 + vite 8 + @cloudflare/vite-plugin; typecheck = cf workers types && tsc
    ├── tsconfig.json      # strict, module Preserve, types: [], includes .cloudflare/types
    ├── vite.config.ts     # @cloudflare/vite-plugin, minified build
    ├── test/index.test.mjs  # route/smoke tests — Node's built-in runner, mocked R2, zero deps (18 tests)
    ├── README.md / AGENTS.md  # full server docs / agent rules (cf CLI not wrangler, Hono CLI, generated Env)
    ├── .gitignore         # ignores dist/, .cloudflare/, node_modules/, .env, .dev.vars, logs, .DS_Store
    ├── .env               # real DOMAIN/WORKER_NAME/R2_BUCKET_NAME/API_KEY — gitignored (exists locally)
    ├── .env.example       # template (committed); .dev.vars is a symlink → .env (gitignored)
    └── .cloudflare/       # miniflare local state + generated types — gitignored
```

## Architecture & main flows

- **Server** (`server/src/index.ts`, default-export Hono app `new Hono<{ Bindings: Env }>()`; `Env` generated by `cf workers types`, never hand-written):
  - `GET /health` → `{ ok: true }`; liveness probe, registered before the catch-all; CI polls it after deploy.
  - `GET /:os/install` → friendly installer alias (registered before the catch-all): validates the OS name against `[a-z0-9-]+` (else 404), then walks an ordered `INSTALLER_DIALECTS` list (suffix + per-dialect unsafe-chars + prologue builder; R2 `get()` is exact-key only, no wildcards) trying `scripts/<os>/functions/install/zsc<suffix>` — first hit wins, none → 404. Only `.sh` is registered today; a commented example shows the `.ps1` entry to add when the Windows toolkit lands. A 3-line prologue is prepended — `BASE_URL="${BASE_URL:-<origin>}"; export BASE_URL`, origin = `new URL(c.req.url).origin`, injected only when it contains none of the dialect's unsafe chars (`"`, `$`, backtick, backslash for bash; Host is client-controlled, odd origins get no prologue) — so `curl -fsSL <server>/<os>/install | bash` downloads zsc.sh **from the server it curled** (dev/staging/prod automatically; explicit `BASE_URL` still wins; no `-L` needed since there is no redirect). Canonical paths served untouched. Verified live on staging.
  - `GET /:path{.*}` → resolves a stored script from two spellings (shared `serveObject` helper streams body + saved content-type + etag, else 404): **canonical** — key = URL path exactly (`scripts/cachyos/zsc.sh`); **short** — without the `scripts/` prefix, `<os>/<rest>` tries `scripts/<os>/<rest>` first (directly under the OS dir), then `scripts/<os>/functions/<rest>` (command files), first hit wins — so `/cachyos/install/zsc.sh` serves the same object as `/scripts/cachyos/functions/install/zsc.sh`. Public, unlimited; writes always use canonical keys. Plain string handling (`startsWith`/`indexOf`/`slice`, no regex).
  - `PUT /:path{.*}` → requires `X-API-Key` matching the `API_KEY` secret (constant-time `timingSafeEqual`; **fail-closed** when the secret is unset → 401; auth checked before validation). Then a **key policy**: path-safe segments `[A-Za-z0-9._-]`, each starting alphanumeric, ≤ 200 chars, no empty segments (dotfiles/traversal/junk keys → 400) — implemented as plain string loops (`isValidKey`/`isOnlyChars`/`startsAlphanumeric`, no regex) — and a declared `Content-Length` over 1 MiB → 413 (best-effort cap; chunked-without-header not capped). Valid → stores body in R2 with the request content-type as metadata; 204. R2 key = URL path exactly; no mapping layer, no DB. Covered by `server/test/index.test.mjs` (23 tests).
  - `GET /relay/strata-app/:name` (branch `feat/strata-relay`) → streams the Strata desktop AppImage of the LATEST GitHub release through the Worker, so clients download over Cloudflare's network instead of GitHub's release CDN (which ISPs shape to ~100 KB/s — measured). Deliberately narrow, never an open proxy: upstream host/path hardcoded (`github.com/Niko1221/Strata/releases/latest/download/`), name must be exactly `Strata-<version>-linux-x86_64.AppImage` (digits/dots version, plain character checks via `isStrataAppImageName`, no regex) else 404 before any fetch. Pure pass-through: body streamed, never buffered, nothing in R2; forwards content-length, pins content-type, sets `cache-control: public, max-age=31536000, immutable` (version-stamped name → edge CDN serves repeat downloads without the Worker). Upstream 404 → 404; upstream/network failure → 502. Consumed by `zsc install strata-app` via `RELAY_URL`. 5 route tests (fake global fetch, no network).
- **Worker declaration** (`server/cloudflare.config.ts`): `defineConfig` from `cf/config`; entrypoint imported with `with { type: 'cf-worker' }`; ownership values (`WORKER_NAME`, `DOMAIN`, `R2_BUCKET_NAME`) read from `server/.env` via a local hand-rolled `parseEnvLine`/`loadEnvFile` helper (env vars override the file; missing → throws pointing at `.env.example`); bindings `BUCKET` = `bindings.r2({name})`, `API_KEY` = `bindings.secret()`; compatibility date 2026-10-06. Build/run via the **`cf` CLI (beta), not wrangler**.
- **Publisher** (`pushScripts.js`): for each OS dir under `scripts/` (or `--os <name>`): run `compile.sh` if present (warn for `compile.ps1` on non-Windows / no compile script), then `PUT` every file under `functions/` **and `profiles/`** (catalog profiles — `updaters.sh` + `updaters.fish`, installed by `zsc profile install <name>`) plus compiled `zsc.*` artifacts, keyed by repo-relative path, `X-API-Key` header, 30s timeout, exit 1 on any failure. Values from env or `server/.env` (`DEV_URL` default `http://localhost:5173`; `STAGING_URL` default `https://staging.$DOMAIN`; `PROD_URL` overrides `https://$DOMAIN`). Options: `--target dev|staging|prod` (required; dev = local dev server), `--os`, `--dry-run`, `--no-compile`. Dry-run still compiles.
- **CI** (`.github/workflows/deploy.yml`): push to `main`/`staging` (paths: server/, scripts/, pushScripts.js, package.json, the workflow) or `workflow_dispatch`. Branch picks environment: `main` → prod; `staging` → staging (`staging.$DOMAIN`, `-staging` worker/bucket). Separate concurrency groups, queued never cancelled. Steps: `npm ci --prefix server` → **verification gate: typecheck + `npm test` + shellcheck on the toolkit scripts** → resolve target (fail fast if Variables unset) → (staging) auto-create staging R2 bucket via CF API (tolerates "already exists") → `cf deploy` with `API_KEY` passed via `--secrets-file` (JSON, jq-escaped — first-deploy chicken-and-egg fix) → poll `/health` (36 × 5s) → `npm run push` (prod) / `npm run push:staging` with `STAGING_URL`. Repo Variables: `DOMAIN`, `WORKER_NAME`, `R2_BUCKET_NAME`; Secrets: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `API_KEY`. Node 26.
- **Toolkit** (`scripts/cachyos/`): `main.sh` dispatches by the longest matching run of command words — the path of a command file relative to `functions/` defines its words (`/` separates: `functions/install/update.sh` → `zsc install update`; `declare -F` check, remaining args passed through); built-in `help`/`version`. `compile.sh` and the dev-mode loader collect `functions/**/*.sh` recursively (`find | sort`, deterministic; files stay independent so order never matters). Each command file works in three run modes (.rules/FUNCTIONS.md): standalone, `curl | bash` remote (body must be plain bash — no start.sh helpers/globals), compiled into `zsc.sh`. Group files load `start.sh` from two levels up; single-word commands (`profile.sh`) stay at the `functions/` root (one level up). `install_update()`: `sudo -v` once + keep-alive loop stopped by a `RETURN` trap → `cachyos-rate-mirrors` (skipped if absent) → `pacman -Syu --needed --noconfirm yay paru` (fatal) → full AUR update through the helpers (`yay -Syu …`, then `paru -Syu …`) — **failures are warnings, not fatal** (the system is already updated via pacman). Touches no shell config — the `pacs`/`yays`/`parus` helpers live in the catalog profile `updaters` (legacy managed blocks are left in place; user removes them manually if desired). `install_zsc()`: installs/reinstalls the toolkit itself — resolves the source base URL (**`BASE_URL` env → `~/.config/zsc/base_url` provenance file → default `https://sc.zoee.fun`**), downloads `<base>/scripts/cachyos/zsc.sh`, sanity-checks it (exact bash shebang line + `grep -qxF 'COMPILED=1'` + `bash -n`), `sudo install -Dm 0755` to `/usr/local/bin/zsc`, records the base URL for the next reinstall. `disk_mount()`: interactive fstab-mount wizard — hierarchical lsblk table (disk rows first, partitions indented via PKNAME; MOUNTED YES/NO per row, only NO selectable), prompts read `/dev/tty` (works under `curl | bash`), fstab template per fstype, dup-safe registration by UUID → LABEL → device path (only valid, non-commented fstab lines count), confirm prompt (Enter = NO), `sudo mount -a` with **rollback from a pre-edit backup on failure**. `install_qemu()`: full KVM/libvirt setup (see structure tree), idempotent, guest-internet plumbing (IPv4 forwarding + ufw virbr0 rules) verified end-to-end by the user in a nested VM. `profile()`: verbs create/install/edit/list (see structure tree); installs catalog profiles from the server with `bash -n`/`fish -n` sanity checks before placing; never overwrites existing files.
- **Windows toolkit** (`scripts/windows/`): not implemented; README documents the planned shape (`start.ps1`, `main.ps1`, `compile.ps1`, `functions/*.ps1`) and three open decisions (PowerShell version floor 5.1 vs 7+, remote run mode, first command).

## Feature inventory

- HTTP API: `GET /health`, `GET /<path>` (public script download, canonical + short spellings), `GET /:os/install` (installer alias with origin injection), `PUT /<path>` (key-authenticated write).
- CLI: `pushScripts.js` (publish toolkits to dev/staging/prod; dry-run; per-OS filter).
- Toolkit: `zsc help | version | profile create|install|edit|list | install update | install qemu | install strata-app | install strata-cli | install zsc | disk mount` (catalog profile `updaters` — `pacs`/`yays`/`parus` helpers — ships under `scripts/cachyos/profiles/` and installs via `zsc profile install updaters`; full QEMU/KVM + libvirt stack with guest internet through NAT via `install qemu`; self-install/reinstall to `/usr/local/bin/zsc` via `install zsc`; interactive fstab registration + mount via `disk mount`; named dual-file (bash/zsh + fish) configuration profiles auto-sourced from bash/zsh rc and fish conf.d via `profile`).
- Tests: server route tests (`npm test --prefix server`, 18 cases, zero deps).
- CI: deploy worker + auto-push scripts for prod (main) and staging (staging); staging bucket auto-provisioning; verification gate before any deploy.

## Conventions & tooling

- **Everything committed is English** (`.skills/CONVENTIONS.md`); other languages only in chat.
- **Git**: never commit/push without explicit user permission; push to `staging` only while testing (triggers staging deploy); never push `main` unless explicitly asked (prod release); no force-push/history rewrite. Conventional commits (`feat(server): …`, `fix(ci): …`).
- **Style: minimize regex** (root `AGENTS.md`, user decision 2026-12-14): prefer plain, step-by-step code (char loops, `indexOf`/`split`, `case` globs, awk string comparisons, fixed-string greps). Fixed-string greps and `case` patterns are fine; regex metacharacters are not — replace them or justify in a comment.
- **Verification**: `npm run server:typecheck`, `npm test --prefix server` (Node built-in runner, 23 route tests, zero deps), and `shellcheck` on the toolkit scripts — all three run as a CI gate before deploy. All three re-verified locally this run (18/18, tsc clean, shellcheck clean, `bash -n` clean). **shellcheck is now installed on this machine** (`~/.local/bin/shellcheck`) — no need to rely on CI for it. Note: `npm test` imports `src/index.ts` directly, which needs Node ≥ 23 native type stripping (CI uses Node 26; root README/engines say ≥ 20). `npm run push:dry` = compile + plan (safe). App exercise via Hono CLI (`npx hono fetch …`) from `server/`, not a dev server. `cf` is beta → `npx cf --help` / `cf cli search`.
- **Generated files**: `scripts/*/zsc.*` (gitignored; regenerate via `compile.sh`, deterministic — the staging-served `zsc.sh` was byte-identical to a fresh local compile); `Env` type in `server/.cloudflare/types` (regenerate via typecheck); `.dev.vars` symlink → `.env`.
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
- Skipped files: `server/package-lock.json` (lockfile), `server/.cloudflare/` + `node_modules/` (gitignored state), compiled `zsc.sh` (generated; header + compile verified only).

## Recommendations & next steps

- **P1 — Production release decision** (user action): staging is verified live and byte-current with the latest commit, but production is not released — `origin/main` is still the initial commit and `sc.zoee.fun` does not answer. Merging `staging` → `main` triggers the prod deploy + script push. Per repo rules this is a release action needing an explicit user request; everything else (server, toolkit, CI, staging verification) is ready for it.
- **P2 — zsc-dispatcher smoke test**: the server has route tests, but the toolkit dispatcher (`main.sh` longest-match, argument passthrough, `help`/`version`) has no automated test yet — it is the single untested layer all five commands depend on. A small bash test (run `./main.sh help`/`version`/unknown-command and assert output/exit codes) would close the gap cheaply.
- **P2 — Node version docs vs tests**: root README and `package.json` engines say Node ≥ 20, but `npm test` fails below Node 23 (direct `.ts` import needs native type stripping). Either bump the documented floor to ≥ 23 or guard the test run — currently only CI (Node 26) is guaranteed green.
- **P2 — First Windows command**: needs the user's decisions first (PowerShell version floor, remote run mode — see `scripts/windows/README.md`), then implement `start.ps1`/`main.ps1`/`compile.ps1` + one command, and register the `.ps1` dialect entry in `INSTALLER_DIALECTS` (template already commented in `server/src/index.ts`).

**Top recommendation**: the production release (P1). It is the project's actual delivery moment — the entire pipeline (server, publisher, CI gate, staging verification) exists to ship this, staging proves it works end-to-end and is current with the newest commits, and every other item is polish on top of a system whose value is only realized when `sc.zoee.fun` is live. It is a one-word decision from the user ("merge/push to main"); after that, the dispatcher smoke test is the best follow-up engineering step.

## Changelog

Three past entries + the latest one (per the maintenance rules); older history is summarized in the last line.

- 2026-12-15 22:15 — Post-run (not a full /learn): **Strata download relay — server route + toolkit support** (user request, after the evening's ISP-shaping diagnosis: GitHub release CDN shaped to ~100 KB/s on this line, VPN/Cloudflare fast): branch `feat/strata-relay` (2 commits on top of `c091f27`). Server: `GET /relay/strata-app/:name` streams the latest-release Strata AppImage through the Worker — hardcoded upstream, strict name allowlist (plain char checks), pass-through streaming (no buffering, no R2), immutable edge-cache headers; 5 new route tests → **23/23 pass**, typecheck clean. Toolkit: `zsc install strata-app` gains `RELAY_URL` (relay download with fallback to direct GitHub) — lint/compile clean. Free-plan capacity analyzed from official docs (100k req/day ≫ normal use; no response-size/duration limit; bandwidth unbilled; the one open risk = 10 ms CPU while streaming 300 MB — **needs a real staging deploy to answer**). Awaiting: user merges/pushes to staging → CI deploy → 300 MB relay test.
- 2026-12-15 20:35 — Post-run (not a full /learn): **new toolkit command `zsc install strata-app`** (user request): `functions/install/strata-app.sh` — fetches the latest release of Niko1221/Strata from the **GitHub API**, strips the leading `v` from the tag, matches the asset whose file name is **EXACTLY** `Strata-<version>-linux-x86_64.AppImage` (plain string equality — the .sig sibling can never match), downloads to a temp file in **PARALLEL RANGES** (helper `_install_strata_app_download`: 16 MB chunks × 4 flows, per-chunk retries, assembly verified byte-for-byte against Content-Length; fallback to single stream when ranges unsupported) — added after live diagnosis showed the ISP shapes traffic to GitHub's release CDN to ~100–160 KB/s (the cap varies over time; a VPN bypasses it — with VPN the 96 MB asset measured ~2.6 MB/s in 37 s; WITHOUT VPN the parallel helper measured ~159 KB/s vs ~100 KB/s single-stream, a modest ~1.6× — parallel ranges stay in as a no-VPN mitigation, integrity-verified); curl also honours standard proxy env vars (`https_proxy=... zsc install strata-app` works with no script change), prunes older `Strata-*-linux-x86_64.AppImage`, moves the new one into `~/.local/bin` (XDG user bin) + chmod +x (non-fatal FUSE-missing warning), registers idempotent managed blocks defining `strata-run` and `strata-web` (= AppImage `--browser`) in `~/.bashrc` / `~/.zshrc` / fish conf.d `zsc-strata-app.fish` (verified fish accepts the `alias name='cmd --flag'` form). Verified: `bash -n` + shellcheck clean, compile + dispatcher OK, version-name matching tested against the live API response; parallel-download helper standalone-verified on the 96 MB control asset (exact size, 37 s); full end-to-end run verified: 294,431,224-byte AppImage (matches the release manifest exactly) installed into `~/.local/bin`, `strata-run`/`strata-web` blocks registered for bash/zsh/fish, fish functions resolve with `--browser` + `$argv` passthrough.
- 2026-12-15 20:10 — Post-run (not a full /learn): **new toolkit command `zsc install strata-cli`** (user request): `functions/install/strata-cli.sh` — fetches the latest release of Niko1221/Strata from the **GitHub API** (`releases/latest` JSON; user correction: API instead of web-page scraping, to avoid rate limits), picks the asset by NAME SHAPE `strata-control-*-linux-x86_64.tar.gz` (case glob, no regex — the control version can differ from the release tag), downloads to a temp file (~100 MB, 30-min cap), extracts fresh into `~/.local/opt/strata` (re-run = update), resolves `bin/strata` (one-level fallback search), registers idempotent managed alias blocks `strata-cli` in `~/.bashrc` / `~/.zshrc` / fish conf.d (own awk upsert copy; no sudo). Bug found & fixed while testing: case pattern `*'href="*'` makes the trailing `*` literal — use backslash-escaped quotes. Verified: `bash -n` + shellcheck clean, compile + dispatcher OK, API parsing tested against the live response, upsert idempotency sandbox-tested; full end-to-end run in progress (slow ~96 MB download).
- 2026-12-15 19:35 — Post-run (not a full /learn): **new catalog profile `zoee`** (user request, for the user's own use, pushed with the repo): `profiles/zoee.sh` + `profiles/zoee.fish` — pacs/yays/parus helpers (duplicates `updaters`; install one of the two, noted in both files) + the fish file disables the CachyOS welcome banner (empty `fish_greeting`, replaces a manual edit in `/usr/share/cachyos-fish-config/cachyos-config.fish`). Verified: `bash -n` + shellcheck clean, `fish -n` clean, dry-run push plans the pair (10 files). Uncommitted at write time (user pushing). Structure tree updated.
- Earlier: full `/learn` run (2026-12-15 19:15); responsibility split `install update` vs profile catalog (2026-12-14 20:30); `functions/` restructured into command-group subfolders + server short-path resolution (2026-12-14 19:50); new toolkit command `zsc profile` (2026-12-14 19:25); full `/learn` run (19:10); repo-wide regex reduction to plain-string helpers (16:15); `GET /:os/install` multi-OS rework (16:25) and rework 302-redirect → serve-with-injection (10:12) + alias route added (09:50); fixed stale dev-era CI comments (08:44); full `/learn` run (08:40); `install-qemu.sh` guest-internet fix rounds 1–2 (07:56/08:25, verified end-to-end by the user in a nested VM); full `/learn` runs (06:55, 05:10, 2026-12-13 23:59); staging rename `dev` → `staging` (05:20); `disk-mount.sh` created + accuracy fix (03:45/04:40); `install-zsc.sh` added (03:05); first `curl | bash` VM test fixes (04:00); toolkit rules moved to `.rules/` (02:45); maintenance rules formalized in CONVENTIONS (00:20); hardening session (00:15); PR #1 merged into `staging` (16:58); repo move to `zoee-curious/zscripts` + branch-based CI; runs 1–14.