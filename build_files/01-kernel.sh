#!/usr/bin/env bash
# =============================================================================
# VeloxOS Stage 01: Kernel & sched_ext (scx_loader / scx-scheds)
#
# Supported KERNEL_FLAVOR values:
#   cachyos-lto : LLVM ThinLTO CachyOS kernel (x86-64-v3+, BORE, sched_ext, ntsync)
#   cachyos     : GCC CachyOS kernel (x86-64-v3+, best for NVIDIA open akmods)
#   cachyos-lts : CachyOS LTS kernel (x86-64-v1/v2 compat, sched_ext, ntsync)
#   stock       : Upstream Fedora kernel (mainline sched_ext & ntsync)
# =============================================================================
set -euo pipefail

KERNEL_FLAVOR="${KERNEL_FLAVOR:-cachyos-lto}"
GPU_FLAVOR="${GPU_FLAVOR:-main}"
FEDORA_VER="$(rpm -E %fedora)"

echo "[01-kernel] Configuring KERNEL_FLAVOR=${KERNEL_FLAVOR} GPU_FLAVOR=${GPU_FLAVOR} Fedora=${FEDORA_VER}"

if command -v dnf5 >/dev/null 2>&1; then
    DNF="dnf5"
else
    DNF="dnf"
fi

# Direct .repo download avoids requiring dnf5-plugins for 'copr enable'
enable_copr() {
    local repo="$1"
    local url="https://copr.fedorainfracloud.org/coprs/bieszczaders/${repo}/repo/fedora-${FEDORA_VER}/bieszczaders-${repo}-fedora-${FEDORA_VER}.repo"
    local dst="/etc/yum.repos.d/copr-bieszczaders-${repo}.repo"
    echo "[01-kernel] Enabling COPR bieszczaders/${repo} -> ${dst}"
    curl -fsSL "${url}" -o "${dst}"
}

remove_stock_kernel() {
    echo "[01-kernel] Removing stock kernel RPMs cleanly (nodeps)..."
    local STOCK_PKGS
    STOCK_PKGS="$(rpm -qa --qf '%{NAME}\n' 'kernel*' | grep -E '^kernel($|-core|-modules|-modules-core|-modules-extra|-uki-virt|-devel|-devel-matched)' || true)"
    if [ -n "${STOCK_PKGS}" ]; then
        echo "${STOCK_PKGS}" | xargs -r rpm --erase --nodeps
    fi
    rm -rf /usr/lib/modules/*
}

# Always enable CachyOS addons COPR for scx-scheds and scx-tools (scx_loader/scxctl)
enable_copr "kernel-cachyos-addons"

case "${KERNEL_FLAVOR}" in
    cachyos-lto)
        enable_copr "kernel-cachyos-lto"
        remove_stock_kernel

        PKGS=(kernel-cachyos-lto)
        if [ "${GPU_FLAVOR}" = "nvidia-open" ]; then
            PKGS+=(kernel-cachyos-lto-devel-matched)
        fi
        "${DNF}" -y install --setopt=install_weak_deps=False "${PKGS[@]}"
        ;;

    cachyos)
        enable_copr "kernel-cachyos"
        remove_stock_kernel

        PKGS=(kernel-cachyos)
        if [ "${GPU_FLAVOR}" = "nvidia-open" ]; then
            PKGS+=(kernel-cachyos-devel-matched)
        fi
        "${DNF}" -y install --setopt=install_weak_deps=False "${PKGS[@]}"
        ;;

    cachyos-lts)
        # Note: kernel-cachyos-lts is packaged inside bieszczaders/kernel-cachyos
        enable_copr "kernel-cachyos"
        remove_stock_kernel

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
# (Never install scx-scheds-git alongside scx-scheds — they conflict.)
"${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable \
    scx-scheds scx-tools

# Allow BPF/kernel module loading under SELinux if policy tools are present
if command -v setsebool >/dev/null 2>&1; then
    setsebool -P domain_kernel_load_modules on || true
fi

echo "[01-kernel] Installed kernel directories in /usr/lib/modules:"
ls -1 /usr/lib/modules
