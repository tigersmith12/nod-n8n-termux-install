# Full route: Alpine/aarch64 QEMU + Docker + n8n-sandbox + SearXNG

This route runs a real Alpine Linux guest kernel under `qemu-system-aarch64`, then runs Docker and n8n's current Compose stack inside that guest. It is the route to choose for current Docker-based n8n, task runners, n8n Assistant's sandbox services, and SearXNG.

> **Experimental and resource-heavy on a phone.** Stock unrooted Android normally provides no usable KVM access to Termux, so QEMU uses TCG software emulation. Expect slow boots, large downloads, heat, and reduced battery life. The official n8n Compose guide calls for at least **4 GB RAM and 2 vCPUs** for this sandbox stack. Use the lightweight route for everyday mobile workflows.
>
> **Security boundary:** `sandbox-runner-1` is privileged Docker-in-Docker. n8n describes this bundled sandbox as development/testing only with weak isolation. Use a dedicated phone/VM, trusted workflows only, no public port exposure, and no production credentials. A VM improves separation from Android but does not make the privileged runner safe for hostile code.

## Defaults and requirements

| Setting | Default | Notes |
|---|---:|---|
| Phone architecture | aarch64/arm64 | Galaxy S24 Ultra is supported; x86 phones are not |
| Guest | Alpine `3.22.8` aarch64 UEFI cloud image | Published SHA-512 is checked; GPG signature verification is not performed |
| Guest RAM | 4096 MiB | Lower values may not run the full sandbox |
| Guest CPUs | 2 | TCG is still software emulation |
| Virtual disk | 24 GiB sparse qcow2 overlay | The verified base image is separate and reusable |
| Free-space preflight | 20 GiB | **Hard failure below this by default**, not just a warning; override only with `N8N_VM_MIN_FREE_KB` after calculating your own budget |
| Android HTTP | `127.0.0.1:4310` | Forwarded to guest n8n port `5678` |
| Guest SSH | `127.0.0.1:2222` | Key-only login as `n8n`; loopback only |
| Accelerator | TCG, multi-threaded | KVM is never enabled silently |

Alpine `3.22.8` is a verified UEFI/cloud-init artifact pin, not a claim that it is the newest Alpine branch. Review newer images before overriding `ALPINE_VERSION`, because their firmware and artifact layouts can differ. The first boot needs internet access for Alpine packages, n8n's generator, Docker images, and the sandbox image. Keep the phone plugged in and do not interrupt the qcow2 write during a pull or migration.

## Install without starting

```fish
bash "$HOME/.cache/n8n-termux-install.sh" --vm --no-start
```

The installer:

1. Installs QEMU, qemu-img, UEFI firmware, `xorriso`, and shared Termux tools.
2. Checks architecture, memory, storage, and confirms creation of a new disk.
3. Downloads the Alpine cloud image with resume support and verifies its published SHA-512 checksum.
4. Creates a copy-on-write qcow2 overlay; an existing disk is never reset, resized, or automatically rebased. Same-directory base/overlay pairs use a relative backing name so a new backup directory is self-contained.
5. Prepares matching UEFI code/variable files and generates an Ed25519 SSH keypair. Termux's current QEMU 11.1.4 source has a 64 MiB aarch64 code file but no matching vars template, so the fallback is a zeroed 64 MiB writable store; actual EDK2 boot remains an on-device test. The private key stays in the VM directory with mode `0600`.
6. Writes a NoCloud `CIDATA` seed with root-level `user-data`, `meta-data`, and IPv4-DHCP `network-config`, a key-only `n8n` user, and the guest setup script. The seed contains the public key, not the private key or n8n secrets.
7. Installs `n8n-vm` and writes `~/.config/n8n-termux/vm.conf`.

For a new VM with a deliberately smaller resource budget (the full sandbox may fail below the recommended memory):

```fish
env VM_RAM=3072 VM_CPUS=2 VM_DISK=20G bash "$HOME/.cache/n8n-termux-install.sh" --vm --no-start
```

For an existing VM, stop it and edit `~/.config/n8n-termux/vm.conf` instead. Changing `VM_DISK` in that file does **not** resize an existing qcow2 disk.

## First start and readiness

Start only when the phone is plugged in and has a stable connection:

```fish
env N8N_READY_TIMEOUT=5400 n8n-up vm
```

The sequence is:

