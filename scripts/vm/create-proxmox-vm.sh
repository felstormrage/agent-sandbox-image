#!/usr/bin/env bash
# Create a Proxmox VM from one of the pre-installed agent sandbox QCOW2 images.
set -Eeuo pipefail

usage() {
  cat <<'EOF'
Usage: sudo ./scripts/vm/create-proxmox-vm.sh [options]

Creates an amd64 Proxmox VM from a Kairos or Fedora Minimal QCOW2 image. With no
options, the script asks for the VM's basic settings.

Options:
  --image <kairos|fedora-minimal>   Guest image type
  --source <path-or-url>             QCOW2 path or direct download URL
  --vmid <id>                       Proxmox VM ID
  --name <name>                     VM name
  --storage <storage>                VM image storage
  --cores <count>                   vCPU count
  --memory <MiB>                    Fixed memory allocation
  --disk-size <GiB>                 Minimum virtual disk size
  --bridge <bridge>                 Network bridge (default: vmbr0)
  --vlan <id>                       Optional VLAN tag
  --pool <pool>                     Optional Proxmox resource pool
  --display <serial0|std|virtio>    Display adapter (default: serial0)
  --machine <type>                  QEMU machine type (default: q35)
  --bios <ovmf|seabios>             VM firmware (default: ovmf)
  --cpu <type>                      CPU type (default: host)
  --scsihw <type>                   SCSI controller (default: virtio-scsi-single)
  --no-ssd                          Do not mark the disk as an SSD
  --no-discard                      Do not enable discard
  --no-iothread                     Do not enable an IO thread
  --no-guest-agent                  Do not enable the QEMU guest agent
  --no-start                        Do not start after creation
  --no-onboot                       Do not start when the Proxmox host boots
  -y, --yes                         Skip the final confirmation
  -h, --help                        Show this help
EOF
}

die() {
  echo "Error: $*" >&2
  exit 1
}

prompt() {
  local label="$1"
  local default_value="$2"
  local value
  if [ -n "$default_value" ]; then
    read -r -p "${label} [${default_value}]: " value
    printf '%s' "${value:-$default_value}"
  else
    read -r -p "${label}: " value
    printf '%s' "$value"
  fi
}

prompt_yes_no() {
  local label="$1"
  local default_value="$2"
  local value
  while true; do
    read -r -p "${label} [$([ "$default_value" = "yes" ] && printf 'Y/n' || printf 'y/N')]: " value
    value="${value:-$default_value}"
    case "${value,,}" in
      y|yes) printf 'yes'; return ;;
      n|no) printf 'no'; return ;;
      *) echo "Please answer yes or no." >&2 ;;
    esac
  done
}

positive_integer() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]] || die "$2 must be a positive integer"
}

