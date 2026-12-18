#!/usr/bin/env bash
# Gera a imagem PetaLinux 2024.2 da CNN MNIST (ZCU102) a partir do XSA do repositorio.
#
# Cria o projeto PetaLinux so com o XSA (template zynqMP, sem BSP), importa o XSA,
# ajusta o rootfs para EXT4 (SD), instala a integracao (modulo, app, device tree),
# compila e gera o BOOT.BIN e a imagem de SD (.wic).
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SW_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
CAMERA=0
PROJECT="${PROJECT:-}"
SETTINGS="${PETALINUX_SETTINGS:-$HOME/tools/Xilinx/PetaLinux/settings.sh}"
SSTATE=""
LOG=""
WIC_COPY=""
NO_PACKAGE=0
NO_BUILD=0
DRY_RUN=0

usage() {
    cat <<USAGE
Uso: $(basename "$0") [opcoes]

Opcoes:
      --ov7670         V0.1 com camera, projeto padrao ~/zcu102_cnn_ov7670.
  -p, --project DIR    Projeto PetaLinux (padrao: \$PROJECT ou ~/zcu102_cnn_mnist).
                       Criado a partir do XSA se nao existir.
  -s, --settings FILE  settings.sh do PetaLinux 2024.2
                       (padrao: \$PETALINUX_SETTINGS ou ~/tools/Xilinx/PetaLinux/settings.sh).
      --sstate DIR     Reaproveita o sstate-cache de outro projeto
                       (ex.: ~/outro_projeto/build/sstate-cache).
      --log FILE       Log da build (padrao: DIR_DO_PROJETO/petalinux-build.log).
      --no-build       Pula o petalinux-build (so configura e instala a integracao).
      --no-package     Pula o BOOT.BIN e o .wic.
      --copy-wic DIR   Copia o .wic para DIR (ex.: /mnt/c/Users/<usuario>/Downloads).
  -n, --dry-run        Mostra os comandos sem executar.
  -h, --help           Esta ajuda.

Variaveis: SKIP_PREREQ_CHECK=1 ignora a checagem do gcc-multilib.
USAGE
}

die() { printf 'ERRO: %s\n' "$*" >&2; exit 1; }
step() { printf '\n==== %s ====\n' "$*"; }

run() {
    printf '+ %s\n' "$*"
    if (( DRY_RUN )); then
        return 0
    fi
    "$@"
}

