#!/usr/bin/env bash
#
# install/qemu.sh — set up QEMU/KVM virtualization from scratch on CachyOS/Arch.
#
# What it does (asks for the sudo password once, up front; the timestamp is
# kept alive for the whole run — see .rules/FUNCTIONS.md "Sudo rules"):
#   1. checks CPU virtualization support (vmx/svm) and warns (not fails) when
#      it is missing — e.g. disabled in BIOS or inside a VM without nesting
#   2. sudo pacman -Syu --needed --noconfirm with the full stack:
#        qemu-full      — QEMU emulators incl. the KVM accelerator
#        virt-manager   — GUI for managing VMs
#        virt-install   — CLI VM creation
#        edk2-ovmf      — UEFI firmware (required by Windows 11 guests)
#        swtpm          — TPM 2.0 emulator (required by Windows 11 guests)
#        dnsmasq        — DHCP/TFTP for libvirt's default NAT network
#        dmidecode      — DMI info support for libvirt
#   3. loads the KVM kernel module (kvm_intel / kvm_amd) if not loaded
#   4. enables + starts the libvirt daemon (monolithic libvirtd.service, or
#      the modular daemons on newer Arch libvirt)
#   5. makes guest internet work through the NAT: ensures kernel IPv4
#      forwarding is on (persisted via /etc/sysctl.d when it was off), and
#      when ufw is the active firewall allows virbr0 (in/out + route rules)
#      and reloads it — ufw's default FORWARD policy is DROP, which otherwise
#      silently blocks guest internet (ArchWiki Libvirt § "UFW firewall
#      blocking Libvirt"). The firewall verdict is always printed (ufw
#      active / installed-but-inactive / absent, firewalld, none), so a
#      "guest has no internet" diagnosis is visible in the command output.
#   6. ensures the default NAT network exists, starts it, and autostarts it
#   7. adds the invoking user to the `libvirt` group (password-less access
#      to the daemon socket; polkit wheel-auth is the alternative)
#   8. prints a verification summary and next-step hints
#
# Idempotent: safe to re-run (pacman --needed, enable --now, guarded group
# add; ufw rule adds are no-ops when already present). If guests still lack
# internet after firewall changes, the manual fallback is restarting the
# default network: sudo virsh net-destroy default && sudo virsh net-start default.
#
# Convention: one file per command. The function name is the file path
# relative to functions/ with the words joined by "_":  functions/install/qemu.sh → install_qemu()
#
# Run modes:
#   standalone (from a checkout):
#       ./functions/install/qemu.sh [args...]
#   standalone (remote):
#       curl -fsSL https://<DOMAIN>/scripts/cachyos/functions/install/qemu.sh | bash -s -- [args...]
#   compiled (after ./compile.sh produced zsc.sh):
#       zsc install qemu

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
install_qemu() {
  if ! command -v pacman >/dev/null 2>&1; then
    printf 'install_qemu: pacman not found — this command is for CachyOS/Arch Linux\n' >&2
    return 1
  fi
  if ! command -v systemctl >/dev/null 2>&1; then
    printf 'install_qemu: systemctl not found — this command needs systemd\n' >&2
    return 1
  fi

  # 0. CPU virtualization support: warn, don't fail — QEMU still runs via TCG
  #    emulation (slow), and inside VMs without nested virtualization the
  #    flags are missing but the setup is still valid. Two fixed-string
  #    patterns (-e vmx -e svm), no regex.
  local has_virt=0
  if grep -q -e vmx -e svm /proc/cpuinfo 2>/dev/null; then
    has_virt=1
  fi
  if [ "$has_virt" -eq 0 ]; then
    printf 'install_qemu: WARNING: no CPU virtualization flags (vmx/svm) in /proc/cpuinfo\n' >&2
    printf 'install_qemu:   KVM will NOT work until this is fixed — enable VT-x/AMD-V in the BIOS,\n' >&2
    printf 'install_qemu:   or enable nested virtualization if this is a VM. Continuing anyway (TCG emulation).\n' >&2
  fi

  # Authenticate once, up front (.rules/FUNCTIONS.md "Sudo rules"): a full
  # -Syu + hypervisor stack install can easily outlast the sudo timestamp.
  sudo -v || {
    printf 'install_qemu: sudo authentication failed or was cancelled\n' >&2
    return 1
  }
  local _ka
  ( while sleep 50; do sudo -n true 2>/dev/null || exit; done ) &
  _ka=$!
  # Kill the loop AND its current `sleep` child (pkill -P), then reap it.
  # `|| true` keeps the trap status 0 — a bare `wait` on a killed job
  # returns 143, which aborts callers running under `set -e`.
  # Double quotes are deliberate: $_ka is expanded when the trap is set.
  # shellcheck disable=SC2064
  trap "pkill -P $_ka 2>/dev/null; kill $_ka 2>/dev/null; wait $_ka 2>/dev/null || true" RETURN

  # 1. system update + the full virtualization stack (--needed: idempotent)
  #    Single quotes are deliberate — one argument list, pacman parses it.
  # shellcheck disable=SC2086
  if ! sudo pacman -Syu --needed --noconfirm \
      qemu-full virt-manager virt-install edk2-ovmf swtpm dnsmasq dmidecode; then
    printf 'install_qemu: pacman install/update failed\n' >&2
    return 1
  fi

  # 2. load the KVM kernel module if it is not loaded yet (usually automatic;
  #    failures are non-fatal — the module loads on first use when supported).
  #    `lsmod` lists loaded modules in its first column; look for any module
  #    name starting with "kvm" (kvm, kvm_intel, kvm_amd) using a plain glob
  #    prefix match — no regex.
  local kvm_loaded=0 _module
  while read -r _module _; do
    case "$_module" in
      kvm*) kvm_loaded=1 ;;
    esac
  done < <(lsmod 2>/dev/null)
  if [ "$kvm_loaded" -eq 0 ]; then
    sudo modprobe kvm_intel 2>/dev/null ||
      sudo modprobe kvm_amd 2>/dev/null ||
      printf 'install_qemu: WARNING: could not load the kvm kernel module (see the CPU warning above?)\n' >&2
  fi

  # 3. libvirt daemon: newer Arch libvirt ships modular daemons (virtqemud
  #    & friends) instead of the monolithic libvirtd.service — enable whichever
  #    set actually exists on this system.
  # `_zsc_unit_exists` answers "is this unit listed by systemctl?" by comparing
  # the FIRST COLUMN of `systemctl list-unit-files` exactly ($1 == unit in
  # awk) — plain string equality, no regex (the old version built a dynamic
  # pattern with escaped dots, which is both regex and harder to read).
  _zsc_unit_exists() {
    systemctl list-unit-files 2>/dev/null |
      awk -v unit="$1" '$1 == unit { found = 1 } END { exit !found }'
  }
  local units=()
  if _zsc_unit_exists libvirtd.service; then
    units=(libvirtd.service)
  else
    units=(virtinterfecd.service virtnetworkd.service virtnodedevd.service virtstoraged.service virtqemud.service)
  fi
  local u started=0
  for u in "${units[@]}"; do
    if _zsc_unit_exists "$u"; then
      if sudo systemctl enable --now "$u"; then
        started=1
      else
        printf 'install_qemu: WARNING: could not enable+start %s\n' "$u" >&2
      fi
    fi
  done
  if [ "$started" -eq 0 ]; then
    printf 'install_qemu: WARNING: no libvirt daemon unit found/started — virt-manager/virsh may not connect\n' >&2
  fi

  # 4. guest-internet plumbing (NAT): libvirt's default network routes guest
  #    packets through the host, which needs two things ensured here
  #    (ArchWiki Libvirt § "UFW firewall blocking Libvirt"):
  #      a) kernel IPv4 forwarding — without net.ipv4.ip_forward=1 the host
  #         never forwards guest packets (turn it on + persist when off);
  #      b) ufw — its default FORWARD policy is DROP, which silently kills
  #         guest internet unless virbr0 gets explicit allow/route rules.
  #    firewalld needs no action (libvirt manages its own zone); with no
  #    firewall active there is nothing to allow. virbr0 is the bridge of the
  #    default network ensured in the next step.
  if [ "$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null)" != "1" ]; then
    if printf 'net.ipv4.ip_forward = 1\n' |
        sudo tee /etc/sysctl.d/99-qemu-ip-forward.conf >/dev/null &&
        sudo sysctl -w net.ipv4.ip_forward=1 >/dev/null; then
      printf 'install_qemu: enabled IPv4 forwarding (persisted: /etc/sysctl.d/99-qemu-ip-forward.conf)\n'
    else
      printf 'install_qemu: WARNING: could not enable IPv4 forwarding — NAT guests may have no internet\n' >&2
    fi
  else
    printf 'install_qemu: IPv4 forwarding already enabled\n'
  fi
  # Always report the firewall verdict — a host firewall is the usual culprit
  # when NAT guests have L2 connectivity but no internet. The "is ufw on?"
  # check matches the first line of `ufw status` as a plain prefix ("Status:
  # active") with a case glob — no regex.
  if command -v ufw >/dev/null 2>&1; then
    local ufw_first_line
    ufw_first_line="$(sudo ufw status 2>/dev/null | head -n 1)"
    case "$ufw_first_line" in
      "Status: active"*)
        # Re-adding an existing rule is a no-op ("Skipping adding existing rule").
        if sudo ufw allow in on virbr0 &&
            sudo ufw allow out on virbr0 &&
            sudo ufw route allow in on virbr0 &&
            sudo ufw route allow out on virbr0 &&
            sudo ufw reload; then
          printf 'install_qemu: ufw is active — allowed virbr0 in/out (+route) and reloaded it\n'
        else
          printf 'install_qemu: WARNING: could not apply ufw rules for virbr0 — NAT guests may have no internet\n' >&2
        fi
        ;;
      *)
        printf 'install_qemu: ufw is installed but not active — nothing to allow\n'
        ;;
    esac
  elif systemctl is-active --quiet firewalld 2>/dev/null; then
    printf 'install_qemu: firewalld is active — libvirt manages its own zone, nothing to do\n'
  else
    printf 'install_qemu: no ufw/firewalld detected — nothing to allow\n'
  fi

  # 5. default NAT network: libvirt auto-creates it on first daemon start, but
  #    define it explicitly when missing (fresh install edge cases), then make
  #    sure it runs and autostarts on boot. Start failures are warnings only
  #    (e.g. a port/dnsmasq conflict must not fail the whole setup).
  if command -v virsh >/dev/null 2>&1; then
    if sudo virsh net-info default >/dev/null 2>&1; then
      sudo virsh net-start default 2>/dev/null # "already active" is fine
      sudo virsh net-autostart default ||
        printf 'install_qemu: WARNING: could not autostart the default network\n' >&2
    else
      local xml
      xml="$(mktemp)" || { printf 'install_qemu: could not create a temporary file\n' >&2; return 1; }
      cat > "$xml" <<'EOF'
