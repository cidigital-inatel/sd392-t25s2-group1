#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
    echo "Uso: bash $0 /caminho/do/projeto-petalinux-v1" >&2
    exit 2
fi

project=$(realpath "$1")
source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$source_dir/../../.." && pwd)
meta="$project/project-spec/meta-user"
dt="$meta/recipes-bsp/device-tree"
kernel="$meta/recipes-kernel/linux"
module="$meta/recipes-modules/npu-tile-dma"
app="$meta/recipes-apps/npu-v1-tools"

if [[ ! -f "$project/project-spec/configs/config" || ! -f "$dt/files/system-user.dtsi" ]]; then
    echo "Importe o XSA da v1 no projeto PetaLinux primeiro." >&2
    exit 2
fi
if grep -Fq 'cnn-mnist.dtsi' "$dt/files/system-user.dtsi"; then
    echo "A v0 já reivindica este DMA. Use um projeto PetaLinux separado para o XSA da v1." >&2
    exit 2
fi

mkdir -p "$module/files" "$app/files" "$kernel/linux-xlnx" "$meta/conf"
cp "$source_dir/petalinux/npu-tile-dma_1.0.bb" "$module/"
cp "$source_dir/driver/Makefile" "$source_dir/driver/npu_tile_dma.c" \
   "$source_dir/driver/npu_tile_ioctl.h" "$module/files/"
cp "$repo/dev/sw/v0/cnn_mnist/driver/COPYING" "$module/files/"
cp "$source_dir/petalinux/npu-v1-tools_1.0.bb" "$app/"
cp "$source_dir/npu_tile.py" "$app/files/"
cp "$repo/LICENSE" "$app/files/COPYING"
cp "$source_dir/petalinux/npu-tile.dtsi" "$dt/files/"
cp "$source_dir/petalinux/npu-tile.cfg" "$kernel/linux-xlnx/"

append_once() {
    local file=$1 line=$2
    if [[ ! -f "$file" ]] || ! grep -Fqx -- "$line" "$file"; then
        printf '\n%s\n' "$line" >> "$file"
    fi
}

append_once "$dt/files/system-user.dtsi" '/include/ "npu-tile.dtsi"'
append_once "$dt/device-tree.bbappend" 'SRC_URI += "file://npu-tile.dtsi"'
append_once "$kernel/linux-xlnx_%.bbappend" 'FILESEXTRAPATHS:prepend := "${THISDIR}/${PN}:"'
append_once "$kernel/linux-xlnx_%.bbappend" 'SRC_URI += "file://npu-tile.cfg"'
if [[ -f "$meta/conf/petalinuxbsp.conf" ]]; then
    sed -i '/^IMAGE_INSTALL:append = " kernel-module-npu-tile-dma npu-v1-tools"$/d' "$meta/conf/petalinuxbsp.conf"
fi
append_once "$meta/conf/petalinuxbsp.conf" 'IMAGE_INSTALL:append = " npu-tile-dma npu-v1-tools"'
echo "Integração instalada em $project. Compile com PetaLinux 2024.2."
