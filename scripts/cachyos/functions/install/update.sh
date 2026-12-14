#!/usr/bin/env bash
#
# install/update.sh — full system update on CachyOS/Arch.
#
# What it does (asks for the sudo password once, up front; the timestamp is
# kept alive for the whole run — see .rules/FUNCTIONS.md "Sudo rules"):
#   1. sudo cachyos-rate-mirrors        (fastest mirrors; skipped if absent)
#   2. sudo pacman -Syu --needed --noconfirm yay paru
#   3. full update through the AUR helpers (installed by step 2):
#        yay  -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop
#        paru -Syu --needed --noconfirm --skipreview --sudoloop
#      Failures here are WARNINGS, not fatal: the system is already updated
#      via pacman, and one broken AUR package must not fail the whole command.
#
# This command does NOT touch your shell config files. The shell helper
# commands (pacs / yays / parus) live in the profile catalog instead —
# install them with:  zsc profile install updaters
# (users of older versions may still have a managed `# >>> zsc updaters`
#  block in their rc files; this command no longer manages it — remove it
#  manually if you prefer the profile version.)
#
# Convention: one file per command. The function name is the file path
# relative to functions/ with the words joined by "_":
# functions/install/update.sh → install_update()
#
# Run modes:
#   standalone (from a checkout):
#       ./functions/install/update.sh [args...]
#   standalone (remote):
#       curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/install/update.sh | bash -s -- [args...]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc install update [args...]
#
# Remote mode has no access to start.sh, so the body below must work with
# plain bash only (no shared helpers, no global variables).

# --- load globals when standalone (no-op inside compiled zsc.sh) --------------
if [ -z "${LOADED:-}" ]; then
  _dir="$(dirname -- "${BASH_SOURCE[0]:-$0}")"
  # start.sh lives two levels up, in the cachyos/ folder
  if [ -f "$_dir/../../start.sh" ]; then
    # shellcheck source=/dev/null
    . "$_dir/../../start.sh"
  fi
  unset _dir
fi

# --- the function --------------------------------------------------------------
install_update() {
  if ! command -v pacman >/dev/null 2>&1; then
    printf 'install_update: pacman not found — this command is for CachyOS/Arch Linux\n' >&2
    return 1
  fi

  # Authenticate once, up front (.rules/FUNCTIONS.md "Sudo rules"): every sudo call below
  # reuses this credential; a keep-alive keeps the timestamp fresh for the
  # whole (potentially long) update. The RETURN trap stops the keep-alive on
  # every exit path. (The AUR helpers below run with --sudoloop, which keeps
  # sudo fresh on their side too.)
  sudo -v || {
    printf 'install_update: sudo authentication failed or was cancelled\n' >&2
    return 1
  }
  local _ka
  ( while sleep 50; do sudo -n true 2>/dev/null || exit; done ) &
  _ka=$!
  # Kill the loop AND its current `sleep` child (pkill -P), then reap it.
  # `|| true` keeps the trap status 0 — a bare `wait` on a killed job
  # returns 143, which aborts callers running under `set -e`.
  # Double quotes are deliberate: $_ka is expanded when the trap is set
  # (the pid is known then), not when the trap fires.
  # shellcheck disable=SC2064
  trap "pkill -P $_ka 2>/dev/null; kill $_ka 2>/dev/null; wait $_ka 2>/dev/null || true" RETURN

  # 1. rate mirrors (CachyOS ships cachyos-rate-mirrors; skip elsewhere)
  if command -v cachyos-rate-mirrors >/dev/null 2>&1; then
    sudo cachyos-rate-mirrors || \
      printf 'install_update: cachyos-rate-mirrors failed (continuing)\n' >&2
  else
    printf 'install_update: cachyos-rate-mirrors not found — skipping mirror rate\n' >&2
  fi

  # 2. system update + the AUR helpers
  sudo pacman -Syu --needed --noconfirm yay paru || {
    printf 'install_update: pacman -Syu (yay paru) failed\n' >&2
    return 1
  }

  # 3. full update through the AUR helpers — warnings, not fatal (see header)
  if command -v yay >/dev/null 2>&1; then
    yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop || \
      printf 'install_update: WARNING: yay -Syu failed (system already updated via pacman — continuing)\n' >&2
  else
    printf 'install_update: yay not found — skipping AUR update\n' >&2
  fi
  if command -v paru >/dev/null 2>&1; then
    paru -Syu --needed --noconfirm --skipreview --sudoloop || \
      printf 'install_update: WARNING: paru -Syu failed (system already updated via pacman — continuing)\n' >&2
  else
    printf 'install_update: paru not found — skipping AUR update\n' >&2
  fi

  printf 'install_update: done — system update finished\n'
  printf 'install_update: shell helpers (pacs, yays, parus): zsc profile install updaters\n'
  return 0
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("install update")
fi

# --- standalone entry -----------------------------------------------------------
# Run the function when this file is executed directly or piped into bash
# (curl | bash). Skipped when the file is sourced, and when it is compiled
# into zsc.sh (COMPILED=1 is set by the compile.sh header).
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  install_update "$@"
fi