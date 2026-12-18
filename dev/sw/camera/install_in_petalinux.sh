#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
    echo "Uso: bash $0 /caminho/do/projeto-petalinux-camera" >&2
    exit 2
fi

project=$(realpath "$1")
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
meta="$project/project-spec/meta-user"
dt="$meta/recipes-bsp/device-tree"
kernel="$meta/recipes-kernel/linux"
module="$meta/recipes-modules/ov7670-frame"
tools="$meta/recipes-apps/ov7670-tools"
if [[ ! -f "$project/project-spec/configs/config" || ! -f "$dt/files/system-user.dtsi" ]]; then
    echo "Importe o XSA da variante camera antes de instalar o driver." >&2
    exit 2
fi
if grep -Fq 'cnn-mnist.dtsi' "$dt/files/system-user.dtsi"; then
    echo "A V0.1 usa outra interface de câmera. Selecione um projeto separado para a V1." >&2
    exit 2
fi
mkdir -p "$module/files" "$tools/files" "$kernel/linux-xlnx" "$meta/conf"
cp "$here"/ov7670-frame_1.0.bb "$module/"
cp "$here"/{ov7670_frame.c,Makefile} "$module/files/"
cp "$here/../v0/cnn_mnist/driver/COPYING" "$module/files/"
cp "$here"/ov7670-tools_1.0.bb "$tools/"
cp "$here/capture.py" "$tools/files/"
cp "$here/../../../LICENSE" "$tools/files/COPYING"
cp "$here"/ov7670-frame.dtsi "$dt/files/"
cp "$here"/ov7670-frame.cfg "$kernel/linux-xlnx/"

append_once() {
    local file=$1 line=$2
    if [[ ! -f "$file" ]] || ! grep -Fxq -- "$line" "$file"; then
        printf '\n%s\n' "$line" >> "$file"
    fi
}

append_once "$dt/files/system-user.dtsi" '/include/ "ov7670-frame.dtsi"'
append_once "$dt/device-tree.bbappend" 'SRC_URI += "file://ov7670-frame.dtsi"'
append_once "$kernel/linux-xlnx_%.bbappend" 'FILESEXTRAPATHS:prepend := "${THISDIR}/${PN}:"'
append_once "$kernel/linux-xlnx_%.bbappend" 'SRC_URI += "file://ov7670-frame.cfg"'
if [[ -f "$meta/conf/petalinuxbsp.conf" ]]; then
    sed -i '/^IMAGE_INSTALL:append = " ov7670-tools"$/d' "$meta/conf/petalinuxbsp.conf"
fi
append_once "$meta/conf/petalinuxbsp.conf" 'IMAGE_INSTALL:append = " ov7670-frame ov7670-tools"'
echo "Driver da câmera instalado no projeto. Compile com petalinux-build."
