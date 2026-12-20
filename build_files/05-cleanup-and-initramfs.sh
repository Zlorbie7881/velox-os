#!/usr/bin/env bash
# =============================================================================
# VeloxOS Stage 05: Kernel Hygiene, Reproducible Initramfs & Cleanup
# =============================================================================
set -euo pipefail

echo "[05-cleanup] Verifying single kernel directory in /usr/lib/modules..."
mapfile -t KDIRS < <(find /usr/lib/modules -mindepth 1 -maxdepth 1 -type d | sort -V)

if [ "${#KDIRS[@]}" -eq 0 ]; then
    echo "[05-cleanup] ERROR: No kernel directory found under /usr/lib/modules!" >&2
    exit 1
fi

# Keep only the newest kernel directory if a stale directory remained
LATEST_KDIR="${KDIRS[-1]}"
KVER="$(basename "${LATEST_KDIR}")"

if [ "${#KDIRS[@]}" -gt 1 ]; then
    for d in "${KDIRS[@]}"; do
        if [ "${d}" != "${LATEST_KDIR}" ]; then
            echo "[05-cleanup] Removing stale kernel dir: ${d}"
            rm -rf "${d}"
        fi
    done
fi

if [ ! -f "/usr/lib/modules/${KVER}/vmlinuz" ]; then
    echo "[05-cleanup] ERROR: /usr/lib/modules/${KVER}/vmlinuz is missing!" >&2
    exit 1
fi

# Ensure /boot stays empty in the OCI image as required by bootc container lint
if [ -d /boot ]; then
    rm -rf /boot/*
fi

echo "[05-cleanup] Running depmod for ${KVER}..."
depmod -a "${KVER}"

echo "[05-cleanup] Generating universal reproducible zstd initramfs..."
dracut --no-hostonly \
    --kver "${KVER}" \
    --reproducible \
    --zstd \
    -v \
    --add ostree \
    -f "/usr/lib/modules/${KVER}/initramfs.img"

chmod 0600 "/usr/lib/modules/${KVER}/initramfs.img"

# Refresh dynamic linker cache so glibc-hwcaps/x86-64-v3 is registered
ldconfig || true

# Clean caches and transient build leftovers safely for bootc/OSTree lint
if command -v dnf5 >/dev/null 2>&1; then
    dnf5 clean all || true
elif command -v dnf >/dev/null 2>&1; then
    dnf clean all || true
fi

rm -rf /tmp/* /var/tmp/*
rm -rf /var/cache/* 2>/dev/null || true
rm -rf /var/lib/dnf/* 2>/dev/null || true
find /var/log -type f -delete 2>/dev/null || true

echo "[05-cleanup] Initramfs ready:"
ls -lh "/usr/lib/modules/${KVER}/initramfs.img"
echo "[05-cleanup] Cleanup complete."
