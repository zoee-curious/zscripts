#!/usr/bin/env bash
#
# install/strata-app.sh — install the Strata DESKTOP APP (the AppImage, i.e.
# the full Strata application) for the current user, always from the LATEST
# release, regardless of its version.
#
# What it does (no sudo — every file belongs to the user):
#   1. fetches the latest release of Niko1221/Strata from the GitHub API
#      (api.github.com/.../releases/latest — one request, structured JSON,
#      the rate-limit-friendly way; works for ANY future version)
#   2. reads the release tag, strips a leading "v", and matches the asset
#      whose file name is EXACTLY  Strata-<version>-linux-x86_64.AppImage
#      (plain string equality — the AppImage name embeds the release
#      version, so matching the version keeps the pick exact forever;
#      the .AppImage.sig sibling can never match by equality)
#   3. downloads it to a temp file in PARALLEL RANGES (~300 MB — many ISPs
#      shape each TCP flow toward GitHub's release CDN individually, so N
#      parallel flows are ~N times faster; a VPN works around the same
#      shaping from the outside), assembles and verifies the parts
#      byte-for-byte against the server's Content-Length; removes any older
#      Strata-*-linux-x86_64.AppImage from the target directory, then moves
#      the new one in and makes it executable
#   4. registers idempotent managed alias blocks in each supported shell:
#        strata-run = <dir>/<AppImage>
#        strata-web = <dir>/<AppImage> --browser
#      bash → ~/.bashrc, zsh → ~/.zshrc,
#      fish → ~/.config/fish/conf.d/zsc-strata-app.fish
#   5. warns (non-fatal) when FUSE is unavailable — AppImages need it to run
#
# Target directory: ~/.local/bin — the XDG user bin directory, the standard
# place for user-level executables. Re-running replaces the old AppImage
# (only the newest Strata-*-linux-x86_64.AppImage is ever kept there).
#
# Idempotent: safe to re-run — the blocks are replaced, not duplicated, and
# the AppImage directory is pruned to the freshly downloaded file.
#
# Prefer a proxy/VPN route instead? curl honours the standard proxy env vars
# automatically — run with `https_proxy=... zsc install strata-app` (or a
# system VPN) and the download takes that route; nothing in the script needs
# to change.
#
# Or set RELAY_URL to a zscripts server base URL — e.g.
# `RELAY_URL=https://example.com zsc install strata-app` — and the download
# goes through that server's /relay/strata-app route (Cloudflare's network,
# which ISPs do not shape); a failed relay download falls back to direct.
#
# Convention: one file per command. The function name is the file path
# relative to functions/ with the words joined by "_":
# functions/install/strata-app.sh → install_strata_app()
#
# Run modes:
#   standalone (from a checkout):
#       ./functions/install/strata-app.sh [args...]
#   standalone (remote):
#       curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/install/strata-app.sh | bash -s -- [args...]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc install strata-app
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

