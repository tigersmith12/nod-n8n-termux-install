#!/usr/bin/env bash
# Full route: Alpine aarch64 cloud image in QEMU + Docker + n8n sandbox stack.
set -euo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

N8N_SOURCE_DIR="${N8N_SOURCE_DIR:-$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)}"
N8N_CONFIG_DIR="${N8N_CONFIG_DIR:-$HOME/.config/n8n-termux}"
N8N_STATE_DIR="${N8N_STATE_DIR:-$HOME/.local/share/n8n-termux}"
export N8N_CONFIG_DIR N8N_STATE_DIR
mkdir -p "$N8N_CONFIG_DIR" "$N8N_STATE_DIR"
case "$(uname -m)" in
    aarch64|arm64) ;;
    *) n8n_die "This route requires an aarch64/arm64 phone; the Galaxy S24 Ultra is supported." ;;
esac

if [ "${N8N_TERMUX_COMMON_PACKAGES_READY:-0}" != 1 ]; then
    n8n_ensure_common_packages
    n8n_configure_termux
fi
n8n_pkg_install qemu-utils qemu-common
n8n_pkg_install_with_fallback qemu-system-aarch64-headless qemu-system-aarch64
if ! command -v xorriso >/dev/null 2>&1; then
    n8n_pkg_install xorriso
fi

VM_DIR="${N8N_VM_DIR:-$N8N_STATE_DIR/vm}"
VM_CONFIG="$N8N_CONFIG_DIR/vm.conf"
# Existing values win on rerun, protecting the disk and its generated state.
if [ -f "$VM_CONFIG" ]; then
    # shellcheck disable=SC1090
    . "$VM_CONFIG"
    VM_DIR="${VM_DIR:-$N8N_STATE_DIR/vm}"
fi
VM_RAM="${VM_RAM:-4096}"
VM_CPUS="${VM_CPUS:-2}"
VM_DISK="${VM_DISK:-24G}"
VM_ACCEL="${VM_ACCEL:-tcg}"
VM_CPU="${VM_CPU:-max}"
SSH_PORT="${SSH_PORT:-2222}"
# The user-facing contract is deliberately fixed at 4310 -> guest 5678.
HTTP_PORT=4310
GUEST_HTTP_PORT=5678
ALPINE_VERSION="${ALPINE_VERSION:-3.22.8}"
ALPINE_BRANCH="${ALPINE_VERSION%.*}"
ALPINE_IMAGE_URL="${ALPINE_IMAGE_URL:-https://cdn.alpinelinux.org/v${ALPINE_BRANCH}/releases/cloud/alpine-${ALPINE_VERSION}-aarch64-uefi-cloudinit-r0.qcow2}"
VM_N8N_VERSION="${VM_N8N_VERSION:-}"
N8N_SETUP_URL="${N8N_SETUP_URL:-https://raw.githubusercontent.com/n8n-io/n8n/master/docker/get-n8n.sh}"
N8N_COMPOSE_URL="${N8N_COMPOSE_URL:-https://raw.githubusercontent.com/n8n-io/n8n/master/docker/get-n8n-compose.yml}"
GENERIC_TIMEZONE="${GENERIC_TIMEZONE:-UTC}"
case "$VM_RAM" in ''|*[!0-9]*) n8n_die "VM_RAM must be an integer number of MiB." ;; esac
case "$VM_CPUS" in ''|*[!0-9]*) n8n_die "VM_CPUS must be a positive integer." ;; esac
[ "$VM_RAM" -ge 1024 ] || n8n_die "VM_RAM must be at least 1024 MiB; 4096 is recommended for the sandbox."
[ "$VM_CPUS" -ge 1 ] && [ "$VM_CPUS" -le 8 ] || n8n_die "VM_CPUS must be between 1 and 8."
case "$VM_ACCEL" in tcg|kvm) ;; *) n8n_die "VM_ACCEL must be tcg or kvm." ;; esac
case "$SSH_PORT" in ''|*[!0-9]*) n8n_die "SSH_PORT must be an integer from 1 to 65535." ;; esac
[ "$SSH_PORT" -ge 1 ] && [ "$SSH_PORT" -le 65535 ] && [ "$SSH_PORT" -ne 4310 ] || \
    n8n_die "SSH_PORT must be from 1 to 65535 and different from HTTP port 4310."
