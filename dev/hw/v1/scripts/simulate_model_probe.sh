#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: bash $0 /path/to/probe-output-or-vector-stream [/path/to/capture.hex]" >&2
    exit 2
fi
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
vectors=$(realpath "$1")
if [[ -d "$vectors" ]]; then
    terms=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["k"])' "$vectors/probe.json")
    args=(-testplusarg "vectors=$vectors/probe" -testplusarg "terms=$terms")
else
    args=(-testplusarg "stream=$vectors")
fi
if [[ $# == 2 ]]; then
    args+=(-testplusarg "capture=$(realpath -m "$2")")
fi
output=${NPU_MODEL_SIM_DIR:-"$root/build/integration/model-probe"}
mkdir -p "$output"
cd "$output"

xvlog "$root"/rtl/*.v
xvlog -sv "$root/tb/tb_model_conv_system.sv"
xelab tb_model_conv_system -s tb_model_conv_system_sim
xsim tb_model_conv_system_sim "${args[@]}" -runall -log tb_model_conv_system.log
grep -Fq 'PASS model convolution:' tb_model_conv_system.log
