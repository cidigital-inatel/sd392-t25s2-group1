#!/usr/bin/env bash
# V1 only. Use a new PetaLinux 2024.2 project for this hardware.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 || ( ${2:-} != "" && $2 != --install-only ) ]]; then
    echo "Uso: bash $0 DIRETORIO [--install-only]" >&2
    exit 2
fi
project=$(realpath -m -- "$1")
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/../../.." && pwd)
sw="$repo/dev/sw/v1"
hw="$repo/dev/hw/v1"
release="$hw/releases/camera_gemm"
xsa="$release/zcu102_npu_v1_camera_gemm.xsa"
config="$project/project-spec/configs/config"
imported="$project/project-spec/hw-description/system.xsa"
model="$repo/dev/application/v1/model/yolo11n_pcb_personalizado_5classes_best.onnx"
plan="$hw/build/pcb.npz"
if [[ ! -e "$release/SHA256SUMS" ]]; then echo 'Falta o XSA da V1 GEMM16.' >&2; exit 2; fi
(cd "$release" && sha256sum -c SHA256SUMS)
if [[ -e "$project" ]] && { [[ ! -f "$config" ]] || ! cmp -s "$xsa" "$imported"; }; then
    echo 'Projeto existente sem o XSA correto. Use um diretório novo para preservar as outras versões.' >&2
    exit 2
fi
if [[ -s "$plan" ]] && python3 "$sw/yolo/check_plan.py" "$model" "$plan"; then
    echo 'Plano do kit verificado.'
else
    mkdir -p "$hw/build"
    python3 "$sw/yolo/gemm_runtime.py" "$model" "$plan"
    python3 "$sw/yolo/check_plan.py" "$model" "$plan"
fi
if [[ ! -f "$config" ]]; then
    command -v petalinux-create >/dev/null || { echo "Carregue settings.sh do PetaLinux 2024.2." >&2; exit 2; }
    mkdir -p "$(dirname "$project")"
    (cd "$(dirname "$project")" && petalinux-create project --template zynqMP --name "$(basename "$project")")
    (cd "$project" && petalinux-config --silentconfig --get-hw-description="$xsa")
    cmp "$xsa" "$imported"
    sed -i -E \
        -e 's/^(CONFIG_SUBSYSTEM_ROOTFS_(INITRAMFS|INITRD|UBIFS|NFS|OTHER))=y/# \1 is not set/' \
        -e 's/^# CONFIG_SUBSYSTEM_ROOTFS_EXT4 is not set/CONFIG_SUBSYSTEM_ROOTFS_EXT4=y/' "$config"
    (cd "$project" && petalinux-config --silentconfig)
fi
grep -Fqx 'CONFIG_SUBSYSTEM_ROOTFS_EXT4=y' "$config" || { echo 'Configure o rootfs EXT4.' >&2; exit 2; }
if grep -Eq '^CONFIG_SUBSYSTEM_(FPGA_MANAGER|DTB_OVERLAY)=y' "$config"; then
    echo "Desative FPGA Manager e DTB overlay para o boot estático." >&2
    exit 2
fi
bash "$sw/install_in_petalinux.sh" "$project"
bash "$here/install_in_petalinux.sh" "$project"
meta="$project/project-spec/meta-user"
app="$meta/recipes-apps/pcb-detector"
mkdir -p "$app/files"
cp "$sw"/petalinux/pcb-detector_1.0.bb "$app/"
cp "$sw"/petalinux/pcb-{web,detect,self-test,bench} "$sw"/driver/{test_gemm.c,npu_tile_ioctl.h} \
   "$sw"/yolo/{self_test.py,run_graph.py,web.py,pcb_yolo.py,gemm_runtime.py,pcb_shape.py,index.html} "$plan" "$app/files/"
mkdir -p "$app/files/fixtures"
cp "$sw"/yolo/fixtures/{expected-vga.json,pcb-vga.png} "$app/files/fixtures/"
if [[ -f "$hw/build/classifier/mnist.npz" ]]; then
    cp "$hw"/build/classifier/{mnist.npz,digit-1.npy,digit-3.npy} "$app/files/fixtures/"
fi
cp "$repo/LICENSE" "$app/files/COPYING"
conf="$meta/conf/petalinuxbsp.conf"
line='IMAGE_INSTALL:append = " pcb-detector"'
grep -Fqx "$line" "$conf" || printf '\n%s\n' "$line" >> "$conf"
if [[ ${2:-} == --install-only ]]; then
    echo 'Receitas instaladas. Build e verificação da imagem pendentes.'
    exit 0
fi
cd "$project"
petalinux-build 2>&1 | tee build-camera.log
bit=images/linux/zcu102_npu_v1_camera_gemm.bit
unzip -p "$xsa" "$(basename "$bit")" > "$bit"
test -s "$bit"
petalinux-package boot --u-boot --fpga "$bit" --force
boot_files="BOOT.BIN boot.scr Image system.dtb"
if [[ -s images/linux/image.ub ]]; then boot_files="$boot_files image.ub"; fi
petalinux-package wic --bootfiles "$boot_files"
test -s images/linux/petalinux-sdimage.wic
tar tzf images/linux/rootfs.tar.gz > images/linux/v1-contents.list
for entry in npu_tile_dma.ko ov7670_frame.ko bin/npu-gemm-test bin/npu-v1-test bin/pcb-web bin/pcb-self-test bin/pcb-bench bin/pcb-detect \
             pcb-detector/fixtures/pcb-vga.png pcb-detector/fixtures/expected-vga.json \
             pcb-detector/run_graph.py pcb-detector/pcb.npz pcb-detector/gemm_runtime.py pcb-detector/pcb_shape.py ov7670/capture.py; do
    grep -Fq "$entry" images/linux/v1-contents.list || { echo "Ausente no rootfs: $entry" >&2; exit 1; }
done
dtc -q -I dtb -O dts -o images/linux/v1-check.dts images/linux/system.dtb
for item in 'cidigital,npu-tile-v1' 'cidigital,ov7670-frame' 0xa0030000 0xa0040000; do
    grep -Fq "$item" images/linux/v1-check.dts || { echo "Ausente no DTB: $item" >&2; exit 1; }
done
sha256sum "$xsa" images/linux/petalinux-sdimage.wic
