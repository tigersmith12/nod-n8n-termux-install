# Diagnose the existing nod VM

The diagnostic is **read-only**, does not install anything, start or stop the VM, upload data, or modify n8n. Run it in Termux, not inside the guest. It creates a mode-600 report in the Termux home directory. Review the entire report before sharing it: even service counts and storage sizes can reveal operational details. Keep it out of Git.

From this checkout, in fish or bash:

```fish
bash "$HOME/nod-n8n-termux-install/scripts/n8n-diagnose"
```

The script prints the exact report path. Substitute your actual checkout path if different. To inspect it privately, use `cat` with the printed path; do not post screenshots containing other terminal history.

For guest information, first start your **existing** VM as you normally do and confirm you can SSH into it. If you have never connected before, verify the SSH host key with the VM console before accepting it. The diagnostic requires a previously trusted host key; it does not disable host verification. Then run:

```fish
bash "$HOME/nod-n8n-termux-install/scripts/n8n-diagnose" --guest
```

The old patch used `root` and port `2222`; if changed, specify for example `--guest --ssh-user n8n --ssh-port 2222`. SSH may prompt for your password locally; **never share it**. The script never includes it in the command line or report. Guest Docker checks require Docker access or passwordless `sudo -n`; otherwise results show unavailable. Guest checks connect only to `127.0.0.1`, do not start a VM, and can fail if a different service occupies that port.

## What is collected

- Architecture, kernel, free space, availability of tools, existence of a small fixed set of old/new paths, and logical disk-file size (not actual allocated storage).
- Approximate QEMU process count, visible basic RAM/CPU/acceleration arguments and a flag for a common unrestricted host-forward syntax. `/proc` can be restricted on Android and other QEMU argument formats may not be detected; an all-clear is not a security audit.
- The state of local ports 2222 and 4310 if `nmap` is available, plus the HTTP status of `/healthz` if curl is available. The response body is discarded; no network scan is made beyond those local ports.
- With `--guest`, fixed Compose/config file presence, guest free space, Docker reachability, aggregate running-container counts and counts for known Compose service labels. Custom names and stopped containers may not be represented; file presence is not proof of correctness.

It deliberately **does not gather workflow definitions, names, credentials, environment values, log contents, disk contents, command lines, arbitrary filenames, IP addresses, SSH keys or Docker configuration**. It also does not inspect the workflow database. A workflow-specific diagnosis needs your permission and a separately reviewed, sanitized workflow export or a description of the failing nodes and error; remove secrets and personal data first. Counts and indicators alone cannot prove workflow behavior or establish the root cause of sluggishness.

If a report contains anything you do not want to share, remove it before posting. Reports stay on the phone until you delete them yourself. Never paste passwords, API keys, pairing codes, encryption keys or unredacted `.env` files.

## Isolation caveat

The VM has its own filesystem inside its virtual disk, but the disk itself lives in Termux storage. QEMU exposes explicitly configured network forwards; a guest can use networking and any mounts or services you grant it. The privileged Docker-in-Docker n8n sandbox in the new VM is for trusted local development, **not a strong security boundary for hostile code**. Workflows, credentials, container volumes and logs persist inside the VM unless configured otherwise. The diagnostics do not establish what isolation your old VM actually provides.
