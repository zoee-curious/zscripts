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