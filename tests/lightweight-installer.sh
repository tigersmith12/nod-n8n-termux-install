#!/usr/bin/env bash
# Offline installer test: fake Termux/proot, real temporary configuration files.
set -euo pipefail
ROOT="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { printf 'FAIL lightweight installer: %s\n' "$*" >&2; exit 1; }
HOME_DIR="$TMP/home"
CONFIG="$HOME_DIR/.config/n8n-termux"
STUB="$TMP/stub"
mkdir -p "$CONFIG" "$STUB" "$HOME_DIR/.local/share/n8n-termux"
cat >"$CONFIG/lightweight.conf" <<'EOF'
LIGHTWEIGHT_DISTRO=n8n
LIGHTWEIGHT_N8N_VERSION=2.50.15
LIGHTWEIGHT_NODE_VERSION=24.24.0
EOF
KEY=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
printf 'N8N_ENCRYPTION_KEY=%s\nN8N_USER_FOLDER=/root/.n8n\n' "$KEY" >"$CONFIG/lightweight.env"
cat >"$STUB/uname" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -m ]; then printf 'aarch64\n'; else /usr/bin/uname "$@"; fi
EOF
cat >"$STUB/pkg" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$PKG_LOG"
EOF
cat >"$STUB/proot-distro" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$PROOT_LOG"
if [ "${1:-}" = list ]; then printf 'n8n\n'; exit 0; fi
if [ "${1:-}" = login ]; then
    for arg in "$@"; do [ "$arg" != /bin/true ] || exit 0; done
    printf '%s\n' "$@" >"$GUEST_ARGV"
    cat >"$GUEST_STDIN"
    exit 0
fi
exit 0
EOF
chmod +x "$STUB/"*
export PKG_LOG="$TMP/pkg.log" PROOT_LOG="$TMP/proot.log"
export GUEST_ARGV="$TMP/guest.argv" GUEST_STDIN="$TMP/guest.stdin"
run_installer() {
    env HOME="$HOME_DIR" PATH="$STUB:/usr/bin:/bin" \
        N8N_CONFIG_DIR="$CONFIG" N8N_STATE_DIR="$HOME_DIR/.local/share/n8n-termux" \
        N8N_TERMUX_COMMON_PACKAGES_READY=1 N8N_TERMUX_SKIP_PACKAGES=1 \
        "$@" bash "$ROOT/scripts/install-lightweight.sh" >"$TMP/installer.out" 2>"$TMP/installer.err"
}
run_installer N8N_VERSION=2.50.14 NODE_VERSION=24.23.0
grep -Fq 'LIGHTWEIGHT_N8N_VERSION=2.50.14' "$CONFIG/lightweight.conf" || fail 'explicit n8n version did not override saved config'
grep -Fq 'LIGHTWEIGHT_NODE_VERSION=24.23.0' "$CONFIG/lightweight.conf" || fail 'explicit Node version did not override saved config'
grep -Fxq 'N8N_VERSION=2.50.14' "$GUEST_ARGV" || fail 'guest did not receive explicit n8n version'
grep -Fxq 'NODE_VERSION=24.23.0' "$GUEST_ARGV" || fail 'guest did not receive explicit Node version'
grep -Fxq 'N8N_USER_FOLDER=/root/.n8n' "$GUEST_ARGV" || fail 'guest did not receive data directory'
grep -Fxq 'list -q' "$PROOT_LOG" || fail 'installer did not use exact quiet alias listing'
grep -Fq "N8N_ENCRYPTION_KEY=$KEY" "$CONFIG/lightweight.env" || fail 'encryption key changed on first rerun'
# No explicit versions now: the newly saved choices must win over built-ins.
run_installer
grep -Fq 'LIGHTWEIGHT_N8N_VERSION=2.50.14' "$CONFIG/lightweight.conf" || fail 'rerun did not preserve n8n version'
grep -Fq 'LIGHTWEIGHT_NODE_VERSION=24.23.0' "$CONFIG/lightweight.conf" || fail 'rerun did not preserve Node version'
grep -Fq "N8N_ENCRYPTION_KEY=$KEY" "$CONFIG/lightweight.env" || fail 'encryption key changed on second rerun'
if run_installer N8N_VERSION=3.0.0; then fail 'n8n 3.x was accepted by the npm route'; fi
grep -Fq 'not published to npm' "$TMP/installer.err" || fail 'n8n 3.x error was not explained'

# Execute the real guest prologue only as far as a deliberately failing apt-get.
# N8N_USER_FOLDER redirects its install -d operation into this temporary dir.
sed -n "/<<'GUEST_SCRIPT'$/,/^GUEST_SCRIPT$/p" "$ROOT/scripts/install-lightweight.sh" | sed '1d;$d' >"$TMP/guest-prologue.sh"
grep -Fq 'apt-get update' "$TMP/guest-prologue.sh" || fail 'could not extract guest script'
mkdir -p "$TMP/guest-stub"
cat >"$TMP/guest-stub/apt-get" <<'EOF'
#!/usr/bin/env bash
exit 99
EOF
chmod +x "$TMP/guest-stub/apt-get"
if env PATH="$TMP/guest-stub:/usr/bin:/bin" N8N_USER_FOLDER="$TMP/guest-root/.n8n" bash "$TMP/guest-prologue.sh" >"$TMP/prologue.out" 2>"$TMP/prologue.err"; then
    fail 'guest prologue unexpectedly continued past fake apt-get'
else
    rc=$?
fi
[ "$rc" -eq 99 ] || fail "guest prologue stopped at unexpected status $rc"
[ -d "$TMP/guest-root/.n8n" ] || fail 'guest data directory was not created'
[ "$(stat -c '%a' "$TMP/guest-root/.n8n")" = 700 ] || fail 'guest data directory mode is not 0700'
printf 'Lightweight installer rerun, version, secret, and data-directory tests passed.\n'
