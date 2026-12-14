#!/usr/bin/env bash
#
# main.sh — CLI entrypoint / dispatcher for zsc.
#
# compile.sh places this file's contents at the BOTTOM of zsc.sh, after
# start.sh and all files under functions/. Running `zsc install update`
# then finds install_update() (defined by functions/install/update.sh) and
# calls it with any remaining arguments.
#
# In development (not compiled) this file also sources the files under
# functions/ (recursively) by itself, so `./main.sh install update` works
# from a checkout.

# --- load globals + functions when not compiled --------------------------------
if [ -z "${LOADED:-}" ]; then
  _root="$(dirname -- "${BASH_SOURCE[0]:-$0}")"
  # shellcheck source=/dev/null
  [ -f "$_root/start.sh" ] && . "$_root/start.sh"

  if [ -z "${COMPILED:-}" ]; then
    # development mode: load every command script so the dispatcher can
    # find its functions. Sourcing keeps each file's standalone entry quiet.
    # Command files may live in subfolders (one folder per command group),
    # so collect them recursively, sorted by path for a deterministic order.
    while IFS= read -r _fn; do
      # shellcheck source=/dev/null
      . "$_fn"
    done < <(find "$_root/functions" -name '*.sh' -type f | sort)
    unset _fn
  fi
  unset _root
fi

# --- help -------------------------------------------------------------------------
usage() {
  cat <<EOF
${APP_NAME:-zsc} v${APP_VERSION:-?} — zscripts cachyos toolkit

Usage:
  ${APP_NAME:-zsc} <command> [args...]   run a command
  ${APP_NAME:-zsc} help                  show this help
  ${APP_NAME:-zsc} version               show version

Commands:
EOF
  if [ "${#COMMANDS[@]}" -gt 0 ]; then
    printf '  %s\n' "${COMMANDS[@]}"
  else
    echo "  (none registered)"
  fi
  cat <<EOF

A command's words come from its file path in functions/
("/" separates words — one folder per command group; "-" and spaces
also work inside a segment):
  functions/install/update.sh  →  zsc install update
EOF
}

# --- main entry ---------------------------------------------------------------------
main() {
  case "${1:-}" in
    ""|help|-h|--help)
      usage
      return 0
      ;;
    version|-v|--version)
      echo "${APP_NAME:-zsc} ${APP_VERSION:-unknown}"
      return 0
      ;;
  esac

  # Dispatch: try the LONGEST run of arguments that names a defined function,
  # so `zsc install update` prefers install_update() over install().
  # Everything after the matched words is passed to the function.
  local args=("$@") i name fn
  for (( i=${#args[@]}; i>=1; i-- )); do
    name="$(IFS=-; echo "${args[*]:0:i}")"
    fn="$(printf '%s' "$name" | tr ' -' '__')"
    if declare -F "$fn" >/dev/null 2>&1; then
      "$fn" "${args[@]:i}"
      return $?
    fi
  done

  error "unknown command: $*"
  usage >&2
  return 1
}

# Run when this file is the main script (./main.sh ... or the compiled
# zsc.sh), but not when it is sourced.
if [ -n "${COMPILED:-}" ] || [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
  main "$@"
fi