printf '%s\n' "$VM_DISK" | grep -Eq '^[1-9][0-9]*[KMGT]$' || \
    n8n_die "VM_DISK must be a qemu-img size such as 24G or 20480M."

BASE_IMAGE="${BASE_IMAGE:-$VM_DIR/alpine-base.qcow2}"
DISK="${DISK:-$VM_DIR/alpine.qcow2}"
SEED="${SEED:-$VM_DIR/seed.iso}"
UEFI_VARS="${UEFI_VARS:-$VM_DIR/edk2-vars.fd}"
SSH_KEY="${SSH_KEY:-$VM_DIR/id_ed25519}"
PIDFILE="${PIDFILE:-$VM_DIR/qemu.pid}"
QEMU_LOG="${QEMU_LOG:-$VM_DIR/qemu.log}"
CONSOLE_LOG="${CONSOLE_LOG:-$VM_DIR/console.log}"
SERIAL_SOCK="${SERIAL_SOCK:-$VM_DIR/serial.sock}"
MONITOR="${MONITOR:-$VM_DIR/monitor.sock}"
KNOWN_HOSTS="${KNOWN_HOSTS:-$VM_DIR/known_hosts}"
PREFIX_PATH="$(n8n_prefix)"
UEFI_CODE="${UEFI_CODE:-$PREFIX_PATH/share/qemu/edk2-aarch64-code.fd}"
mkdir -p "$VM_DIR"

n8n_log "VM route: Alpine $ALPINE_VERSION aarch64, ${VM_RAM} MB RAM, $VM_CPUS vCPUs, $VM_ACCEL."
n8n_warn "The full sandbox needs at least 4 GB guest RAM and 2 vCPUs; TCG is slow and can heat the phone. Use lightweight for daily mobile workflows."
n8n_warn "sandbox-runner-1 is privileged Docker-in-Docker with weak isolation. Local development/testing only; never expose it or run untrusted workflows."

if [ ! -f "$DISK" ] && [ "${N8N_ASSUME_YES:-0}" != 1 ]; then
    n8n_confirm "Download Alpine and create a sparse $VM_DISK VM disk in $VM_DIR?" y || \
        n8n_die "VM installation cancelled; no disk was created."
fi

# Fail early for a clearly insufficient filesystem, while allowing an explicit
# override for users who know their sparse-image and image-pull budget.
free_kb="$(df -Pk "$VM_DIR" | awk 'END { print $4 }')"
min_free_kb="${N8N_VM_MIN_FREE_KB:-20971520}" # 20 GiB preflight minimum
case "$free_kb" in ''|*[!0-9]*) free_kb=0 ;; esac
case "$min_free_kb" in ''|*[!0-9]*) n8n_die "N8N_VM_MIN_FREE_KB must be a non-negative integer." ;; esac
if [ "$free_kb" -lt "$min_free_kb" ]; then
    n8n_die "Only ${free_kb} KiB is free in $VM_DIR; the preflight minimum is ${min_free_kb} KiB. Free storage or set N8N_VM_MIN_FREE_KB consciously."
fi
if command -v free >/dev/null 2>&1; then
    mem_total="$(free -m | awk '/^Mem:/ { print $2; exit }')"
    if [ -n "$mem_total" ] && [ "$mem_total" -lt 8000 ]; then
        n8n_warn "This phone reports ${mem_total} MB total RAM; close other apps and consider the lightweight route."
    fi
fi

# Download the published checksum as well as the image, and verify integrity
# before using it as a backing file. This is not a GPG signature verification.
# Partial downloads are resumed on the next run.
if [ ! -f "$BASE_IMAGE" ]; then
    n8n_log "Downloading the Alpine cloud image (large, resumable)..."
    n8n_download "$ALPINE_IMAGE_URL" "$BASE_IMAGE" || n8n_die "Alpine image download failed; rerun to resume."
fi
n8n_download "$ALPINE_IMAGE_URL.sha512" "$VM_DIR/alpine-image.sha512" || \
    n8n_die "Could not download the Alpine SHA-512 checksum."
expected_sha="$(grep -oE '[0-9a-fA-F]{128}' "$VM_DIR/alpine-image.sha512" | head -n 1)"
[ -n "$expected_sha" ] || n8n_die "The Alpine checksum file has no SHA-512 value."
actual_sha="$(sha512sum "$BASE_IMAGE" | awk '{ print $1 }')"
[ "$expected_sha" = "$actual_sha" ] || n8n_die "Alpine image checksum mismatch; delete $BASE_IMAGE and rerun."

