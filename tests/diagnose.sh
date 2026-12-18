#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home/nod-vm" "$tmp/bin"
printf 'TOP_SECRET_WORKFLOW' > "$tmp/home/nod-vm/nod-disk.qcow2"
printf 'SECRET_TOKEN' > "$tmp/home/.env"
cat > "$tmp/bin/ssh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$SSH_ARGS"
cat >/dev/null
printf 'Guest architecture: aarch64\n'
SH
chmod +x "$tmp/bin/ssh"
export HOME="$tmp/home" PATH="$tmp/bin:$PATH" SSH_ARGS="$tmp/ssh-args"
bash "$ROOT/scripts/n8n-diagnose" >/dev/null
[ ! -e "$SSH_ARGS" ]
report=$(find "$HOME" -maxdepth 1 -name 'n8n-diagnostic.*.txt' | head -n 1)
[ "$(stat -c %a "$report")" = 600 ]
grep -q 'nod-vm/nod-disk.qcow2: file' "$report"
! grep -Eq 'TOP_SECRET_WORKFLOW|SECRET_TOKEN' "$report"
bash "$ROOT/scripts/n8n-diagnose" --guest --ssh-user n8n --ssh-port 2022 >/dev/null
grep -q -- '-p 2022 n8n@127.0.0.1' "$SSH_ARGS"
if bash "$ROOT/scripts/n8n-diagnose" --ssh-user 'root;bad' >/dev/null 2>&1; then exit 1; fi
if bash "$ROOT/scripts/n8n-diagnose" --ssh-port 999999 >/dev/null 2>&1; then exit 1; fi
echo 'diagnostic tests passed'
