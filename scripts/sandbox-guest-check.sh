#!/bin/sh
# Fixed guest-side operations, sent over SSH by n8n-sandbox-share.
# Does not read .env, print secrets, recreate containers, or change SSH settings.
set -eu
command -v docker >/dev/null 2>&1 || { echo 'Docker is not installed in the guest.' >&2; exit 1; }
dc() { docker "$@"; }
if ! docker info >/dev/null 2>&1; then
    if command -v sudo >/dev/null 2>&1 && sudo -n docker info >/dev/null 2>&1; then
        dc() { sudo -n docker "$@"; }
    else
        echo 'Docker is unavailable, or this SSH user lacks Docker access / passwordless sudo.' >&2; exit 1
    fi
fi
find_one() {
    label=$1
    ids=$(dc ps -a --filter "label=com.docker.compose.service=$label" --format '{{.ID}}')
    count=$(printf '%s\n' "$ids" | awk 'NF {n++} END {print n+0}')
    if [ "$count" != 1 ]; then
        printf 'Expected exactly one %s container; found %s. No containers changed.\n' "$label" "$count" >&2
        return 1
    fi
    printf '%s\n' "$ids"
}
# Resolve both before starting either, to fail closed on ambiguous installations.
api=$(find_one sandbox-api)
runner=$(find_one sandbox-runner-1)
case "${1:-status}" in
    start)
        dc start "$api" >/dev/null
        dc start "$runner" >/dev/null
        ;;
    status) ;;
    *) echo 'Invalid guest action.' >&2; exit 2 ;;
esac
api_state=$(dc inspect --format '{{.State.Status}}' "$api")
runner_state=$(dc inspect --format '{{.State.Status}}' "$runner")
health=$(dc inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$api")
image=$(dc inspect --format '{{.Config.Image}}' "$api")
printf 'Sandbox API: %s; health: %s; image: %s\n' "$api_state" "$health" "$image"
printf 'Sandbox runner: %s\n' "$runner_state"
[ "$api_state" = running ] && [ "$runner_state" = running ] || { echo 'Both containers must be running.' >&2; exit 1; }
ips=$(dc inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$api")
set -- $ips
[ "$#" -eq 1 ] || { echo 'Cannot choose a unique API IPv4 address; inspect networks manually.' >&2; exit 1; }
case "$1" in *[!0-9.]*|'') echo 'Unexpected API address.' >&2; exit 1;; esac
printf 'Sandbox API guest Docker IPv4: %s\n' "$1"
printf 'This address can change when the container is recreated.\n'
if [ "$health" != healthy ]; then
    printf 'API health is not confirmed; wait and run status again.\n' >&2
    exit 1
fi
printf 'API is healthy; runner registration and actual tasks are not verified.\n'
