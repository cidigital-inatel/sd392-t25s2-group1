#!/usr/bin/env bash
# Prepara a pasta TFTP servida pelo QEMU (10.0.2.2) com as imagens do build.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
require_project

if [[ ! -d "$TFTP_DIR" ]]; then
  log "Criando $TFTP_DIR (sudo)"
  sudo mkdir -p "$TFTP_DIR"
  sudo chown "$USER" "$TFTP_DIR"
fi
for f in Image system.dtb rootfs.cpio.gz.u-boot image.ub; do
  if [[ -f "$PROJECT_DIR/images/linux/$f" ]]; then cp -f "$PROJECT_DIR/images/linux/$f" "$TFTP_DIR/"; else warn "ausente: $f"; fi
done
cp -f "$SCRIPT_DIR/target/qemu_inspect.sh" "$TFTP_DIR/" 2>/dev/null || true
ls -lh "$TFTP_DIR"
