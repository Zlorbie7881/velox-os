# VeloxOS curated user recipes
# Usage: ujust -f /usr/share/velox/just/velox.just <recipe>

# Install gaming ecosystem via Flathub (Steam, Heroic, Lutris, ProtonUp-Qt)
setup-gaming:
    flatpak install -y --noninteractive flathub \
        com.valvesoftware.Steam \
        com.heroicgameslauncher.hgl \
        net.lutris.Lutris \
        net.davidotek.pupgui2 \
        com.github.Matoking.protontricks
    @echo "Gaming apps installed. Launch with 'velox-run' or Steam with PROTON_USE_NTSYNC=1 (enabled globally)."

# Provision containerized dev environments via Distrobox
setup-dev:
    distrobox assemble create --file /usr/share/velox/distrobox/dev-arch.ini
    distrobox assemble create --file /usr/share/velox/distrobox/dev-ubuntu.ini
    @echo "Dev containers ready: enter with 'distrobox enter dev-arch' or 'distrobox enter dev-ubuntu'."

# Install creative tools via Flathub (Blender, GIMP, OBS Studio, Krita, Audacity)
setup-creative:
    flatpak install -y --noninteractive flathub \
        org.blender.Blender \
        org.gimp.GIMP \
        com.obsproject.Studio \
        org.kde.krita \
        org.audacityteam.Audacity

# Switch current image to prebuilt NVIDIA Open driver variant
enable-nvidia:
    veloxctl enable-nvidia

# Inspect glibc-hwcaps/x86-64-v3 library status and quick zstd benchmark
benchmark-hwcaps:
    veloxctl verify-hwcaps
    @echo "Running zstd speed benchmark..."
    zstd -b1 /usr/bin/bash 2>/dev/null || true

# Create an instant Btrfs Snapper snapshot of /home
create-snapshot description="manual":
    veloxctl snapshot "{{description}}"

# Fetch and stage the latest atomic VeloxOS update
upgrade:
    veloxctl update

# Roll back to the previous atomic VeloxOS deployment
rollback:
    veloxctl rollback
