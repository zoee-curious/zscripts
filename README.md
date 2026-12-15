# zscripts

**zscripts** is a small, self-hostable platform for distributing scripts: a
**Cloudflare Worker** script store on top of R2, plus **per-OS shell
toolkits** that live in this repo and are published to that store. End users
install a toolkit with one `curl | bash` line and then drive everything from
a single command (`zsc …`).

Three things in one repo:

1. **The server** (`server/`) — a Cloudflare Worker (Hono + R2). Scripts are
   `PUT` in with an API key and served back with public `GET`s; the URL on
   the server is exactly the file's repo-relative path.
2. **The toolkits** (`scripts/<os>/`) — one directory per operating system.
   **CachyOS** is implemented (the `zsc` shell toolkit); **Windows** is
   scaffolded and next.
3. **The relay** (a server route) — `GET /relay/strata-app/<file>` streams
   large binaries through Cloudflare, for clients whose ISP throttles
   GitHub's release CDN.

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

## What you can do with it

- **Use it** — install the `zsc` toolkit on your CachyOS machine from a
  running server, then manage updates, QEMU, profiles and apps from one
  command.
- **Develop it** — run and test the whole stack locally, without deploying
  anything.
- **Run your own instance** — deploy the server and toolkits under **your
  own** Cloudflare account and **your own** API key, and point your installs
  at it.

## Install (end user)

The toolkit installs from any running zscripts server — `<DOMAIN>` is the
server you trust: your own instance, or the maintainer's (see the note
below).

```sh
curl -fsSL https://<DOMAIN>/cachyos/install | bash
```

Open a new shell (or run the `source` line the installer prints), then:

```sh
zsc help
```

You can also run a single command without installing anything — every
command file is self-contained (that is one of its three supported run
modes):

```sh
curl -fsSL https://<DOMAIN>/cachyos/functions/install/update.sh | bash
```

> The maintainer's **staging** instance is live at `staging.sc.zoee.fun`;
> **production** is released from `main` when the maintainer ships it. For
> your own instance, see [Deploying your own
> instance](#deploying-your-own-instance) below.

## Using the toolkits

`zsc <group> <command>` — the command words come from the file path under
`functions/` (`functions/install/update.sh` → `zsc install update`):

| command | what it does |
| --- | --- |
| `zsc help` | list all commands |
| `zsc install update` | full system update: rate-mirrors → `pacman -Syu` → full AUR update via yay/paru |
| `zsc install qemu` | QEMU/KVM virtualization setup from zero (packages, libvirtd, guest internet) |
| `zsc install strata-cli` | install the Strata CLI (latest GitHub release → `~/.local/opt/strata`) |
| `zsc install strata-app` | install the Strata desktop AppImage (latest GitHub release → `~/.local/bin`) |
| `zsc profile list` / `zsc profile install <name>` | shell-helper profiles (package aliases etc.), per shell |

Networks that throttle GitHub's release CDN (one ISP measured here at
~100 KB/s) have two escape hatches for the big downloads:

```sh
RELAY_URL=https://<DOMAIN> zsc install strata-app   # via the server's relay route
https_proxy=http://proxy:port zsc install strata-app  # or any proxy (curl honours it)
```

## Developing

**Prerequisites:** Node.js ≥ 20. A Cloudflare account is only needed to
deploy — not to develop.

One-time setup: copy `server/.env.example` → `server/.env` (fill in
`DOMAIN`, `WORKER_NAME`, `R2_BUCKET_NAME`, and generate an `API_KEY`),
symlink it to `server/.dev.vars`, then `npm ci --prefix server`. All of those
are gitignored.

**Server side** (from `server/`):

```sh
npm run dev             # cf dev — for humans, in your own terminal
npm run typecheck       # regenerates .cloudflare/types, then tsc
npm test                # route tests (Node's built-in runner, mocked R2)
```

To exercise the app without a dev server, use the Hono CLI
(`npx hono fetch GET /health`, `npx hono fetch PUT /test.txt --header
'X-API-Key: …'`). Agent-focused server rules (cf CLI, bindings) are in
[`server/AGENTS.md`](server/AGENTS.md).

**Toolkit side** (`scripts/cachyos/`): a command file must work in all three
run modes (standalone, `curl | bash` remote, compiled) — the full contract,
template and checklist are in
[`scripts/cachyos/.rules/FUNCTIONS.md`](scripts/cachyos/.rules/FUNCTIONS.md).
Quick checks:

```sh
./scripts/cachyos/main.sh help              # dev mode (dispatcher finds functions/)
./scripts/cachyos/compile.sh                # → zsc.sh (generated, never edit by hand)
./scripts/cachyos/zsc.sh install update     # compiled mode
bash -n <file> && shellcheck <file>         # before committing a command file
```

