#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Run every INT8 tile of the first YOLO convolution on /dev/npu_tile."""

import argparse
import hashlib
import json
import statistics
import struct
from pathlib import Path
from time import perf_counter

from npu_tile import BEAT, MAX_K, device_tile

ACCUMULATORS = struct.Struct("<16i")
TILE = 4


def prepare(model_file, image_file, directory):
    import numpy as np
    from model_probe import load_first_conv, quantize_filters

    name, padded, weights, bias, (height, width), (sh, sw), (dh, dw) = load_first_conv(
        model_file, image_file
    )
    filters, channels, kh, kw = weights.shape
    terms = channels * kh * kw
    qweights, scales = quantize_filters(weights)
    filter_groups = (filters + TILE - 1) // TILE
    position_groups = (width + TILE - 1) // TILE
    lanes = TILE * filter_groups
    positions = TILE * position_groups
    qweights = np.pad(qweights, ((0, lanes - filters), (0, 0)))
    weights_by_tile = qweights.reshape(filter_groups, TILE, terms).transpose(0, 2, 1)
    activations = np.rint(padded * 255).astype(np.int32) - 128
    windows = np.lib.stride_tricks.sliding_window_view(
        activations, ((kh - 1) * dh + 1, (kw - 1) * dw + 1), axis=(1, 2)
    )
    windows = windows[:, ::sh, ::sw, ::dh, ::dw].transpose(1, 2, 0, 3, 4)
    if windows.shape[:2] != (height, width):
        raise ValueError(f"Unexpected window geometry {windows.shape}")

    directory.mkdir(parents=True, exist_ok=True)
    digest = hashlib.sha256()
    outputs = hashlib.sha256()
    with (directory / "tiles.bin").open("wb") as output:
        for row in windows:
            pixels = np.pad(row.reshape(width, terms), ((0, positions - width), (0, 0)))
            pixels_by_tile = pixels.reshape(position_groups, TILE, terms).transpose(0, 2, 1)
            payloads = np.empty((position_groups, filter_groups, terms, BEAT.size), dtype=np.int8)
            payloads[..., :TILE] = pixels_by_tile[:, None]
            payloads[..., TILE:] = weights_by_tile[None, :]
            golden = (pixels @ qweights.T).reshape(position_groups, TILE, filter_groups, TILE)
            golden = golden.transpose(0, 2, 1, 3).astype("<i4", copy=False)
            for payload, result in zip(payloads.reshape(-1, terms * BEAT.size),
                                       golden.reshape(-1, TILE * TILE)):
                accumulators = result.tobytes()
                record = payload.tobytes() + accumulators
                output.write(record)
                digest.update(record)
                outputs.update(accumulators)

    metadata = {
        "format": 1,
        "model_sha256": hashlib.sha256(model_file.read_bytes()).hexdigest(),
        "image_sha256": hashlib.sha256(image_file.read_bytes()).hexdigest(),
        "tiles_sha256": digest.hexdigest(),
        "accumulators_sha256": outputs.hexdigest(),
        "conv": name,
        "shape": [1, filters, height, width],
        "k": terms,
        "input_zero_point": -128,
        "dequantization_scales": (scales / 255).tolist(),
        "bias_fp32": bias.tolist(),
        "zero_point_correction": (128 * qweights[:filters].sum(axis=1)).tolist(),
    }
    (directory / "conv.json").write_text(json.dumps(metadata, indent=2) + "\n")
    print(f"{name}: {height}x{width}x{filters}, K={terms}, "
          f"{height * position_groups * filter_groups:,} tiles")


def layout(directory):
    manifest = json.loads((directory / "conv.json").read_text())
    batch, filters, height, width = manifest["shape"]
    terms = manifest["k"]
    if manifest["format"] != 1 or batch != 1 or min(filters, height, width) < 1 or not 1 <= terms <= MAX_K:
        raise ValueError("Invalid benchmark manifest")
    positions = (width + TILE - 1) // TILE
    channels = (filters + TILE - 1) // TILE
    input_bytes = terms * BEAT.size
    record_bytes = input_bytes + ACCUMULATORS.size
    path = directory / "tiles.bin"
    if path.stat().st_size != height * positions * channels * record_bytes:
        raise ValueError("Invalid tile stream size")
    return manifest, path, input_bytes, record_bytes, positions * channels


