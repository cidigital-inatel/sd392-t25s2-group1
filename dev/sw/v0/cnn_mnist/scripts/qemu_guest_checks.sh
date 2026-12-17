#!/bin/sh
# Verificacoes DENTRO do Linux da ZCU102 ou do QEMU (rode como root: sudo -i).
#
# Uso:  sh qemu_guest_checks.sh [--qemu | --board]
#   --qemu   (padrao) Sem a PL: o probe do driver deve passar, a CNN em Python
#            deve acertar 1 e 3, e o self-test deve FALHAR por timeout.
#   --board  Com a PL (ZCU102): o self-test deve dar PASS e o servidor web deve
#            classificar pela FPGA.
#
# Script POSIX (busybox sh). Variaveis para teste fora do alvo: FS_ROOT, SHARE,
# KVER, DMESG_CMD, CONFIG_GZ, TEST_CMD, PORT.
MODE=qemu
case "${1:-}" in
    ""|--qemu) MODE=qemu ;;
    --board)   MODE=board ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *)         echo "uso: sh $0 [--qemu | --board]" >&2; exit 2 ;;
esac

FS_ROOT="${FS_ROOT:-}"
SHARE="${SHARE:-$FS_ROOT/usr/share/cnn-mnist}"
DEVNODE="$FS_ROOT/dev/cnn_mnist"
DMESG_CMD="${DMESG_CMD:-dmesg}"
CONFIG_GZ="${CONFIG_GZ:-$FS_ROOT/proc/config.gz}"
KVER="${KVER:-$(uname -r)}"
TEST_CMD="${TEST_CMD:-cnn-mnist-test}"
PORT="${PORT:-8080}"
PLBUS="$FS_ROOT/proc/device-tree/pl-bus"
PLATFORM="$FS_ROOT/sys/bus/platform"
PASSED=0
FAILED=0

pass() { printf 'PASS  %s\n' "$*"; PASSED=$((PASSED + 1)); }
fail() { printf 'FAIL  %s\n' "$*"; FAILED=$((FAILED + 1)); }
info() { printf 'INFO  %s\n' "$*"; }
# check "descricao" comando...
check() {
    description=$1
    shift
    if "$@" >/dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}

# eq "descricao" obtido esperado
eq() {
    if [ "$2" = "$3" ]; then pass "$1 = $2"; else fail "$1 = '$2' (esperado '$3')"; fi
}
# files_exist ARQUIVO...
files_exist() {
    for f in "$@"; do
        [ -f "$f" ] || return 1
    done
}

if [ -z "$FS_ROOT" ] && [ "$(id -u)" != 0 ]; then
    echo "AVISO: rode como root (sudo -i); o /dev/cnn_mnist tem permissao 0660." >&2
fi
echo "== modo: $MODE | kernel: $KVER"

echo "-- Driver e device tree"
if $DMESG_CMD 2>/dev/null | grep -q 'cnn_mnist_dma a0000000.dma: ready'; then
    pass "probe: $($DMESG_CMD 2>/dev/null | grep 'cnn_mnist_dma a0000000.dma: ready' | tail -n 1 | sed 's/^\[[^]]*\] *//')"
else
    fail "probe do driver nao chegou em 'ready'"
    $DMESG_CMD 2>/dev/null | grep -iE 'cnn|a0000000' | sed 's/^/        /'
fi
check "/dev/cnn_mnist existe (dispositivo de caractere)" test -c "$DEVNODE"
check "modulo em /lib/modules/$KVER/updates/cnn_mnist_dma.ko" \
    test -f "$FS_ROOT/lib/modules/$KVER/updates/cnn_mnist_dma.ko"
eq "DT: dma@a0000000 compatible" "$(tr -d '\000' < "$PLBUS/dma@a0000000/compatible" 2>/dev/null)" \
    "cidigital,cnn-mnist-dma-1.0"
eq "DT: dma reg (0xa0000000, 0x10000)" "$(od -An -tx1 < "$PLBUS/dma@a0000000/reg" 2>/dev/null | tr -d ' \n')" \
    "00000000a00000000000000000010000"
check "DT: gpio@a0010000 presente" test -d "$PLBUS/gpio@a0010000"
check "DT: reset-gpios no DMA" test -e "$PLBUS/dma@a0000000/reset-gpios"
eq "driver de a0000000.dma" \
    "$(basename "$(readlink "$PLATFORM/devices/a0000000.dma/driver" 2>/dev/null)" 2>/dev/null)" cnn_mnist_dma
eq "driver de a0010000.gpio" \
    "$(basename "$(readlink "$PLATFORM/devices/a0010000.gpio/driver" 2>/dev/null)" 2>/dev/null)" gpio-xilinx

echo "-- Configuracao do kernel"
for option in CONFIG_GPIOLIB=y CONFIG_GPIO_XILINX=y CONFIG_DEVTMPFS=y; do
    if zcat "$CONFIG_GZ" 2>/dev/null | grep -q "^$option\$"; then pass "kernel: $option"; else fail "kernel: $option"; fi
