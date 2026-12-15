# AGENTS.md — zscripts

Agent-facing rules for this repository — the **single auto-loaded entry
point**. This file holds only what an agent must never violate (language,
git permissions, context handling, naming, style) plus the map of where the
deeper references live. Keep it in English and scannable (~150 lines max):
when it grows, move detail into the scoped files listed below and link to
them instead of duplicating.

## Language

- **Everything that is committed to the repo is written in English.** This
  includes source code and comments, documentation (README files, docs),
  configuration, commit messages, skill frontmatter (`.skills/*/SKILL.md`
  `triggers:` included — user decision 2026-12-15, no exceptions), and
  agent-produced context files such as `PROJECT_CONTEXT.md`.
- **Other languages are only for communicating with the user** — chat
  replies, questions, and explanations may use the user's language. A
  non-English request still reaches the right skill through its
  `description` and the agent's judgment — triggers do not have to carry it.
- If you find non-English content in a tracked file, normalize it to English
  (translate, keep technical terms as-is).

## Git: commits & pushes

- **Never commit or push without the user's permission.** Ask first, even for
  small or "obvious" changes.
- Permitted commits/pushes are limited to what the current task needs — e.g.
  while testing an area whose verification requires the change to be on GitHub
  (CI runs only on pushed commits). Don't bundle unrelated changes into such
  a commit/push.
- **Push to `staging` only while testing.** A push to `staging` triggers the
  staging deploy (`staging.sc.zoee.fun`), which is exactly its purpose in
  this phase.
- **Never push to `main` unless the user explicitly asks for it.** Pushing
  `main` deploys to production — treat it as a release action, not routine.
- Never force-push, delete branches, or rewrite published history without an
  explicit request.

## Skills: `.skills/`

Agent skills live in `.skills/<name>/SKILL.md` — one directory per skill,
each SKILL.md carrying an English-only `triggers:` list in its frontmatter
(the slash commands and phrases that should run it). Current skills:
`commit` (`/commit`), `learn` (`/learn`), `staging` (`/staging`).

- **If your runtime exposes a skill catalog, use it** — the skills are
  registered there automatically.
- **If it does not (or you are unsure), read `.skills/` directly:** when a
  user request matches a skill's triggers, read that `.skills/<name>/SKILL.md`
  and follow its steps. No import or registration step is needed — the files
  in this repo *are* the skills.
- Never skip a matching skill because it was not pre-loaded, and never invent
  a substitute workflow when `.skills/` already defines one.

## Project context: PROJECT_CONTEXT.md (repo root)

- **Read it at the start of every session.** `PROJECT_CONTEXT.md` is this
  project's living context map (summary, structure tree, architecture,
  conventions, recommendations) — use it for orientation before planning or
  changing anything.
- **Keep it fresh: update it after every change.** Whenever the project
  changes during a session (code, structure, tooling, docs, config), update
  the affected sections and add a changelog entry — see the maintenance
  rules below. A stale context file is worse than none.
- **Trust rules:** it is fully trusted only when produced by a `/learn` run
  inside the current conversation session. In any other session it is a
  staleness candidate: verify the claims you rely on against the actual code
  (`git log`, `git status`, and the files it describes) before using them.
  Only a full `/learn` run (which re-reads everything and overwrites the
  file) makes it fully trusted again.

## Project context: maintenance rules

These apply to every update of `PROJECT_CONTEXT.md` — both
full `/learn` runs and smaller post-activity updates:

- **Update after any activity.** Whenever the project changes during a
  session (code, structure, tooling, docs, config), update the affected
  sections of `PROJECT_CONTEXT.md` and add a changelog entry stating what
  changed and that it was not a full `/learn` run. **The structure tree must
  be updated whenever files or directories are added, removed, or renamed.**
- **Capped changelog.** The changelog keeps at most **three past entries plus
  the one new entry** from the latest update; delete anything older (a single
  compressed "Earlier" line for very old history is fine).
- **Uncommitted/unpushed work is under user review.** Changes that are not
  committed or not pushed yet mean the user is reviewing them — that is a git
  state, not a project finding. It must **never appear under "Recommendations
  & next steps" or "Important/dangerous things"** (a neutral status mention
  in the summary paragraph is allowed).