def run(directory, device_path, rows=None, output=None):
    manifest, path, input_bytes, record_bytes, tiles_per_row = layout(directory)
    _, filters, height, width = manifest["shape"]
    row_limit = height if rows is None else rows
    if not 1 <= row_limit <= height:
        raise ValueError(f"--rows must be in 1..{height}")
    if output is not None and row_limit != height:
        raise ValueError("--output requires all output rows")
    tile_count = row_limit * tiles_per_row
    captured = bytearray() if output is not None else None
    samples = []
    digest = hashlib.sha256()
    start = perf_counter()
    with path.open("rb") as vectors, open(device_path, "rb", buffering=0) as device:
        for index in range(tile_count):
            record = vectors.read(record_bytes)
            if len(record) != record_bytes:
                raise ValueError("Truncated tile stream")
            payload, golden = record[:input_bytes], record[input_bytes:]
            result, ms = device_tile(device, payload)
            actual = ACCUMULATORS.pack(*result)
            if actual != golden:
                expected = ACCUMULATORS.unpack(golden)
                raise RuntimeError(f"Tile {index}: FPGA={result}, expected={expected}")
            if captured is not None:
                captured.extend(actual)
            samples.append(ms)
            digest.update(record)
    elapsed = perf_counter() - start
    if row_limit == height and digest.hexdigest() != manifest["tiles_sha256"]:
        raise ValueError("Full tile stream SHA-256 mismatch")
    if captured is not None:
        output.write_bytes(captured)
        print(f"Saved {len(captured)} bytes of FPGA accumulators to {output}")
    p95 = sorted(samples)[(95 * tile_count + 99) // 100 - 1]
    print(f"PASS {manifest['conv']} rows={row_limit}/{height}, "
          f"tiles={tile_count}, valid_outputs={row_limit * width * filters}")
    throughput = (row_limit * width * filters * manifest["k"]) / elapsed / 1e6
    print(f"ioctl p50={statistics.median(samples):.3f} ms p95={p95:.3f} ms "
          f"wall={elapsed:.3f} s, effective={throughput:.1f} MMAC/s, "
          f"compared={tile_count * TILE * TILE} accumulators")


def sim_vectors(directory, path, selected_rows):
    manifest, source, input_bytes, record_bytes, tiles_per_row = layout(directory)
    height = manifest["shape"][2]
    rows = sorted(set(selected_rows if selected_rows else [0, height - 1]))
    if not all(0 <= row < height for row in rows):
        raise ValueError(f"Simulation row indices must be in 0..{height - 1}")
    with source.open("rb") as stream, path.open("w") as output:
        output.write(f"{manifest['k']} {tiles_per_row * len(rows)}\n")
        for row in rows:
            stream.seek(row * tiles_per_row * record_bytes)
            for _ in range(tiles_per_row):
                record = stream.read(record_bytes)
                for index in range(0, input_bytes, BEAT.size):
                    word = int.from_bytes(record[index:index + BEAT.size], "little")
                    output.write(f"{word:016x}\n")
                for value in ACCUMULATORS.unpack_from(record, input_bytes):
                    output.write(f"{value & 0xffffffff:08x}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    prep = modes.add_parser("prepare", help="generate all FPGA jobs on a host with ONNX and NumPy")
    prep.add_argument("model", type=Path)
    prep.add_argument("image", type=Path)
    prep.add_argument("directory", type=Path)
    board = modes.add_parser("run", help="verify the first convolution on the board")
    board.add_argument("directory", type=Path)
    board.add_argument("--device", default="/dev/npu_tile")
    board.add_argument("--rows", type=int, help="limit the test to the first N output rows")
    board.add_argument("--output", type=Path, help="save complete INT32 tile output for hybrid inference")
    sim = modes.add_parser("sim-vectors", help="export selected rows as XSim input")
    sim.add_argument("directory", type=Path)
    sim.add_argument("output", type=Path)
    selection = sim.add_mutually_exclusive_group()
    selection.add_argument("--row", type=int, action="append")
    selection.add_argument("--all-rows", action="store_true")
    args = parser.parse_args()
    try:
        if args.mode == "prepare":
            prepare(args.model, args.image, args.directory)
        elif args.mode == "run":
            run(args.directory, args.device, args.rows, args.output)
        else:
            rows = range(layout(args.directory)[0]["shape"][2]) if args.all_rows else args.row
            sim_vectors(args.directory, args.output, rows)
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
