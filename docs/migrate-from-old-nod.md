# Migrate from the old `nod` VM without losing workflows

Use this guide if you installed the older VM-only patch with `~/nod-vm/nod-disk.qcow2`, `n8n-open`, and named `qemu/alpine/nod` / `log watch` sessions. It is based on that patch; verify your actual paths before running anything.

**Short answer:** do not uninstall first. The new installers have passed offline stub tests only; they have not yet been validated on a real Android/Termux device or a real VM boot. Back up and stop the old VM, install the new route separately, verify the migration, and only then remove the old files. A fresh new VM is recommended; do not point the new installer at the old qcow2 disk and expect an in-place upgrade.

## Why a fresh install is safer

The old and new layouts differ:

| | Old patch | New VM route |
|---|---|---|
| Disk | `~/nod-vm/nod-disk.qcow2` | `~/.local/share/n8n-termux/vm/alpine.qcow2` |
| Guest Compose file | `/opt/n8n/docker-compose.yml` | `/opt/n8n/compose.yml` |
| Guest n8n port | 4310 | 5678, forwarded to Android 4310 |
| SSH | Password-based root login in the patch | Key-based `n8n` login |
| Resources | 4 vCPUs and 4096 MiB | 2 vCPUs and 4096 MiB by default |
| Log handling | Endlessly reconnecting watcher session | On-demand `n8n-logs vm`; no permanent watcher |

The new installer will not automatically import the old disk, Docker volumes, n8n encryption key, or credentials. Workflow exports also must not be assumed to include credentials. Plan to recreate credentials and API connections in the new n8n UI.

If sluggishness is your main problem, the lightweight route avoids QEMU and Docker and may use fewer resources, though actual performance has not been measured. It does not include the VM route’s Docker-based sandbox, task runners, or SearXNG stack. However, it pins n8n **2.x**. Check your old n8n version first; do not import workflows from a newer n8n 3.x installation into an older 2.x installation without reviewing compatibility and release notes.

## 1. Check what is installed and running

Run these in fish on the phone:

```fish
ls -ld "$HOME/nod-vm" "$HOME/.local/share/nod" "$HOME/.local/share/n8n-termux/vm"
```

```fish
ps -eo pid,args | grep '[q]emu-system-aarch64'
```

```fish
nmap -n -sT -PN -p 2222,4310 127.0.0.1
```

Missing old paths can be normal if you customized the patch. Do not move or delete a disk while its QEMU process is still running.

## 2. Export and record your old n8n configuration

The old patch uses the root password `root` and forwards ports without restricting them to localhost. If still using those defaults, restrict network exposure and shut it down promptly after exporting.

While the old n8n UI is still running:

1. Export every workflow you need from the n8n UI and save the exports somewhere private.
2. Record which credentials, OAuth connections, API providers, environment variables, and webhook URLs you use. Recreate OAuth connections in the new UI; do not paste secrets into chat, issues, or this repository.
3. Check the old n8n version and compare it with the route you plan to install. A full old-disk backup preserves recovery data, but it does not automatically make credentials portable to a new encryption key.

If you can SSH into the old VM, this read-only command can help identify its container version; SSH may prompt for the old password locally:

```fish
ssh -p 2222 root@127.0.0.1 'docker compose -f /opt/n8n/docker-compose.yml exec n8n n8n --version'
```

Use a different old SSH user in that command if you changed it. Do not put the old password in the command line or send it to anyone.

## 3. Stop the old VM cleanly

Prefer a guest poweroff over killing QEMU. This command stops the old Compose containers **without deleting volumes** and then powers off the guest:

```fish
ssh -p 2222 root@127.0.0.1 'docker compose -f /opt/n8n/docker-compose.yml down && poweroff'
```

If SSH is unavailable, use the old QEMU guest console and run this inside the guest instead:

```fish
poweroff
```

Close the old **log watch** Termux session with **Ctrl+C**. Otherwise its reconnect loop can keep waking up and using battery after the VM stops. The QEMU console session should exit when the guest powers off.

Verify that QEMU exited and both ports closed:

```fish
ps -eo pid,args | grep '[q]emu-system-aarch64'
```

```fish
nmap -n -sT -PN -p 2222,4310 127.0.0.1
```

If QEMU is still listed, inspect its full command and PID before signaling anything. Do not use a broad `pkill` or `killall`; it could stop the wrong VM. Only signal the specific verified old QEMU PID, and preserve the disk before considering a forced kill.

If you previously enabled the optional Android phantom-process tweak and no longer want it, the old helper can delete its setting and re-enable sync while it is still installed (it does **not** restore a previously customized value):

```fish
vm-off
```

That command is unrelated to QEMU shutdown. If Wireless Debugging is already disconnected, reconnect it or use the new helper later with the current explicit `127.0.0.1:PORT`. Turn Wireless Debugging off in Android Settings when finished.

## 4. Preserve the old VM before installing

Leave the original disk in place. A qcow2 disk can depend on other backing files, so moving or copying only `nod-disk.qcow2` may make a backup unusable. After shutdown, inspect its chain:

```fish
qemu-img info --backing-chain "$HOME/nod-vm/nod-disk.qcow2"
```

Keep every backing file identified by the output. If you copy the disk to external storage, protect the backup as sensitive, preserve the entire backing chain, and check the copied chain with `qemu-img info --backing-chain` before relying on it; absolute backing paths may still point to the original files. Do not move or delete those originals until the copy is independently verified. Keep your workflow exports separately too.

The new installer uses a different VM directory and will replace conflicting launcher commands while making `.pre-n8n-backup` copies of existing regular files where applicable. An existing backup is not overwritten; symlinks are not backed up this way. You do not need to delete the old scripts first.

## 5. Install and verify the new route

Adjust the checkout path if your new repository is elsewhere.

For the full VM route:

```fish
bash "$HOME/nod-n8n-termux-install/install.sh" --vm --no-start
```

For the lighter non-VM route:

```fish
bash "$HOME/nod-n8n-termux-install/install.sh" --lightweight --no-start
```

Completely restart Termux after the first installation, then start only the route you chose:

```fish
env N8N_READY_TIMEOUT=5400 n8n-up vm
```

Or:

```fish
env N8N_READY_TIMEOUT=900 n8n-up lightweight
```

Do not run the old and new servers together; both use Android port 4310, and the VM routes also use SSH port 2222.

In the new n8n UI:

1. Create the new owner account.
2. Import the exported workflows.
3. Recreate credentials, OAuth connections, provider settings, and webhook URLs.
4. Run each important workflow manually and check executions, credentials, webhooks, and logs.
5. Verify a reboot/start/stop cycle before deleting the old backup.

If the new VM reports insufficient free space while the old disk is preserved, its default **20 GiB hard preflight** is doing its job. Prefer the lightweight route if compatible, or move the verified old backup off the phone before removing it locally. Do not lower the threshold without budgeting for Docker images and sandbox volumes.

## 6. Decide what to remove after verification

Once the new setup works and you have an independently verified backup, identify the old disk, any backing files, and old state before deciding what to remove. Do not delete the old VM just to make the new installation work. If you want help reclaiming space, share the **non-secret** output of `qemu-img info --backing-chain` and the paths you intend to remove first. The old disk contains your workflows, credentials and potentially other private data.

Do not post screenshots or logs containing credentials, private keys, pairing codes, or secret environment values.
