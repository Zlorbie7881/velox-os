#!/usr/bin/env bash
# =============================================================================
# VeloxOS Stage 03: GPU Driver Stack (Universal Mesa or NVIDIA Open)
# =============================================================================
set -euo pipefail

GPU_FLAVOR="${GPU_FLAVOR:-main}"
KERNEL_FLAVOR="${KERNEL_FLAVOR:-cachyos-lto}"

if command -v dnf5 >/dev/null 2>&1; then
    DNF="dnf5"
else
    DNF="dnf"
fi

echo "[03-gpu] Configuring GPU_FLAVOR=${GPU_FLAVOR} KERNEL_FLAVOR=${KERNEL_FLAVOR}"

case "${GPU_FLAVOR}" in
    main)
        # Universal AMD (RADV), Intel (ANV), and NVIDIA open-source Mesa (NVK/nouveau).
        # mesa-va-drivers is omitted to preserve kinoite-main's mesa-va-drivers-freeworld.
        "${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable \
            mesa-vulkan-drivers \
            mesa-dri-drivers \
            intel-media-driver \
            libva-utils \
            vulkan-loader
        echo "[03-gpu] Universal Mesa stack ready (AMD/Intel/NVK)."
        ;;

    nvidia-open)
        FEDORA_VER="$(rpm -E %fedora)"
        if ! rpm -q rpmfusion-free-release >/dev/null 2>&1 || ! rpm -q rpmfusion-nonfree-release >/dev/null 2>&1; then
            "${DNF}" -y install \
                "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${FEDORA_VER}.noarch.rpm" \
                "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${FEDORA_VER}.noarch.rpm"
        fi

        # Force RPM Fusion akmod-nvidia to build the official NVIDIA Open kernel modules
        mkdir -p /etc/rpm
        echo "%_with_kmod_nvidia_open 1" > /etc/rpm/macros.nvidia-kmod

        NVIDIA_PKGS=(
            akmod-nvidia
            akmods
            kmodtool
            gcc
            make
            elfutils-libelf-devel
            rpm-build
            xorg-x11-drv-nvidia
            xorg-x11-drv-nvidia-cuda-libs
            xorg-x11-drv-nvidia-power
            libva-nvidia-driver
        )
        # CachyOS matched kernel headers are installed in 01-kernel.sh
        if [ "${KERNEL_FLAVOR}" = "stock" ]; then
            NVIDIA_PKGS+=(kernel-devel-matched)
        fi
        "${DNF}" -y install --setopt=install_weak_deps=False "${NVIDIA_PKGS[@]}"

        # Build the open kernel module against the single installed kernel
        KVER="$(find /usr/lib/modules -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n1 | xargs basename)"
        echo "[03-gpu] Building NVIDIA open kernel module for KVER=${KVER}..."
        akmods --force --kernels "${KVER}"

        if ! find "/usr/lib/modules/${KVER}" -name 'nvidia.ko*' | grep -q .; then
            echo "[03-gpu] ERROR: NVIDIA kernel module (nvidia.ko*) missing for KVER=${KVER}!" >&2
            cat /var/cache/akmods/nvidia/*.log 2>/dev/null || true
            exit 1
        fi

        # Clean akmods build cache for lean image & bootc container lint
        rm -rf /var/cache/akmods/*

        # Write modprobe & bootc kargs configs for clean Wayland + KMS NVIDIA boot
        mkdir -p /usr/lib/modprobe.d /usr/lib/bootc/kargs.d

        cat > /usr/lib/modprobe.d/velox-nvidia.conf <<'EOF'
# VeloxOS NVIDIA Open Kernel Module configuration
blacklist nouveau
options nouveau modeset=0
options nvidia-drm modeset=1 fbdev=1
options nvidia NVreg_PreserveVideoMemoryAllocations=1
EOF

        cat > /usr/lib/bootc/kargs.d/20-nvidia.toml <<'EOF'
kargs = [
  "rd.driver.blacklist=nouveau",
  "modprobe.blacklist=nouveau",
  "nvidia-drm.modeset=1",
  "nvidia-drm.fbdev=1",
]
EOF
        echo "[03-gpu] NVIDIA open driver stack built and verified for KVER=${KVER}."
        ;;

    *)
        echo "[03-gpu] ERROR: Unsupported GPU_FLAVOR='${GPU_FLAVOR}'" >&2
        exit 1
        ;;
esac
