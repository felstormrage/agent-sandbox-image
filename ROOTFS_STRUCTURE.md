# rootfs Directory Structure Guide

This document explains the rootfs directory structure used in this repository to maintain consistency and reduce duplication.

## Quick Reference

```
agent-sandbox-image/
├── rootfs/                    # Shared across all images
│   ├── etc/profile.d/zz-fish-interactive.sh
│   ├── etc/ssh-key-sync.conf
│   ├── etc/sudoers.d/sudoers
│   ├── etc/ssh/sshd_config.d/{00-sandbox-hardening,10-authorized-keys}.conf
│   ├── usr/bin/{install-homebrew,brew-firstboot,ssh-key-sync}
│   ├── usr/lib/systemd/journald.conf.d/size.conf
│   ├── usr/lib/systemd/system/{brew-firstboot,ssh-key-sync}.service
│   ├── usr/lib/systemd/system/ssh-key-sync.timer
│   ├── usr/share/fish/vendor_conf.d/*.fish
│   └── README.md
├── kairos/
│   ├── Containerfile          # Uses: COPY rootfs/ / && COPY kairos/rootfs/ /
│   └── rootfs/                # Kairos-specific: systemd units, kairos scripts
├── fedora-minimal/
│   ├── Containerfile          # Uses: COPY rootfs/ / && COPY fedora-minimal/rootfs/ /
│   └── rootfs/                # Fedora-specific: fail2ban, bootc overrides
└── ...
```

## Shared vs Image-Specific

### Shared (/rootfs/)
Files used by **all** sandbox images:
- Installer and first-boot scripts (must have identical SHA256 hashes)
- Common systemd journald config
- Common systemd units for first boot and SSH key sync
- Common shell integration files
- No username templating: scripts resolve the admin account (UID 1000) at runtime

### Image-Specific ({image}/rootfs/)
Files unique to one image:
- **kairos/rootfs/**: Kairos services (auto-update, healthcheck), gVisor/Firecracker configs, legacy cleanup
- **fedora-minimal/rootfs/**: Fedora bootc-specific (kargs, fail2ban), bootc timers, legacy cleanup

## File Naming & Parameterization

There is no build-time username substitution. The admin account is created by
the disk configuration (`HOST_USER`), and the first-boot scripts look up
UID 1000 with `getent`, so one image works for any account name.

Service units are static files copied straight into the image.

### Pinned Hashes
Installer scripts must include SHA256 verification:
- `install-homebrew`: `34090c61925f5d5c4caca7f1f7089efac33056b1603b4d62b4671d8d22f28fb3`

**When updating this, update hash + script together and test both images.**

## Containerfile Pattern

### Standard COPY Pattern
```dockerfile
ARG VERSION=0.1.0

# Copy shared files first
COPY rootfs/ /

# Copy image-specific files (overrides shared if names conflict)
COPY {image-name}/rootfs/ /

# Set permissions once
RUN chmod 0755 /usr/bin/install-homebrew /usr/bin/brew-firstboot /usr/bin/ssh-key-sync
```

## Layer Efficiency

This structure keeps image layers minimal:
- `COPY rootfs/ /` - Single layer for all shared files
- `COPY {image}/rootfs/ /` - Single layer for image-specific files
- One final `RUN` for variable substitution and permissions

**Don't create separate RUN commands for each file!**

## Adding New Files

### To Shared (/rootfs/)
1. Place file in appropriate `/rootfs/usr/lib/...` hierarchy
2. Resolve any account-specific value at runtime (UID 1000), never with a template
3. If installer script, include SHA256 verification
4. Test that **both** images build correctly
5. Update rootfs/README.md if needed

### To Image-Specific ({image}/rootfs/)
1. Place file in `{image}/rootfs/...` hierarchy
2. Files here override shared ones if paths match
3. Test only the specific image

## Maintenance Checklist

When updating installer scripts:
- [ ] Update both hash AND script together
- [ ] Test fedora-minimal build
- [ ] Test kairos build
- [ ] Verify service startup works
- [ ] Check git diff (should show actual changes, not layer bloat)

When adding new configs:
- [ ] Determine: shared or image-specific?
- [ ] Add to correct rootfs directory
- [ ] Use `${USERNAME}` if username-dependent
- [ ] Add sed substitution if parameterized
- [ ] Test affected image builds
- [ ] Document in rootfs/README.md

## Why This Matters

This structure prevents:
- ❌ Maintaining install-homebrew in 2+ places
- ❌ Accidental divergence between images
- ❌ Large inline heredocs (hard to maintain)
- ❌ Lost syntax highlighting during review
- ❌ Difficult git diffs

This enables:
- ✓ Single source of truth for shared scripts
- ✓ Clear separation of image-specific vs shared
- ✓ Full syntax highlighting in repo
- ✓ Reviewable git diffs
- ✓ Easier updates and testing

## References

- See [rootfs/README.md](./rootfs/README.md) for detailed file descriptions
- See [kairos/Containerfile](./kairos/Containerfile) for kairos pattern example
- See [fedora-minimal/Containerfile](./fedora-minimal/Containerfile) for minimal pattern example
