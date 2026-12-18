# Line-by-line design and mobile optimization guide

This guide follows the installer in execution order and names the function or file responsible for each step. The scripts are intentionally readable Bash/POSIX shell; you never need to paste their multiline contents into fish.

## 1. Entry point: `install.sh`

1. **Parse options before doing work.** `--lightweight`, `--vm`, `--both`, `--route`, `--no-start`, `--yes`, and `--with-adb-tweaks` are handled separately. Unknown routes fail instead of falling back to a destructive default.
2. **Support a real one-command download.** When `scripts/common.sh` is not beside the entry point, the script downloads the repository archive into a temporary directory and removes it on exit. A local checkout uses the same code without that download.
3. **Ask for the route first.** The interactive menu reads `/dev/tty`, not stdin, so a downloaded script still has a working prompt. Noninteractive callers must choose a route explicitly.
4. **Install only the common foundation.** `n8n_ensure_common_packages` refreshes package metadata but does not force a full system upgrade. QEMU packages are installed only for the VM route; proot is installed only for lightweight.
5. **Configure Termux idempotently.** `n8n_configure_termux` updates an active `allow-external-apps` assignment or appends one, preserves unrelated properties, and uses marked PATH blocks in `~/.config/fish/config.fish`, `~/.bashrc`, and `~/.profile`.
6. **Install commands, not shell-specific aliases.** `n8n-termux` and `n8n-adb` are copied into `~/.local/bin`; small symlinks provide `n8n-up`, `n8n-down`, `vm-on`, `vm-off`, and related names. Fish and bash therefore see the same executable behavior.
7. **Run the selected route installer.** Each route has its own marker, configuration, and data directory. `--both` never starts both servers on port 4310.
8. **Make Android changes opt-in.** `--with-adb-tweaks` is the only installer path that invokes `vm-on`; `--yes` deliberately does not imply consent.
9. **Start through the launcher.** The entry point calls `n8n-up`, rather than opening a browser itself. This keeps one readiness implementation for manual and installer-driven starts.

## 2. Shared configuration: `scripts/common.sh`

| Block | What it does | Why it is mobile-friendly |
|---|---|---|
| `n8n_pkg_install` | Uses Termux's `pkg install -y` and fails with a Termux-specific message outside Termux. | Avoids installing a second, unnecessary package manager. |
| `n8n_ensure_common_packages` | Installs curl, certificates, ADB, nmap, Termux:API commands, shell utilities, and other small prerequisites; adds fish only when absent. | No QEMU or proot payload is downloaded for the wrong route. |
| `n8n_configure_termux` | Sets `allow-external-apps=true` and adds `~/.local/bin` to fish and bash without duplicate blocks. | Reruns are cheap and do not overwrite a user's existing configuration. |
| `n8n_install_managed` / `n8n_install_link` | Installs versioned commands and makes one backup of a conflicting regular file. | Updates are repeatable without silently destroying an unrelated command. |
| `n8n_random_hex` | Generates encryption material from `openssl` or `/dev/urandom`. | No hard-coded encryption key or secret is shipped. |
| `n8n_download` | Uses HTTPS, retries, and a `.part` file for resumable large downloads. | A dropped phone connection does not necessarily restart a large Alpine download. |

The fish PATH block uses `contains` and `set -gx`; the bash block uses a `case` guard and `export`. Neither block uses Bash-only `&&`, `export NAME=value` in fish, command substitution, or a multiline function when you reload it.

## 3. Lightweight route: `scripts/install-lightweight.sh`

