#!/usr/bin/env bash
# Kit mínimo da V0.1 com o layout usado pelo instalador PetaLinux.
set -euo pipefail
cd "$(dirname -- "${BASH_SOURCE[0]}")/../../../../.."
sw=dev/sw/v0/cnn_mnist
hw=dev/hw/v0
python3 "$sw/release_hardware.py" --ov7670
out="$hw/build/zcu102-v0.1-ov7670-petalinux.tar.gz"
mkdir -p "$hw/build"
tar --exclude=__pycache__ --exclude='*.pyc' -czf "$out" \
    LICENSE "$hw/releases/ov7670" "$hw/src/rtl/cnn_mnist/"*.mem \
    "$hw/src/rtl/ov7670/README.md" "$hw/src/xdc/zcu102_ov7670.xdc" \
    "$sw/app" "$sw/driver/"{Makefile,COPYING,cnn_mnist_*.c,cnn_mnist_*.h} \
    "$sw/petalinux" "$sw/install_in_petalinux.sh" "$sw/release_hardware.py" \
    "$sw/scripts/"{build_petalinux,verify_image,qemu_boot,qemu_guest_checks}.sh \
    "$sw/docs/v0.1-ov7670.md" "$sw/docs/pinagem-zcu102-v0.1.pdf" "$sw/docs/alvos-mnist-v0.1.pdf"
(cd "$hw/build" && sha256sum "$(basename "$out")" > "$(basename "$out").sha256")
echo "$out"
