# FUNCTIONS — writing command files in `functions/`

Every file in `functions/` is a **command** of the `zsc` toolkit and must work
in **all three run modes**:

| mode | how it runs | what it may rely on |
| --- | --- | --- |
| standalone | `./functions/<name>.sh [args...]` | this file only (+ `start.sh` one level up, when present) |
| remote | `curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/<name>.sh \| bash -s -- [args...]` | **this file alone** — nothing else is fetched |
| compiled | `./compile.sh` merges everything into `zsc.sh`, then `zsc <words> [args...]` | whatever `compile.sh` puts above it (`start.sh` first, then other `functions/*.sh` in sorted order) |

The remote mode is the binding constraint: **the function body must never
depend on `start.sh` helpers or globals** (`log`, `info`, `warn`, `error`,
`die`, `COMMANDS`, `CONFIG_DIR`, …). Use plain bash and `printf` instead.

## Naming

- File name `functions/<name>.sh` defines the command words: `-` and spaces
  both separate words (`install-update.sh` → `zsc install update`).
- The function name is the file name with `.sh` removed and `-`/spaces
  replaced by `_`: `install-update.sh` → `install_update()`.
- `compile.sh` sorts `functions/*.sh` by name and concatenates them; keep
  files independent so order never matters.

## Required file structure (five sections)

1. **Shebang + header comment** — what the command does and the run modes.
2. **Load guard** — source `../start.sh` when running standalone from a
   checkout (no-op inside compiled `zsc.sh`, where `LOADED` is already set):

   ```bash
   if [ -z "${LOADED:-}" ]; then
     _dir="$(dirname -- "${BASH_SOURCE[0]:-$0}")"
     if [ -f "$_dir/../start.sh" ]; then
       # shellcheck source=/dev/null
       . "$_dir/../start.sh"
     fi
     unset _dir
   fi
   ```

3. **The function** — the command body. Self-contained (see above). It
   receives its arguments as `"$@"` and signals failure with `return 1`
   (never a top-level `exit` — see rules below).
4. **Registration** — append the command word for `zsc help`, only when the
   shared globals exist (compiled/dev mode):

   ```bash
   if [ -n "${LOADED:-}" ]; then
     COMMANDS+=("<name>")
   fi
   ```

5. **Standalone entry** — run the function only when the file is executed
   directly or piped into bash (`curl | bash`). Skipped when sourced and when
   compiled (`COMPILED=1` comes from the `compile.sh` header):

   ```bash
   if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
     <name> "$@"
   fi
   ```

## Hard rules

- **No top-level side effects.** The file is sourced by `main.sh` in dev mode
  and concatenated by `compile.sh`; anything that runs at load time (prints,
  network calls, `mkdir`, …) would fire in every mode. Everything must live
  inside the function.
- **No top-level `exit`.** Inside the compiled file an `exit` would kill the
  whole dispatcher. Use `return 1` inside the function; the standalone entry
  propagates it as the script's exit status.
- **No dependencies on other files.** No sourcing siblings, no reading
  `../` paths (except the optional `start.sh` load guard), no `curl` of other
  toolkit files. One file = one self-contained command.
- **Plain bash only** in the function body — no start.sh helpers, no globals.
  For messages use `printf 'install_update: ...\n' >&2` (stderr) / plain
  `printf` (stdout), matching the `name: message` style.
- **Guard destructive or environment-specific tools** with `command -v` and a
  clear message, so the command degrades gracefully on systems where the tool
  is missing (see `install_update()` for the pattern).
- **Idempotent side effects.** Commands may be run repeatedly; prefer managed
  blocks/markers over appending duplicates (see `_zsc_upsert_block()` in
  `install-update.sh`).
- Keep the file readable standalone: the header comment documents what the
  command does and its run modes.

## Sudo rules — ask once, up front

- If a command runs `sudo`, never let sudo prompt in the middle of the work.
  Ask **once, at the top of the function**, with `sudo -v`; every later
  `sudo` call inside the function reuses that cached credential until the
  timestamp expires — the user is prompted exactly one time per function run,
  for the whole session of the command.
- Never pipe a password (`sudo -S`, `echo … | sudo …`) and never use
  askpass tricks.
