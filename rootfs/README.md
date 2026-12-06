# rootfs/ - Shared Configuration and Scripts

This directory contains files shared across all sandbox image variants (fedora-minimal, kairos, etc.).

## Structure

```
rootfs/
├── etc/profile.d/
│   └── zz-fish-interactive.sh            # Interactive bash hands off to fish
├── etc/ssh-key-sync.conf                 # Key sync source URL and target UID
├── etc/sudoers.d/sudoers                 # Passwordless sudo for wheel
├── etc/ssh/sshd_config.d/
│   └── 00-sandbox-hardening.conf         # Key-only SSH and no root login
├── usr/bin/
│   ├── install-homebrew                 # Pinned Homebrew installer
│   ├── brew-firstboot                   # Run the installer as the admin user
│   └── ssh-key-sync                     # Keep GitHub keys in authorized_keys
├── usr/lib/systemd/journald.conf.d/
│   └── size.conf                        # Cap journald at 200M
├── usr/lib/systemd/system/
│   ├── brew-firstboot.service
│   ├── ssh-key-sync.service
│   └── ssh-key-sync.timer
└── usr/share/fish/vendor_conf.d/
    ├── brew.fish                        # Fish shell integration for Homebrew
    └── zoxide.fish                      # Fish shell integration for zoxide
```

## Shared Files

### Scripts

- **install-homebrew**: Pinned to a specific release via SHA256 hash
  - Used by both fedora-minimal and kairos through `brew-firstboot`
  - Hash: `34090c61925f5d5c4caca7f1f7089efac33056b1603b4d62b4671d8d22f28fb3`

- **brew-firstboot**: Resolves the admin account (UID 1000) at runtime and runs
  `install-homebrew` through `runuser`. The image therefore carries no
  username, and `/home/linuxbrew` is created on the real `/home` layout of each
  host.

- **ssh-key-sync**: Fetches `KEY_URL` (the GitHub account's public keys) and
  keeps them in a marked block of `~/.ssh/authorized_keys` for every human
  account (or `ADMIN_USER`). Everything outside the block is preserved, stale
  keys are removed, and the file is relabelled with `restorecon`, because an
  SELinux-enforcing host refuses to read a file with a `/tmp` label. Run as
  root by `ssh-key-sync.timer`.

### Configuration Files
- **sudoers/sudoers**: Passwordless sudo for the `wheel` group
- **ssh-key-sync.conf**: `KEY_URL` and an optional `ADMIN_USER`
- **ssh/sshd_config.d/00-sandbox-hardening.conf**: Disable SSH password,
  keyboard-interactive, and root login; passwords remain available on serial console
- **profile.d/zz-fish-interactive.sh**: Hand interactive bash sessions to fish
  while non-interactive shells stay bash
- **journald.conf.d/size.conf**: Cap journald logs at 200M
- **fish/vendor_conf.d/*.fish**: Shell integration files

## Usage in Containerfiles

```dockerfile
COPY rootfs/ /
COPY {image}/ /
RUN chmod 0755 /usr/bin/install-homebrew /usr/bin/brew-firstboot /usr/bin/ssh-key-sync
```

No file is templated with a username. The first-boot scripts resolve the admin
account (UID 1000) at runtime.

## Why Shared?

These files are shared because:
1. **Identical pinned versions** - both images use the same Homebrew release
2. **Same hash verification** - same SHA for consistency
3. **Reduce duplication** - avoid maintaining the same script in multiple places
4. **Easier updates** - update once, all images get the fix
5. **Consistent behavior** - same scripts produce same results

## Notes

- Uses `/var/tmp` (not `/tmp`) because Kairos mounts `/tmp` with `noexec`
- Hashes must be updated together when upgrading the Homebrew installer
- Fish configuration files persist across image upgrades (under `/usr/share`)
- Each image can override these by placing files in its own `{image}/rootfs/` directory
