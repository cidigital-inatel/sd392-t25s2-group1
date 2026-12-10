#!/usr/bin/env bash
# Sobe a imagem PetaLinux no QEMU (petalinux-boot qemu --u-boot) e grava o log.
#
# O QEMU do PetaLinux NAO emula a PL (bitstream, AXI DMA, GPIO de reset, CNN em
# RTL). Ele serve para conferir boot, modulo, device tree, pesos e aplicacao;
# a classificacao pela FPGA so pode ser testada na ZCU102.
#
# O boot le a imagem de /tftpboot, que o petalinux-build atualiza no fim. Este
# script falha se a imagem de /tftpboot for diferente da do projeto, para evitar
# testar uma imagem antiga (por exemplo, com a build ainda rodando ou cancelada).
# Saida do QEMU: Ctrl+A e depois X.
set -euo pipefail

PROJECT="${PROJECT:-$HOME/zcu102_cnn_mnist}"
SETTINGS="${PETALINUX_SETTINGS:-$HOME/tools/Xilinx/PetaLinux/settings.sh}"
LOG=""
TFTP_DIR="${TFTP_DIR:-/tftpboot}"

usage() {
    cat <<USAGE
Uso: $(basename "$0") [-p DIR] [-s settings.sh] [--log FILE]

  -p, --project DIR    Projeto PetaLinux (padrao: \$PROJECT ou ~/zcu102_cnn_mnist)
  -s, --settings FILE  settings.sh do PetaLinux 2024.2
      --log FILE       Log do boot (padrao: ~/qemu_boot_<data>.log)
  -h, --help           Esta ajuda

Dentro do Linux emulado (usuario petalinux, depois "sudo -i"), rode
scripts/qemu_guest_checks.sh (cole o conteudo no terminal serial).
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -p|--project)  [[ $# -ge 2 ]] || { echo "ERRO: $1 exige um valor" >&2; exit 2; }; PROJECT=$2; shift 2 ;;
        -s|--settings) [[ $# -ge 2 ]] || { echo "ERRO: $1 exige um valor" >&2; exit 2; }; SETTINGS=$2; shift 2 ;;
        --log)         [[ $# -ge 2 ]] || { echo "ERRO: $1 exige um valor" >&2; exit 2; }; LOG=$2; shift 2 ;;
        -h|--help)     usage; exit 0 ;;
        *)             usage >&2; exit 2 ;;
    esac
done

PROJECT=$(realpath -m -- "$PROJECT")
LOG="${LOG:-$HOME/qemu_boot_$(date +%Y%m%d_%H%M%S).log}"
IMG="$PROJECT/images/linux"

[[ -d "$PROJECT/project-spec" ]] || { echo "ERRO: projeto nao encontrado: $PROJECT" >&2; exit 1; }
[[ -f "$SETTINGS" ]] || { echo "ERRO: settings.sh nao encontrado: $SETTINGS" >&2; exit 1; }

if pgrep -f 'bitbake' >/dev/null 2>&1; then
    echo "ERRO: ha um bitbake rodando; espere a build terminar antes de subir o QEMU." >&2
    exit 1
fi
if pgrep -f 'qemu-system' >/dev/null 2>&1; then
    echo "ERRO: ja ha um QEMU rodando; feche-o (Ctrl+A, X) ou rode: pkill -f qemu-system" >&2
    exit 1
fi

for f in Image system.dtb rootfs.cpio.gz.u-boot; do
    [[ -s "$IMG/$f" ]] || { echo "ERRO: $IMG/$f ausente; rode a build." >&2; exit 1; }
    if ! cmp -s "$IMG/$f" "$TFTP_DIR/$f"; then
        echo "ERRO: $TFTP_DIR/$f difere de $IMG/$f." >&2
        echo "      O QEMU leria uma imagem antiga. Termine a build ('Successfully built project')." >&2
        exit 1
    fi
done
echo "imagem de $TFTP_DIR confere com a do projeto"
echo "log: $LOG"
echo "saida do QEMU: Ctrl+A e depois X"

set +eu
# shellcheck disable=SC1090
source "$SETTINGS" >/dev/null
set -eu
cd -- "$PROJECT"
petalinux-boot qemu --u-boot 2>&1 | tee "$LOG"