ceil_gib() {
  python3 - "$1" <<'PY'
import sys
bytes_value = int(sys.argv[1])
gib = 1024 ** 3
print((bytes_value + gib - 1) // gib)
PY
}

IMAGE=""
SOURCE=""
VMID=""
NAME=""
STORAGE=""
CORES=""
MEMORY=""
DISK_SIZE=""
BRIDGE="vmbr0"
VLAN=""
POOL=""
DISPLAY="serial0"
MACHINE="q35"
BIOS="ovmf"
CPU="host"
SCSIHW="virtio-scsi-single"
SSD="1"
DISCARD="on"
IOTHREAD="1"
GUEST_AGENT="1"
START_AFTER="yes"
ONBOOT="yes"
CONFIRM="yes"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --image) IMAGE="${2:-}"; shift 2 ;;
    --source) SOURCE="${2:-}"; shift 2 ;;
    --vmid) VMID="${2:-}"; shift 2 ;;
    --name) NAME="${2:-}"; shift 2 ;;
    --storage) STORAGE="${2:-}"; shift 2 ;;
    --cores) CORES="${2:-}"; shift 2 ;;
    --memory) MEMORY="${2:-}"; shift 2 ;;
    --disk-size) DISK_SIZE="${2:-}"; shift 2 ;;
    --bridge) BRIDGE="${2:-}"; shift 2 ;;
    --vlan) VLAN="${2:-}"; shift 2 ;;
    --pool) POOL="${2:-}"; shift 2 ;;
    --display) DISPLAY="${2:-}"; shift 2 ;;
    --machine) MACHINE="${2:-}"; shift 2 ;;
    --bios) BIOS="${2:-}"; shift 2 ;;
    --cpu) CPU="${2:-}"; shift 2 ;;
    --scsihw) SCSIHW="${2:-}"; shift 2 ;;
    --no-ssd) SSD="0"; shift ;;
    --no-discard) DISCARD="off"; shift ;;
    --no-iothread) IOTHREAD="0"; shift ;;
    --no-guest-agent) GUEST_AGENT="0"; shift ;;
    --no-start) START_AFTER="no"; shift ;;
    --no-onboot) ONBOOT="no"; shift ;;
    -y|--yes) CONFIRM="no"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1 (use --help)" ;;
  esac
done

[ "$(id -u)" -eq 0 ] || die "Run this script as root on a Proxmox VE host"
INTERACTIVE=0
[ -t 0 ] && INTERACTIVE=1
for command in qm pvesm pvesh qemu-img python3 curl; do
  command -v "$command" >/dev/null 2>&1 || die "Required command is missing: $command"
done

case "$IMAGE" in
  kairos)
    default_name="kairos-sandbox"
    default_cores="4"
    default_memory="4096"
    default_disk="20"
    ;;
  fedora-minimal)
    default_name="fedora-sandbox"
    default_cores="2"
    default_memory="2048"
    default_disk="10"
    ;;
  "")
    [ "$INTERACTIVE" -eq 1 ] || die "Set --image kairos or --image fedora-minimal"
    echo "Select the image to install:"
    echo "  1) Kairos (sandbox host with gVisor and Firecracker)"
    echo "  2) Fedora Minimal (minimal bootc host)"
    choice="$(prompt 'Image' 1)"
    case "$choice" in
      1|kairos)
        IMAGE="kairos"
        default_name="kairos-sandbox"
        default_cores="4"
        default_memory="4096"
        default_disk="20"
        ;;
      2|fedora-minimal|fedora)
        IMAGE="fedora-minimal"
        default_name="fedora-sandbox"
        default_cores="2"
        default_memory="2048"
        default_disk="10"
        ;;
      *) die "Invalid image selection" ;;
    esac
    ;;
  *) die "--image must be kairos or fedora-minimal" ;;
esac

if [ -z "$SOURCE" ]; then
  [ "$INTERACTIVE" -eq 1 ] || die "Set --source to a QCOW2 path or direct URL"
  SOURCE="$(prompt 'QCOW2 path or direct URL' '')"
fi
[ -n "$SOURCE" ] || die "A QCOW2 path or URL is required"

if [ -z "$VMID" ]; then
  VMID="$(pvesh get /cluster/nextid)"
  [ "$INTERACTIVE" -eq 0 ] || VMID="$(prompt 'VM ID' "$VMID")"
fi
positive_integer "$VMID" "VM ID"
qm status "$VMID" >/dev/null 2>&1 && die "VM ID $VMID already exists"
[ "$VMID" -ge 100 ] || die "VM ID must be 100 or greater"

image_storages="$(pvesm status --content images | awk 'NR > 1 && $3 == "active" {print $1}')"
[ -n "$image_storages" ] || die "No active Proxmox storage supports VM images"
if [ -z "$STORAGE" ]; then
  STORAGE="$(printf '%s\n' "$image_storages" | awk '$1 == "local-lvm" {print; exit}')"
  STORAGE="${STORAGE:-$(printf '%s\n' "$image_storages" | head -n1)}"
  if [ "$INTERACTIVE" -eq 1 ]; then
    echo "Image-capable storage: $(printf '%s' "$image_storages" | paste -sd, -)"
    STORAGE="$(prompt 'VM storage' "$STORAGE")"
  fi
