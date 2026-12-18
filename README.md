# n8n on an unrooted Android phone

A mobile-conscious Termux installer and launcher for a Galaxy S24 Ultra (or another aarch64 Android 11+ phone). It provides **two independent routes**, a shared `http://127.0.0.1:4310` launcher, and opt-in Wireless Debugging helpers. No root, bootloader unlock, or Docker-on-Android hack is used.

> **Read the route notes before installing.** The lightweight route intentionally pins n8n **2.x** because current n8n 3.x is not published to npm. The QEMU route is a heavy, local development/test stack: its n8n sandbox runner is privileged Docker-in-Docker with weak isolation. It is not a production security boundary.

## Choose a route

| | Lightweight (recommended for a phone) | Full VM |
|---|---|---|
| Command | `n8n-up lightweight` | `n8n-up vm` |
| Runtime | Ubuntu 24.04 in `proot-distro`, official Node 24, npm | Alpine aarch64 in QEMU, Docker Engine + Compose v2 |
| n8n | Pinned 2.x npm release; no n8n Assistant | Docker release resolved by n8n's generator, then pinned in `.env`; set an exact reviewed version to avoid its fallback |
| Extras | No Docker, PM2, sandbox, or SearXNG | n8n task runners, n8n-sandbox, mTLS bootstrap, and internal SearXNG |
| Version policy | Exact n8n 2.x and Node 24 pins | Generator pins n8n/sandbox versions; upstream SearXNG still floats on `latest` |
| Mobile cost | Lowest RAM, storage, heat, and startup time | At least 4 GiB guest RAM and 2 vCPUs; multi-GB image pulls; TCG is slow and hot |
| Storage gate | Existing proot data is preserved | New installation refuses less than 20 GiB free by default; an explicit override is available |
| Best for | Personal workflows and learning n8n on the phone | Testing the current Docker/sandbox stack on a dedicated, trusted device |

Both routes use port **4310** and cannot run simultaneously. Their data and configuration are separate. The defaults in this checkout are n8n `2.50.15` and Node `24.24.0` for lightweight, and Alpine `3.22.8` for the VM; override them only after reviewing the relevant release notes.

## Before you start

