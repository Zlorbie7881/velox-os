#!/usr/bin/env bash
# =============================================================================
# VeloxOS Stage 04: Branding, Permissions, and Systemd Service Tuning
# =============================================================================
set -euo pipefail

OS_VERSION="${OS_VERSION:-2026.1}"
IMAGE_VARIANT="${IMAGE_VARIANT:-latest}"
FEDORA_VER="$(rpm -E %fedora)"

echo "[04-desktop] Branding VeloxOS ${OS_VERSION} (${IMAGE_VARIANT})..."

cat > /usr/lib/os-release <<EOF
NAME="VeloxOS"
VERSION="${OS_VERSION} (${IMAGE_VARIANT})"
ID=velox
ID_LIKE=fedora
VERSION_ID=${OS_VERSION}
PLATFORM_ID="platform:f${FEDORA_VER}"
PRETTY_NAME="VeloxOS ${OS_VERSION} (${IMAGE_VARIANT})"
ANSI_COLOR="0;38;2;56;189;248"
LOGO=fedora-logo-icon
HOME_URL="https://github.com/velox-os/velox-os"
VARIANT="${IMAGE_VARIANT}"
VARIANT_ID=${IMAGE_VARIANT}
DEFAULT_HOSTNAME="velox"
EOF

# Ensure executable permissions on VeloxOS CLI tools and daemons
chmod 0755 /usr/bin/veloxctl /usr/bin/velox-run
chmod 0755 /usr/libexec/velox/velox-adaptive.py
chmod 0755 /usr/libexec/velox/velox-hw-detect.sh
chmod 0755 /usr/libexec/velox/velox-firstboot.sh

# Ensure runtime state dir is prepared cleanly via tmpfiles
mkdir -p /usr/lib/tmpfiles.d
cat > /usr/lib/tmpfiles.d/velox.conf <<'EOF'
d /run/velox 0755 root root -
EOF

# Enable core performance, adaptive scheduling, hardware detect, and update units
SERVICES=(
    scx_loader.service
    velox-adaptive.service
    velox-hw-detect.service
    velox-firstboot.service
    fstrim.timer
    bootc-fetch-apply-updates.timer
    bluetooth.service
    fwupd-refresh.timer
)

for unit in "${SERVICES[@]}"; do
    systemctl enable "${unit}" 2>/dev/null || echo "[04-desktop] WARN: could not enable ${unit}"
done

# Prefer tuned-ppd if present, otherwise fallback to power-profiles-daemon
if systemctl list-unit-files tuned-ppd.service >/dev/null 2>&1; then
    systemctl enable tuned.service tuned-ppd.service 2>/dev/null || true
elif systemctl list-unit-files power-profiles-daemon.service >/dev/null 2>&1; then
    systemctl enable power-profiles-daemon.service 2>/dev/null || true
fi

# Mask boot-slowing wait-online units for faster desktop readiness
systemctl mask NetworkManager-wait-online.service 2>/dev/null || true
systemctl mask systemd-networkd-wait-online.service 2>/dev/null || true

echo "[04-desktop] Desktop and systemd tuning complete."
