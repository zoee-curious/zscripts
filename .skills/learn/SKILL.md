---
name: learn
description: Learn the entire project — code and structure — to build deep context, review its condition, and recommend next steps. Use when asked to learn the codebase, map the project, review the project/code, ask what to do next, or invoked with /learn.
triggers:
  - /learn
  - learn the project
  - pelajari project
  - map the codebase
  - codebase overview
  - review project
  - review code
  - review proyek
  - what's next
  - next step
  - rekomendasi langkah berikutnya
---

# Learn — Map the Whole Project

Goal: understand the entire project (structure + code) thoroughly, then save
the result as reusable context (for recall in future sessions).

Follow `.skills/CONVENTIONS.md`: everything written to the repo (including
`PROJECT_CONTEXT.md`) is in English; only the chat reply uses the user's
language.

## Steps

### 0. Handle an existing PROJECT_CONTEXT.md
- If `.skills/learn/PROJECT_CONTEXT.md` exists, it is a **staleness candidate**
  unless it was produced by a `/learn` run in *this* conversation session (see
  `.skills/CONVENTIONS.md` → "Project context: trust & freshness"). Read it for
  orientation only, and verify every claim you rely on against the actual code.
- Check recent activity: `git log --oneline -10`, `git status --short`.
- A `/learn` run always overwrites the file from scratch — never merge old
  content in blindly; only the changelog is carried forward, and it obeys the
  cap in `.skills/CONVENTIONS.md` → "Project context: maintenance rules"
  (three past entries + the one new entry; older history collapses into a
  single "Earlier" line).

### 1. Structure map (outside → inside)
- Run: `ls -la`, `find . -type d -not -path '*/node_modules/*' -not -path '*/.git/*' | head -100`, and `git ls-files | head -200` (if this is a git repo — prefer this since it skips ignored files automatically).
- Identify: main language, entrypoint, core directories, config files (package.json, pyproject.toml, Cargo.toml, go.mod, Makefile, Dockerfile, CI, etc.).
- Check `README*`, `docs/`, `CLAUDE.md`/`AGENTS.md` if present.

### 2. Read the code in stages (by priority)
Reading order:
1. Config & manifests — dependencies, scripts, tooling.
2. Application entrypoints (main/index/server/cli).
3. Core modules per directory — read every source file of reasonable size; for very large files just the structure (functions/classes/exports) via grep `^(function|class|export|def|impl|pub fn)`.
4. Tests — how the project is tested.
5. Scripts & infra (CI, deploy, Docker).

Use `git ls-files` + grep/read instead of opening `node_modules`, `vendor`,
`dist`, `build`, or binary artifacts.

### 3. Connect the modules
- Who calls whom; the main data flow; where state/config lives.
- Observed conventions: naming, error handling, framework patterns.
- Build a **feature inventory**: everything the project can do (e.g. HTTP
  endpoints + auth, CLIs, CI workflows, published artifacts).

### 4. Save the result as context
Write the summary to `.skills/learn/PROJECT_CONTEXT.md` **in English**
(overwrite each run, append a brief changelog at the bottom — capped per
`.skills/CONVENTIONS.md` → "Project context: maintenance rules"), containing:
- **Project summary** (1 paragraph: what, for whom, status).
- Concise **structure tree** with what each directory does.
- **Architecture & main flows** (entrypoint → modules → output).
- **Conventions & tooling** (build, test, lint, deploy).
- **Important/dangerous things** (invariants, tech debt, magic numbers, big TODOs).
- **Recommendations & next steps** (see step 5).

Maintenance rules apply here too (see `.skills/CONVENTIONS.md`): executed
recommendations/findings are deleted outright (no tombstones), and
uncommitted/unpushed git state (the user is reviewing it) never appears under
recommendations or dangerous things — a neutral status mention in the summary
paragraph is the only place it belongs.

Also save important facts to memory via the memory tool (`memory_remember`,
kind `architecture`) when available, so they carry into the next session.

### 5. Analysis & next-step recommendations
After mapping the code, review its condition and draft concrete recommendations:
- **Review areas** — check each and note concrete findings (cite file & line
  where possible; a finding must say *where* and *why*, never be generic):
  - **Correctness** — logic bugs, edge cases, fail-open vs fail-closed.
  - **Security** — auth, secret handling, input validation, leaked sensitive data.
  - **Robustness** — error handling, timeouts/retries, behavior when dependencies are down.
  - **Tests & CI** — test coverage, whether CI verifies what matters.
  - **DX & docs** — developer experience, doc-vs-code accuracy, convention consistency.
  - **Tech debt** — duplication, dead code, old dependencies, rotting TODOs.
- **Verification**: run only SAFE commands (typecheck, build, test, dry-run);
  never state-changing ones (deploy, package installs, git push).
- **Recommendations**: actionable steps ordered by priority (`P0` = safe/
  emergency, `P1` = important soon, `P2` = nice-to-have), each with a brief
  rationale, the impact of leaving it, and an effort estimate (S/M/L).
  Never recommend git housekeeping (commit/push uncommitted work) — that
  state means the user is reviewing; it is not a next step (see
  `.skills/CONVENTIONS.md` → "Project context: maintenance rules").
- **One top recommendation**: pick exactly the most important next step and
  justify why it beats the others; make it concrete enough to start immediately.
- Do not execute recommendations immediately — present them to the user first;
  act only when the user picks/approves.

### 6. Report to the user
Reply with a brief summary **in the user's language**: what was learned,
interesting findings, prioritized recommendations, and the location of
`PROJECT_CONTEXT.md`.

## Rules
- Do NOT modify source code — read-only. The only file written is
  `.skills/learn/PROJECT_CONTEXT.md`.
- Skip large binary/minified files; mention them in the report.
- If the project is very large (>300 source files), focus on top-level
  directories and ask the user whether they want deeper detail for specific
  areas.
- If `/learn` is called with an argument (e.g. `/learn server/`), limit the
  learning to that scope.