1. **Validate architecture and versions.** Only aarch64/arm64 is accepted for the official linux-arm64 Node binary. The npm route rejects n8n 3.x with an explanation instead of installing a package that cannot provide the requested current release.
2. **Reuse or create a dedicated proot.** Existing containers are detected with exact `proot-distro list -q` aliases and a harmless login check, avoiding colored human-output parsing in proot-distro 5.11. The installer never runs `proot-distro reset` or `remove`.
3. **Create runtime configuration once.** `~/.config/n8n-termux/lightweight.env` is mode `0600`. `N8N_ENCRYPTION_KEY` is generated once and preserved on reruns; losing it can make saved credentials unreadable.
4. **Install minimal guest prerequisites.** Ubuntu receives build tools, Python, headers, curl, xz, and certificates with `--no-install-recommends`. These are needed for npm native dependencies, not for a desktop environment.
5. **Verify Node before extracting it.** The guest downloads the official Node `SHASUMS256.txt`, finds the linux-arm64 archive entry, downloads the archive, and runs `sha256sum -c` before extraction.
6. **Pin npm n8n.** `npm install -g --prefix /opt/node24 n8n@${N8N_VERSION}` uses the explicit 2.x version. The installer links the real `/opt/node24/bin/n8n` into `/usr/local/bin`, disables audit/fund/update-notifier extras, and removes the npm cache afterward.
7. **Keep runtime data separate.** n8n uses `/root/.n8n` by default *inside the proot container*. The installer honors a validated `N8N_USER_FOLDER` and explicitly creates it with mode `0700`. That is container root, not Android root. The host-side encryption/configuration file remains under `~/.config/n8n-termux`.

### Lightweight runtime: `scripts/n8n-termux`

- `lightweight_start` passes each `KEY=VALUE` assignment as one argument to `/usr/bin/env`; it does not `eval` the environment file.
- A detached `proot-distro login` session stays alive for as long as n8n runs. This avoids relying on a background child of a proot login that has already exited.
- `LIGHTWEIGHT_PIDFILE` and `LIGHTWEIGHT_LOGFILE` live under `~/.local/share/n8n-termux/lightweight`. Status checks do not need to enter proot on every poll.
- The default Node heap is capped with `NODE_OPTIONS=--max-old-space-size=512`. Raise it only for workflows that actually need more memory.
- Execution history is pruned after 168 hours by default. Diagnostics, personalization, template, and version-notification network features are disabled to reduce background work.
- `n8n-down` signals only the recorded proot process/group, checks for stale PID reuse, and preserves `/root/.n8n`.

## 4. Full VM route: `scripts/install-vm.sh`

1. **Install route-specific packages.** `qemu-utils`, `qemu-common`, an aarch64 system emulator, and `xorriso` are added only here. The headless emulator package has a full-package fallback.
2. **Check the phone before downloading.** The installer requires aarch64, validates RAM/CPU/disk/port settings, warns below 8 GB total phone RAM, and **fails** below 20 GiB free unless `N8N_VM_MIN_FREE_KB` is explicitly overridden. This is a hard preflight, not merely a warning. The defaults are 4096 MiB guest RAM, two vCPUs, and a sparse 24 GiB disk.
3. **Obtain user confirmation for a new disk.** The prompt states the image download, disk size, and destination. Existing disks are not reset or resized.
4. **Verify the Alpine artifact.** The published SHA-512 file is downloaded and compared with the local image before it becomes a backing file. This is an integrity check, not a GPG signature verification.
5. **Use copy-on-write storage.** `qemu-img create -F qcow2 -b ...` creates an overlay, keeping the verified base reusable. Same-directory base/overlay pairs use a relative backing name so a copied VM directory remains self-contained. Existing overlay data is preserved and never automatically rebased on reruns.
6. **Prepare UEFI and SSH.** The installer locates Termux's `edk2-aarch64-code.fd`, creates a same-sized writable variable store, and generates an Ed25519 keypair. Termux's current QEMU 11.1.4 source provides a 64 MiB code file but no matching aarch64 vars template, so the fallback is a zeroed 64 MiB store; actual EDK2 boot remains a device test. The private key stays on Android and is never embedded in the seed.
7. **Generate NoCloud input.** `user-data` creates a key-only `n8n` guest user, installs basic prerequisites, writes the guest setup script and non-secret environment as base64, and starts setup through `runcmd`. `meta-data` uses a stable instance ID so an installer rerun does not reset an existing guest. A separate `network-config` requests IPv4 DHCP on `eth0`.
8. **Build a `CIDATA` ISO.** `xorriso -as mkisofs` runs from the VM directory so `user-data`, `meta-data`, and `network-config` are at the ISO root with the required uppercase label. The seed contains the public key, not the private key and not n8n's generated secrets.
9. **Write runtime configuration.** `~/.config/n8n-termux/vm.conf` records paths and resource choices; `scripts/n8n-vm` is installed as `~/.local/bin/n8n-vm`.

