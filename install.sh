#!/usr/bin/env bash
# One-command entry point for Termux. Run with bash, including from fish:
#   bash install.sh
# Or choose a route without a prompt:
#   bash install.sh --lightweight
#   bash install.sh --vm --no-start
set -euo pipefail

usage() {
    cat <<'EOF'
n8n on an unrooted Android phone — Termux installer

Usage:
  bash install.sh [OPTIONS]

Options:
  --lightweight, --proot       Install proot-distro + npm n8n (no Docker).
  --vm, --qemu                 Install Alpine/aarch64 QEMU + Docker stack.
  --both                       Install both; only lightweight is started initially.
  --route NAME                 lightweight, vm, or both.
  --no-start                   Install files but do not start n8n.
  --with-adb-tweaks            After installation, run vm-on (opt-in).
  --sandbox-share              Install sandbox sharing helpers with the VM route; no LAN changes.
  -y, --yes                    Answer routine prompts with yes; never implies ADB consent.
  -h, --help                   Show this help.

The interactive menu asks for a route before changing Termux. The lightweight
route pins n8n 2.x because n8n 3.x is not published to npm. The VM route is a
local development/test stack with a privileged sandbox runner, not production.

Fish examples (each is one line):
  bash install.sh --lightweight
  bash install.sh --vm --no-start
  env N8N_READY_TIMEOUT=900 n8n-up vm
EOF
}

ROUTE=""
NO_START=0
WITH_ADB_TWEAKS=0
SANDBOX_SHARE=0
N8N_ASSUME_YES=0
export N8N_ASSUME_YES

while [ "$#" -gt 0 ]; do
    case "$1" in
        --lightweight|--proot) ROUTE=lightweight ;;
        --vm|--qemu) ROUTE=vm ;;
        --both) ROUTE=both ;;
        --route)
            [ "$#" -ge 2 ] || { printf 'install.sh: --route needs a value\n' >&2; exit 2; }
            ROUTE="$2"
            shift
            ;;
        --no-start) NO_START=1 ;;
        --with-adb-tweaks) WITH_ADB_TWEAKS=1 ;;
        --sandbox-share) SANDBOX_SHARE=1 ;;
        -y|--yes) N8N_ASSUME_YES=1; export N8N_ASSUME_YES ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'install.sh: unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

case "$ROUTE" in
    ''|lightweight|vm|both) ;;
    *) printf 'install.sh: route must be lightweight, vm, or both\n' >&2; exit 2 ;;
esac

# When invoked as curl ... | bash, there is no checkout beside this script.
# Fetch the matching source archive into a temporary directory, then use the
# exact same local installation path as a git clone.
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
BOOTSTRAP_DIR=""
cleanup_bootstrap() {
    [ -z "$BOOTSTRAP_DIR" ] || rm -rf "$BOOTSTRAP_DIR"
}
trap cleanup_bootstrap EXIT

if [ ! -f "$SCRIPT_DIR/scripts/common.sh" ]; then
    if ! command -v curl >/dev/null 2>&1; then
        command -v pkg >/dev/null 2>&1 || { printf 'curl and pkg are unavailable\n' >&2; exit 1; }
        pkg install -y curl
    fi
    BOOTSTRAP_DIR="$(mktemp -d)"
    REPO_ARCHIVE_URL="${REPO_ARCHIVE_URL:-https://codeload.github.com/tigersmith12/nod-n8n-termux-install/tar.gz/refs/heads/main}"
    printf '[n8n] Downloading the installer source...\n'
    curl -fsSL --retry 3 "$REPO_ARCHIVE_URL" -o "$BOOTSTRAP_DIR/source.tar.gz"
    tar -xzf "$BOOTSTRAP_DIR/source.tar.gz" -C "$BOOTSTRAP_DIR"
    SCRIPT_DIR="$(find "$BOOTSTRAP_DIR" -mindepth 2 -maxdepth 2 -type f -name install.sh -print -quit | xargs -r dirname)"
    [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/scripts/common.sh" ] || {
        printf 'Downloaded archive did not contain the installer\n' >&2
        exit 1
    }
fi

# shellcheck source=scripts/common.sh
. "$SCRIPT_DIR/scripts/common.sh"
N8N_SOURCE_DIR="$SCRIPT_DIR"
N8N_STATE_DIR="${N8N_STATE_DIR:-$HOME/.local/share/n8n-termux}"
N8N_CONFIG_DIR="${N8N_CONFIG_DIR:-$HOME/.config/n8n-termux}"
export N8N_SOURCE_DIR N8N_STATE_DIR N8N_CONFIG_DIR NO_START
mkdir -p "$N8N_STATE_DIR" "$N8N_CONFIG_DIR"

