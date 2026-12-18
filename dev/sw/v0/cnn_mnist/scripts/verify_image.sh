#!/usr/bin/env bash
# Confere no host (sem boot) se a imagem PetaLinux gerada bate com o projeto:
# configuracao, driver, rootfs, pesos e device tree (enderecos do manifest.json).
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SW_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
CAMERA=0
PROJECT="${PROJECT:-}"
SETTINGS="${PETALINUX_SETTINGS:-$HOME/tools/Xilinx/PetaLinux/settings.sh}"

usage() {
    cat <<USAGE
Uso: $(basename "$0") [--ov7670] [-p DIR] [-s settings.sh]

      --ov7670         V0.1 com camera, projeto padrao ~/zcu102_cnn_ov7670.
  -p, --project DIR    Projeto PetaLinux (padrao: \$PROJECT ou ~/zcu102_cnn_mnist)
  -s, --settings FILE  settings.sh do PetaLinux, usado so para achar o dtc se ele
                       nao estiver no PATH (padrao: ~/tools/Xilinx/PetaLinux/settings.sh)
  -h, --help           Esta ajuda

Codigo de saida: 0 se nenhuma verificacao falhou; 1 caso contrario.
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --ov7670) CAMERA=1; shift ;;
        -p|--project)  [[ $# -ge 2 ]] || { echo "ERRO: $1 exige um valor" >&2; exit 2; }; PROJECT=$2; shift 2 ;;
        -s|--settings) [[ $# -ge 2 ]] || { echo "ERRO: $1 exige um valor" >&2; exit 2; }; SETTINGS=$2; shift 2 ;;
        -h|--help)     usage; exit 0 ;;
        *)             usage >&2; exit 2 ;;
    esac
done

HW_DIR=$(cd -- "$SW_DIR/../../../hw/v0" && pwd)
RTL_DIR="$HW_DIR/src/rtl/cnn_mnist"
RELEASE_DIR="$HW_DIR/releases"
PRODUCT=zcu102_cnn_mnist
if (( CAMERA )); then
    PRODUCT=zcu102_cnn_ov7670
    RELEASE_DIR="$RELEASE_DIR/ov7670"
fi
XSA="$RELEASE_DIR/$PRODUCT.xsa"
PROJECT=$(realpath -m -- "${PROJECT:-$HOME/$PRODUCT}")
IMG="$PROJECT/images/linux"
CONFIG="$PROJECT/project-spec/configs/config"
META="$PROJECT/project-spec/meta-user"
PASSED=0
FAILED=0
SKIPPED=0

pass() { printf 'PASS  %s\n' "$*"; PASSED=$((PASSED + 1)); }
fail() { printf 'FAIL  %s\n' "$*"; FAILED=$((FAILED + 1)); }
skip() { printf 'SKIP  %s\n' "$*"; SKIPPED=$((SKIPPED + 1)); }
# check "descricao" comando...  -> PASS se o comando sair com 0
check() {
    local description=$1
    shift
    if "$@" >/dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}

# not_in_file PADRAO ARQUIVO -> sucesso se o padrao (regex) nao aparece no arquivo
not_in_file() { [[ -r "$2" ]] && ! grep -Eq -- "$1" "$2"; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

[[ -d "$PROJECT/project-spec" ]] || { echo "ERRO: projeto nao encontrado: $PROJECT" >&2; exit 2; }

echo "== Projeto: $PROJECT"
echo "-- Artefatos"
for f in BOOT.BIN Image system.dtb rootfs.tar.gz rootfs.ext4 rootfs.cpio.gz.u-boot petalinux-sdimage.wic; do
    check "images/linux/$f existe" test -s "$IMG/$f"
done

echo "-- Configuracao do projeto"
check "XSA do projeto == XSA do repositorio" \
    cmp -s "$XSA" "$PROJECT/project-spec/hw-description/system.xsa"
check "rootfs EXT4 ativo" grep -q '^CONFIG_SUBSYSTEM_ROOTFS_EXT4=y' "$CONFIG"
check "rootfs no SD (/dev/mmcblk0p2)" grep -q '^CONFIG_SUBSYSTEM_SDROOT_DEV="/dev/mmcblk0p2"' "$CONFIG"
check "FPGA Manager desligado" not_in_file '^CONFIG_SUBSYSTEM_FPGA_MANAGER=y' "$CONFIG"
check "overlay de device tree desligado" not_in_file '^CONFIG_SUBSYSTEM_DTB_OVERLAY=y' "$CONFIG"
check "IMAGE_INSTALL usa o recipe cnn-mnist-dma" \
    grep -Fq 'IMAGE_INSTALL:append = " cnn-mnist-dma cnn-mnist-app"' "$META/conf/petalinuxbsp.conf"
check "sem IMAGE_INSTALL antigo (kernel-module-cnn-mnist-dma)" \
    not_in_file 'kernel-module-cnn-mnist-dma' "$META/conf/petalinuxbsp.conf"
check "driver do projeto usa DMA_BIT_MASK(32)" \
    grep -q 'dma_set_mask_and_coherent(&pdev->dev, DMA_BIT_MASK(32))' \
    "$META/recipes-modules/cnn-mnist-dma/files/cnn_mnist_dma.c"
check "driver do projeto == driver do repositorio" \
    cmp -s "$SW_DIR/driver/cnn_mnist_dma.c" "$META/recipes-modules/cnn-mnist-dma/files/cnn_mnist_dma.c"

camera_file="$META/recipes-bsp/device-tree/files/cnn-mnist-ov7670.dtsi"
if (( CAMERA )); then
    check "Device tree da V0.1" cmp -s "$SW_DIR/petalinux/cnn-mnist-ov7670.dtsi" "$camera_file"
    check "Bitstream da V0.1 corresponde ao XSA" cmp -s "$IMG/$PRODUCT.bit" <(unzip -p "$XSA" "$PRODUCT.bit")
fi

echo "-- Conteudo do rootfs"
if [[ -s "$IMG/rootfs.tar.gz" ]]; then
    tar tzf "$IMG/rootfs.tar.gz" > "$WORK/rootfs.list"
    for pattern in 'usr/bin/cnn-mnist-test' 'updates/cnn_mnist_dma.ko' \
                   'usr/lib/systemd/system/cnn-mnist-web.service' \
                   'usr/lib/udev/rules.d/99-cnn-mnist.rules' \
                   'modules-load.d/cnn_mnist_dma.conf' \
                   'usr/share/cnn-mnist/web.py' 'usr/share/cnn-mnist/vectors/1_0.bin'; do
        check "rootfs contem $pattern" grep -q "$pattern" "$WORK/rootfs.list"
    done
    mkdir -p "$WORK/rootfs"
    tar xzf "$IMG/rootfs.tar.gz" -C "$WORK/rootfs" --wildcards '*usr/share/cnn-mnist/*' 2>/dev/null || true
    for file in infer.py web.py index.html; do
        check "Aplicacao $file" cmp -s "$SW_DIR/app/$file" "$WORK/rootfs/usr/share/cnn-mnist/$file"
    done
    weights_in_image="$WORK/rootfs/usr/share/cnn-mnist/weights"
    if [[ -d "$weights_in_image" ]]; then
        if diff <(cd "$weights_in_image" && sha256sum -- *.mem) <(cd "$RTL_DIR" && sha256sum -- *.mem) >/dev/null; then
            pass "16 arquivos de pesos da imagem == pesos do RTL/bitstream"
        else
            fail "pesos da imagem diferem dos do RTL"
        fi
    else
        fail "pesos nao encontrados no rootfs"
    fi
else
    skip "rootfs.tar.gz ausente"
fi

echo "-- Device tree (system.dtb)"
if ! command -v dtc >/dev/null 2>&1 && [[ -f "$SETTINGS" ]]; then
    set +eu
    # shellcheck disable=SC1090
    source "$SETTINGS" >/dev/null 2>&1
    set -eu
fi
if command -v dtc >/dev/null 2>&1 && [[ -s "$IMG/system.dtb" ]]; then
    dtc -I dtb -O dts "$IMG/system.dtb" 2>/dev/null > "$WORK/system.dts"
    check "DMA com compatible cidigital,cnn-mnist-dma-1.0" \
        grep -Fq 'compatible = "cidigital,cnn-mnist-dma-1.0"' "$WORK/system.dts"
    check "DMA em 0xa0000000 (tamanho 0x10000)" \
        grep -Eq 'reg = <0x00 0xa0000000 0x00 0x10000>' "$WORK/system.dts"
    check "GPIO de reset em 0xa0010000" \
        grep -Eq 'reg = <0x00 0xa0010000 0x00 0x10000>' "$WORK/system.dts"
    if (( CAMERA )); then
        check "GPIO da camera em 0xa0020000" grep -Eq 'reg = <0x0+ 0xa0020000 0x0+ 0x10000>' "$WORK/system.dts"
        check "DMA referencia cam_gpio desativado para gpio-xilinx" awk '
            /dma@a0000000 \{/ {dma=1}
            /gpio@a0020000 \{/ {cam=1}
            /};/ {dma=cam=0}
            dma && $1=="cidigital,camera" {ref=$3}
            cam && $1=="phandle" {gpio=$3}
            cam && $1=="status" && /"disabled"/ {disabled=1}
            END {exit !(ref && ref==gpio && disabled)}
        ' "$WORK/system.dts"
    else
        check "V0 sem camera" not_in_file 'cidigital,camera' "$WORK/system.dts"
    fi
    check "DMA com reset-gpios" grep -q 'reset-gpios' "$WORK/system.dts"
    check "alias axi_dma_0" grep -Fq 'axi_dma_0 = "/pl-bus/dma@a0000000"' "$WORK/system.dts"
    check "alias cnn_reset_gpio" grep -Fq 'cnn_reset_gpio = "/pl-bus/gpio@a0010000"' "$WORK/system.dts"
else
    fail "dtc nao encontrado ou system.dtb ausente (use --settings)"
fi

echo
printf 'Resumo: %d PASS, %d FAIL, %d SKIP\n' "$PASSED" "$FAILED" "$SKIPPED"
[[ "$FAILED" -eq 0 ]]
