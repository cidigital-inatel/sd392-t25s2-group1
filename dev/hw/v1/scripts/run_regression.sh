#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
repo=$(cd "$root/../../.." && pwd)
for tool in python3 xvlog xelab xsim; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done
output=${NPU_REGRESSION_DIR:-"$root/build/integration/regression"}
mkdir -p "$output"
output=$(cd "$output" && pwd)
cd "$output"
xvlog "$root"/rtl/*.v
xvlog -sv "$root/tb/instruction_fetch_tb.v" "$root/tb/instruction_decoder_tb.v" \
    "$root/tb/fetch_decoder_top_tb.v" "$root/tb/tb_backpressure.v" \
    "$root/tb/tb_mover_packets.sv" "$root/tb/tb_npu_ctrl.v" \
    "$root/tb/tb_sched_disp.sv" "$root/tb/mock_fetch.sv" "$root/tb/mock_unit.sv" \
    "$root/tb/npu_tile_tb.sv" "$root/tb/tb_npu_system_axi.sv"

for top in instruction_fetch_tb instruction_decoder_tb fetch_decoder_top_tb \
    tb_dpu_data_mover tb_mover_packets tb_npu_ctrl tb_sched_disp npu_tile_tb tb_npu_system_axi; do
    xelab --mt off "$top" -s "${top}_regression"
    xsim "${top}_regression" -runall -log "${top}.log"
    case "$top" in
        tb_dpu_data_mover) marker='TESTE BACKPRESSURE PASSOU!' ;;
        tb_sched_disp) marker='RESULTADO: PASS' ;;
        npu_tile_tb) marker='PASS NPU tile' ;;
        tb_npu_system_axi) marker='PASS NPU system' ;;
        *) marker='PASS:' ;;
    esac
    grep -Fq "$marker" "${top}.log" || { echo "$top did not report success" >&2; exit 1; }
    echo "PASS regression: $top"
done
NPU_MODEL_SIM_DIR="$output/v0-model" bash "$root/scripts/simulate_v0_conv.sh"
python3 -m unittest discover -s "$repo/dev/sw/v1/tests" -v
echo "PASS regression: all NPU v1 checks"
