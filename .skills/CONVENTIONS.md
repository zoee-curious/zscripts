# Project Conventions — zscripts

Context rules for agents working in this repository. Keep this file in English.

## Language

- **Everything that is committed to the repo is written in English.** This
  includes source code and comments, documentation (README files, docs),
  configuration, commit messages, and agent-produced context files such as
  `.skills/learn/PROJECT_CONTEXT.md`.
- **Other languages are only for communicating with the user** — chat
  replies, questions, and explanations may use the user's language.
- Exception: skill `triggers:` in `.skills/*/SKILL.md` frontmatter may keep
  non-English phrases, because they match what the user actually types.
- If you find non-English content in a tracked file outside that exception,
  normalize it to English (translate, keep technical terms as-is).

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

## Project context: trust & freshness

- `.skills/learn/PROJECT_CONTEXT.md` is **trusted only when it was produced by
  a `/learn` run inside the current conversation session**. In any other
  session, treat it as a staleness candidate: verify the claims you intend to
  rely on against the actual code (`git log`, `git status`, and the files it
  describes) before using them.
- Only a full `/learn` run (which re-reads everything and overwrites the file)
  makes the context fully trusted again.

## Project context: maintenance rules

These apply to every update of `.skills/learn/PROJECT_CONTEXT.md` — both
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

## Where rules live (scope clarity)

Each kind of rule is written in exactly one place, and documents link to it
instead of duplicating it:

| Scope | File |
| --- | --- |
| Repo-wide agent rules (language, git, context trust) | `.skills/CONVENTIONS.md` |
| Additional agent rules (env-var naming, …) | `AGENTS.md` (root) |
| Toolkit rules (`scripts/cachyos/` — command files, testing, …) | `scripts/cachyos/.rules/` (`FUNCTIONS.md` for command files) |
| Server app rules for agents (cf CLI, bindings, Hono CLI) | `server/AGENTS.md` |
| Server behavior/security/deploy docs | `server/README.md` |
| CI setup checklist | `.github/deploy.env.example` |
| Deep project context for agents | `.skills/learn/PROJECT_CONTEXT.md` (built by `/learn`) |

The root `README.md` gives the big picture only — it must not grow deep or
overly specific context; point to the files above instead.
