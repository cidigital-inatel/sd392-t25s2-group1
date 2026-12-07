#!/usr/bin/env bash
# Converte o system.dtb para texto (out/system.dts) e, opcionalmente, mostra um nó.
# Uso: scripts/08_dump_dts.sh [padrão]     ex.: scripts/08_dump_dts.sh "dma@a0000000 {"
set -euo pipefail
source "$(dirname "$0")/lib.sh"
require_project
command -v dtc > /dev/null || die "instale: sudo apt install -y device-tree-compiler"

mkdir -p "$REPO_ROOT/out"
OUT="$REPO_ROOT/out/system.dts"
dtc -I dtb -O dts -o "$OUT" "$PROJECT_DIR/images/linux/system.dtb" 2> /dev/null
log "Gerado: $OUT ($(wc -l < "$OUT") linhas)"

if [[ $# -gt 0 ]]; then
  grep -n -A30 -- "$1" "$OUT"
else
  log "Nós da PL:"
  grep -n -A12 -E 'pl-bus|amba_pl' "$OUT" | head -n 40
fi
