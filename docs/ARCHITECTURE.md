# VeloxOS Architecture

VeloxOS is a **hybrid rolling-atomic Linux distribution** designed for peak desktop responsiveness, low gaming latency, fast boot times, and broad PC hardware compatibility (Intel, AMD, and NVIDIA; desktops and laptops).

---

## 1. Design Decisions

| Pillar | Choice | Rationale |
|---|---|---|
| Base Model | Hybrid rolling-atomic (`bootc` + OCI) | Combines bleeding-edge kernel/drivers (weekly CI rebuilds of `ublue-os/kinoite-main`) with atomic updates, image signing, and instant rollback. |
| Desktop | KDE Plasma (Wayland-only) | Best-in-class VRR, HDR, tearing protocol, low-latency KWin compositing, and modern polish without bloat. |
| Tuning | Adaptive (`velox-adaptive`) | Automatically switches `sched_ext` eBPF scheduler and power profile between Gaming, Workstation, Desktop, and Battery Saver. |
| Apps | Hybrid ecosystem | Lean immutable host + Flathub Flatpaks + Distrobox/Podman dev containers + Wine/Proton + `/dev/ntsync`. |

---

## 2. Layered System Architecture

```
┌────────────────────────────────────────────────────────────────┐
│  User Apps: Flatpak (Flathub) | Distrobox/Podman | Wine/Proton │
├────────────────────────────────────────────────────────────────┤
│  Desktop Layer: KDE Plasma Wayland + KWin VRR/Tearing + PipeWire│
├────────────────────────────────────────────────────────────────┤
│  Adaptive Control Plane: velox-adaptive + veloxctl + scx_loader│
├────────────────────────────────────────────────────────────────┤
│  Userspace Accel: glibc-hwcaps/x86-64-v3 (PGO zstd, zlib-ng,   │
│                   mimalloc) — auto-selected by ld.so           │
├────────────────────────────────────────────────────────────────┤
│  Kernel & I/O: CachyOS ThinLTO (or LTS compat), sched_ext,     │
│                /dev/ntsync, Btrfs zstd:1, ZRAM zstd, CAKE/BBR  │
├────────────────────────────────────────────────────────────────┤
│  Delivery: Signed OCI Image via bootc (atomic switch/rollback) │
└────────────────────────────────────────────────────────────────┘
```

---

## 3. Image Variants Matrix

All three variants are produced from the single multi-stage [`Containerfile`](../Containerfile):

| Variant Tag | `KERNEL_FLAVOR` | `GPU_FLAVOR` | Target Hardware |
|---|---|---|---|
| `latest` | `cachyos-lto` | `main` | Modern x86-64-v3+ CPUs (Intel Haswell+ / AMD Excavator+), AMD/Intel/Mesa NVK GPUs |
| `nvidia-open` | `cachyos` | `nvidia-open` | Modern x86-64-v3+ CPUs + NVIDIA Turing+ (RTX 20/30/40/50 & GTX 16) with GCC CachyOS kernel + prebuilt open kmods |
| `compat` | `cachyos-lts` | `main` | Older x86-64-v1/v2 CPUs (pre-2013) or hardware preferring LTS stability |

All images carry the same `glibc-hwcaps/x86-64-v3` directory — older CPUs never hit `SIGILL` because `ld.so` only searches `glibc-hwcaps/x86-64-v3` when the CPU advertises AVX2/BMI1/BMI2/FMA/F16C/LZCNT/MOVBE.

---

## 4. Kernel, `sched_ext`, and `/dev/ntsync`

- **Primary Kernel (`cachyos-lto`)**: Built via LLVM/Clang with ThinLTO, BORE scheduler fallback, mainline `sched_ext` eBPF framework, `/dev/ntsync` driver, and responsive desktop/Btrfs/ZSTD patches (from COPR `bieszczaders/kernel-cachyos-lto`).
- **Kernel Arguments** (`usr/lib/bootc/kargs.d/10-velox-core.toml`):
  - `preempt=full` for low scheduling latency
  - `nowatchdog` to eliminate watchdog interrupt jitter and speed up shutdown
  - `amd_pstate=active` / `intel_pstate=active` for autonomous hardware EPP frequency scaling
  - `zswap.enabled=0` so compressed memory is exclusively managed by ZRAM (`zstd`) without double-compression overhead
  - `mitigations=auto` preserves security defaults while keeping modern CPUs fast
- **`/dev/ntsync`**: Loaded at boot via `modules-load.d/ntsync.conf` and exposed to logged-in desktop users via `udev` `TAG+="uaccess"` (`MODE="0660"`). `PROTON_USE_NTSYNC=1` is exported globally in `/etc/profile.d/80-velox-defaults.sh`.
- **Network & VM Sysctl**: `CAKE` + `BBR` for bufferbloat-free throughput; `vm.swappiness=180` + `vm.page-cluster=0` tuned for zero-seek ZRAM; `vm.max_map_count=2147483642` for modern games and Wine/Proton.

---

## 5. Tiered CPU Optimizations (`glibc-hwcaps/x86-64-v3`)

