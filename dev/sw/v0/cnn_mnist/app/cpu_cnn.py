# SPDX-License-Identifier: Apache-2.0
"""CPU inference with the weights and fixed-point arithmetic of the v0 RTL."""


def signed(value, bits):
    midpoint = 1 << (bits - 1)
    return (value + midpoint) % (2 * midpoint) - midpoint


def read_weights(directory, name, count):
    values = (directory / name).read_text().split()
    if len(values) != count:
        raise ValueError(f"{name}: esperados {count} valores, encontrados {len(values)}")
    return tuple(signed(value, 8) for value in bytes(int(token, 16) for token in values))


def convolve(channels, width, kernels, biases, shift):
    # Both convolutions use valid 5 × 5 windows and 20-bit accumulators.
    output = [[] for _ in kernels]
    for row in range(width - 4):
        for column in range(width - 4):
            start = row * width + column
            window = [
                pixel
                for channel in channels
                for offset in range(start, start + 5 * width, width)
                for pixel in channel[offset:offset + 5]
            ]
            for feature_map, kernel, bias in zip(output, kernels, biases):
                accumulator = signed(sum(pixel * weight for pixel, weight in zip(window, kernel)), 20)
                feature_map.append(signed((accumulator >> shift) + bias, 12))
    return tuple(output)


def max_pool_relu(channels, width):
    return tuple([
        max(0, channel[i], channel[i + 1], channel[i + width], channel[i + width + 1])
        for row in range(0, width, 2)
        for i in range(row * width, (row + 1) * width, 2)
    ] for channel in channels)


class CpuCnn:
    def __init__(self, weights_dir):
        self.conv1 = tuple(read_weights(weights_dir, f"conv1_weight_{i}.mem", 25)
                           for i in range(1, 4))
        self.bias1 = read_weights(weights_dir, "conv1_bias.mem", 3)
        self.conv2 = tuple(
            tuple(weight
                  for channel in range(1, 4)
                  for weight in read_weights(weights_dir, f"conv2_weight_{output}{channel}.mem", 25))
            for output in range(1, 4)
        )
        self.bias2 = read_weights(weights_dir, "conv2_bias.mem", 3)
        dense = read_weights(weights_dir, "fc_weight.mem", 480)
        self.dense = tuple(dense[i:i + 48] for i in range(0, len(dense), 48))
        self.bias_dense = read_weights(weights_dir, "fc_bias.mem", 10)

    def predict(self, pixels):
        if len(pixels) != 784:
            raise ValueError("A imagem deve conter exatamente 784 pixels.")

        first = convolve((pixels,), 28, self.conv1, self.bias1, shift=8)
        second = convolve(max_pool_relu(first, 24), 12, self.conv2, self.bias2, shift=7)
        flattened = [value for channel in max_pool_relu(second, 8) for value in channel]
        # The dense layer extracts bits [18:7], and the comparator keeps the first tie.
        scores = [
            signed((sum(value * weight for value, weight in zip(flattened, weights)) + bias) >> 7, 12)
            for weights, bias in zip(self.dense, self.bias_dense)
        ]
        return max(range(len(scores)), key=scores.__getitem__)
