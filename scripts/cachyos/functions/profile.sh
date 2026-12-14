#!/usr/bin/env bash
#
# profile.sh — named shell configuration profiles: create, install from the
# catalog, edit, list.
#
# A profile is a pair of files you own under ~/.config/zsc/profiles/:
#   <name>.sh    — bash/zsh syntax
#   <name>.fish  — fish syntax (fish needs its own: $argv instead of "$@",
#                  `function ... end` instead of `name() { ... }`)
# `zsc profile` registers them in every supported shell's config as
# idempotent managed blocks that source the matching file:
#   bash → ~/.bashrc
#   zsh  → ~/.zshrc
#   fish → ~/.config/fish/conf.d/zsc-profile-<name>.fish
#
# Verbs:
#   zsc profile create <name>   create a NEW profile from templates (empty,
#                               commented examples) and register it
#   zsc profile install <name>  download the catalog profile <name> from the
#                               zscripts server (scripts/cachyos/profiles/)
#                               and register it — this is how the shell
#                               helper commands are installed:
#                               zsc profile install updaters  (pacs/yays/parus)
#   zsc profile edit <name>     open the profile's files in $EDITOR
#   zsc profile list            list the local profiles (default verb)
#   zsc profile --help          show usage
#
# Existing profile files are NEVER overwritten (create/install keep them);
# use `zsc profile edit` to change one. Removing the managed block from the
# rc files deactivates a profile.
#
# No sudo is needed — every file touched belongs to the user.
#
# Run modes:
#   standalone (from a checkout):
#       ./profile.sh <verb> [name]
#   standalone (remote):
#       curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/profile.sh | bash -s -- <verb> [name]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc profile <verb> [name]
#
# The body must work with plain bash only (remote mode has no start.sh).

# --- load globals when standalone (no-op inside compiled zsc.sh) --------------
if [ -z "${LOADED:-}" ]; then
  _dir="$(dirname -- "${BASH_SOURCE[0]:-$0}")"
  # start.sh lives one level up (single-word command: functions/profile.sh)
  if [ -f "$_dir/../start.sh" ]; then
    # shellcheck source=/dev/null
    . "$_dir/../start.sh"
  fi
  unset _dir
fi

# --- helpers for this command ---------------------------------------------------

profile_usage() {
  cat <<EOF
profile — named shell configuration profiles (bash/zsh + fish)

Usage:
  zsc profile create <name>   create a new profile from templates + register it
  zsc profile install <name>  download a catalog profile from the server +
                              register it (e.g. "zsc profile install updaters"
                              for the pacs/yays/parus helpers)
  zsc profile edit <name>     open the profile files in \$EDITOR
  zsc profile list            list local profiles (default)
  zsc profile --help          show this help

A profile is a pair of files you own (fish needs its own syntax):
  ~/.config/zsc/profiles/<name>.sh     (bash/zsh)
  ~/.config/zsc/profiles/<name>.fish   (fish)

Every registered profile is sourced automatically by new shells; each keeps
its own managed block in ~/.bashrc, ~/.zshrc and
~/.config/fish/conf.d/zsc-profile-<name>.fish (do not edit those blocks by
hand — remove them to deactivate the profile). Existing profile files are
never overwritten — use edit.

Name rules: letters, digits, dot, dash, underscore; the first character must
be alphanumeric.

Catalog source (install verb): \$BASE_URL env → ~/.config/zsc/base_url →
https://sc.zoee.fun — the same resolution "zsc install zsc" uses.
EOF
}

# Validate a profile name: non-empty, every character in [A-Za-z0-9._-], and
# the first character alphanumeric (no dotfiles, no leading dash/underscore).
# Plain loops with case globs — no regex.
_zsc_profile_name_ok() {
  local name="$1" i ch
  if [ -z "$name" ]; then
    return 1
  fi
  case "${name:0:1}" in
    [a-zA-Z0-9]) ;;
    *) return 1 ;;
  esac
  for ((i = 0; i < ${#name}; i++)); do
    ch="${name:i:1}"
    case "$ch" in
      [a-zA-Z0-9._-]) ;;
      *) return 1 ;;
    esac
  done
  return 0
}