<network>
  <name>default</name>
  <forward mode='nat'/>
  <bridge name='virbr0' stp='on' delay='0'/>
  <ip address='192.168.122.1' netmask='255.255.255.0'>
    <dhcp>
      <range start='192.168.122.100' end='192.168.122.254'/>
    </dhcp>
  </ip>
</network>
EOF
      if sudo virsh net-define "$xml" && sudo virsh net-start default; then
        sudo virsh net-autostart default ||
          printf 'install_qemu: WARNING: could not autostart the default network\n' >&2
      else
        printf 'install_qemu: WARNING: could not define/start the default NAT network\n' >&2
      fi
      rm -f -- "$xml"
    fi
  fi

  # 6. daemon socket access: members of the `libvirt` group get password-less
  #    RW access (the polkit alternative asks for the user password per
  #    connection). Add the invoking user — SUDO_USER when this ran under
  #    sudo — when the group exists (shipped by the libvirt package).
  local target_user
  target_user="${SUDO_USER:-$(id -un)}"
  if getent group libvirt >/dev/null 2>&1; then
    # Is the user already a member? Compare each group name for equality in
    # a plain loop — no grep/regex needed.
    local grp in_group=0
    for grp in $(id -nG "$target_user" 2>/dev/null); do
      if [ "$grp" = "libvirt" ]; then
        in_group=1
      fi
    done
    if [ "$in_group" -eq 1 ]; then
      printf 'install_qemu: user %s is already in the libvirt group\n' "$target_user"
    elif sudo usermod -aG libvirt "$target_user"; then
      printf 'install_qemu: added %s to the libvirt group — log out and back in for it to take effect\n' "$target_user"
    else
      printf 'install_qemu: WARNING: could not add %s to the libvirt group\n' "$target_user" >&2
    fi
  fi

  # 7. verification summary + next steps
  printf '\n'
  printf 'install_qemu: --- verification ---\n'
  if [ -e /dev/kvm ]; then
    printf 'install_qemu:   /dev/kvm present — hardware acceleration is available\n'
  else
    printf 'install_qemu:   /dev/kvm missing — KVM is not usable yet (BIOS/nesting?)\n' >&2
  fi
  if command -v qemu-system-x86_64 >/dev/null 2>&1; then
    printf 'install_qemu:   %s\n' "$(qemu-system-x86_64 --version 2>/dev/null | head -n1)"
  fi
  if command -v virt-manager >/dev/null 2>&1; then
    printf 'install_qemu:   virt-manager and virt-install are ready\n'
  fi
  printf 'install_qemu: next steps:\n'
  printf 'install_qemu:   GUI:  virt-manager\n'
  printf 'install_qemu:   CLI:  virt-install --name vm --memory 4096 --vcpus 2 --cdrom <iso> --disk size=32 --network network=default --virt-type kvm\n'
  return 0
}

# --- register for `zsc help` (only when globals are loaded) --------------------
if [ -n "${LOADED:-}" ]; then
  COMMANDS+=("install qemu")
fi

# --- standalone entry -----------------------------------------------------------
# Run the function when this file is executed directly or piped into bash
# (curl | bash). Skipped when the file is sourced, and when it is compiled
# into zsc.sh (COMPILED=1 is set by the compile.sh header).
if [ -z "${COMPILED:-}" ] && ! (return 0 2>/dev/null); then
  install_qemu "$@"
fi