1. `n8n-up` acquires `termux-wake-lock` and starts QEMU as a detached, headless process.
2. QEMU boots Alpine using UEFI and attaches the NoCloud seed. Cloud-init creates the guest user and starts the guest setup script.
3. Alpine installs Docker/Compose, starts Docker, waits for `docker info`, and runs `hello-world` before the large pull.
4. The guest downloads n8n's official `get-n8n.sh` with failure telemetry disabled. It generates the Compose file, matched n8n/sandbox versions, random sandbox secrets, mTLS bootstrap, task runners, and SearXNG settings. If its GitHub release lookup fails, the upstream script can use its older built-in fallback; set `VM_N8N_VERSION` to an exact reviewed release when that matters.
5. The guest adds the phone-specific HTTP, encryption-key, timezone, Node heap, Docker log, and execution-pruning settings, then runs `docker compose up -d`.
6. Android polls `http://127.0.0.1:4310/healthz` every three seconds. Only a successful response triggers `termux-open-url http://127.0.0.1:4310`.

A timeout does **not** mean the installer erased anything or that QEMU stopped. First image pulls can exceed the timeout on TCG. Inspect status and logs, then wait or resume the Compose pull; do not delete the disk merely because the browser did not open. A still-starting service and its wake lock are left alive so `n8n-open vm` can continue waiting. If QEMU exited or you abandon the start, run `n8n-down vm` to clear the active marker and release the wake lock.

```fish
n8n-status vm
```

```fish
n8n-logs vm
```

## Everyday commands

```fish
n8n-up vm
```

```fish
n8n-down vm
```

```fish
n8n-open vm
```

`n8n-down vm` uses guest SSH to run `docker compose down --remove-orphans` **without `-v`**, requests `poweroff`, and waits for QEMU to exit. Docker volumes and the qcow2 disk are preserved. It then releases the Android wake lock. A forced QEMU kill requires an explicit `env N8N_VM_FORCE=1 n8n-vm stop` and can corrupt the disk.

To switch from lightweight, stop it first:

```fish
n8n-down lightweight; and n8n-up vm
```

## Inspect the guest

Open an interactive key-authenticated guest shell:

```fish
n8n-vm ssh
```

Or run one read-only inspection command without opening a shell:

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml ps'
```

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml logs --tail=100 n8n'
```

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml logs --tail=100 sandbox-api'
```

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml logs --tail=100 sandbox-runner-1'
```

Check the internal sandbox health endpoint from n8n's container:

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml exec n8n wget -qO- http://sandbox-api:8080/healthz'
```

The guest setup log is available through SSH when SSH is up:

```fish
n8n-vm ssh 'sudo -n tail -n 120 /var/log/n8n-guest-setup.log'
```

### Serial console recovery

QEMU keeps `console.log` and a loopback-local serial socket. If SSH/cloud-init is not ready, inspect the serial output with:

```fish
n8n-vm console
```

Press **Ctrl+C** to detach; QEMU continues running. The console can show UEFI, kernel, cloud-init, and Docker errors. It does not bypass Alpine authentication; if the guest accepts a console login, use only credentials you configured yourself. `n8n-logs vm` reads the saved serial log without attaching.

## Configuration and secrets

The generated guest files are under `/opt/n8n`:

| File | Purpose |
|---|---|
| `compose.yml` | n8n, task runners, sandbox certificates/API/runner, and SearXNG services from n8n's official generator. |
| `.env` | Pinned n8n/sandbox versions and randomly generated n8n/sandbox/SearXNG secrets; mode `0600`. Never publish or log it. |
| `searxng-settings.yml` | Enables SearXNG's HTML and JSON formats for n8n web search. |
| Docker named volumes | n8n data, sandbox TLS material, and sandbox API data persist across container recreation. |

Edit the guest environment only while the VM is running and after making a backup:

```fish
n8n-vm ssh 'sudo -n vi /opt/n8n/.env'
```

Apply a deliberate change with:

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml up -d'
```

The stack includes SearXNG and the sandbox services, but n8n Assistant still needs a model provider configured by you in n8n's UI or environment. Enter any API key locally on your phone; never send it to this repository, an issue, or a chat. SearXNG and sandbox ports are internal Compose services; do not publish them to Android or the LAN.