if [ -z "$ROUTE" ]; then
    if [ -r /dev/tty ]; then
        printf '\nChoose an n8n route:\n' >/dev/tty
        printf '  1) Lightweight: proot-distro + npm (recommended for a phone)\n' >/dev/tty
        printf '  2) Full: Alpine/aarch64 QEMU + Docker + n8n-sandbox + SearXNG\n' >/dev/tty
        printf '  3) Install both (share port 4310; only one can run at a time)\n' >/dev/tty
        printf 'Selection [1]: ' >/dev/tty
        IFS= read -r selection </dev/tty || selection=""
        case "$selection" in
            ''|1) ROUTE=lightweight ;;
            2) ROUTE=vm ;;
            3) ROUTE=both ;;
            *) n8n_die "Unknown selection: $selection" ;;
        esac
    else
        n8n_die "No terminal for the route prompt. Rerun with --lightweight, --vm, or --both."
    fi
fi

if [ "$SANDBOX_SHARE" = 1 ] && [ "$ROUTE" = lightweight ]; then
    n8n_die "--sandbox-share requires --vm or --both; it does not expose ports or configure SSH."
fi

n8n_log "Selected route: $ROUTE"
case "$(uname -m)" in
    aarch64|arm64) ;;
    *) n8n_die "Both routes require aarch64/arm64 Termux; this device architecture is $(uname -m)." ;;
esac
n8n_ensure_common_packages
n8n_configure_termux

# Install the host-side commands before route setup so every later step uses
# the same PATH and the same managed launcher.
n8n_install_managed "$SCRIPT_DIR/scripts/n8n-termux" "$HOME/.local/bin/n8n-termux"
n8n_install_managed "$SCRIPT_DIR/scripts/n8n-adb" "$HOME/.local/bin/n8n-adb"
for name in n8n-up n8n-down n8n-status n8n-logs n8n-open; do
    n8n_install_link "$HOME/.local/bin/n8n-termux" "$HOME/.local/bin/$name"
done
for name in vm-on vm-off vm-status adb-pair; do
    n8n_install_link "$HOME/.local/bin/n8n-adb" "$HOME/.local/bin/$name"
done

case "$ROUTE" in
    lightweight|both)
        bash "$SCRIPT_DIR/scripts/install-lightweight.sh"
        ;;
esac
case "$ROUTE" in
    vm|both)
        bash "$SCRIPT_DIR/scripts/install-vm.sh"
        ;;
esac

if [ "$SANDBOX_SHARE" = 1 ]; then
    n8n_install_managed "$SCRIPT_DIR/scripts/n8n-sandbox-share" "$HOME/.local/bin/n8n-sandbox-share"
    n8n_install_managed "$SCRIPT_DIR/scripts/sandbox-guest-check.sh" "$HOME/.local/lib/n8n-termux/sandbox-guest-check.sh"
    n8n_install_managed "$SCRIPT_DIR/scripts/connect-phone-sandbox.ps1" "$HOME/.local/share/n8n-termux/connect-phone-sandbox.ps1" 644
    n8n_log "Sandbox sharing helpers installed. No LAN exposure or SSH configuration has been changed."
    n8n_log "See docs/sandbox-sharing.md before connecting a PC."
fi

if [ "$ROUTE" = both ]; then
    printf '%s\n' lightweight >"$N8N_CONFIG_DIR/default-route"
else
    printf '%s\n' "$ROUTE" >"$N8N_CONFIG_DIR/default-route"
fi

if [ "$WITH_ADB_TWEAKS" = 1 ]; then
    n8n_log "Applying the explicitly requested Android phantom-process settings..."
    if ! "$HOME/.local/bin/vm-on"; then
        n8n_warn "The Android tweak was not applied. Pair Wireless Debugging and run vm-on separately."
    fi
fi

if [ "$NO_START" = 0 ]; then
    # Both routes intentionally use 4310. Never launch them together.
    start_route="$ROUTE"
    [ "$start_route" != both ] || start_route=lightweight
    n8n_log "Starting $start_route; the browser opens only after HTTP readiness."
    if ! "$HOME/.local/bin/n8n-up" "$start_route"; then
        n8n_warn "n8n did not become ready before the timeout. See n8n-status and n8n-logs $start_route."
        exit 1
    fi
else
    n8n_log "Installation complete; nothing was started."
    if [ "$ROUTE" = both ]; then
        printf 'Start lightweight: %s\n' 'n8n-up lightweight'
        printf 'Later, stop it and start the VM: %s\n' 'n8n-down; and n8n-up vm'
    else
        printf 'Start n8n: %s\n' "n8n-up $ROUTE"
    fi
fi

cat <<EOF

Installed commands (fish and bash):
  n8n-up [lightweight|vm]     Start, wait for /healthz on 4310, then open the UI.
  n8n-down [lightweight|vm]   Stop the selected route and release the wake lock.
  n8n-status [lightweight|vm] Show process and HTTP status.
  n8n-logs [lightweight|vm]   Show recent logs.
  n8n-open                    Wait for an already running n8n, then open it.
  vm-on / vm-off              Opt-in Android phantom-process settings / restore.
  adb-pair                    Pair this phone with Wireless Debugging.

Configuration: $N8N_CONFIG_DIR
Data:          $N8N_STATE_DIR
EOF