- **No tombstones.** Recommendations, findings, or sections that have been
  executed/resolved are **deleted outright** — no strikethroughs, no "DONE"
  leftovers.

## Naming: environment variables

- For common, self-explanatory settings, use the **common name without a
  project prefix** — e.g. `BASE_URL`, not `ZSC_BASE_URL`. The surrounding
  context (this repo, this toolkit, this script) already scopes the variable;
  the prefix only adds noise.
- Applies the same way to any similar case: prefer `BASE_URL`, `API_KEY`,
  `TIMEOUT`, … over `ZSC_BASE_URL`, `ZSC_API_KEY`, `ZSC_TIMEOUT`, … when the
  variable belongs to this project's own scripts/config.
- A project prefix is only justified when the variable is read by tooling
  shared across projects, or when an unprefixed name would genuinely clash in
  the same environment.

## Style: minimize regex, prefer human-debuggable code

- Prefer **plain, step-by-step code over regular expressions** — character
  loops, `indexOf`/`split`/`startsWith`, `case` globs, `awk` string
  comparisons, `grep -F` fixed strings. Longer is fine when it reads like
  instructions a human can follow, step through in a debugger, and reason
  about without regex syntax (user decision, 2026-12-14).
- Applies across JS/TS and shell. Fixed-string greps (`grep -qxF`,
  `grep -q -e a -e b`) and `case` patterns are acceptable; regex metacharacters
  (anchors, alternation, escapes, dynamic patterns) are not — replace them or
  justify the exception in a comment.
- When replacing a regex, keep behavior identical and say so: the repo-wide
  reduction (2026-12-14) was verified against the old implementations (14/14
  server tests; awk block-delete and trim helpers diff-tested against the old
  sed on edge cases). The one intentional difference: non-ASCII slug
  characters in `disk/mount.sh` (then `disk-mount.sh`) now map consistently
  across locales.
- Comments should explain the *rule* in words ("every character outside
  [a-z0-9._-] becomes -"), not just restate the code.

## Where rules live (scope clarity)

Each kind of rule is written in exactly one place, and documents link to it
instead of duplicating it:

| Scope | File |
| --- | --- |
| Repo-wide agent rules (language, git, context, naming, style) | `AGENTS.md` (root — this file) |
| Toolkit quick rules for agents (auto-loaded when working in `scripts/cachyos/`) | `scripts/cachyos/AGENTS.md` |
| Toolkit command-file contract, template & checklist | `scripts/cachyos/.rules/FUNCTIONS.md` |
| Server app rules for agents (cf CLI, bindings, Hono CLI) | `server/AGENTS.md` |
| Server behavior/security/deploy docs | `server/README.md` |
| CI one-time setup guide + values checklist | `.github/deploy-setup.md` + `.github/deploy.env.example` |
| Agent skill definitions (read directly when no skill catalog exists) | `.skills/<name>/SKILL.md` |
| Deep project context for agents | `PROJECT_CONTEXT.md` (repo root — built by `/learn`, kept fresh) |

Two more conventions:

- **Canonical CI/deploy facts** live in `.github/deploy-setup.md` and
  `.github/workflows/deploy.yml`; other docs keep at most a one-line summary
  + pointer, so facts never drift across copies.
- The root `README.md` follows its own rules — see "Root README" below.

## Root README — how to write it

The root `README.md` is the **detailed, human-facing** front door (GitHub
renders it first). It is written for people, not agents:

- **Audience & tone:** a human who has never seen the repo. Explain what the
  project is (server + toolkits + relay), then walk through, in order:
  install (end user), using the toolkits remotely, developing locally, and
  deploying your own instance with **your own** Cloudflare account and
  **your own** API key.
- **Fixed section order:** What is this → What you can do → Install →
  Using the toolkits → Developing → Deploying your own instance → Where
  things live → More docs. Keep the "More docs" pointer table current
  whenever a scoped file is added, moved, or renamed.
- **Agent rules stay out:** anything an agent must never violate lives in
  this file or a scoped `AGENTS.md`. The README may mention agent-facing
  files as pointers, but is never the source of truth for them.
- **Single-source discipline:** facts owned elsewhere (CI setup steps, route
  behavior, the command-file contract) appear as a short summary + link.
  When the owned subject changes, update the README summary in the same
  change.
- English, scannable headings, real commands in fenced code blocks.