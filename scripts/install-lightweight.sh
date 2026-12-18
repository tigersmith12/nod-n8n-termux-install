#!/usr/bin/env bash
# Lightweight route: Ubuntu in proot-distro + official Node + npm n8n 2.x.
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
    *) n8n_die "The lightweight binary route currently supports aarch64/arm64 Termux only." ;;
esac

# Allow this file to be used on its own as well as through install.sh.
if [ "${N8N_TERMUX_COMMON_PACKAGES_READY:-0}" != 1 ]; then
    n8n_ensure_common_packages
    n8n_configure_termux
fi
n8n_pkg_install proot-distro

REQUESTED_N8N_VERSION="${N8N_VERSION:-}"
REQUESTED_NODE_VERSION="${NODE_VERSION:-}"
REQUESTED_DISTRO="${LIGHTWEIGHT_DISTRO:-}"
CONFIG_FILE="$N8N_CONFIG_DIR/lightweight.conf"
ENV_FILE="$N8N_CONFIG_DIR/lightweight.env"

# Preserve an existing installation's choices on an idempotent rerun. Explicit
# environment variables still allow a deliberate version change.
LIGHTWEIGHT_DISTRO=""
LIGHTWEIGHT_N8N_VERSION=""
LIGHTWEIGHT_NODE_VERSION=""
if [ -f "$CONFIG_FILE" ]; then
    # shellcheck disable=SC1090
    . "$CONFIG_FILE"
fi
DISTRO="${REQUESTED_DISTRO:-${LIGHTWEIGHT_DISTRO:-n8n}}"
N8N_VERSION="${REQUESTED_N8N_VERSION:-${LIGHTWEIGHT_N8N_VERSION:-2.50.15}}"
NODE_VERSION="${REQUESTED_NODE_VERSION:-${LIGHTWEIGHT_NODE_VERSION:-24.24.0}}"

printf '%s\n' "$N8N_VERSION" | grep -Eq '^2\.[0-9]+\.[0-9]+$' || \
    n8n_die "Request an exact n8n 2.x release such as 2.50.15 (got: $N8N_VERSION). n8n 3.x is not published to npm."
printf '%s\n' "$NODE_VERSION" | grep -Eq '^24\.[0-9]+\.[0-9]+$' || \
    n8n_die "Request an exact Node 24 release such as 24.24.0 (got: $NODE_VERSION)."
case "$DISTRO" in
    ''|-*|*[!A-Za-z0-9_-]*) n8n_die "LIGHTWEIGHT_DISTRO must be a simple proot alias using only letters, digits, '_' or '-'." ;;
esac

n8n_log "Lightweight route: n8n $N8N_VERSION, Node $NODE_VERSION, proot distro $DISTRO."
n8n_warn "n8n 2.x/npm is a compatibility route, not the current n8n 3.x feature track; n8n Assistant is unavailable."

# Check for an existing container without deleting or resetting user data.
distro_exists() {
    # v5.11's colored human output is not a stable interface; quiet list
    # prints one exact alias per line, avoiding colored-output parsing.
    proot-distro list -q 2>/dev/null | grep -Fxq "$DISTRO" && \
        proot-distro login "$DISTRO" -- /bin/true >/dev/null 2>&1
}

if ! distro_exists; then
    n8n_log "Creating the dedicated Ubuntu 24.04 proot container..."
    if proot-distro install --help 2>&1 | grep -q -- '--name'; then
        proot-distro install --name "$DISTRO" ubuntu:24.04 || \
            proot-distro install --name "$DISTRO" ubuntu
    else
        # Older proot-distro releases have no --name option. Use their default
        # alias rather than attempting a destructive reset.
        DISTRO=ubuntu
        if ! distro_exists; then
            proot-distro install ubuntu:24.04 || proot-distro install ubuntu
        fi
    fi
fi

distro_exists || n8n_die "The proot container $DISTRO is unavailable. Run proot-distro list and check the installation."

