#!/usr/bin/env bash
# Validate host-image source configuration without requiring a container build.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
sudoers="${repo_root}/rootfs/etc/sudoers.d/sudoers"
sshd_hardening="${repo_root}/rootfs/etc/ssh/sshd_config.d/00-sandbox-hardening.conf"
zoxide_fish="${repo_root}/rootfs/usr/share/fish/vendor_conf.d/zoxide.fish"
authorized_keys_sshd="${repo_root}/rootfs/etc/ssh/sshd_config.d/10-authorized-keys.conf"
box="${repo_root}/scripts/box/box"
workflow="${repo_root}/.github/workflows/build.yml"
kairos_updater="${repo_root}/kairos/rootfs/usr/bin/kairos-auto-update"
smoke_test="${repo_root}/scripts/vm/smoke-test-qcow2.sh"

if ! grep -Fqx \
    '  ghcr.io/felstormrage/agent-sandbox-image/opencode:latest' \
    "${box}"; then
    echo "box does not use the published OpenCode image reference" >&2
    exit 1
fi

kairos_promotion_image="$(
    sed -n '/- name: Promote kairos-latest/,/docker buildx imagetools create/p' \
        "${workflow}" | sed -n 's/^ *IMAGE: //p'
)"
if [[ "${kairos_promotion_image}" != \
      '${{ env.REGISTRY }}/${{ steps.image.outputs.name }}/kairos' ]]; then
    echo "Kairos promotion does not use the published package" >&2
    exit 1
fi

if ! grep -Fqx \
    'image="ghcr.io/felstormrage/agent-sandbox-image/kairos:kairos-latest"' \
    "${kairos_updater}"; then
    echo "Kairos auto-updater does not use the published package" >&2
    exit 1
fi

if grep -Fq '${USERNAME}' "${sudoers}"; then
    echo "sudoers contains an unresolved USERNAME placeholder" >&2
    exit 1
fi

if ! grep -Fqx '%wheel ALL=(ALL) NOPASSWD: ALL' "${sudoers}"; then
    echo "sudoers does not grant the wheel group passwordless sudo" >&2
    exit 1
fi

for directive in \
    'PasswordAuthentication no' \
    'KbdInteractiveAuthentication no' \
    'PermitRootLogin no'; do
    grep -Fqx "${directive}" "${sshd_hardening}" || {
        echo "sshd hardening config is missing: ${directive}" >&2
        exit 1
    }
done

if ! grep -Fqx 'if type -q zoxide' "${zoxide_fish}"; then
    echo "zoxide fish integration does not tolerate first-boot installation ordering" >&2
    exit 1
fi

grep -Fq 'run_check {sudo -n true} SUDO_POLICY' \
    "${repo_root}/scripts/vm/smoke-test-qcow2.sh" || {
    echo "smoke test does not check the passwordless sudo contract" >&2
    exit 1
}

grep -Fq 'grep -qix "passwordauthentication no"' \
    "${repo_root}/scripts/vm/smoke-test-qcow2.sh" || {
    echo "smoke test's SSH policy check is case-sensitive" >&2
    exit 1
}

for marker in SSH_KEY_SYNC SYNCED_AUTHORIZED_KEYS SYNCED_KEYS_LABEL; do
    grep -Fq "} ${marker}" "${smoke_test}" || {
        echo "smoke test does not verify ${marker}" >&2
        exit 1
    }
done

grep -Fq 'puts "ok: SSH_LOGIN"' "${smoke_test}" || {
    echo "smoke test does not verify a real SSH login" >&2
    exit 1
}

grep -Fqx 'AuthorizedKeysFile .ssh/authorized_keys /etc/ssh/authorized_keys.d/%u' \
    "${authorized_keys_sshd}" || {
    echo "sshd does not read the synced authorized_keys directory" >&2
    exit 1
}

if grep -Fq 'credentials' "${workflow}"; then
    echo "build workflow still publishes console credentials" >&2
    exit 1
fi

required_steps="$(grep -Fc 'name: Require host account settings' "${workflow}")"
if [ "${required_steps}" -ne 2 ]; then
    echo "both host image jobs must require HOST_USER and HOST_PASSWORD" >&2
    exit 1
fi

for containerfile in \
    "${repo_root}/fedora-minimal/Containerfile" \
    "${repo_root}/kairos/Containerfile"; do
    grep -Fq 'COPY rootfs/ /' "${containerfile}" || {
        echo "$(basename "$(dirname "${containerfile}")") does not copy the shared rootfs" >&2
        exit 1
    }
done

echo "Host and box configuration is valid"
