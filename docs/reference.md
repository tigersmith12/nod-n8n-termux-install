# Shared command, ADB, and troubleshooting reference

Every Termux command in this document is one line and fish-safe. Commands passed through `n8n-vm ssh '...'` are single-line guest commands too; the outer fish quotes prevent fish from interpreting guest shell operators.

## Fish and bash PATH

Reload fish after installation:

```fish
source "$HOME/.config/fish/config.fish"
```

Reload bash:

```bash
source "$HOME/.bashrc"
```

Check that fish can see the managed commands:

```fish
contains -- "$HOME/.local/bin" $PATH; and echo PATH-ok; or echo PATH-missing
```

Check the Termux property:

```fish
grep -n '^allow-external-apps=' "$HOME/.termux/termux.properties"
```

If you edit properties manually, use:

```fish
nano "$HOME/.termux/termux.properties"
```

Then completely restart Termux. Opening another tab is not always enough to reload `termux.properties`.

For a temporary one-command timeout or log length, prefer `env`, which works in both fish and bash:

```fish
env N8N_READY_TIMEOUT=900 N8N_LOG_LINES=120 n8n-up vm
```

## Launcher diagnostics

Check both installed routes:

```fish
n8n-status
```

Check one route:

```fish
n8n-status lightweight
```

Read recent logs:

```fish
n8n-logs lightweight
```

```fish
n8n-logs vm
```

Test the health endpoint directly without opening a browser:

```fish
curl --noproxy '*' -fsS --connect-timeout 2 --max-time 4 http://127.0.0.1:4310/healthz
```

Check whether something is listening on the shared port:

```fish
nmap -n -sT -PN -p 4310 127.0.0.1
```

Open only through the managed readiness gate:

```fish
n8n-open lightweight
```

The launcher itself runs `termux-wake-lock` on start and `termux-wake-unlock` on stop. For manual testing only, the individual commands are:

```fish
termux-wake-lock
```

```fish
termux-wake-unlock
```

Do not hold a wake lock indefinitely just to keep a phone-hot VM alive; stop the route when finished.

## Wireless Debugging setup on the phone

1. Enable Developer options (Samsung: **Settings → About phone → Software information → Build number**, tap seven times).
2. Open **Developer options → Wireless debugging**, enable it, and approve only a trusted Wi-Fi network. Android may require Wi-Fi association even when mobile data works.
3. Choose **Pair device with pairing code** and keep the dialog open. The pairing port is temporary and is not the normal connection port.
4. Run `adb-pair` and enter the requested values interactively:

```fish
adb-pair
```

You can supply the pairing port as an argument, but still enter the code at the hidden prompt (replace this example port with the one currently shown):

```fish
adb-pair 41234
```

5. Return to the main Wireless Debugging screen and run automatic connection/tweak discovery:

```fish
vm-on
```

The helper first checks existing authorized loopback devices, then `adb mdns services`, then nmap. It never intentionally scans a LAN address. To watch the limited manual scan used as a fallback:

```fish
nmap -n -sT -PN -p 5555,37000-44000 127.0.0.1
```

Modern Android can allocate outside that range. The helper's second pass reads the kernel ephemeral range when available, normally `32768-60999`; you can inspect the current port directly in Android instead of running a full scan.

If you already know the current **connection** port, bypass discovery (replace the example):

```fish
vm-on 127.0.0.1:41234
```

Check the saved target and values:

```fish
vm-status
```

Read the raw values with ADB when diagnosing a Samsung-specific result (replace the example target):

```fish
adb -s 127.0.0.1:41234 shell /system/bin/device_config get activity_manager max_phantom_processes
```

```fish
adb -s 127.0.0.1:41234 shell /system/bin/device_config is_sync_disabled_for_tests
```

Restore the defaults:

```fish
vm-off
```

If the saved connection is stale, supply the current connection port explicitly:

```fish
vm-off 127.0.0.1:41234
```

### ADB safety and limitations

