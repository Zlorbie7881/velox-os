#!/usr/bin/env bash
# =============================================================================
# VeloxOS Stage 02: Native Performance Core, Containers, Gaming & Firmware
# =============================================================================
set -euo pipefail

if command -v dnf5 >/dev/null 2>&1; then
    DNF="dnf5"
else
    DNF="dnf"
fi

echo "[02-packages] Installing VeloxOS core packages..."

# NOTE: mesa-va-drivers is intentionally omitted to avoid conflicting with
# kinoite-main's preinstalled mesa-va-drivers-freeworld package.
"${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable \
    flatpak \
    podman \
    distrobox \
    just \
    fuse-overlayfs \
    gamemode \
    gamescope \
    mangohud \
    vulkan-tools \
    mesa-vulkan-drivers \
    steam-devices \
    btrfs-progs \
    snapper \
    zram-generator \
    compsize \
    pipewire \
    wireplumber \
    fwupd \
    pciutils \
    usbutils \
    lm_sensors \
    linux-firmware \
    iwlwifi-dvm-firmware \
    iwlwifi-mvm-firmware \
    atheros-firmware \
    realtek-firmware \
    git \
    btop \
    fastfetch \
    ripgrep \
    fd-find \
    tmux \
    zsh \
    curl \
    jq \
    python3-dbus \
    python3-gobject \
    libnotify

# Install tuned-ppd only if neither tuned-ppd nor power-profiles-daemon is present
if ! rpm -q tuned-ppd >/dev/null 2>&1 && ! rpm -q power-profiles-daemon >/dev/null 2>&1; then
    echo "[02-packages] Installing tuned + tuned-ppd..."
    "${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable tuned tuned-ppd
fi

# Install Wine in its own transaction so multilib conflicts never abort the core build
echo "[02-packages] Installing Wine / Winetricks..."
"${DNF}" -y install --setopt=install_weak_deps=False wine winetricks || \
    "${DNF}" -y install --setopt=install_weak_deps=False --skip-unavailable wine-core winetricks || \
    echo "[02-packages] WARN: Wine skipped due to upstream multilib conflict (use Flatpak Bottles/Proton)."

echo "[02-packages] Removing unnecessary default bloat packages (best effort)..."
BLOAT_PKGS=(
    akregator
    kmail
    korganizer
    kontact
    dragon
    kmines
    kmahjongg
    kpat
)

for pkg in "${BLOAT_PKGS[@]}"; do
    if rpm -q "${pkg}" >/dev/null 2>&1; then
        "${DNF}" -y remove "${pkg}" || true
    fi
done

echo "[02-packages] Package stage complete."