new_disk=0
if [ ! -f "$DISK" ]; then
    n8n_log "Creating a copy-on-write $VM_DISK disk; the verified base remains reusable."
    if [ "$(dirname "$BASE_IMAGE")" = "$(dirname "$DISK")" ]; then
        # A relative backing name keeps a copied VM directory self-contained.
        # QEMU resolves it relative to the overlay, including after a restore.
        (
            cd "$(dirname "$DISK")"
            qemu-img create -f qcow2 -F qcow2 -b "$(basename "$BASE_IMAGE")" "$(basename "$DISK")" "$VM_DISK"
        )
    else
        qemu-img create -f qcow2 -F qcow2 -b "$BASE_IMAGE" "$DISK" "$VM_DISK"
    fi
    new_disk=1
fi

[ -f "$UEFI_CODE" ] || n8n_die "UEFI firmware not found at $UEFI_CODE. Install qemu-common/qemu-system-aarch64-headless and rerun."
code_size="$(stat -c '%s' "$UEFI_CODE")"
if [ ! -f "$UEFI_VARS" ]; then
    if [ -f "$PREFIX_PATH/share/qemu/edk2-aarch64-vars.fd" ]; then
        cp "$PREFIX_PATH/share/qemu/edk2-aarch64-vars.fd" "$UEFI_VARS"
    else
        # A zeroed, correctly sized writable pflash store is initialized by EDK2.
        truncate -s "$code_size" "$UEFI_VARS"
    fi
fi
vars_size="$(stat -c '%s' "$UEFI_VARS")"
[ "$vars_size" = "$code_size" ] || \
    n8n_die "UEFI code/vars sizes differ ($code_size vs $vars_size); refusing to boot with mismatched pflash files."

if [ ! -f "$SSH_KEY" ]; then
    ssh-keygen -q -t ed25519 -N '' -f "$SSH_KEY"
fi
if [ ! -f "$SSH_KEY.pub" ]; then
    ssh-keygen -y -f "$SSH_KEY" >"$SSH_KEY.pub"
fi
chmod 600 "$SSH_KEY"
chmod 644 "$SSH_KEY.pub"
# Only the key type and base64 payload belong in YAML; drop any local comment.
SSH_PUBKEY="$(awk 'NR == 1 { print $1, $2 }' "$SSH_KEY.pub")"
[ -n "$SSH_PUBKEY" ] || n8n_die "Could not read the SSH public key."

# The private key never enters the seed. Only the public key and a root-only
# guest env file are embedded; n8n secrets are generated inside the guest.
GUEST_ENV="$VM_DIR/guest.env"
umask 077
{
    printf '%s\n' 'N8N_DIR=/opt/n8n'
    [ -z "$VM_N8N_VERSION" ] || printf 'N8N_VERSION=%q\n' "$VM_N8N_VERSION"
    printf 'N8N_SETUP_URL=%q\n' "$N8N_SETUP_URL"
    printf 'N8N_COMPOSE_URL=%q\n' "$N8N_COMPOSE_URL"
    printf 'GENERIC_TIMEZONE=%q\n' "$GENERIC_TIMEZONE"
} >"$GUEST_ENV"
chmod 600 "$GUEST_ENV"

# Cloud-init runs once per instance. Reusing this instance-id on an existing
# disk is intentional: rerunning the installer must not reset n8n or secrets.
GUEST_B64="$(base64 <"$SCRIPT_DIR/vm-guest-setup.sh" | tr -d '\n')"
ENV_B64="$(base64 <"$GUEST_ENV" | tr -d '\n')"
cat >"$VM_DIR/user-data" <<EOF
#cloud-config
hostname: n8n-phone
preserve_hostname: false
ssh_pwauth: false
disable_root: true
users:
  - default
  - name: n8n
    gecos: n8n Phone
    groups: [wheel]
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    shell: /bin/ash
    lock_passwd: true
    ssh_authorized_keys:
      - $SSH_PUBKEY
package_update: true
packages:
  - ca-certificates
  - curl
  - openssl
  - openssh
  - sudo
  - util-linux
write_files:
  - path: /usr/local/sbin/n8n-guest-setup.sh
    permissions: '0700'
    encoding: b64
    content: $GUEST_B64
  - path: /etc/n8n-termux/guest.env
    permissions: '0600'
    encoding: b64
    content: $ENV_B64
