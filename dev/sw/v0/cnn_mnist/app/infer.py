# SPDX-License-Identifier: Apache-2.0
"""User-space interface to /dev/cnn_mnist (784 input bytes, one class byte)."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import struct

REQUEST = struct.Struct("=784sB3xI")
INFER_IOCTL = (3 << 30) | (REQUEST.size << 16) | (ord("N") << 8) | 1


def infer(pixels, device="/dev/cnn_mnist", timeout_ms=1000):
    pixels = bytes(pixels)
    if len(pixels) != 784:
        raise ValueError("A imagem deve conter exatamente 784 pixels de 8 bits.")
    if not 1 <= timeout_ms <= 5000:
        raise ValueError("Timeout deve estar entre 1 e 5000 ms.")
    request = bytearray(REQUEST.pack(pixels, 0, timeout_ms))
    with open(device, "r+b", buffering=0) as stream:
        fcntl.ioctl(stream.fileno(), INFER_IOCTL, request, True)
    prediction = REQUEST.unpack(request)[1]
    if prediction > 9:
        raise RuntimeError("O hardware retornou uma classe fora do intervalo 0–9.")
    return prediction


def load_pixels(path):
    path = Path(path)
    if path.suffix.lower() == ".mem":
        return bytes(int(value, 16) for value in path.read_text().split())
    if path.suffix.lower() in (".bin", ".raw"):
        return path.read_bytes()
    from PIL import Image
    with Image.open(path) as image:
        if image.size != (28, 28):
            raise ValueError("Para testar imagens conhecidas, forneca uma imagem 28x28.")
        return image.convert("L").tobytes()


def self_test(device, vectors_dir):
    results = []
    vectors_dir = Path(vectors_dir)
    for filename, expected in [("1_0.bin", 1), ("3_0.bin", 3)] * 2:
        prediction = infer((vectors_dir / filename).read_bytes(), device)
        results.append({"file": filename, "expected": expected, "obtained": prediction})
        if prediction != expected:
            raise RuntimeError(json.dumps(results))
    return results


def main():
    parser = argparse.ArgumentParser(description="Teste da CNN MNIST na ZCU102")
    parser.add_argument("image", nargs="?")
    parser.add_argument("--device", default=os.getenv("CNN_DEVICE", "/dev/cnn_mnist"))
    parser.add_argument("--expect", type=int, choices=range(10))
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--vectors", default=str(Path(__file__).parent / "vectors"))
    args = parser.parse_args()
    try:
        if args.self_test:
            print(json.dumps({"PASS": self_test(args.device, args.vectors)}))
        elif args.image:
            prediction = infer(load_pixels(args.image), args.device)
            print(json.dumps({"prediction": prediction}))
            if args.expect is not None and prediction != args.expect:
                parser.exit(1, "FAIL: classificacao diferente da esperada\n")
        else:
            parser.error("Informe uma imagem ou --self-test")
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(1, f"Falha ao executar inferencia: {error}\n")


if __name__ == "__main__":
    main()
