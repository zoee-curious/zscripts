#!/usr/bin/env bash
#
# install/strata-cli.sh — install the Strata control CLI (strata-cli) for the
# current user, always from the LATEST release, regardless of its version.
#
# What it does (no sudo — every file belongs to the user):
#   1. fetches the latest release of Niko1221/Strata from the GitHub API
#      (api.github.com/.../releases/latest — one request, structured JSON,
#      the rate-limit-friendly way; works for ANY future version)
#   2. scans that release's assets and picks the first one whose FILE NAME
#      matches the shape  strata-control-*-linux-x86_64.tar.gz  (case glob,
#      no regex) — the strata-control version can differ from the release
#      tag, so matching the name shape is what keeps this version-proof
#   3. downloads it to a temp file and extracts it fresh into
#      ~/.local/opt/strata (the usual home for user-level portable apps;
#      the old directory is replaced, so re-running = update)
#   4. locates the real binary (<extract>/bin/strata, with a one-level
#      fallback search in case a future tarball adds a top folder)
#   5. registers an idempotent managed block in each supported shell that
#      defines `strata-cli` for it:
#        bash → ~/.bashrc          (alias)
#        zsh  → ~/.zshrc           (alias)
#        fish → ~/.config/fish/conf.d/zsc-strata-cli.fish  (alias)
#
# Idempotent: safe to re-run — the block is replaced, not duplicated, and
# the install directory is re-extracted from the (possibly newer) release.
#
# Convention: one file per command. The function name is the file path
# relative to functions/ with the words joined by "_":
# functions/install/strata-cli.sh → install_strata_cli()
#
# Run modes:
#   standalone (from a checkout):
#       ./functions/install/strata-cli.sh [args...]
#   standalone (remote):
#       curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/install/strata-cli.sh | bash -s -- [args...]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc install strata-cli
#
# The body must work with plain bash only (remote mode has no start.sh).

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

# --- helpers for this command ---------------------------------------------------

# Replace (or add) the managed block of strata-cli in a file. Same pattern as
# the upsert in profile.sh — duplicated on purpose, because files under
# functions/ must stay independent (no cross-file dependencies, and the
# compiled file concatenates them all). Takes the marker pair:
#   $1 = target file, $2 = block text, $3 = start-marker prefix, $4 = end line
# The awk program deletes the old block (every line from the start-marker
# line through the end-marker line, both inclusive), then the fresh block is
# appended. Idempotent — re-running never duplicates the block.
_install_strata_cli_upsert_block() {
  local file="$1" block="$2" start="$3" end="$4" tmp
  mkdir -p -- "$(dirname -- "$file")" || return 1
  touch -- "$file" || return 1
  tmp="$(mktemp)" || return 1
  awk -v start_marker="$start" -v end_marker="$end" '
    index($0, start_marker) == 1 { skip = 1 }
    !skip { print }
    $0 == end_marker { skip = 0 }
  ' "$file" > "$tmp" || { rm -f -- "$tmp"; return 1; }
  { cat -- "$tmp"; printf '\n%s\n' "$block"; } > "$file" || { rm -f -- "$tmp"; return 1; }
  rm -f -- "$tmp"
}

