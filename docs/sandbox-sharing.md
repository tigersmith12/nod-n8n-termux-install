# Share a phone VM sandbox with PC n8n (opt-in)

Use an n8n **AI Assistant sandbox service** on an existing Android/QEMU guest from n8n running in Windows Docker Desktop. The PC's external Code-node task runner is a different service and remains unchanged. This is an assisted setup, not a one-click network or security configuration.

**Security:** the sandbox runner is privileged Docker-in-Docker and is not a strong isolation boundary for hostile code. Its API can execute code. Do not publish the API, Docker daemon, or runner ports on your LAN or the internet. The SSH server must be reachable only as deliberately configured, with verified host keys and strong authentication; prefer a dedicated forwarding-only key/account without shell or sudo access. A trusted Wi-Fi network and a changed password alone do not make a root SSH account safe. The helper does **not** create or restrict accounts, manage firewall rules, enable QEMU port forwarding, or configure sshd. Confirm those prerequisites separately. If you cannot secure the SSH entry point, don't enable LAN access.

## What the helpers do—and don't do

* `n8n-sandbox-share start` connects through phone-local SSH to an **already running** VM. It starts only existing Compose-labeled `sandbox-api` and `sandbox-runner-1` containers, reports their state and one guest Docker IPv4 address. It doesn't boot the guest, pull images, recreate containers, change SSH settings, or alter n8n data. `status` only inspects them. The API can still be initializing when `start` returns; wait and run `status`.
* It requires exactly one container for each service label and fails closed on ambiguous projects or Docker networks. It accepts password SSH or a caller-supplied key, and requires a previously verified host key. It never reads or prints `.env`, credentials, API keys or workflows. `healthy` means the API healthcheck passed; it does **not** prove the runner is registered or can execute a task.
* `connect-phone-sandbox.ps1` opens a Windows-loopback-only SSH forwarding tunnel. It requires a previously verified SSH host key; it doesn't install SSH, create users, change the PC n8n container, or copy secrets. It must remain running. No automatic reconnection is provided.
* The standard new VM installer still performs its existing full first-boot setup and starts the full Compose stack. This helper does **not** implement a sandbox-only first installation or disable existing autostarts. No phone or PC is modified unless you run the relevant commands.

## New installer-created VM

To install the optional helpers alongside the VM route:

```fish
bash ~/nod-n8n-termux-install/install.sh --vm --sandbox-share --no-start
```

This is a full VM installation, not a migration of the old `nod` disk. It also installs normal route launchers and performs normal installer changes. Existing VM data is not automatically imported. The flag adds helpers only; it does not make SSH accessible from the PC.

The current managed VM binds QEMU SSH to **127.0.0.1 on Android**, so a separate, security-reviewed gateway/network configuration is required for a different device to reach it. It uses its own `n8n` SSH key and host-key file. For local status after trusting the host key, use the configured paths from the VM installation:

```fish
n8n-sandbox-share status --user n8n --identity "$HOME/.local/share/n8n-termux/vm/id_ed25519" --known-hosts "$HOME/.local/share/n8n-termux/vm/known_hosts"
```

Adjust custom paths or ports. Do not copy the Termux VM's administrative private key to the PC; provision a separate restricted forwarding-only identity before enabling remote access. This project does not yet automate that provisioning. Use the existing local n8n launcher separately; it still starts the full guest stack on first boot.

## Existing old `nod` VM

Do **not** run the new installer over your old installation just to use these helpers: it can replace launcher commands and does not migrate the old VM. Instead, use them from the checkout. Start your old VM by its existing method, without starting or stopping unrelated containers. Confirm its SSH host key out of band and trust it before running the helper. At the Termux prompt, not the guest prompt:

```fish
bash ~/n8n-diagnostics/scripts/n8n-sandbox-share start
```

The checkout path above is an example; use your actual updated checkout. Defaults are `root` and port `2222` for the old patch. Specify `--user`, `--port`, `--identity`, and `--known-hosts` if customized. Starting containers is an explicit change; use `status` to inspect without starting. If a helper fails after starting the API, it does not roll it back; inspect state before retrying. It does not touch your PC.