Upstream Compose uses `env_file: .env` for **n8n, sandbox-api, and sandbox-runner-1**, so those containers receive the shared generated environment rather than a least-privilege subset. This installer preserves that upstream trust model instead of pretending the secrets are isolated per service. Generated n8n secrets are created only inside the guest; the host seed carries just the public SSH key, configured source URLs, version, and timezone. Do not print `.env` or the guest environment while troubleshooting. Also note that upstream SearXNG uses `ghcr.io/searxng/searxng:latest`; n8n and sandbox versions are pinned, but SearXNG is not.

The default guest Node heap is 1 GiB (`NODE_OPTIONS=--max-old-space-size=1024`), Docker logs are capped at two 10 MiB files, concurrent image downloads are limited to two, and execution history is pruned after 168 hours. These are guardrails, not a guarantee against Android's low-memory killer. `WEBHOOK_URL=http://127.0.0.1:4310/` is deliberately phone-local: internet webhooks require a separately configured HTTPS tunnel/reverse proxy and a security review.

## Update n8n and the sandbox

Back up first and read the [n8n release notes](https://github.com/n8n-io/n8n/releases) plus the sandbox-service release notes. The generator pins n8n and sandbox versions in `.env`, but both source URLs default to mutable upstream `master`, its release lookup has an older fallback, and SearXNG uses `latest`. Review what you are installing; pinning is not a signature verification system.

With the VM running, download the generator, inspect it, and run its upgrade path with failure telemetry disabled:

```fish
n8n-vm ssh 'sudo -n curl -fsSL https://raw.githubusercontent.com/n8n-io/n8n/master/docker/get-n8n.sh -o /tmp/get-n8n.sh'
```

```fish
n8n-vm ssh 'sudo -n vi /tmp/get-n8n.sh'
```

```fish
n8n-vm ssh 'sudo -n env DO_NOT_TRACK=1 NO_COLOR=1 N8N_DIR=/opt/n8n sh /tmp/get-n8n.sh --upgrade'
```

The upgrade can pull several GB and run database migrations. Do not interrupt it or roll back to an older image without a backup and n8n's migration guidance. If its guest-side wait times out on TCG, inspect `n8n-logs vm` and Compose status before retrying.

To choose an exact n8n version on a **new** VM, set `VM_N8N_VERSION` in the installer environment to a reviewed release. To pin the generator and stack definition to a reviewed commit rather than `master`, set both `N8N_SETUP_URL` and `N8N_COMPOSE_URL` to that commit's raw GitHub URLs before the first installation. For a fully repeatable image set, also replace SearXNG's `latest` tag with a reviewed immutable digest in the generated Compose file; the installer does not choose that digest for you.

## Backup and restore

Shut down cleanly and verify that QEMU has exited before copying files:

```fish
n8n-down vm
```

```fish
n8n-status vm
```

Make a complete private copy of the VM directory. The destination must not already exist; this can require many GB and includes the SSH private key, so protect it accordingly:

```fish
cp -a "$HOME/.local/share/n8n-termux/vm" "$HOME/n8n-vm-backup"; and chmod -R go-rwx "$HOME/n8n-vm-backup"
```

Keep the base image and overlay together: the overlay depends on its backing file. New same-directory installations record a relative backing name, making the directory copy self-contained; older or custom absolute-backing VMs can still depend on the original path. The copy also preserves the seed, UEFI state, guest configuration, and SSH key. Do not commit this backup to Git. Verify the backing chain **before** deleting or moving the original:

```fish
qemu-img info --backing-chain "$HOME/n8n-vm-backup/alpine.qcow2"
```

If that command cannot find the base image, stop and preserve both directories. For an older absolute-backing overlay, restore at the original path or deliberately rebase a **stopped copy** only after checking `qemu-img info` and understanding `qemu-img rebase -u`; this installer never rebases automatically.

To restore to the original location, preserve the current directory rather than deleting it, then copy the backup back:

```fish
n8n-down vm; and mv "$HOME/.local/share/n8n-termux/vm" "$HOME/n8n-vm-before-restore"; and cp -a "$HOME/n8n-vm-backup" "$HOME/.local/share/n8n-termux/vm"
```

Verify the restored backing chain and start it before removing `n8n-vm-before-restore`:

```fish
qemu-img info --backing-chain "$HOME/.local/share/n8n-termux/vm/alpine.qcow2"
```

```fish
n8n-up vm
```

If you restore at a different path, update the paths in `~/.config/n8n-termux/vm.conf` and protect the restored private key; relative backing files follow the overlay, while older absolute backing paths may still need deliberate repair. Test restores on a spare device when the workflows matter.

## Troubleshooting

### Installer stops for insufficient free space

The default 20 GiB check is a hard failure to avoid filling Android's shared storage. Free space first. If you have calculated a smaller safe budget for the base image, sparse overlay, Docker images, sandbox volumes, and backups, an explicit override is available (this example sets 10 GiB):

```fish
env N8N_VM_MIN_FREE_KB=10485760 bash "$HOME/.cache/n8n-termux-install.sh" --vm --no-start
```

This does not resize the virtual disk or guarantee that 10 GiB is enough; it only changes the preflight threshold.

### QEMU exits immediately

```fish
n8n-logs vm
```

```fish
nmap -n -sT -PN -p 2222,4310 127.0.0.1
```

Check that ports 2222/4310 are free, the UEFI code and variable files have identical sizes, and the requested RAM is supported by the installed QEMU. The default is 4096 MiB; very large TCG guests can hit firmware/addressing limits on some Termux QEMU builds. Do not enable KVM unless `/dev/kvm` is genuinely accessible without root.

### SSH or cloud-init never becomes ready

```fish
n8n-vm console
```

```fish
n8n-logs vm
```

Look for NoCloud/`CIDATA`, root-level seed files, DHCP, package, and cloud-init errors. Wireless Debugging is unrelated to guest SSH. If the guest SSH host key changed after a deliberate rebuild, edit `~/.local/share/n8n-termux/vm/known_hosts` rather than disabling host-key checking globally.

When SSH works but the guest setup script failed, inspect its log and rerun it after fixing the reported cause:

```fish
n8n-vm ssh 'sudo -n tail -n 120 /var/log/n8n-guest-setup.log'
```

```fish
n8n-vm ssh 'sudo -n /usr/local/sbin/n8n-guest-setup.sh'
```

If generation was interrupted and only one of `compose.yml` or `.env` exists, the script deliberately stops to protect partial state. Inspect and back up `/opt/n8n`, then remove only the incomplete file after review before rerunning; do not delete a complete `.env` or Docker volume.

If recovery is impossible, preserve the failed directory and create a fresh VM only after fixing the cause:

```fish
n8n-down vm; and mv "$HOME/.local/share/n8n-termux/vm" "$HOME/n8n-vm-failed-backup"; and bash "$HOME/.cache/n8n-termux-install.sh" --vm --no-start
```

This is a rebuild, not a repair; the old directory is retained for investigation and data recovery.

### Docker or the sandbox is unhealthy

```fish
n8n-vm ssh 'sudo -n docker info'
```

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml ps'
```

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml logs --tail=120 sandbox-certs'
```

Check `sandbox-api`, `sandbox-runner-1`, and n8n logs next. Certificate bootstrap must complete before the API becomes healthy; the runner must register before n8n can use it. Do not print `.env` while comparing secrets. Docker Hub/GHCR rate limits and slow TCG pulls are common; retry the pull after checking the log:

```fish
n8n-vm ssh 'sudo -n docker compose -f /opt/n8n/compose.yml pull'
```

### Phone is hot or Android kills the VM

```fish
n8n-down vm
```

Use the lightweight route, close other apps, connect power, and check Samsung battery/memory settings. Reducing vCPUs or RAM can reduce heat but may make the full sandbox unusable. `vm-on` is optional and does not prevent thermal or low-memory kills; `vm-off` restores Android's normal DeviceConfig behavior.

### Reclaim unused Docker data

Inspect first:

```fish
n8n-vm ssh 'sudo -n docker system df'
```

Remove only unused containers/networks/images after confirming the output and preserving needed volumes:

```fish
n8n-vm ssh 'sudo -n docker system prune'
```

Do **not** run `docker system prune -a --volumes` or `docker volume prune` as routine cleanup: those can delete n8n data.

## Remove the VM route

**This permanently deletes the VM disk, Docker volumes, n8n workflows, credentials, and SSH key.** Make and verify a backup first:

```fish
n8n-down vm; and rm -rf "$HOME/.local/share/n8n-termux/vm"
```

Also remove the route marker and generated config if you no longer want the launcher to offer this route:

```fish
rm -f "$HOME/.config/n8n-termux/installed-vm" "$HOME/.config/n8n-termux/vm.conf" "$HOME/.local/bin/n8n-vm"
```

The shared ADB helpers and lightweight route are not removed by these commands.
