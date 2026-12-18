# SPDX-License-Identifier: Apache-2.0
"""Compare CPU and FPGA inference on the ZCU102."""
import argparse
import base64
import binascii
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
from pathlib import Path
from time import perf_counter_ns

from cpu_cnn import CpuCnn
from infer import (BRIGHT_INK, FLIP, MIRROR, SWAP_BYTES, camera_status, capture, explain_camera_error,
                   infer)

MAX_BODY = 128 * 1024


def prepare_digit(image):
    """Fit the digit in 20x20 and center its mass in 28x28, as in MNIST."""
    from PIL import Image
    bounds = image.point(lambda pixel: 255 if pixel >= 24 else 0).getbbox()
    if bounds is None:
        raise ValueError("Nenhum digito encontrado na imagem.")
    image = image.crop(bounds)
    scale = 20 / max(image.size)
    size = (max(1, round(image.width * scale)), max(1, round(image.height * scale)))
    image = image.resize(size, Image.Resampling.LANCZOS)
    canvas = Image.new("L", (28, 28))
    canvas.paste(image, ((28 - size[0]) // 2, (28 - size[1]) // 2))
    values = list(canvas.tobytes())
    total = sum(values)
    if not total:
        raise ValueError("Dígito muito pequeno para classificar.")
    cx = sum((i % 28) * pixel for i, pixel in enumerate(values)) / total
    cy = sum((i // 28) * pixel for i, pixel in enumerate(values)) / total
    # Zero-fill translation; ImageChops.offset would wrap bright edge pixels.
    centered = Image.new("L", (28, 28))
    centered.paste(canvas, (round(13.5 - cx), round(13.5 - cy)))
    return centered.tobytes()


def prepare_drawing(data_url):
    from PIL import Image
    if not isinstance(data_url, str) or not data_url.startswith("data:image/png;base64,"):
        raise ValueError("Envie uma imagem PNG em base64.")
    raw = base64.b64decode(data_url.split(",", 1)[1], validate=True)
    with Image.open(io.BytesIO(raw)) as source:
        if source.format != "PNG" or source.width > 1024 or source.height > 1024:
            raise ValueError("Imagem PNG deve ter no maximo 1024x1024 pixels.")
        image = source.convert("L")
        return prepare_digit(image)


def camera_options(request):
    floor = request.get("floor", 7)
    if type(floor) is not int or not 0 <= floor <= 10:
        raise ValueError("floor deve ser um inteiro entre 0 e 10")
    options = {}
    for name in ("rotate", "bright_ink", "swap", "classify"):
        options[name] = request.get(name, False)
        if type(options[name]) is not bool:
            raise ValueError(f"{name} deve ser booleano")
    flags = (MIRROR | FLIP if options["rotate"] else 0) | (BRIGHT_INK if options["bright_ink"] else 0)
    if options["swap"]:
        flags |= SWAP_BYTES
    return {"flags": flags, "floor": floor}, options["classify"]


def encode(pixels):
    return base64.b64encode(pixels).decode()


def measure(predict, *args):
    started = perf_counter_ns()
    prediction = predict(*args)
    return {"prediction": prediction, "elapsed_ms": (perf_counter_ns() - started) / 1_000_000}


def make_handler(device, cpu_predict):
    class Handler(BaseHTTPRequestHandler):
        def json_reply(self, status, data):
            payload = json.dumps(data, ensure_ascii=False).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(payload)

        def do_GET(self):
            if self.path == "/health":
                self.json_reply(200, {"device_present": Path(device).exists(), "backend": "RTL"})
            elif self.path == "/api/camera":
                try:
                    self.json_reply(200, camera_status(device))
                except OSError as error:
                    self.json_reply(503, {"error": explain_camera_error(error, device)})
            elif self.path == "/":
                data = Path(__file__).with_name("index.html").read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            else:
                self.json_reply(404, {"error": "Rota inexistente"})

        def do_POST(self):
            if self.path not in ("/api/predict", "/api/camera"):
                self.json_reply(404, {"error": "Rota inexistente"})
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if not 0 < length <= MAX_BODY:
                    self.json_reply(413, {"error": "Tamanho da requisicao invalido"})
                    return
                body = self.rfile.read(length)
                if len(body) != length:
                    raise ValueError("Requisicao incompleta")
                request = json.loads(body)
                if not isinstance(request, dict):
                    raise ValueError("Envie um objeto JSON")
                if self.path == "/api/camera":
                    settings, classify = camera_options(request)
                    pixels = None
                elif "pixels" in request:
                    pixels = request["pixels"]
                    if (not isinstance(pixels, list) or len(pixels) != 784 or
                        any(type(v) is not int or not 0 <= v <= 255 for v in pixels)):
                        raise ValueError("pixels deve conter 784 inteiros entre 0 e 255")
                    pixels = bytes(pixels)
                else:
                    pixels = prepare_drawing(request.get("image"))
            except (ValueError, binascii.Error, KeyError) as error:
                self.json_reply(400, {"error": str(error)})
                return

            if self.path == "/api/camera":
                self.reply_camera(settings, classify)
            else:
                self.reply_comparison(pixels, {})

        def reply_camera(self, settings, classify):
            from PIL import Image
            try:
                started = perf_counter_ns()
                frame, direct, status = capture(device, **settings)
                capture_ms = (perf_counter_ns() - started) / 1_000_000
            except OSError as error:
                self.json_reply(503, {"error": explain_camera_error(error, device)})
                return
            data = {"frame": encode(frame), "camera": status, "capture_ms": capture_ms,
                    "direct_prediction": None if status["low_contrast"] else direct}
            if not classify:
                self.json_reply(200, data)
                return
            if status["low_contrast"]:
                self.json_reply(422, {**data, "error": "Pouco contraste: nenhum dígito visível."})
                return
            # A PL nao centraliza o digito; a CNN foi treinada com digitos centralizados.
            try:
                pixels = prepare_digit(Image.frombytes("L", (28, 28), frame))
            except ValueError as error:
                self.json_reply(422, {**data, "error": str(error)})
                return
            self.reply_comparison(pixels, {**data, "centered": encode(pixels)})

        def reply_comparison(self, pixels, extra):
            cpu = measure(cpu_predict, pixels)
            try:
                fpga = measure(infer, pixels, device)
            except (OSError, RuntimeError) as error:
                self.json_reply(503, {**extra, "cpu": cpu, "fpga": None,
                                      "error": f"FPGA indisponível: {error}"})
                return

            self.json_reply(200, {**extra, "cpu": cpu, "fpga": fpga,
                                  "prediction": fpga["prediction"], "backend": "RTL"})

    return Handler


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument("--device", default="/dev/cnn_mnist")
    parser.add_argument("--weights", type=Path, default=Path(__file__).with_name("weights"),
                        help="Diretório com os arquivos .mem usados pela FPGA")
    args = parser.parse_args()
    try:
        cpu = CpuCnn(args.weights)
    except (OSError, ValueError) as error:
        parser.error(f"Falha ao carregar os pesos da CPU: {error}")
    server = ThreadingHTTPServer((args.host, args.port), make_handler(args.device, cpu.predict))
    print(f"CNN MNIST: http://{args.host}:{args.port}, dispositivo {args.device}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
