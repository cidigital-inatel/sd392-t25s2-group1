#!/usr/bin/env bash
set -euo pipefail

camera=0
if [[ ${1:-} == --ov7670 ]]; then
    camera=1
    shift
fi
if [[ $# != 1 ]]; then
    echo "Uso: $0 [--ov7670] /caminho/para/o/projeto-petalinux" >&2
    exit 2
fi
project_dir=$(realpath "$1")
source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
weights_dir="$source_dir/../../../hw/v0/src/rtl/cnn_mnist"
meta_dir="$project_dir/project-spec/meta-user"
if [[ ! -f "$project_dir/project-spec/configs/config" || ! -d "$meta_dir" ]]; then
    echo "Projeto PetaLinux nao encontrado em $project_dir" >&2
    exit 2
fi
# Protege projetos já configurados ao chamar o instalador fora do script de build.
imported="$project_dir/project-spec/hw-description/system.xsa"
release="$source_dir/../../../hw/v0/releases"
expected="$release/zcu102_cnn_mnist.xsa"
if (( camera )); then
    expected="$release/ov7670/zcu102_cnn_ov7670.xsa"
fi
if [[ -f "$imported" ]] && ! cmp -s "$imported" "$expected"; then
    echo "XSA diferente da variante selecionada. Confira o projeto e a opcao --ov7670." >&2
    exit 2
fi
dt_files="$meta_dir/recipes-bsp/device-tree/files"
if [[ ! -f "$dt_files/system-user.dtsi" ]]; then
    echo "system-user.dtsi ausente; configure primeiro o projeto com o XSA entregue." >&2
    exit 2
fi

module_dir="$meta_dir/recipes-modules/cnn-mnist-dma"
app_dir="$meta_dir/recipes-apps/cnn-mnist-app"
kernel_dir="$meta_dir/recipes-kernel/linux"
mkdir -p "$module_dir/files" "$app_dir/files/vectors" "$app_dir/files/weights" \
    "$kernel_dir/linux-xlnx" "$meta_dir/conf"
cp "$source_dir/petalinux/cnn-mnist-dma_1.0.bb" "$module_dir/"
cp "$source_dir/driver/Makefile" "$source_dir/driver/cnn_mnist_dma.c" \
   "$source_dir/driver/cnn_mnist_ioctl.h" "$source_dir/driver/COPYING" "$module_dir/files/"
cp "$source_dir/petalinux/cnn-mnist-app_1.0.bb" "$app_dir/"
cp "$source_dir/app/infer.py" "$source_dir/app/cpu_cnn.py" "$source_dir/app/web.py" "$source_dir/app/index.html" \
   "$source_dir/app/COPYING" "$app_dir/files/"
cp "$weights_dir"/*.mem "$app_dir/files/weights/"
cp "$source_dir/app/vectors/1_0.bin" "$source_dir/app/vectors/3_0.bin" "$app_dir/files/vectors/"
cp "$source_dir/petalinux/cnn-mnist-test" "$source_dir/petalinux/cnn-mnist-web.service" \
   "$source_dir/petalinux/cnn-mnist-web.init" "$source_dir/petalinux/99-cnn-mnist.rules" "$app_dir/files/"
cp "$source_dir/petalinux/cnn-mnist.dtsi" "$dt_files/"
cp "$source_dir/petalinux/cnn-mnist.cfg" "$kernel_dir/linux-xlnx/"

append_once() {
    local dest=$1 text=$2
    touch "$dest"
    if ! grep -Fqx -- "$text" "$dest"; then
        printf '\n%s\n' "$text" >> "$dest"
    fi
}
append_once "$dt_files/system-user.dtsi" '/include/ "cnn-mnist.dtsi"'
append_once "$meta_dir/recipes-bsp/device-tree/device-tree.bbappend" 'SRC_URI += "file://cnn-mnist.dtsi"'

# O device tree da camera so compila com o XSA que contem cam_gpio.
camera_include='/include/ "cnn-mnist-ov7670.dtsi"'
camera_source='SRC_URI += "file://cnn-mnist-ov7670.dtsi"'
if [[ $camera == 1 ]]; then
    cp "$source_dir/petalinux/cnn-mnist-ov7670.dtsi" "$dt_files/"
    append_once "$dt_files/system-user.dtsi" "$camera_include"
    append_once "$meta_dir/recipes-bsp/device-tree/device-tree.bbappend" "$camera_source"
else
    remove_line() { grep -Fvx -- "$2" "$1" > "$1.new" || true; cat "$1.new" > "$1"; rm -f "$1.new"; }
    remove_line "$dt_files/system-user.dtsi" "$camera_include"
    remove_line "$meta_dir/recipes-bsp/device-tree/device-tree.bbappend" "$camera_source"
    rm -f "$dt_files/cnn-mnist-ov7670.dtsi"
fi
append_once "$kernel_dir/linux-xlnx_%.bbappend" 'SRC_URI += "file://cnn-mnist.cfg"'
append_once "$kernel_dir/linux-xlnx_%.bbappend" 'FILESEXTRAPATHS:prepend := "${THISDIR}/${PN}:"'
# O IMAGE_INSTALL usa o nome do recipe (cnn-mnist-dma), nao o do pacote
# kernel-module-cnn-mnist-dma: o BitBake so conhece o nome do pacote depois de
# compilar o .ko, entao o recipe do modulo nunca seria construido e o do_rootfs
# falharia com "Unable to find a match: kernel-module-cnn-mnist-dma".
# Remove a linha gravada por versoes anteriores deste instalador.
if [[ -f "$meta_dir/conf/petalinuxbsp.conf" ]]; then
    sed -i '/^IMAGE_INSTALL:append = " kernel-module-cnn-mnist-dma cnn-mnist-app"$/d' \
        "$meta_dir/conf/petalinuxbsp.conf"
fi
append_once "$meta_dir/conf/petalinuxbsp.conf" 'IMAGE_INSTALL:append = " cnn-mnist-dma cnn-mnist-app"'
# Keep the first board image within the same WSL memory budget as the hardware build.
append_once "$meta_dir/conf/petalinuxbsp.conf" 'BB_NUMBER_THREADS = "1"'
append_once "$meta_dir/conf/petalinuxbsp.conf" 'PARALLEL_MAKE = "-j 1"'
echo "Integracao instalada em: $meta_dir"
if [[ $camera == 1 ]]; then
    echo "Compile com PetaLinux 2024.2 e o XSA em dev/hw/v0/releases/ov7670/."
    echo "Teste da camera na placa: cnn-mnist-test --camera"
else
    echo "Compile com PetaLinux 2024.2 e o XSA em dev/hw/v0/releases/."
fi
echo "Na placa: cnn-mnist-test --self-test"
echo "Apos PASS: systemctl enable --now cnn-mnist-web.service"
echo "Se a imagem usar SysV: /etc/init.d/cnn-mnist-web start"