# Create the host-owned runtime configuration once. In particular, never
# regenerate N8N_ENCRYPTION_KEY on a rerun: losing it makes credentials unreadable.
if [ ! -f "$ENV_FILE" ]; then
    umask 077
    cat >"$ENV_FILE" <<EOF
# Runtime environment for the lightweight route. KEY=VALUE, one per line.
# Keep this file private; it contains the n8n credential encryption key.
N8N_HOST=127.0.0.1
N8N_PORT=4310
N8N_PROTOCOL=http
N8N_SECURE_COOKIE=false
N8N_EDITOR_BASE_URL=http://127.0.0.1:4310/
WEBHOOK_URL=http://127.0.0.1:4310/
N8N_USER_FOLDER=/root/.n8n
N8N_ENCRYPTION_KEY=$(n8n_random_hex 32)
N8N_DIAGNOSTICS_ENABLED=false
N8N_PERSONALIZATION_ENABLED=false
N8N_VERSION_NOTIFICATIONS_ENABLED=false
N8N_TEMPLATES_ENABLED=false
N8N_LOG_LEVEL=info
GENERIC_TIMEZONE=UTC
NODE_OPTIONS=--max-old-space-size=512
EXECUTIONS_DATA_PRUNE=true
EXECUTIONS_DATA_MAX_AGE=168
EOF
fi
chmod 600 "$ENV_FILE"

# Add missing safety defaults without overwriting edits on subsequent runs.
ensure_env_default() {
    local key="$1" value="$2"
    if ! grep -q "^${key}=" "$ENV_FILE"; then
        printf '%s=%s\n' "$key" "$value" >>"$ENV_FILE"
    fi
}
ensure_env_default N8N_HOST 127.0.0.1
ensure_env_default N8N_PORT 4310
ensure_env_default N8N_PROTOCOL http
ensure_env_default N8N_SECURE_COOKIE false
ensure_env_default N8N_USER_FOLDER /root/.n8n
if ! grep -q '^N8N_ENCRYPTION_KEY=' "$ENV_FILE"; then
    printf 'N8N_ENCRYPTION_KEY=%s\n' "$(n8n_random_hex 32)" >>"$ENV_FILE"
