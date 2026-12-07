#!/usr/bin/env python3
"""Generate independent INT8 convolution reductions for the PE testbench."""

from pathlib import Path
from random import Random


def main() -> None:
    rng = Random(392)
    # NCHW input: one 4x4 image with two channels; two 3x3 output filters.
    image = [[[rng.randint(-128, 127) for _ in range(4)] for _ in range(4)]
             for _ in range(2)]
    weights = [[[[rng.randint(-128, 127) for _ in range(3)] for _ in range(3)]
                for _ in range(2)] for _ in range(2)]
    image[0][0][0], image[1][3][3] = -128, 127
    weights[0][0][0][0], weights[1][1][2][2] = -128, 127

    pairs = []
    results = []
    for out_channel in range(2):
        for out_y in range(2):
            for out_x in range(2):
                total = 0
                for in_channel in range(2):
                    for ky in range(3):
                        for kx in range(3):
                            activation = image[in_channel][out_y + ky][out_x + kx]
                            weight = weights[out_channel][in_channel][ky][kx]
                            total += activation * weight
                            pairs.append(((activation & 0xff) << 8) | (weight & 0xff))
                results.append(total)

    Path("pe_conv_pairs.mem").write_text("".join(f"{pair:04x}\n" for pair in pairs))
    Path("pe_conv_expected.mem").write_text(
        "".join(f"{value & 0xffffffff:08x}\n" for value in results)
    )


if __name__ == "__main__":
    main()