# Replace (or add) the managed block of strata-app in a file. Same pattern as
# the upsert in profile.sh / strata-cli.sh — duplicated on purpose, because
# files under functions/ must stay independent (no cross-file dependencies,
# and the compiled file concatenates them all). Takes the marker pair:
#   $1 = target file, $2 = block text, $3 = start-marker prefix, $4 = end line
# The awk program deletes the old block (every line from the start-marker
# line through the end-marker line, both inclusive), then the fresh block is
# appended. Idempotent — re-running never duplicates the block.
_install_strata_app_upsert_block() {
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

# Plain single-stream download — the fallback path of the helper below (used
# when the size/range information is unavailable). The timeout is generous:
# the AppImage is ~300 MB and slow connections are exactly what this command
# exists for.
_install_strata_app_download_single() {
  curl -fsSL --max-time 3600 -o "$2" "$1"
}

# Download $1 (URL) into $2 (file): PARALLEL RANGES when the server supports
# them, otherwise a plain single stream. Why parallel: many ISPs shape each
# TCP flow toward a destination individually (which is also why a VPN — a
# different route, encrypted — gets around it); N parallel flows each get
# their own share, so the total is roughly N times faster. Measured on this
# machine: 4 flows at ~100 KB/s each vs ~100 KB/s for one flow. The assembled
# file is verified byte-for-byte against the Content-Length the server
# advertises. Chunk size and concurrency are fixed constants.
_install_strata_app_download() {
  local url="$1" out="$2"
  local chunk_size=16000000 par=4

  # 1. total size: walk the response headers for content-length and keep the
  #    LAST valid value (redirects may carry one too; the final response's is
  #    the one we want). Headers are lower-cased first so the match is
  #    case-insensitive without regex.
  local headers rest total="" v
  headers="$(curl -sIL --max-time 30 "$url")" || headers=""
  headers="${headers,,}"
  rest="$headers"
  while :; do
    case "$rest" in
      *content-length:* ) ;;
      * ) break ;;
    esac
    rest="${rest#*content-length:}"
    v="${rest%%$'\r'*}"   # up to CR (HTTP/1.1 line ending)
    v="${v%%$'\n'*}"      # ...or up to LF
    v="${v// /}"          # drop spaces
    case "$v" in
      '' | *[!0-9]* ) ;;  # not a plain number — ignore, keep scanning
      * ) total="$v" ;;
    esac
  done
  if [ -z "$total" ] || [ "$total" -le 0 ]; then
    _install_strata_app_download_single "$url" "$out" && return 0
    return 1
  fi

  # 2. does the server honour Range requests? (1-byte probe; 206 = yes)
  local code
  code="$(curl -sL --max-time 30 -r 0-0 -o /dev/null -w '%{http_code}' "$url")"
  if [ "$code" != "206" ]; then
    _install_strata_app_download_single "$url" "$out" && return 0
    return 1
  fi

  # 3. download in batches of `par` parallel flows; each chunk retries up to
  #    3 times until its part file is exactly the expected size.
  local parts_dir n_parts i
  parts_dir="$(mktemp -d)" || {
    _install_strata_app_download_single "$url" "$out" && return 0
    return 1
  }
  n_parts=$(( (total + chunk_size - 1) / chunk_size ))
  i=0
  while [ "$i" -lt "$n_parts" ]; do
    local pids=() j s e f
    for ((j = 0; j < par && i < n_parts; j++, i++)); do
      s=$(( i * chunk_size ))
      e=$(( s + chunk_size - 1 ))
      [ "$e" -ge "$total" ] && e=$(( total - 1 ))
      f="$parts_dir/part.$(printf '%05d' "$i")"
      (
        attempt=0
        while [ "$attempt" -lt 3 ]; do
          attempt=$(( attempt + 1 ))
          curl -sL --max-time 1800 -r "${s}-${e}" -o "$f" "$url"
          sz="$(wc -c < "$f" 2>/dev/null)"
          [ "${sz:-0}" -eq $(( e - s + 1 )) ] && exit 0
          sleep 2
        done
        exit 1
      ) &
      pids+=("$!")
    done
    for j in "${pids[@]}"; do
      if ! wait "$j"; then
        rm -rf -- "$parts_dir"
        printf 'install_strata_app: a download chunk failed after retries\n' >&2
        return 1
      fi
    done
  done

  # 4. assemble the parts in order and verify the total size byte-for-byte.
  : > "$out" || { rm -rf -- "$parts_dir"; return 1; }
  i=0
  while [ "$i" -lt "$n_parts" ]; do
    if ! cat -- "$parts_dir/part.$(printf '%05d' "$i")" >> "$out"; then
      rm -rf -- "$parts_dir"
      return 1
    fi
    i=$(( i + 1 ))
  done
  rm -rf -- "$parts_dir"
  local final_sz
  final_sz="$(wc -c < "$out")"
  if [ "$final_sz" -ne "$total" ]; then
    rm -f -- "$out"
    printf 'install_strata_app: assembled size mismatch (%s != %s)\n' "$final_sz" "$total" >&2
    return 1
  fi
  return 0
}

