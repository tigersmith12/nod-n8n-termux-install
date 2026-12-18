#!/bin/sh
# Runs inside the Alpine aarch64 guest, not in Termux.
# Installed by install-vm.sh through a NoCloud seed and launched by cloud-init.
set -eu

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
DO_NOT_TRACK=1
NO_COLOR=1
export PATH DO_NOT_TRACK NO_COLOR
N8N_DIR="${N8N_DIR:-/opt/n8n}"
N8N_VERSION="${N8N_VERSION:-}"
N8N_SETUP_URL="${N8N_SETUP_URL:-https://raw.githubusercontent.com/n8n-io/n8n/master/docker/get-n8n.sh}"
N8N_COMPOSE_URL="${N8N_COMPOSE_URL:-https://raw.githubusercontent.com/n8n-io/n8n/master/docker/get-n8n-compose.yml}"
GENERIC_TIMEZONE="${GENERIC_TIMEZONE:-UTC}"
STATUS_DIR=/var/lib/n8n-termux
LOG_FILE=/var/log/n8n-guest-setup.log
mkdir -p "$STATUS_DIR"

log() { printf '[guest] %s\n' "$*"; }
finish() {
    rc=$?
    if [ "$rc" -ne 0 ]; then
        printf 'failed\n' >"$STATUS_DIR/status"
        log "Setup failed with status $rc; see $LOG_FILE and docker compose logs."
    fi
}
trap finish EXIT

# Optional values are written by the host into this root-only file.
if [ -f /etc/n8n-termux/guest.env ]; then
    # shellcheck disable=SC1091
    . /etc/n8n-termux/guest.env
    N8N_DIR="${N8N_DIR:-/opt/n8n}"
    N8N_VERSION="${N8N_VERSION:-}"
    N8N_SETUP_URL="${N8N_SETUP_URL:-https://raw.githubusercontent.com/n8n-io/n8n/master/docker/get-n8n.sh}"
    N8N_COMPOSE_URL="${N8N_COMPOSE_URL:-https://raw.githubusercontent.com/n8n-io/n8n/master/docker/get-n8n-compose.yml}"
    GENERIC_TIMEZONE="${GENERIC_TIMEZONE:-UTC}"
fi

log "Starting Alpine guest setup; n8n data: $N8N_DIR"
printf 'running\n' >"$STATUS_DIR/status"

# Make the main and community repositories explicit on minimal cloud images.
branch="$(cut -d. -f1,2 /etc/alpine-release)"
touch /etc/apk/repositories
grep -q "alpine/v${branch}/main" /etc/apk/repositories || \
    printf 'https://dl-cdn.alpinelinux.org/alpine/v%s/main\n' "$branch" >>/etc/apk/repositories
grep -q "alpine/v${branch}/community" /etc/apk/repositories || \
    printf 'https://dl-cdn.alpinelinux.org/alpine/v%s/community\n' "$branch" >>/etc/apk/repositories

attempt=0
until apk update; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 12 ] || { log "apk update did not succeed"; exit 1; }
    sleep 5
done
apk add --no-cache ca-certificates curl openssl docker docker-cli-compose openssh sudo util-linux

# Bound log growth on a phone. Existing administrator changes are preserved.
if [ ! -f /etc/docker/daemon.json ]; then
    mkdir -p /etc/docker
    cat >/etc/docker/daemon.json <<'EOF'
{
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "2" },
  "max-concurrent-downloads": 2
}
EOF
fi
if [ -x /etc/init.d/cgroups ]; then
    rc-update add cgroups default >/dev/null 2>&1 || true
    rc-service cgroups start
fi
rc-update add docker default >/dev/null 2>&1 || true
rc-service docker restart

attempt=0
until docker info >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 60 ] || { log "Docker daemon did not start"; exit 1; }
    sleep 2
done
docker compose version
docker info --format 'Docker server {{.ServerVersion}}; driver {{.Driver}}'
# Fail before the multi-gigabyte n8n pull if the guest cannot run a container.
docker run --rm hello-world >/dev/null

# Use n8n's maintained generator for the matched n8n/sandbox image versions,
# unique secrets, mTLS bootstrap, task runners, health checks, and SearXNG JSON.
if [ -f "$N8N_DIR/compose.yml" ] || [ -f "$N8N_DIR/.env" ]; then
    if [ ! -f "$N8N_DIR/compose.yml" ] || [ ! -f "$N8N_DIR/.env" ]; then
        log "Incomplete generator output in $N8N_DIR; preserving it for recovery. Back it up, remove only the incomplete file after review, and rerun this script."
        exit 1
    fi
