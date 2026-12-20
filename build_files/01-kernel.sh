#!/usr/bin/env bash
# =============================================================================
# VeloxOS Stage 01: Kernel & sched_ext (scx_loader / scx-scheds)
#
# Supported KERNEL_FLAVOR values:
#   cachyos-lto : LLVM ThinLTO CachyOS kernel (x86-64-v3+, BORE, sched_ext, ntsync)
#   cachyos-lts : CachyOS LTS kernel (x86-64-v1/v2 compat, sched_ext, ntsync)
#   stock       : Upstream Fedora kernel (mainline sched_ext & ntsync)
# =============================================================================
set -euo pipefail

KERNEL_FLAVOR="${KERNEL_FLAVOR:-cachyos-lto}"
GPU_FLAVOR="${GPU_FLAVOR:-main}"

echo "[01-kernel] Configuring KERNEL_FLAVOR=${KERNEL_FLAVOR} GPU_FLAVOR=${GPU_FLAVOR}"

# Ensure dnf5 plugins / copr support exist
if command -v dnf5 >/dev/null 2>&1; then
    DNF="dnf5"
else
    DNF="dnf"
fi

# Always enable CachyOS addons COPR for scx-scheds and scx-tools (scx_loader/scxctl)
"${DNF}" -y copr enable bieszczaders/kernel-cachyos-addons

case "${KERNEL_FLAVOR}" in
    cachyos-lto)
        "${DNF}" -y copr enable bieszczaders/kernel-cachyos-lto

        # Remove stock kernel packages cleanly so only one kernel remains in /usr/lib/modules
        "${DNF}" -y remove --setopt=protected_packages= \
            kernel kernel-core kernel-modules kernel-modules-core kernel-modules-extra || true

        PKGS=(kernel-cachyos-lto kernel-cachyos-lto-modules)
        if [ "${GPU_FLAVOR}" = "nvidia-open" ]; then
            PKGS+=(kernel-cachyos-lto-devel-matched)
        fi

        "${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable \
            "${PKGS[@]}" || "${DNF}" -y install --setopt=install_weak_deps=False \
            kernel-cachyos-lto $([ "${GPU_FLAVOR}" = "nvidia-open" ] && echo "kernel-cachyos-lto-devel-matched")
        ;;

    cachyos-lts)
        "${DNF}" -y copr enable bieszczaders/kernel-cachyos-lts

        "${DNF}" -y remove --setopt=protected_packages= \
            kernel kernel-core kernel-modules kernel-modules-core kernel-modules-extra || true

        PKGS=(kernel-cachyos-lts)
        if [ "${GPU_FLAVOR}" = "nvidia-open" ]; then
            PKGS+=(kernel-cachyos-lts-devel-matched)
        fi

        "${DNF}" -y install --setopt=install_weak_deps=False "${PKGS[@]}"
        ;;

    stock)
        echo "[01-kernel] Keeping upstream Fedora kernel."
        ;;

    *)
        echo "[01-kernel] ERROR: Unsupported KERNEL_FLAVOR='${KERNEL_FLAVOR}'" >&2
        exit 1
        ;;
esac

# Install sched_ext BPF schedulers and scx_loader/scxctl daemon
"${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable \
    scx-scheds scx-tools scx-scheds-git

# Allow BPF/kernel module loading under SELinux if policy tools are present
if command -v setsebool >/dev/null 2>&1; then
    setsebool -P domain_kernel_load_modules on || true
fi

echo "[01-kernel] Installed kernel directories in /usr/lib/modules:"
ls -1 /usr/lib/modules