# Replace (or add) the managed block of ONE profile in a file. Same pattern as
# _zsc_upsert_block() in install/update.sh — duplicated on purpose, because
# files under functions/ must stay independent (no cross-file dependencies,
# and the compiled file concatenates them all). Adapted to take the marker
# pair, since each profile has its own markers:
#   $1 = target file, $2 = block text, $3 = start-marker prefix, $4 = end line
# The awk program deletes the old block (every line from the start-marker
# line through the end-marker line, both inclusive — a line starting with the
# start prefix switches "skip" on; lines are printed only while "skip" is
# off; a line EQUAL to the end marker switches it off after the print, so the
# end-marker line itself is deleted too), then the fresh block is appended.
# Idempotent — re-running never duplicates the block.
_zsc_profile_upsert_block() {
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

# Register the profile's files in every supported shell's config (managed
# blocks, idempotent) and print the summary + the `source` commands for the
# CURRENT session (the command is a child process — it cannot inject into the
# running shell). Used by both create and install.
_zsc_profile_register() {
  local name="$1"
  local cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/zsc/profiles"

  # The blocks are plain, self-contained source lines — no helpers, no
  # variables leaked into the user's rc. The escaped \$ stays literal in the
  # written blocks; ${name} is expanded here (already validated safe).
  local start_marker="# >>> zsc profile ${name} "
  local end_marker="# <<< zsc profile ${name} <<<"

  # bash/zsh block: resolve the profile dir at source time (bash understands
  # the ${VAR:-default} fallback, so XDG_CONFIG_HOME keeps working).
  local bash_block="${start_marker}(managed by zsc — do not edit) >>>
# Added by zsc profile ${name}; sources the profile below (if it exists).
[ -f \"\${XDG_CONFIG_HOME:-\$HOME/.config}/zsc/profiles/${name}.sh\" ] && . \"\${XDG_CONFIG_HOME:-\$HOME/.config}/zsc/profiles/${name}.sh\"
${end_marker}"

  # fish block: fish has NO inline default-value syntax, so the profile path
  # is baked in as an absolute path at registration time (cfg_dir is already
  # resolved above). trade-off accepted: moving XDG_CONFIG_HOME later means
  # re-running the register step (create/install again) to refresh it.
  local fish_block="${start_marker}(managed by zsc — do not edit) >>>
# Added by zsc profile ${name}; sources the profile below (if it exists).
# The path is fixed at registration time (fish cannot expand the
# XDG_CONFIG_HOME fallback inline) — re-run zsc profile after moving the
# config directory.
test -f \"${cfg_dir}/${name}.fish\"; and source \"${cfg_dir}/${name}.fish\"
${end_marker}"

  local installed=() sources=() rc
  if command -v bash >/dev/null 2>&1; then
    rc="$HOME/.bashrc"
    if _zsc_profile_upsert_block "$rc" "$bash_block" "$start_marker" "$end_marker"; then
      installed+=("bash")
      sources+=("$rc")
    else
      printf 'profile: could not write %s\n' "$rc" >&2
    fi
  fi
  if command -v zsh >/dev/null 2>&1; then
    rc="$HOME/.zshrc"
    if _zsc_profile_upsert_block "$rc" "$bash_block" "$start_marker" "$end_marker"; then
      installed+=("zsh")
      sources+=("$rc")
    else
      printf 'profile: could not write %s\n' "$rc" >&2
    fi
  fi
  if command -v fish >/dev/null 2>&1; then
    rc="${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/zsc-profile-${name}.fish"
    if _zsc_profile_upsert_block "$rc" "$fish_block" "$start_marker" "$end_marker"; then
      installed+=("fish")
      sources+=("$rc")
    else
      printf 'profile: could not write %s\n' "$rc" >&2
    fi
  fi

  if [ "${#installed[@]}" -gt 0 ]; then
    local joined="" i
    for i in "${!installed[@]}"; do
      joined="${joined:+$joined, }${installed[$i]} (${sources[$i]/#"$HOME"/\~})"
    done
    printf 'profile: %s registered for %s\n' "$name" "$joined"
    printf 'profile: new shells pick it up automatically; for THIS session run:\n'
    for i in "${!sources[@]}"; do
      printf 'profile:   source %s\n' "${sources[$i]/#"$HOME"/\~}"
    done
  else
    printf 'profile: no supported shell (bash/zsh/fish) found — nothing registered\n' >&2
  fi
}

# Resolve the catalog source base URL (install verb): $BASE_URL env →
# ~/.config/zsc/base_url (provenance recorded by "zsc install zsc") →
# default production. Prints the URL, or returns 1 on an invalid value.
# Plain case pattern check, no regex — the same rules install_zsc() uses.
_zsc_profile_source_base() {
  local cfg="${XDG_CONFIG_HOME:-$HOME/.config}/zsc/base_url"
  local base_url="${BASE_URL:-}"
  if [ -z "$base_url" ] && [ -f "$cfg" ]; then
    base_url="$(cat -- "$cfg" 2>/dev/null)"
  fi
  [ -n "$base_url" ] || base_url="https://sc.zoee.fun"
  base_url="${base_url%/}" # tolerate a trailing slash
  case "$base_url" in
    http://*|https://*) printf '%s' "$base_url" ;;
    *)
      printf 'profile: invalid base URL: %s (expected http://... or https://...)\n' "$base_url" >&2
      return 1
      ;;
  esac
}

# --- the function --------------------------------------------------------------
profile() {
  local cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/zsc/profiles"
  local verb="${1:-list}"

  case "$verb" in
    -h|--help)
      profile_usage
      return 0
      ;;

    list)
      if [ "$#" -gt 1 ]; then
        printf 'profile: list takes no arguments — see: zsc profile --help\n' >&2
        return 1
      fi
      local f found=0 base
      if [ -d "$cfg_dir" ]; then
        for f in "$cfg_dir"/*.sh; do
          [ -f "$f" ] || continue
          found=1
          base="${f##*/}"
          printf 'profile: %s\n' "${base%.sh}"
        done
      fi
      if [ "$found" -eq 0 ]; then
        printf 'profile: no profiles yet — create one with: zsc profile create <name>\n'
      fi
      return 0
      ;;

    create|install|edit)
      if [ "$#" -ne 2 ]; then
        printf 'profile: %s needs exactly one profile name — see: zsc profile --help\n' "$verb" >&2
        return 1
      fi
      ;;

    *)
      printf 'profile: unknown verb: %s — expected create, install, edit or list\n' "$verb" >&2
      printf 'profile:   (see: zsc profile --help)\n' >&2
      return 1
      ;;
  esac

  # 1. validate the name (every verb below operates on one profile)
  local name="$2"
  if ! _zsc_profile_name_ok "$name"; then
    printf 'profile: invalid profile name: %s\n' "$name" >&2
    printf 'profile: allowed characters: letters, digits, dot, dash, underscore;\n' >&2
    printf 'profile: the first character must be alphanumeric\n' >&2
    return 1
  fi

  if ! mkdir -p -- "$cfg_dir"; then
    printf 'profile: could not create %s\n' "$cfg_dir" >&2
    return 1
  fi
  local file="$cfg_dir/$name.sh"
  local file_fish="$cfg_dir/$name.fish"

  case "$verb" in
    # --- create: templates when new, never overwrite -------------------------
    create)
      # The examples are commented out on purpose: the catalog profile
      # "updaters" already defines pacs/yays/parus — don't define the same
      # names in two places.
      if [ -f "$file" ]; then
        printf 'profile: %s already exists — keeping it (zsc profile edit %s)\n' "$file" "$name"
      else
        cat > "$file" <<EOF
