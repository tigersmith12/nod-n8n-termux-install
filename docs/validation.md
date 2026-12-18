# Validation status

The latest offline `bash tests/smoke.sh` run passed all seven stages. It checks shell syntax, helper behavior, simulated lifecycle and ADB operations, stubbed lightweight and VM installers, and seed/configuration markers. These are tests with local files and fake commands, not proof of a working installation on a phone.

Not yet tested on a real device: Termux packages and fish, proot-distro/npm and native modules, Android ADB settings and rollback, actual Alpine download and firmware/NoCloud boot, Docker Compose startup, or n8n network readiness. QEMU firmware variable-store behavior, KVM availability, and guest networking are device-dependent. Upstream generator/Compose inputs and SearXNG's `latest` image can change.

To rerun the offline checks from the repository root:

```sh
bash tests/smoke.sh
```

The VM installer verifies its downloaded Alpine image against the published SHA-512 file; that is an integrity check, not independent signature verification. See [the VM guide](vm.md) for configuration and backup checks, and [the lightweight guide](lightweight.md) for its version and restore limitations.

Sandbox sharing has additional offline stub tests (`bash tests/sandbox-share.sh`) for unique service detection, start/status selection, SSH arguments, and readiness failure. The Windows PowerShell tunnel helper, guest SSH configuration, Android networking, runner registration and authenticated sandbox tasks have not been tested on a real device.
