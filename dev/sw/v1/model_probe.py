#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Verify a quantized tile from the first ONNX Conv in RTL or on the board."""

import argparse
import hashlib
import json
import statistics
from pathlib import Path

from npu_tile import MAX_K, device_tile, encode, reference


def save_mem(path, values, digits):
    mask = (1 << (digits * 4)) - 1
    path.write_text("".join(f"{int(value) & mask:0{digits}x}\n" for value in values))


def load_first_conv(model_file, image_file):
    import numpy as np
    import onnx
    from onnx import helper, numpy_helper
    from yolo.pcb_yolo import load_image, preprocess

    model = onnx.load(model_file)
    graph = model.graph
    initializers = {value.name: value for value in graph.initializer}
    inputs = [value for value in graph.input if value.name not in initializers]
    if len(inputs) != 1:
        raise ValueError("Expected one image input")
    image_input = inputs[0]
    shape = [dim.dim_value for dim in image_input.type.tensor_type.shape.dim]
    if len(shape) != 4 or shape[:2] != [1, 3] or min(shape[2:]) <= 0:
        raise ValueError(f"Expected static [1,3,H,W], got {shape}")
    node = next((n for n in graph.node if n.op_type == "Conv" and n.input[0] == image_input.name), None)
    if node is None or node.input[1] not in initializers:
        raise ValueError("Expected a Conv directly on the image with constant weights")

    attrs = {attr.name: helper.get_attribute_value(attr) for attr in node.attribute}
    if attrs.get("group", 1) != 1 or attrs.get("auto_pad", b"NOTSET") != b"NOTSET":
        raise ValueError("This probe supports a dense Conv with explicit pads")
    weights = numpy_helper.to_array(initializers[node.input[1]]).astype(np.float32)
    filters, channels, kh, kw = weights.shape
    k = channels * kh * kw
    if channels != 3 or filters < 4 or not 1 <= k <= MAX_K:
        raise ValueError(f"Cannot map the first four filters of shape {weights.shape}")
    sh, sw = attrs.get("strides", [1, 1])
    dh, dw = attrs.get("dilations", [1, 1])
    pt, pl, pb, pr = attrs.get("pads", [0, 0, 0, 0])
    height, width = shape[2:]
    oh = (height + pt + pb - (kh - 1) * dh - 1) // sh + 1
    ow = (width + pl + pr - (kw - 1) * dw - 1) // sw + 1
    if min(oh, ow) < 2:
        raise ValueError("First Conv has fewer than two rows or columns")

    tensor, _ = preprocess(load_image(image_file), (width, height))
    padded = np.pad(tensor[0], ((0, 0), (pt, pb), (pl, pr)))
    bias = np.zeros(filters, dtype=np.float32)
    if len(node.input) > 2 and node.input[2]:
        bias = numpy_helper.to_array(initializers[node.input[2]]).astype(np.float32)
    return node.name or node.output[0], padded, weights, bias, (oh, ow), (sh, sw), (dh, dw)


def quantize_filters(weights):
    import numpy as np

    flat = weights.reshape(len(weights), -1)
    scales = np.max(np.abs(flat), axis=1) / 127
    scales[scales == 0] = 1
    quantized = np.clip(np.rint(flat / scales[:, None]), -127, 127).astype(np.int32)
    return quantized, scales


def prepare(model_file, image_file, output):
    import numpy as np

    name, padded, weights, bias, (oh, ow), (sh, sw), (dh, dw) = load_first_conv(
        model_file, image_file
    )
    filters, channels, kh, kw = weights.shape
    k = channels * kh * kw
    y, x = (oh - 1) // 2, (ow - 1) // 2
    positions = [(y, x), (y, x + 1), (y + 1, x), (y + 1, x + 1)]
    patches = np.array([padded[:, iy*sh:iy*sh + kh*dh:dh, ix*sw:ix*sw + kw*dw:dw].reshape(k)
                        for iy, ix in positions])
    qweights, scales = quantize_filters(weights[:4])
    weights = weights[:4].reshape(4, k)
    u8 = np.clip(np.rint(patches * 255), 0, 255).astype(np.int32)
    left = (u8 - 128).tolist()
    right = qweights.T.tolist()
    payload = encode(left, right)
    raw = reference(left, right)
    correction = 128 * qweights.sum(axis=1)
    unsigned = u8 @ qweights.T
    if not np.array_equal(np.array(raw).reshape(4, 4) + correction, unsigned):
        raise ValueError("Zero-point compensation differs from UINT8 reference")

    bias = bias[:4]
    expected_float = patches @ weights.T + bias
    approx_float = unsigned * (scales / 255) + bias
    manifest = {
        "model_sha256": hashlib.sha256(model_file.read_bytes()).hexdigest(),
        "image_sha256": hashlib.sha256(image_file.read_bytes()).hexdigest(),
        "conv": name,
        "output_shape": [1, filters, oh, ow],
        "positions": positions,
        "filters": [0, 1, 2, 3],
        "k": k,
        "expected": raw,
        "max_abs_error_vs_fp32": float(np.max(np.abs(expected_float - approx_float))),
    }
    output.mkdir(parents=True, exist_ok=True)
    (output / "payload.bin").write_bytes(payload)
    (output / "probe.json").write_text(json.dumps(manifest, indent=2) + "\n")
    save_mem(output / "probe_beats.mem",
             (int.from_bytes(payload[i:i+8], "little") for i in range(0, len(payload), 8)), 16)
    save_mem(output / "probe_raw.mem", raw, 8)
    save_mem(output / "probe_unsigned.mem", unsigned.flat, 8)
    save_mem(output / "probe_correction.mem", correction, 8)
    print(json.dumps(manifest, indent=2))


def run_probe(directory, device_path, repeats):
    manifest = json.loads((directory / "probe.json").read_text())
    payload = (directory / "payload.bin").read_bytes()
    expected = tuple(manifest["expected"])
    if len(payload) != manifest["k"] * 8 or len(expected) != 16:
        raise ValueError("Invalid probe payload or manifest")
    samples = []
    with open(device_path, "rb", buffering=0) as device:
        for _ in range(repeats):
            results, timing_ms = device_tile(device, payload)
            if results != expected:
                raise RuntimeError(f"Unexpected accumulators: FPGA={results}, CPU={expected}")
            samples.append(timing_ms)
    p95 = sorted(samples)[(95 * len(samples) + 99) // 100 - 1]
    print(f"PASS {manifest['conv']} K={manifest['k']}, {repeats} tiles, "
          f"p50={statistics.median(samples):.3f} ms p95={p95:.3f} ms")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    build = modes.add_parser("prepare", help="generate INT8 vectors on the host")
    build.add_argument("model", type=Path)
    build.add_argument("image", type=Path)
    build.add_argument("output", type=Path)
    run = modes.add_parser("run", help="run vectors via the tile driver on the board")
    run.add_argument("directory", type=Path)
    run.add_argument("--device", default="/dev/npu_tile")
    run.add_argument("--repeat", type=int, default=20)
    args = parser.parse_args()
    try:
        if args.mode == "prepare":
            prepare(args.model, args.image, args.output)
        else:
            if args.repeat < 1:
                parser.error("--repeat must be positive")
            run_probe(args.directory, args.device, args.repeat)
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
