#!/usr/bin/env bash
#
# install/zsc.sh — install (or reinstall/update) the zsc toolkit itself.
#
# What it does:
#   1. resolves the source base URL (see below)
#   2. downloads the compiled toolkit from <base>/scripts/cachyos/zsc.sh
#   3. sanity-checks it (bash shebang + COMPILED=1 marker + bash -n)
#   4. installs it as /usr/local/bin/zsc — which is on the PATH of bash,
#      fish AND zsh alike, so `zsc <command>` works from any of those
#      consoles with no per-shell configuration
#   5. records the base URL in ~/.config/zsc/base_url, so a later
#      `zsc install zsc` (no env var) reinstalls from the SAME source —
#      which is exactly how updating zsc from its server works
#
# Source base URL resolution (first match wins):
#   1. $BASE_URL environment variable — for testing against other
#      environments, e.g. BASE_URL=https://staging.sc.zoee.fun (staging)
#      or BASE_URL=http://localhost:5173 (local dev server)
#   2. ~/.config/zsc/base_url — recorded by a previous run of this command
#   3. default: https://sc.zoee.fun (production)
#
# Run modes:
#   standalone (from a checkout):
#       ./functions/install/zsc.sh [args...]
#   standalone (remote):
#       curl -fsSL https://sc.zoee.fun/scripts/cachyos/functions/install/zsc.sh | bash -s -- [args...]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc install zsc
#
# The body must work with plain bash only (remote mode has no start.sh).

# --- load globals when standalone (no-op inside compiled zsc.sh) --------------
if [ -z "${LOADED:-}" ]; then
  _dir="$(dirname -- "${BASH_SOURCE[0]:-$0}")"
  if [ -f "$_dir/../../start.sh" ]; then
    # shellcheck source=/dev/null
    . "$_dir/../../start.sh"
  fi
  unset _dir
fi

# --- the function --------------------------------------------------------------
install_zsc() {
  # 0. require curl (the only way this command fetches anything)
  if ! command -v curl >/dev/null 2>&1; then
    printf 'install_zsc: curl is required\n' >&2
    return 1
  fi

  # 1. resolve the source base URL: env var → recorded provenance → default
  local cfg="${XDG_CONFIG_HOME:-$HOME/.config}/zsc/base_url"
  local base_url="${BASE_URL:-}"
  if [ -z "$base_url" ] && [ -f "$cfg" ]; then
    base_url="$(cat -- "$cfg" 2>/dev/null)"
  fi
  [ -n "$base_url" ] || base_url="https://sc.zoee.fun"
  base_url="${base_url%/}" # tolerate a trailing slash
  case "$base_url" in
    http://*|https://*) ;;
    *)
      printf 'install_zsc: invalid base URL: %s (expected http://... or https://...)\n' "$base_url" >&2
      return 1
      ;;
  esac

  # Authenticate once, up front (.rules/FUNCTIONS.md "Sudo rules"). This
  # command is short (one download + one copy), so the keep-alive loop is
  # skipped — allowed for short functions.
  sudo -v || {
    printf 'install_zsc: sudo authentication failed or was cancelled\n' >&2
    return 1
  }

  # 2. download the compiled toolkit artifact
  local url="${base_url}/scripts/cachyos/zsc.sh"
  local tmp
  tmp="$(mktemp)" || {
    printf 'install_zsc: could not create a temporary file\n' >&2
    return 1
  }
  printf 'install_zsc: downloading %s\n' "$url"
  if ! curl -fsSL --max-time 120 -o "$tmp" "$url"; then
    printf 'install_zsc: download failed from %s\n' "$url" >&2
    printf 'install_zsc: check the URL, or pick a source explicitly:\n' >&2
    printf 'install_zsc:   staging  BASE_URL=https://staging.sc.zoee.fun curl -fsSL ... | bash\n' >&2
    printf 'install_zsc:   local    BASE_URL=http://localhost:5173  curl -fsSL ... | bash\n' >&2
    rm -f -- "$tmp"
    return 1
  fi

  # 3. sanity-check the artifact before installing it (plain string checks,
  #    no regex: the compiled artifact always starts with this exact shebang
  #    line and carries the COMPILED=1 marker as a whole line)
  if [ "$(head -n 1 -- "$tmp")" != '#!/usr/bin/env bash' ]; then
    printf 'install_zsc: downloaded file is not a bash script — wrong URL?\n' >&2
    rm -f -- "$tmp"
    return 1
  fi
  # -F: fixed string (no regex); -x: the whole line must equal the marker
  # (same meaning as the old anchored "^COMPILED=1$" pattern).
  if ! grep -qxF 'COMPILED=1' "$tmp"; then
    printf 'install_zsc: downloaded file lacks the COMPILED=1 marker — has %s/scripts/cachyos/zsc.sh been published?\n' "$base_url" >&2
    rm -f -- "$tmp"
    return 1
  fi
  if ! bash -n -- "$tmp"; then
    printf 'install_zsc: downloaded file failed the bash syntax check — refusing to install\n' >&2
    rm -f -- "$tmp"
    return 1
  fi

  # 4. install to /usr/local/bin (on PATH for bash, fish and zsh alike)
  if ! sudo install -Dm 0755 -- "$tmp" /usr/local/bin/zsc; then
    printf 'install_zsc: install to /usr/local/bin/zsc failed\n' >&2
    rm -f -- "$tmp"
    return 1
  fi
  rm -f -- "$tmp"

  # 5. record provenance so `zsc install zsc` later updates from this source
  if mkdir -p -- "$(dirname -- "$cfg")" 2>/dev/null &&
     printf '%s\n' "$base_url" > "$cfg" 2>/dev/null; then
    printf 'install_zsc: source recorded in %s\n' "$cfg"
  else
    printf 'install_zsc: warning: could not record the source URL in %s\n' "$cfg" >&2
  fi

  printf 'install_zsc: installed %s\n' "$(/usr/local/bin/zsc version 2>/dev/null || echo zsc)"
  return 0
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("install zsc")
fi

# --- standalone entry -----------------------------------------------------------
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  install_zsc "$@"
fi