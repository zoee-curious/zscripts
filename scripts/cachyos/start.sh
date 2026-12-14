#!/usr/bin/env bash
#
# start.sh — global variables and shared helpers for the zscripts cachyos scripts.
#
# This file is:
#   - sourced by every function script in functions/ when it runs standalone
#   - sourced by main.sh in development mode
#   - prepended to zsc.sh by compile.sh
#
# Rules for this file:
#   - never execute it directly; it is always sourced
#   - keep it side-effect free at load time (no printing, no exiting)
#   - everything must stay safe to "load" more than once (guarded below)

# Most globals below are consumed by OTHER files (main.sh, functions/*.sh,
# the compiled zsc.sh), which shellcheck cannot see when checking this file
# alone — hence the file-wide "appears unused" suppression.
# shellcheck disable=SC2034

# --- globals (defined only once) ---------------------------------------------
if [ -z "${LOADED:-}" ]; then
  LOADED=1

  # identity
  APP_NAME="zsc"
  APP_VERSION="0.1.0"

  # paths (XDG conventions, CachyOS/Arch user dirs)
  CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/zsc"
  CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/zsc"
  DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/zsc"

  # colors (disabled when stdout is not a terminal or NO_COLOR is set)
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    RED=$'\033[31m'
    GREEN=$'\033[32m'
    YELLOW=$'\033[33m'
    BLUE=$'\033[34m'
    BOLD=$'\033[1m'
    RESET=$'\033[0m'
  else
    RED="" GREEN="" YELLOW="" BLUE="" BOLD="" RESET=""
  fi

  # command registry — each function script appends its command words here,
  # in the space-separated form the user types, e.g. functions/install/update.sh
  # appends "install update". Used by `zsc help` to list available commands.
  COMMANDS=()
fi

# --- shared helpers ------------------------------------------------------------
# Defined outside the guard above so re-sourcing stays harmless.
# NOTE: function scripts fetched via `curl ... | bash` may run WITHOUT these
# helpers (no start.sh on disk), so function bodies should not depend on them.

log()   { printf '%s[*]%s %s\n' "$BLUE"   "$RESET" "$*"; }
info()  { printf '%s[i]%s %s\n'  "$GREEN"  "$RESET" "$*"; }
warn()  { printf '%s[!]%s %s\n'  "$YELLOW" "$RESET" "$*" >&2; }
error() { printf '%s[x]%s %s\n'  "$RED"    "$RESET" "$*" >&2; }
die()   { error "$@"; exit 1; }

# Abort unless running as root (for system-modifying commands).
require_root() {
  if [ "$(id -u)" -ne 0 ]; then
    die "this command must be run as root (try: sudo $APP_NAME ...)"
  fi
}