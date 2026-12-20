# VeloxOS Local Developer Justfile
# Usage: just <recipe> [variant]

image_name := "localhost/velox-os"
bib_image := "quay.io/centos-bootc/bootc-image-builder:latest"

# Build the bootable OCI image locally (latest | nvidia-open | compat)
build-image variant="latest":
    ./scripts/build-local.sh {{variant}} --image-only

# Build the OCI image and generate an Anaconda Btrfs universal ISO
build-iso variant="latest":
    ./scripts/build-local.sh {{variant}}

# Build ISO and boot it in QEMU UEFI for testing
test-vm variant="latest":
    ./scripts/build-local.sh {{variant}} --vm

# Run basic static validation checks on Linux/WSL
validate:
    bash -n build_files/*.sh system_files/usr/bin/veloxctl system_files/usr/bin/velox-run system_files/usr/libexec/velox/*.sh scripts/build-local.sh
    python3 -m py_compile system_files/usr/libexec/velox/velox-adaptive.py
    @echo "All shell and Python syntax checks passed."
