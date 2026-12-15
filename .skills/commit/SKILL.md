---
name: commit
description: Commit the current uncommitted changes cleanly on the active branch — grouped into logical conventional commits whose messages are derived from the actual diff. Use when asked to commit changes, or invoked with /commit.
triggers:
  - /commit
---

# Commit — Clean Commits on the Active Branch

Goal: turn the current uncommitted changes into one or more clean, honestly
described conventional commits — on whatever branch is checked out right now.
The uncommitted changes ARE the source material for the commit messages: read
them, describe what they really do.

**Invocation is the permission.** Running `/commit` (or asking to commit) is
the user's explicit go-ahead to commit — it satisfies the "never commit
without permission" rule in the root `AGENTS.md`. It is never a standing
permission: do not commit on your own initiative outside this skill.
**Never push** — pushing (to trigger CI/deploy or anything else) stays a
separate, explicit user action.

## Steps

### 0. Pre-flight (stop conditions)

- `git branch --show-current` — record the active branch; all work happens on
  it. Never switch or create branches in this skill. Detached HEAD → stop and
  ask.
- `git status --short` — nothing to commit (no modified/staged/untracked
  entries) → say so and stop.
- A merge/rebase/cherry-pick in progress (`git status` header says so) → stop
  and ask; never commit over a conflict state.

### 1. Survey the changes (the message material)

- `git diff` (unstaged), `git diff --cached` (already staged), and the
  untracked (`??`) lines from `git status --short`.
- Read enough of each change to describe it truthfully: skim the diff hunks
  of modified files; read the header/opening of new files.
- Messages describe what the diff actually does — never invent scope,
  benefits, or files that are not in the change.

### 2. Safety filter (never commit)

- **Secrets & local state:** `.env`, `.dev.vars`, `secrets.json`, tokens,
  keys, anything named like a secret/credential — never `git add` these, even
  if untracked. (`server/.gitignore` already covers the server ones; verify
  the list you are about to stage.)
- **Ignored/generated artifacts** (`scripts/*/zsc.sh`, `dist/`,
  `.cloudflare/`) never appear in status — if one does, stop and ask.
- **Scratch files** (temp notes, stray dumps) → ask before including.
- When in doubt about any single file → ask. A wrong commit costs more than
  one question.

### 3. Group into logical commits

- Group by concern (feature, fix, refactor, docs, chore…): one commit = one
  coherent change.
- Coupled files travel together: a route + its tests, a command file + its
  docs entry, a behavior change + the `PROJECT_CONTEXT.md` update that
  records it.
- Do not over-split: a small single-concern change stays one commit even if
  it touches several files.
- If unrelated concerns are mixed in one tree and the grouping is ambiguous,
  present the proposed groups to the user before committing; otherwise
  proceed.

### 4. Write the message (repo style)

- Conventional commits, **English** (root `AGENTS.md` → Language):
  `type(scope): subject` — types used in this repo: `feat`, `fix`, `docs`,
  `refactor`, `chore`, `test`; scope = the area touched (`server`, `install`,
  `profiles`, `docs`, …).
- Subject: imperative mood, ≤ ~72 characters, says what changes.
- Body: a **why-paragraph** — why the change exists / what problem it solves.
  Not a file list, not a changelog dump. Match the style of `git log -5`.
- With multiple commits, each message stands on its own.

### 5. Verify cheaply, then stage & commit per group

- If the change touches code, run the relevant cheap checks first (a broken
  commit is worse than a slow one): `bash -n` + `shellcheck` on changed
  `.sh` files, `npm test --prefix server` for server changes, toolkit
  `compile.sh` when a command file changed. Never run state-changing or
  network-heavy commands here.
- Stage explicitly per group (`git add <files>`) — never a blind
  `git add -A` spanning groups.
- Commit each group with its message; after each commit confirm
  `git status --short` shows only the next group remaining.

### 6. Verify & report

- `git log --oneline -<n>` + `git status --short` — confirm the expected
  commits landed and the tree holds only what you intended to leave.
- Report **in the user's language**: branch, the commits created (short hash
  + subject), and anything deliberately left uncommitted (with the reason).
- Never push. If the work needs to reach GitHub (CI, deploy), say that the
  user pushes — or asks for it explicitly.

## Rules

- Never push, force-push, rewrite history, amend published commits, or switch
  branches from this skill.
- Never commit secrets, local state, or ignored/generated artifacts (step 2).
- Every message is verified against the real diff — not assumed from the
  task description.
- Leave the working tree exactly as intended: if something stays uncommitted,
  it is a deliberate choice, stated in the report.