#!/usr/bin/env bash
# Inicia o QEMU do PetaLinux.
#   uboot  : para no prompt do U-Boot (padrão; método validado, use docs/qemu_uboot_comandos.md)
#   kernel : boot por SD virtual. PROBLEMA CONHECIDO: pode ficar sem saída (docs/issues/ISSUE-001...)
# Sair do QEMU: Ctrl+A e depois X
set -euo pipefail
source "$(dirname "$0")/lib.sh"
load_petalinux
require_project

mode="${1:-uboot}"
if pgrep -f qemu-system > /dev/null; then
  warn "há processos qemu-system antigos; encerrando"
  pkill -f qemu-system || true
  sleep 1
fi

cd "$PROJECT_DIR"
case "$mode" in
  kernel)
    warn "modo kernel: pode ficar sem saída (ISSUE-001). Prefira: $0 uboot"
    petalinux-boot qemu --kernel ;;
  uboot)
    [[ -f "$TFTP_DIR/Image" ]] || warn "$TFTP_DIR/Image ausente (rode scripts/06_tftp_setup.sh)"
    petalinux-boot qemu --u-boot ;;
  *) die "uso: $0 [uboot|kernel]" ;;
esac