**CI gate:** every deploy first runs typecheck + route tests + shellcheck —
the same checks, in
[`.github/workflows/deploy.yml`](.github/workflows/deploy.yml).

## Deploying your own instance

Everything below uses **your own** Cloudflare account and **your own** API
key — nothing here touches the maintainer's infrastructure.

You need:

- A Cloudflare account with an **R2 bucket** and a **zone/domain** routed to
  Workers (a `workers.dev` subdomain works for testing too).
- A Cloudflare **API token** with `Workers Scripts:Edit`, `R2:Edit`,
  `DNS:Edit` (the last only if the zone uses Cloudflare DNS) and your
  **Account ID**.
- This repo in **your own GitHub repo** (fork it, or
  `gh repo create <you>/zscripts --private --source=. --remote=origin`).

### Path A — GitHub Actions (recommended)

1. Generate your own write key:
   `node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"`
2. Set the repo **Variables** (`DOMAIN`, `WORKER_NAME`, `R2_BUCKET_NAME`)
   and **Secrets** (`CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`,
   `API_KEY`) — your own values, exact names. The whole setup is scripted
   with the GitHub CLI (no website clicking):
   [`.github/deploy-setup.md`](.github/deploy-setup.md); what each value
   means and its permissions:
   [`.github/deploy.env.example`](.github/deploy.env.example).
3. Push — **the branch picks the environment:**

   | branch | environment | domain | worker / bucket |
   | --- | --- | --- | --- |
   | `staging` | staging | `staging.DOMAIN` | `*-staging` (created automatically on first deploy) |
   | `main` | production | `DOMAIN` | `WORKER_NAME` / `R2_BUCKET_NAME` |

   CI verifies (typecheck + tests + shellcheck) → deploys the worker → waits
   until `/health` is live → pushes all scripts.

### Path B — manual (no CI)

```sh
cp server/.env.example server/.env    # your DOMAIN / WORKER_NAME / R2_BUCKET_NAME / API_KEY
ln -s .env .dev.vars                  # from inside server/ — so cf sees API_KEY
npm ci --prefix server
cd server
printf '{"API_KEY":"%s"}' "$API_KEY" > secrets.json
npm run deploy                        # cf deploy — the secret must ride the version
rm secrets.json
cd ..
npm run push                          # compile + upload all scripts to https://$DOMAIN
```

`server/.env` also defines the push targets (`DEV_URL`, `STAGING_URL`,
`PROD_URL`), so the same manual flow works against a local dev server or a
staging host (`npm run push:dev`, `npm run push:staging`, `npm run
push:dry` for a plan-only run).

### After deploying

- `GET` is public and unlimited — **never store anything private** on your
  instance. `PUT` requires your `API_KEY` and fails closed if it is unset.
- Rotating your `API_KEY` means updating **3 places** at once: the worker
  secret, `server/.env`, and (if you use CI) the GitHub secret.
- `scripts/*/zsc.sh` is generated — regenerate with `compile.sh`, never edit
  by hand.
- Full server behavior, routes and the security model:
  [`server/README.md`](server/README.md).

## Where things live

```
.github/     CI workflow + gh-CLI setup guide (deploy-setup.md) + values checklist
.skills/     agent skills — /commit + /learn + /staging (SKILL.md files)
scripts/     per-OS toolkits — cachyos (zsc, implemented), windows (scaffolded)
server/      the Cloudflare Worker app (Hono + R2) — README.md + AGENTS.md
PROJECT_CONTEXT.md   deep project context — generated by /learn, kept fresh
pushScripts.js   compile + upload scripts to the server
```

## More docs

| Topic | Where |
| --- | --- |
| Server behavior, routes, security, deploy | [`server/README.md`](server/README.md) |
| Server rules for AI agents (cf CLI, bindings) | [`server/AGENTS.md`](server/AGENTS.md) |
| Toolkit rules for agents (quick constraints — auto-loaded) | [`scripts/cachyos/AGENTS.md`](scripts/cachyos/AGENTS.md) |
| Toolkit command-file contract, template & checklist | [`scripts/cachyos/.rules/FUNCTIONS.md`](scripts/cachyos/.rules/FUNCTIONS.md) |
| GitHub repo + CI setup via `gh` CLI (no website) | [`.github/deploy-setup.md`](.github/deploy-setup.md) |
| CI variables & secrets checklist (values & permissions) | [`.github/deploy.env.example`](.github/deploy.env.example) |
| Repo-wide agent rules (language, git, context, naming, style) | [`AGENTS.md`](AGENTS.md) |
| Deep project context (built by `/learn`) | [`PROJECT_CONTEXT.md`](PROJECT_CONTEXT.md) |