# --- the function --------------------------------------------------------------
install_strata_app() {
  if ! command -v curl >/dev/null 2>&1; then
    printf 'install_strata_app: curl is required\n' >&2
    return 1
  fi

  # 1. fetch the latest release from the GitHub API — one request, structured
  #    JSON (the rate-limit-friendly way; unauthenticated limit is 60/h per
  #    IP, far more than an installer needs).
  local api_json tag
  if ! api_json="$(curl -fsSL --max-time 30 \
      -H 'Accept: application/vnd.github+json' \
      https://api.github.com/repos/Niko1221/Strata/releases/latest)"; then
    printf 'install_strata_app: could not fetch the latest release from the GitHub API (network, rate limit, or the repo moved)\n' >&2
    return 1
  fi

  # 2. read the tag (everything between the quotes after "tag_name"), strip a
  #    leading "v" if present, then scan the "browser_download_url" values
  #    for the EXACT file name Strata-<version>-linux-x86_64.AppImage.
  #    Plain string equality — no regex, no jq. Pattern note: quotes are
  #    backslash-escaped, NOT single-quoted — quoting the whole pattern would
  #    turn a trailing * into a literal star (bash pattern rule).
  tag=""
  case "$api_json" in
    *\"tag_name\"* )
      tag="${api_json#*\"tag_name\"}" # everything after the key
      tag="${tag#*\"}"                # ...up to the opening quote of the value
      tag="${tag%%\"*}"               # ...the value itself (e.g. v0.2.31)
      ;;
  esac
  if [ -z "$tag" ]; then
    printf 'install_strata_app: could not read the release tag from the API response\n' >&2
    return 1
  fi
  local version="${tag#v}" # v0.2.31 → 0.2.31 (tags without a v stay as-is)
  local expected_name="Strata-${version}-linux-x86_64.AppImage"

  local asset_url="" rest name
  rest="$api_json"
  while :; do
    case "$rest" in
      *\"browser_download_url\"* ) ;;
      * ) break ;;
    esac
    rest="${rest#*\"browser_download_url\"}" # skip the key
    rest="${rest#*\"}"                       # ...up to the opening quote of the value
    asset_url="${rest%%\"*}"                 # ...the URL itself, up to its closing quote
    name="${asset_url##*/}"
    if [ "$name" = "$expected_name" ]; then
      break
    fi
    asset_url="" # not a match — keep scanning
  done
  if [ -z "$asset_url" ]; then
    printf 'install_strata_app: no asset named %s in release %s\n' "$expected_name" "$tag" >&2
    return 1
  fi
  printf 'install_strata_app: latest release %s — asset %s\n' "$tag" "$expected_name"

  # 3. download to a temp file (parallel ranges; see the helper for why).
  #    RELAY_URL (optional): base URL of a zscripts server. When set, the
  #    download goes through its /relay/strata-app route — Cloudflare's
  #    network, which ISPs do not shape — instead of straight to GitHub.
  #    A failed relay download falls back to the direct GitHub URL.
  local download_url="$asset_url"
  if [ -n "${RELAY_URL:-}" ]; then
    download_url="${RELAY_URL%/}/relay/strata-app/$expected_name"
    printf 'install_strata_app: relay mode — %s\n' "$download_url"
  fi
  local tmp_file install_dir
  tmp_file="$(mktemp)" || {
    printf 'install_strata_app: could not create a temporary file\n' >&2
    return 1
  }
  printf 'install_strata_app: downloading %s (parallel ranges)\n' "$download_url"
  local ok=0
  if _install_strata_app_download "$download_url" "$tmp_file"; then
    ok=1
  elif [ "$download_url" != "$asset_url" ]; then
    printf 'install_strata_app: relay download failed — falling back to direct GitHub download\n' >&2
    if _install_strata_app_download "$asset_url" "$tmp_file"; then ok=1; fi
  fi
  if [ "$ok" -ne 1 ]; then
    printf 'install_strata_app: download failed\n' >&2
    rm -f -- "$tmp_file"
    return 1
  fi
  if [ ! -s "$tmp_file" ]; then
    printf 'install_strata_app: downloaded file is empty\n' >&2
    rm -f -- "$tmp_file"
    return 1
  fi

  install_dir="$HOME/.local/bin"
  if ! mkdir -p -- "$install_dir"; then
    printf 'install_strata_app: could not create %s\n' "$install_dir" >&2
    rm -f -- "$tmp_file"
    return 1
  fi
  # remove older Strata AppImages so only the newest one remains
  # (the glob expands to the literal pattern when nothing matches — the
  # -f test skips that case)
  local old
  for old in "$install_dir"/Strata-*-linux-x86_64.AppImage; do
    [ -f "$old" ] && rm -f -- "$old"
  done
  if ! mv -- "$tmp_file" "$install_dir/$expected_name"; then
    printf 'install_strata_app: could not move the file into %s\n' "$install_dir" >&2
    rm -f -- "$tmp_file"
    return 1
  fi
  chmod +x -- "$install_dir/$expected_name" 2>/dev/null || true
  local app_path="$install_dir/$expected_name"

  # 5. warn (non-fatal) when FUSE is missing — AppImages need it to run.
  if [ ! -e /dev/fuse ]; then
    printf 'install_strata_app: WARNING — /dev/fuse not found; AppImages need FUSE to run (e.g. install fuse2), or run with --appimage-extract-and-run\n' >&2
  fi

  # 4. register `strata-run` and `strata-web` in every supported shell
  #    (managed blocks, idempotent) and print the summary + the `source`
  #    commands for the CURRENT session (a child process cannot inject into
  #    the running shell).
  local start_marker="# >>> zsc strata-app "
  local end_marker="# <<< zsc strata-app <<<"
  local block="${start_marker}(managed by zsc — do not edit) >>>
