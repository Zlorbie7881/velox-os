#!/usr/bin/env bash
# =============================================================================
# VeloxOS: Build tiered x86-64-v3 LTO/PGO libraries for glibc-hwcaps
#
# Libraries built into $OUT_DIR (/usr/lib64/glibc-hwcaps/x86-64-v3):
#   1. libzstd   (2-pass PGO + LTO via CMake/Ninja)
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

ZSTD_VER="1.6.0"
ZLIB_NG_VER="2.2.4"
MIMALLOC_VER="2.1.7"

BASE_FLAGS="-march=x86-64-v3 -mtune=generic -O3 -fno-plt -fPIC"
LTO_FLAGS="-flto=auto"

mkdir -p "${OUT_DIR}" "${WORK_DIR}"
cd "${WORK_DIR}"

echo "[hwcaps] Building into ${OUT_DIR} with ${JOBS} jobs"

# -----------------------------------------------------------------------------
# 1. libzstd — true 2-pass PGO + LTO (single CMake/Ninja build directory)
# -----------------------------------------------------------------------------
echo "[hwcaps] [1/3] Fetching zstd v${ZSTD_VER}..."
curl -fsSL "https://github.com/facebook/zstd/releases/download/v${ZSTD_VER}/zstd-${ZSTD_VER}.tar.gz" \
    -o zstd.tar.gz
tar -xf zstd.tar.gz

ZSTD_SRC="${WORK_DIR}/zstd-${ZSTD_VER}"
ZSTD_BUILD="${ZSTD_SRC}/build-zstd"
PGO_DIR="${WORK_DIR}/zstd-pgo-data"
CORPUS_DIR="${WORK_DIR}/pgo-corpus"
mkdir -p "${PGO_DIR}" "${CORPUS_DIR}"

# Build representative training corpus (ELF binaries, C source, text)
cp /usr/bin/bash "${CORPUS_DIR}/" 2>/dev/null || true
cp /usr/bin/python3 "${CORPUS_DIR}/" 2>/dev/null || true
cp "${ZSTD_SRC}/lib/compress/zstd_compress.c" "${CORPUS_DIR}/"
cp "${ZSTD_SRC}/lib/decompress/zstd_decompress.c" "${CORPUS_DIR}/"
cp "${ZSTD_SRC}/README.md" "${CORPUS_DIR}/"

echo "[hwcaps] [1/3] zstd Pass 1: Instrumented build (-fprofile-generate)..."
cmake -S "${ZSTD_SRC}/build/cmake" -B "${ZSTD_BUILD}" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DZSTD_BUILD_SHARED=ON \
    -DZSTD_BUILD_STATIC=OFF \
    -DZSTD_BUILD_PROGRAMS=ON \
    -DZSTD_PROGRAMS_LINK_SHARED=ON \
    -DZSTD_BUILD_TESTS=OFF \
    -DCMAKE_C_FLAGS="${BASE_FLAGS} -fprofile-generate=${PGO_DIR}" \
    -DCMAKE_SHARED_LINKER_FLAGS="-fprofile-generate=${PGO_DIR}" \
    -DCMAKE_EXE_LINKER_FLAGS="-fprofile-generate=${PGO_DIR}"
cmake --build "${ZSTD_BUILD}" -j"${JOBS}"

echo "[hwcaps] [1/3] zstd Training run across compression levels 1, 3, 9..."
ZSTD_BIN="${ZSTD_BUILD}/programs/zstd"
ZSTD_LIB_DIR="${ZSTD_BUILD}/lib"
for f in "${CORPUS_DIR}"/*; do
    [ -f "$f" ] || continue
    for lvl in 1 3 9; do
        LD_LIBRARY_PATH="${ZSTD_LIB_DIR}" "${ZSTD_BIN}" -q -f -"${lvl}" "$f" -o "${WORK_DIR}/train.zst"
        LD_LIBRARY_PATH="${ZSTD_LIB_DIR}" "${ZSTD_BIN}" -q -f -d "${WORK_DIR}/train.zst" -o "${WORK_DIR}/train.out"
    done
done
rm -f "${WORK_DIR}/train.zst" "${WORK_DIR}/train.out"

echo "[hwcaps] [1/3] zstd Pass 2: Optimized libzstd (-fprofile-use + LTO)..."
ninja -C "${ZSTD_BUILD}" clean
cmake -S "${ZSTD_SRC}/build/cmake" -B "${ZSTD_BUILD}" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DZSTD_BUILD_SHARED=ON \
    -DZSTD_BUILD_STATIC=OFF \
    -DZSTD_BUILD_PROGRAMS=OFF \
    -DZSTD_BUILD_TESTS=OFF \
    -DCMAKE_C_FLAGS="${BASE_FLAGS} ${LTO_FLAGS} -fprofile-use=${PGO_DIR} -fprofile-correction -Wno-error" \
    -DCMAKE_SHARED_LINKER_FLAGS="${LTO_FLAGS} -fprofile-use=${PGO_DIR}"
cmake --build "${ZSTD_BUILD}" -j"${JOBS}"

cp -a "${ZSTD_BUILD}/lib"/libzstd.so.* "${OUT_DIR}/"
ZSTD_REAL="$(find "${OUT_DIR}" -maxdepth 1 -type f -name 'libzstd.so.*.*.*' | sort -V | tail -n1)"
if [ -n "${ZSTD_REAL}" ]; then
    ln -sf "$(basename "${ZSTD_REAL}")" "${OUT_DIR}/libzstd.so.1"
fi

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
ZLIB_REAL="$(find "${OUT_DIR}" -maxdepth 1 -type f -name 'libz.so.*.*.*' | sort -V | tail -n1)"
if [ -n "${ZLIB_REAL}" ]; then
    ln -sf "$(basename "${ZLIB_REAL}")" "${OUT_DIR}/libz.so.1"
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

# Verify all expected shared libraries were produced
for required in libzstd.so.1 libz.so.1; do
    if [ ! -e "${OUT_DIR}/${required}" ]; then
        echo "[hwcaps] ERROR: Missing expected library ${OUT_DIR}/${required}" >&2
        exit 1
    fi
done
if ! compgen -G "${OUT_DIR}/libmimalloc.so*" >/dev/null; then
    echo "[hwcaps] ERROR: Missing expected libmimalloc.so* in ${OUT_DIR}" >&2
    exit 1
fi

# Clean build scratch
rm -rf "${WORK_DIR}"

echo "[hwcaps] Completed glibc-hwcaps/x86-64-v3 build:"
ls -lh "${OUT_DIR}"
