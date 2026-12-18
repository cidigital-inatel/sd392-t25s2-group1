#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Count ONNX Conv work and estimate traffic for the legacy ZCU102 4x4 INT8 ABI."""

import argparse
from math import prod
from pathlib import Path

import onnx
from onnx import helper

TILE = 4
MAX_K = 4096
BYTES_PER_TERM = 8
BYTES_PER_REPLY = 68


def ceil_div(value, divisor):
    return (value + divisor - 1) // divisor


def profile(model_path):
    graph = onnx.shape_inference.infer_shapes(onnx.load(model_path)).graph
    tensors = list(graph.input) + list(graph.value_info) + list(graph.output)
    shapes = {value.name: tuple(dim.dim_value for dim in value.type.tensor_type.shape.dim)
              for value in tensors}
    weights = {value.name: tuple(value.dims) for value in graph.initializer}
    layers = []
    for node in graph.node:
        if node.op_type != "Conv":
            continue
        label = node.name or node.output[0]
        output = shapes.get(node.output[0], ())
        weight = weights.get(node.input[1], ())
        if len(output) != 4 or len(weight) != 4 or not all(output) or not all(weight):
            raise ValueError(f"{label}: expected static 2D Conv and constant weights")
        batch, channels, height, width = output
        groups = next((helper.get_attribute_value(attr) for attr in node.attribute
                       if attr.name == "group"), 1)
        if channels != weight[0] or channels % groups:
            raise ValueError(f"{label}: invalid output channels or groups")
        positions = batch * height * width
        k = prod(weight[1:])
        blocks = ceil_div(positions, TILE) * ceil_div(channels // groups, TILE) * groups
        layers.append({
            "node": label,
            "shape": output,
            "k": k,
            "macs": positions * channels * k,
            "jobs": blocks * ceil_div(k, MAX_K),
            "tx": blocks * k * BYTES_PER_TERM,
            "rx": blocks * ceil_div(k, MAX_K) * BYTES_PER_REPLY,
        })
    if not layers:
        raise ValueError("No Conv layers found")
    return layers


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("--top", type=int, default=8, help="largest Conv layers by MAC count")
    args = parser.parse_args()
    if args.top < 0:
        parser.error("--top must be nonnegative")
    try:
        layers = profile(args.model)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")

    def show(layer):
        print(f'{layer["node"]:32s} {"x".join(map(str, layer["shape"])):18s} '
              f'{layer["k"]:5d} {layer["macs"]:14,d} {layer["jobs"]:10,d} '
              f'{layer["tx"]:14,d} {layer["rx"]:11,d}')

    print(f'{"Conv":32s} {"NCHW":18s} {"K":>5s} {"MACs":>14s} {"jobs":>10s} '
          f'{"TX bytes":>14s} {"RX bytes":>11s}')
    show(layers[0])
    for layer in sorted(layers[1:], key=lambda item: item["macs"], reverse=True)[:args.top]:
        show(layer)

    totals = {key: sum(layer[key] for layer in layers) for key in ("macs", "jobs", "tx", "rx")}
    print(f'{len(layers)} Conv, {totals["macs"]:,} MACs, {totals["jobs"]:,} jobs, '
          f'{totals["tx"]:,} TX bytes, {totals["rx"]:,} RX bytes')
    print("Estimates from the legacy A[4,K] x B[K,4] ABI, including tail padding.")
    print("Traffic excludes CPU copies and non-Conv operators. No board benchmark was run.")


if __name__ == "__main__":
    main()
