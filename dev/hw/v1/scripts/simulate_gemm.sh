#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$root/build/gemm-sim"
cd "$root/build/gemm-sim"
python3 "$root/tb/generate_gemm.py"
xvlog "$root"/rtl/*.v
xvlog -sv "$root/tb/tb_npu_system_axi.sv"
xelab --mt 2 tb_npu_system_axi -generic_top GEMM=1 -s gemm_system
xsim gemm_system -runall -log gemm.log
grep -Fq 'PASS GEMM16 system' gemm.log
grep -Fq 'PASS NPU system' gemm.log
