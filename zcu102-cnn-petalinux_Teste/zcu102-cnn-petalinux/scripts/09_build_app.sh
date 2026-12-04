#!/usr/bin/env bash
# Compila as aplicações de app/ para ARM64 e copia os executáveis para a pasta TFTP.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

CROSS="${CROSS:-aarch64-linux-gnu-}"
command -v "${CROSS}gcc" > /dev/null || die "compilador ausente. Instale: sudo apt install -y gcc-aarch64-linux-gnu"

make -C "$REPO_ROOT/app" CROSS="$CROSS"

if [[ -d "$TFTP_DIR" ]]; then
  find "$REPO_ROOT/app" -maxdepth 1 -type f -perm -u+x ! -name '*.sh' -exec cp -f {} "$TFTP_DIR/" \;
  log "Executáveis copiados para $TFTP_DIR"
else
  warn "$TFTP_DIR não existe (rode scripts/06_tftp_setup.sh)"
fi
log "No Linux do QEMU: cd /tmp && tftp -g -r <programa> 10.0.2.2 && chmod +x <programa>"
