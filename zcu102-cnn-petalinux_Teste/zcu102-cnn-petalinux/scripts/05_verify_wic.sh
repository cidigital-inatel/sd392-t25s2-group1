#!/usr/bin/env bash
# Confere partições e conteúdo do .wic sem montar (não precisa de root).
# Uso: scripts/05_verify_wic.sh [caminho/para/imagem.wic]
set -euo pipefail
source "$(dirname "$0")/lib.sh"

WIC="$(realpath "${1:-$PROJECT_DIR/images/linux/petalinux-sdimage.wic}")"
[[ -f "$WIC" ]] || die "imagem não encontrada: $WIC"
for t in sfdisk mdir debugfs; do command -v "$t" > /dev/null || die "ferramenta ausente: $t"; done
export PAGER=cat

log "Tabela de partições:"
sfdisk -d "$WIC"

start_of() { sfdisk -d "$WIC" | grep 'start=' | sed -n "${1}p" | sed 's/.*start= *\([0-9]*\).*/\1/'; }
OFF1=$(( $(start_of 1) * 512 ))
OFF2=$(( $(start_of 2) * 512 ))

log "Partição 1 (boot, offset $OFF1):"
LIST="$(mdir -i "$WIC@@$OFF1" ::)"
echo "$LIST"
for f in 'BOOT +BIN' 'boot +scr' 'Image' 'system +dtb'; do
  if echo "$LIST" | grep -qiE "$f"; then log "OK: $f"; else warn "AUSENTE na partição de boot: $f"; fi
done

log "Partição 2 (rootfs, offset $OFF2):"
debugfs -R "ls /" "$WIC?offset=$OFF2" 2>/dev/null
