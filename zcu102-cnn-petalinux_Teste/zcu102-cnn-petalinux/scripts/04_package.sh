#!/usr/bin/env bash
# Extrai o bitstream do XSA, gera o BOOT.BIN e a imagem de SD (.wic).
# Na 2024.2 o petalinux-build não gera o BOOT.BIN nem copia o .bit.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
load_petalinux
require_project

[[ -f "$XSA_FILE" ]] || die "XSA não encontrado: $XSA_FILE"
cd "$PROJECT_DIR"
IMG=images/linux
[[ -f "$IMG/Image" ]] || die "build incompleto: $IMG/Image não existe (rode scripts/03_build.sh)"

BIT_IN_XSA="$(unzip -Z1 "$XSA_FILE" | grep -E '\.bit$' | head -n1 || true)"
[[ -n "$BIT_IN_XSA" ]] || die "nenhum .bit dentro do XSA"
log "Extraindo bitstream: $BIT_IN_XSA"
unzip -o -j "$XSA_FILE" "$BIT_IN_XSA" -d "$IMG"
cp -f "$IMG/$(basename "$BIT_IN_XSA")" "$IMG/system.bit"

log "Gerando BOOT.BIN"
petalinux-package boot --u-boot --fpga "$IMG/system.bit" --force

log "Gerando imagem de SD (.wic)"
wic_args=(--bootfiles "BOOT.BIN Image boot.scr system.dtb")
[[ -n "$WIC_SIZE" ]] && wic_args+=(--size "$WIC_SIZE")
petalinux-package wic "${wic_args[@]}"

ls -lh "$IMG/BOOT.BIN" "$IMG/petalinux-sdimage.wic"
log "Gravação: copie o .wic para o Windows e use balenaEtcher ou Rufus"