fi
printf '%s\n' "$image_storages" | grep -Fxq "$STORAGE" || die "Storage $STORAGE is not active or does not support VM images"

NAME="${NAME:-$default_name}"
CORES="${CORES:-$default_cores}"
MEMORY="${MEMORY:-$default_memory}"
DISK_SIZE="${DISK_SIZE:-$default_disk}"
if [ "$INTERACTIVE" -eq 1 ]; then
  NAME="$(prompt 'VM name' "$NAME")"
  CORES="$(prompt 'CPU cores' "$CORES")"
  MEMORY="$(prompt 'Memory in MiB' "$MEMORY")"
  DISK_SIZE="$(prompt 'Minimum disk size in GiB' "$DISK_SIZE")"
  BRIDGE="$(prompt 'Network bridge' "$BRIDGE")"
  [ -n "$VLAN" ] || VLAN="$(prompt 'VLAN tag (blank for none)' '')"
  DISPLAY="$(prompt 'Display type (serial0, std, or virtio)' "$DISPLAY")"
fi
[[ "$NAME" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || die "VM name contains unsupported characters"

positive_integer "$CORES" "CPU cores"
positive_integer "$MEMORY" "Memory"
positive_integer "$DISK_SIZE" "Disk size"
case "$DISPLAY" in serial0|std|virtio) ;; *) die "Unsupported display type: $DISPLAY" ;; esac
case "$BIOS" in ovmf|seabios) ;; *) die "Unsupported BIOS: $BIOS" ;; esac
if [ -n "$VLAN" ]; then
  positive_integer "$VLAN" "VLAN"
  [ "$VLAN" -le 4094 ] || die "VLAN must be between 1 and 4094"
fi

[ -t 0 ] && START_AFTER="$(prompt_yes_no 'Start VM after creation' "$START_AFTER")"
[ -t 0 ] && ONBOOT="$(prompt_yes_no 'Start VM when the Proxmox host boots' "$ONBOOT")"

TMPDIR=""
cleanup() {
  if [ -n "$TMPDIR" ] && [ -d "$TMPDIR" ]; then
    rm -rf "$TMPDIR"
  fi
}
trap cleanup EXIT

case "$SOURCE" in
  http://*|https://*)
    TMPDIR="$(mktemp -d /var/tmp/agent-sandbox-image.XXXXXX)"
    QCOW="$TMPDIR/${IMAGE}.qcow2"
    echo "Downloading $SOURCE..."
    curl --fail --location --retry 3 --retry-all-errors --output "$QCOW" "$SOURCE"
    ;;
  *)
    QCOW="$(readlink -f -- "$SOURCE")"
    [ -f "$QCOW" ] || die "QCOW2 file does not exist: $SOURCE"
    ;;
esac

image_info="$(qemu-img info --output=json "$QCOW")"
virtual_bytes="$(printf '%s' "$image_info" | python3 -c 'import json,sys; print(int(json.load(sys.stdin)["virtual-size"]))')"
minimum_image_size="$(ceil_gib "$virtual_bytes")"
if [ "$DISK_SIZE" -lt "$minimum_image_size" ]; then
  echo "Requested disk size (${DISK_SIZE} GiB) is smaller than the image's virtual disk (${minimum_image_size} GiB)."
  echo "Using ${minimum_image_size} GiB because QCOW2 disks cannot be shrunk."
  DISK_SIZE="$minimum_image_size"
fi
qemu-img check -q "$QCOW" || die "qemu-img check failed"

