#!/usr/bin/env bash
# Shared, idempotent helpers for the Termux installers.
# This file is sourced by install.sh and by the route-specific installers.

n8n_log()  { printf '[n8n] %s\n' "$*"; }
n8n_warn() { printf '[n8n] WARNING: %s\n' "$*" >&2; }
n8n_die()  { printf '[n8n] ERROR: %s\n' "$*" >&2; exit 1; }

n8n_confirm() {
    # Prompt on the terminal, not stdin: curl | bash must still be usable.
    local question="$1" default="${2:-n}" answer
    if [ "${N8N_ASSUME_YES:-0}" = 1 ]; then
        return 0
    fi
    if [ ! -r /dev/tty ]; then
        return 1
    fi
    case "$default" in
        y|Y) printf '%s [Y/n] ' "$question" >/dev/tty ;;
        *)   printf '%s [y/N] ' "$question" >/dev/tty ;;
    esac
    IFS= read -r answer </dev/tty || return 1
    case "$answer" in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
        [Nn]|[Nn][Oo]|'') [ "$default" = y ] || [ "$default" = Y ] ;;
        *) return 1 ;;
    esac
}

n8n_random_hex() {
    local bytes="${1:-32}"
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex "$bytes"
    else
        od -An -N"$bytes" -tx1 /dev/urandom | tr -d ' \n'
    fi
}

n8n_pkg_install() {
    command -v pkg >/dev/null 2>&1 || n8n_die "This installer must run inside Termux (pkg was not found)."
    n8n_log "Installing Termux packages: $*"
    pkg install -y "$@"
}

n8n_pkg_install_with_fallback() {
    local primary="$1" fallback="$2"
    shift 2
    if pkg install -y "$primary" "$@"; then
        return 0
    fi
    n8n_warn "$primary was unavailable; trying $fallback."
    pkg install -y "$fallback" "$@"
}

n8n_ensure_common_packages() {
    [ "${N8N_TERMUX_SKIP_PACKAGES:-0}" = 1 ] && return 0
    [ "${N8N_TERMUX_COMMON_PACKAGES_READY:-0}" = 1 ] && return 0
    command -v pkg >/dev/null 2>&1 || n8n_die "Run this from Termux, not from a proot or an SSH guest shell."
    n8n_log "Refreshing package metadata (no full system upgrade is performed)."
    pkg update -y || n8n_die "pkg update failed. Run termux-change-repo, choose a working mirror, then rerun."
    local packages=(
        ca-certificates curl wget git tar gzip coreutils grep sed gawk nano
        procps openssh android-tools nmap termux-api util-linux socat
    )
    # Do not make fish a dependency for bash users, but configure it when present.
    command -v fish >/dev/null 2>&1 || packages+=(fish)
    n8n_pkg_install "${packages[@]}" || n8n_die "Could not install the common Termux packages."
    N8N_TERMUX_COMMON_PACKAGES_READY=1
    export N8N_TERMUX_COMMON_PACKAGES_READY
}

n8n_configure_termux() {
    local properties="$HOME/.termux/termux.properties"
    local fish_config="$HOME/.config/fish/config.fish"
    local bash_config="$HOME/.bashrc"
    local profile="$HOME/.profile"
    local tmp

    mkdir -p "$HOME/.termux" "$HOME/.config/fish" "$HOME/.local/bin"
    touch "$properties"
    if grep -Eq '^[[:space:]]*allow-external-apps[[:space:]]*=' "$properties"; then
        tmp="${properties}.n8n-tmp"
        awk '
            /^[[:space:]]*allow-external-apps[[:space:]]*=/ {
                if (!seen) print "allow-external-apps=true"
                seen=1
                next
            }
            { print }
        ' "$properties" >"$tmp"
        cat "$tmp" >"$properties"
        rm -f "$tmp"
    else
        printf '\n# Added by n8n-termux-install: allow Termux:API intents.\nallow-external-apps=true\n' >>"$properties"
    fi
    chmod 600 "$properties"

    # Markers make reruns idempotent and leave all unrelated user config intact.
    if ! grep -Fq '# >>> n8n-termux PATH >>>' "$bash_config" 2>/dev/null; then
        cat >>"$bash_config" <<'EOF'

# >>> n8n-termux PATH >>>
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
# <<< n8n-termux PATH <<<
EOF
    fi
    if ! grep -Fq '# >>> n8n-termux PATH >>>' "$profile" 2>/dev/null; then
        cat >>"$profile" <<'EOF'

# >>> n8n-termux PATH >>>
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
# <<< n8n-termux PATH <<<
EOF
    fi
    if ! grep -Fq '# >>> n8n-termux PATH >>>' "$fish_config" 2>/dev/null; then
        cat >>"$fish_config" <<'EOF'

# >>> n8n-termux PATH >>>
if not contains -- $HOME/.local/bin $PATH
    set -gx PATH $HOME/.local/bin $PATH
end
# <<< n8n-termux PATH <<<
EOF
    fi
    chmod 600 "$bash_config" "$profile" "$fish_config" 2>/dev/null || true
    export PATH="$HOME/.local/bin:$PATH"
    n8n_log "Configured allow-external-apps=true and ~/.local/bin for fish and bash."
    n8n_warn "Restart Termux after installation so termux.properties is reloaded."
}

