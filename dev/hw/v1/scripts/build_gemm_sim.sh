#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/detector-sim
verilator --cc --exe -O3 -Wno-fatal --Mdir build/detector-sim --top-module npu_gemm16 \
    rtl/processing_element.v rtl/npu_gemm16.v "$PWD/tb/gemm_stream.cpp"
make -j2 -C build/detector-sim -f Vnpu_gemm16.mk OPT_FAST="-O1" Vnpu_gemm16