- `vm-on` applies `max_phantom_processes=2147483647` and `set_sync_disabled_for_tests=persistent`, then verifies both. A failed write/read-back attempts to roll back both; heed any incomplete-rollback warning and run `vm-off`. `vm-off` deletes the override and sets sync to `none`.
- Persistent sync disable affects the whole device and can interfere with Android's normal configuration recovery. Revert before major OS/One UI updates and when troubleshooting boot or rollback problems.
- These commands use the Android `shell` identity granted by ADB, not root. Samsung/SELinux policy can still reject an operation; the helper reports and verifies failures.
- Pairing authorization can survive a reconnect, but the connection port commonly changes after reboot or toggling Wireless Debugging. Pairing again should not be necessary unless Android revokes the key.
- Turn Wireless Debugging off on public or untrusted networks. Do not post pairing codes, ADB keys, or screenshots containing them.
- `vm-on`/`vm-off` do not start or stop QEMU. Use `n8n-up vm` and `n8n-down vm` for that.

## Common problems

| Symptom | First checks |
|---|---|
| `pkg update` fails | Run `termux-change-repo`, select a working official mirror, then rerun the installer. |
| `termux-wake-lock` or `termux-open-url` missing | Install Termux:API from the same source as Termux, run `pkg install -y termux-api`, and restart Termux. |
| Browser opens too early or not at all | Use `n8n-up`/`n8n-open`, check `n8n-status`, and inspect `n8n-logs`; the managed browser call is after `/healthz` succeeds. After an exited/abandoned start, run `n8n-down ROUTE` to release the wake lock. |
| Port 4310 is occupied | Stop the other route with `n8n-down lightweight` or `n8n-down vm`, then inspect `nmap -n -sT -PN -p 4310 127.0.0.1`. |
| Lightweight native module fails | Check `n8n-logs lightweight`, verify linux/arm64 Node 24 with the commands in `lightweight.md`, and retain the full npm error for diagnosis. |
| VM is slow | This is expected with TCG; use power, reduce other workloads, inspect `n8n-logs vm`, and consider lightweight instead. |
| ADB finds no device | Confirm Wireless Debugging, trusted Wi-Fi, pairing versus connection port, and Android's authorization prompt; use `adb-pair` then `vm-on`. |
| Android kills background processes | Check battery optimization and RAM first; optionally inspect `vm-status`, but do not treat `vm-on` as a cure for low memory or heat. |

Useful package repair command:

```fish
pkg update -y; and pkg install -y ca-certificates curl tar gzip coreutils findutils proot-distro android-tools nmap termux-api socat
```

For the VM route only, repair its official Termux packages with:

```fish
pkg install -y qemu-utils qemu-common qemu-system-aarch64-headless xorriso util-linux
```

## Private files

Keep these out of Git, screenshots, logs, and untrusted cloud folders:

- `~/.config/n8n-termux/lightweight.env` (n8n encryption key).
- `/opt/n8n/.env` inside the VM (n8n, sandbox, runner, and SearXNG secrets).
- `~/.local/share/n8n-termux/vm/id_ed25519` (guest SSH private key).
- VM backups and lightweight tar archives (workflows, credentials, and database contents).

Check permissions on the host configuration for each route you installed. Lightweight:

```fish
chmod 600 "$HOME/.config/n8n-termux/lightweight.env" "$HOME/.config/n8n-termux/lightweight.conf"
```

VM:

```fish
chmod 600 "$HOME/.config/n8n-termux/vm.conf" "$HOME/.local/share/n8n-termux/vm/id_ed25519"
```

These paths exist only after their corresponding route installation.

## Repository smoke tests

From a checkout on a development machine (not a substitute for testing on the phone):

```fish
bash tests/smoke.sh
```

The tests use temporary directories and stub executables. They cover shell syntax, idempotent configuration, readiness ordering, lightweight process cleanup, ADB verification/rollback, lightweight version/key/data-directory reruns, VM seed secrecy and portable disk arguments, guest `.env` preservation, and fake-QEMU argv. They do not install packages, use the network, change Android settings, start real QEMU, or access your real n8n data. See [validation scope](validation.md) for artifact checks and device-dependent unknowns.
