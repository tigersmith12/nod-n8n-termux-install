#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/docker" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$EVENTS"
case "$1" in
 info) exit 0 ;;
 ps)
   case "$*" in *sandbox-api*) printf 'api123\n'; [ "${AMBIGUOUS:-0}" != 1 ] || printf 'api456\n';; *sandbox-runner-1*) printf 'runner123\n';; esac;;
 start) echo "$2" ;;
 inspect)
   case "$3" in
     *NetworkSettings*) printf '172.18.0.2 \n';;
     *Config.Image*) printf 'sandbox-api:1.16.0\n';;
     *State.Health*) printf '%s\n' "${HEALTH:-healthy}";;
     *State.Status*) printf 'running\n';;
     *) exit 1;;
   esac;;
 *) exit 1;;
esac
SH
cat > "$tmp/bin/ssh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$SSH_ARGS"
case "$*" in *'sh -s -- start'*) action=start;; *'sh -s -- status'*) action=status;; *) exit 1;; esac
exec sh -s -- "$action"
SH
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" EVENTS="$tmp/events" SSH_ARGS="$tmp/ssh-args"
: > "$EVENTS"
bash "$ROOT/scripts/n8n-sandbox-share" status > "$tmp/result"
grep -q '172.18.0.2' "$tmp/result"
! grep -q '^start ' "$EVENTS"
grep -q 'StrictHostKeyChecking=yes' "$SSH_ARGS"
: > "$EVENTS"
bash "$ROOT/scripts/n8n-sandbox-share" start --user n8n --port 2223 --identity '/private/key path' > "$tmp/result"
grep -q '^start api123' "$EVENTS" && grep -q '^start runner123' "$EVENTS"
grep -q 'n8n@127.0.0.1' "$SSH_ARGS"
: > "$EVENTS"
if AMBIGUOUS=1 bash "$ROOT/scripts/n8n-sandbox-share" start > /dev/null 2>&1; then echo 'Ambiguous services accepted' >&2; exit 1; fi
! grep -q '^start ' "$EVENTS"
if HEALTH=starting bash "$ROOT/scripts/n8n-sandbox-share" status > /dev/null 2>&1; then echo 'Unhealthy API accepted' >&2; exit 1; fi
if bash "$ROOT/scripts/n8n-sandbox-share" status --user 'bad;id' >/dev/null 2>&1; then exit 1; fi
if bash "$ROOT/scripts/n8n-sandbox-share" status --port 999999 >/dev/null 2>&1; then exit 1; fi
printf 'Sandbox sharing tests passed.\n'