### QEMU runtime: `scripts/n8n-vm`

- The default accelerator is `tcg,thread=multi`; stock unrooted phones generally do not expose usable KVM. `VM_ACCEL=kvm` is accepted only when `/dev/kvm` exists, and is never silently enabled.
- The VM gets two virtual CPUs by default, a virtio disk/network/rng, a serial log plus reconnectable local serial socket (`n8n-vm console`), and a private monitor socket. It does not use a graphical display, saving RAM and battery.
- QEMU forwards `127.0.0.1:4310` to guest port `5678` and `127.0.0.1:2222` to guest SSH port `22`. Both Android-side forwards are loopback, not LAN listeners.
- The launcher records only its own QEMU PID. Shutdown uses SSH to run `docker compose down` (without `-v`) and `poweroff`; it never runs `pkill qemu` or deletes Docker volumes.
- A forced SIGKILL requires the explicit `N8N_VM_FORCE=1` escape hatch because it can corrupt the qcow2 disk.

### Alpine guest: `scripts/vm-guest-setup.sh`

1. Enable Alpine main/community repositories before installing Docker, Compose v2, SSH, curl, and certificates; start cgroups when Alpine provides that service.
2. Limit Docker's local logs to two 10 MiB files and concurrent downloads to two.
3. Start Docker, wait for `docker info`, and run the small `hello-world` container before the large n8n pull.
4. Download n8n's official `get-n8n.sh` generator with failure telemetry disabled. It creates matched n8n/sandbox versions, random secrets, mTLS bootstrap, task runners, health checks, and SearXNG configuration. Set `VM_N8N_VERSION` before the first install to choose an exact n8n release; otherwise the generator resolves its stable release and writes the result into `.env`, with its own older fallback if that lookup fails. `N8N_SETUP_URL` and `N8N_COMPOSE_URL` can pin both reviewed source files.
5. Add phone-specific HTTP, timezone, encryption-key, 1 GiB Node heap, and execution-pruning settings without replacing generated sandbox secrets. Incomplete generator output is preserved and stops for manual recovery rather than being overwritten.
6. Start Compose and poll the guest's `127.0.0.1:5678/healthz`. Only then does the Android-side launcher see `127.0.0.1:4310/healthz` become ready and open the browser.

SearXNG, the sandbox API, and the sandbox runner have no published host ports in the upstream stack. Do not add port mappings for them. Upstream uses `env_file: .env` for n8n, the sandbox API, and the runner, so those containers receive the shared generated environment rather than a least-privilege subset; protect the guest and never print `.env`. SearXNG also uses a floating `latest` image tag. The privileged runner remains a weak isolation boundary even inside a VM; use a dedicated device and trusted workflows only.

## 5. ADB helpers: `scripts/n8n-adb`

1. **Pair explicitly.** `adb-pair` prompts for the pairing port and hides the code. It does not save the code or put it in documentation.
2. **Reuse a verified connection.** Existing `adb devices` entries and the saved target are accepted only after normalization to loopback and an ADB `get-state`/Android release check.
3. **Try mDNS before scanning.** `adb mdns services` is parsed only for `127.0.0.1` or `localhost` endpoints; remote advertisements are ignored.
4. **Use bounded nmap fallback.** The helper tries `5555,37000-44000`, then the kernel ephemeral range (normally `32768-60999`) when needed. It uses TCP connect scan, a 20-second host timeout, at most 16 candidates per scan, and skips this project's ports 4310/2222.
5. **Verify every candidate.** `adb connect` is followed by `get-state` and `getprop ro.build.version.release`; an arbitrary open TCP port is not treated as Wireless Debugging.
6. **Apply, read back, and roll back on failure.** `vm-on` runs `set_sync_disabled_for_tests persistent` and `put activity_manager max_phantom_processes 2147483647`, then verifies both values. A failed write or mismatched read-back attempts to delete the override and restore sync to `none`. `vm-off` performs and verifies that restoration directly.

