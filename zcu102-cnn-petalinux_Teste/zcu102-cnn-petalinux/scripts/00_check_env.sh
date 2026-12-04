#!/usr/bin/env bash
# Verifica pré-requisitos do ambiente (WSL2/Ubuntu, disco, ferramentas, arquivos).
set -euo pipefail
source "$(dirname "$0")/lib.sh"

if grep -qi microsoft /proc/version; then log "WSL detectado"; else log "Linux nativo"; fi
# shellcheck disable=SC1091
source /etc/os-release
log "Sistema: $PRETTY_NAME"
case "$VERSION_ID" in
  20.04|22.04) ;;
  *) warn "PetaLinux 2024.2 suporta oficialmente Ubuntu 20.04/22.04 (o build pode funcionar, mas sem garantia)";;
esac

[[ "$(readlink -f /bin/sh)" == *bash ]] || warn "/bin/sh não é bash (corrija: sudo dpkg-reconfigure dash)"
case "$PROJECT_DIR" in
  /mnt/*) die "PROJECT_DIR não pode ficar em /mnt/c (NTFS). Use um caminho em ~/";;
esac

log "Disco livre e memória:"
df -h "$HOME" | tail -n1
free -g | sed -n '1,2p'

for t in unzip sfdisk mdir debugfs dtc; do
  command -v "$t" > /dev/null || warn "ferramenta ausente: $t (sudo apt install -y unzip fdisk mtools e2fsprogs device-tree-compiler)"
done

if [[ -f "$PETALINUX_SETTINGS" ]]; then log "settings.sh OK: $PETALINUX_SETTINGS"; else warn "settings.sh ausente: $PETALINUX_SETTINGS"; fi
if [[ -f "$XSA_FILE" ]]; then log "XSA OK: $XSA_FILE"; else warn "XSA ausente: $XSA_FILE"; fi
log "Verificação concluída"