- If the function may outlast the sudo timestamp (default 15 min — e.g. a
  full system update), keep it fresh with a background keep-alive that the
  `RETURN` trap is guaranteed to stop when the function ends, on **every**
  exit path (success or `return 1`; the trap does not fire for nested calls):

  ```bash
  _cmd() {
    # ask once, up front
    sudo -v || { printf '_cmd: sudo authentication failed or was cancelled\n' >&2; return 1; }

    # keep the timestamp alive for the duration of this function
    local _ka
    ( while sleep 50; do sudo -n true 2>/dev/null || exit; done ) &
    _ka=$!
    # Kill the loop AND its current `sleep` child (pkill -P), then reap it.
    # `|| true` keeps the trap status 0 — a bare `wait` on a killed job
    # returns 143, which aborts callers running under `set -e`.
    trap "pkill -P $_ka 2>/dev/null; kill $_ka 2>/dev/null; wait $_ka 2>/dev/null || true" RETURN

    # ... the rest of the work uses plain sudo — no further prompts ...
    sudo some-command || { printf '_cmd: some-command failed\n' >&2; return 1; }
    return 0
  }
  ```

- `sleep 50` stays below sudo's default timeout, so the timestamp never
  lapses mid-run. Short functions may skip the keep-alive — `sudo -v` alone
  covers them. Reference: `install_update()`.
- The trap must kill the loop **and** its current `sleep` child (`pkill -P`)
  and end with status 0 (`|| true`): a bare `kill $pid` orphans the sleep,
  and a bare `wait` on a killed job returns 143, which aborts callers
  running under `set -e`.

## Shell helper rules — install for bash, fish, AND zsh

- A command that adds shell aliases/functions must install them for **all
  three shells — bash, fish, and zsh — whenever each is present** on the
  system (`command -v <shell>`); skip missing shells silently (no error).
- Persist each installation in that shell's own config, as an idempotent
  marked block (see `_zsc_upsert_block()` in `install-update.sh`):
  - bash → `~/.bashrc`
  - zsh → `~/.zshrc`
  - fish → `${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/zsc-updaters.fish`
- **Current session**: a command run via `./file.sh`, `zsc …`, or
  `curl | bash` is a **child process** — it cannot inject functions into the
  parent shell, so helpers cannot appear in the running session by magic.
  New shells pick them up automatically. To make them usable **immediately**,
  the command must print the exact `source` command for every shell it
  installed for, e.g.:

  ```text
  install_update: helper commands (pacs, yays, parus) installed for bash (~/.bashrc), zsh (~/.zshrc), fish (…)
  install_update: new shells get them automatically; to use them in THIS session, run:
  install_update:   source ~/.bashrc
  install_update:   source ~/.config/fish/conf.d/zsc-updaters.fish
  ```

  (`source` on the config file defines the functions in the current session —
  that is the only way without restarting the shell.)

## Checklist for a new command

- [ ] `functions/<name>.sh` created; function `<name_with_underscores>()` defined
- [ ] body uses no start.sh helpers/globals; failures use `return 1`
- [ ] uses sudo? authenticates once up front with `sudo -v` (keep-alive for
      long runs, see "Sudo rules"); no mid-work password prompts
- [ ] installs shell helpers? every detected shell (bash/fish/zsh) gets a
      persistent marked block, and the output prints the `source` commands
      for immediate use (see "Shell helper rules")
- [ ] load guard + `COMMANDS+=` registration + standalone entry present (copy from template)
- [ ] `./functions/<name>.sh help`-style smoke test passes (standalone)
- [ ] `./main.sh <words>` works (dev mode, dispatcher finds the function)
- [ ] `./compile.sh && ./zsc.sh <words>` works (compiled)
- [ ] file parses under `bash -n` (and shellcheck, if available)

## Template

Copy this skeleton, then fill in the function:

```bash
#!/usr/bin/env bash
#
# <name>.sh — <one-line description of the command>.
#
# Run modes:
#   ./functions/<name>.sh [args...]
#   curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/<name>.sh | bash -s -- [args...]
#   zsc <words> [args...]        (after ./compile.sh)
#
# The body must work with plain bash only (remote mode has no start.sh).

# --- load globals when standalone (no-op inside compiled zsc.sh) --------------
if [ -z "${LOADED:-}" ]; then
  _dir="$(dirname -- "${BASH_SOURCE[0]:-$0}")"
  if [ -f "$_dir/../start.sh" ]; then
    # shellcheck source=/dev/null
    . "$_dir/../start.sh"
  fi
  unset _dir
fi

# --- the function --------------------------------------------------------------
<name>() {
  # ... command body: plain bash, "$@" for arguments, return 1 on failure ...
  # If the command uses sudo, see the "Sudo rules" section: sudo -v once at
  # the top (+ keep-alive trap for long runs), then plain sudo calls only.
  :
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("<name>")
fi

# --- standalone entry -----------------------------------------------------------
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  <name> "$@"
fi
```

Reference implementation: `functions/install-update.sh`.