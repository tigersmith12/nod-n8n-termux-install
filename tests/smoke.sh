#!/usr/bin/env bash
# Offline smoke tests. No real Termux, Android, proot, QEMU, or network is used.
set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
PID_TO_CLEAN=""
cleanup() {
    if [ -n "$PID_TO_CLEAN" ]; then
        kill -KILL -- "-$PID_TO_CLEAN" 2>/dev/null || kill -KILL "$PID_TO_CLEAN" 2>/dev/null || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
assert_contains() {
    local file="$1" text="$2"
    grep -Fq -- "$text" "$file" || fail "$file does not contain: $text"
}

printf '1/7  Shell syntax\n'
for file in "$ROOT/install.sh" "$ROOT"/scripts/*.sh "$ROOT/scripts/n8n-termux" "$ROOT/scripts/n8n-adb" "$ROOT/scripts/n8n-vm" "$ROOT/scripts/n8n-diagnose" "$ROOT/scripts/n8n-sandbox-share" "$ROOT/scripts/sandbox-guest-check.sh"; do
    bash -n "$file"
done
dash -n "$ROOT/scripts/vm-guest-setup.sh"
bash "$ROOT/install.sh" --help >/dev/null

printf '2/7  Idempotent Termux configuration\n'
CONFIG_HOME="$TMP/config-home"
mkdir -p "$CONFIG_HOME/.termux"
printf 'allow-external-apps=false\nother-setting=keep-me\nallow-external-apps = false\n' >"$CONFIG_HOME/.termux/termux.properties"
HOME="$CONFIG_HOME"
export HOME
# shellcheck source=../scripts/common.sh
. "$ROOT/scripts/common.sh"
n8n_configure_termux >/dev/null 2>&1
n8n_configure_termux >/dev/null 2>&1
[ "$(grep -c '^allow-external-apps=true$' "$CONFIG_HOME/.termux/termux.properties")" -eq 1 ] || fail 'allow-external-apps was not set exactly once'
assert_contains "$CONFIG_HOME/.termux/termux.properties" 'other-setting=keep-me'
for file in "$CONFIG_HOME/.bashrc" "$CONFIG_HOME/.profile" "$CONFIG_HOME/.config/fish/config.fish"; do
    [ "$(grep -Fc '# >>> n8n-termux PATH >>>' "$file")" -eq 1 ] || fail "duplicate PATH block in $file"
done
assert_contains "$CONFIG_HOME/.config/fish/config.fish" 'set -gx PATH $HOME/.local/bin $PATH'

printf '3/7  Readiness precedes browser and detached lightweight stop works\n'
LAUNCH_HOME="$TMP/launch-home"
LAUNCH_BIN="$TMP/launch-bin"
mkdir -p "$LAUNCH_HOME/.config/n8n-termux" "$LAUNCH_BIN"
cp "$ROOT/scripts/n8n-termux" "$LAUNCH_BIN/n8n-termux"
chmod +x "$LAUNCH_BIN/n8n-termux"
ln -s "$LAUNCH_BIN/n8n-termux" "$LAUNCH_BIN/n8n-up"
ln -s "$LAUNCH_BIN/n8n-termux" "$LAUNCH_BIN/n8n-down"
printf 'lightweight\n' >"$LAUNCH_HOME/.config/n8n-termux/default-route"
printf '2.50.15\n' >"$LAUNCH_HOME/.config/n8n-termux/installed-lightweight"
printf 'LIGHTWEIGHT_DISTRO=n8n\n' >"$LAUNCH_HOME/.config/n8n-termux/lightweight.conf"
printf 'N8N_PORT=4310\n' >"$LAUNCH_HOME/.config/n8n-termux/lightweight.env"
REAL_SLEEP="$(command -v sleep)"
cat >"$LAUNCH_BIN/curl" <<'EOF'
#!/usr/bin/env bash
n=0
[ ! -f "$TEST_COUNT" ] || n="$(cat "$TEST_COUNT")"
n=$((n + 1))
printf '%s\n' "$n" >"$TEST_COUNT"
printf 'curl:%s\n' "$n" >>"$TEST_EVENTS"
[ "$n" -ge 3 ]
EOF
cat >"$LAUNCH_BIN/nmap" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$LAUNCH_BIN/proot-distro" <<EOF
#!/usr/bin/env bash
printf 'proot\n' >>"\$TEST_EVENTS"
trap 'exit 0' TERM INT
while :; do $REAL_SLEEP 1; done
EOF
cat >"$LAUNCH_BIN/termux-wake-lock" <<'EOF'
#!/usr/bin/env bash
printf 'wake\n' >>"$TEST_EVENTS"
EOF
cat >"$LAUNCH_BIN/termux-wake-unlock" <<'EOF'
#!/usr/bin/env bash
printf 'unlock\n' >>"$TEST_EVENTS"
EOF
cat >"$LAUNCH_BIN/termux-open-url" <<'EOF'
#!/usr/bin/env bash
printf 'open:%s\n' "$*" >>"$TEST_EVENTS"
EOF
cat >"$LAUNCH_BIN/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$LAUNCH_BIN/"*
export TEST_COUNT="$TMP/curl-count" TEST_EVENTS="$TMP/launch-events"
HOME="$LAUNCH_HOME" PATH="$LAUNCH_BIN:/usr/bin:/bin" N8N_READY_TIMEOUT=10 "$LAUNCH_BIN/n8n-up" lightweight >/dev/null
PID_TO_CLEAN="$(cat "$LAUNCH_HOME/.local/share/n8n-termux/lightweight/n8n.pid")"
assert_contains "$TEST_EVENTS" 'wake'
assert_contains "$TEST_EVENTS" 'proot'
assert_contains "$TEST_EVENTS" 'curl:3'
assert_contains "$TEST_EVENTS" 'open:http://127.0.0.1:4310'
# The successful health response and browser event must be ordered.
awk -F: '/^curl:3$/{healthy=NR} /^open:/{opened=NR} END{exit !(healthy && opened && healthy < opened)}' "$TEST_EVENTS" || fail 'browser opened before readiness'
HOME="$LAUNCH_HOME" PATH="$LAUNCH_BIN:/usr/bin:/bin" "$LAUNCH_BIN/n8n-down" lightweight >/dev/null
if kill -0 "$PID_TO_CLEAN" 2>/dev/null; then
    fail 'lightweight process survived n8n-down'
fi
PID_TO_CLEAN=""
assert_contains "$TEST_EVENTS" 'unlock'

printf '4/7  ADB discovery, exact settings, verification, and restore\n'
ADB_HOME="$TMP/adb-home"
ADB_BIN_DIR="$TMP/adb-bin"
mkdir -p "$ADB_BIN_DIR"
cat >"$ADB_BIN_DIR/adb" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ADB_LOG"
if [ "$1" = devices ]; then
    printf 'List of devices attached\n'
    if [ -f "$ADB_CONNECTED" ]; then
        if [ "${ADB_STUB_LOCALHOST:-0}" = 1 ]; then printf 'localhost:43210 device\n'; else printf '127.0.0.1:43210 device\n'; fi
    fi
    exit 0
fi
if [ "$1" = mdns ]; then exit 0; fi
if [ "$1" = connect ]; then printf '%s\n' "$2" >"$ADB_CONNECTED"; exit 0; fi
if [ "$1" = '-s' ] && [ "$3" = get-state ]; then
    if [ -f "$ADB_CONNECTED" ] && [ "$2" = "$(cat "$ADB_CONNECTED")" ]; then printf 'device\n'; else printf 'offline\n'; fi
    exit 0
fi
if [ "$1" = '-s' ] && [ "$3" = shell ] && [ "$4" = getprop ]; then printf '15\n'; exit 0; fi
if [ "$1" = '-s' ] && [ "$3" = shell ] && [ "$4" = /system/bin/device_config ]; then
    case "$5" in
        set_sync_disabled_for_tests)
            if [ "${ADB_STUB_FAIL_SYNC:-0}" = 1 ]; then exit 1; fi
            printf '%s\n' "$6" >"$ADB_SYNC"
            ;;
        put)
            if [ "${ADB_STUB_FAIL_PUT:-0}" = 1 ]; then exit 1; fi
            printf '%s\n' "$8" >"$ADB_MAX"
            ;;
        delete) printf 'null\n' >"$ADB_MAX" ;;
        get)
            if [ "${ADB_STUB_BAD_READ:-0}" = 1 ]; then printf '123\n'; else cat "$ADB_MAX" 2>/dev/null || printf 'null\n'; fi
            ;;
        is_sync_disabled_for_tests)
            if [ "$(cat "$ADB_SYNC" 2>/dev/null)" = persistent ]; then printf 'true\n'; else printf 'false\n'; fi
            ;;
    esac
    exit 0
fi
exit 0
EOF
cat >"$ADB_BIN_DIR/nmap" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NMAP_LOG"
printf '43210/tcp open unknown\n'
EOF
chmod +x "$ADB_BIN_DIR/adb" "$ADB_BIN_DIR/nmap"
export ADB_LOG="$TMP/adb.log" NMAP_LOG="$TMP/nmap.log" ADB_CONNECTED="$TMP/adb-connected"
export ADB_SYNC="$TMP/adb-sync" ADB_MAX="$TMP/adb-max"
printf 'none\n' >"$ADB_SYNC"
printf 'null\n' >"$ADB_MAX"
HOME="$ADB_HOME" ADB_BIN="$ADB_BIN_DIR/adb" NMAP_BIN="$ADB_BIN_DIR/nmap" bash "$ROOT/scripts/n8n-adb" on >"$TMP/adb-on.out" 2>"$TMP/adb-on.err"
assert_contains "$TMP/adb-on.out" 'max_phantom_processes=2147483647'
assert_contains "$TMP/adb-on.out" 'sync_disabled=true'
assert_contains "$ADB_LOG" 'set_sync_disabled_for_tests persistent'
assert_contains "$ADB_LOG" 'put activity_manager max_phantom_processes 2147483647'
assert_contains "$NMAP_LOG" '127.0.0.1'
HOME="$ADB_HOME" ADB_BIN="$ADB_BIN_DIR/adb" NMAP_BIN="$ADB_BIN_DIR/nmap" bash "$ROOT/scripts/n8n-adb" off >"$TMP/adb-off.out" 2>"$TMP/adb-off.err"
assert_contains "$TMP/adb-off.out" 'max_phantom_processes=null'
assert_contains "$TMP/adb-off.out" 'sync_disabled=false'
assert_contains "$ADB_LOG" 'delete activity_manager max_phantom_processes'
assert_contains "$ADB_LOG" 'set_sync_disabled_for_tests none'
# A bad read-back must fail and attempt to restore both device-wide settings.
: >"$ADB_LOG"
if HOME="$ADB_HOME" ADB_BIN="$ADB_BIN_DIR/adb" NMAP_BIN="$ADB_BIN_DIR/nmap" ADB_STUB_BAD_READ=1 bash "$ROOT/scripts/n8n-adb" on >"$TMP/adb-bad.out" 2>"$TMP/adb-bad.err"; then
    fail 'vm-on accepted a mismatched read-back'
fi
assert_contains "$TMP/adb-bad.err" 'Attempted rollback completed'
assert_contains "$ADB_LOG" 'delete activity_manager max_phantom_processes'
assert_contains "$ADB_LOG" 'set_sync_disabled_for_tests none'
[ "$(cat "$ADB_MAX")" = null ] || fail 'rollback did not clear the phantom override'
[ "$(cat "$ADB_SYNC")" = none ] || fail 'rollback did not restore DeviceConfig sync'
# A failed second write must also roll back the first write.
: >"$ADB_LOG"
if HOME="$ADB_HOME" ADB_BIN="$ADB_BIN_DIR/adb" NMAP_BIN="$ADB_BIN_DIR/nmap" ADB_STUB_FAIL_PUT=1 bash "$ROOT/scripts/n8n-adb" on >"$TMP/adb-fail.out" 2>"$TMP/adb-fail.err"; then
    fail 'vm-on ignored a failed phantom-process write'
fi
assert_contains "$ADB_LOG" 'delete activity_manager max_phantom_processes'
assert_contains "$ADB_LOG" 'set_sync_disabled_for_tests none'
[ "$(cat "$ADB_SYNC")" = none ] || fail 'failed write left sync disabled'
HOME="$ADB_HOME" ADB_BIN="$ADB_BIN_DIR/adb" ADB_STUB_LOCALHOST=1 bash "$ROOT/scripts/n8n-adb" status >"$TMP/adb-status.out"
assert_contains "$TMP/adb-status.out" 'target=127.0.0.1:43210'

printf '5/7  Lightweight installer rerun and data directory\n'
bash "$ROOT/tests/lightweight-installer.sh"
printf '6/7  VM installer, seed, and QEMU argv\n'
bash "$ROOT/tests/vm-installer.sh"

printf '7/7  Sandbox sharing and required integration markers\n'
bash "$ROOT/tests/sandbox-share.sh"
assert_contains "$ROOT/scripts/common.sh" 'allow-external-apps=true'
assert_contains "$ROOT/scripts/n8n-termux" 'termux-wake-lock'
assert_contains "$ROOT/scripts/n8n-termux" 'termux-open-url'
assert_contains "$ROOT/scripts/n8n-termux" 'HEALTH_URL="$BASE_URL/healthz"'
assert_contains "$ROOT/scripts/n8n-vm" 'hostfwd=tcp:127.0.0.1:${HTTP_PORT}-:${GUEST_HTTP_PORT}'
assert_contains "$ROOT/scripts/vm-guest-setup.sh" 'searxng'
assert_contains "$ROOT/scripts/vm-guest-setup.sh" 'sandbox'
assert_contains "$ROOT/scripts/install-lightweight.sh" 'install -d -m 700 "$N8N_USER_FOLDER"'
assert_contains "$ROOT/scripts/install-lightweight.sh" 'ln -sfn /opt/node24/bin/n8n /usr/local/bin/n8n'
assert_contains "$ROOT/scripts/install-vm.sh" 'xorriso -as mkisofs'
assert_contains "$ROOT/scripts/install-vm.sh" '-V CIDATA'
assert_contains "$ROOT/scripts/install-vm.sh" 'https://cdn.alpinelinux.org/v${ALPINE_BRANCH}/releases/cloud/'
assert_contains "$ROOT/scripts/vm-guest-setup.sh" 'DO_NOT_TRACK=1'
if grep -Rqs 'genisoimage' "$ROOT/scripts"; then fail 'obsolete genisoimage dependency remains'; fi

printf 'All offline smoke tests passed.\n'
