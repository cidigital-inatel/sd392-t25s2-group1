# SPDX-License-Identifier: Apache-2.0
"""User-space interface to /dev/cnn_mnist (784 input bytes, one class byte)."""
import argparse
import errno
import fcntl
import json
import os
from pathlib import Path
import struct

REQUEST = struct.Struct("=784sB3xI")
INFER_IOCTL = (3 << 30) | (REQUEST.size << 16) | (ord("N") << 8) | 1

CAPTURE = struct.Struct("=784s4B2I")
CAPTURE_IOCTL = (3 << 30) | (CAPTURE.size << 16) | (ord("N") << 8) | 2
STATUS_IOCTL = (2 << 30) | (4 << 16) | (ord("N") << 8) | 3
BRIGHT_INK, SWAP_BYTES, MIRROR, FLIP = 1, 2, 4, 8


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


def decode_status(value):
    return {"ready": bool(value & 1), "id_ok": bool(value & 2), "nack": bool(value & 4),
            "busy": bool(value & 8),
            "low_contrast": bool(value & 16), "bad_frame": bool(value & 32),
            "frames": value >> 8 & 255, "y_min": value >> 16 & 255, "y_max": value >> 24}


def camera_status(device="/dev/cnn_mnist"):
    value = bytearray(4)
    with open(device, "r+b", buffering=0) as stream:
        fcntl.ioctl(stream.fileno(), STATUS_IOCTL, value, True)
    return decode_status(struct.unpack("=I", value)[0])


def capture(device="/dev/cnn_mnist", flags=0, floor=7, min_contrast=40, timeout_ms=1000):
    """Return the 28x28 OV7670 frame, the class computed in the PL and the camera status."""
    if not 0 <= flags <= 15 or not 0 <= floor <= 10 or not 0 <= min_contrast <= 255:
        raise ValueError("Parâmetros inválidos para a câmera.")
    if not 1 <= timeout_ms <= 5000:
        raise ValueError("Timeout deve estar entre 1 e 5000 ms.")
    request = bytearray(CAPTURE.pack(bytes(784), 0, flags, floor, min_contrast, 0, timeout_ms))
    with open(device, "r+b", buffering=0) as stream:
        fcntl.ioctl(stream.fileno(), CAPTURE_IOCTL, request, True)
    pixels, prediction, _, _, _, status, _ = CAPTURE.unpack(request)
    return pixels, prediction, decode_status(status)


def explain_camera_error(error, device="/dev/cnn_mnist"):
    """Point to the likely wiring fault using the status left by the camera block."""
    if error.errno == errno.EOPNOTSUPP:
        return "O hardware carregado não tem a interface OV7670."
    if error.errno == errno.ENXIO:
        return "PID 0x76 ausente. Confira alimentação, XCLK e os pull-ups de SIOC e SIOD."
    if error.errno != errno.ETIMEDOUT:
        return f"Falha na captura: {error}"
    try:
        status = camera_status(device)
    except OSError:
        return f"Falha na captura: {error}"
    if not status["id_ok"]:
        return "A câmera não respondeu: confira 3,3 V, GND, XCLK, SIOC, SIOD e o pull-up."
    if status["bad_frame"]:
        return "Os quadros chegam incompletos: confira PCLK, HREF e o comprimento dos fios."
    return "A câmera respondeu, mas não envia quadros: confira VSYNC, PWDN e RESET."


def show_camera(device):
    try:
        pixels, prediction, status = capture(device)
    except OSError as error:
        raise RuntimeError(explain_camera_error(error, device)) from error
    for row in range(28):
        print("".join(" .:-=+*#%@"[v * 9 // 255] * 2 for v in pixels[row * 28:row * 28 + 28]))
    print(json.dumps({"prediction": None if status["low_contrast"] else prediction, **status}))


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
    parser.add_argument("--camera-status", action="store_true", help="Mostra o estado do sensor sem disparar a CNN")
    parser.add_argument("--camera", action="store_true", help="Captura e mostra um quadro da OV7670")
    parser.add_argument("--vectors", default=str(Path(__file__).parent / "vectors"))
    args = parser.parse_args()
    try:
        if args.self_test:
            print(json.dumps({"PASS": self_test(args.device, args.vectors)}))
        elif args.camera_status:
            print(json.dumps(camera_status(args.device)))
        elif args.camera:
            show_camera(args.device)
        elif args.image:
            prediction = infer(load_pixels(args.image), args.device)
            print(json.dumps({"prediction": prediction}))
            if args.expect is not None and prediction != args.expect:
                parser.exit(1, "FAIL: classificacao diferente da esperada\n")
        else:
            parser.error("Informe uma imagem, --self-test ou --camera")
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(1, f"Falha ao executar inferencia: {error}\n")


if __name__ == "__main__":
    main()
