# Kairos sandbox host image

This is a Fedora-based Kairos **BYOI** (bring your own image) host. Kairos
manages the immutable root filesystem, bootloader, initramfs, A/B updates, and
the `kairos-agent`. The image adds the sandbox tooling without installing a
second immutable-OS framework such as `bootc`.

Included:

- Kairos `kairos-init` v4.7.0 on Fedora
- Podman, `containernetworking-plugins`, `nftables`, and IPv4 forwarding
- gVisor `runsc` and its containerd shim, registered as a Podman runtime
- Firecracker and Jailer
- `fish`, `tmux`, Neovim, ripgrep, `fd`, `bat`, `eza`, `zoxide`, `btop`, and
  related CLI tools
- `/bin/bash` as the account shell; interactive sessions hand off to `fish`
- Homebrew installed on first boot into `/home/linuxbrew`
- SSH key sync timer (`ssh-key-sync.timer`), which copies the GitHub account's
  public keys into a managed block of `~/.ssh/authorized_keys`
- Automatic updates from the published `kairos-latest` image
- Serial console on `ttyS0`, key-only SSH, and root SSH login disabled
- SELinux enabled in permissive mode; move to enforcing after validating the
  sandbox stack

The Kairos image does not enable a default-deny host firewall because Podman,
gVisor, and Firecracker networking need explicit rules. Keep the VM behind the
Proxmox firewall or a VPN, or add and test your own nftables policy.

The account shell is `/bin/bash`. Interactive bash sessions (`ssh`, the serial
console, and `tmux`) start `fish`; scripts, `scp`, and non-interactive SSH
commands stay on bash. An existing install that already created `nithin` with
fish can switch with `sudo usermod -s /bin/bash nithin`.

