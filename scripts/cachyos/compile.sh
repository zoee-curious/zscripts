#!/usr/bin/env bash
#
# compile.sh — build zsc.sh from start.sh + functions/*.sh + main.sh.
#
# Usage:
#   ./compile.sh
#
# Output order inside zsc.sh:
#   1. header (shebang + COMPILED=1, which silences standalone entries)
#   2. start.sh        — global variables and shared helpers
#   3. functions/**    — one section per command script, collected
#                        recursively (one folder per command group), sorted
#                        by path
#   4. main.sh         — dispatcher / CLI entrypoint, at the bottom
#
# After compiling:  ./zsc.sh install update   (or copy/symlink it as `zsc`)

set -euo pipefail

_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
_out="$_root/zsc.sh"

{
  printf '%s\n' '#!/usr/bin/env bash'
  printf '%s\n' '#'
  printf '%s\n' '# zsc.sh — COMPILED FILE. Do not edit.'
  printf '%s\n' '# Edit start.sh, functions/*.sh and main.sh, then re-run ./compile.sh.'
  printf '%s\n' "COMPILED=1"
  printf '%s\n' ''

  printf '%s\n' '# =================                                     #'
  printf '%s\n' '# start.sh                                              #'
  printf '%s\n' '# =================                                     #'
  cat "$_root/start.sh"
  printf '%s\n' ''

  # Collect command scripts recursively — functions/ holds one folder per
  # command group (install/, disk/, ...) plus single-word commands at the
  # root. `find | sort` gives a deterministic path order; the files are
  # independent, so the order itself never matters.
  while IFS= read -r _f; do
    printf '\n# =================                                     #\n'
    printf '# functions/%s\n' "${_f#"$_root"/functions/}"
    printf '# =================                                     #\n'
    cat "$_f"
  done < <(find "$_root/functions" -name '*.sh' -type f | sort)

  printf '\n# =================                                     #\n'
  printf '# main.sh                                             #\n'
  printf '# =================                                     #\n'
  cat "$_root/main.sh"
} > "$_out"

chmod +x "$_out"
printf 'compiled: %s\n' "$_out"