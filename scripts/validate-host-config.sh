#!/usr/bin/env bash
# Validate host-image source configuration without requiring a container build.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sudoers="${repo_root}/rootfs/etc/sudoers.d/sudoers"
zoxide_fish="${repo_root}/rootfs/usr/share/fish/vendor_conf.d/zoxide.fish"

if grep -Fq '${USERNAME}' "${sudoers}"; then
    echo "sudoers contains an unresolved USERNAME placeholder" >&2
    exit 1
fi

if ! grep -Fqx '%wheel ALL=(ALL) NOPASSWD: ALL' "${sudoers}"; then
    echo "sudoers does not grant the wheel group passwordless sudo" >&2
    exit 1
fi

if ! grep -Fqx 'if type -q zoxide' "${zoxide_fish}"; then
    echo "zoxide fish integration does not tolerate first-boot installation ordering" >&2
    exit 1
fi

grep -Fq 'run_check {sudo -n true} SUDO_POLICY' \
    "${repo_root}/scripts/smoke-test-qcow2.sh" || {
    echo "smoke test does not check the passwordless sudo contract" >&2
    exit 1
}

for containerfile in \
    "${repo_root}/fedora-minimal/Containerfile" \
    "${repo_root}/kairos/Containerfile"; do
    grep -Fq 'COPY rootfs/ /' "${containerfile}" || {
        echo "$(basename "$(dirname "${containerfile}")") does not copy the shared rootfs" >&2
        exit 1
    }
done

echo "Host image configuration is valid"