1. Install **Termux and Termux:API from the same source** (F-Droid or the Termux GitHub releases). Do not use the deprecated Play Store Termux build. Termux:API is the Android companion app; installing the `termux-api` package alone is not enough.
2. Use the normal Termux app, not a proot login or an SSH guest shell, for the installer. Fish is supported; every command below is a single line and uses fish-compatible `; and`, `env`, and `source` syntax.
3. Keep the phone on a trusted network, connect it to power for the first install, and close other apps. The VM route needs substantial free storage and can take a long time on software-emulated TCG.
4. In Android, exclude Termux and Termux:API from battery optimization (Samsung's wording varies: **Settings → Apps → Termux → Battery → Unrestricted**). A wake lock does not override Samsung's memory manager.
5. For the optional ADB tweak, enable **Developer options → Wireless debugging** and approve only a trusted Wi-Fi network. Pairing is a separate one-time step described below.

## One-command installation

Run this in fish. It downloads the entry point, which then fetches the matching source archive when it is not running from a checkout:

```fish
mkdir -p "$HOME/.cache"; and pkg install -y curl tar gzip coreutils findutils; and curl -fsSL "https://raw.githubusercontent.com/tigersmith12/nod-n8n-termux-install/main/install.sh" -o "$HOME/.cache/n8n-termux-install.sh"; and bash "$HOME/.cache/n8n-termux-install.sh"
```

The installer asks you to choose **lightweight**, **VM**, or **both** before changing the route configuration. The URL above assumes this project is published on `main`; if you are testing a fork or an unmerged branch, use the local-checkout command below (advanced downloaders can also set `REPO_ARCHIVE_URL` to the matching source archive). To skip the menu, use one of these single-line commands:

```fish
bash "$HOME/.cache/n8n-termux-install.sh" --lightweight
```

```fish
bash "$HOME/.cache/n8n-termux-install.sh" --vm --no-start
```

```fish
bash "$HOME/.cache/n8n-termux-install.sh" --both --no-start
```

`--no-start` is recommended for the first VM install so you can review the resource warning and start it when the phone is plugged in. `--yes` answers routine prompts but **does not** opt in to the Android DeviceConfig changes. Add `--with-adb-tweaks` only after pairing and only when you explicitly want those device-wide changes.

If you already have this checkout, the equivalent local command is:

```fish
bash "$HOME/nod-n8n-termux-install/install.sh" --lightweight
```

The entry point installs common packages, writes `allow-external-apps=true` without removing other Termux properties, adds `~/.local/bin` to fish and bash, and installs the managed launchers. It does not perform a full `pkg upgrade`, reset a proot container, or erase an existing VM disk.

**Restart Termux completely after the first installation** so Android reloads `termux.properties`. Then reload fish's PATH (or open a new fish session):

```fish
source "$HOME/.config/fish/config.fish"
```

For bash, use:

```bash
source "$HOME/.bashrc"
```

## Everyday launcher commands

All of these are executable commands, not fish-specific aliases, so the same names work in bash too.

```fish
n8n-up lightweight
```

```fish
n8n-up vm
```

```fish
n8n-down lightweight
```

```fish
n8n-down vm
```

```fish
n8n-status
```

```fish
n8n-logs lightweight
```

```fish
n8n-logs vm
```

```fish
n8n-open lightweight
```

`n8n-up` acquires `termux-wake-lock`, starts only the selected route, polls `http://127.0.0.1:4310/healthz` every three seconds with a bounded timeout, and calls `termux-open-url http://127.0.0.1:4310` **only after a successful health response**. `n8n-down` preserves data and releases the wake lock with `termux-wake-unlock`. The default timeout is 300 seconds for lightweight and 3600 seconds for the first VM boot; increase it deliberately on a slow connection:

```fish
env N8N_READY_TIMEOUT=5400 n8n-up vm
```

To switch routes, stop the active one first:

```fish
n8n-down lightweight; and n8n-up vm
```

If Termux:API is missing or the browser intent fails, the launcher prints the URL instead of pretending it opened a browser. Install/open Termux:API, restart Termux, and rerun `n8n-open`.

## Optional Wireless Debugging / phantom-process helpers

These helpers are **not** QEMU start/stop commands. `vm-on` sets the two requested Android DeviceConfig values; `vm-off` restores their defaults. They use `adb`, fast mDNS discovery, and a bounded `nmap` fallback that scans **only 127.0.0.1**. A candidate must answer as an authorized Android ADB device before it is used.

1. In Android, open **Developer options → Wireless debugging → Pair device with pairing code**. Keep the dialog visible, using split-screen if needed.
2. Run the following command and enter the **pairing port** and hidden pairing code when prompted. Do not put the code in the command line or a note:

```fish
adb-pair
```

3. Return to the main Wireless Debugging screen. Its **connection port is different** from the pairing port. Run:

```fish
vm-on
```

If discovery is unavailable on your Samsung build, substitute the current connection port shown in Android (this is only an example):

```fish
vm-on 127.0.0.1:41234
```

Check or revert the settings with:

```fish
vm-status
```

```fish
vm-off
```

`vm-on` sets `max_phantom_processes` to `2147483647` and `set_sync_disabled_for_tests` to `persistent`, then reads both back. A failed write or mismatched read-back triggers an attempted rollback of both settings; if the warning says rollback was incomplete, run `vm-off` immediately. `vm-off` deletes the override and restores sync to `none`; an explicit `vm-off 127.0.0.1:PORT` is available for recovery. The helpers do not root the phone, toggle Wireless Debugging, or stop QEMU.

**Safety:** persistent sync disable is device-wide and can prevent Android's normal remote configuration recovery, Rescue Party, and rollback behavior. Run `vm-off` before a major Android/One UI update and whenever you want normal Android behavior. Raising the phantom-process ceiling does not prevent low-memory kills, battery optimization, or thermal throttling. Turn Wireless Debugging off on untrusted networks.

## Full documentation

- [Line-by-line design and mobile optimizations](docs/line-by-line.md)
- [Lightweight proot-distro + npm route](docs/lightweight.md)
- [Alpine/aarch64 QEMU + Docker/sandbox route](docs/vm.md)
- [ADB, launcher, backup, and troubleshooting reference](docs/reference.md)
- [Artifact checks, test results, and unverified device steps](docs/validation.md)
- [Migrate from the old `nod` VM without deleting it first](docs/migrate-from-old-nod.md)
- [Diagnose an existing VM without changing it](docs/diagnostics.md)
- [Share the VM sandbox with PC n8n (opt-in)](docs/sandbox-sharing.md)

## Verification and scope

Run `bash tests/smoke.sh` for offline Bash/Dash syntax checks and stub-based tests of configuration idempotency, ADB success/failure/rollback paths, readiness-before-browser ordering, lightweight reruns and data-directory permissions, VM seed secrecy, portable disk arguments, and QEMU argv. A Linux workspace cannot prove a Termux package transaction, fish behavior, Samsung Wireless Debugging authorization, proot native-module compatibility, or an aarch64 QEMU/Docker-in-Docker boot. Those device-dependent steps have explicit preflights, logs, and recovery commands rather than claiming to be tested on your phone.
