#!/usr/bin/env bash
# Exercise the Proxmox helper without requiring a Proxmox host or network access.
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
sandbox="$(mktemp -d)"
trap 'rm -rf "$sandbox"' EXIT
mkdir -p "$sandbox/bin"

cat >"$sandbox/bin/id" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -u ]; then
  echo 0
else
  /usr/bin/id "$@"
fi
EOF

cat >"$sandbox/bin/pvesm" <<'EOF'
#!/usr/bin/env bash
printf 'Name Type Status Total Used Available %%\nlocal-lvm lvm active 1 0 1 0%%\n'
EOF

cat >"$sandbox/bin/pvesh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF

cat >"$sandbox/bin/qm" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  'status '*) exit 1 ;;
  'config '*) echo 'unused0: local-lvm:vm-105-disk-0' ;;
esac
EOF

cat >"$sandbox/bin/qemu-img" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = info ]; then
  echo '{"virtual-size":10737418240}'
fi
EOF

cat >"$sandbox/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
args=("$@")
out=""
url=""
progress=0
resume=0
silent=0
stall_timeout=0

for ((i = 0; i < ${#args[@]}; i++)); do
  case "${args[i]}" in
    --output) ((i += 1)); out="${args[i]}" ;;
    --progress-bar) progress=1 ;;
    --continue-at) ((i += 1)); [ "${args[i]}" = - ] && resume=1 ;;
    --silent|-s) silent=1 ;;
    --speed-time) ((i += 1)); [ "${args[i]}" -gt 0 ] && stall_timeout=1 ;;
    http://*|https://*) url="${args[i]}" ;;
  esac
done

if [[ "$url" == *api.github.com* ]]; then
  cat >"$out" <<'JSON'
[{"tag_name":"snapshot-test","draft":false,"assets":[{"name":"fedora-minimal-1.0-amd64.qcow2","browser_download_url":"https://github.com/example/release/image.qcow2"}]}]
JSON
else
  if (( ! progress || ! resume || silent || ! stall_timeout )); then
    echo 'QCOW2 download has invalid progress, resume, or stall-timeout options' >&2
    exit 2
  fi
  echo 'download progress: 50%' >&2
  : >"$out"
fi
EOF

chmod +x "$sandbox/bin"/*

output=$(PATH="$sandbox/bin:$PATH" "$script_dir/create-proxmox-vm.sh" \
  --image fedora-minimal \
  --source latest \
  --repository owner/repo \
  --vmid 105 \
  --storage local-lvm \
  --name test-vm \
  --no-start \
  --no-onboot \
  --yes 2>&1)

grep -Fq 'download progress: 50%' <<<"$output"
echo 'ok: Proxmox QCOW2 download reports progress and supports stall recovery'
