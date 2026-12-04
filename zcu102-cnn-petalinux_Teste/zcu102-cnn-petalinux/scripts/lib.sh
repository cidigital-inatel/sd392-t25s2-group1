#!/usr/bin/env bash
# Funções comuns. Use: source "$(dirname "$0")/lib.sh"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export REPO_ROOT

# shellcheck source=../config.env
source "$REPO_ROOT/config.env"
# shellcheck disable=SC1091
[[ -f "$REPO_ROOT/config.local.env" ]] && source "$REPO_ROOT/config.local.env"

log()  { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[AVISO]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[ERRO]\033[0m %s\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

load_petalinux() {
  [[ -f "$PETALINUX_SETTINGS" ]] || die "settings.sh não encontrado: $PETALINUX_SETTINGS (ajuste config.env)"
  set +u
  # shellcheck disable=SC1090
  source "$PETALINUX_SETTINGS" > /dev/null
  set -u
  command -v petalinux-build > /dev/null || die "ambiente PetaLinux não foi carregado"
  log "PetaLinux ${PETALINUX_VER:-?} carregado"
}

require_project() {
  [[ -d "$PROJECT_DIR/project-spec" ]] || die "projeto não encontrado em $PROJECT_DIR (rode scripts/01_create_project.sh)"
}
