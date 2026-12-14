#!/usr/bin/env bash
#
# install-update.sh — full system update on CachyOS/Arch.
#
# What it does (asks for the sudo password once, up front; the timestamp is
# kept alive for the whole run — see .rules/FUNCTIONS.md "Sudo rules"):
#   1. sudo cachyos-rate-mirrors        (fastest mirrors; skipped if absent)
#   2. sudo pacman -Syu --needed --noconfirm yay paru
#   3. installs three shell helper commands for every detected shell
#      (bash, zsh, fish) — idempotent, managed as a marked block:
#        pacs   sudo pacman -Syu --needed --noconfirm "$@"
#        yays   yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop "$@"
#        parus  paru -Syu --needed --noconfirm --skipreview --sudoloop "$@"
#
# Convention: one file per command. The function name is the file name with
# ".sh" removed and "-" replaced by "_":  install-update.sh → install_update()
#
# Run modes:
#   standalone (from a checkout):
#       ./install-update.sh [args...]
#   standalone (remote):
#       curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/install-update.sh | bash -s -- [args...]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc install update [args...]
#
# Remote mode has no access to start.sh, so the body below must work with
# plain bash only (no shared helpers, no global variables).

# --- load globals when standalone (no-op inside compiled zsc.sh) --------------
if [ -z "${LOADED:-}" ]; then
  _dir="$(dirname -- "${BASH_SOURCE[0]:-$0}")"
  # start.sh lives one level up, in the cachyos/ folder
  if [ -f "$_dir/../start.sh" ]; then
    # shellcheck source=/dev/null
    . "$_dir/../start.sh"
  fi
  unset _dir
fi

# --- helpers for the managed shell block ---------------------------------------

# Replace (or add) the marked block in a file: delete everything between the
# marker lines, then append the fresh block. Idempotent — re-running never
# duplicates the definitions.
#   $1 = target file, $2 = block text
_zsc_upsert_block() {
  local file="$1" block="$2" tmp
  mkdir -p -- "$(dirname -- "$file")" || return 1
  touch -- "$file" || return 1
  tmp="$(mktemp)" || return 1
  # Delete the old managed block: every line from the start-marker line
  # through the end-marker line (both inclusive). Plain string checks with
  # awk — no regex; the program reads line by line:
  #   - a line starting with the start marker switches "skip" on
  #   - lines are printed only while "skip" is off
  #   - a line EQUAL to the end marker switches "skip" off (checked after the
  #     print above, so the end-marker line itself is deleted too)
  awk -v start_marker='# >>> zsc updaters ' -v end_marker='# <<< zsc updaters <<<' '
    index($0, start_marker) == 1 { skip = 1 }
    !skip { print }
    $0 == end_marker { skip = 0 }
  ' "$file" > "$tmp" || { rm -f -- "$tmp"; return 1; }
  { cat -- "$tmp"; printf '\n%s\n' "$block"; } > "$file" || { rm -f -- "$tmp"; return 1; }
  rm -f -- "$tmp"
}

# --- the function --------------------------------------------------------------
install_update() {
  if ! command -v pacman >/dev/null 2>&1; then
    printf 'install_update: pacman not found — this command is for CachyOS/Arch Linux\n' >&2
    return 1
  fi

  # Authenticate once, up front (.rules/FUNCTIONS.md "Sudo rules"): every sudo call below
  # reuses this credential; a keep-alive keeps the timestamp fresh for the
  # whole (potentially long) update. The RETURN trap stops the keep-alive on
  # every exit path.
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

  # 3. shell helper commands (pacs / yays / parus) for detected shells
  #    (.rules/FUNCTIONS.md "Shell helper rules": install for every present shell —
  #    bash, zsh, fish — and print the `source` commands for this session)
  local bash_block fish_block fish_dir installed=() sources=()
  bash_block='# >>> zsc updaters (managed by zsc install update — do not edit) >>>
pacs()  { sudo pacman -Syu --needed --noconfirm "$@"; }
yays()  { yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop "$@"; }
parus() { paru -Syu --needed --noconfirm --skipreview --sudoloop "$@"; }
# <<< zsc updaters <<<'
  # Single quotes are deliberate: $argv belongs to fish and must stay literal.
  # shellcheck disable=SC2016
  fish_block='# >>> zsc updaters (managed by zsc install update — do not edit) >>>
function pacs --description "sudo pacman -Syu --needed --noconfirm"
    sudo pacman -Syu --needed --noconfirm $argv
end
function yays --description "yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop"
    yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop $argv
end
function parus --description "paru -Syu --needed --noconfirm --skipreview --sudoloop"
    paru -Syu --needed --noconfirm --skipreview --sudoloop $argv
end
# <<< zsc updaters <<<'

  if command -v bash >/dev/null 2>&1; then
    if _zsc_upsert_block "$HOME/.bashrc" "$bash_block"; then
      installed+=("bash"); sources+=("$HOME/.bashrc")
    else
      printf 'install_update: could not write ~/.bashrc\n' >&2
    fi
  fi
  if command -v zsh >/dev/null 2>&1; then
    if _zsc_upsert_block "$HOME/.zshrc" "$bash_block"; then
      installed+=("zsh"); sources+=("$HOME/.zshrc")
    else
      printf 'install_update: could not write ~/.zshrc\n' >&2
    fi
  fi
  if command -v fish >/dev/null 2>&1; then
    fish_dir="${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d"
    if _zsc_upsert_block "$fish_dir/zsc-updaters.fish" "$fish_block"; then
      installed+=("fish"); sources+=("$fish_dir/zsc-updaters.fish")
    else
      printf 'install_update: could not write %s/zsc-updaters.fish\n' "$fish_dir" >&2
    fi
  fi

  if [ "${#installed[@]}" -gt 0 ]; then
    local joined="" i f
    for i in "${!installed[@]}"; do
      f="${sources[$i]/#"$HOME"/\~}"
      joined="${joined:+$joined, }${installed[$i]} ($f)"
    done
    printf 'install_update: helper commands (pacs, yays, parus) installed for %s\n' "$joined"
    printf 'install_update: new shells get them automatically; to use them in THIS session, run:\n'
    for f in "${sources[@]}"; do
      printf 'install_update:   source %s\n' "${f/#"$HOME"/\~}"
    done
  else
    printf 'install_update: no supported shell (bash/zsh/fish) found — helpers not installed\n' >&2
  fi
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("install-update")
fi

# --- standalone entry -----------------------------------------------------------
# Run the function when this file is executed directly or piped into bash
# (curl | bash). Skipped when the file is sourced, and when it is compiled
# into zsc.sh (COMPILED=1 is set by the compile.sh header).
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  install_update "$@"
fi