# AGENTS.md — zscripts

Agent-facing rules for this repository. Repo-wide conventions (language, git
permissions, project-context maintenance, doc scoping) live in
`.skills/CONVENTIONS.md`; this file collects rules that are not formalized
there yet.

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