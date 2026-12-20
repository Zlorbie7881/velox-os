#!/usr/bin/env bash
# =============================================================================
# VeloxOS Stage 03: GPU Driver Stack (Universal Mesa or NVIDIA Open)
# =============================================================================
set -euo pipefail

GPU_FLAVOR="${GPU_FLAVOR:-main}"

if command -v dnf5 >/dev/null 2>&1; then
    DNF="dnf5"
else
    DNF="dnf"
fi

echo "[03-gpu] Configuring GPU_FLAVOR=${GPU_FLAVOR}"

case "${GPU_FLAVOR}" in
    main)
        # Universal AMD (RADV), Intel (ANV), and NVIDIA open-source Mesa (NVK/nouveau)
        "${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable \
            mesa-vulkan-drivers \
            mesa-dri-drivers \
            mesa-va-drivers \
            intel-media-driver \
            libva-intel-driver \
            libva-utils \
            vulkan-loader
        echo "[03-gpu] Universal Mesa stack ready (AMD/Intel/NVK)."
        ;;

    nvidia-open)
        FEDORA_VER="$(rpm -E %fedora)"
        if ! rpm -q rpmfusion-nonfree-release >/dev/null 2>&1; then
            "${DNF}" -y install \
                "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${FEDORA_VER}.noarch.rpm" \
                "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${FEDORA_VER}.noarch.rpm" || true
        fi

        # Enable NVIDIA open kernel module userspace & akmod
        # (CachyOS matched kernel headers are installed in 01-kernel.sh)
        NVIDIA_PKGS=(
            akmod-nvidia-open
            xorg-x11-drv-nvidia
            xorg-x11-drv-nvidia-cuda-libs
            xorg-x11-drv-nvidia-power
            nvidia-vaapi-driver
            nvidia-container-toolkit
        )
        if [ "${KERNEL_FLAVOR:-cachyos-lto}" = "stock" ]; then
            NVIDIA_PKGS+=(kernel-devel-matched)
        fi
        "${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable \
            "${NVIDIA_PKGS[@]}"

        # Build the open kernel module against the single installed kernel
        KVER="$(ls -1 /usr/lib/modules | sort -V | tail -n1)"
        echo "[03-gpu] Building NVIDIA open kernel module for KVER=${KVER}..."
        if command -v akmods >/dev/null 2>&1; then
            akmods --force --kernels "${KVER}" || true
        fi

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
        echo "[03-gpu] NVIDIA open driver stack configured."
        ;;

    *)
        echo "[03-gpu] ERROR: Unsupported GPU_FLAVOR='${GPU_FLAVOR}'" >&2
        exit 1
        ;;
esac
