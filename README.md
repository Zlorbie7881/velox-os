# VeloxOS

A super modern, **hybrid rolling-atomic**, hyper-optimized universal Linux distribution built on **`bootc` + Fedora/Universal Blue Kinoite + KDE Plasma (Wayland)**.

VeloxOS delivers bleeding-edge kernel and driver performance with **unbreakable atomic updates, instant rollbacks, adaptive eBPF CPU scheduling (`sched_ext`), tiered `x86-64-v3` LTO/PGO libraries, `/dev/ntsync`, and zero bloat**.

---

## Key Features

- **Hybrid Rolling-Atomic Base**: Built from `ghcr.io/ublue-os/kinoite-main:latest` as a signed OCI/`bootc` container image with weekly rolling CI rebuilds and single-command rollbacks (`sudo bootc rollback`).
- **Three Variants from One `Containerfile`**:
  - `latest`: Universal `x86-64-v3` + CachyOS LLVM ThinLTO kernel (`sched_ext` + `/dev/ntsync`) + Mesa AMD/Intel/NVK.
  - `nvidia-open`: Same CachyOS ThinLTO kernel + prebuilt NVIDIA open kernel modules (`nvidia-drm.modeset=1`, CUDA/NVENC, VA-API, container toolkit).
  - `compat`: `x86-64-v1/v2` fallback kernel (`kernel-cachyos-lts`) for pre-2013 CPUs, while still accelerating modern CPUs automatically via `glibc-hwcaps/x86-64-v3`.
- **Adaptive Performance Engine (`velox-adaptive`)**: Continuously inspects workloads, AC/battery state, and active processes to switch `sched_ext` schedulers (`scx_lavd`, `scx_bpfland`, `scx_rusty`) via `scx_loader` D-Bus + power profiles with hysteresis so it never thrashes.
- **Tiered `x86-64-v3` LTO/PGO Libraries**: Multi-stage build compiles `libzstd` (2-pass **PGO + LTO**), `zlib-ng` (zlib-compat + LTO), and `mimalloc` (LTO) into `/usr/lib64/glibc-hwcaps/x86-64-v3/` — loaded automatically by `ld.so` only on capable CPUs.
- **Modern KDE Plasma Wayland**: VRR automatic, fullscreen tearing support for competitive gaming, crisp `0.7x` animations, Breeze Dark defaults, and PipeWire low-latency audio (48 kHz / quantum 256).
- **Universal App Ecosystem**: Native performance core + Flatpak (Flathub auto-enabled) + Distrobox/Podman dev environments + Wine/Proton with `/dev/ntsync` ready out of the box.
- **Fast Btrfs + ZRAM Storage**: Transparent `zstd:1` compression, `noatime`, async discard, Snapper snapshots for `/home`, and `zstd`-compressed ZRAM swap (`swappiness=180`).

---

## Quick Start: Build a Bootable Universal ISO

### Option A: Zero-Install Cloud Build (GitHub Actions — Recommended on Windows)

1. Create an empty GitHub repository named `velox-os` (public gives free unlimited minutes + free GHCR hosting).
2. Push this workspace:
   ```powershell
   cd D:\projects\velox-os
   git add -A
   git commit -m "Initial VeloxOS build pipeline"
   git remote add origin https://github.com/<your-username>/velox-os.git
   git push -u origin main
   ```
3. In GitHub → **Actions**:
   - First run **Build VeloxOS Images** (`build-os.yml`) to build and push `latest`, `compat`, and `nvidia-open` to `ghcr.io/<your-username>/velox-os`.
   - Then run **Build Universal ISO** (`build-iso.yml`), select your variant (`latest`, `nvidia-open`, or `compat`), and download the ready-to-flash `.iso` + `.sha256` from workflow artifacts (or create a `v*` tag to attach it to a GitHub Release).

### Option B: Local Build (Linux or WSL2 with Podman)

From Windows PowerShell:
```powershell
powershell -ExecutionPolicy Bypass -File D:\projects\velox-os\scripts\build-windows.ps1 -Variant latest
```