fi
ensure_env_default NODE_OPTIONS --max-old-space-size=512
chmod 600 "$ENV_FILE"
GUEST_N8N_USER_FOLDER="$(sed -n 's/^N8N_USER_FOLDER=//p' "$ENV_FILE" | tail -n 1)"
GUEST_N8N_USER_FOLDER="${GUEST_N8N_USER_FOLDER:-/root/.n8n}"
case "$GUEST_N8N_USER_FOLDER" in
    /*) ;;
    *) n8n_die "N8N_USER_FOLDER must be an absolute path inside the proot container." ;;
esac
case "$GUEST_N8N_USER_FOLDER" in
    *[!A-Za-z0-9_./-]*) n8n_die "N8N_USER_FOLDER may contain only letters, digits, '/', '.', '_' and '-'." ;;
esac
[ "$GUEST_N8N_USER_FOLDER" != / ] || n8n_die "N8N_USER_FOLDER cannot be the container's / directory."

cat >"$CONFIG_FILE" <<EOF
# Generated by install-lightweight.sh; sourced by n8n-termux.
LIGHTWEIGHT_DISTRO=$(printf '%q' "$DISTRO")
LIGHTWEIGHT_N8N_VERSION=$(printf '%q' "$N8N_VERSION")
LIGHTWEIGHT_NODE_VERSION=$(printf '%q' "$NODE_VERSION")
EOF
chmod 600 "$CONFIG_FILE"

n8n_log "Installing build prerequisites, Node, and n8n inside $DISTRO (this can take several minutes)..."
# proot-distro passes the command arguments through to the guest. The script
# arrives on stdin, so no host paths or shell quoting leak into the guest.
proot-distro login "$DISTRO" -- /usr/bin/env \
    "N8N_VERSION=$N8N_VERSION" "NODE_VERSION=$NODE_VERSION" \
    "N8N_USER_FOLDER=$GUEST_N8N_USER_FOLDER" \
    DEBIAN_FRONTEND=noninteractive /bin/bash -s <<'GUEST_SCRIPT'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
unset NODE_OPTIONS || true

# n8n also creates this on demand, but create it during installation so a
# detached launcher never depends on first-start directory initialization.
# This is the proot container's root, not Android root.
N8N_USER_FOLDER="${N8N_USER_FOLDER:-/root/.n8n}"
case "$N8N_USER_FOLDER" in
    /*) ;;
    *) printf 'N8N_USER_FOLDER must be absolute\n' >&2; exit 1 ;;
esac
case "$N8N_USER_FOLDER" in
    *[!A-Za-z0-9_./-]*) printf 'N8N_USER_FOLDER contains unsupported characters\n' >&2; exit 1 ;;
esac
[ "$N8N_USER_FOLDER" != / ] || { printf 'N8N_USER_FOLDER cannot be /\n' >&2; exit 1; }
install -d -m 700 "$N8N_USER_FOLDER"

apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates curl xz-utils build-essential python3 pkg-config \
    libssl-dev libsqlite3-dev git

case "$(uname -m)" in
    aarch64|arm64) node_arch=arm64 ;;
    *) printf 'Unsupported guest architecture: %s\n' "$(uname -m)" >&2; exit 1 ;;
esac
node_archive="node-v${NODE_VERSION}-linux-${node_arch}.tar.xz"
node_base="https://nodejs.org/dist/v${NODE_VERSION}"
work="$(mktemp -d)"
cleanup() { rm -rf "$work"; }
trap cleanup EXIT

curl -fsSL --retry 3 "$node_base/SHASUMS256.txt" -o "$work/SHASUMS256.txt"
expected="$(awk -v f="$node_archive" '$2 == f { print $1; exit }' "$work/SHASUMS256.txt")"
[ -n "$expected" ] || { printf 'No SHA-256 entry for %s\n' "$node_archive" >&2; exit 1; }
curl -fsSL --retry 3 "$node_base/$node_archive" -o "$work/$node_archive"
printf '%s  %s\n' "$expected" "$work/$node_archive" | sha256sum -c -

rm -rf /opt/node24
mkdir -p /opt/node24
tar -xJf "$work/$node_archive" -C /opt/node24 --strip-components=1
ln -sfn /opt/node24/bin/node /usr/local/bin/node
ln -sfn /opt/node24/bin/npm /usr/local/bin/npm
ln -sfn /opt/node24/bin/npx /usr/local/bin/npx
hash -r
node --version
npm --version

npm config set -g fund false
npm config set -g audit false
npm config set -g update-notifier false
npm config set -g cache /tmp/n8n-npm-cache
npm install -g --prefix /opt/node24 "n8n@${N8N_VERSION}" --no-audit --no-fund --loglevel=error
# npm installs beside the real Node prefix, not necessarily beside the npm
# symlink. Expose the exact binary used by the host-side launcher.
ln -sfn /opt/node24/bin/n8n /usr/local/bin/n8n
/usr/local/bin/n8n --version

# Keep the phone's storage footprint small; the global installation remains.
rm -rf /tmp/n8n-npm-cache /root/.npm /var/lib/apt/lists/*
apt-get clean
GUEST_SCRIPT

printf '%s\n' "$N8N_VERSION" >"$N8N_CONFIG_DIR/installed-lightweight"
chmod 600 "$N8N_CONFIG_DIR/installed-lightweight"
n8n_log "Lightweight installation complete. Data will live in /root/.n8n inside $DISTRO."
n8n_log "Start it with: n8n-up lightweight"