# --- the function --------------------------------------------------------------
install_strata_cli() {
  if ! command -v curl >/dev/null 2>&1; then
    printf 'install_strata_cli: curl is required\n' >&2
    return 1
  fi
  if ! command -v tar >/dev/null 2>&1; then
    printf 'install_strata_cli: tar is required\n' >&2
    return 1
  fi

  # 1. fetch the latest release from the GitHub API — one request, structured
  #    JSON (the rate-limit-friendly way; unauthenticated limit is 60/h per
  #    IP, far more than an installer needs).
  local api_json tag
  if ! api_json="$(curl -fsSL --max-time 30 \
      -H 'Accept: application/vnd.github+json' \
      https://api.github.com/repos/Niko1221/Strata/releases/latest)"; then
    printf 'install_strata_cli: could not fetch the latest release from the GitHub API (network, rate limit, or the repo moved)\n' >&2
    return 1
  fi

  # 2. read the tag, then scan the "browser_download_url" values for the
  #    strata-control linux x86_64 tarball by NAME SHAPE (case glob — the
  #    version inside the file name is not known ahead of time and may
  #    differ from the release tag). Plain string walk over the JSON —
  #    no regex, no jq dependency. Pattern note: quotes are backslash-
  #    escaped, NOT single-quoted — quoting the whole pattern would turn
  #    a trailing * into a literal star (bash pattern rule).
  tag=""
  case "$api_json" in
    *\"tag_name\"* )
      tag="${api_json#*\"tag_name\"}" # everything after the key
      tag="${tag#*\"}"                # ...up to the opening quote of the value
      tag="${tag%%\"*}"               # ...the value itself (e.g. v0.2.31)
      ;;
  esac
  local asset_url="" rest
  rest="$api_json"
  while :; do
    case "$rest" in
      *\"browser_download_url\"* ) ;;
      * ) break ;;
    esac
    rest="${rest#*\"browser_download_url\"}" # skip the key
    rest="${rest#*\"}"                       # ...up to the opening quote of the value
    asset_url="${rest%%\"*}"                 # ...the URL itself, up to its closing quote
    case "${asset_url##*/}" in
      strata-control-*-linux-x86_64.tar.gz ) break ;;
    esac
    asset_url="" # not a match — keep scanning
  done
  if [ -z "$asset_url" ]; then
    printf 'install_strata_cli: no asset named strata-control-*-linux-x86_64.tar.gz in the latest release%s\n' "${tag:+ ($tag)}" >&2
    return 1
  fi
  local asset_name="${asset_url##*/}"
  printf 'install_strata_cli: latest release %s — asset %s\n' "$tag" "$asset_name"

  # 3. download to a temp file (large — generous timeout), then extract FRESH
  #    into the user-level portable-app directory.
  local tmp_file install_dir
  tmp_file="$(mktemp)" || {
    printf 'install_strata_cli: could not create a temporary file\n' >&2
    return 1
  }
  printf 'install_strata_cli: downloading %s\n' "$asset_url"
  # the control package is ~100 MB — generous timeout for slow connections
  if ! curl -fsSL --max-time 1800 -o "$tmp_file" "$asset_url"; then
    printf 'install_strata_cli: download failed\n' >&2
    rm -f -- "$tmp_file"
    return 1
  fi

  install_dir="$HOME/.local/opt/strata"
  # replace the old install so an update never leaves stale files behind
  # (the path is fixed and user-owned; rm -rf here is intentional and safe)
  rm -rf -- "$install_dir"
  if ! mkdir -p -- "$install_dir"; then
    printf 'install_strata_cli: could not create %s\n' "$install_dir" >&2
    rm -f -- "$tmp_file"
    return 1
  fi
  if ! tar -xzf "$tmp_file" -C "$install_dir"; then
    printf 'install_strata_cli: extraction of %s failed\n' "$asset_name" >&2
    rm -f -- "$tmp_file"
    return 1
  fi
  rm -f -- "$tmp_file"

  # 4. locate the real binary: <extract>/bin/strata, with a fallback search
  #    one level down in case a future tarball adds a top folder.
  local bin="$install_dir/bin/strata"
  if [ ! -f "$bin" ]; then
    bin="$(find "$install_dir" -maxdepth 3 -type f -path '*/bin/strata' 2>/dev/null | head -n 1)"
  fi
  if [ -z "$bin" ] || [ ! -f "$bin" ]; then
    printf 'install_strata_cli: no bin/strata found inside %s — archive layout may have changed\n' "$install_dir" >&2
    return 1
  fi
  chmod +x -- "$bin" 2>/dev/null || true

  # 5. register `strata-cli` in every supported shell (managed blocks,
  #    idempotent) and print the summary + the `source` commands for the
  #    CURRENT session (a child process cannot inject into the running shell).
  local start_marker="# >>> zsc strata-cli "
  local end_marker="# <<< zsc strata-cli <<<"
  local block="${start_marker}(managed by zsc — do not edit) >>>
# Added by zsc install strata-cli; makes \`strata-cli\` available.
alias strata-cli='%s'
${end_marker}"
  # printf %s with the binary path as an argument — the path lands inside
  # single quotes; it is a user-local path (~/.local/opt/...), so quoting
  # hazards are not a concern here.
  # shellcheck disable=SC2059  # the block is a format string by design
  block="$(printf "$block" "$bin")"

  local registered=() sources=() rc
  if command -v bash >/dev/null 2>&1; then
    rc="$HOME/.bashrc"
    if _install_strata_cli_upsert_block "$rc" "$block" "$start_marker" "$end_marker"; then
      registered+=("bash")
      sources+=("$rc")
    else
      printf 'install_strata_cli: could not write %s\n' "$rc" >&2
    fi
  fi
  if command -v zsh >/dev/null 2>&1; then
    rc="$HOME/.zshrc"
    if _install_strata_cli_upsert_block "$rc" "$block" "$start_marker" "$end_marker"; then
      registered+=("zsh")
      sources+=("$rc")
    else
      printf 'install_strata_cli: could not write %s\n' "$rc" >&2
    fi
  fi
  if command -v fish >/dev/null 2>&1; then
    rc="${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/zsc-strata-cli.fish"
    if _install_strata_cli_upsert_block "$rc" "$block" "$start_marker" "$end_marker"; then
      registered+=("fish")
      sources+=("$rc")
    else
      printf 'install_strata_cli: could not write %s\n' "$rc" >&2
    fi
  fi

  printf 'install_strata_cli: installed %s → %s\n' "$asset_name" "$bin"
  if [ "${#registered[@]}" -gt 0 ]; then
    printf 'install_strata_cli: strata-cli registered for %s\n' "$(IFS=', '; echo "${registered[*]}")"
    printf 'install_strata_cli: new shells pick it up automatically; for THIS session run:\n'
    for rc in "${sources[@]}"; do
      printf 'install_strata_cli:   source %s\n' "${rc/#"$HOME"/\~}"
    done
  else
    printf 'install_strata_cli: no supported shell (bash/zsh/fish) found — binary installed but no alias registered\n' >&2
  fi
  return 0
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("install strata-cli")
fi

# --- standalone entry -----------------------------------------------------------
# Run the function when this file is executed directly or piped into bash
# (curl | bash). Skipped when the file is sourced, and when it is compiled
# into zsc.sh (COMPILED=1 is set by the compile.sh header).
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  install_strata_cli "$@"
fi