# Executa um comando dentro do projeto (no dry-run so mostra o comando).
in_project() {
    if (( DRY_RUN )); then
        "$@"
    else
        (cd -- "$PROJECT" && "$@")
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --ov7670) CAMERA=1; shift ;;
        -p|--project)  [[ $# -ge 2 ]] || die "$1 exige um valor"; PROJECT=$2; shift 2 ;;
        -s|--settings) [[ $# -ge 2 ]] || die "$1 exige um valor"; SETTINGS=$2; shift 2 ;;
        --sstate)      [[ $# -ge 2 ]] || die "$1 exige um valor"; SSTATE=$2; shift 2 ;;
        --log)         [[ $# -ge 2 ]] || die "$1 exige um valor"; LOG=$2; shift 2 ;;
        --copy-wic)    [[ $# -ge 2 ]] || die "$1 exige um valor"; WIC_COPY=$2; shift 2 ;;
        --no-build)    NO_BUILD=1; shift ;;
        --no-package)  NO_PACKAGE=1; shift ;;
        -n|--dry-run)  DRY_RUN=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        *)             usage >&2; die "opcao desconhecida: $1" ;;
    esac
done

HW_DIR=$(cd -- "$SW_DIR/../../../hw/v0" && pwd)
variant=()
RELEASE_DIR="$HW_DIR/releases"
PRODUCT=zcu102_cnn_mnist
if (( CAMERA )); then
    variant=(--ov7670)
    PRODUCT=zcu102_cnn_ov7670
    RELEASE_DIR="$RELEASE_DIR/ov7670"
fi
XSA="$RELEASE_DIR/$PRODUCT.xsa"
BIT_NAME="$PRODUCT.bit"
PROJECT=$(realpath -m -- "${PROJECT:-$HOME/$PRODUCT}")
LOG="${LOG:-$PROJECT/petalinux-build.log}"
CONFIG="$PROJECT/project-spec/configs/config"

step "0. Pre-requisitos"
[[ -f "$XSA" ]] || die "XSA nao encontrado: $XSA"
imported="$PROJECT/project-spec/hw-description/system.xsa"
if [[ -f "$CONFIG" ]] && { [[ ! -s "$imported" ]] || ! cmp -s "$XSA" "$imported"; }; then
    die "Projeto existente com XSA diferente ou ausente. Escolha um diretorio novo com --project."
fi
if (( ! DRY_RUN )) && [[ "${SKIP_PREREQ_CHECK:-0}" != 1 ]] && command -v dpkg >/dev/null 2>&1; then
    dpkg -s gcc-multilib >/dev/null 2>&1 \
        || die "falta gcc-multilib: sudo apt update && sudo apt install -y gcc-multilib"
fi
if (( ! DRY_RUN )); then
    command -v unzip >/dev/null || die "ferramenta ausente: unzip"
    [[ -f "$SETTINGS" ]] || die "settings.sh nao encontrado: $SETTINGS (use --settings)"
    if [[ -n "$SSTATE" && ! -d "$SSTATE" ]]; then die "sstate-cache nao encontrado: $SSTATE"; fi
fi
printf 'projeto : %s\nXSA     : %s\nsettings: %s\n' "$PROJECT" "$XSA" "$SETTINGS"

step "1. Verificar o XSA (SHA256SUMS)"
EXPECTED_SHA=$(awk -v name="$PRODUCT.xsa" '$2 == name { print $1 }' "$RELEASE_DIR/SHA256SUMS")
[[ -n "$EXPECTED_SHA" ]] || die "hash do XSA ausente em $RELEASE_DIR/SHA256SUMS"
(cd "$RELEASE_DIR" && sha256sum -c SHA256SUMS)

step "2. Carregar o ambiente do PetaLinux"
if (( DRY_RUN )); then
    echo "+ source $SETTINGS"
else
    # O settings.sh nao e compativel com 'set -eu' e pode devolver codigo != 0.
    set +eu
    # shellcheck disable=SC1090
    source "$SETTINGS" >/dev/null
    set -eu
fi

step "3. Projeto PetaLinux a partir do XSA"
if [[ ! -f "$CONFIG" ]]; then
    parent=$(dirname -- "$PROJECT")
    name=$(basename -- "$PROJECT")
    run mkdir -p "$parent"
    if (( DRY_RUN )); then
        printf '+ (cd %s && petalinux-create project --template zynqMP --name %s)\n' "$parent" "$name"
    else
        (cd "$parent" && run petalinux-create project --template zynqMP --name "$name")
    fi
else
    echo "projeto ja existe: $PROJECT"
fi
in_project run petalinux-config --silentconfig --get-hw-description="$XSA"
if (( ! DRY_RUN )); then
    got=$(sha256sum "$PROJECT/project-spec/hw-description/system.xsa" | cut -d' ' -f1)
    echo "system.xsa no projeto: $got"
    [[ "$got" == "$EXPECTED_SHA" ]] || die "o XSA do projeto nao e o do repositorio"
fi

step "4. Rootfs EXT4 no SD e sstate local"
# O template zynqMP vem com rootfs INITRD; o SD precisa de EXT4 (2a particao).
run sed -i -E \
    -e 's/^(CONFIG_SUBSYSTEM_ROOTFS_(INITRAMFS|INITRD|UBIFS|NFS|OTHER))=y/# \1 is not set/' \
    -e 's/^# CONFIG_SUBSYSTEM_ROOTFS_EXT4 is not set/CONFIG_SUBSYSTEM_ROOTFS_EXT4=y/' \
    "$CONFIG"
if [[ -n "$SSTATE" ]]; then
    run sed -i "s|^CONFIG_YOCTO_LOCAL_SSTATE_FEEDS_URL=.*|CONFIG_YOCTO_LOCAL_SSTATE_FEEDS_URL=\"$SSTATE\"|" "$CONFIG"
fi
in_project run petalinux-config --silentconfig
if (( ! DRY_RUN )); then
    grep -q '^CONFIG_SUBSYSTEM_ROOTFS_EXT4=y' "$CONFIG" || die "ROOTFS_EXT4 nao foi ativado"
    grep -E 'SUBSYSTEM_ROOTFS|SDROOT_DEV|FPGA_MANAGER|DTB_OVERLAY' "$CONFIG"
    grep -q '^CONFIG_SUBSYSTEM_SDROOT_DEV="/dev/mmcblk0p2"' "$CONFIG" \
        || echo "AVISO: SDROOT_DEV nao e /dev/mmcblk0p2; confira o menu do petalinux-config"
fi

step "5. Integracao (modulo, app, device tree, kernel cfg)"
run bash "$SW_DIR/install_in_petalinux.sh" "${variant[@]}" "$PROJECT"

step "6. petalinux-build"
if (( NO_BUILD )); then
    echo "pulado (--no-build)"
elif (( DRY_RUN )); then
    echo "+ (cd $PROJECT && petalinux-build 2>&1 | tee $LOG)"
else
    if ! (cd "$PROJECT" && petalinux-build 2>&1 | tee "$LOG" | tail -25); then
        die "petalinux-build falhou; veja $LOG"
    fi
    grep -q 'Successfully built project' "$LOG" || die "build sem 'Successfully built project'; veja $LOG"
    packages=$(ls "$PROJECT"/build/tmp/deploy/rpm/*/ 2>/dev/null || true)
    for pkg in 'cnn-mnist-dma-1' 'kernel-module-cnn-mnist-dma' 'cnn-mnist-app-1'; do
        grep -q "$pkg" <<<"$packages" || die "pacote ausente na imagem: $pkg"
    done
    echo "pacotes cnn-mnist gerados"
fi

step "7. BOOT.BIN (com o bitstream do XSA) e imagem de SD"
if (( NO_PACKAGE || NO_BUILD )); then
    echo "pulado"
else
    BIT="$PROJECT/images/linux/$BIT_NAME"
    if (( DRY_RUN )); then
        echo "+ unzip -p $XSA $BIT_NAME > $BIT"
    else
        unzip -p "$XSA" "$BIT_NAME" > "$BIT"
        [[ -s "$BIT" ]] || die "bitstream vazio em $BIT"
    fi
    in_project run petalinux-package boot --u-boot --fpga "images/linux/$BIT_NAME" --force
    boot_files="BOOT.BIN boot.scr Image system.dtb"
    if [[ -s "$PROJECT/images/linux/image.ub" ]]; then boot_files="$boot_files image.ub"; fi
    in_project run petalinux-package wic --bootfiles "$boot_files"
    if (( ! DRY_RUN )); then
        ls -lh "$PROJECT/images/linux/BOOT.BIN" "$PROJECT/images/linux/petalinux-sdimage.wic"
    fi
    if [[ -n "$WIC_COPY" ]]; then
        run cp "$PROJECT/images/linux/petalinux-sdimage.wic" "$WIC_COPY/"
    fi
fi

step "Concluido"
printf 'Proximo: scripts/verify_image.sh %s -p %q\n' "${variant[*]}" "$PROJECT"
