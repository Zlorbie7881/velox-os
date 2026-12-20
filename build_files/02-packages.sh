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
    mesa-va-drivers \
    steam-devices \
    wine \
    winetricks \
    btrfs-progs \
    snapper \
    zram-generator \
    compsize \
    pipewire \
    wireplumber \
    tuned \
    tuned-ppd \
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