# Added by zsc install strata-app; makes \`strata-run\` and \`strata-web\` available.
alias strata-run='%s'
alias strata-web='%s --browser'
${end_marker}"
  # two %s: the AppImage path, twice (plain + --browser variant). The path
  # is a user-local path (~/.local/bin/...), so quoting hazards are not a
  # concern here.
  # shellcheck disable=SC2059  # the block is a format string by design
  block="$(printf "$block" "$app_path" "$app_path")"

  local registered=() sources=() rc
  if command -v bash >/dev/null 2>&1; then
    rc="$HOME/.bashrc"
    if _install_strata_app_upsert_block "$rc" "$block" "$start_marker" "$end_marker"; then
      registered+=("bash")
      sources+=("$rc")
    else
      printf 'install_strata_app: could not write %s\n' "$rc" >&2
    fi
  fi
  if command -v zsh >/dev/null 2>&1; then
    rc="$HOME/.zshrc"
    if _install_strata_app_upsert_block "$rc" "$block" "$start_marker" "$end_marker"; then
      registered+=("zsh")
      sources+=("$rc")
    else
      printf 'install_strata_app: could not write %s\n' "$rc" >&2
    fi
  fi
  if command -v fish >/dev/null 2>&1; then
    rc="${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/zsc-strata-app.fish"
    if _install_strata_app_upsert_block "$rc" "$block" "$start_marker" "$end_marker"; then
      registered+=("fish")
      sources+=("$rc")
    else
      printf 'install_strata_app: could not write %s\n' "$rc" >&2
    fi
  fi

  printf 'install_strata_app: installed %s → %s\n' "$expected_name" "$app_path"
  if [ "${#registered[@]}" -gt 0 ]; then
    printf 'install_strata_app: strata-run / strata-web registered for %s\n' "$(IFS=', '; echo "${registered[*]}")"
    printf 'install_strata_app: new shells pick them up automatically; for THIS session run:\n'
    for rc in "${sources[@]}"; do
      printf 'install_strata_app:   source %s\n' "${rc/#"$HOME"/\~}"
    done
  else
    printf 'install_strata_app: no supported shell (bash/zsh/fish) found — AppImage installed but no aliases registered\n' >&2
  fi
  return 0
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("install strata-app")
fi

# --- standalone entry -----------------------------------------------------------
# Run the function when this file is executed directly or piped into bash
# (curl | bash). Skipped when the file is sourced, and when it is compiled
# into zsc.sh (COMPILED=1 is set by the compile.sh header).
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  install_strata_app "$@"
fi