# Lightweight route: proot-distro + npm (no Docker)

Use this route for the lowest phone overhead. It runs n8n inside a dedicated Ubuntu 24.04 proot container with an official linux-arm64 Node 24 runtime and a pinned n8n 2.x npm package. It does **not** install Docker, QEMU, PM2, SearXNG, or the n8n sandbox.

## Compatibility you must know

- n8n 3.0+ is not published to npm; the npm package remains on the 2.x line. This installer defaults to **n8n 2.50.15** and **Node 24.24.0** in this checkout. See [n8n's npm installation notes](https://docs.n8n.io/deploy/host-n8n/install-options/install-with-npm) before choosing another version.
- n8n Assistant is not available through the npm installation method. Use the VM/Docker route or a remote current n8n host if you need it.
- proot is not a real kernel container. Most linux-arm64/glibc Node packages work, but a future native module can still require a patch or a different route. Termux currently packages proot-distro 5.11.0 (a Python implementation); its quiet-list/install/login interfaces were source-checked, but its detached session behavior still needs your on-device test.
- The default listener is `127.0.0.1:4310`, so the editor is for the phone itself. `N8N_SECURE_COOKIE=false` is appropriate only for this local HTTP setup; do not expose it to an untrusted LAN or the internet without HTTPS and a deliberate security review.

## Install

From fish, using the downloaded entry point described in the README:

```fish
bash "$HOME/.cache/n8n-termux-install.sh" --lightweight
```

Or install without starting it immediately:

```fish
bash "$HOME/.cache/n8n-termux-install.sh" --lightweight --no-start
```

The installer performs these steps:

1. Installs common Termux tools and `proot-distro`, configures `allow-external-apps=true`, and adds `~/.local/bin` to fish and bash.
2. Creates or reuses the dedicated `n8n` proot container using exact `proot-distro list -q` aliases; it never resets an existing container.
3. Writes `~/.config/n8n-termux/lightweight.env` with mode `0600`, generates an encryption key once, and creates the configured n8n data directory with mode `0700` in the guest.
4. Installs minimal Ubuntu build prerequisites, verifies the official Node archive against its published SHA-256 list, installs the pinned npm release under `/opt/node24`, and links its real n8n binary into `/usr/local/bin`.
5. Installs `n8n-up`, `n8n-down`, `n8n-status`, `n8n-logs`, and `n8n-open` in `~/.local/bin`.

Restart Termux completely after the first run, then start n8n:

```fish
n8n-up lightweight
```

The launcher acquires a wake lock, waits for `http://127.0.0.1:4310/healthz`, and only then opens `http://127.0.0.1:4310`. Create the owner account in the browser on first launch.

## Daily use

```fish
n8n-status lightweight
```

```fish
n8n-logs lightweight
```

```fish
n8n-down lightweight
```

```fish
n8n-up lightweight
```

To open an already running instance without starting a second one:

```fish
n8n-open lightweight
```

To allow more startup time on a slow phone or connection:

```fish
env N8N_READY_TIMEOUT=900 n8n-up lightweight
```

The wake lock remains held while n8n is running so Android is less likely to suspend it. Stop n8n when you do not need it to save battery. Also exclude Termux and Termux:API from Samsung battery optimization; the wake lock is not a substitute for that setting.

## Files and data

| Path | Purpose |
|---|---|
| `~/.config/n8n-termux/lightweight.env` | Runtime settings and the credential encryption key; keep it private and mode `0600`. |
| `~/.config/n8n-termux/lightweight.conf` | Selected proot name and pinned Node/n8n versions. |
| `~/.local/share/n8n-termux/lightweight/n8n.pid` | PID of the detached host-side proot session. |
| `~/.local/share/n8n-termux/lightweight/n8n.log` | n8n/proot console log used by `n8n-logs`. |
| `/root/.n8n` inside the `n8n` proot (default) | Workflows, SQLite database, credentials, and other n8n data. The installer creates the configured `N8N_USER_FOLDER` with mode `0700`. This is not Android root. |

Edit settings with:

```fish
nano "$HOME/.config/n8n-termux/lightweight.env"
```

Keep one `KEY=VALUE` assignment per line, with no `export` and no spaces in values. The launcher passes assignments directly to the guest without evaluating them as shell code. `N8N_USER_FOLDER` must be a simple absolute guest path using only letters, digits, `/`, `.`, `_`, and `-`; if you change it, rerun the lightweight installer so it creates the new directory with mode `0700`. Preserve `N8N_ENCRYPTION_KEY`; back it up securely before experimenting. After editing ordinary runtime settings, restart:

```fish
n8n-down lightweight; and n8n-up lightweight
```

Useful defaults include a 512 MiB Node heap (`NODE_OPTIONS=--max-old-space-size=512`), UTC, disabled diagnostics/personalization/templates/version notifications, and execution-history pruning after 168 hours. Increase the heap only when a real workflow needs it; a larger heap can make Android kill other apps.

## Verify the guest runtime

```fish
proot-distro login n8n -- /usr/local/bin/node --version
```

```fish
proot-distro login n8n -- /usr/local/bin/n8n --version
```

```fish
proot-distro login n8n -- /usr/local/bin/node -p "process.platform + ' ' + process.arch + ' ' + process.version"
```

The expected architecture is `linux arm64` with a Node 24 version. If your proot alias is not `n8n`, check `~/.config/n8n-termux/lightweight.conf` and substitute that alias in these commands.

## Update deliberately

Back up first, stop n8n, review the [n8n releases](https://github.com/n8n-io/n8n/releases), and choose an exact **2.x** release. For example, this reinstall command uses the checkout's current default; replace the version only with a reviewed 2.x release:

```fish
n8n-down lightweight
```

```fish
env N8N_VERSION=2.50.15 bash "$HOME/.cache/n8n-termux-install.sh" --lightweight --no-start
```

```fish
n8n-up lightweight
```

The installer preserves the existing encryption key and proot data. It does not automatically migrate a database backward. To roll back, use a backup and follow n8n's `db:revert` guidance rather than simply installing an older package over a migrated database.

Node is also pinned. To choose a reviewed Node 24 patch release during a reinstall:

```fish
env NODE_VERSION=24.24.0 bash "$HOME/.cache/n8n-termux-install.sh" --lightweight --no-start
```

## Backup and restore

Stop n8n before making a consistent backup:

```fish
n8n-down lightweight
```

Copy the host configuration, including the encryption key and exact version choices, to a private location:

```fish
cp "$HOME/.config/n8n-termux/lightweight.env" "$HOME/n8n-lightweight-env.backup"; and cp "$HOME/.config/n8n-termux/lightweight.conf" "$HOME/n8n-lightweight-conf.backup"; and chmod 600 "$HOME/n8n-lightweight-env.backup" "$HOME/n8n-lightweight-conf.backup"
```

Stream the proot data directory into a host tar archive:

```fish
proot-distro login n8n -- /bin/tar -C /root -czf - .n8n > "$HOME/n8n-lightweight-backup.tar.gz"
```

Keep all three files together, offline, and private. Do not commit them to Git or send them to an untrusted chat/cloud folder. The tar command above is for the default `/root/.n8n`; adjust both tar paths if you customized `N8N_USER_FOLDER`.

To restore, use a **fresh** proot container and the exact versions recorded in the backed-up `lightweight.conf`. On the same phone, replacing the existing container is destructive, so verify the backup first and only then run:

```fish
n8n-down lightweight; and proot-distro remove n8n
```

Restore the host files:

```fish
cp "$HOME/n8n-lightweight-env.backup" "$HOME/.config/n8n-termux/lightweight.env"; and cp "$HOME/n8n-lightweight-conf.backup" "$HOME/.config/n8n-termux/lightweight.conf"; and chmod 600 "$HOME/.config/n8n-termux/lightweight.env" "$HOME/.config/n8n-termux/lightweight.conf"
```

Read the saved versions:

```fish
cat "$HOME/.config/n8n-termux/lightweight.conf"
```

Reinstall with those exact values. This example shows the current defaults; **replace them with your backed-up values** if they differ:

```fish
env N8N_VERSION=2.50.15 NODE_VERSION=24.24.0 bash "$HOME/.cache/n8n-termux-install.sh" --lightweight --no-start
```

Extract the archive as the proot root user, then start:

```fish
proot-distro login n8n -- /bin/tar -C /root -xzf - < "$HOME/n8n-lightweight-backup.tar.gz"
```

```fish
n8n-up lightweight
```

Do not extract an old archive over a newer, already-migrated database without following n8n's migration/rollback documentation. Test the restore before deleting the original.

## Troubleshooting

### n8n does not become ready

```fish
n8n-status lightweight
```

```fish
n8n-logs lightweight
```

```fish
nmap -n -sT -PN -p 4310 127.0.0.1
```

If another process owns 4310, stop it or stop the other route with `n8n-down vm`. Do not run both routes together. If the recorded process exited or you no longer need a timed-out start, run `n8n-down lightweight` to clear the active marker and release the wake lock. If the log shows a native npm/module error, verify Node and architecture with the commands above, then rerun the installer while connected to power and a stable network. The installer keeps the npm error visible rather than hiding it behind a generic success message. For proot alias/install problems, inspect `proot-distro list -q` and the original proot-distro error; do not reset a container that contains data.

### Android kills Termux with `Process completed (signal 9)`

Check battery optimization and available memory first. Android's phantom-process setting is optional and device-wide; after reading the safety notes in the README and pairing Wireless Debugging, you can inspect or apply it explicitly:

```fish
vm-status
```

```fish
vm-on
```

Revert it with `vm-off`. This does not fix low-memory kills or Samsung battery restrictions.

### Browser or wake-lock command is unavailable

Install Termux:API from the same source as Termux, install the `termux-api` package, restart Termux, and verify the property:

```fish
grep -n '^allow-external-apps=' "$HOME/.termux/termux.properties"
```

Then use `n8n-open lightweight`; do not open the URL before the health check when using the managed launcher.

### Public webhooks do not work

`WEBHOOK_URL=http://127.0.0.1:4310/` is intentionally local. A phone-only loopback listener cannot receive internet webhooks. Configure a reputable HTTPS tunnel/reverse proxy, set the public `WEBHOOK_URL` and editor URL, and review n8n's security guidance before exposing anything. The lightweight route does not install Docker or n8n's Docker-based tunnel for you.

## Remove the lightweight route

**This deletes the proot container and its workflows/credentials.** Export a backup first, stop n8n, and only then run:

```fish
n8n-down lightweight; and proot-distro remove n8n
```

The host configuration and backup files are left in place for you to review and remove manually.
