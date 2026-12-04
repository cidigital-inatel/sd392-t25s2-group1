#!/usr/bin/env bash
# Abre o menu do petalinux-config para os ajustes manuais.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
load_petalinux
require_project

cat <<'MSG'
Ajustes recomendados no menu:
  DTG Settings -> MACHINE_NAME                         = zcu102-rev1.0
  Image Packaging Configuration -> Root filesystem type = EXT4 (SD/eMMC/SATA/USB)
Salve ao sair (Esc Esc -> Yes).
MSG
read -r -p "Pressione Enter para abrir o menu..." _
(cd "$PROJECT_DIR" && petalinux-config)