# ~/.config/zsc/profiles/$name.sh — zsc profile (bash/zsh; created by: zsc profile create $name)
#
# Sourced automatically by new bash/zsh shells (the source line is a managed
# block in ~/.bashrc / ~/.zshrc — do not edit that block by hand).
# Put your aliases, shell functions, exports and prompt tweaks below.
#
# Examples (uncomment and adapt):
#
#   alias ll='ls -alh'
#   export EDITOR=nvim
#
#   # function that forwards all arguments:
#   mycmd() { echo running: "\$@"; }
#
#   # NOTE: the pacs/yays/parus helpers come from the catalog profile:
#   #   zsc profile install updaters
#
# Changes apply to NEW shells; for the current session run:
#   source ~/.config/zsc/profiles/$name.sh
EOF
        if [ ! -f "$file" ]; then
          printf 'profile: could not write %s\n' "$file" >&2
          return 1
        fi
        printf 'profile: created %s\n' "$file"
      fi

      if [ -f "$file_fish" ]; then
        printf 'profile: %s already exists — keeping it (zsc profile edit %s)\n' "$file_fish" "$name"
      else
        cat > "$file_fish" <<EOF
# ~/.config/zsc/profiles/$name.fish — zsc profile (fish; created by: zsc profile create $name)
#
# Sourced automatically by fish through a managed block in
# ~/.config/fish/conf.d/zsc-profile-$name.fish — do not edit that block by
# hand. Put your aliases, functions and exports below.
#
# Fish syntax differs from bash: arguments are \$argv (not "\$@"), and
# functions use \`function ... end\`.
#
# Examples (uncomment and adapt):
#
#   alias ll 'ls -alh'
#   set -gx EDITOR nvim
#
#   # function that forwards all arguments:
#   function mycmd
#       echo running: \$argv
#   end
#
# Changes apply to NEW shells; for the current session run:
#   source ~/.config/fish/conf.d/zsc-profile-$name.fish
EOF
        if [ ! -f "$file_fish" ]; then
          printf 'profile: could not write %s\n' "$file_fish" >&2
          return 1
        fi
        printf 'profile: created %s\n' "$file_fish"
      fi

      _zsc_profile_register "$name"
      ;;

    # --- install: download the catalog profile, check, place, register --------
    install)
      local base_url tmp_sh tmp_fish
      base_url="$(_zsc_profile_source_base)" || return 1

      tmp_sh="$(mktemp)" || {
        printf 'profile: could not create a temporary file\n' >&2
        return 1
      }
      tmp_fish="$(mktemp)" || {
        rm -f -- "$tmp_sh"
        printf 'profile: could not create a temporary file\n' >&2
        return 1
      }

      printf 'profile: downloading catalog profile %s from %s\n' "$name" "$base_url"
      if ! curl -fsSL --max-time 60 -o "$tmp_sh" \
        "$base_url/scripts/cachyos/profiles/$name.sh"; then
        printf 'profile: download failed — is the profile published on %s?\n' "$base_url" >&2
        printf 'profile:   tried: %s/scripts/cachyos/profiles/%s.sh\n' "$base_url" "$name" >&2
        rm -f -- "$tmp_sh" "$tmp_fish"
        return 1
      fi
      if ! curl -fsSL --max-time 60 -o "$tmp_fish" \
        "$base_url/scripts/cachyos/profiles/$name.fish"; then
        printf 'profile: download failed — is the profile published on %s?\n' "$base_url" >&2
        printf 'profile:   tried: %s/scripts/cachyos/profiles/%s.fish\n' "$base_url" "$name" >&2
        rm -f -- "$tmp_sh" "$tmp_fish"
        return 1
      fi

      # Sanity-check BEFORE placing anything that gets SOURCED into shells:
      # bash syntax always; fish syntax when fish is installed (fish -n parses
      # the file without executing it).
      if ! bash -n "$tmp_sh"; then
        printf 'profile: %s.sh failed the bash syntax check — not installed\n' "$name" >&2
        rm -f -- "$tmp_sh" "$tmp_fish"
        return 1
      fi
      if command -v fish >/dev/null 2>&1 && ! fish -n "$tmp_fish"; then
        printf 'profile: %s.fish failed the fish syntax check — not installed\n' "$name" >&2
        rm -f -- "$tmp_sh" "$tmp_fish"
        return 1
      fi

      # Place the files (never overwrite — same keep rule as create).
      if [ -f "$file" ]; then
        printf 'profile: %s already exists — keeping it (zsc profile edit %s)\n' "$file" "$name"
        rm -f -- "$tmp_sh"
      else
        mv -- "$tmp_sh" "$file" || {
          rm -f -- "$tmp_sh" "$tmp_fish"
          printf 'profile: could not write %s\n' "$file" >&2
          return 1
        }
        printf 'profile: installed %s\n' "$file"
      fi
      if [ -f "$file_fish" ]; then
        printf 'profile: %s already exists — keeping it (zsc profile edit %s)\n' "$file_fish" "$name"
        rm -f -- "$tmp_fish"
      else
        mv -- "$tmp_fish" "$file_fish" || {
          rm -f -- "$tmp_sh" "$tmp_fish"
          printf 'profile: could not write %s\n' "$file_fish" >&2
          return 1
        }
        printf 'profile: installed %s\n' "$file_fish"
      fi

      _zsc_profile_register "$name"
      ;;

    # --- edit: open the profile files in $EDITOR ------------------------------
    edit)
      local opened=() e
      for e in "$file" "$file_fish"; do
        [ -f "$e" ] && opened+=("$e")
      done
      if [ "${#opened[@]}" -eq 0 ]; then
        printf 'profile: no profile %s — create it first: zsc profile create %s\n' "$name" "$name" >&2
        return 1
      fi

      local editor="${VISUAL:-${EDITOR:-}}"
      if [ -z "$editor" ]; then
        if command -v nano >/dev/null 2>&1; then
          editor='nano'
        elif command -v vi >/dev/null 2>&1; then
          editor='vi'
        else
          # Double quotes so \$EDITOR prints as the literal string $EDITOR
          # (a backslash-dollar inside single quotes would print the backslash).
          printf "profile: no editor found — set \$EDITOR (or install nano/vi)\n" >&2
          return 1
        fi
      fi

      "$editor" "${opened[@]}" || {
        printf 'profile: editor exited with an error\n' >&2
        return 1
      }
      printf 'profile: new shells pick up the changes; for THIS session run:\n'
      for e in "${opened[@]}"; do
        printf 'profile:   source %s\n' "${e/#"$HOME"/\~}"
      done
      ;;
  esac
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("profile")
fi

# --- standalone entry -----------------------------------------------------------
# Run the function when this file is executed directly or piped into bash
# (curl | bash). Skipped when the file is sourced, and when it is compiled
# into zsc.sh (COMPILED=1 is set by the compile.sh header).
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  profile "$@"
fi