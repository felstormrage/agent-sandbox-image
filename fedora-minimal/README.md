# Fedora minimal sandbox host image

A Fedora `bootc` host with a minimal sandbox tool set. It keeps the immutable
bootc update path, the serial console, `fish`, Homebrew, and SSH key sync. It
does not add gVisor, Firecracker, or the Kairos container-networking stack, but
the standard `fedora-bootc` base already includes Podman, Skopeo, rpm-ostree,
toolbox, and common server tooling.

Included:

- Fedora `bootc` with `bootc-fetch-apply-updates.timer` moved to 04:00 daily
- Standard `fedora-bootc` base packages, including Podman, Skopeo, rpm-ostree,
  toolbox, chrony, and nftables
- `fish`, `tmux`, Neovim, ripgrep, `fd`, `bat`, `eza`, `zoxide`, `btop`, and
  related CLI tools
- `/bin/bash` as the account shell; interactive sessions hand off to `fish`
- Homebrew installed on first boot into `/home/linuxbrew`
- SSH key sync timer (`ssh-key-sync.timer`), which copies the GitHub account's
  public keys into a managed block of `~/.ssh/authorized_keys`
- Key-only SSH, root SSH login disabled, and firewalld with SSH allowed
  (the default zone also permits the DHCPv6 client)
- Serial console on `ttyS0`
- 200 MB journald cap
- auditd, fail2ban, and zram defaults
- kdump disabled for small VMs

The account shell is `/bin/bash`. Interactive bash sessions (`ssh`, the serial
console, and `tmux`) start `fish`; scripts, `scp`, and non-interactive SSH
commands stay on bash. An existing install that already created `nithin` with
fish can switch with `sudo usermod -s /bin/bash nithin`.

Updates are applied by bootc. The timer checks daily at 04:00 with a randomized
delay and catches up after downtime; bootc reboots after applying an update.

```sh
sudo bootc status
sudo bootc update
systemctl list-timers bootc-fetch-apply-updates.timer
```

To return to the previous deployment:

```sh
sudo bootc rollback
sudo reboot
```

Upgrades from images that kept the firstboot units in persistent `/etc/systemd`
are migrated by `fedora-minimal-legacy-cleanup.service` on the first boot. It
removes the stale units and re-enables the `/usr/lib` versions.

## Build

```sh
docker build --platform linux/amd64 \
  -f fedora-minimal/Containerfile \
  --build-arg VERSION=0.1.0 \
  -t ghcr.io/felstormrage/agent-sandbox-image/fedora-minimal:fedora-minimal-0.1.0 \
  .
```

The disk artifact is amd64-only. The OCI image can be rebuilt for arm64 later,
but the serial-console kernel arguments are currently scoped to x86_64.

## Weekly qcow2 artifact

On non-pull-request runs, the `Build Fedora minimal image` GitHub Actions job:

1. Builds and pushes the OCI image with `fedora-minimal-<version>`,
   branch/PR/commit tags, and a keyless cosign signature.
2. Uses `bootc-image-builder` to create a test qcow2 from the version tag and
   boots it under QEMU.
3. On `main`, promotes `fedora-minimal-latest` only after that boot test passes.
4. Builds the published qcow2 from `fedora-minimal-latest` on `main` (or the
   version tag elsewhere) so the installed system tracks future weekly upgrades,
   boots it, and uploads it as `fedora-minimal-<version>-amd64-qcow2`.

The artifact ZIP contains:

- `fedora-minimal-<version>-amd64.qcow2`
- `SHA256SUMS`

Both disk builds require the repository variable `HOST_USER` (the admin
account name) and the repository secret `HOST_PASSWORD` (its console
password); the build fails without them. SSH is key-only: set the repository
secret `HOST_SSH_PUBLIC_KEY` to the public key that should be authorized for
`HOST_USER`. If it is not set, SSH depends on the first-boot SSH key sync,
which fetches the GitHub account's keys. CI replaces `__USERNAME__`,
`__PASSWORD_HASH__`, and `__SSH_PUBLIC_KEY__` before invoking
`bootc-image-builder`. To change the groups or shell, edit `config.toml`.

## Boot in Proxmox

1. Extract the downloaded artifact ZIP.
2. Import the qcow2 disk with `qm importdisk`, or attach it as a SATA/SCSI disk.
3. Use OVMF/UEFI, CPU type `host`, and a serial console on `ttyS0`.
4. Give the VM at least 2 GB of RAM and 10 GB of disk.
5. Log in at the serial console as `HOST_USER` with the `HOST_PASSWORD` used
   for the build, or over SSH with the key configured in
   `HOST_SSH_PUBLIC_KEY`. The first boot installs Homebrew and enables the SSH
   key sync timer.

This image does not include gVisor or Firecracker and does not require KVM. It
does include the standard bootc/Podman tooling from the base image; use the
Kairos image when you need the full container and virtualization stack.
