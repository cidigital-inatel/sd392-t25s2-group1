#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run a supported graph on a prepared FP32 tensor, independently of the PCB UI."""
import argparse
import json
from pathlib import Path

import numpy as np

from gemm_runtime import GemmSession


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("input", type=Path, help="Preprocessed FP32 .npy tensor")
    parser.add_argument("output", type=Path, help="New .npy output tensor")
    parser.add_argument("--device", default="/dev/npu_tile")
    parser.add_argument("--backend", choices=("npu", "emulate"), default="npu")
    parser.add_argument("--profile", action="store_true")
    args = parser.parse_args()
    if args.device == "emulate" and args.backend == "npu":
        parser.error("Use --backend emulate for emulation")
    if args.output.suffix != ".npy" or args.input.suffix != ".npy" or args.output.exists():
        parser.error("Use .npy tensors and a new output path")
    try:
        x = np.load(args.input, allow_pickle=False)
        session = GemmSession(args.model, "emulate" if args.backend == "emulate" else args.device)
        y, = session.run([session.output_name], {session.input_name: x}, profile=args.profile)
        if args.backend == "npu" and not session.stats["pl_macs"]:
            raise ValueError("No matrix work reached the NPU")
        with args.output.open("xb") as stream:
            np.save(stream, y, allow_pickle=False)
        print(json.dumps(dict(backend=args.backend, model_sha256=session.model_sha256,
                              output_shape=y.shape, compute=session.stats), indent=2))
    except (OSError, ValueError, ImportError) as exc:
        parser.exit(1, f"{exc}\n")


if __name__ == "__main__":
    main()