if [[ "$SOURCE" != http://* && "$SOURCE" != https://* ]] && [ -f "$(dirname "$QCOW")/SHA256SUMS" ]; then
  echo "Verifying SHA256SUMS..."
  (cd "$(dirname "$QCOW")" && sha256sum --ignore-missing -c SHA256SUMS) \
    || die "Checksum verification failed"
fi

cat <<EOF

VM plan:
  Image:        $IMAGE
  VM ID/name:   $VMID / $NAME
  Storage:      $STORAGE
  Machine/BIOS: $MACHINE / $BIOS
  CPU/memory:   $CPU, $CORES cores / $MEMORY MiB
  Disk:         SCSI $SCSIHW, minimum $DISK_SIZE GiB, SSD=$SSD, discard=$DISCARD, iothread=$IOTHREAD
  Network:      virtio on $BRIDGE${VLAN:+, VLAN $VLAN}
  Display:      $DISPLAY (serial console remains available on serial0)
  Guest agent:  $([ "$GUEST_AGENT" = 1 ] && echo enabled || echo disabled)
  Start now:    $START_AFTER
  Start at boot:$ONBOOT
EOF

if [ "$CONFIRM" = "yes" ]; then
  [ "$INTERACTIVE" -eq 1 ] || die "Pass --yes to create a VM without an interactive terminal"
  [ "$(prompt_yes_no 'Create this VM' no)" = yes ] || { echo "Cancelled."; exit 0; }
fi

network="virtio,bridge=${BRIDGE}"
[ -n "$VLAN" ] && network+=",tag=${VLAN}"
onboot="$([ "$ONBOOT" = "yes" ] && echo 1 || echo 0)"

create_args=(
  "$VMID"
  --name "$NAME"
  --machine "$MACHINE"
  --bios "$BIOS"
  --ostype l26
  --cpu "$CPU"
  --sockets 1
  --cores "$CORES"
  --memory "$MEMORY"
  --balloon 0
  --scsihw "$SCSIHW"
  --net0 "$network"
  --serial0 socket
  --vga "$DISPLAY"
  --agent "enabled=${GUEST_AGENT}"
  --boot order=scsi0
  --onboot "$onboot"
)
if [ "$BIOS" = ovmf ]; then
  create_args+=(--efidisk0 "${STORAGE}:4,efitype=4m,pre-enrolled-keys=0")
fi

if [ -n "$POOL" ]; then
  pvesh get "/pools/${POOL}" >/dev/null 2>&1 || die "Proxmox pool does not exist: $POOL"
fi

echo "Creating VM $VMID..."
qm create "${create_args[@]}"
[ -n "$POOL" ] && qm set "$VMID" --pool "$POOL"

echo "Importing disk (this can take several minutes)..."
qm importdisk "$VMID" "$QCOW" "$STORAGE"
disk_volume="$(qm config "$VMID" | awk '$1 == "unused0:" {print $2; exit}')"
[ -n "$disk_volume" ] || die "Disk import did not create an unused0 volume; VM $VMID needs manual cleanup"

qm set "$VMID" --scsi0 "${disk_volume},cache=none,discard=${DISCARD},iothread=${IOTHREAD},ssd=${SSD}"
target_bytes=$((DISK_SIZE * 1024 * 1024 * 1024))
if [ "$target_bytes" -gt "$virtual_bytes" ]; then
  qm resize "$VMID" scsi0 "${DISK_SIZE}G"
fi

if [ "$START_AFTER" = yes ]; then
  qm start "$VMID"
fi

echo
if [ "$START_AFTER" = yes ]; then
  echo "VM $VMID started successfully."
else
  echo "VM $VMID created successfully but was not started."
fi
echo "Open its console with: qm terminal $VMID"
echo "Login user: nithin (password is in the release credentials file; SSH is key-only)"
if [ "$IMAGE" = kairos ]; then
  echo "Kairos note: Firecracker requires /dev/kvm. Enable nested virtualization if Proxmox itself is virtualized."
fi
