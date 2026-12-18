#!/usr/bin/env bash
# Offline VM installer/runtime test. No real image, ISO, QEMU, or network is used.
set -euo pipefail
ROOT="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
QEMU_PID=""
cleanup() {
    if [ -n "$QEMU_PID" ]; then
        kill -KILL -- "-$QEMU_PID" 2>/dev/null || kill -KILL "$QEMU_PID" 2>/dev/null || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT
fail() { printf 'FAIL VM installer: %s\n' "$*" >&2; exit 1; }
HOME_DIR="$TMP/home space"
CONFIG="$TMP/config home"
STATE="$TMP/state space"
VM_DIR="$TMP/vm space"
PREFIX_DIR="$TMP/prefix"
STUB="$TMP/stub"
mkdir -p "$HOME_DIR" "$CONFIG" "$STATE" "$PREFIX_DIR/share/qemu" "$STUB"
printf 'tiny local qcow2 fixture\n' >"$TMP/alpine.qcow2"
sha512sum "$TMP/alpine.qcow2" | awk '{print $1}' >"$TMP/alpine.qcow2.sha512"
truncate -s 64M "$PREFIX_DIR/share/qemu/edk2-aarch64-code.fd"
cat >"$STUB/uname" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -m ]; then printf 'aarch64\n'; else /usr/bin/uname "$@"; fi
EOF
cat >"$STUB/pkg" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$PKG_LOG"
EOF
cat >"$STUB/qemu-img" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$QEMU_IMG_ARGS"
disk="${@: -2:1}"
printf 'fake copy-on-write overlay\n' >"$disk"
EOF
cat >"$STUB/xorriso" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$PWD" >"$XORRISO_CWD"
printf '%s\n' "$@" >"$XORRISO_ARGS"
out=""
while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then out="$2"; shift 2; else shift; fi
done
[ -n "$out" ] || exit 2
printf 'fake ISO fixture\n' >"$out"
EOF
cat >"$STUB/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -y ]; then
    printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeMaterialForSeedTestOnly local-comment\n'
    exit 0
fi
file=""
while [ "$#" -gt 0 ]; do
    if [ "$1" = -f ]; then file="$2"; shift 2; else shift; fi
done
[ -n "$file" ] || exit 2
printf 'FAKE-PRIVATE-KEY-MATERIAL\n' >"$file"
EOF
cat >"$STUB/nmap" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$STUB/free" <<'EOF'
#!/usr/bin/env bash
printf '               total        used        free\nMem:           16384        4096       12288\n'
EOF
chmod +x "$STUB/"*
export PKG_LOG="$TMP/pkg.log" QEMU_IMG_ARGS="$TMP/qemu-img.args"
export XORRISO_CWD="$TMP/xorriso.cwd" XORRISO_ARGS="$TMP/xorriso.args"
COMMON_ENV=(
    "HOME=$HOME_DIR" "PATH=$STUB:/usr/bin:/bin" "PREFIX=$PREFIX_DIR"
    "N8N_CONFIG_DIR=$CONFIG" "N8N_STATE_DIR=$STATE" "N8N_VM_DIR=$VM_DIR"
    "N8N_TERMUX_COMMON_PACKAGES_READY=1" "N8N_TERMUX_SKIP_PACKAGES=1"
    "N8N_ASSUME_YES=1" "N8N_VM_MIN_FREE_KB=0"
    "ALPINE_IMAGE_URL=file://$TMP/alpine.qcow2"
    "VM_RAM=3072" "VM_CPUS=2" "VM_DISK=20G" "SSH_PORT=2222"
    "VM_N8N_VERSION=2.50.15"
    "N8N_SETUP_URL=https://example.invalid/get-n8n.sh?a=1&b=2"
    "N8N_COMPOSE_URL=https://example.invalid/get-n8n-compose.yml?a=1&b=2"
)
run_installer() {
    env "${COMMON_ENV[@]}" "$@" bash "$ROOT/scripts/install-vm.sh" >"$TMP/installer.out" 2>"$TMP/installer.err"
}
run_installer
[ -f "$VM_DIR/alpine-base.qcow2" ] || fail 'base image was not downloaded'
[ -f "$VM_DIR/alpine.qcow2" ] || fail 'overlay was not created'
grep -Fxq -- '-b' "$QEMU_IMG_ARGS" || fail 'qemu-img did not receive a backing image'
[ "$(awk '$0 == "-b" { getline; print; exit }' "$QEMU_IMG_ARGS")" = alpine-base.qcow2 ] || fail 'same-directory backing file is not relative/portable'
grep -Fxq '20G' "$QEMU_IMG_ARGS" || fail 'qemu-img did not receive requested disk size'
[ "$(cat "$XORRISO_CWD")" = "$VM_DIR" ] || fail 'ISO was not built from the VM directory'
grep -Fxq 'CIDATA' "$XORRISO_ARGS" || fail 'ISO label is not CIDATA'
for file in user-data meta-data network-config; do
    grep -Fxq "$file" "$XORRISO_ARGS" || fail "$file is not a root-level ISO input"