Kairos updates are managed separately from the OpenCode container images. The
host checks the published `kairos-latest` image automatically (see
[Automatic updates](#automatic-updates)); to update immediately:

```sh
sudo kairos-agent upgrade \
  --source oci:ghcr.io/felstormrage/agent-sandbox-image/kairos:kairos-latest
```

## Build

```sh
docker build --platform linux/amd64 \
  -f kairos/Containerfile \
  --build-arg VERSION=0.1.0 \
  -t ghcr.io/felstormrage/agent-sandbox-image/kairos:kairos-0.1.0 \
  .
```

The image is amd64-only because gVisor and Firecracker are selected with
`uname -m` during the build.

## Weekly qcow2 artifact

On non-pull-request runs, the `Build Kairos image` GitHub Actions job:

1. Builds and pushes the OCI image with `kairos-<version>`,
   branch/PR/commit tags, and a keyless cosign signature.
2. Runs AuroraBoot against that image to create a pre-installed EFI raw disk.
3. Converts the raw disk to qcow2, boots it, and uploads it as
   `kairos-<version>-amd64-qcow2`.
4. Promotes `kairos-latest` to the tested image digest.

The artifact ZIP contains:

- `kairos-<version>-amd64.qcow2`
- `SHA256SUMS`

Both disk builds require the repository variable `HOST_USER` (the admin
account name) and the repository secret `HOST_PASSWORD` (its console
password); the build fails without them. SSH is key-only: set the repository
secret `HOST_SSH_PUBLIC_KEY` to the public key that should be authorized for
`HOST_USER`. If it is not set, SSH depends on the first-boot SSH key sync,
which fetches the GitHub account's keys. CI replaces `__USERNAME__`,
`__PASSWORD_HASH__`, and `__SSH_PUBLIC_KEY__` before booting
AuroraBoot. To change the groups or shell, edit `cloud-config.yaml`.

## Automatic updates

The image ships a `kairos-auto-update.timer`. It checks once a day at 06:00 UTC
with up to one hour of random delay and catches up after downtime. The weekly
image build means an update normally appears on Monday, but the daily check also
picks up a late or re-run build without waiting another week. The timer reads the
`org.opencontainers.image.version` label from
`ghcr.io/felstormrage/agent-sandbox-image/kairos:kairos-latest` with `skopeo` and
compares it with `KAIROS_VERSION` in `/etc/kairos-release`.

- If the versions match, the check exits without downloading or rebooting.
- If the remote version is newer, it verifies the image's keyless cosign
  signature, resolves the remote digest, then runs
  `kairos-agent upgrade --source oci:...@sha256:...` and reboots into that exact
  image. The digest pin also closes the race where `kairos-latest` moves between
  the version check and the upgrade.
- The signature must be issued by this repository's
  `.github/workflows/build.yml` on `main` and by GitHub Actions OIDC. Forks must
  override `KAIROS_UPDATE_COSIGN_IDENTITY` and
  `KAIROS_UPDATE_COSIGN_ISSUER` in the service environment.
- CI promotes `kairos-latest` only after the qcow2 artifact builds, boots, and
  uploads, so an image whose disk build failed does not become the update
  channel.
- If the installed version is newer, the check leaves it alone. This prevents a
  tagged release from being downgraded to a `main` build.
- The timer is skipped when the system is booted into recovery mode.
- Only the active system is upgraded. The recovery partition stays at the
  version installed with the qcow2 unless you upgrade it manually with
  `kairos-agent upgrade --recovery`.
- The host reboots to activate the new image, so running containers and VMs are
  interrupted.
- About three minutes after the updated system boots, a healthcheck verifies the
  system state, `sshd`, `qemu-guest-agent`, Podman, gVisor, and Firecracker. If
  any check fails, it selects the fallback boot entry and reboots. A failed
  marker is renamed so a broken image cannot cause a reboot loop.

The check assumes the GHCR package is publicly readable. For a private package,
configure registry credentials for both `skopeo` and `kairos-agent`, or the
check and upgrade will fail.

`kairos-latest` is the main-branch prerelease channel. A host installed from a
tagged release will move to a newer main build. Pin or disable the timer if you
want a host to stay on a tagged release.

To run the version, digest, and signature checks without upgrading:

```sh
sudo /usr/bin/kairos-auto-update --check
```

To inspect a failed run:

```sh
sudo journalctl -u kairos-auto-update.service
```

To roll back manually after an upgrade that boots but misbehaves:

```sh
sudo kairos-agent bootentry --select fallback
sudo reboot
```

Because the timer is baked into the image, a node installed from an older qcow2
needs one manual upgrade before automatic updates begin:

```sh
sudo kairos-agent upgrade \
  --source oci:ghcr.io/felstormrage/agent-sandbox-image/kairos:kairos-latest
```

Images from before the updater moved to `/usr/bin` are handled by
`kairos-legacy-cleanup.service`, which removes the old `/etc/systemd` units and
the old `/usr/local/bin` script on the first boot after the upgrade.

Disable or reschedule the timer with:

```sh
sudo systemctl disable --now kairos-auto-update.timer
sudo systemctl edit kairos-auto-update.timer
```

## Boot in Proxmox

1. Extract the downloaded artifact ZIP.
2. Import the qcow2 disk with `qm importdisk`, or attach it as a SATA/SCSI disk.
3. Use OVMF/UEFI, CPU type `host`, and a serial console on `ttyS0`.
4. Give the VM at least 4 GB of RAM and 20 GB of disk. Firecracker needs
   `/dev/kvm`, so enable nested virtualization on the Proxmox host if the VM
   runs inside another VM.
5. Log in at the serial console as `HOST_USER` with the `HOST_PASSWORD` used
   for the build, or over SSH with the key configured in
   `HOST_SSH_PUBLIC_KEY`. The first boot installs Homebrew and enables the SSH
   key sync timer.

The qcow2 is already installed. The `install:` block in `cloud-config.yaml`
drives AuroraBoot's unattended install and enables key-only SSH, SELinux, and
the serial-console kernel arguments.
