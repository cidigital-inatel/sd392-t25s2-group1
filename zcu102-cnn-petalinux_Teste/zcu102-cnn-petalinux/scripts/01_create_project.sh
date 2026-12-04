#!/usr/bin/env bash
# Cria o projeto PetaLinux (template zynqMP) e importa o XSA sem abrir o menu.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

[[ -f "$XSA_FILE" ]] || die "XSA não encontrado: $XSA_FILE"
load_petalinux

if [[ -d "$PROJECT_DIR/project-spec" ]]; then
  log "Projeto já existe: $PROJECT_DIR"
else
  log "Criando projeto $PROJECT_NAME"
  (cd "$(dirname "$PROJECT_DIR")" && petalinux-create project --template zynqMP --name "$PROJECT_NAME")
fi

# A pasta de hardware deve conter apenas um .xsa
mkdir -p "$PROJECT_DIR/hw"
find "$PROJECT_DIR/hw" -maxdepth 1 -name '*.xsa' ! -name "$(basename "$XSA_FILE")" -delete
cp -f "$XSA_FILE" "$PROJECT_DIR/hw/"

log "Importando hardware (--silentconfig)"
(cd "$PROJECT_DIR" && petalinux-config --get-hw-description="$PROJECT_DIR/hw" --silentconfig)
log "Pronto. Próximo passo: scripts/02_configure.sh"
