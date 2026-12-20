#!/usr/bin/env bash
# =============================================================================
# VeloxOS: Build tiered x86-64-v3 LTO/PGO libraries for glibc-hwcaps
#
# Libraries built into $OUT_DIR (/usr/lib64/glibc-hwcaps/x86-64-v3):
#   1. libzstd   (2-pass PGO + LTO)
#   2. zlib-ng   (zlib-compat mode + LTO)
#   3. mimalloc  (LTO, available for per-app preload via velox-run --fast-alloc)
#
# On x86-64-v3+ CPUs, glibc ld.so loads libzstd.so.1 and libz.so.1 automatically.
# Older CPUs safely ignore this directory and fall back to baseline libraries.
# =============================================================================
set -euo pipefail

OUT_DIR="${1:-/out/usr/lib64/glibc-hwcaps/x86-64-v3}"
WORK_DIR="/tmp/hwcaps-src"
JOBS="$(nproc)"

ZSTD_VER="1.5.7"
ZLIB_NG_VER="2.2.4"
MIMALLOC_VER="2.1.7"

BASE_FLAGS="-march=x86-64-v3 -mtune=generic -O3 -fno-plt -fPIC"
LTO_FLAGS="-flto=auto"

mkdir -p "${OUT_DIR}" "${WORK_DIR}"
cd "${WORK_DIR}"

echo "[hwcaps] Building into ${OUT_DIR} with ${JOBS} jobs"

# -----------------------------------------------------------------------------
# 1. libzstd — true 2-pass PGO + LTO
# -----------------------------------------------------------------------------
echo "[hwcaps] [1/3] Fetching zstd v${ZSTD_VER}..."
curl -fsSL "https://github.com/facebook/zstd/releases/download/v${ZSTD_VER}/zstd-${ZSTD_VER}.tar.gz" \
    -o zstd.tar.gz
tar -xf zstd.tar.gz
cd "${WORK_DIR}/zstd-${ZSTD_VER}"

PGO_DIR="${WORK_DIR}/zstd-pgo-data"
CORPUS_DIR="${WORK_DIR}/pgo-corpus"
mkdir -p "${PGO_DIR}" "${CORPUS_DIR}"

# Build representative training corpus (ELF binaries, C source, text, JSON-like)
cp /usr/bin/bash "${CORPUS_DIR}/" 2>/dev/null || true
cp /usr/bin/python3 "${CORPUS_DIR}/" 2>/dev/null || true
cp lib/compress/zstd_compress.c "${CORPUS_DIR}/"
cp lib/decompress/zstd_decompress.c "${CORPUS_DIR}/"
cp README.md "${CORPUS_DIR}/"

echo "[hwcaps] [1/3] zstd Pass 1: Instrumented build (-fprofile-generate)..."
make -j"${JOBS}" -C programs zstd \
    MOREFLAGS="${BASE_FLAGS} -fprofile-generate=${PGO_DIR}"

echo "[hwcaps] [1/3] zstd Training run across compression levels 1, 3, 9..."
ZSTD_BIN="${WORK_DIR}/zstd-${ZSTD_VER}/programs/zstd"
for f in "${CORPUS_DIR}"/*; do
    [ -f "$f" ] || continue
    for lvl in 1 3 9; do
        "${ZSTD_BIN}" -q -f -"${lvl}" "$f" -o "${WORK_DIR}/train.zst"
        "${ZSTD_BIN}" -q -f -d "${WORK_DIR}/train.zst" -o "${WORK_DIR}/train.out"
    done
done
rm -f "${WORK_DIR}/train.zst" "${WORK_DIR}/train.out"

echo "[hwcaps] [1/3] zstd Pass 2: Optimized libzstd (-fprofile-use + LTO)..."
make -C lib clean
make -j"${JOBS}" -C lib libzstd.so \
    MOREFLAGS="${BASE_FLAGS} ${LTO_FLAGS} -fprofile-use=${PGO_DIR} -fprofile-correction -Wno-error=coverage-mismatch -Wno-error=missing-profile" \
    LDFLAGS="-shared ${LTO_FLAGS}"

cp -a lib/libzstd.so.* "${OUT_DIR}/"
ln -sf "$(basename "$(ls -1 lib/libzstd.so.*.*.* | head -n1)")" "${OUT_DIR}/libzstd.so.1"

# -----------------------------------------------------------------------------
# 2. zlib-ng (zlib-compat mode) + LTO
# -----------------------------------------------------------------------------
echo "[hwcaps] [2/3] Fetching zlib-ng ${ZLIB_NG_VER}..."
cd "${WORK_DIR}"
curl -fsSL "https://github.com/zlib-ng/zlib-ng/archive/refs/tags/${ZLIB_NG_VER}.tar.gz" \
    -o zlib-ng.tar.gz
tar -xf zlib-ng.tar.gz

echo "[hwcaps] [2/3] Building zlib-ng (ZLIB_COMPAT=ON, x86-64-v3 + LTO)..."
cmake -S "zlib-ng-${ZLIB_NG_VER}" -B build-zlib-ng -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBDIR=lib64 \
    -DZLIB_COMPAT=ON \
    -DZLIB_ENABLE_TESTS=OFF \
    -DWITH_OPTIM=ON \
    -DCMAKE_C_FLAGS="${BASE_FLAGS} ${LTO_FLAGS}" \
    -DCMAKE_SHARED_LINKER_FLAGS="${LTO_FLAGS}"
cmake --build build-zlib-ng -j"${JOBS}"

cp -a build-zlib-ng/libz.so.* "${OUT_DIR}/"
if [ -e build-zlib-ng/libz.so.1 ]; then
    ln -sf "$(readlink -f build-zlib-ng/libz.so.1 | xargs basename)" "${OUT_DIR}/libz.so.1"
fi

# -----------------------------------------------------------------------------
# 3. mimalloc + LTO (for opt-in LD_PRELOAD acceleration via velox-run)
# -----------------------------------------------------------------------------
echo "[hwcaps] [3/3] Fetching mimalloc v${MIMALLOC_VER}..."
cd "${WORK_DIR}"
curl -fsSL "https://github.com/microsoft/mimalloc/archive/refs/tags/v${MIMALLOC_VER}.tar.gz" \
    -o mimalloc.tar.gz
tar -xf mimalloc.tar.gz

echo "[hwcaps] [3/3] Building mimalloc (x86-64-v3 + LTO)..."
cmake -S "mimalloc-${MIMALLOC_VER}" -B build-mimalloc -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DMI_BUILD_STATIC=OFF \
    -DMI_BUILD_OBJECT=OFF \
    -DMI_BUILD_TESTS=OFF \
    -DMI_OVERRIDE=ON \
    -DCMAKE_C_FLAGS="${BASE_FLAGS} ${LTO_FLAGS}" \
    -DCMAKE_CXX_FLAGS="${BASE_FLAGS} ${LTO_FLAGS}" \
    -DCMAKE_SHARED_LINKER_FLAGS="${LTO_FLAGS}"
cmake --build build-mimalloc -j"${JOBS}"

cp -a build-mimalloc/libmimalloc.so* "${OUT_DIR}/"

# Strip debug symbols to keep image lean
strip --strip-unneeded "${OUT_DIR}"/*.so* 2>/dev/null || true

# Clean build scratch
rm -rf "${WORK_DIR}"

echo "[hwcaps] Completed glibc-hwcaps/x86-64-v3 build:"
ls -lh "${OUT_DIR}"
