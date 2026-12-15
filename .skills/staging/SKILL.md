---
name: staging
description: Squash-merge the current branch into staging, push staging (triggers the staging deploy), then delete the merged branch locally and remotely. Use when invoked with /staging.
triggers:
  - /staging
---

# Staging — Land the Current Branch on staging, Then Clean Up

Goal: take whatever branch is checked out, land it on `staging` as **one
squashed commit**, publish it (pushing `staging` triggers the deploy to
`staging.sc.zoee.fun` — that is the branch's purpose), and delete the
feature branch locally and remotely so the repo stays clean. The
`PROJECT_CONTEXT.md` changelog entry for the merge is written on the branch
first and rides along inside the squash, so `staging` receives exactly one
commit for the merge.

**Invocation is the permission** — same model as `/commit`: running this
skill is the user's explicit go-ahead for exactly the push and the branch
deletion described here, and for nothing else. It is never standing
permission. Never force-push, never touch `main`, never rewrite history
(root `AGENTS.md` → Git).

## Steps

### 0. Pre-flight (stop conditions)

- `git branch --show-current` → record the feature branch name. If it is
  `staging`, `main`, or the repo's default branch → **stop and ask**.
- `git status --short` must be empty. Uncommitted changes are not part of
  the merge — stop and tell the user to `/commit` (or stash) first.
- No merge/rebase/cherry-pick in progress → otherwise stop and ask.
- `git fetch origin --prune` (refreshes remote refs; does not touch the
  working tree).
- Something must actually be mergeable:
  `git log --oneline origin/staging..<branch>` (or `staging..<branch>` when
  there is no remote `staging` yet) must be non-empty — otherwise **stop**:
  "nothing to merge".

### 1. Record the merge in the changelog (on the feature branch)

- Per the maintenance rules (root `AGENTS.md` → Project context), update the
  `PROJECT_CONTEXT.md` changelog: an entry describing what the branch
  delivers and that it is landing on `staging` via `/staging`; respect the
  3+1 cap (fold the oldest entry into "Earlier").
- Commit it on the feature branch:
  `docs: record the staging merge in the changelog`.
- **Local only — never push the feature branch** (it gets deleted on success
  anyway). The entry is written assuming the merge succeeds; the abort paths
  below remove this commit if that assumption fails.
- Now record the expected shape of the merge for step 2's sanity check —
  this includes the changelog commit:
  `git diff --stat origin/staging...<branch>` (save the output).

### 2. Squash-merge into staging

- Switch: `git checkout staging`. If local `staging` does not exist, create
  it from the remote (`git checkout -b staging origin/staging`, or plain
  `git checkout staging`, which auto-creates a tracking branch).
- `git pull --ff-only origin staging` — local `staging` must fast-forward.
  If this fails (diverged local staging), **stop and ask**; do not rebase or
  merge blindly.
- `git merge --squash <branch>`:
  - Conflict → undo with `git reset --hard HEAD` on `staging`. Note:
    `merge --squash` sets no `MERGE_HEAD`, so `git merge --abort` does NOT
    work here; the tree was clean before the merge, so the reset loses
    nothing. Then remove the step-1 changelog commit on the branch
    (`git checkout <branch> && git reset --hard HEAD~1` — it was never
    pushed), **stop**, and report the conflicting files. Never resolve
    conflicts silently inside this skill.
- Sanity-check the result before committing: the staged diff
  (`git diff --cached --stat`) must match the expected shape recorded in
  step 1 (same files, same general size). A mismatch → **stop and ask** —
  the squash must contain exactly the feature's change against `staging`,
  nothing more, nothing less.

### 3. Commit the squash

- Message in conventional style (English — root `AGENTS.md`), summarizing
  what the branch contained (`git log --oneline origin/staging..<branch>`),
  e.g. `feat(strata): AppImage relay + zsc installer (squash merge of
  feat/strata-relay)`. Subject ≤ ~72 chars; a short body listing the
  branch's contents is fine.
- `git commit` — the merge already staged everything.

### 4. Push staging

- `git push origin staging` — this triggers the staging deploy
  (`.github/workflows/deploy.yml`); that is exactly why the skill pushes.
- Push fails (auth, rejected) → **stop; do NOT delete anything**; report the
  error and ask the user whether to retry the push or undo the local-only
  commits (`git reset --hard origin/staging` on `staging` drops the squash
  commit; `git reset --hard HEAD~1` on the branch drops the changelog
  commit). Never force-push to recover.

### 5. Delete the feature branch (only after the push succeeded)

- Local: `git branch -D <branch>` — `-d` refuses after a squash merge
  (the branch's own commits are not ancestors of `staging`), so `-D` is
  required here. This is safe because the squashed commit holds the content
  and was pushed in step 4.
- Remote: check `git ls-remote --heads origin <branch>`; if it exists,
  `git push origin --delete <branch>`. If the branch was never pushed, say
  so and skip the remote deletion.

### 6. Report (in the user's language)

- The squash commit (short hash + subject) now on `staging`, and that the
  push triggered the staging deploy (the user can watch the Actions run).
- Note that the changelog entry rode along inside the squash — `staging`
  received exactly one commit for the merge.
- Branch cleanup: local + remote deletion results.
- Note that the current branch is now `staging`.

## Rules

- Never touch `main`/production, never force-push, never rewrite history.
- Never delete the feature branch before the `staging` push succeeded.
- The squash commit must contain exactly the feature branch's diff against
  `staging` — no unrelated changes sneak in.
- The step-1 changelog commit is local-only; on any abort before the push
  succeeds, remove it so the branch never carries a false merge record.
- Dirty tree, conflicts, diverged staging, or an unexpected diff → stop and
  ask. An undone stop is cheap; an unwind of a wrong staging merge is not.
- This skill performs one merge per invocation — it never chains branches.