n8n_install_managed() {
    local source="$1" destination="$2" mode="${3:-755}"
    [ -f "$source" ] || n8n_die "Managed file is missing: $source"
    mkdir -p "$(dirname "$destination")"
    if [ -e "$destination" ] && [ ! -L "$destination" ] && ! cmp -s "$source" "$destination"; then
        [ -e "${destination}.pre-n8n-backup" ] || cp -p "$destination" "${destination}.pre-n8n-backup"
    fi
    install -m "$mode" "$source" "$destination"
}

n8n_install_link() {
    local target="$1" link="$2"
    mkdir -p "$(dirname "$link")"
    if [ -e "$link" ] && [ ! -L "$link" ]; then
        [ -e "${link}.pre-n8n-backup" ] || cp -p "$link" "${link}.pre-n8n-backup"
    fi
    ln -sfn "$target" "$link"
}

n8n_http_ready() {
    local url="${1:-http://127.0.0.1:4310/healthz}"
    command -v curl >/dev/null 2>&1 || return 1
    curl --noproxy '*' -fsS --connect-timeout 2 --max-time 4 "$url" >/dev/null 2>&1
}

n8n_port_open() {
    local port="$1"
    if command -v nmap >/dev/null 2>&1; then
        nmap -n -sT -PN --max-retries 0 --host-timeout 3s -p "$port" 127.0.0.1 2>/dev/null \
            | awk -v p="$port" '$1 == p "/tcp" && $2 == "open" { found=1 } END { exit !found }'
    else
        (exec 3<>"/dev/tcp/127.0.0.1/$port") >/dev/null 2>&1
    fi
}

n8n_download() {
    local url="$1" destination="$2" rc
    mkdir -p "$(dirname "$destination")"
    # Resume a partial large download where the server supports it. Curl 33
    # means the server refused the range; only then restart that partial file.
    if curl -fL --retry 3 --retry-delay 2 -C - -o "$destination.part" "$url"; then
        mv -f "$destination.part" "$destination"
        return 0
    else
        rc=$?
    fi
    if [ "$rc" -eq 33 ] && [ -f "$destination.part" ]; then
        n8n_warn "The server refused to resume; restarting this download from byte zero."
        rm -f "$destination.part"
        curl -fL --retry 3 --retry-delay 2 -o "$destination.part" "$url" && \
            mv -f "$destination.part" "$destination"
        return $?
    fi
    return "$rc"
}

n8n_prefix() {
    if [ -n "${PREFIX:-}" ]; then
        printf '%s\n' "$PREFIX"
    else
        printf '%s\n' /data/data/com.termux/files/usr
    fi
}

n8n_write_config_value() {
    # Write a shell assignment without evaluating the value.
    local file="$1" key="$2" value="$3" tmp
    tmp="${file}.tmp"
    if [ -f "$file" ] && grep -q "^${key}=" "$file"; then
        sed "s|^${key}=.*|${key}=$(printf '%s' "$value" | sed 's/[&|]/\\&/g')|" "$file" >"$tmp"
    else
        touch "$file"
        printf '%s=%q\n' "$key" "$value" >>"$tmp"
        cat "$file" >>"$tmp"
    fi
    cat "$tmp" >"$file"
    rm -f "$tmp"
}
