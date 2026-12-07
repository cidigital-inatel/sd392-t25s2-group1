#!/usr/bin/env python3
"""Map four real v0 CNN input windows and its first-layer filters to the tile."""

from pathlib import Path


def read_hex(path, count):
    values = [int(word, 16) for word in path.read_text().split()]
    if len(values) != count or any(value < 0 or value > 255 for value in values):
        raise ValueError(f"{path}: expected {count} bytes")
    return values


def signed(value):
    return value if value < 128 else value - 256


def main():
    repo = Path(__file__).resolve().parents[4]
    hw = repo / "dev/hw/v0/src"
    image = read_hex(hw / "tb/cnn_mnist/1_0.mem", 28 * 28)
    weights = [
        [signed(value) for value in read_hex(hw / f"rtl/cnn_mnist/conv1_weight_{i}.mem", 25)]
        for i in range(1, 4)
    ]
    weights.append([0] * 25)  # The tile has four output columns; v0 has three filters.
    positions = ((5, 16), (6, 14), (9, 14), (12, 12))
    patches = [
        [image[(y + dy) * 28 + x + dx] for dy in range(5) for dx in range(5)]
        for y, x in positions
    ]

    # The v0 image is UINT8 while the v1 tile is INT8. Send pixel - 128,
    # then compensate each result by 128 * sum(weights) in the reference.
    beats = []
    for k in range(25):
        lanes = [(patch[k] - 128) & 0xff for patch in patches]
        lanes += [weight[k] & 0xff for weight in weights]
        beats.append(int.from_bytes(bytes(lanes), "little"))

    raw = [sum((pixel - 128) * weight for pixel, weight in zip(patch, filt))
           for patch in patches for filt in weights]
    expected_u8 = [sum(pixel * weight for pixel, weight in zip(patch, filt))
                   for patch in patches for filt in weights]
    correction = [128 * sum(filt) for filt in weights]
    if any(value + correction[i % 4] != expected_u8[i] for i, value in enumerate(raw)):
        raise AssertionError("UINT8 zero-point correction mismatch")

    def write(name, values, digits):
        mask = (1 << (digits * 4)) - 1
        Path(name).write_text("".join(f"{value & mask:0{digits}x}\n" for value in values))

    write("v0_conv_beats.mem", beats, 16)
    write("v0_conv_raw.mem", raw, 8)
    write("v0_conv_unsigned.mem", expected_u8, 8)
    write("v0_conv_correction.mem", correction, 8)
    print("Generated four 5x5 windows with the three trained v0 CNN filters")


if __name__ == "__main__":
    main()