Your original old QEMU launcher's SSH forward listened on all interfaces and used a known root password. Change that password and review the exposure before connecting; ideally migrate to a restricted account/key. This helper does not fix the old launcher's embedded password, unrestricted host forwarding, or SSH `AllowTcpForwarding` / `PermitOpen` policy. If a restricted `PermitOpen` contains the old API IP and the IP changes, the tunnel will fail until an authorized administrator safely updates and reloads the SSH configuration. Do not relax it globally or expose root merely to make this work.

## Windows: connect without changing PC n8n

Place `scripts/connect-phone-sandbox.ps1` on Windows via an authenticated checkout or another trusted transfer. The code is also installed on the phone at `~/.local/share/n8n-termux/connect-phone-sandbox.ps1` when the option is selected. Review it before running. Confirm Windows OpenSSH is installed, SSH is reachable from the PC on the chosen interface, and the VM's host-key fingerprint has been verified out of band and saved to Windows `known_hosts`. The helper fails closed on unknown/changed keys; it does not bypass verification.

For the old setup, replacing both documentation addresses with your phone's Wi-Fi IPv4 and the helper's guest Docker IPv4:

```powershell
powershell -NoProfile -File .\connect-phone-sandbox.ps1 -PhoneAddress 192.168.1.42 -SandboxAddress 172.18.0.2 -User root -SshPort 2222
```

If using a restricted key, also add `-IdentityFile 'C:\path\to\pc-key'` and the correct user. This forwards Windows `127.0.0.1:18080` to the guest API's `8080`. It is not a publicly bound listener. Keep the PowerShell window open; use Ctrl+C to disconnect. If the sandbox container is recreated, refresh its IP and update any restricted `PermitOpen` rule before reopening the tunnel. Your PC n8n may lose its connection when the phone sleeps, the IP changes, or the tunnel disconnects.

In a second PowerShell window verify the Windows path:

```powershell
curl.exe -sS -o NUL -w "HTTP %{http_code}`n" --max-time 5 http://127.0.0.1:18080/healthz
```

Then verify Docker Desktop's host gateway from the existing n8n container (replace `n8n` only if your container has a different name):

```powershell
docker exec n8n node -e "fetch('http://host.docker.internal:18080/healthz').then(r => console.log('HTTP', r.status)).catch(e => { console.error('Connection failed:', e.cause?.message || e.message); process.exit(1) })"
```

`host.docker.internal` behavior is Docker Desktop-specific; host reachability is not sufficient proof of container reachability. Both tests should return HTTP 200 before changing Assistant settings. Neither test authenticates or runs a sandbox task.

In the existing PC n8n Assistant's **Add a code sandbox** dialog, enter `http://host.docker.internal:18080` and the sandbox API key from the phone. Retrieve/transfer the key privately, only after reviewing your source configuration; do not share it in chat, commit it to Git, add it to command arguments, or include it in reports. Clipboard contents may be retained or synchronized. Use the dialog's connection check, then test a harmless sandbox task. Check version compatibility if tasks fail: a healthy API is not proof that the n8n, API and runner releases are compatible.

This does not edit, recreate, or remove the PC's `n8n`, `n8n-runner`, old containers, or `n8n_data` volume. Saving the Assistant connection does change its existing n8n settings. Keep a verified PC data backup before changing application settings.

## Future: free remote access

TODO: investigate a no-cost private-network option for access away from the same Wi-Fi, including whether Android's VPN implementation can reach the Termux/QEMU listener. A public `trycloudflare.com` URL alone is not authentication. Do not expose the sandbox API or Docker daemon through a Quick Tunnel. No Cloudflare, VPN, or WAN setup is implemented by these helpers.

## Validation limits

Offline stub tests exercise SSH argument validation, unique service resolution, start/status selection, API readiness handling, and secret-free output. They do not test real Termux, Android networking, Docker, sshd, Windows PowerShell, host-key enrollment, Docker Desktop, runner registration, API authentication, or an actual sandbox task. Review and test on your own device before relying on this setup.
