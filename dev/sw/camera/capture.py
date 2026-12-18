#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Capture one 640x480 RGB565 frame from the OV7670 in the PL."""

import argparse
import json
import math
import os
from statistics import median
from time import perf_counter

from PIL import Image

WIDTH = 640
HEIGHT = 480
FRAME_BYTES = WIDTH * HEIGHT * 2


def capture_frame(device="/dev/ov7670-frame"):
    fd = os.open(device, os.O_RDONLY)
    try:
        raw = os.read(fd, FRAME_BYTES)
    finally:
        os.close(fd)
    if len(raw) != FRAME_BYTES:
        raise OSError(f"Quadro incompleto: {len(raw)} de {FRAME_BYTES} bytes")
    return Image.frombytes("RGB", (WIDTH, HEIGHT), raw, "raw", "BGR;16")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", default="/dev/ov7670-frame")
    parser.add_argument("--output", required=True)
    parser.add_argument("--repeat", type=int, default=1,
                        help="Número de capturas. Salva apenas a última.")
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat deve ser positivo")
    samples = []
    try:
        for _ in range(args.repeat):
            start = perf_counter()
            frame = capture_frame(args.device)
            samples.append((perf_counter() - start) * 1000)
        frame.save(args.output)
        print(json.dumps({"device": str(args.device), "frames": len(samples),
                          "bytes_per_frame": FRAME_BYTES,
                          "capture_rgb_p50_ms": round(median(samples), 3),
                          "capture_rgb_p95_ms": round(sorted(samples)[math.ceil(len(samples) * .95) - 1], 3)}))
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
