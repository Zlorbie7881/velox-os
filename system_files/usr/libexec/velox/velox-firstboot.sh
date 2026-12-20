#!/usr/bin/env bash
# =============================================================================
# VeloxOS First-Boot Setup (idempotent)
# Registers Flathub, configures Btrfs zstd compression & Snapper for /home
# =============================================================================
set -euo pipefail

STAMP="/var/lib/velox/firstboot.done"
mkdir -p /var/lib/velox

# 1. Register Flathub system remote (always safe / idempotent)
if command -v flatpak >/dev/null 2>&1; then
    flatpak remote-add --if-not-exists --system flathub \
        https://dl.flathub.org/repo/flathub.flatpakrepo || true
fi

# 2. Apply Btrfs zstd compression property on /var/home if on Btrfs
if [ -d /var/home ] && command -v stat >/dev/null 2>&1 && command -v btrfs >/dev/null 2>&1; then
    FSTYPE="$(stat -f -c %T /var/home 2>/dev/null || echo unknown)"
    if [ "${FSTYPE}" = "btrfs" ]; then
        btrfs property set /var/home compression zstd 2>/dev/null || true
    fi
fi

# 3. Initialize Snapper config for /home if on Btrfs and not yet configured
if command -v snapper >/dev/null 2>&1 && [ -d /home ]; then
    HOME_FS="$(stat -f -c %T /home 2>/dev/null || echo unknown)"
    if [ "${HOME_FS}" = "btrfs" ] && [ ! -f /etc/snapper/configs/home ]; then
        snapper -c home create-config /home 2>/dev/null || true
    fi
fi

date -u +"%Y-%m-%dT%H:%M:%SZ" > "${STAMP}"
echo "[velox-firstboot] First-boot configuration complete."