From Linux / WSL2:
```bash
./scripts/build-local.sh latest          # Build OCI image + Anaconda Btrfs ISO
./scripts/build-local.sh nvidia-open     # Build NVIDIA Open variant ISO
./scripts/build-local.sh compat          # Build pre-2013 CPU compat ISO
./scripts/build-local.sh latest --vm     # Build and boot in QEMU UEFI
```

Flash the ISO to a USB drive using **Rufus** (DD mode), **Ventoy**, or **balenaEtcher**, boot your PC, and follow the graphical Anaconda installer.

---

## Everyday Commands

### `veloxctl`
```bash
veloxctl status                        # Show variant, kernel, sched_ext, profile, CPU tier, GPU
veloxctl profile auto                  # Re-enable adaptive auto-switching
veloxctl profile gaming                # Lock to gaming (scx_lavd + performance)
veloxctl profile workstation           # Lock to workstation/build (scx_rusty + balanced/perf)
veloxctl profile desktop               # Lock to responsive desktop (scx_bpfland + balanced)
veloxctl profile powersave             # Lock to battery saver (scx_bpfland + power-saver)
veloxctl scheduler lavd                # Directly switch sched_ext (lavd|bpfland|rusty|off)
veloxctl verify-hwcaps                 # Verify ld.so picks up glibc-hwcaps/x86-64-v3 libraries
veloxctl enable-nvidia                 # Switch from main image to nvidia-open variant
veloxctl snapshot                      # Take a Btrfs Snapper snapshot of /home
veloxctl update                        # Fetch and stage the latest atomic OS image
veloxctl rollback                      # Roll back to the previous OS deployment
```

### `velox-run`
```bash
velox-run --fast-alloc ./my-app        # Launch with libmimalloc (x86-64-v3) + ntsync + gamemode
velox-run --gamescope -- my-game       # Launch inside Gamescope micro-compositor
```

### `ujust` Recipes
Curated recipes ship in `/usr/share/velox/just/velox.just`:
- `ujust -f /usr/share/velox/just/velox.just setup-gaming`
- `ujust -f /usr/share/velox/just/velox.just setup-dev`
- `ujust -f /usr/share/velox/just/velox.just setup-creative`
- `ujust -f /usr/share/velox/just/velox.just benchmark-hwcaps`
- `ujust -f /usr/share/velox/just/velox.just create-snapshot`

---

## Repository Layout

```
velox-os/
├── Containerfile                 # Multi-stage PGO/LTO hwcaps + bootc OS build
├── Justfile                      # Local dev shortcuts (build, iso, vm, validate)
├── .github/workflows/
│   ├── build-os.yml              # Matrix OCI build (latest, compat, nvidia-open) + cosign
│   └── build-iso.yml             # Universal Anaconda Btrfs ISO builder
├── build_files/                  # Container build stages
│   ├── build-hwcaps.sh           # 2-pass PGO+LTO libzstd, LTO zlib-ng & mimalloc
│   ├── 01-kernel.sh              # CachyOS ThinLTO / LTS / stock + sched_ext
│   ├── 02-packages.sh            # Native core, containers, gaming, Btrfs, audio, firmware
│   ├── 03-gpu.sh                 # Mesa (AMD/Intel/NVK) or NVIDIA open stack
│   ├── 04-desktop-and-tuning.sh  # Branding, systemd services, boot optimization
│   └── 05-cleanup-and-initramfs.sh # Reproducible zstd dracut initramfs + cleanup
├── system_files/                 # Declarative rootfs overlay
│   ├── etc/                      # scx_loader, KDE Wayland kwinrc/kdeglobals, profile.d
│   └── usr/                      # bootc kargs, sysctl, udev, zram, PipeWire, veloxctl, daemon
├── iso/config.toml               # bootc-image-builder Anaconda Btrfs config
├── scripts/                      # Local Linux/WSL2, Windows helper & static validator
└── docs/ARCHITECTURE.md          # Full engineering architecture reference
```

---

## Validation

Run the static validator from Windows PowerShell before committing:
```powershell
powershell -ExecutionPolicy Bypass -File D:\projects\velox-os\scripts\validate-repo.ps1
```

---

## License

Apache-2.0 — see [LICENSE](LICENSE).