else
    mkdir -p "$N8N_DIR"
    curl -fsSL --retry 3 "$N8N_SETUP_URL" -o /tmp/get-n8n.sh
    [ -s /tmp/get-n8n.sh ] || { log "Empty n8n setup download"; exit 1; }
    if [ -n "$N8N_VERSION" ]; then
        N8N_DIR="$N8N_DIR" N8N_COMPOSE_URL="$N8N_COMPOSE_URL" sh /tmp/get-n8n.sh --no-start --version "$N8N_VERSION"
    else
        N8N_DIR="$N8N_DIR" N8N_COMPOSE_URL="$N8N_COMPOSE_URL" sh /tmp/get-n8n.sh --no-start
    fi
fi
[ -f "$N8N_DIR/compose.yml" ] || { log "Compose file was not generated"; exit 1; }
[ -f "$N8N_DIR/.env" ] || { log "Environment file was not generated"; exit 1; }

if [ ! -f "$N8N_DIR/searxng-settings.yml" ]; then
    cat >"$N8N_DIR/searxng-settings.yml" <<'EOF'
use_default_settings: true
search:
  formats:
    - html
    - json
EOF
fi

set_env() {
    key="$1"
    value="$2"
    # Values are data, not sed replacement syntax. Keys above are fixed.
    escaped=$(printf '%s' "$value" | sed -e 's/\\/\\\\/g' -e 's/&/\\&/g' -e 's/|/\\|/g')
    if grep -q "^${key}=" "$N8N_DIR/.env"; then
        sed -i "s|^${key}=.*|${key}=${escaped}|" "$N8N_DIR/.env"
    else
        printf '%s=%s\n' "$key" "$value" >>"$N8N_DIR/.env"
    fi
}
ensure_env() {
    key="$1"
    value="$2"
    grep -q "^${key}=" "$N8N_DIR/.env" || printf '%s=%s\n' "$key" "$value" >>"$N8N_DIR/.env"
}
random_hex() {
    openssl rand -hex 32
}

# QEMU forwards Android 127.0.0.1:4310 to guest port 5678. The guest must
# listen on all of its interfaces; the Android-side forward remains loopback.
set_env N8N_HOST 0.0.0.0
set_env N8N_PORT 5678
set_env N8N_PROTOCOL http
set_env N8N_SECURE_COOKIE false
set_env N8N_EDITOR_BASE_URL http://127.0.0.1:4310/
set_env WEBHOOK_URL http://127.0.0.1:4310/
set_env N8N_DIAGNOSTICS_ENABLED false
set_env N8N_PERSONALIZATION_ENABLED false
set_env N8N_VERSION_NOTIFICATIONS_ENABLED false
set_env N8N_INSTANCE_AI_SEARXNG_URL http://searxng:8080
set_env GENERIC_TIMEZONE "$GENERIC_TIMEZONE"
set_env NODE_OPTIONS --max-old-space-size=1024
set_env EXECUTIONS_DATA_PRUNE true
set_env EXECUTIONS_DATA_MAX_AGE 168
if ! grep -q '^N8N_ENCRYPTION_KEY=' "$N8N_DIR/.env"; then
    ensure_env N8N_ENCRYPTION_KEY "$(random_hex)"
fi
chmod 600 "$N8N_DIR/.env"

log "Pulling/starting n8n, task runners, n8n-sandbox, and SearXNG; this is the long step on TCG..."
export DOCKER_CLIENT_TIMEOUT=300
export COMPOSE_HTTP_TIMEOUT=300
docker compose -f "$N8N_DIR/compose.yml" up -d --quiet-pull

attempt=0
until curl -fsS --max-time 4 http://127.0.0.1:5678/healthz >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 180 ] || { log "n8n guest health check timed out"; docker compose -f "$N8N_DIR/compose.yml" ps; exit 1; }
    sleep 3
done
printf 'ready\n' >"$STATUS_DIR/status"
log "Guest n8n is healthy; Android can now use http://127.0.0.1:4310."
docker compose -f "$N8N_DIR/compose.yml" ps