done
grep -Fq 'dhcp4: true' "$VM_DIR/network-config" || fail 'DHCP network config is missing'
[ "$(stat -c '%s' "$VM_DIR/edk2-vars.fd")" = 67108864 ] || fail 'UEFI variable store size differs from 64 MiB code file'
[ "$(stat -c '%a' "$VM_DIR/id_ed25519")" = 600 ] || fail 'SSH private key is not mode 0600'
# Decode the exact files embedded in user-data.
awk '/path: \/usr\/local\/sbin\/n8n-guest-setup.sh/{found=1} found && /content: /{sub(/^.*content: /, ""); print; exit}' "$VM_DIR/user-data" | base64 -d >"$TMP/embedded-guest.sh"
cmp -s "$ROOT/scripts/vm-guest-setup.sh" "$TMP/embedded-guest.sh" || fail 'embedded guest script differs from source'
awk '/path: \/etc\/n8n-termux\/guest.env/{found=1} found && /content: /{sub(/^.*content: /, ""); print; exit}' "$VM_DIR/user-data" | base64 -d >"$TMP/embedded-guest.env"
grep -Fq 'N8N_VERSION=2.50.15' "$TMP/embedded-guest.env" || fail 'requested n8n version is absent from guest env'
grep -Fq 'N8N_COMPOSE_URL=' "$TMP/embedded-guest.env" || fail 'Compose source is absent from guest env'
if grep -Eq 'N8N_ENCRYPTION_KEY|SANDBOX_API_KEYS|SEARXNG_SECRET|FAKE-PRIVATE-KEY-MATERIAL' "$VM_DIR/user-data" "$TMP/embedded-guest.env"; then
    fail 'private key or generated secret material leaked into the seed'
fi
grep -Fq 'AAAAC3NzaC1lZDI1NTE5AAAAIFakeMaterialForSeedTestOnly' "$VM_DIR/user-data" || fail 'SSH public key is missing from user-data'
if grep -Fq 'local-comment' "$VM_DIR/user-data"; then fail 'SSH public-key comment was not removed'; fi
# Saved paths and URLs must survive shell quoting, including spaces and '&'.
bash -c '. "$1"; [ "$VM_DIR" = "$2" ] && [ "$N8N_COMPOSE_URL" = "$3" ]' _ "$CONFIG/vm.conf" "$VM_DIR" 'https://example.invalid/get-n8n-compose.yml?a=1&b=2' || fail 'saved VM config did not round-trip quoted values'
[ -x "$HOME_DIR/.local/bin/n8n-vm" ] || fail 'n8n-vm runtime was not installed'
# A rerun must not recreate the disk, key, or seed.
disk_inode="$(stat -c '%i' "$VM_DIR/alpine.qcow2")"
key_sum="$(sha256sum "$VM_DIR/id_ed25519" | awk '{print $1}')"
: >"$QEMU_IMG_ARGS"; : >"$XORRISO_ARGS"
run_installer
[ "$(stat -c '%i' "$VM_DIR/alpine.qcow2")" = "$disk_inode" ] || fail 'rerun replaced the overlay'
[ "$(sha256sum "$VM_DIR/id_ed25519" | awk '{print $1}')" = "$key_sum" ] || fail 'rerun replaced the SSH key'
[ ! -s "$QEMU_IMG_ARGS" ] || fail 'rerun invoked qemu-img for an existing disk'
[ ! -s "$XORRISO_ARGS" ] || fail 'rerun rebuilt an existing seed'
# The documented 20 GiB default is a hard preflight, with an explicit override.
if run_installer N8N_VM_MIN_FREE_KB=999999999999; then fail 'insufficient-free-space preflight did not fail'; fi
grep -Fq 'preflight minimum' "$TMP/installer.err" || fail 'free-space failure was not explained'

