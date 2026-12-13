# GitHub deploy setup — entirely via GitHub CLI

Everything needed to make the deploy workflow
([`workflows/deploy.yml`](workflows/deploy.yml)) run, done from the terminal
with `gh` — **no clicking through the GitHub website**. The order below also
guarantees the **first Actions run does not fail**: the workflow reads 3
Variables + 3 Secrets from the repo settings, so they must exist *before* the
first push.

> Values & what they mean (permissions, where to get each one):
> [`deploy.env.example`](deploy.env.example) — the checklist this guide uses.

## 0. Prerequisite: GitHub CLI logged in

```sh
gh auth status        # if not logged in:
gh auth login
```

## 1. Create the repo (skip if a remote already exists)

```sh
gh repo create <owner>/<repo-name> --private --source=. --remote=origin
# if remote 'origin' already exists but points elsewhere:
git remote set-url origin https://github.com/<owner>/<repo-name>.git
```

**Do not push yet** — no `--push`, no `git push`. Any push triggers the
workflow, and it fails immediately if step 2 isn't done.

## 2. Set the Variables & Secrets (the whole point)

The workflow reads these exact names from the repo settings:

```sh
# variables (plaintext — ownership values, same names as server/.env)
gh variable set DOMAIN              --body "<your-domain>"
gh variable set WORKER_NAME         --body "<worker-name>"
gh variable set R2_BUCKET_NAME      --body "<bucket-name>"

# secrets (encrypted)
gh secret set CLOUDFLARE_API_TOKEN  --body "<Cloudflare API token>"
gh secret set CLOUDFLARE_ACCOUNT_ID --body "<account id>"
gh secret set API_KEY               --body "<same API_KEY as in server/.env>"
```

- `API_KEY` — generate with:
  `node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"`
- `CLOUDFLARE_API_TOKEN` needs `Workers Scripts:Edit`, `R2:Edit` (that
  bucket), `DNS:Edit` on the zone — and R2 *bucket-create* permission if you
  want the staging bucket auto-created (see notes below).
- `CLOUDFLARE_ACCOUNT_ID` — right sidebar of the Cloudflare dashboard, or
  `api.cloudflare.com/accounts`.

Why repo settings at all? Because `server/.env` is gitignored — CI never sees
that file; its values come from here. (Real environment variables always win
over values in `.env`.)

Verify everything landed:

```sh
gh variable list        # expect: DOMAIN, WORKER_NAME, R2_BUCKET_NAME
gh secret list          # expect: CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, API_KEY
```

## 3. Push — the branch picks the environment

```sh
git push -u origin staging  # → staging (staging.<DOMAIN>, *-staging worker/bucket) — recommended first
git push -u origin main    # → production — a release action; only when you mean it
```

The staging R2 bucket (`<R2_BUCKET_NAME>-staging`) is created automatically on
the first `staging` deploy, so pushes to `staging` can never touch production scripts.

## 4. Watch the run

```sh
gh run list --workflow deploy.yml    # statuses
gh run watch                         # follow the latest run to completion
```

What CI does: `npm ci --prefix server` → deploy the worker (`API_KEY` passed
via `--secrets-file`, because `cf deploy` requires bound secrets to exist at
deploy time) → poll `https://$DOMAIN/health` until 200 → `npm run push`
(compile + upload all scripts).

## Notes & failure modes

- **First run failed?** Re-check step 2 (`gh variable list` / `gh secret
  list`) — the names must match exactly. Then re-run: Actions tab → *deploy*
  workflow → *Run workflow* (`workflow_dispatch`), or push again.
- **Staging bucket creation failed** → the API token lacks bucket-create
  permission; create `<R2_BUCKET_NAME>-staging` manually once (dashboard or
  wrangler) and re-run.
- **Rotating `API_KEY`** means updating 3 places at once: the worker secret
  (`cf workers secrets update API_KEY`), local `server/.env`, and the GitHub
  secret (`gh secret set API_KEY …`).