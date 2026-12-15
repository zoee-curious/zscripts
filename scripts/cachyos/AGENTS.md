# AGENTS.md — scripts/cachyos (the `zsc` toolkit)

Auto-loaded when working in this directory. The **full contract** — the three
run modes, the required five-section file structure, the template, and the
checklist — lives in [.rules/FUNCTIONS.md](.rules/FUNCTIONS.md); read it
before writing or editing any file under `functions/`. The hard constraints,
in brief:

- Every file under `functions/` (subfolders included — one folder per command
  group) is a `zsc` command and must work in **all three run modes**:
  standalone, remote (`curl … | bash`, this file alone), and compiled
  (`compile.sh` → `zsc.sh`). The remote mode is binding: the function body
  must be **plain, self-contained bash** — no `start.sh` helpers or globals
  (`log`, `info`, `warn`, `error`, `die`, `COMMANDS`, `CONFIG_DIR`, …); use
  `printf` for messages.
- **No top-level side effects, no top-level `exit`** — everything lives inside
  the function; failures signal with `return 1`.
- **No dependencies on other files**: no sourcing siblings, no reading `../`
  paths (except the optional `start.sh` load guard). One file = one command;
  keep files independent so compile order never matters.
- Side effects are **idempotent** — managed marked blocks (awk upsert pattern,
  reference `_zsc_profile_upsert_block()` in `profile.sh`), never plain
  appends. Shell aliases/functions belong to the **profile** mechanism
  (`zsc profile …`), not to command files.
- Commands using `sudo` authenticate **once, up front** (`sudo -v`, plus a
  keep-alive trap for runs that can outlast the timestamp — see FUNCTIONS.md
  "Sudo rules"); never prompt mid-work, never pipe passwords.
- Repo-wide rules (English-only content, git permissions, minimize regex,
  env-var naming) live in the root `AGENTS.md`.
- Verify before finishing: `bash -n` + shellcheck on the file,
  `./main.sh <words>` (dev mode), and `./compile.sh && ./zsc.sh <words>`
  (compiled mode).