#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Reference GEMM and Linux smoke test for the ZCU102 INT8 tile."""

import argparse
import ctypes
import fcntl
import random
import statistics
import struct
from time import perf_counter_ns

MAX_K = 4096
BEAT = struct.Struct("<8b")
RESULT = struct.Struct("<I16i")
JOB = struct.Struct("=QQII")
RUN = (1 << 30) | (JOB.size << 16) | (ord("N") << 8) | 0x20


def encode(left, right):
    """Serialize A[4,K] and B[K,4] in increasing K order."""
    k = len(right)
    if not 1 <= k <= MAX_K:
        raise ValueError(f"K must be in 1..{MAX_K}")
    if len(left) != 4 or any(len(row) != k for row in left) or any(len(row) != 4 for row in right):
        raise ValueError("Expected A[4,K] and B[K,4]")
    return b"".join(BEAT.pack(*(row[i] for row in left), *right[i]) for i in range(k))


def reference(left, right):
    return tuple(sum(a * b for a, b in zip(row, column))
                 for row in left for column in zip(*right))


def read_reply(reply):
    status, *values = RESULT.unpack(reply)
    if status != 0:
        raise RuntimeError(f"Tile status {status}")
    return tuple(values)


def device_tile(device, payload):
    k, extra = divmod(len(payload), BEAT.size)
    if extra or not 1 <= k <= MAX_K:
        raise ValueError("Invalid tile payload length")
    input_buffer = ctypes.create_string_buffer(payload, len(payload))
    reply = ctypes.create_string_buffer(RESULT.size)
    job = JOB.pack(ctypes.addressof(input_buffer), ctypes.addressof(reply), k, 0)
    start = perf_counter_ns()
    fcntl.ioctl(device, RUN, job)
    elapsed_ms = (perf_counter_ns() - start) / 1_000_000
    return read_reply(reply.raw), elapsed_ms


def test_case(k):
    rng = random.Random(392 + k)
    left = [[rng.randrange(-128, 128) for _ in range(k)] for _ in range(4)]
    right = [[rng.randrange(-128, 128) for _ in range(4)] for _ in range(k)]
    return left, right


def report_device(device, left, right, repeats):
    payload = encode(left, right)
    expected = reference(left, right)
    samples = []
    for _ in range(repeats):
        actual, elapsed_ms = device_tile(device, payload)
        if actual != expected:
            raise RuntimeError(f"K={len(right)} CPU={expected} FPGA={actual}")
        samples.append(elapsed_ms)
    p95 = sorted(samples)[(95 * len(samples) + 99) // 100 - 1]
    print(f"K={len(right):4d} PASS {repeats} transfers  p50={statistics.median(samples):.3f} ms  p95={p95:.3f} ms")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", help="Linux device for the FPGA test, e.g. /dev/npu_tile")
    parser.add_argument("--repeat", type=int, default=20, help="transfers per K, default 20")
    args = parser.parse_args()
    if args.repeat < 1:
        parser.error("--repeat must be positive")

    cases = (1, 13, MAX_K)
    try:
        if args.device:
            with open(args.device, "rb", buffering=0) as device:
                for k in cases:
                    report_device(device, *test_case(k), args.repeat)
        else:
            for k in cases:
                left, right = test_case(k)
                payload = encode(left, right)
                print(f"K={k:4d} CPU reference  TX={len(payload)} bytes  C[0,0]={reference(left, right)[0]}")
    except (OSError, RuntimeError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
