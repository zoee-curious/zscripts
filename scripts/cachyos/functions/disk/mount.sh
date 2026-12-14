#!/usr/bin/env bash
#
# disk/mount.sh — interactively mount a partition and register it in fstab.
#
# What it does:
#   1. lists every disk with its partitions indented underneath and a
#      MOUNTED status — YES = already mounted or registered in fstab,
#      NO = free to mount (the only selectable rows, by row number or
#      device name like nvme0n1p1 or /dev/nvme0n1p1)
#   2. asks which device to mount and where (default: /mnt/<label>)
#   3. builds the fstab line from a per-fstype template
#      (ntfs → ntfs3, exfat, btrfs, ext4; anything else → "defaults")
#      and shows it for confirmation
#   4. registers it in /etc/fstab — by UUID first (falling back to LABEL=,
#      then the device path) — never duplicated: an existing entry for the
#      same source or the same mount point is detected first, and `sudo
#      mount -a` runs right after
#   5. if `mount -a` fails, the fstab edit is rolled back from a backup taken
#      before the change, so a bad entry can never drop the system into
#      emergency mode on the next boot
#
# Run modes:
#   standalone (from a checkout):
#       ./functions/disk/mount.sh [args...]
#   standalone (remote):
#       curl -fsSL https://sc.zoee.fun/scripts/cachyos/functions/disk/mount.sh | bash -s -- [args...]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc disk mount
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

# --- helpers for this command ---------------------------------------------------

# fstab template per filesystem type (fields: <fstype> <options> <dump> <pass>).
_disk_mount_fstab_tail() {
  case "$1" in
    ntfs)  printf 'ntfs3 force,rw,dmask=0000,fmask=0000,exec 0 0' ;;
    exfat) printf 'exfat defaults,umask=0000 0 0' ;;
    btrfs) printf 'btrfs rw,noatime,compress=zstd:1,ssd,discard=async,space_cache=v2 0 0' ;;
    ext4)  printf 'ext4 defaults,noatime,commit=60,delalloc 0 2' ;;
    *)     printf '%s defaults 0 2' "$1" ;;
  esac
}

# Trim leading/trailing whitespace from $1 (hygiene for typed answers and
# lsblk/blkid output — some lsblk modes emit stray newlines/padding).
# Plain loops with a case glob — no sed/regex: walk past the leading
# whitespace, walk back over the trailing whitespace, keep everything in
# between (internal whitespace is preserved, same as the old sed). Input is
# expected to be a single line (a typed answer or one blkid value).
_disk_mount_trim() {
  local s="$1" i=0
  # skip leading whitespace
  while [ "$i" -lt "${#s}" ]; do
    case "${s:i:1}" in
      [[:space:]]) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  s="${s:i}"
  # cut trailing whitespace
  while [ "${#s}" -gt 0 ]; do
    case "${s: -1}" in
      [[:space:]]) s="${s:0:${#s} - 1}" ;;
      *) break ;;
    esac
  done
  printf '%s' "$s"
}

# fstab matching rules — ONLY valid lines count: a commented-out entry
# ("#UUID=…" or "# /mnt/x …") is never a duplicate and never marks a disk
# as registered.
# Print the first valid /etc/fstab line whose SOURCE field (field 1: UUID=…,
# LABEL=…, or a device path) equals $1.
_disk_mount_fstab_source() {
  awk -v src="$1" '!/^[[:space:]]*#/ && $1 == src { print; exit }' /etc/fstab 2>/dev/null
}
# Print the first valid /etc/fstab line mounted at $1 (field 2).
_disk_mount_fstab_mountpoint() {
  awk -v m="$1" '!/^[[:space:]]*#/ && $2 == m { print; exit }' /etc/fstab 2>/dev/null
}