The scan is loopback-only and time-bounded to avoid draining the battery or touching other devices. Wireless Debugging still requires Wi-Fi association and Android approval; software cannot bypass Samsung's authorization prompt.

## 6. Readiness, wake lock, and browser ordering

`wait_ready` in `scripts/n8n-termux` is the single gate for `n8n-up` and `n8n-open`:

1. Acquire `termux-wake-lock` when starting a route.
2. Request `http://127.0.0.1:4310/healthz` with curl proxy bypass, a two-second connect timeout, and a four-second total timeout.
3. Sleep three seconds between attempts and stop at `N8N_READY_TIMEOUT` (300 seconds lightweight, 3600 seconds VM by default).
4. Detect a QEMU or recorded lightweight-process exit early instead of waiting for the full timeout.
5. Call `termux-open-url http://127.0.0.1:4310` only inside the successful HTTP branch.
6. Release the wake lock on `n8n-down` with `termux-wake-unlock`.

A wake lock trades battery for reliability. If you only need n8n while using the phone, stop it with `n8n-down` when finished. After a failed start or exited process, also run `n8n-down ROUTE` to clean up the active marker and release the wake lock; a readiness timeout can intentionally leave a still-starting service and its wake lock alive for a later `n8n-open`. If Termux:API is unavailable, the launcher warns and prints the URL; it never claims a browser was opened.

## 7. Tuning without rewriting the installer

When creating a **new** VM, use a smaller budget only when you accept that the full sandbox may not have enough headroom (for an existing VM, edit `vm.conf`; changing `VM_DISK` does not resize its disk):

```fish
env VM_RAM=3072 VM_CPUS=2 VM_DISK=20G bash "$HOME/.cache/n8n-termux-install.sh" --vm --no-start
```

Change the lightweight heap or timezone by editing the mode-0600 environment file, then restart the route:

```fish
nano "$HOME/.config/n8n-termux/lightweight.env"
```

```fish
n8n-down lightweight; and n8n-up lightweight
```

Keep the generated `KEY=VALUE` format on one line per setting, without `export` or spaces in values. Do not change `N8N_PORT` away from 4310 unless you also deliberately change the launcher and QEMU forwarding configuration.

For a shorter ADB scan on a known Samsung port range:

```fish
env ADB_SCAN_FULL=0 vm-on
```

For longer log output:

```fish
env N8N_LOG_LINES=160 n8n-logs vm
```

## 8. Honest limits

- npm n8n 2.x does not provide current n8n 3.x features or n8n Assistant; use the VM/Docker route or a remote n8n host for those.
- proot is user-space syscall translation, not a kernel container. A native npm module without a compatible linux-arm64/glibc build can still fail; the build prerequisites and clear npm error are provided, but no installer can guarantee every future module.
- QEMU TCG is software emulation, not near-native KVM. Docker-in-Docker adds another large workload and may be impractical on a hot or low-memory phone.
- The Alpine download check is SHA-512 integrity checking, not GPG signature verification. The n8n generator and Compose URLs default to mutable upstream `master`; pin both reviewed URLs/commits and an exact n8n version for a repeatable stack. Upstream SearXNG still uses `latest`, so pin its reviewed image digest separately if byte-for-byte reproducibility matters.
- Current proot-distro 5.11 uses a Python implementation and exact quiet-list/login interfaces were source-checked, but its session behavior and native npm modules still require an on-device test.
- No script can bypass Android ADB authorization, Samsung battery policy, or low-memory killing. The optional DeviceConfig change has device-wide recovery implications and must be reverted with `vm-off` when appropriate.