During Stage 1 (`hwcaps-builder`) of `Containerfile`, `build_files/build-hwcaps.sh` compiles three hot-path libraries with `-march=x86-64-v3 -O3 -flto=auto -fno-plt`:

1. **`libzstd`** — True 2-pass **PGO + LTO**:
   - Pass 1 instruments `libzstd` with `-fprofile-generate`.
   - Training compresses and decompresses a diverse corpus (binary ELF files, source code, JSON/text) across levels 1, 3, and 9.
   - Pass 2 recompiles with `-fprofile-use -flto=auto`.
2. **`zlib-ng`** — Compiled in `zlib`-compatible mode (`-DZLIB_COMPAT=ON`) with AVX2/BMI2 vectorization and LTO.
3. **`mimalloc`** — High-throughput allocator with LTO, optionally preloaded per-application via `velox-run --fast-alloc`.

All resulting shared objects and versioned SONAME symlinks are placed in `/usr/lib64/glibc-hwcaps/x86-64-v3/`. On any x86-64-v3+ CPU, `ld.so` resolves `libzstd.so.1` and `libz.so.1` automatically without replacing system RPM files.

---

## 6. Adaptive Performance Engine (`velox-adaptive`)

`usr/libexec/velox/velox-adaptive.py` is a lightweight, stdlib-only Python 3 daemon managed by `velox-adaptive.service`.

### State Machine

| Profile | Trigger Condition | `sched_ext` Scheduler | Power Profile |
|---|---|---|---|
| `gaming` | Active game/launcher process (`gamescope`, `wine*`, `steam_app_*`, `mangohud`, etc.) or `gamemoded` active | `scx_lavd` | `performance` |
| `workstation` | Heavy compile/render/container processes (`clang`, `gcc`, `rustc`, `cargo`, `ninja`, `blender`, `ffmpeg`, `podman build`) + high load average | `scx_rusty` | `balanced` (or `performance` on AC) |
| `powersave` | Running on battery (`AC` offline) and no gaming workload | `scx_bpfland` | `power-saver` |
| `desktop` | Default interactive mode | `scx_bpfland` | `balanced` |

### Anti-Thrashing & Control
- **Hysteresis / Cooldown**: Requires consecutive matching polls before entering or exiting transient modes (`gaming`, `workstation`), preventing scheduler flip-flopping.
- **Manual Override**: `veloxctl profile <gaming|workstation|desktop|powersave>` writes `/run/velox/profile-override`. Setting `auto` clears it.
- **Transport Resilience**: Talks to `scx_loader` via `scxctl`, falling back to `gdbus` / `dbus-send` against `org.scx.Loader`.

---

## 7. Hardware Auto-Detection & First Boot

- **`velox-hw-detect.service`** (every boot, oneshot):
  - Detects CPU microarch tier (`x86-64-v1/v2/v3/v4`).
  - Enumerates PCI GPUs (AMD, Intel, NVIDIA) and detects hybrid laptop configurations.
  - Detects laptop vs. desktop chassis, Wi-Fi, and Bluetooth.
  - Writes `/run/velox/hw-profile.env` and logs a structured summary to `journald`.
  - If an NVIDIA Turing+ GPU is detected on the non-NVIDIA image, logs a hint and drops a user notification marker recommending `veloxctl enable-nvidia`.
- **`velox-firstboot.service`** (idempotent):
  - Registers the Flathub remote.
  - Initializes a Snapper Btrfs config for `/home` when mounted on Btrfs.
  - Applies `btrfs property set /var/home compression zstd` when supported.

---

## 8. Filesystem & Rollback Strategy

- **ISO Installer (`iso/config.toml`)**:
  - Uses `bootc-image-builder --type anaconda-iso --rootfs btrfs`.
  - Only `/` and `/boot` mountpoints are specified under `[[customizations.filesystem]]` (no custom `/var` mountpoints, respecting `bootc-image-builder` Btrfs constraints).
  - Kickstart post-install tunes fstab Btrfs mount options to `compress=zstd:1,noatime,space_cache=v2,discard=async`.
- **Two Layers of Rollback**:
  1. **OS Layer**: `sudo bootc rollback` switches atomically to the previous OCI deployment on next reboot.
  2. **User Data Layer**: `veloxctl snapshot` takes an instant copy-on-write Btrfs Snapper snapshot of `/home`.

---

## 9. Reproducible CI/CD Pipeline

1. **`.github/workflows/build-os.yml`**:
   - Triggered on pushes to `main`, manual dispatch, and weekly rolling cron (`0 4 * * 0`).
   - Builds `latest`, `compat`, and `nvidia-open` matrix images from `Containerfile`.
   - Pushes to `ghcr.io/<owner>/velox-os:<variant>` and signs via keyless Sigstore `cosign`.
2. **`.github/workflows/build-iso.yml`**:
   - Triggered manually (choosing `latest`, `nvidia-open`, or `compat`) or on version tags `v*`.
   - Reclaims runner disk space before pulling the OCI image into rootful Podman storage.
   - Runs `quay.io/centos-bootc/bootc-image-builder:latest --type anaconda-iso --rootfs btrfs`.
   - Emits `VeloxOS-<variant>.iso` and `.sha256` checksum as workflow artifacts (and attaches to GitHub Releases on tag builds).
