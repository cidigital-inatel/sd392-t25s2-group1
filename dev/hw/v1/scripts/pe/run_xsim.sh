#!/usr/bin/env bash
set -euo pipefail

pe_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
if [[ -n ${PE_SIM_DIR:-} ]]; then
    mkdir -p "$PE_SIM_DIR"
    sim_dir=$(cd "$PE_SIM_DIR" && pwd)
else
    sim_dir=$(mktemp -d "${TMPDIR:-/tmp}/pe-xsim.XXXXXXXX")
    trap 'rm -rf "$sim_dir"' EXIT
fi
for tool in python3 xvlog xelab xsim; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done
cd "$sim_dir"
python3 "$pe_dir/tb/generate_pe_conv_vectors.py"
xvlog "$pe_dir/rtl/processing_element.v"
xvlog -sv "$pe_dir/tb/tb_processing_element.sv" \
    "$pe_dir/tb/tb_processing_element_random.sv" \
    "$pe_dir/tb/tb_processing_element_conv.sv"

for tb in tb_processing_element tb_processing_element_random tb_processing_element_conv; do
    xelab "$tb" -s "${tb}_sim"
    xsim "${tb}_sim" -runall -log "${tb}.log"
    if [[ "$tb" == tb_processing_element ]]; then
        marker='ALL TESTS PASSED (13)'
    else
        marker="PASS $tb:"
    fi
    grep -Fq "$marker" "${tb}.log" || { echo "$tb did not report success" >&2; exit 1; }
done
echo "All PE XSim tests passed."
