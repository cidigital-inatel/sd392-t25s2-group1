#!/usr/bin/env bash
# Compila o projeto. O log é salvo em logs/build.log.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
load_petalinux
require_project

mkdir -p "$REPO_ROOT/logs"
log "Iniciando petalinux-build (pode levar de 1 a 3 horas na primeira vez)"
(cd "$PROJECT_DIR" && petalinux-build "$@") 2>&1 | tee "$REPO_ROOT/logs/build.log"
log "Build concluído"