# --- the function --------------------------------------------------------------
disk_mount() {
  if ! command -v lsblk >/dev/null 2>&1 || ! command -v blkid >/dev/null 2>&1 ||
     ! command -v findmnt >/dev/null 2>&1; then
    printf 'disk_mount: lsblk, blkid and findmnt (util-linux) are required\n' >&2
    return 1
  fi

  # Authenticate once, up front (.rules/FUNCTIONS.md "Sudo rules"). This is an
  # interactive wizard — the run can outlast the sudo timestamp, so the
  # keep-alive loop runs until the function returns (every exit path).
  sudo -v || {
    printf 'disk_mount: sudo authentication failed or was cancelled\n' >&2
    return 1
  }
  local _ka
  ( while sleep 50; do sudo -n true 2>/dev/null || exit; done ) &
  _ka=$!
  # Kill the loop AND its current `sleep` child (pkill -P), then reap it.
  # `|| true` keeps the trap status 0 — a bare `wait` on a killed job
  # returns 143, which aborts callers running under `set -e`.
  # shellcheck disable=SC2064
  trap "pkill -P $_ka 2>/dev/null; kill $_ka 2>/dev/null; wait $_ka 2>/dev/null || true" RETURN

  # 1. list every disk with its partitions indented underneath (the disk row
  #    carries the disk label, e.g. "SSD"). MOUNTED status per row:
  #      YES = already mounted or already registered in fstab (not selectable)
  #      NO  = free to mount — gets the row number; the only selectable rows
  #      "-" = nothing to mount here (no filesystem, swap, crypto, LVM)
  # NOTE: raw lsblk sorts by name (partitions BEFORE their parent disk), so
  # the parent is read from PKNAME and the table is printed disk-first.
  local d_names=() d_sizes=() d_fstypes=() d_labels=() d_states=()
  local p_names=() p_sizes=() p_fstypes=() p_labels=() p_states=() p_parents=()
  local c_name c_type c_parent c_dev c_fstype c_uuid c_state c_label
  while read -r c_name c_type c_parent; do
    case "$c_type" in
      disk) ;;
      part) ;;
      *) continue ;;
    esac
    c_dev="/dev/$c_name"
    c_fstype="$(_disk_mount_trim "$(lsblk -drno FSTYPE "$c_dev" 2>/dev/null)")"
    c_label="$(_disk_mount_trim "$(lsblk -drno LABEL "$c_dev" 2>/dev/null)")"
    c_state="-"
    case "$c_fstype" in
      ''|swap|crypto_LUKS|LVM2_member) ;;
      *)
        if findmnt -rn -S "$c_dev" >/dev/null 2>&1; then
          c_state="YES"
        else
          c_uuid="$(_disk_mount_trim "$(blkid -s UUID -o value "$c_dev" 2>/dev/null)")"
          # registered in fstab by UUID, LABEL, or device path? (valid lines
          # only — commented-out entries never count)
          if { [ -n "$c_uuid" ] && [ -n "$(_disk_mount_fstab_source "UUID=$c_uuid")" ]; } ||
             { [ -n "$c_label" ] && [ -n "$(_disk_mount_fstab_source "LABEL=$c_label")" ]; } ||
             [ -n "$(_disk_mount_fstab_source "$c_dev")" ]; then
            c_state="YES"
          else
            c_state="NO"
          fi
        fi
        ;;
    esac
    if [ "$c_type" = "disk" ]; then
      d_names+=("$c_name") d_sizes+=("$(lsblk -drno SIZE "$c_dev" 2>/dev/null)")
      d_fstypes+=("$c_fstype") d_labels+=("$c_label") d_states+=("$c_state")
    else
      p_names+=("$c_name") p_sizes+=("$(lsblk -drno SIZE "$c_dev" 2>/dev/null)")
      p_fstypes+=("$c_fstype") p_labels+=("$c_label") p_states+=("$c_state")
      p_parents+=("$c_parent")
    fi
  done < <(lsblk -rno NAME,TYPE,PKNAME)

  # print the table: disk row first, its partitions indented below; row
  # numbers (the selection input) are assigned here, in print order
  local candidates=() n=0 num i j found
  printf '%-3s %-14s %-8s %-7s %-8s %s\n' '#' DEVICE SIZE FSTYPE MOUNTED LABEL
  for i in "${!d_names[@]}"; do
    num="-"
    if [ "${d_states[$i]}" = "NO" ]; then
      n=$((n + 1)); num="$n"; candidates+=("/dev/${d_names[$i]}")
    fi
    printf '%-3s %-14s %-8s %-7s %-8s %s\n' \
      "$num" "${d_names[$i]}" "${d_sizes[$i]}" "${d_fstypes[$i]}" "${d_states[$i]}" "${d_labels[$i]}"
    for j in "${!p_names[@]}"; do
      [ "${p_parents[$j]}" = "${d_names[$i]}" ] || continue
      num="-"
      if [ "${p_states[$j]}" = "NO" ]; then
        n=$((n + 1)); num="$n"; candidates+=("/dev/${p_names[$j]}")
      fi
      printf '%-3s %-14s %-8s %-7s %-8s %s\n' \
        "$num" "    ${p_names[$j]}" "${p_sizes[$j]}" "${p_fstypes[$j]}" "${p_states[$j]}" "${p_labels[$j]}"
    done
  done
  # partitions whose parent disk was not listed (rare) — print at top level
  for j in "${!p_names[@]}"; do
    found=0
    for i in "${!d_names[@]}"; do
      if [ "${p_parents[$j]}" = "${d_names[$i]}" ]; then found=1; break; fi
    done
    [ "$found" -eq 1 ] && continue
    num="-"
    if [ "${p_states[$j]}" = "NO" ]; then
      n=$((n + 1)); num="$n"; candidates+=("/dev/${p_names[$j]}")
    fi
    printf '%-3s %-14s %-8s %-7s %-8s %s\n' \
      "$num" "${p_names[$j]}" "${p_sizes[$j]}" "${p_fstypes[$j]}" "${p_states[$j]}" "${p_labels[$j]}"
  done
  printf '\n'

  if [ "${#candidates[@]}" -eq 0 ]; then
    printf 'disk_mount: no unmounted partitions found (all are already mounted or registered)\n' >&2
    return 1
  fi

  # Every prompt below reads from /dev/tty, NOT stdin: under `curl | bash`
  # stdin carries the script text itself, so a plain `read` would consume
  # script bytes (or hit EOF) instead of the user's keyboard input.
  if [ ! -r /dev/tty ]; then
    printf 'disk_mount: no terminal available for input — run this interactively\n' >&2
    return 1
  fi

  # 2. pick the device (row number from the table, or a device name/path such
  #    as nvme0n1p1, /dev/nvme0n1p1, or /nvme0n1p1)
  local sel dev="" i
  read -r -p 'disk_mount: device to mount (# number or device name): ' sel < /dev/tty || return 1
  sel="$(_disk_mount_trim "$sel")"
  case "$sel" in
    ''|--help|-h)
      printf 'disk_mount: aborted\n' >&2
      return 1
      ;;
    *[!0-9]*)
      sel="${sel##*/}" # strip any leading path (/dev/... or /...)
      for i in "${!candidates[@]}"; do
        if [ "${candidates[$i]#/dev/}" = "$sel" ]; then
          dev="${candidates[$i]}"
          break
        fi
      done
      if [ -z "$dev" ]; then
        if [ -e "/dev/$sel" ]; then
          printf 'disk_mount: %s is not selectable (already mounted/registered, or no supported filesystem)\n' "$sel" >&2
        else
          printf 'disk_mount: no such device: %s\n' "$sel" >&2
        fi
        return 1
      fi
      ;;
    *)
      i=$((sel - 1))
      if [ "$i" -lt 0 ] || [ "$i" -ge "${#candidates[@]}" ]; then
        printf 'disk_mount: number out of range: %s\n' "$sel" >&2
        return 1
      fi
      dev="${candidates[$i]}"
      ;;
  esac

  local fstype uuid label
  fstype="$(_disk_mount_trim "$(lsblk -drno FSTYPE "$dev" 2>/dev/null)")"
  label="$(_disk_mount_trim "$(lsblk -drno LABEL "$dev" 2>/dev/null)")"
  uuid="$(_disk_mount_trim "$(blkid -s UUID -o value "$dev" 2>/dev/null)")"
  if [ -z "$uuid" ]; then
    # retry as root (some setups hide UUIDs from unprivileged blkid), then a
    # low-probe scan for unusual superblocks
    uuid="$(_disk_mount_trim "$(sudo blkid -s UUID -o value "$dev" 2>/dev/null)")"
    [ -n "$uuid" ] || uuid="$(_disk_mount_trim "$(blkid -p -s UUID -o value "$dev" 2>/dev/null)")"
  fi

  # 3. mount point (default: /mnt/<label or device name>)
  # Default slug: lowercase, and every character outside [a-z0-9._-] becomes
  # "-" — a character loop with a case glob instead of sed/regex, so the rule
  # reads directly and can be stepped through.
  local default_mnt slug i ch lowered
  lowered="$(printf '%s' "${label:-${dev#/dev/}}" | tr '[:upper:]' '[:lower:]')"
  slug=""
  for ((i = 0; i < ${#lowered}; i++)); do
    ch="${lowered:i:1}"
    case "$ch" in
      [a-z0-9._-]) slug+="$ch" ;;
      *) slug+="-" ;;
    esac
  done
  default_mnt="/mnt/$slug"
  local mnt
  read -r -p "disk_mount: mount point [$default_mnt]: " mnt < /dev/tty || return 1
  mnt="$(_disk_mount_trim "$mnt")"
  [ -n "$mnt" ] || mnt="$default_mnt"
  case "$mnt" in
    /*) ;;
    *)
      printf 'disk_mount: mount point must be an absolute path: %s\n' "$mnt" >&2
      return 1
      ;;
  esac
  mnt="${mnt%/}"
  [ -n "$mnt" ] || mnt="/"

  if command -v findmnt >/dev/null 2>&1 && findmnt -rn -M "$mnt" >/dev/null 2>&1; then
    printf 'disk_mount: %s is already a mount point — pick another one\n' "$mnt" >&2
    return 1
  fi

  # 4. choose the fstab source (UUID first — it survives device renumbering),
  #    then enforce the duplicate rules. ONLY valid lines count: a commented-
  #    out entry ("#UUID=…" or "# /mnt/x …") is never a duplicate.
  local src existing="" mp="" mp_src="" same_dev=0
  if [ -n "$uuid" ]; then
    src="UUID=$uuid"
  elif [ -n "$label" ]; then
    src="LABEL=$label"
    printf 'disk_mount: no UUID found on %s — using LABEL=%s instead (still robust; the device path is not)\n' "$dev" "$label" >&2
  else
    src="$dev"
    printf 'disk_mount: warning: no UUID or LABEL on %s — registering the device path (this breaks if disks are re-ordered)\n' "$dev" >&2
  fi

  # (a) is THIS source already in fstab?
  existing="$(_disk_mount_fstab_source "$src")"

  # (b) not by source — is the mount point taken by an entry for THIS disk
  #     under a different identifier (e.g. an older /dev/sdXN line)?
  if [ -z "$existing" ]; then
    mp="$(_disk_mount_fstab_mountpoint "$mnt")"
    if [ -n "$mp" ]; then
      mp_src="$(printf '%s' "$mp" | awk '{ print $1 }')"
      case "$mp_src" in
        "$dev"|"$src") same_dev=1 ;;
      esac
      if [ "$same_dev" -eq 0 ] && [ -n "$uuid" ] && [ "$mp_src" = "UUID=$uuid" ]; then
        same_dev=1
      fi
      if [ "$same_dev" -eq 0 ] && [ -n "$label" ] && [ "$mp_src" = "LABEL=$label" ]; then
        same_dev=1
      fi
      if [ "$same_dev" -eq 1 ]; then
        existing="$mp"
      else
        printf 'disk_mount: mount point %s is already used by another fstab entry:\n  %s\n' "$mnt" "$mp" >&2
        printf 'disk_mount: refusing to add a duplicate — pick a different mount point\n' >&2
        return 1
      fi
    fi
  fi

  if [ -n "$existing" ]; then
    case "$existing" in
      *" $mnt "*)
        printf 'disk_mount: %s already has an fstab entry:\n  %s\n' "$mnt" "$existing"
        printf 'disk_mount: will just (re)mount it\n'
        ;;
      *)
        printf 'disk_mount: %s is already registered for a different entry:\n  %s\n' "$src" "$existing" >&2
        printf 'disk_mount: refusing to add a duplicate — fix /etc/fstab first\n' >&2
        return 1
        ;;
    esac
  fi

  # 5. build the line from the fstype template and confirm
  local line tail
  [ -n "$fstype" ] || fstype="auto"
  tail="$(_disk_mount_fstab_tail "$fstype")"
  line="$src $mnt $tail"
  printf 'disk_mount: fstab line to add:\n  %s\n' "$line"
  local ans
  read -r -p 'disk_mount: register and mount? [y/N] (Enter = NO) ' ans < /dev/tty || return 1
  ans="$(_disk_mount_trim "$ans")"
  case "$ans" in
    y|Y|yes|YES) ;;
    *)
      printf 'disk_mount: aborted — nothing changed\n'
      return 0
      ;;
  esac

  # 6. register (backup first so a failed mount can be rolled back), mount,
  #    roll back on failure so a bad entry never reaches the next boot
  sudo mkdir -p -- "$mnt" || {
    printf 'disk_mount: could not create %s\n' "$mnt" >&2
    return 1
  }

  if [ -n "$existing" ]; then
    # already registered — nothing to write, nothing to roll back
    local err
    if err="$(sudo mount -a 2>&1)"; then
      printf 'disk_mount: done — %s is now mounted at %s (%s)\n' "$src" "$mnt" "$fstype"
      return 0
    fi
    printf 'disk_mount: mount -a failed:\n%s\n' "$err" >&2
    return 1
  fi

  local backup err err2
  backup="$(mktemp)" || {
    printf 'disk_mount: could not create a backup file\n' >&2
    return 1
  }
  if ! sudo cp -- /etc/fstab "$backup"; then
    printf 'disk_mount: could not back up /etc/fstab — aborting\n' >&2
    rm -f -- "$backup"
    return 1
  fi

  if ! printf '%s\n' "$line" | sudo tee -a /etc/fstab >/dev/null; then
    printf 'disk_mount: could not write to /etc/fstab — restoring backup\n' >&2
    sudo cp -- "$backup" /etc/fstab
    rm -f -- "$backup"
    return 1
  fi

  if err="$(sudo mount -a 2>&1)"; then
    rm -f -- "$backup"
    printf 'disk_mount: done — %s is now mounted at %s (%s)\n' "$src" "$mnt" "$fstype"
    return 0
  fi

  # mount failed — roll the fstab back to the pre-change state
  printf 'disk_mount: mount -a failed — rolling back the fstab entry:\n%s\n' "$err" >&2
  sudo cp -- "$backup" /etc/fstab
  # re-check: if this still fails, the problem predates our entry
  if ! err2="$(sudo mount -a 2>&1)"; then
    printf 'disk_mount: note: mount -a still fails after rollback — /etc/fstab has a pre-existing problem:\n%s\n' "$err2" >&2
  fi
  rm -f -- "$backup"
  return 1
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("disk mount")
fi

# --- standalone entry -----------------------------------------------------------
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  disk_mount "$@"
fi