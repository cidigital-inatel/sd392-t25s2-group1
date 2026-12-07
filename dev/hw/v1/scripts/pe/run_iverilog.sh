#!/usr/bin/env bash
set -euo pipefail

pe_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
iverilog_bin=${IVERILOG:-iverilog}
vvp_bin=${VVP:-vvp}
iverilog_args=()
vvp_args=()
if [[ -n ${IVERILOG_BASE:-} ]]; then
    iverilog_args=(-B "$IVERILOG_BASE")
    vvp_args=(-M "$IVERILOG_BASE")
fi
if [[ -n ${PE_SIM_DIR:-} ]]; then
    mkdir -p "$PE_SIM_DIR"
    sim_dir=$(cd "$PE_SIM_DIR" && pwd)
else
    sim_dir=$(mktemp -d "${TMPDIR:-/tmp}/pe-iverilog.XXXXXXXX")
    trap 'rm -rf "$sim_dir"' EXIT
fi
for tool in python3 "$iverilog_bin" "$vvp_bin"; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done
cd "$sim_dir"
python3 "$pe_dir/tb/generate_pe_conv_vectors.py"
# Check the synthesizable PE independently in Verilog-2005 mode.
"$iverilog_bin" -g2005 "${iverilog_args[@]}" -s processing_element -t null \
    "$pe_dir/rtl/processing_element.v"
for tb in tb_processing_element tb_processing_element_random tb_processing_element_conv; do
    "$iverilog_bin" -g2012 "${iverilog_args[@]}" -s "$tb" -o "$tb.vvp" \
        "$pe_dir/rtl/processing_element.v" "$pe_dir/tb/$tb.sv"
    "$vvp_bin" "${vvp_args[@]}" "$tb.vvp"
done
echo "All PE Icarus tests passed."