runcmd:
  - [sh, -c, "rc-update add sshd default && rc-service sshd restart"]
  - [sh, -c, "nohup /bin/sh /usr/local/sbin/n8n-guest-setup.sh >/var/log/n8n-guest-setup.log 2>&1 </dev/null &"]
EOF
cat >"$VM_DIR/meta-data" <<'EOF'
instance-id: n8n-phone-001
local-hostname: n8n-phone
EOF
cat >"$VM_DIR/network-config" <<'EOF'
version: 2
ethernets:
  eth0:
    dhcp4: true
    dhcp6: false
EOF
chmod 600 "$VM_DIR/user-data" "$VM_DIR/meta-data" "$VM_DIR/network-config"

if [ "$new_disk" = 1 ] || [ ! -f "$SEED" ]; then
    n8n_log "Building the NoCloud seed (CIDATA) for automatic guest setup..."
    # NoCloud requires user-data and meta-data at the ISO root, not nested
    # under the host's absolute VM path. Resolve the output before changing dir.
    seed_part="$SEED.part"
    case "$seed_part" in /*) ;; *) seed_part="$PWD/$seed_part" ;; esac
    (
        cd "$VM_DIR"
        xorriso -as mkisofs -quiet -o "$seed_part" -V CIDATA -J -r \
            user-data meta-data network-config
    )
    mv -f "$SEED.part" "$SEED"
else
    n8n_log "Preserving the existing VM disk and cloud-init seed."
fi
chmod 600 "$SEED"

cat >"$VM_CONFIG" <<EOF
# Generated by install-vm.sh; sourced by n8n-vm (bash).
VM_DIR=$(printf '%q' "$VM_DIR")
BASE_IMAGE=$(printf '%q' "$BASE_IMAGE")
DISK=$(printf '%q' "$DISK")
SEED=$(printf '%q' "$SEED")
UEFI_CODE=$(printf '%q' "$UEFI_CODE")
UEFI_VARS=$(printf '%q' "$UEFI_VARS")
SSH_KEY=$(printf '%q' "$SSH_KEY")
SSH_PORT=$(printf '%q' "$SSH_PORT")
HTTP_PORT=$(printf '%q' "$HTTP_PORT")
GUEST_HTTP_PORT=$(printf '%q' "$GUEST_HTTP_PORT")
VM_RAM=$(printf '%q' "$VM_RAM")
VM_CPUS=$(printf '%q' "$VM_CPUS")
VM_DISK=$(printf '%q' "$VM_DISK")
VM_ACCEL=$(printf '%q' "$VM_ACCEL")
VM_CPU=$(printf '%q' "$VM_CPU")
PIDFILE=$(printf '%q' "$PIDFILE")
QEMU_LOG=$(printf '%q' "$QEMU_LOG")
CONSOLE_LOG=$(printf '%q' "$CONSOLE_LOG")
SERIAL_SOCK=$(printf '%q' "$SERIAL_SOCK")
MONITOR=$(printf '%q' "$MONITOR")
KNOWN_HOSTS=$(printf '%q' "$KNOWN_HOSTS")
ALPINE_VERSION=$(printf '%q' "$ALPINE_VERSION")
ALPINE_IMAGE_URL=$(printf '%q' "$ALPINE_IMAGE_URL")
VM_N8N_VERSION=$(printf '%q' "$VM_N8N_VERSION")
N8N_SETUP_URL=$(printf '%q' "$N8N_SETUP_URL")
N8N_COMPOSE_URL=$(printf '%q' "$N8N_COMPOSE_URL")
GENERIC_TIMEZONE=$(printf '%q' "$GENERIC_TIMEZONE")
EOF
chmod 600 "$VM_CONFIG"
n8n_install_managed "$SCRIPT_DIR/n8n-vm" "$HOME/.local/bin/n8n-vm"
printf '%s\n' "$ALPINE_VERSION" >"$N8N_CONFIG_DIR/installed-vm"
chmod 600 "$N8N_CONFIG_DIR/installed-vm"

n8n_log "VM installation files are ready in $VM_DIR."
n8n_log "Start with: n8n-up vm"
n8n_log "The first start performs cloud-init, Docker setup, image pulls, and migrations; use n8n-logs vm if it takes longer than expected."