done
zone_dma=$(zcat "$CONFIG_GZ" 2>/dev/null | grep -E 'ZONE_DMA( |=)' | head -n 1)
case "$zone_dma" in
    *"is not set"*) info "$zone_dma: sem ZONE_DMA, a mascara de DMA do driver precisa ter 32 bits" ;;
    *)              info "ZONE_DMA: ${zone_dma:-nao informado}" ;;
esac

echo "-- Aplicacao instalada"
check "web.py, infer.py, cpu_cnn.py e index.html" \
    files_exist "$SHARE/web.py" "$SHARE/infer.py" "$SHARE/cpu_cnn.py" "$SHARE/index.html"
check "vetores 1_0.bin e 3_0.bin" files_exist "$SHARE/vectors/1_0.bin" "$SHARE/vectors/3_0.bin"
eq "arquivos de pesos (.mem)" "$(find "$SHARE/weights" -name '*.mem' 2>/dev/null | wc -l | tr -d ' ')" 16
if command -v systemctl >/dev/null 2>&1 && [ -z "$FS_ROOT" ]; then
    info "cnn-mnist-web.service: $(systemctl is-enabled cnn-mnist-web 2>/dev/null)"
fi

echo "-- CNN em Python (pesos e aritmetica em ponto fixo da imagem)"
if SHARE="$SHARE" python3 - <<'PY'
import os, sys
from pathlib import Path
share = os.environ["SHARE"]
sys.path.insert(0, share)
from cpu_cnn import CpuCnn
cnn = CpuCnn(Path(share) / "weights")
ok = True
for name, expected in (("1_0.bin", 1), ("3_0.bin", 3)):
    got = cnn.predict((Path(share) / "vectors" / name).read_bytes())
    print("      %s esperado %d obtido %d" % (name, expected, got))
    ok = ok and got == expected
sys.exit(0 if ok else 1)
PY
then pass "CNN em Python classifica 1 e 3 (iguais aos da simulacao RTL)"; else fail "CNN em Python"; fi

echo "-- Self-test do dispositivo"
out=$($TEST_CMD --self-test 2>&1)
rc=$?
echo "$out" | sed 's/^/      /'
if [ "$MODE" = board ]; then
    if [ "$rc" -eq 0 ] && echo "$out" | grep -q PASS; then pass "self-test PASS (classes 1, 3, 1, 3)"; else fail "self-test na placa"; fi
else
    if [ "$rc" -ne 0 ] && echo "$out" | grep -qiE 'timed out|110'; then
        pass "self-test falhou por timeout (esperado sem a PL)"
    else
        fail "self-test sem a PL deveria falhar por timeout (rc=$rc)"
    fi
fi

echo "-- Servidor web"
if [ -z "$FS_ROOT" ] && [ "$PORT" = 8080 ] &&
   command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet cnn-mnist-web; then
    info "testando o servidor web ja iniciado"
else
    python3 "$SHARE/web.py" --host 127.0.0.1 --port "$PORT" --device "$DEVNODE" >/dev/null 2>&1 &
    WEB_PID=$!
    trap 'kill "$WEB_PID" 2>/dev/null || true' EXIT
    sleep 2
fi
if SHARE="$SHARE" PORT="$PORT" MODE="$MODE" python3 - <<'PY'
import json, os, sys, urllib.request, urllib.error
from pathlib import Path
base = "http://127.0.0.1:%s" % os.environ["PORT"]
try:
    health = json.loads(urllib.request.urlopen(base + "/health", timeout=5).read())
except Exception as error:
    print("      /health falhou: %s" % error); sys.exit(1)
print("      /health -> %s" % health)
pixels = list((Path(os.environ["SHARE"]) / "vectors" / "3_0.bin").read_bytes())
request = urllib.request.Request(base + "/api/predict", json.dumps({"pixels": pixels}).encode(),
                                 {"Content-Type": "application/json"})
try:
    reply = json.loads(urllib.request.urlopen(request, timeout=10).read()); status = 200
except urllib.error.HTTPError as error:
    reply = json.loads(error.read()); status = error.code
print("      /api/predict -> HTTP %d %s" % (status, json.dumps(reply)[:120]))
if os.environ["MODE"] == "board":
    passed = (status == 200 and health.get("device_present")
              and reply.get("cpu", {}).get("prediction") == 3
              and reply.get("prediction") == 3)
    sys.exit(0 if passed else 1)
# Sem a PL: a CPU responde e a FPGA devolve 503 (indisponivel).
sys.exit(0 if status == 503 and reply.get("cpu", {}).get("prediction") == 3 else 1)
PY
then
    if [ "$MODE" = board ]; then pass "web: CPU e FPGA classificam 3"; else pass "web: CPU classifica 3 e a FPGA aparece indisponivel (503)"; fi
else
    fail "servidor web"
fi
echo
echo "Resumo: $PASSED PASS, $FAILED FAIL"
[ "$FAILED" -eq 0 ]
