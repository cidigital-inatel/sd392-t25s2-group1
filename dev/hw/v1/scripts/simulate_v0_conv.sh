#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
for tool in python3 xvlog xelab xsim; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done
output=${NPU_MODEL_SIM_DIR:-"$root/build/integration/model-v0-conv"}
mkdir -p "$output"
cd "$output"
python3 "$root/tb/generate_v0_conv_vectors.py"
xvlog "$root"/rtl/*.v
xvlog -sv "$root/tb/tb_model_conv_system.sv"
xelab tb_model_conv_system -s tb_model_conv_system_sim
xsim tb_model_conv_system_sim -runall -log tb_model_conv_system.log
grep -Fq 'PASS model convolution:' tb_model_conv_system.log || {
    echo 'The v0 CNN convolution test did not report success' >&2
    exit 1
}
