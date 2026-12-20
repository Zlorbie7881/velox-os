# =============================================================================
# VeloxOS Multi-Stage bootc Containerfile
#
# Variants built from this single Containerfile:
#   latest      : KERNEL_FLAVOR=cachyos-lto GPU_FLAVOR=main        (x86-64-v3+)
#   nvidia-open : KERNEL_FLAVOR=cachyos-lto GPU_FLAVOR=nvidia-open (Turing+)
#   compat      : KERNEL_FLAVOR=cachyos-lts GPU_FLAVOR=main        (x86-64-v1/v2)
# =============================================================================

ARG BASE_IMAGE=ghcr.io/ublue-os/kinoite-main:latest
ARG KERNEL_FLAVOR=cachyos-lto
ARG GPU_FLAVOR=main
ARG BUILD_HWCAPS=true
ARG OS_VERSION=2026.1
ARG IMAGE_VARIANT=latest

# -----------------------------------------------------------------------------
# Stage 1: Build tiered x86-64-v3 LTO/PGO hot-path libraries for glibc-hwcaps
# -----------------------------------------------------------------------------
FROM registry.fedoraproject.org/fedora:latest AS hwcaps-builder

ARG BUILD_HWCAPS=true
COPY build_files/build-hwcaps.sh /tmp/build-hwcaps.sh

RUN mkdir -p /out/usr/lib64/glibc-hwcaps/x86-64-v3 && \
    if [ "${BUILD_HWCAPS}" = "true" ]; then \
        dnf install -y --setopt=install_weak_deps=False \
            gcc gcc-c++ clang lld cmake ninja-build make git curl tar xz \
            binutils python3 && \
        chmod +x /tmp/build-hwcaps.sh && \
        /tmp/build-hwcaps.sh /out/usr/lib64/glibc-hwcaps/x86-64-v3 && \
        dnf clean all; \
    else \
        echo "[velox] Skipping glibc-hwcaps build (BUILD_HWCAPS=${BUILD_HWCAPS})"; \
    fi

# -----------------------------------------------------------------------------
# Stage 2: Build context bundle (bind-mounted during final OS stage)
# -----------------------------------------------------------------------------
FROM scratch AS ctx
COPY build_files /build_files/
COPY system_files /system_files/

# -----------------------------------------------------------------------------
# Stage 3: Final Bootable VeloxOS Image (bootc / OSTree)
# -----------------------------------------------------------------------------
FROM ${BASE_IMAGE}

ARG KERNEL_FLAVOR=cachyos-lto
ARG GPU_FLAVOR=main
ARG OS_VERSION=2026.1
ARG IMAGE_VARIANT=latest

LABEL containers.bootc="1" \
      org.opencontainers.image.title="VeloxOS (${IMAGE_VARIANT})" \
      org.opencontainers.image.description="Hybrid rolling-atomic, hyper-optimized Linux OS with CachyOS LTO kernel, sched_ext, /dev/ntsync, glibc-hwcaps x86-64-v3, and KDE Plasma Wayland." \
      org.opencontainers.image.version="${OS_VERSION}" \
      org.opencontainers.image.licenses="Apache-2.0"

# Install glibc-hwcaps/x86-64-v3 LTO/PGO libraries
COPY --from=hwcaps-builder /out/usr/lib64/glibc-hwcaps/x86-64-v3/ /usr/lib64/glibc-hwcaps/x86-64-v3/

# Apply declarative VeloxOS rootfs overlay
COPY system_files/ /

# Execute modular OS assembly scripts
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    --mount=type=tmpfs,dst=/tmp \
    set -euo pipefail && \
    export KERNEL_FLAVOR="${KERNEL_FLAVOR}" \
           GPU_FLAVOR="${GPU_FLAVOR}" \
           OS_VERSION="${OS_VERSION}" \
           IMAGE_VARIANT="${IMAGE_VARIANT}" && \
    chmod +x /ctx/build_files/*.sh 2>/dev/null || true && \
    bash /ctx/build_files/01-kernel.sh && \
    bash /ctx/build_files/02-packages.sh && \
    bash /ctx/build_files/03-gpu.sh && \
    bash /ctx/build_files/04-desktop-and-tuning.sh && \
    bash /ctx/build_files/05-cleanup-and-initramfs.sh

# Validate final bootc container layout before publishing
RUN bootc container lint