# Inspect real n8n-vm argv using a fake, detached QEMU process.
cat >"$STUB/qemu-system-aarch64" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$QEMU_ARGS"
trap 'exit 0' TERM INT
while :; do /bin/sleep 1; done
EOF
chmod +x "$STUB/qemu-system-aarch64"
export QEMU_ARGS="$TMP/qemu.args"
env "${COMMON_ENV[@]}" QEMU_ARGS="$QEMU_ARGS" bash "$HOME_DIR/.local/bin/n8n-vm" start >"$TMP/vm-start.out" 2>"$TMP/vm-start.err"
QEMU_PID="$(cat "$VM_DIR/qemu.pid")"
case "$QEMU_PID" in ''|*[!0-9]*) fail 'invalid fake QEMU PID' ;; esac
grep -Fq 'hostfwd=tcp:127.0.0.1:2222-:22' "$QEMU_ARGS" || fail 'SSH forward is missing'
grep -Fq 'hostfwd=tcp:127.0.0.1:4310-:5678' "$QEMU_ARGS" || fail 'HTTP 4310-to-5678 forward is missing'
grep -Fq "path=$VM_DIR/serial.sock" "$QEMU_ARGS" || fail 'serial socket argument is missing'
grep -Fq "logfile=$VM_DIR/console.log" "$QEMU_ARGS" || fail 'serial log argument is missing'
grep -Fxq 'tcg,thread=multi' "$QEMU_ARGS" || fail 'TCG is not the default accelerator'
grep -Fxq '3072' "$QEMU_ARGS" || fail 'configured RAM was not passed to QEMU'
kill -TERM -- "-$QEMU_PID" 2>/dev/null || kill -TERM "$QEMU_PID" 2>/dev/null || true
/bin/sleep 1
kill -KILL -- "-$QEMU_PID" 2>/dev/null || true
QEMU_PID=""
# A stale PID must never cause n8n-vm stop to signal this test process.
printf '%s\n' "$$" >"$VM_DIR/qemu.pid"
env "${COMMON_ENV[@]}" bash "$HOME_DIR/.local/bin/n8n-vm" stop >"$TMP/vm-stale.out" 2>"$TMP/vm-stale.err"
kill -0 $$ 2>/dev/null || fail 'stale PID handling signaled the test process'
[ ! -e "$VM_DIR/qemu.pid" ] || fail 'stale QEMU PID file was not removed'
# Execute the guest's actual env functions against a temporary .env file.
mkdir -p "$TMP/guest-env"
cat >"$TMP/guest-env/.env" <<'EOF'
GENERIC_TIMEZONE=UTC
N8N_ENCRYPTION_KEY=original-encryption-key
SANDBOX_API_KEYS=original-sandbox-key
EOF
{
    sed -n '/^set_env() {/,/^}/p' "$ROOT/scripts/vm-guest-setup.sh"
    sed -n '/^ensure_env() {/,/^}/p' "$ROOT/scripts/vm-guest-setup.sh"
} >"$TMP/guest-env/functions.sh"
cat >"$TMP/guest-env/test.sh" <<'EOF'
set -eu
N8N_DIR="$1"
. "$2"
set_env GENERIC_TIMEZONE 'A&B|C\D'
set_env NODE_OPTIONS '--max-old-space-size=1024'
ensure_env N8N_ENCRYPTION_KEY replacement-must-not-win
ensure_env SANDBOX_API_KEYS replacement-must-not-win
EOF
dash "$TMP/guest-env/test.sh" "$TMP/guest-env" "$TMP/guest-env/functions.sh"
grep -Fxq 'GENERIC_TIMEZONE=A&B|C\D' "$TMP/guest-env/.env" || fail 'guest env escaping corrupted a literal value'
grep -Fxq 'N8N_ENCRYPTION_KEY=original-encryption-key' "$TMP/guest-env/.env" || fail 'guest env replaced the encryption key'
grep -Fxq 'SANDBOX_API_KEYS=original-sandbox-key' "$TMP/guest-env/.env" || fail 'guest env replaced a sandbox secret'
printf 'VM installer, seed secrecy, rerun, preflight, QEMU-argv, and guest-env tests passed.\n'
