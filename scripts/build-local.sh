#!/usr/bin/env bash
# =============================================================================
# VeloxOS Local Build Script (Linux or WSL2 with rootful Podman)
#
# Usage:
#   ./scripts/build-local.sh [latest|nvidia-open|compat] [--image-only|--vm]
# =============================================================================
set -euo pipefail

VARIANT="${1:-latest}"
MODE="${2:-iso}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

case "${VARIANT}" in
    latest)
        KERNEL_FLAVOR="cachyos-lto"
        GPU_FLAVOR="main"
        ;;
    nvidia-open)
        KERNEL_FLAVOR="cachyos-lto"
        GPU_FLAVOR="nvidia-open"
        ;;
    compat)
        KERNEL_FLAVOR="cachyos-lts"
        GPU_FLAVOR="main"
        ;;
    *)
        echo "ERROR: Invalid variant '${VARIANT}'. Choose: latest | nvidia-open | compat" >&2
        exit 1
        ;;
esac

if ! command -v podman >/dev/null 2>&1; then
    echo "ERROR: podman is required. Install podman (e.g. sudo dnf install podman / sudo apt install podman)." >&2
    exit 1
fi

IMAGE_TAG="localhost/velox-os:${VARIANT}"

echo "[build-local] Building ${IMAGE_TAG} (KERNEL_FLAVOR=${KERNEL_FLAVOR}, GPU_FLAVOR=${GPU_FLAVOR})..."
sudo podman build \
    --format oci \
    --file Containerfile \
    --build-arg KERNEL_FLAVOR="${KERNEL_FLAVOR}" \
    --build-arg GPU_FLAVOR="${GPU_FLAVOR}" \
    --build-arg IMAGE_VARIANT="${VARIANT}" \
    --tag "${IMAGE_TAG}" \
    .

if [ "${MODE}" = "--image-only" ]; then
    echo "[build-local] Image build complete: ${IMAGE_TAG}"
    exit 0
fi

mkdir -p output
echo "[build-local] Generating universal Anaconda Btrfs ISO..."
sudo podman run \
    --rm \
    -it \
    --privileged \
    --pull=newer \
    --security-opt label=type:unconfined_t \
    -v "${REPO_ROOT}/iso/config.toml:/config.toml:ro" \
    -v "${REPO_ROOT}/output:/output" \
    -v /var/lib/containers/storage:/var/lib/containers/storage \
    quay.io/centos-bootc/bootc-image-builder:latest \
    --type anaconda-iso \
    --rootfs btrfs \
    "${IMAGE_TAG}"

sudo chown -R "$(id -u):$(id -g)" output
ISO_PATH="output/VeloxOS-${VARIANT}.iso"
mv -f output/bootiso/install.iso "${ISO_PATH}"
(cd output && sha256sum "VeloxOS-${VARIANT}.iso" > "VeloxOS-${VARIANT}.iso.sha256")
echo "[build-local] ISO ready: ${ISO_PATH}"

if [ "${MODE}" = "--vm" ]; then
    if ! command -v qemu-system-x86_64 >/dev/null 2>&1; then
        echo "ERROR: qemu-system-x86_64 not installed; skipping VM launch." >&2
        exit 1
    fi
    DISK="output/velox-test-${VARIANT}.qcow2"
    [ -f "${DISK}" ] || qemu-img create -f qcow2 "${DISK}" 32G
    OVMF="/usr/share/OVMF/OVMF_CODE.fd"
    echo "[build-local] Launching QEMU UEFI VM..."
    qemu-system-x86_64 \
        -enable-kvm -cpu host -smp 4 -m 8192 \
        -drive if=pflash,format=raw,readonly=on,file="${OVMF}" \
        -drive file="${DISK}",if=virtio \
        -cdrom "${ISO_PATH}" \
        -boot d -vga virtio -display default
fi
