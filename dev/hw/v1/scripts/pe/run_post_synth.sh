#!/usr/bin/env bash
set -euo pipefail

pe_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
for tool in python3 vivado xvlog xelab xsim; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done
mkdir -p "${PE_NETLIST_DIR:-$pe_dir/build/pe/netlist}"
export PE_NETLIST_DIR="$(cd "${PE_NETLIST_DIR:-$pe_dir/build/pe/netlist}" && pwd)"
cd "$PE_NETLIST_DIR"
vivado -mode batch -source "$pe_dir/scripts/pe/write_netlist.tcl" -nojournal -log synth.log
python3 "$pe_dir/tb/generate_pe_conv_vectors.py"
# The functional netlist written by Vivado includes the glbl module.
xvlog -sv processing_element_netlist.v \
    "$pe_dir/tb/tb_processing_element.sv" "$pe_dir/tb/tb_processing_element_conv.sv"
for tb in tb_processing_element tb_processing_element_conv; do
    xelab -L unisims_ver "$tb" glbl -s "${tb}_post_synth"
    xsim "${tb}_post_synth" -testplusarg POST_SYNTH -runall -log "${tb}_post_synth.log"
    if [[ "$tb" == tb_processing_element ]]; then
        marker='ALL TESTS PASSED (13)'
    else
        marker="PASS $tb:"
    fi
    grep -Fq "$marker" "${tb}_post_synth.log" || { echo "$tb did not report success" >&2; exit 1; }
done
echo "All default PE post-synthesis functional tests passed."
